import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vertical_browser/webview_performance.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelName = 'dev.moriya.verticalbrowser/webview';

  test('channel and method names match the Kotlin side', () {
    expect(WebViewPerformance.channelName, channelName);
    expect(WebViewPerformance.methodName, 'setRendererPriority');
  });

  test('boost returns true on the first call when a webview is found',
      () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel(channelName),
      (MethodCall call) async {
        calls++;
        expect(call.method, 'setRendererPriority');
        return 1;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel(channelName), null);
    });

    final boosted = await WebViewPerformance().boostRendererPriority();
    expect(boosted, isTrue);
    expect(calls, 1);
  });

  test('boost retries when the platform view is not attached yet',
      () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel(channelName),
      (MethodCall call) async {
        calls++;
        // First attempt: no WebView attached yet; second: found.
        return calls == 1 ? 0 : 1;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel(channelName), null);
    });

    final boosted = await WebViewPerformance().boostRendererPriority();
    expect(boosted, isTrue);
    expect(calls, 2);
  });

  test('boost returns false after all retries find no webview',
      () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel(channelName),
      (MethodCall call) async {
        calls++;
        return 0;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel(channelName), null);
    });

    final boosted = await WebViewPerformance().boostRendererPriority();
    expect(boosted, isFalse);
    expect(calls, WebViewPerformance.maxAttempts);
  });
}
