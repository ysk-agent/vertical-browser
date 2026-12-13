import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertical_browser/main.dart';
import 'package:vertical_browser/search.dart';
import 'package:vertical_browser/widgets/search_button.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('buildGoogleSearchUrl', () {
    test('plain Google search has q and no udm', () {
      final url = buildGoogleSearchUrl('Zen Browser');
      expect(url.host, 'www.google.com');
      expect(url.path, '/search');
      expect(url.queryParameters['q'], 'Zen Browser');
      expect(url.queryParameters.containsKey('udm'), isFalse);
    });

    test('AI Mode adds udm=50', () {
      final url =
          buildGoogleSearchUrl('Zen Browser', mode: SearchMode.aiMode);
      expect(url.queryParameters['q'], 'Zen Browser');
      expect(url.queryParameters['udm'], '50');
    });

    test('web mode never adds udm', () {
      final url =
          buildGoogleSearchUrl('Flutter', mode: SearchMode.web);
      expect(url.queryParameters.containsKey('udm'), isFalse);
    });

    test('query is trimmed and Japanese round-trips', () {
      final url = buildGoogleSearchUrl('  縦型ブラウザ  ',
          mode: SearchMode.aiMode);
      expect(url.queryParameters['q'], '縦型ブラウザ');
      expect(url.queryParameters['udm'], '50');
    });

    test('AI Mode URL is the web URL plus udm=50', () {
      final web = buildGoogleSearchUrl('test');
      final ai = buildGoogleSearchUrl('test', mode: SearchMode.aiMode);
      expect(ai.toString(), '${web.toString()}&udm=50');
    });
  });

  group('SearchHistory', () {
    test('record puts the query first, dedupes, and persists mode',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await SearchHistory.recordTo(prefs, 'Zen Browser', SearchMode.web);
      await SearchHistory.recordTo(prefs, 'Flutter', SearchMode.aiMode);
      await SearchHistory.recordTo(prefs, 'Zen Browser', SearchMode.web);

      expect(SearchHistory.loadFrom(prefs), ['Zen Browser', 'Flutter']);
      expect(SearchHistory.loadModeFrom(prefs), SearchMode.web);
    });

    test('history is capped at 20 entries', () async {
      final prefs = await SharedPreferences.getInstance();
      for (var i = 0; i < 25; i++) {
        await SearchHistory.recordTo(prefs, 'q$i', SearchMode.web);
      }
      final loaded = SearchHistory.loadFrom(prefs);
      expect(loaded.length, SearchHistory.maxEntries);
      expect(loaded.first, 'q24');
      expect(loaded.last, 'q5');
    });

    test('empty queries are not recorded', () async {
      final prefs = await SharedPreferences.getInstance();
      await SearchHistory.recordTo(prefs, '   ', SearchMode.web);
      expect(SearchHistory.loadFrom(prefs), isEmpty);
    });
  });

  group('IosSpringCurve', () {
    test('fast start, smooth settle, no visible overshoot', () {
      const curve = IosSpringCurve();
      expect(curve.transform(0), 0);
      // ~52% in the first 10% of the duration, ~90% by 20%.
      expect(curve.transform(0.1), greaterThan(0.4));
      expect(curve.transform(0.2), greaterThan(0.85));
      // Settles at 1 with only a ~0.6% overshoot — no bounce.
      expect(curve.transform(1), closeTo(1, 0.001));
      for (var i = 0; i <= 20; i++) {
        expect(curve.transform(i / 20), lessThan(1.02));
      }
    });
  });

  group('smart search sheet', () {
    Future<void> pumpSheet(
      WidgetTester tester, {
      String initialQuery = '',
      List<String> history = const [],
      required SmartSearchCallback onSmartSearch,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showSearchSheet(
                  context,
                  initialQuery: initialQuery,
                  initialMode: SearchMode.web,
                  searchHistory: history,
                  onSmartSearch: (q, m) {
                    onSmartSearch(q, m);
                  },
                  onClearHistory: () {},
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Googleで検索'), findsOneWidget);
      expect(find.text('Google検索'), findsOneWidget);
      expect(find.text('AI Mode'), findsOneWidget);
      expect(find.text('検索履歴'), findsOneWidget);
      // The query field takes focus at once, so the keyboard is
      // already up when the panel slides in.
      expect(FocusManager.instance.primaryFocus, isNotNull);
    }

    testWidgets('typing a query and tapping search runs a web search',
        (WidgetTester tester) async {
      String? gotQuery;
      SearchMode? gotMode;
      await pumpSheet(
        tester,
        onSmartSearch: (q, m) {
          gotQuery = q;
          gotMode = m;
        },
      );

      await tester.enterText(
          find.byType(TextField), 'Zen Browser');
      await tester.pump();
      await tester.tap(find.text('検索する'));
      await tester.pumpAndSettle();

      expect(gotQuery, 'Zen Browser');
      expect(gotMode, SearchMode.web);
    });

    testWidgets('AI Mode chip switches the search to udm=50',
        (WidgetTester tester) async {
      String? gotQuery;
      SearchMode? gotMode;
      await pumpSheet(
        tester,
        onSmartSearch: (q, m) {
          gotQuery = q;
          gotMode = m;
        },
      );

      await tester.enterText(find.byType(TextField), '縦型ブラウザ');
      await tester.tap(find.text('AI Mode'));
      await tester.pump();
      expect(find.text('AI Mode で検索'), findsOneWidget);
      expect(find.text('AI Mode で開きます（udm=50）'), findsOneWidget);
      await tester.tap(find.text('AI Mode で検索'));
      await tester.pumpAndSettle();

      expect(gotQuery, '縦型ブラウザ');
      expect(gotMode, SearchMode.aiMode);
    });

    testWidgets('tapping a history entry re-runs that query',
        (WidgetTester tester) async {
      String? gotQuery;
      SearchMode? gotMode;
      await pumpSheet(
        tester,
        history: const ['Flutter', 'Zen Browser'],
        onSmartSearch: (q, m) {
          gotQuery = q;
          gotMode = m;
        },
      );

      await tester.tap(find.text('Flutter'));
      await tester.pumpAndSettle();

      expect(gotQuery, 'Flutter');
      expect(gotMode, SearchMode.web);
    });

    testWidgets('smart search opens as a subpage of the active tab',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: BrowserScreen(enableWebView: false),
        ),
      );
      await tester.pumpAndSettle();

      // Bottom-left search button (magnifier icon).
      await tester.tap(find.byIcon(Icons.search).first);
      await tester.pumpAndSettle();
      expect(find.text('Googleで検索'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Zen Browser');
      // enterText does not rebuild on its own: pump once so the
      // search button (enabled only for a non-empty query) updates
      // before tapping it.
      await tester.pump();
      await tester.tap(find.text('検索する'));
      await tester.pumpAndSettle();

      // The search is a new subpage: the bottom pill now shows the
      // search title, and the placeholder content is the search page.
      expect(find.text('検索: Zen Browser'), findsWidgets);
    });
  });
}
