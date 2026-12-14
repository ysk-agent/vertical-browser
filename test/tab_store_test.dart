import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertical_browser/models.dart';
import 'package:vertical_browser/tab_store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('tab JSON round-trips, including search tabs and subpages', () {
    final tab = BrowserTab(
      id: 's1',
      title: '検索: Zen Browser',
      url: 'https://www.google.com/search?q=Zen+Browser',
      searchQuery: 'Zen Browser',
      pinned: true,
      state: TabState.unread,
      subpages: [
        SubPage(
          id: 'main',
          title: 'メイン',
          url: 'https://www.google.com/search?q=Zen+Browser',
        ),
        SubPage(
          id: 'sub',
          title: '結果',
          url: 'https://example.com/result',
        ),
      ],
      activeSubpage: 1,
    );
    final back = BrowserTab.fromJson(tab.toJson());
    expect(back, isNotNull);
    expect(back!.id, 's1');
    expect(back.title, '検索: Zen Browser');
    expect(back.url, 'https://www.google.com/search?q=Zen+Browser');
    expect(back.searchQuery, 'Zen Browser');
    expect(back.isSearchTab, isTrue);
    expect(back.pinned, isTrue);
    expect(back.state, TabState.unread);
    expect(back.subpages.length, 2);
    expect(back.subpages[1].url, 'https://example.com/result');
    expect(back.activeSubpage, 1);
    expect(back.activeUrl, 'https://example.com/result');
  });

  test('fromJson returns null without id or URL', () {
    expect(BrowserTab.fromJson({'title': 'x'}), isNull);
    expect(BrowserTab.fromJson({'id': 'x'}), isNull);
    expect(BrowserTab.fromJson({'id': 1, 'url': 'https://x'}), isNull);
  });

  test('fromJson falls back for unknown state and bad subpage index',
      () {
    final tab = BrowserTab.fromJson({
      'id': 't',
      'title': 'T',
      'url': 'https://example.com',
      'state': 'no-such-state',
      'activeSubpage': 99,
    });
    expect(tab, isNotNull);
    expect(tab!.state, TabState.loaded);
    expect(tab.activeSubpage, 0);
    expect(tab.subpages.length, 1);
    expect(tab.subpages.first.url, 'https://example.com');
  });

  test('store round-trips tabs and the active id', () async {
    final prefs = await SharedPreferences.getInstance();
    final tabs = seedTabs();
    await TabStore.saveTo(prefs, tabs, 'github');
    final loaded = TabStore.loadFrom(prefs);
    expect(loaded, isNotNull);
    expect(loaded!.tabs.length, tabs.length);
    expect(loaded.activeTabId, 'github');
    expect(loaded.tabs.first.id, 'zen');
    expect(loaded.tabs.first.pinned, isTrue);
    expect(loaded.tabs.first.subpages.length, 3);
    expect(loaded.tabs.first.activeSubpage, 0);
  });

  test('store loads null when nothing was saved', () async {
    final prefs = await SharedPreferences.getInstance();
    expect(TabStore.loadFrom(prefs), isNull);
  });

  test('store loads null for corrupt, wrong-version, or empty docs',
      () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(TabStore.key, 'not json at all');
    expect(TabStore.loadFrom(prefs), isNull);
    await prefs.setString(
        TabStore.key, '{"version":99,"tabs":[]}');
    expect(TabStore.loadFrom(prefs), isNull);
    await prefs.setString(
        TabStore.key, '{"version":1,"tabs":[]}');
    expect(TabStore.loadFrom(prefs), isNull);
    await prefs.setString(
        TabStore.key, '{"version":1,"tabs":[{"id":"x"}]}');
    expect(TabStore.loadFrom(prefs), isNull);
  });

  test('store skips unparsable tabs but keeps the rest', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(TabStore.key,
        '{"version":1,"activeTabId":"good","tabs":['
        '{"id":"bad"},'
        '{"id":"good","title":"Good","url":"https://example.com"}]}');
    final loaded = TabStore.loadFrom(prefs);
    expect(loaded, isNotNull);
    expect(loaded!.tabs.length, 1);
    expect(loaded.tabs.first.id, 'good');
    expect(loaded.activeTabId, 'good');
  });
}
