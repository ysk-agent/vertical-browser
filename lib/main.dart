import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'models.dart';
import 'ripgrep.dart';
import 'search.dart';
import 'settings.dart';
import 'webview_performance.dart';
import 'webview_warm.dart';
import 'widgets/pills.dart';
import 'widgets/project_sheet.dart';
import 'widgets/search_button.dart';
import 'widgets/settings_screen.dart';
import 'widgets/sidebar.dart';

final _warmPool = WebViewWarmPool();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Warm the WebView at startup so the first tab opens fast.
  try {
    _warmPool.warm();
  } catch (_) {
    // Warm-up is best-effort.
  }
  runApp(const VerticalBrowserApp());
}

class VerticalBrowserApp extends StatelessWidget {
  const VerticalBrowserApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Neutral theme: no blue accent anywhere.
    const scheme = ColorScheme.light(
      primary: VbColors.text,
      secondary: VbColors.muted,
      surface: VbColors.surface,
    );
    return MaterialApp(
      title: 'Vertical Browser',
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: VbColors.background,
        useMaterial3: true,
      ),
      home: const BrowserScreen(),
    );
  }
}

/// Fetches the page title once per load, but only after the page has
/// had [delay] to settle.
///
/// The old code ran `runJavaScriptReturningResult('document.title')`
/// synchronously inside `onPageFinished` — a platform-channel round
/// trip into the renderer at the exact moment the page was still
/// settling, followed by a full-tree setState. On a 4GB phone (moto
/// g05) that round trip competes with the page's own painting and
/// scrolling, which is felt as sluggishness inside the tab. Arming
/// the fetch with a short delay lets the load settle first; re-arming
/// replaces a pending fetch so a burst of finish events still fetches
/// once, and [reset] (on a new navigation) drops a stale pending
/// fetch and allows the next load to fetch again.
class DeferredTitleFetch {
  DeferredTitleFetch({this.delay = const Duration(milliseconds: 800)});

  final Duration delay;
  Timer? _timer;
  bool _fetched = false;

  /// True once the fetch has run for the current load.
  bool get fetched => _fetched;

  /// Schedules [fetch] to run after [delay], replacing any pending
  /// fetch. No-op once the fetch has already run for this load.
  void arm(VoidCallback fetch) {
    if (_fetched) return;
    _timer?.cancel();
    _timer = Timer(delay, () {
      _timer = null;
      _fetched = true;
      fetch();
    });
  }

  /// Drops a pending fetch (e.g. a new navigation started).
  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  /// Allows the next load to fetch again.
  void reset() {
    cancel();
    _fetched = false;
  }

  void dispose() => cancel();
}

class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key, this.enableWebView = true});

  /// False in widget tests, where no platform WebView exists.
  final bool enableWebView;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  late List<Project> _projects;
  late List<BrowserTab> _tabs;
  late String _activeProjectId;
  late String _activeTabId;
  final List<String> _history = seedHistory();

  /// Tabs closed by a right swipe, keyed by their history display
  /// string, so tapping the history row can restore the whole tab
  /// (title + URL + subpages). Seed history entries have no stored
  /// tab and do nothing when tapped.
  final Map<String, BrowserTab> _closedTabs = {};

  bool _sidebarOpen = false;
  AgentJob? _agentJob;

  /// Every UI setting in one snapshot. Loaded from SharedPreferences
  /// at startup; every change is persisted (and logged for adb
  /// logcat) through [VbSettingsStore.save].
  VbSettings _settings = VbSettings.defaults;

  /// Only the active tab owns a WebViewController. Switching tabs drops
  /// the previous tab's controller — its platform view is disposed when
  /// its WebViewWidget leaves the tree — instead of keeping one live
  /// controller per tab forever. The warm pool holds at most one spare,
  /// so at most two WebViews exist at any time.
  WebViewController? _activeController;
  String? _controllerTabId;
  String? _controllerUrl;

  /// Title fetch for the current load, deferred until the page
  /// settles (see [DeferredTitleFetch]). One fetch per load, max.
  final _titleFetch = DeferredTitleFetch();

  // Smart search history (SharedPreferences, vb_search_history) and
  // the last-used search mode, for the search sheet.
  List<String> _searchHistory = [];
  SearchMode _lastSearchMode = SearchMode.web;

  // Voice modal state (search button long-press).
  bool _voiceActive = false;
  bool _voiceCancelled = false;
  int _voiceElapsed = 0;
  String _voiceRecognised = '';
  Timer? _voiceTimer;

  @override
  void initState() {
    super.initState();
    _projects = seedProjects();
    _tabs = seedTabs();
    _activeProjectId = _projects.first.id;
    _activeTabId = _tabs.first.id;
    _ensureController();
    _loadSettings();
    _loadSearchHistory();
    // Best-effort: make the bundled ripgrep usable for the agent's
    // search-MD tool. Never fatal: a missing binary only logs
    // `RG_SEARCH unavailable: ...` (visible in `adb logcat`).
    unawaited(RipgrepService().ensureInstalled());
  }

  @override
  void dispose() {
    _voiceTimer?.cancel();
    _titleFetch.dispose();
    _warmPool.dispose();
    _activeController = null;
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final loaded = await VbSettingsStore.load();
    if (!mounted) return;
    setState(() => _settings = loaded);
  }

  /// Persists [next], logging one `VB_SETTINGS key=value` line per
  /// changed key (visible in `adb logcat`), then applies it.
  Future<void> _applySettings(VbSettings next) async {
    await VbSettingsStore.save(next, _settings);
    if (!mounted) return;
    setState(() => _settings = next);
  }

  Future<void> _loadSearchHistory() async {
    final history =
        await SearchHistory.load(projectId: _activeProjectId);
    final mode = await SearchHistory.loadMode();
    if (!mounted) return;
    setState(() {
      _searchHistory = history;
      _lastSearchMode = mode;
    });
  }

  BrowserTab get _activeTab =>
      _tabs.firstWhere((t) => t.id == _activeTabId,
          orElse: () => _tabs.first);

  Project get _activeProject => _projects.firstWhere(
      (p) => p.id == _activeProjectId,
      orElse: () => _projects.first);

  /// Ensures the active tab has a controller. Called from initState and
  /// from tab/subpage selection only — never from build(), so a rebuild
  /// can no longer re-trigger a load. _ensureController is the only
  /// place that calls loadRequest, and it skips reloading the same URL.
  void _ensureController() {
    if (!widget.enableWebView) return;
    final tab = _activeTab;
    if (_activeController != null && _controllerTabId == tab.id) {
      if (_controllerUrl != tab.activeUrl) {
        _controllerUrl = tab.activeUrl;
        _titleFetch.reset();
        _activeController!.loadRequest(Uri.parse(tab.activeUrl));
      }
      return;
    }
    // New tab: drop the old controller and take the warm one.
    _activeController = null;
    _controllerTabId = null;
    _controllerUrl = null;
    _titleFetch.reset();
    final controller = _warmPool.take();
    final ctrl = controller;
    controller.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (_) {
          // A new navigation starts: drop any title fetch pending
          // for the previous page and allow the new load to fetch.
          _titleFetch.reset();
          if (mounted &&
              tab.id == _activeTabId &&
              tab.state != TabState.loading) {
            setState(() => tab.state = TabState.loading);
          }
        },
        onPageFinished: (_) {
          if (!mounted || tab.id != _activeTabId) return;
          // State only, no JavaScript yet: the title fetch is
          // deferred through [_titleFetch] so the platform-channel
          // round trip runs after the page settles instead of in the
          // same frame as the load finishing. The title setState
          // below runs at most once per load, and only if the title
          // actually changed.
          if (tab.state != TabState.loaded) {
            setState(() => tab.state = TabState.loaded);
          }
          _titleFetch.arm(() async {
            if (!mounted || tab.id != _activeTabId) return;
            String? newTitle;
            try {
              final title = await ctrl
                  .runJavaScriptReturningResult('document.title');
              final text = title.toString().replaceAll('"', '');
              if (text.isNotEmpty) newTitle = text;
            } catch (_) {
              // Title lookup is best-effort.
            }
            if (!mounted ||
                newTitle == null ||
                newTitle == tab.title) {
              return;
            }
            final title = newTitle;
            setState(() => tab.title = title);
          });
        },
      ),
    );
    _activeController = controller;
    _controllerTabId = tab.id;
    _controllerUrl = tab.activeUrl;
    controller.loadRequest(Uri.parse(tab.activeUrl));
    // Raise the renderer priority once the WebViewWidget is attached:
    // the Kotlin side walks the view hierarchy, so the platform view
    // must be in the tree. The service retries if it is not yet.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(WebViewPerformance().boostRendererPriority());
    });
  }

  void _selectTab(String id) {
    setState(() {
      _activeTabId = id;
      _sidebarOpen = false;
      _ensureController();
    });
  }

  void _selectSubpage(int index) {
    setState(() {
      _activeTab.activeSubpage = index;
      _ensureController();
    });
  }

  /// Deletes a tab (right swipe on its row). The tab lands in the
  /// history (closed tabs) slot and can be restored by tapping its
  /// row there — that is the undo, so there is no SnackBar here.
  /// Deleting the active tab activates a neighbour; deleting the
  /// last tab opens a fresh blank tab instead of an empty list.
  void _deleteTab(String id) {
    final index = _tabs.indexWhere((t) => t.id == id);
    if (index < 0) return;
    final tab = _tabs[index];
    final wasActive = tab.id == _activeTabId;
    final displayTitle = '${tab.title} — 閉じたタブ';
    setState(() {
      _tabs.removeAt(index);
      // Keep history entries unique: the seed history already
      // contains 'Flutter documentation — 閉じたタブ' style entries,
      // so drop any older entry with the same text first. The new
      // entry is the restorable one (it has a stored tab).
      _history.remove(displayTitle);
      _history.insert(0, displayTitle);
      _closedTabs[displayTitle] = tab;
      if (wasActive) {
        if (_tabs.isEmpty) {
          final fresh = BrowserTab(
            id: 'new-${DateTime.now().millisecondsSinceEpoch}',
            title: '新しいタブ',
            url: 'about:blank',
          );
          _tabs.add(fresh);
          _activeTabId = fresh.id;
        } else {
          _activeTabId =
              _tabs[index < _tabs.length ? index : _tabs.length - 1].id;
        }
        _ensureController();
      }
    });
    // The first delete teaches the gesture; the hint never shows
    // again after that.
    if (!_settings.deleteHintShown) {
      _applySettings(_settings.copyWith(deleteHintShown: true));
    }
  }

  /// Restores a tab closed by a right swipe, from its history row.
  /// Seed history entries have no stored tab and do nothing.
  void _restoreHistory(String displayTitle) {
    final tab = _closedTabs.remove(displayTitle);
    if (tab == null) return;
    setState(() {
      _history.remove(displayTitle);
      _tabs.add(tab);
      _activeTabId = tab.id;
      _sidebarOpen = false;
      _ensureController();
    });
  }

  void _selectProject(String id) {
    setState(() => _activeProjectId = id);
    // Search history is per Project: reload it for the new project.
    _loadSearchHistory();
  }

  /// Runs a smart search: the Google search URL — or AI Mode with
  /// udm=50 — opens as a new subpage of the current tab. That follows
  /// the tab = main + subpages structure: a search stacks inside the
  /// tab instead of opening a new tab, so the page behind it stays
  /// one swipe (bottom pill) away.
  ///
  /// The history write is fire-and-forget: the page opens at once,
  /// without waiting for SharedPreferences I/O (the record is still
  /// logged as VB_SEARCH for adb logcat). Awaiting the write first
  /// also made the subpage appear a frame late in widget tests.
  void _doSmartSearch(String query, SearchMode mode) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    unawaited(SearchHistory.record(trimmed, mode,
        projectId: _activeProjectId));
    final url = buildGoogleSearchUrl(trimmed, mode: mode);
    final tab = _activeTab;
    tab.subpages.add(SubPage(
      id: 'search-${DateTime.now().millisecondsSinceEpoch}',
      title: '検索: $trimmed',
      url: url.toString(),
    ));
    setState(() {
      _searchHistory = [
        trimmed,
        ..._searchHistory.where((h) => h != trimmed),
      ].take(SearchHistory.maxEntries).toList();
      _lastSearchMode = mode;
      tab.activeSubpage = tab.subpages.length - 1;
      _ensureController();
    });
  }

  /// Opens the smart search sheet with the current history and the
  /// last-used mode.
  void _openSearchSheet(String initialQuery) {
    showSearchSheet(
      context,
      initialQuery: initialQuery,
      initialMode: _lastSearchMode,
      searchHistory: _searchHistory,
      onSmartSearch: _doSmartSearch,
      onClearHistory: () {
        SearchHistory.clear();
        setState(() => _searchHistory = []);
      },
    );
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  void _onVoiceStart() {
    setState(() {
      _voiceActive = true;
      _voiceCancelled = false;
      _voiceElapsed = 0;
      _voiceRecognised = '';
    });
    _voiceTimer?.cancel();
    _voiceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_voiceActive) return;
      setState(() {
        _voiceElapsed++;
        // Mock recognition, appearing step by step.
        _voiceRecognised =
            _voiceElapsed < 2 ? 'Zen' : 'Zen Browser';
      });
    });
  }

  void _onVoiceEnd() {
    _voiceTimer?.cancel();
    final recognised =
        _voiceRecognised.isEmpty ? 'Zen Browser' : _voiceRecognised;
    final cancelled = _voiceCancelled;
    setState(() => _voiceActive = false);
    if (cancelled) {
      _showSnack('キャンセルしました');
    } else {
      _openSearchSheet(recognised);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The controller is owned by _ensureController(), not by build():
    // build only reads the field.
    final controller = _activeController;
    // Pill default: 56% of the screen height (thumb reach, like the
    // mock); a dragged position is remembered in SharedPreferences
    // (settings.pillTop, -1 means "not set").
    final pillTop = _settings.pillTop < 0
        ? MediaQuery.of(context).size.height * 0.56
        : _settings.pillTop;
    return Scaffold(
      body: Stack(
        children: [
          // Browser content. The RepaintBoundary isolates the
          // platform view's layer so a Flutter repaint does not
          // force the WebView to re-render, and vice versa: while
          // the WebView scrolls, the engine only re-composites
          // this cached layer instead of re-rasterizing the tree.
          if (controller != null)
            RepaintBoundary(child: WebViewWidget(controller: controller))
          else
            Container(
              color: VbColors.background,
              child: Center(
                child: Text(
                  _activeTab.activeTitle,
                  style: const TextStyle(color: VbColors.muted),
                ),
              ),
            ),
          // Left-edge pill: tap opens the sidebar, long-press opens
          // the extension drawer. (No RepaintBoundary here: LeftPill
          // itself returns a Positioned, which must stay a direct
          // child of this Stack; its inner content is cached inside
          // LeftPill instead.)
          LeftPill(
            top: pillTop,
            onOpenSidebar: () => setState(() => _sidebarOpen = true),
            onSendShortcut: (shortcut) =>
                _showSnack('$shortcut を送信しました（スタブ）'),
            onMoved: (top) =>
                _applySettings(_settings.copyWith(pillTop: top)),
          ),
          // Bottom-centre single pill: subpage switcher.
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Center(
              child: RepaintBoundary(
                child: BottomPill(
                  tab: _activeTab,
                  onSelectSubpage: _selectSubpage,
                ),
              ),
            ),
          ),
          // Bottom-left search button.
          Positioned(
            left: 16,
            bottom: 16,
            child: RepaintBoundary(
              child: SearchButton(
                onTap: () => _openSearchSheet(''),
                onVoiceStart: _onVoiceStart,
                // Only rebuild when the cancel state actually flips:
                // the long-press move callback fires on every pointer
                // move, and each setState rebuilds the whole screen
                // including the WebViewWidget.
                onVoiceMove: (cancelled) {
                  if (cancelled != _voiceCancelled) {
                    setState(() => _voiceCancelled = cancelled);
                  }
                },
                onVoiceEnd: _onVoiceEnd,
              ),
            ),
          ),
          // Voice modal, only while the search button is held.
          if (_voiceActive)
            VoiceModal(
              elapsedSeconds: _voiceElapsed,
              recognised: _voiceRecognised,
              cancelled: _voiceCancelled,
            ),
          // Sidebar overlay.
          if (_sidebarOpen)
            SidebarOverlay(
              tabs: _tabs,
              activeTabId: _activeTabId,
              onSelectTab: _selectTab,
              onClose: () => setState(() => _sidebarOpen = false),
              projects: _projects,
              activeProjectId: _activeProjectId,
              onSelectProject: _selectProject,
              onOpenProjectSheet: () => showProjectSheet(
                context,
                project: _activeProject,
              ),
              agentJob: _agentJob,
              onAddAgentWidget: () {
                setState(() =>
                    _agentJob = AgentJob(label: '要約中…', progress: 0.62));
                _showSnack('エージェントのウィジェットを追加しました');
              },
              settings: _settings,
              onSettingsChanged: _applySettings,
              onDeleteTab: _deleteTab,
              onRestoreHistory: _restoreHistory,
              restorableHistory: _closedTabs.keys.toSet(),
              onOpenSettings: () {
                setState(() => _sidebarOpen = false);
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsScreen(
                      settings: _settings,
                      onSettingsChanged: _applySettings,
                    ),
                  ),
                );
              },
              history: _history,
            ),
        ],
      ),
    );
  }
}
