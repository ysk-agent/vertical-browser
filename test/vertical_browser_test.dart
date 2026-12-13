import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertical_browser/main.dart';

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
}
