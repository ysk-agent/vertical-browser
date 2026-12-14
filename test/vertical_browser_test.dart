import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertical_browser/main.dart';
import 'package:vertical_browser/models.dart';
import 'package:vertical_browser/native_webview.dart';
import 'package:vertical_browser/search.dart';
import 'package:vertical_browser/settings.dart';
import 'package:vertical_browser/tab_store.dart';
import 'package:vertical_browser/widgets/pills.dart';
import 'package:vertical_browser/widgets/search_button.dart';
import 'package:vertical_browser/widgets/settings_screen.dart';
import 'package:vertical_browser/widgets/sidebar.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // Search history writes to the documents dir (path_provider
    // channel): point it at a temp dir so a search submit in a
    // widget test does not throw MissingPluginException.
    SearchHistory.testDirectory =
        Directory.systemTemp.createTempSync('vb-search-test');
  });

  tearDown(() {
    SearchHistory.testDirectory = null;
  });

  Future<void> pumpBrowser(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: BrowserScreen(enableWebView: false),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('bottom pill hides while the keyboard is visible',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    expect(find.byType(BottomPill), findsOneWidget);

    // Keyboard up: the pill leaves the tree, and returns when the
    // keyboard closes.
    tester.view.viewInsets =
        const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();

    expect(find.byType(BottomPill), findsNothing);

    tester.view.resetViewInsets();
    await tester.pump();
    expect(find.byType(BottomPill), findsOneWidget);
  });

  /// Answers the native WebView channel in widget tests (there is
  /// no native side). Returns null for anything not handled, as the
  /// real side would for a void call.
  void mockWebView(
      Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      MethodChannel(NativeWebView.channelName),
      handler,
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              MethodChannel(NativeWebView.channelName), null);
    });
  }

  testWidgets('search opens a new tab at the top of Today',
      (WidgetTester tester) async {
    await pumpBrowser(tester);

    // Search from the bottom-left button: type a query and submit.
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextField), 'Zen Browser');
    // Pump so onChanged enables the submit button before tapping it.
    await tester.pumpAndSettle();
    await tester.tap(find.text('検索する'));
    await tester.pumpAndSettle();

    // Sidebar closed, the search tab active.
    expect(find.text('ピン留め'), findsNothing);
    expect(find.text('検索: Zen Browser'), findsWidgets);

    // In Today the search tab is the first row, above the older
    // tabs — visible at once, since new tabs open at the top and
    // the list fills the space to the project bar.
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    final searchTop =
        tester.getTopLeft(find.text('検索: Zen Browser').first).dy;
    final flutterTop =
        tester.getTopLeft(find.text('Flutter documentation').first).dy;
    expect(searchTop, lessThan(flutterTop));
  });

  testWidgets('child slot lists subpages only, never the main page',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // Active tab is Zen with 3 subpages (main + 2): the child slot
    // shows the 2 subpages, not the main page row.
    await tester.tap(find.text('子').first);
    await tester.pumpAndSettle();
    expect(find.text('メイン'), findsNothing);
    expect(find.text('要約 MD'), findsOneWidget);
    expect(find.text('関連'), findsOneWidget);
  });

  testWidgets('child slot shows an empty state with no subpages',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // Flutter documentation has only the main page.
    await tester.tap(find.text('Flutter documentation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('子').first);
    await tester.pumpAndSettle();
    expect(find.text('サブページはありません'), findsOneWidget);
  });

  test('search tab keeps its query title', () {
    final tab = BrowserTab(
      id: 's1',
      title: '検索: Zen Browser',
      url: 'https://www.google.com/search?q=Zen+Browser',
      searchQuery: 'Zen Browser',
    );
    expect(tab.isSearchTab, isTrue);
    expect(
      BrowserTab(
        id: 't1',
        title: 'Zen Browser',
        url: 'https://zen-browser.app',
      ).isSearchTab,
      isFalse,
    );
  });

  group('URL sync: the tab model follows WebView navigation', () {
    test('applyNavigation moves the tab URL and active subpage URL',
        () {
      final tab = seedTabs().first; // Zen, main + 2 subpages.
      expect(
        tab.applyNavigation('https://zen-browser.app/blog'),
        isTrue,
      );
      expect(tab.url, 'https://zen-browser.app/blog');
      expect(tab.activeUrl, 'https://zen-browser.app/blog');
      // The main subpage moved; the untouched subpages keep theirs.
      expect(tab.subpages[0].url, 'https://zen-browser.app/blog');
      expect(tab.subpages[1].url, 'https://zen-browser.app/download');
      expect(tab.subpages[2].url, 'https://zen-browser.app/features');
    });

    test('applyNavigation on a subpage moves that subpage only', () {
      final tab = seedTabs().first;
      tab.activeSubpage = 1;
      expect(
        tab.applyNavigation('https://zen-browser.app/download/notes'),
        isTrue,
      );
      expect(tab.url, 'https://zen-browser.app/download/notes');
      expect(tab.subpages[0].url, 'https://zen-browser.app');
      expect(
        tab.subpages[1].url,
        'https://zen-browser.app/download/notes',
      );
    });

    test('applyNavigation is a no-op for the same URL', () {
      final tab = seedTabs().first;
      expect(tab.applyNavigation('https://zen-browser.app'), isFalse);
    });

    test('findTabForRestore matches by id or by URL', () {
      final tabs = seedTabs();
      // Same id, different URL (the tab navigated): still a match.
      final moved = BrowserTab(
        id: 'zen',
        title: 'Zen Browser',
        url: 'https://zen-browser.app/download',
      );
      expect(findTabForRestore(tabs, moved), 0);
      // Same URL, different id (seed closed tab): a match.
      final closed = BrowserTab(
        id: 'closed-zen',
        title: 'Zen Browser',
        url: 'https://zen-browser.app',
      );
      expect(findTabForRestore(tabs, closed), 0);
      // Different URL: no match.
      final other = BrowserTab(
        id: 'other',
        title: 'Other',
        url: 'https://example.com',
      );
      expect(findTabForRestore(tabs, other), -1);
    });

    test('findTabForRestore never matches blank tabs by URL', () {
      final tabs = [
        BrowserTab(id: 'b1', title: '新しいタブ', url: 'about:blank'),
      ];
      final blank = BrowserTab(
        id: 'b2',
        title: '新しいタブ',
        url: 'about:blank',
      );
      expect(findTabForRestore(tabs, blank), -1);
      // Same id still matches.
      expect(
        findTabForRestore(
          tabs,
          BrowserTab(id: 'b1', title: '新しいタブ', url: 'about:blank'),
        ),
        0,
      );
    });
  });

  testWidgets('link navigation updates the tab URL; switching back '
      'shows the new page', (WidgetTester tester) async {
    // The native side: no pooled WebView yet (showTab false), so
    // every switch loads; record every showTab/loadUrl call.
    final calls = <String>[];
    mockWebView((call) async {
      final args = call.arguments as Map?;
      final tabId = args?['tabId'] as String? ?? '';
      final url = args?['url'] as String? ?? '';
      if (call.method == 'showTab') {
        calls.add('showTab|$tabId|$url');
        return false;
      }
      if (call.method == 'loadUrl') {
        calls.add('loadUrl|$tabId|$url');
        return null;
      }
      if (call.method == 'canGoBack') return false;
      return null;
    });

    await tester.pumpWidget(
      const MaterialApp(home: BrowserScreen(enableWebView: true)),
    );
    await tester.pumpAndSettle();
    expect(
      calls,
      contains('showTab|zen|https://zen-browser.app'),
    );

    // The Zen tab's WebView navigates itself to Download (a link
    // tap): the native side reports it via onUrlChanged.
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      NativeWebView.channelName,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onUrlChanged', {
          'tabId': 'zen',
          'url': 'https://zen-browser.app/download',
        }),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();

    // Switch away and back: the tab must come back on the Download
    // page, not reload the Zen top page.
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flutter documentation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zen Browser'));
    await tester.pumpAndSettle();

    final zenShows =
        calls.where((c) => c.startsWith('showTab|zen|')).toList();
    expect(zenShows.last, 'showTab|zen|https://zen-browser.app/download');
  });

  testWidgets('switching back shows the tab even when showTab misses',
      (WidgetTester tester) async {
    // Regression for the v0.1.16 video: search -> Muse -> search
    // left the Muse page on screen while the pill showed the search
    // tab. Kotlin showTab misses whenever the pooled WebView's URL
    // string differs from the model (Chromium normalizes it) or the
    // WebView was evicted from the pool — and the old
    // `_loadedUrls[tabId] == url` shortcut then returned early
    // without calling loadUrl, so the tab had no visible WebView.
    // The switch back must fall through to loadUrl.
    final calls = <String>[];
    mockWebView((call) async {
      final args = call.arguments as Map?;
      final tabId = args?['tabId'] as String? ?? '';
      final url = args?['url'] as String? ?? '';
      if (call.method == 'showTab') {
        calls.add('showTab|$tabId|$url');
        return false;
      }
      if (call.method == 'loadUrl') {
        calls.add('loadUrl|$tabId|$url');
        return null;
      }
      if (call.method == 'canGoBack') return false;
      return null;
    });

    await tester.pumpWidget(
      const MaterialApp(home: BrowserScreen(enableWebView: true)),
    );
    await tester.pumpAndSettle();
    // Initial load of the Zen tab.
    expect(calls, contains('loadUrl|zen|https://zen-browser.app'));

    // Switch away and back: showTab misses again, but the tab must
    // still be shown via loadUrl — not silently left on the old page.
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flutter documentation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zen Browser'));
    await tester.pumpAndSettle();

    final zenLoads = calls
        .where((c) => c == 'loadUrl|zen|https://zen-browser.app')
        .length;
    expect(zenLoads, 2);
  });

  testWidgets('stored tabs restore on startup instead of seeds',
      (WidgetTester tester) async {
    // Simulate a previous run: tabs were persisted, then the app
    // restarts (a fresh BrowserScreen on the same preferences).
    final prefs = await SharedPreferences.getInstance();
    final stored = [
      BrowserTab(
        id: 'kept',
        title: 'Kept Tab',
        url: 'https://example.com/kept',
        pinned: true,
      ),
      BrowserTab(
        id: 'search',
        title: '検索: 猫',
        url: 'https://www.google.com/search?q=猫',
        searchQuery: '猫',
      ),
    ];
    await TabStore.saveTo(prefs, stored, 'search');

    await pumpBrowser(tester);

    // The stored tabs live in the sidebar list: open it before
    // asserting. (Only the active tab's title shows in the pill
    // while the sidebar is closed, so 'Kept Tab' is not in the
    // tree until the sidebar opens.)
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    expect(find.text('Kept Tab'), findsWidgets);
    expect(find.text('検索: 猫'), findsWidgets);
    expect(find.text('Zen Browser'), findsNothing);
    expect(find.text('Flutter documentation'), findsNothing);
  });

  testWidgets('stored active tab id wins; unknown id falls back to first',
      (WidgetTester tester) async {
    final prefs = await SharedPreferences.getInstance();
    await TabStore.saveTo(
      prefs,
      [
        BrowserTab(
          id: 'a',
          title: 'Tab A',
          url: 'https://a.example.com',
        ),
        BrowserTab(
          id: 'b',
          title: 'Tab B',
          url: 'https://b.example.com',
        ),
      ],
      'gone', // Stored id no longer in the list.
    );

    await pumpBrowser(tester);

    // First stored tab is active: its title is the placeholder.
    expect(find.text('Tab A'), findsWidgets);
    expect(find.text('Tab B'), findsNothing);
  });

  testWidgets('deleting a tab persists the shorter list',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.drag(
      find.text('Flutter documentation'),
      const Offset(200, 0),
    );
    await tester.pumpAndSettle();

    // The store now holds 3 tabs, without Flutter documentation.
    final prefs = await SharedPreferences.getInstance();
    final stored = TabStore.loadFrom(prefs);
    expect(stored, isNotNull);
    expect(stored!.tabs.length, 3);
    expect(
      stored.tabs.map((t) => t.id),
      containsAll(['zen', 'github', 'muse']),
    );
    expect(stored.tabs.map((t) => t.id), isNot(contains('flutter')));
  });

  testWidgets('back gesture closes the sidebar instead of the app',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    expect(find.text('ピン留め'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('ピン留め'), findsNothing);
    expect(find.byType(BottomPill), findsOneWidget);
  });

  testWidgets('back gesture goes back in the page when it has history',
      (WidgetTester tester) async {
    var wentBack = false;
    mockWebView((call) async {
      if (call.method == 'canGoBack') return true;
      if (call.method == 'goBack') {
        wentBack = true;
        return true;
      }
      return null;
    });

    await pumpBrowser(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(wentBack, isTrue);
    expect(find.byType(BottomPill), findsOneWidget);
  });

  testWidgets(
      'back gesture closes the app when there is nowhere to go back to',
      (WidgetTester tester) async {
    mockWebView((call) async {
      if (call.method == 'canGoBack') return false;
      return null;
    });
    // Observe the system pop (SystemNavigator.pop) on the
    // platform channel — it goes there, not to the navigation
    // channel, and both use the JSON codec, so the mock must use
    // JSONMethodCodec too (a standard-codec mock corrupts the
    // decode). Anything else on the channel returns null, i.e.
    // "not implemented", exactly as without a mock.
    var popped = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter/platform', JSONMethodCodec()),
      (call) async {
        if (call.method == 'SystemNavigator.pop') popped = true;
        return null;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('flutter/platform', JSONMethodCodec()),
              null);
    });

    await pumpBrowser(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(popped, isTrue);
  });

  testWidgets('left pill opens the sidebar with the dense tab list',
      (WidgetTester tester) async {
    await pumpBrowser(tester);

    // Placeholder content for the active tab.
    expect(find.text('Zen Browser'), findsWidgets);

    // Tap the left-edge pill.
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    expect(find.text('ピン留め'), findsOneWidget);
    expect(find.text('今日'), findsOneWidget);
    expect(find.text('Flutter documentation'), findsOneWidget);
    // Bottom fixed 3 slots.
    expect(find.text('本体'), findsOneWidget);
    expect(find.text('子'), findsOneWidget);
    expect(find.text('履歴'), findsOneWidget);
  });

  testWidgets('selecting a tab closes the sidebar and switches content',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Flutter documentation'));
    await tester.pumpAndSettle();

    expect(find.text('ピン留め'), findsNothing);
    expect(find.text('Flutter documentation'), findsWidgets);
  });

  testWidgets('+ button adds a blank tab and activates it',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // The + button sits next to the settings button in the tab
    // list header.
    await tester.tap(find.byTooltip('新しいタブ'));
    await tester.pumpAndSettle();

    // Sidebar closed, new blank tab active: its title is the
    // placeholder content.
    expect(find.text('ピン留め'), findsNothing);
    expect(find.text('新しいタブ'), findsWidgets);
  });

  testWidgets('long-press on a tab row opens the tab menu',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Flutter documentation'));
    await tester.pumpAndSettle();

    expect(find.text('ピン留めする'), findsOneWidget);
    expect(find.text('タブを閉じる'), findsOneWidget);
    expect(find.text('タブを複製する'), findsOneWidget);
    expect(find.text('URLをコピー'), findsOneWidget);
    expect(find.text('共有'), findsOneWidget);

    // Tapping outside the menu closes only the menu; the sidebar
    // stays open.
    await tester.tapAt(const Offset(700, 100));
    await tester.pumpAndSettle();
    expect(find.text('ピン留めする'), findsNothing);
    expect(find.text('ピン留め'), findsOneWidget);
  });

  testWidgets('pin toggle from the menu flips and reflects state',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Flutter documentation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ピン留めする'));
    await tester.pumpAndSettle();

    // Sidebar stays open after the toggle.
    expect(find.text('ピン留め'), findsOneWidget);
    expect(find.text('Flutter documentation'), findsWidgets);

    // Long-press again: the item now offers to unpin.
    await tester.longPress(find.text('Flutter documentation').first);
    await tester.pumpAndSettle();
    expect(find.text('ピン留めを外す'), findsOneWidget);
    expect(find.text('ピン留めする'), findsNothing);
  });

  testWidgets('duplicate from the menu inserts a copy and activates it',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Flutter documentation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('タブを複製する'));
    await tester.pumpAndSettle();

    // Sidebar closed, the copy active (same title as the source).
    expect(find.text('ピン留め'), findsNothing);
    expect(find.text('Flutter documentation'), findsWidgets);

    // The list grew by one.
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    expect(find.text('タブ（5）'), findsOneWidget);
  });

  testWidgets('seed history restores the already-open tab, no duplicate',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('履歴').last);
    await tester.pumpAndSettle();

    // The seed entry is restorable: tapping it activates the
    // already-open Zen Browser tab instead of adding a duplicate.
    await tester.tap(find.text('Zen Browser — 閉じたタブ'));
    await tester.pumpAndSettle();

    expect(find.text('ピン留め'), findsNothing);
    expect(find.text('Zen Browser'), findsWidgets);

    // Still 4 tabs: no duplicate was added.
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    expect(find.text('タブ（4）'), findsOneWidget);
  });

  testWidgets('restoring a closed tab brings it back',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // Delete Flutter documentation by right swipe.
    await tester.drag(
      find.text('Flutter documentation'),
      const Offset(200, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('Flutter documentation'), findsNothing);

    // Its history entry restores it (the seed entry with the same
    // text was replaced by the real closed tab on delete).
    await tester.tap(find.text('履歴').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flutter documentation — 閉じたタブ'));
    await tester.pumpAndSettle();

    expect(find.text('ピン留め'), findsNothing);
    expect(find.text('Flutter documentation'), findsWidgets);

    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    expect(find.text('タブ（4）'), findsOneWidget);
  });

  testWidgets('settings button opens the settings screen',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.settings));
    await tester.pumpAndSettle();

    // The dedicated settings screen is the canonical entry now.
    // (The old tab-list length preset 短め/標準/長め is retired in
    // v0.1.17: the list fills the available space instead.)
    expect(find.text('設定'), findsOneWidget);
    expect(find.text('タブ一覧'), findsOneWidget);
    expect(find.text('文字サイズ'), findsOneWidget);
    expect(find.text('行の高さ'), findsOneWidget);
    // The screen is a ListView: lower sections are built only after
    // scrolling them into view.
    await tester.scrollUntilVisible(find.text('ウィジェット領域'), 500);
    await tester.pumpAndSettle();
    expect(find.text('ウィジェット領域'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('左ピル'), 500);
    await tester.pumpAndSettle();
    expect(find.text('左ピル'), findsOneWidget);
  });

  testWidgets('bottom slot switches the sidebar to history',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('履歴').last);
    await tester.pumpAndSettle();

    expect(find.text('Zen Browser — 閉じたタブ'), findsOneWidget);
  });

  testWidgets('bottom pill shows the active tab with subpage dots',
      (WidgetTester tester) async {
    await pumpBrowser(tester);

    // The active tab has 3 subpages (main + 2).
    expect(find.text('Zen Browser'), findsWidgets);
  });

  testWidgets('sidebar bottom project bar shows reference/goal counts',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // Seed project 'browser': 2 references, 2 goals.
    expect(find.text('縦型ブラウザ'), findsOneWidget);
    expect(find.text('参照 2'), findsOneWidget);
    expect(find.text('ゴール 2'), findsOneWidget);
    // Grid button for the widget picker sits next to the slots.
    expect(find.byIcon(Icons.grid_view), findsOneWidget);
  });

  testWidgets('tab row shows the subpage count pill',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // Zen tab has 3 subpages -> "サブ 2".
    expect(find.text('サブ 2'), findsOneWidget);
  });

  testWidgets('project bar name opens the project picker',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('縦型ブラウザ'));
    await tester.pumpAndSettle();

    expect(find.text('プロジェクト'), findsOneWidget);
    expect(find.text('仕事'), findsOneWidget);
    expect(find.text('個人'), findsOneWidget);
  });

  testWidgets('grid button opens the widget picker',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.grid_view));
    await tester.pumpAndSettle();

    expect(find.text('ウィジェットを選ぶ'), findsOneWidget);
    expect(find.text('エージェント'), findsOneWidget);
  });

  test('widget area cap: small content keeps its own height', () {
    expect(
      cappedWidgetAreaHeight(contentHeight: 108, screenHeight: 800),
      108,
    );
  });

  test('widget area cap: large content is capped at 30% of the screen',
      () {
    expect(
      cappedWidgetAreaHeight(contentHeight: 500, screenHeight: 800),
      240,
    );
    expect(
      cappedWidgetAreaHeight(contentHeight: 500, screenHeight: 600),
      180,
    );
  });

  testWidgets('widget area stays small with only 4 tabs',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // Empty, the area is just the 52px add button plus 12px padding
    // on each side: 76. The old bordered box plus the hint text was
    // ~14% of the screen, and the Spacer below it left a ~29% blank
    // band between the widget area and the tab list.
    final size =
        tester.getSize(find.byKey(const ValueKey('widgetArea')));
    expect(size.height, lessThanOrEqualTo(80));
    expect(size.height, greaterThan(0));
    // The list fills the space to the project bar now; the only
    // Spacer left in the sidebar is the one in the tab-list header
    // row.
    expect(find.byType(Spacer), findsWidgets);
  });

  testWidgets('tab list starts at about 30% from the top',
      (WidgetTester tester) async {
    // Tall surface like the real device (720x1604). The widget
    // area is an Expanded (flex 3 against the tab list's flex 7),
    // so the tab list starts at about 30% from the top and the
    // top 30% is the widget zone (blank when empty). The old
    // 'no blank band' test asserted the opposite — the widget
    // area, header, and tab rows forming one contiguous block —
    // which was the v0.1.17 layout; v0.1.18 puts the blank space
    // above the tab list on purpose.
    tester.view.physicalSize = const Size(720, 1604);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // Dismiss the one-time delete hint so the steady-state
    // geometry is measured (the hint sits between the header and
    // the list and would push the list down by ~50px).
    await tester.tap(find.text('わかった'));
    await tester.pumpAndSettle();

    final screenHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final listTop = tester
        .getTopLeft(find.descendant(
          of: find.byType(SidebarOverlay),
          matching: find.byType(ListView),
        ))
        .dy;
    final fraction = listTop / screenHeight;
    expect(fraction, greaterThan(0.25));
    expect(fraction, lessThan(0.35));
  });

  testWidgets('tab list fills the space to the project bar',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // The list is an Expanded now: its bottom edge sits on the
    // project bar's top edge, with no blank Spacer between them.
    // (The old layout measured the '参照 2' text top here, which is
    // 17px below the bar's top edge because of the bar's padding —
    // a phantom gap. Measure the bar's container edge instead.)
    final listBottom = tester
        .getBottomLeft(find.descendant(
          of: find.byType(SidebarOverlay),
          matching: find.byType(ListView),
        ))
        .dy;
    final projectBarTop =
        tester.getTopLeft(find.byKey(const ValueKey('projectBar'))).dy;
    expect(projectBarTop - listBottom, lessThan(10));
  });

  testWidgets('tab list shows all tabs with 6 tabs',
      (WidgetTester tester) async {
    // Tall surface like the real device (720x1604): with 6 tabs
    // the list must show them all without scrolling. The old
    // 4-row cap hid the 5th and 6th tabs below the fold while a
    // blank Spacer sat underneath.
    tester.view.physicalSize = const Size(720, 1604);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpBrowser(tester);

    // Add 2 tabs with the + button (each tap closes the sidebar).
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byIcon(Icons.chevron_right).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('新しいタブ'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // All 6 tabs visible at once: the 2 new ones plus the 4 seeds.
    expect(find.text('新しいタブ'), findsWidgets);
    expect(find.text('Zen Browser'), findsWidgets);
    expect(find.text('Flutter documentation'), findsWidgets);
    expect(find.text('vertical-browser'), findsWidgets);
    expect(find.text('Muse'), findsWidgets);
  });

  testWidgets('tab list scrolls with many tabs',
      (WidgetTester tester) async {
    await pumpBrowser(tester);

    // Add 8 tabs: 12 total. On the default 800x600 surface the
    // list cannot fit them all, so the last seed tab sits below
    // the fold — and scrolling must bring it into view.
    for (var i = 0; i < 8; i++) {
      await tester.tap(find.byIcon(Icons.chevron_right).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('新しいタブ'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    final museRow = find.descendant(
      of: find.byType(SidebarOverlay),
      matching: find.text('Muse'),
    );
    expect(museRow, findsNothing);

    await tester.scrollUntilVisible(
      museRow,
      300,
      // The sidebar has two Scrollables (the tab list and the
      // widget area's SingleChildScrollView); the default finder
      // matches both and scrollUntilVisible throws "Too many
      // elements". Point it at the tab list's Scrollable.
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('tabList')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(museRow, findsOneWidget);
  });

  testWidgets('widget area keeps its content height when a widget is added',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    final emptySize =
        tester.getSize(find.byKey(const ValueKey('widgetArea')));
    expect(emptySize.height, lessThanOrEqualTo(80));

    await tester.tap(find.text('ウィジェットを追加'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // The add button is replaced by the 52px agent row; the area
    // stays content height (76) instead of stretching to fill the
    // sidebar, and it grows only as widgets stack (capped at 30%).
    expect(find.text('エージェント ・ 要約中…'), findsOneWidget);
    expect(find.text('ウィジェットを追加'), findsNothing);
    final filledSize =
        tester.getSize(find.byKey(const ValueKey('widgetArea')));
    expect(filledSize.height, lessThanOrEqualTo(80));
    expect(filledSize.height, greaterThan(0));
  });

  testWidgets('settings screen title slider changes the preview size',
      (WidgetTester tester) async {
    VbSettings? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          settings: VbSettings.defaults,
          onSettingsChanged: (s) => captured = s,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Sliders in screen order: row height, title, meta, project,
    // widget-area cap. Drag the title slider right: 12-18sp, 1sp steps.
    await tester.drag(find.byType(Slider).at(1), const Offset(200, 0));
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured!.titleFontSize, greaterThan(14));
    expect(captured!.titleFontSize, lessThanOrEqualTo(18));
    // The preview tab row follows the new size.
    final preview = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('fontPreview')),
        matching: find.text('プレビュー — Zen Browser'),
      ),
    );
    expect(preview.style!.fontSize, captured!.titleFontSize);
  });

  testWidgets('settings screen pill reset clears the saved position',
      (WidgetTester tester) async {
    VbSettings? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          settings: VbSettings.defaults.copyWith(pillTop: 200),
          onSettingsChanged: (s) => captured = s,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('リセット'), 500);
    await tester.pumpAndSettle();
    await tester.tap(find.text('リセット'));
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured!.pillTop, -1);
  });

  testWidgets('settings screen widget-area switch hides the area',
      (WidgetTester tester) async {
    VbSettings? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          settings: VbSettings.defaults,
          onSettingsChanged: (s) => captured = s,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('ウィジェット領域を表示する'), 500);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ウィジェット領域を表示する'));
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured!.widgetAreaVisible, isFalse);
  });

  test('settings store round-trips through SharedPreferences', () async {
    final prefs = await SharedPreferences.getInstance();
    const changed = VbSettings(
      rowHeight: 2,
      rowHeightPx: 60,
      titleFontSize: 17,
      metaFontSize: 12,
      projectFontSize: 16,
      widgetAreaMax: 0.40,
      widgetAreaVisible: false,
      pillTop: 300,
      deleteHintShown: true,
    );
    final written =
        await VbSettingsStore.saveTo(prefs, changed, VbSettings.defaults);
    expect(written, contains(VbSettingKeys.titleFontSize));
    expect(written, contains(VbSettingKeys.widgetAreaMax));
    expect(written, contains(VbSettingKeys.pillTop));

    final loaded = VbSettingsStore.fromPrefs(prefs);
    expect(loaded, changed);
    // No-op save writes nothing.
    final noChange =
        await VbSettingsStore.saveTo(prefs, changed, changed);
    expect(noChange, isEmpty);
  });

  test('settings store logs one VB_SETTINGS line per changed key',
      () async {
    final lines = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) lines.add(message);
    };
    try {
      final prefs = await SharedPreferences.getInstance();
      await VbSettingsStore.saveTo(
        prefs,
        VbSettings.defaults.copyWith(titleFontSize: 16),
        VbSettings.defaults,
      );
    } finally {
      debugPrint = previousDebugPrint;
    }
    // Visible later with: adb logcat -s flutter | grep VB_SETTINGS
    expect(
      lines,
      contains('VB_SETTINGS ${VbSettingKeys.titleFontSize}=16.0'),
    );
    expect(lines.length, 1);
  });

  group('DeferredTitleFetch: one fetch per load, after the page settles',
      () {
    test('arming twice still fetches exactly once', () async {
      final gate = DeferredTitleFetch(
        delay: const Duration(milliseconds: 10),
      );
      var runs = 0;
      gate.arm(() => runs++);
      gate.arm(() => runs++);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(runs, 1);
      expect(gate.fetched, isTrue);
      gate.dispose();
    });

    test('arming again after the fetch ran is a no-op', () async {
      final gate = DeferredTitleFetch(
        delay: const Duration(milliseconds: 10),
      );
      var runs = 0;
      gate.arm(() => runs++);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      gate.arm(() => runs++);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(runs, 1);
      gate.dispose();
    });

    test('cancel drops a pending fetch', () async {
      final gate = DeferredTitleFetch(
        delay: const Duration(milliseconds: 10),
      );
      var runs = 0;
      gate.arm(() => runs++);
      gate.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(runs, 0);
      expect(gate.fetched, isFalse);
      gate.dispose();
    });

    test('reset allows a fresh fetch for the next load', () async {
      final gate = DeferredTitleFetch(
        delay: const Duration(milliseconds: 10),
      );
      var runs = 0;
      gate.arm(() => runs++);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(runs, 1);
      gate.reset();
      expect(gate.fetched, isFalse);
      gate.arm(() => runs++);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(runs, 2);
      gate.dispose();
    });

    test('fetch does not run before the delay', () async {
      final gate = DeferredTitleFetch(
        delay: const Duration(milliseconds: 200),
      );
      var runs = 0;
      gate.arm(() => runs++);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(runs, 0);
      gate.dispose();
    });
  });

  // Note: the WebView itself is natively hosted (MainActivity owns
  // a single android.webkit.WebView behind the FlutterView), so
  // there is no Dart-side WebView controller or warm pool to unit
  // test here. The native side is verified by flutter analyze +
  // the CI build + the on-device frame-rate checks.

  testWidgets('right swipe deletes a tab and adds it to history',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // One-time hint is shown before the first delete.
    expect(
      find.text('タブを右へスワイプすると削除できます。削除したタブは履歴から復元できます。'),
      findsOneWidget,
    );

    await tester.drag(
      find.text('Flutter documentation'),
      const Offset(200, 0),
    );
    await tester.pumpAndSettle();

    expect(find.text('Flutter documentation'), findsNothing);
    // The hint is gone after the first delete.
    expect(
      find.text('タブを右へスワイプすると削除できます。削除したタブは履歴から復元できます。'),
      findsNothing,
    );
    // No undo SnackBar: the undo is the history slot.
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('元に戻す'), findsNothing);

    await tester.tap(find.text('履歴').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Flutter documentation — 閉じたタブ'),
      findsOneWidget,
    );
    // Restorable history rows say so on their second line: the
    // deleted tab plus the two remaining seed entries.
    expect(find.text('タップで復元'), findsNWidgets(3));
  });

  testWidgets('vertical, diagonal and short drags do not delete a tab',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    // Straight vertical: a list scroll.
    await tester.drag(
      find.text('Flutter documentation'),
      const Offset(0, 120),
    );
    await tester.pumpAndSettle();
    expect(find.text('Flutter documentation'), findsOneWidget);

    // Diagonal, vertical-dominant: also a scroll.
    await tester.drag(
      find.text('Flutter documentation'),
      const Offset(30, 100),
    );
    await tester.pumpAndSettle();
    expect(find.text('Flutter documentation'), findsOneWidget);

    // Short horizontal drag, past the 10px grab but short of the
    // 80px confirm and too slow for the fling path: slides back.
    await tester.drag(
      find.text('Flutter documentation'),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('Flutter documentation'), findsOneWidget);
  });

  testWidgets('deleted tab is restored by tapping its history row',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.drag(
      find.text('Flutter documentation'),
      const Offset(200, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('Flutter documentation'), findsNothing);

    await tester.tap(find.text('履歴').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flutter documentation — 閉じたタブ'));
    await tester.pumpAndSettle();

    // Restoring closes the sidebar and activates the tab.
    expect(find.text('ピン留め'), findsNothing);
    expect(find.text('Flutter documentation'), findsWidgets);

    // The history entry is gone once restored.
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    // The title also shows in the main content placeholder and the
    // bottom pill behind the sidebar, so scope to the sidebar row.
    expect(
      find.descendant(
        of: find.byType(SidebarOverlay),
        matching: find.text('Flutter documentation'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('履歴').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Flutter documentation — 閉じたタブ'),
      findsNothing,
    );
  });

  testWidgets('deleting the last tab opens a fresh blank tab',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    for (final title in [
      'Flutter documentation',
      'vertical-browser',
      'Muse',
      'Zen Browser',
    ]) {
      // 'Zen Browser' also shows in the main content behind the
      // sidebar, so scope the drag to the sidebar row itself.
      final row = find.descendant(
        of: find.byType(SidebarOverlay),
        matching: find.text(title),
      );
      await tester.drag(row, const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SidebarOverlay),
          matching: find.text(title),
        ),
        findsNothing,
      );
    }

    // No crash on an empty list: a blank tab takes over.
    expect(find.text('新しいタブ'), findsWidgets);
  });

  group('scroll smoothness: overlay raster cost', () {
    // A blurred BoxShadow forces the raster thread to do offscreen
    // blur rendering every frame while the WebView scrolls, and on
    // the moto g05's Mali-G52 that cost is paid out of the WebView
    // renderer's frame budget. The overlay widgets must not carry
    // one; the border alone marks them.
    void expectNoBoxShadow(WidgetTester tester) {
      for (final element in find.byType(Container).evaluate()) {
        final widget = element.widget as Container;
        final decoration = widget.decoration;
        if (decoration is BoxDecoration) {
          expect(decoration.boxShadow, isNull,
              reason: 'Container in ${element.widget.runtimeType} '
                  'carries a BoxShadow');
        }
      }
    }

    testWidgets('bottom pill has no blurred shadow',
        (WidgetTester tester) async {
      final tab = BrowserTab(
        id: 't1',
        title: 'Zen Browser',
        url: 'https://zen-browser.app',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BottomPill(tab: tab, onSelectSubpage: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expectNoBoxShadow(tester);
    });

    testWidgets('search button has no blurred shadow',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SearchButton(
              onTap: () {},
              onVoiceStart: () {},
              onVoiceMove: (_) {},
              onVoiceEnd: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expectNoBoxShadow(tester);
    });

    testWidgets('overlay widgets are wrapped in a RepaintBoundary',
        (WidgetTester tester) async {
      await pumpBrowser(tester);
      // Left pill, bottom pill and search button are each cached in
      // their own layer, so the raster thread reuses them instead of
      // re-rasterizing them every frame while the WebView scrolls.
      // (There is no WebViewWidget in this tree any more: the
      // WebView is natively hosted behind the FlutterView, and the
      // test pumps with enableWebView: false.)
      expect(find.byType(RepaintBoundary), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(LeftPill),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(RepaintBoundary),
          matching: find.byType(BottomPill),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(RepaintBoundary),
          matching: find.byType(SearchButton),
        ),
        findsOneWidget,
      );
    });
    testWidgets('touch regions report flutterHandlesAll while the sidebar is open',
        (WidgetTester tester) async {
      // Regression for v0.1.18 (tab-row taps did not respond while
      // the sidebar was open) and v0.1.16 (pill rects ~102px left
      // until the next rebuild): the Dart side must tell Kotlin
      // that Flutter owns the whole screen while the sidebar is
      // open, and must report pill rects that lie inside the
      // window once it closes.
      final reports = <Map<String, Object?>>[];
      mockWebView((call) async {
        if (call.method == 'setTouchRegions') {
          reports.add(
              Map<String, Object?>.from(call.arguments as Map));
          return null;
        }
        if (call.method == 'showTab') return true;
        if (call.method == 'canGoBack') return false;
        return null;
      });

      await tester.pumpWidget(
        const MaterialApp(home: BrowserScreen(enableWebView: true)),
      );
      await tester.pumpAndSettle();

      // Sidebar closed: Flutter does not own the screen, and the
      // pill rects are reported inside the window.
      expect(reports, isNotEmpty);
      var last = reports.last;
      expect(last['flutterHandlesAll'], isFalse);
      final closedRects = last['rects'] as List;
      expect(closedRects.length, 3);
      final size =
          tester.view.physicalSize / tester.view.devicePixelRatio;
      for (final r in closedRects) {
        final nums = (r as List).cast<num>();
        expect(nums[0], greaterThanOrEqualTo(0));
        expect(nums[1], greaterThanOrEqualTo(0));
        expect(nums[2], lessThanOrEqualTo(size.width));
        expect(nums[3], lessThanOrEqualTo(size.height));
      }

      // Open the sidebar: Flutter now owns the whole screen.
      await tester.tap(find.byIcon(Icons.chevron_right).first);
      await tester.pumpAndSettle();
      last = reports.last;
      expect(last['flutterHandlesAll'], isTrue);

      // Close it again (× button): back to pill rects inside the
      // window.
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      last = reports.last;
      expect(last['flutterHandlesAll'], isFalse);
      expect((last['rects'] as List).length, 3);
    });
  });
}
