import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'models.dart';
import 'webview_warm.dart';
import 'widgets/pills.dart';
import 'widgets/project_sheet.dart';
import 'widgets/search_button.dart';
import 'widgets/sidebar.dart';

const _kListLengthKey = 'vb_list_length';
const _kRowHeightKey = 'vb_row_height';
const _kPillTopKey = 'vb_pill_top';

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

  bool _sidebarOpen = false;
  AgentJob? _agentJob;
  int _listLength = 1;
  int _rowHeight = 1;
  // -1 means "not loaded yet": the pill defaults to 56% of the screen
  // height (thumb reach, like the mock) instead of a fixed 320px.
  double _leftPillTop = -1;

  /// Only the active tab owns a WebViewController. Switching tabs drops
  /// the previous tab's controller — its platform view is disposed when
  /// its WebViewWidget leaves the tree — instead of keeping one live
  /// controller per tab forever. The warm pool holds at most one spare,
  /// so at most two WebViews exist at any time.
  WebViewController? _activeController;
  String? _controllerTabId;
  String? _controllerUrl;
  bool _titleFetched = false;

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
  }

  @override
  void dispose() {
    _voiceTimer?.cancel();
    _activeController = null;
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _listLength = prefs.getInt(_kListLengthKey) ?? 1;
      _rowHeight = prefs.getInt(_kRowHeightKey) ?? 1;
      _leftPillTop = prefs.getDouble(_kPillTopKey) ?? -1;
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kListLengthKey, _listLength);
    await prefs.setInt(_kRowHeightKey, _rowHeight);
    if (_leftPillTop >= 0) {
      await prefs.setDouble(_kPillTopKey, _leftPillTop);
    }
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
        _titleFetched = false;
        _activeController!.loadRequest(Uri.parse(tab.activeUrl));
      }
      return;
    }
    // New tab: drop the old controller and take the warm one.
    _activeController = null;
    _controllerTabId = null;
    _controllerUrl = null;
    _titleFetched = false;
    final controller = _warmPool.take();
    final ctrl = controller;
    controller.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (_) {
          if (mounted &&
              tab.id == _activeTabId &&
              tab.state != TabState.loading) {
            setState(() => tab.state = TabState.loading);
          }
        },
        onPageFinished: (_) async {
          if (!mounted || tab.id != _activeTabId) return;
          // One setState for state + title, and the title is fetched
          // at most once per page load.
          String? newTitle;
          if (!_titleFetched) {
            _titleFetched = true;
            try {
              final title = await ctrl
                  .runJavaScriptReturningResult('document.title');
              final text = title.toString().replaceAll('"', '');
              if (text.isNotEmpty) newTitle = text;
            } catch (_) {
              // Title lookup is best-effort.
            }
          }
          if (!mounted) return;
          setState(() {
            tab.state = TabState.loaded;
            if (newTitle != null) tab.title = newTitle;
          });
        },
      ),
    );
    _activeController = controller;
    _controllerTabId = tab.id;
    _controllerUrl = tab.activeUrl;
    controller.loadRequest(Uri.parse(tab.activeUrl));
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
      showSearchSheet(
        context,
        tabs: _tabs,
        history: _history,
        projects: _projects,
        initialQuery: recognised,
        onSelectTab: _selectTab,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // The controller is owned by _ensureController(), not by build():
    // build only reads the field.
    final controller = _activeController;
    // Pill default: 56% of the screen height (thumb reach, like the
    // mock); a dragged position is remembered in SharedPreferences.
    final pillTop = _leftPillTop < 0
        ? MediaQuery.of(context).size.height * 0.56
        : _leftPillTop;
    return Scaffold(
      body: Stack(
        children: [
          // Browser content.
          if (controller != null)
            WebViewWidget(controller: controller)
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
          // the extension drawer.
          LeftPill(
            top: pillTop,
            onOpenSidebar: () => setState(() => _sidebarOpen = true),
            onSendShortcut: (shortcut) =>
                _showSnack('$shortcut を送信しました（スタブ）'),
            onMoved: (top) {
              setState(() => _leftPillTop = top);
              _saveSettings();
            },
          ),
          // Bottom-centre single pill: subpage switcher.
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Center(
              child: BottomPill(
                tab: _activeTab,
                onSelectSubpage: _selectSubpage,
              ),
            ),
          ),
          // Bottom-left search button.
          Positioned(
            left: 16,
            bottom: 16,
            child: SearchButton(
              onTap: () => showSearchSheet(
                context,
                tabs: _tabs,
                history: _history,
                projects: _projects,
                initialQuery: '',
                onSelectTab: _selectTab,
              ),
              onVoiceStart: _onVoiceStart,
              onVoiceMove: (cancelled) =>
                  setState(() => _voiceCancelled = cancelled),
              onVoiceEnd: _onVoiceEnd,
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
              onSelectProject: (id) =>
                  setState(() => _activeProjectId = id),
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
              listLength: _listLength,
              rowHeight: _rowHeight,
              onListLengthChanged: (v) {
                setState(() => _listLength = v);
                _saveSettings();
              },
              onRowHeightChanged: (v) {
                setState(() => _rowHeight = v);
                _saveSettings();
              },
              history: _history,
            ),
        ],
      ),
    );
  }
}
