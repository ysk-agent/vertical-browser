// Data models for the vertical browser v0.
//
// Structure (decided 2026-12-13):
// - Project holds references and goals. Workspace is a directory
//   structure kept behind the UI; Tasks are also behind the UI.
// - A Tab is NOT inside a Task. Tabs live directly under a Project.
// - The agent is not an information unit; it is always an executor,
//   shown only as a display-only widget.

enum TabState { loading, loaded, unread }

class SubPage {
  SubPage({required this.id, required this.title, required this.url});

  final String id;
  final String title;
  String url;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'url': url};

  static SubPage fromJson(Map<String, dynamic> json) => SubPage(
        id: json['id'] as String,
        title: json['title'] as String? ?? '',
        url: json['url'] as String? ?? 'about:blank',
      );
}

class BrowserTab {
  BrowserTab({
    required this.id,
    required this.title,
    required this.url,
    this.searchQuery,
    this.pinned = false,
    this.state = TabState.loaded,
    List<SubPage>? subpages,
    this.activeSubpage = 0,
  }) : subpages =
           subpages ?? [SubPage(id: 'main', title: 'メイン', url: url)];

  final String id;
  String title;

  /// The tab's current URL. Mutable on purpose: the WebView can
  /// navigate itself (a link tap), and the model must follow — see
  /// [applyNavigation]. A final URL here was the v0.1.16 bug where
  /// the tab kept its old URL while the WebView moved on.
  String url;

  /// The query this tab searches for, or null for a normal tab.
  /// A search tab keeps the title `検索: <query>` (see
  /// [isSearchTab]): the page title must never overwrite it, or
  /// the tab becomes unfindable afterwards.
  final String? searchQuery;

  /// True for a tab opened by a smart search. Its title is the
  /// query, not the page title.
  bool get isSearchTab =>
      searchQuery != null && searchQuery!.isNotEmpty;

  bool pinned;
  TabState state;
  final List<SubPage> subpages;
  int activeSubpage;

  /// Domain of [url] (the host without a leading `www.`).
  static String domainOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return uri.host.replaceFirst('www.', '');
  }

  String get domain => domainOf(url);

  String get activeUrl => subpages[activeSubpage].url;

  String get activeTitle =>
      activeSubpage == 0 ? title : subpages[activeSubpage].title;

  /// Applies a navigation the WebView performed itself (e.g. a link
  /// tap): the tab's URL and the active subpage's URL both move to
  /// [newUrl]. Returns true when something changed. The WebView and
  /// the model used to disagree here — the WebView navigated while
  /// the tab kept its old URL, so switching back reloaded the old
  /// page while the pill still showed the new title.
  bool applyNavigation(String newUrl) {
    if (url == newUrl && activeUrl == newUrl) return false;
    url = newUrl;
    subpages[activeSubpage].url = newUrl;
    return true;
  }

  /// Serializes the tab for [TabStore]: id, title, URL, search
  /// query, pin, state, subpages, and the active subpage.
  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'url': url,
        'searchQuery': searchQuery,
        'pinned': pinned,
        'state': state.name,
        'subpages': subpages.map((s) => s.toJson()).toList(),
        'activeSubpage': activeSubpage,
      };

  /// Parses a tab back from [TabStore], or null when the shape is
  /// unusable (missing id or URL). Unknown state names fall back to
  /// [TabState.loaded]; an out-of-range active subpage is clamped;
  /// a missing subpage list rebuilds the single main page.
  static BrowserTab? fromJson(Map<String, dynamic> json) {
    try {
      final id = json['id'];
      final url = json['url'];
      if (id is! String || url is! String) return null;
      final subs = <SubPage>[];
      final rawSubs = json['subpages'];
      if (rawSubs is List) {
        for (final s in rawSubs) {
          if (s is Map<String, dynamic>) {
            subs.add(SubPage.fromJson(s));
          } else if (s is Map) {
            subs.add(SubPage.fromJson(Map<String, dynamic>.from(s)));
          }
        }
      }
      final stateName = json['state'] as String?;
      final state = stateName == null
          ? TabState.loaded
          : TabState.values.firstWhere(
              (v) => v.name == stateName,
              orElse: () => TabState.loaded,
            );
      final maxSub = subs.isEmpty ? 0 : subs.length - 1;
      final active = json['activeSubpage'] as int? ?? 0;
      return BrowserTab(
        id: id,
        title: json['title'] as String? ?? url,
        url: url,
        searchQuery: json['searchQuery'] as String?,
        pinned: json['pinned'] as bool? ?? false,
        state: state,
        subpages: subs.isEmpty ? null : subs,
        activeSubpage: active < 0 ? 0 : (active > maxSub ? maxSub : active),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Index of the already-open tab a restored tab should activate
/// instead of duplicating, or -1. A match is the same tab id, or
/// the same URL — except `about:blank`: every fresh blank tab has
/// that URL, so blank tabs never match by URL (two + tabs are two
/// tabs, not one). The URL compared is the tab's current URL, so a
/// tab that navigated away matches its new page, not the page it
/// opened on.
int findTabForRestore(List<BrowserTab> tabs, BrowserTab restored) {
  for (var i = 0; i < tabs.length; i++) {
    final t = tabs[i];
    if (t.id == restored.id) return i;
    if (restored.url != 'about:blank' && t.url == restored.url) {
      return i;
    }
  }
  return -1;
}

class Project {
  Project({
    required this.id,
    required this.name,
    required this.colorValue,
    required this.references,
    required this.goals,
    required this.workspacePath,
  });

  final String id;
  final String name;
  final int colorValue;
  final List<String> references;
  final List<String> goals;

  /// Physical storage place (a directory). Hidden from the frontend;
  /// shown only as a path inside the project detail sheet.
  final String workspacePath;
}

class AgentJob {
  AgentJob({required this.label, required this.progress});

  final String label;
  final double progress;
}

/// Seed data matching the mock (zong-xing-burauza-motuku-v2).
List<Project> seedProjects() => [
      Project(
        id: 'browser',
        name: '縦型ブラウザ',
        // Neutral silver (#DEDBD2): the default project colour, never blue.
        colorValue: 0xFFDEDBD2,
        references: ['vault/browser/vertical-browser.md', 'docs/ux-notes.md'],
        goals: ['v0 を実機で動かす', 'タブ操作を片手で完結させる'],
        workspacePath: 'vault/browser/vertical-browser',
      ),
      Project(
        id: 'work',
        name: '仕事',
        colorValue: 0xFF8A8580,
        references: ['vault/work/inbox.md'],
        goals: ['調査タブをためない'],
        workspacePath: 'vault/work',
      ),
      Project(
        id: 'personal',
        name: '個人',
        colorValue: 0xFF6B6862,
        references: [],
        goals: [],
        workspacePath: 'vault/personal',
      ),
    ];

List<BrowserTab> seedTabs() => [
      BrowserTab(
        id: 'zen',
        title: 'Zen Browser',
        url: 'https://zen-browser.app',
        pinned: true,
        subpages: [
          SubPage(id: 'main', title: 'メイン', url: 'https://zen-browser.app'),
          SubPage(
              id: 'md',
              title: '要約 MD',
              url: 'https://zen-browser.app/download'),
          SubPage(
              id: 'rel',
              title: '関連',
              url: 'https://zen-browser.app/features'),
        ],
      ),
      BrowserTab(
        id: 'flutter',
        title: 'Flutter documentation',
        url: 'https://docs.flutter.dev',
        state: TabState.unread,
      ),
      BrowserTab(
        id: 'github',
        title: 'vertical-browser',
        url: 'https://github.com/ysk-agent/vertical-browser',
      ),
      BrowserTab(
        id: 'muse',
        title: 'Muse',
        url: 'https://muse.ai',
        state: TabState.loading,
      ),
    ];

List<String> seedHistory() => [
      'Zen Browser — 閉じたタブ',
      'Flutter documentation — 閉じたタブ',
      'Muse — 閉じたタブ',
    ];

/// The tabs behind the seed history entries, keyed by the same
/// display string, so tapping a seed history row restores its tab
/// like a really closed one. The seed tabs duplicate the open seed
/// tabs (same URLs) on purpose: restoring one activates the
/// already-open tab instead of adding a duplicate — see
/// `_restoreHistory`.
Map<String, BrowserTab> seedClosedTabs() => {
      'Zen Browser — 閉じたタブ': BrowserTab(
        id: 'closed-zen',
        title: 'Zen Browser',
        url: 'https://zen-browser.app',
      ),
      'Flutter documentation — 閉じたタブ': BrowserTab(
        id: 'closed-flutter',
        title: 'Flutter documentation',
        url: 'https://docs.flutter.dev',
      ),
      'Muse — 閉じたタブ': BrowserTab(
        id: 'closed-muse',
        title: 'Muse',
        url: 'https://muse.ai',
      ),
    };
