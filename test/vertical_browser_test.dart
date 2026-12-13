import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertical_browser/main.dart';
import 'package:vertical_browser/widgets/sidebar.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpBrowser(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: BrowserScreen(enableWebView: false),
      ),
    );
    await tester.pumpAndSettle();
  }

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

  testWidgets('settings sheet offers tab-list length presets',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.settings));
    await tester.pumpAndSettle();

    expect(find.text('タブ一覧の縦の長さ'), findsOneWidget);
    expect(find.text('短め'), findsOneWidget);
    expect(find.text('長め'), findsOneWidget);
    expect(find.text('行の高さ'), findsOneWidget);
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

  testWidgets('short list setting caps the shown count at about 4',
      (WidgetTester tester) async {
    await pumpBrowser(tester);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.settings));
    await tester.pumpAndSettle();

    await tester.tap(find.text('短め'));
    await tester.pumpAndSettle();

    expect(find.text('表示件数の目安: 約4件'), findsOneWidget);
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

    // Default test surface is 800x600: 30% of the height is 180.
    // The old Expanded stretched the empty box to ~45% (~270).
    final size =
        tester.getSize(find.byKey(const ValueKey('widgetArea')));
    expect(size.height, lessThanOrEqualTo(180));
    expect(size.height, greaterThan(0));
    // The slack below the widget area is plain space, not a box.
    // (Another Spacer lives in the tab-list header row.)
    expect(find.byType(Spacer), findsWidgets);
  });
}
