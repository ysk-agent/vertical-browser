import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'native_webview.dart';
import 'ripgrep.dart';
import 'search.dart';
import 'settings.dart';
import 'tab_store.dart';
import 'widgets/pills.dart';
import 'widgets/project_sheet.dart';
import 'widgets/search_button.dart';
import 'widgets/settings_screen.dart';
import 'widgets/sidebar.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // The native WebView is created warm by MainActivity at startup;
  // there is no Dart-side warm-up any more.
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
  /// (title + URL + subpages). Seeded with the tabs behind the seed
  /// history entries, so those restore too; deleting a tab
  /// overwrites its display string's entry with the real tab.
  final Map<String, BrowserTab> _closedTabs = seedClosedTabs();

  bool _sidebarOpen = false;
  AgentJob? _agentJob;

  /// True once the stored tabs have been loaded (or determined
  /// absent). [_persistTabs] is a no-op until then, so the seeds can
  /// never clobber a stored list at startup before the restore has
  /// had its chance.
  bool _tabsLoaded = false;

  /// Every UI setting in one snapshot. Loaded from SharedPreferences
  /// at startup; every change is persisted (and logged for adb
  /// logcat) through [VbSettingsStore.save].
  VbSettings _settings = VbSettings.defaults;

  /// The natively-hosted WebView (MainActivity owns it; this is
  /// Dart's handle on it). A single WebView is reused across tabs
  /// and subpages — only the active tab's URL is ever loaded into
  /// it, exactly as the old per-tab controller worked, but without
  /// a platform view in Flutter's tree.
  final _nativeWebView = NativeWebView();

  /// Last URL loaded into the native WebView. Skips reloading the
  /// same URL, and guards the page-finished handler against stale
  /// finishes from a previous navigation.
  /// Last URL each tab's pooled WebView is on (tab id -> URL).
  /// With the pool, every tab keeps its own WebView and its own
  /// current URL: the single-`_loadedUrl` form from the
  /// single-WebView days cannot tell which tab a navigation
  /// belongs to. Used to skip reloading the same URL and to ignore
  /// stale `onPageFinished` events from a previous navigation.
  final Map<String, String> _loadedUrls = {};

  /// Title fetch for the current load, deferred until the page
  /// settles (see [DeferredTitleFetch]). One fetch per load, max.
  final _titleFetch = DeferredTitleFetch();

  // Touch routing (native WebView behind the FlutterView): the
  // small overlay widgets that must receive touches, by GlobalKey
  // so their screen rects can be reported to Kotlin after layout.
  final _leftPillKey = GlobalKey();
  final _bottomPillKey = GlobalKey();
  final _searchButtonKey = GlobalKey();

  /// Key to the sidebar overlay, so the system back gesture can
  /// trigger its animated close (rather than dropping the overlay
  /// instantly, which would read as a vanish).
  final _sidebarKey = GlobalKey<SidebarOverlayState>();

  /// True while a pill popup is open (left-pill drawer, bottom-pill
  /// chips). While set, every touch goes to Flutter, because the
  /// popup extends beyond its pill's bounds.
  bool _pillDrawerOpen = false;
  bool _bottomChipsOpen = false;

  /// Last touch-region report sent to Kotlin, as a string key.
  /// Reports are only sent when something changed, so layout
  /// passes do not spam the channel.
  String _lastTouchRegionsKey = '';

  /// Last bottom inset sent to Kotlin, in logical pixels. Only
  /// sent when it changed, like the touch regions.
  double _lastBottomInset = -1;

  /// Bottom offset of the bottom pill (its Positioned bottom: 16)
  /// plus a small breathing margin, added to the pill's measured
  /// height for the native WebView bottom inset.
  static const double _kPillBottomOffset = 16;
  static const double _kPillInsetMargin = 8;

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
    _nativeWebView.onPageStarted = (tabId, url) {
      // A new navigation starts: drop any title fetch pending for
      // the previous page and allow the new load to fetch. The
      // WebView may have navigated itself (a link tap), so the tab
      // model follows here too (see [_applyNavigation]). Events for
      // a pooled tab that is not active (a load finishing after its
      // tab was switched away from) only update that tab's URL,
      // never the active tab's state — and must not reset the
      // active tab's pending title fetch.
      _applyNavigation(tabId, url);
      if (!mounted || tabId != _activeTabId) return;
      _titleFetch.reset();
      final tab = _activeTab;
      if (tab.state != TabState.loading) {
        setState(() => tab.state = TabState.loading);
      }
    };
    _nativeWebView.onPageFinished = (tabId, url) {
      if (!mounted || tabId != _activeTabId) return;
      // Ignore a stale finish from a previous navigation.
      if (url != _loadedUrls[tabId]) return;
      final tab = _activeTab;
      // State only, no JavaScript yet: the title fetch is deferred
      // through [_titleFetch] so the platform-channel round trip
      // runs after the page settles instead of in the same frame as
      // the load finishing. The title setState below runs at most
      // once per load, and only if the title actually changed.
      if (tab.state != TabState.loaded) {
        setState(() => tab.state = TabState.loaded);
      }
      _titleFetch.arm(() async {
        if (!mounted) return;
        String? newTitle;
        try {
          final title =
              await _nativeWebView.evaluateJavascript('document.title');
          final text = (title ?? '').replaceAll('"', '');
          if (text.isNotEmpty) newTitle = text;
        } catch (_) {
          // Title lookup is best-effort.
        }
        if (!mounted || newTitle == null || newTitle == tab.title) {
          return;
        }
        // Search tabs keep `検索: <query>` as their title: the
        // Google results page title would overwrite it and the tab
        // could no longer be found afterwards.
        if (tab.isSearchTab) return;
        final title = newTitle;
        setState(() => tab.title = title);
        _persistTabs();
      });
    };
    _nativeWebView.onUrlChanged = (tabId, url) {
      // The WebView navigated itself (link tap, redirect, history
      // update): the tab model must follow, or switching away and
      // back reloads the old URL while the pill still shows the new
      // title. Applies to any tab, active or not — a pooled tab may
      // navigate after it was switched away from.
      _applyNavigation(tabId, url);
    };
    _ensureWebView();
    _loadSettings();
    _loadSearchHistory();
    _loadTabs();
    // Best-effort: make the bundled ripgrep usable for the agent's
    // search-MD tool. Never fatal: a missing binary only logs
    // `RG_SEARCH unavailable: ...` (visible in `adb logcat`).
    unawaited(RipgrepService().ensureInstalled());
  }

  @override
  void dispose() {
    _voiceTimer?.cancel();
    _titleFetch.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final loaded = await VbSettingsStore.load();
    if (!mounted) return;
    setState(() => _settings = loaded);
  }

  /// Restores persisted tabs (v0.1.17): when stored tabs exist they
  /// replace the seeds, so tabs survive a restart. First launch (or
  /// a corrupt store) keeps the seeds. The active tab follows the
  /// stored id, falling back to the first tab when that id is gone.
  /// Marks [_tabsLoaded] either way, so [_persistTabs] may run
  /// after this.
  Future<void> _loadTabs() async {
    final stored = await TabStore.load();
    _tabsLoaded = true;
    if (!mounted) return;
    if (stored == null) return;
    setState(() {
      _tabs = stored.tabs;
      _activeTabId = stored.tabs.any((t) => t.id == stored.activeTabId)
          ? stored.activeTabId
          : stored.tabs.first.id;
    });
    _ensureWebView();
  }

  /// Persists the tabs (v0.1.17): every tab change — open, close,
  /// select, pin, duplicate, navigate, retitle — writes the whole
  /// list to SharedPreferences (`vb_tabs`), so the next launch
  /// restores it. Fire-and-forget: a slow write must never block
  /// the UI. No-op until [_loadTabs] has run.
  void _persistTabs() {
    if (!_tabsLoaded) return;
    unawaited(TabStore.save(_tabs, _activeTabId));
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

  /// Records a navigation the WebView performed itself for the tab
  /// with [tabId]: the tab's URL and its active subpage's URL move
  /// to [url], and the loaded-URL guard follows, so switching back
  /// shows the new page instead of reloading the old one. No-op
  /// when the URL did not change. Called from [NativeWebView]
  /// `onUrlChanged` (every navigation) and `onPageStarted` (loads
  /// the WebView starts).
  void _applyNavigation(String tabId, String url) {
    final index = _tabs.indexWhere((t) => t.id == tabId);
    if (index < 0) return;
    final tab = _tabs[index];
    _loadedUrls[tabId] = url;
    if (!tab.applyNavigation(url)) return;
    if (!mounted) return;
    setState(() {});
    _persistTabs();
  }

  /// Ensures the active tab's URL is shown in its pooled WebView.
  /// Called from initState and from tab/subpage selection only —
  /// never from build(), so a rebuild can no longer re-trigger a
  /// load. When the tab already has a pooled WebView on this URL,
  /// the switch is just show/hide (instant, no reload); otherwise
  /// the URL is loaded into the tab's WebView, creating it first
  /// (evicting the LRU tab when the pool is full). The still-active
  /// guard after each await keeps a rapid tab switch from loading
  /// a tab the user already left.
  void _ensureWebView() {
    if (!widget.enableWebView) return;
    final tab = _activeTab;
    unawaited(_ensureWebViewAsync(tab.id, tab.activeUrl));
  }

  Future<void> _ensureWebViewAsync(String tabId, String url) async {
    if (await _nativeWebView.showTab(tabId, url)) {
      if (!mounted || _activeTabId != tabId) return;
      _loadedUrls[tabId] = url;
      _titleFetch.reset();
      return;
    }
    if (!mounted ||
        _activeTabId != tabId ||
        _activeTab.activeUrl != url) {
      return;
    }
    // No `_loadedUrls` shortcut here: showTab returning false means
    // this tab's WebView is NOT currently showing this URL — its
    // WebView was evicted from the pool, or its URL string differs
    // from the model (Chromium normalizes it: a raw `q=ぴっざ` in
    // the model vs the percent-encoded URL the WebView reports).
    // Returning early on `_loadedUrls[tabId] == url` left the tab
    // with no visible WebView at all: the pill showed the new tab
    // while the previous tab's page stayed on screen (v0.1.16,
    // search -> Muse -> search). Kotlin's loadUrl always shows the
    // tab's WebView and only reloads when its URL actually differs,
    // so falling through is safe and is the recovery for both cases.
    _loadedUrls[tabId] = url;
    _titleFetch.reset();
    await _nativeWebView.loadUrl(tabId, url);
  }

  /// Reports the Flutter touch regions to Kotlin after layout, so
  /// MainActivity can route each gesture: inside a reported rect,
  /// or while Flutter owns the whole screen, the touch goes to
  /// Flutter; otherwise it is dispatched straight to the native
  /// WebView behind the FlutterView. Only sends when something
  /// changed. Called from a post-frame callback after every build,
  /// and after a pill popup opens or closes (which does not rebuild
  /// this widget, so the build hook alone would miss it). It is
  /// also re-reported after the sidebar slide settles and after
  /// the settings screen returns (see [SidebarOverlay.onSlideSettled]
  /// and the settings `.then`), because a measurement taken
  /// mid-transition can be stale — the v0.1.16 rects were ~102px
  /// left for minutes until the next rebuild — and the dedup key
  /// below would otherwise keep the stale value in effect.
  void _reportTouchRegions() {
    if (!widget.enableWebView || !mounted) return;
    // The bottom inset is reported on every post-frame pass (it is
    // deduped on its own key below), not only when the touch
    // regions change: the pill's height can change without the
    // touch key moving.
    _reportBottomInset();
    // A modal route on top (search sheet, project sheet) owns the
    // screen, as do the full-screen sidebar and voice modal.
    final modalOpen = ModalRoute.of(context)?.isCurrent == false;
    final flutterHandlesAll = _sidebarOpen ||
        _voiceActive ||
        modalOpen ||
        _pillDrawerOpen ||
        _bottomChipsOpen;
    final rects = <ui.Rect>[];
    if (!flutterHandlesAll) {
      final size = MediaQuery.of(context).size;
      for (final key in [
        _leftPillKey,
        _bottomPillKey,
        _searchButtonKey,
      ]) {
        final box =
            key.currentContext?.findRenderObject() as RenderBox?;
        if (box != null && box.hasSize) {
          final origin = box.localToGlobal(Offset.zero);
          rects.add(ui.Rect.fromLTWH(
            origin.dx,
            origin.dy,
            box.size.width,
            box.size.height,
          ));
        }
      }
      // Sanity check: every pill rect must lie inside the window.
      // A rect shifted off-screen (e.g. the v0.1.16 ~102px-left
      // measurement) is a stale transform, not a real position.
      // Skip the whole report and re-measure next frame instead
      // of letting Kotlin route on it; the last-sent key is kept,
      // so Kotlin keeps the previous regions meanwhile.
      for (final r in rects) {
        if (r.left < -1 ||
            r.top < -1 ||
            r.right > size.width + 1 ||
            r.bottom > size.height + 1) {
          debugPrint(
              'VB_NATIVE_WEBVIEW stale touch rect $r, re-measuring');
          _scheduleTouchRegionReport();
          return;
        }
      }
    }
    final key = '$flutterHandlesAll|${rects.map((r) =>
        '${r.left.toInt()},${r.top.toInt()},'
        '${r.right.toInt()},${r.bottom.toInt()}').join(';')}';
    if (key == _lastTouchRegionsKey) return;
    _lastTouchRegionsKey = key;
    unawaited(_nativeWebView.setTouchRegions(
      rects: rects,
      flutterHandlesAll: flutterHandlesAll,
    ));
  }

  /// Reserves bottom space in the native WebView for the bottom
  /// pill (v0.1.16): the pill floats over the WebView, so a page's
  /// fixed bottom bar (e.g. Google's bottom search bar) would
  /// render under it. The inset is the pill's measured height plus
  /// its bottom offset and a small margin, so the bar renders above
  /// the pill. 0 while the pill is hidden — sidebar open (the scrim
  /// covers it) or the keyboard up (the pill is removed from the
  /// tree, and the page gets the full height above the keyboard).
  /// Resizing only reflows the page, never reloads it. Runs from
  /// [_reportTouchRegions], which already fires post-frame after
  /// every build, so the measured height is current — including the
  /// taller chips-open state, whose chips extend above the pill.
  void _reportBottomInset() {
    var inset = 0.0;
    final keyboardVisible =
        MediaQuery.of(context).viewInsets.bottom > 0;
    if (!_sidebarOpen && !keyboardVisible) {
      final box =
          _bottomPillKey.currentContext?.findRenderObject()
              as RenderBox?;
      if (box != null && box.hasSize) {
        inset = box.size.height + _kPillBottomOffset + _kPillInsetMargin;
      }
    }
    if ((inset - _lastBottomInset).abs() < 0.5) return;
    _lastBottomInset = inset;
    unawaited(_nativeWebView.setBottomInset(inset));
  }

  /// Schedules a touch-region report after the current frame (for
  /// pill popup open/close, which does not rebuild this widget).
  void _scheduleTouchRegionReport() {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _reportTouchRegions(),
    );
  }

  void _selectTab(String id) {
    setState(() {
      _activeTabId = id;
      _sidebarOpen = false;
      _ensureWebView();
    });
    _persistTabs();
  }

  void _selectSubpage(int index) {
    setState(() {
      _activeTab.activeSubpage = index;
      _ensureWebView();
    });
    _persistTabs();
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
        _ensureWebView();
      }
    });
    _persistTabs();
    // The first delete teaches the gesture; the hint never shows
    // again after that.
    if (!_settings.deleteHintShown) {
      _applySettings(_settings.copyWith(deleteHintShown: true));
    }
    // Free the pool slot at once instead of waiting for LRU
    // eviction. A no-op on the native side when the tab never had
    // a WebView.
    unawaited(_nativeWebView.destroyTab(id));
  }

  /// Restores a tab from its history row. A tab with the same URL
  /// may already be open — the seed history duplicates the seed
  /// tabs on purpose — so in that case the open tab is activated
  /// instead of adding a second copy. Either way the history entry
  /// is consumed, the sidebar closes, and the tab's WebView is
  /// shown (a pooled one, or a fresh load).
  void _restoreHistory(String displayTitle) {
    final tab = _closedTabs.remove(displayTitle);
    if (tab == null) return;
    // Match by tab id or by current URL (see [findTabForRestore]):
    // a tab that navigated matches its new page, and two blank
    // tabs never match each other.
    final existingIndex = findTabForRestore(_tabs, tab);
    setState(() {
      _history.remove(displayTitle);
      if (existingIndex >= 0) {
        _activeTabId = _tabs[existingIndex].id;
      } else {
        _insertAtTodayTop(tab);
        _activeTabId = tab.id;
      }
      _sidebarOpen = false;
      _ensureWebView();
    });
    _persistTabs();
  }

  /// Adds a new blank tab from the sidebar + button: at the top of
  /// Today (never pinned), made active, sidebar closed. Same flow
  /// as [_restoreHistory]. The new tab is a pool member like any
  /// other: its WebView is created on first load, evicting the LRU
  /// tab if the pool is full.
  void _addTab() {
    _openNewTab(title: '新しいタブ', url: 'about:blank');
  }

  /// Inserts [tab] at the top of Today (right after the pinned
  /// tabs): a new tab opens at the head of the list, where it is
  /// visible even when the list-length setting shows only 4 rows.
  /// Appending at the end used to hide a fresh search tab below
  /// the fold. Pinned tabs keep their section above it.
  void _insertAtTodayTop(BrowserTab tab) {
    final index = _tabs.indexWhere((t) => !t.pinned);
    if (index < 0) {
      _tabs.add(tab);
    } else {
      _tabs.insert(index, tab);
    }
  }

  /// Opens a new tab with the given title and URL, at the top of
  /// Today (never pinned), made active, sidebar closed. Used by
  /// [_addTab] (blank tab) and by [_doSmartSearch] (search results
  /// open in their own tab, not as a subpage of the current tab).
  void _openNewTab({
    required String title,
    required String url,
    String? searchQuery,
  }) {
    final fresh = BrowserTab(
      id: 'new-${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      url: url,
      searchQuery: searchQuery,
    );
    setState(() {
      _insertAtTodayTop(fresh);
      _activeTabId = fresh.id;
      _sidebarOpen = false;
      _ensureWebView();
    });
    _persistTabs();
  }

  /// Toggles a tab's pin from the long-press menu. The sidebar
  /// stays open: the tab just moves between the Pinned and Today
  /// layers in place.
  void _togglePinTab(String id) {
    final tab = _tabs.firstWhere((t) => t.id == id,
        orElse: () => _activeTab);
    setState(() => tab.pinned = !tab.pinned);
    _persistTabs();
  }

  /// Duplicates a tab from the long-press menu: a copy with the
  /// same URL, title, and subpages (fresh ids), inserted right
  /// after the original and made active. The sidebar closes, like
  /// selecting a tab.
  void _duplicateTab(String id) {
    final index = _tabs.indexWhere((t) => t.id == id);
    if (index < 0) return;
    final src = _tabs[index];
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final copy = BrowserTab(
      id: 'copy-$stamp',
      title: src.title,
      url: src.url,
      searchQuery: src.searchQuery,
      pinned: src.pinned,
      subpages: src.subpages
          .map((s) => SubPage(
                id: '${s.id}-copy-$stamp',
                title: s.title,
                url: s.url,
              ))
          .toList(),
      activeSubpage: src.activeSubpage,
    );
    setState(() {
      _tabs.insert(index + 1, copy);
      _activeTabId = copy.id;
      _sidebarOpen = false;
      _ensureWebView();
    });
    _persistTabs();
  }

  /// Copies a tab's current URL to the clipboard from the
  /// long-press menu, with a small confirmation. The clipboard call
  /// is best-effort (it throws without a platform side, e.g. in
  /// widget tests) — the SnackBar still confirms.
  Future<void> _copyTabUrl(String id) async {
    final tab = _tabs.firstWhere((t) => t.id == id,
        orElse: () => _activeTab);
    try {
      await Clipboard.setData(ClipboardData(text: tab.activeUrl));
    } catch (_) {
      // Clipboard unavailable: still confirm below.
    }
    if (!mounted) return;
    _showSnack('URLをコピーしました');
  }

  /// Shares a tab's URL with Android's share sheet from the
  /// long-press menu (MethodChannel ACTION_SEND, no new
  /// dependency).
  void _shareTabUrl(String id) {
    final tab = _tabs.firstWhere((t) => t.id == id,
        orElse: () => _activeTab);
    unawaited(_nativeWebView.shareUrl(tab.activeUrl));
  }

  void _selectProject(String id) {
    setState(() => _activeProjectId = id);
    // Search history is per Project: reload it for the new project.
    _loadSearchHistory();
  }

  /// Runs a smart search: the Google search URL — or AI Mode with
  /// udm=50 — opens in a new tab, not as a subpage of the current
  /// tab. The search result is its own tab (title `検索: <query>`)
  /// so the page behind it stays intact and the result can be
  /// switched to like any other tab.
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
    setState(() {
      _searchHistory = [
        trimmed,
        ..._searchHistory.where((h) => h != trimmed),
      ].take(SearchHistory.maxEntries).toList();
      _lastSearchMode = mode;
    });
    _openNewTab(
      title: '検索: $trimmed',
      url: url.toString(),
      searchQuery: trimmed,
    );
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

  /// System back gesture (Android edge swipe): never closes the app
  /// while there is somewhere to go back to. Sidebar open → close
  /// it with its slide-out animation. Else the active tab's WebView
  /// has history → go back in the page (subpage loads go through
  /// the same tab's WebView, so this also steps back to the
  /// previous subpage). Else nothing to go back to → let the system
  /// close the app (SystemNavigator.pop finishes the Activity).
  Future<void> _handleSystemBack() async {
    if (_sidebarOpen) {
      _sidebarKey.currentState?.closeAnimated();
      return;
    }
    if (await _nativeWebView.canGoBack()) {
      await _nativeWebView.goBack();
      return;
    }
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    // Pill default: 56% of the screen height (thumb reach, like the
    // mock); a dragged position is remembered in SharedPreferences
    // (settings.pillTop, -1 means "not set").
    final pillTop = _settings.pillTop < 0
        ? MediaQuery.of(context).size.height * 0.56
        : _settings.pillTop;
    // Report the Flutter touch regions after layout, so Kotlin can
    // route gestures to Flutter or to the native WebView behind it.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _reportTouchRegions(),
    );
    // The bottom pill hides while the keyboard is up: it would
    // float over the input area, and the page gets the full height
    // above the keyboard instead (the bottom inset is removed with
    // it — see _reportBottomInset).
    final keyboardVisible =
        MediaQuery.of(context).viewInsets.bottom > 0;
    // The back gesture is intercepted here, not in Kotlin: the
    // sidebar-open state lives in Dart, and the WebView history
    // check goes through the existing MethodChannel. canPop is
    // false so the gesture never pops the route by itself;
    // _handleSystemBack decides what happens instead (close the
    // sidebar, go back in the page, or let the system close the
    // app when there is nowhere to go back to).
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        unawaited(_handleSystemBack());
      },
      child: Scaffold(
      // Transparent: the natively-hosted WebView renders behind
      // this Flutter surface, so the Scaffold must not paint an
      // opaque background over it. (The settings screen keeps its
      // own opaque Scaffold background.)
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // No WebViewWidget here: the native WebView (owned by
          // MainActivity) renders behind this transparent surface.
          // When the WebView is disabled (widget tests) show a
          // placeholder so the active tab title stays findable.
          if (!widget.enableWebView)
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
            key: _leftPillKey,
            top: pillTop,
            onOpenSidebar: () => setState(() => _sidebarOpen = true),
            onSendShortcut: (shortcut) =>
                _showSnack('$shortcut を送信しました（スタブ）'),
            onMoved: (top) =>
                _applySettings(_settings.copyWith(pillTop: top)),
            onDrawerChanged: (open) {
              _pillDrawerOpen = open;
              _scheduleTouchRegionReport();
            },
          ),
          // Bottom-centre single pill: subpage switcher. Hidden
          // while the keyboard is up (see keyboardVisible above).
          if (!keyboardVisible)
            Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: Center(
                child: RepaintBoundary(
                  child: BottomPill(
                    key: _bottomPillKey,
                    tab: _activeTab,
                    onSelectSubpage: _selectSubpage,
                    onChipsChanged: (open) {
                      _bottomChipsOpen = open;
                      _scheduleTouchRegionReport();
                    },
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
                key: _searchButtonKey,
                onTap: () => _openSearchSheet(''),
                onVoiceStart: _onVoiceStart,
                // Only rebuild when the cancel state actually flips:
                // the long-press move callback fires on every pointer
                // move, and each setState rebuilds the whole screen.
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
              key: _sidebarKey,
              tabs: _tabs,
              activeTabId: _activeTabId,
              onSelectTab: _selectTab,
              onClose: () => setState(() => _sidebarOpen = false),
              // Re-report the touch regions once the slide has
              // settled, so a measurement taken mid-slide cannot
              // linger as a stale rect.
              onSlideSettled: _scheduleTouchRegionReport,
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
              onAddTab: _addTab,
              onTogglePinTab: _togglePinTab,
              onDuplicateTab: _duplicateTab,
              onCopyTabUrl: _copyTabUrl,
              onShareTabUrl: _shareTabUrl,
              restorableHistory: _closedTabs.keys.toSet(),
              onOpenSettings: () {
                setState(() => _sidebarOpen = false);
                // The settings screen is opaque: hide the native
                // WebView behind it so it does not keep rendering,
                // and show it again on return.
                if (widget.enableWebView) {
                  unawaited(_nativeWebView.setVisible(false));
                }
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsScreen(
                      settings: _settings,
                      onSettingsChanged: _applySettings,
                    ),
                  ),
                ).then((_) {
                  if (!mounted) return;
                  if (widget.enableWebView) {
                    unawaited(_nativeWebView.setVisible(true));
                  }
                  // The opaque settings route is gone and the
                  // layout may have shifted while it was up: the
                  // pill rects are re-measured (post-frame) so a
                  // stale measurement cannot linger.
                  _scheduleTouchRegionReport();
                });
              },
              history: _history,
            ),
        ],
      ),
      ),
    );
  }
}
