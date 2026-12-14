import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vertical_browser/native_webview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelName = 'dev.moriya.verticalbrowser/native_webview';

  /// The native WebView is owned by MainActivity; in tests there is
  /// no native side, so every call is answered by a mock handler
  /// installed here (same pattern as the old webview performance
  /// tests).
  void mockHandler(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel(channelName),
      handler,
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel(channelName), null);
    });
  }

  test('channel name matches the Kotlin side', () {
    expect(NativeWebView.channelName, channelName);
  });

  test('loadUrl sends tabId and url and returns true', () async {
    var seenTabId = '';
    var seenUrl = '';
    mockHandler((call) async {
      expect(call.method, 'loadUrl');
      seenTabId = call.arguments['tabId'] as String;
      seenUrl = call.arguments['url'] as String;
      return true;
    });

    final ok = await NativeWebView()
        .loadUrl('tab-1', 'https://zen-browser.app');
    expect(ok, isTrue);
    expect(seenTabId, 'tab-1');
    expect(seenUrl, 'https://zen-browser.app');
  });

  test('loadUrl returns false when the native side is missing', () async {
    // No mock handler installed: the call throws
    // MissingPluginException, which loadUrl turns into false.
    final ok =
        await NativeWebView().loadUrl('tab-1', 'https://zen-browser.app');
    expect(ok, isFalse);
  });

  test('showTab returns the native result', () async {
    mockHandler((call) async {
      expect(call.method, 'showTab');
      expect(call.arguments['tabId'], 'tab-1');
      expect(call.arguments['url'], 'https://zen-browser.app');
      return true;
    });
    expect(
      await NativeWebView().showTab('tab-1', 'https://zen-browser.app'),
      isTrue,
    );

    mockHandler((call) async => false);
    expect(
      await NativeWebView().showTab('tab-1', 'https://zen-browser.app'),
      isFalse,
    );
  });

  test('showTab returns false when the native side is missing', () async {
    expect(
      await NativeWebView().showTab('tab-1', 'https://zen-browser.app'),
      isFalse,
    );
  });

  test('destroyTab sends the tab id', () async {
    var seenTabId = '';
    mockHandler((call) async {
      expect(call.method, 'destroyTab');
      seenTabId = call.arguments['tabId'] as String;
      return null;
    });

    await NativeWebView().destroyTab('tab-1');
    expect(seenTabId, 'tab-1');
  });

  test('shareUrl sends the url and returns true', () async {
    var seenUrl = '';
    mockHandler((call) async {
      expect(call.method, 'shareUrl');
      seenUrl = call.arguments['url'] as String;
      return null;
    });

    final ok = await NativeWebView()
        .shareUrl('https://zen-browser.app');
    expect(ok, isTrue);
    expect(seenUrl, 'https://zen-browser.app');
  });

  test('goBack returns the native result', () async {
    mockHandler((call) async {
      expect(call.method, 'goBack');
      return true;
    });
    expect(await NativeWebView().goBack(), isTrue);

    mockHandler((call) async => false);
    expect(await NativeWebView().goBack(), isFalse);
  });

  test('evaluateJavascript returns the raw JSON-encoded result',
      () async {
    mockHandler((call) async {
      expect(call.method, 'evaluateJavascript');
      expect(call.arguments['script'], 'document.title');
      return '"Zen Browser"';
    });

    final result =
        await NativeWebView().evaluateJavascript('document.title');
    expect(result, '"Zen Browser"');
  });

  test('setTouchRegions sends rects and the all-flag', () async {
    Map<String, Object?>? seen;
    mockHandler((call) async {
      expect(call.method, 'setTouchRegions');
      seen = Map<String, Object?>.from(call.arguments as Map);
      return null;
    });

    await NativeWebView().setTouchRegions(
      rects: const [Rect.fromLTWH(0, 900, 40, 64)],
      flutterHandlesAll: false,
    );
    expect(seen?['flutterHandlesAll'], isFalse);
    expect(seen?['rects'], [
      [0.0, 900.0, 40.0, 964.0]
    ]);

    await NativeWebView().setTouchRegions(
      rects: const [],
      flutterHandlesAll: true,
    );
    expect(seen?['flutterHandlesAll'], isTrue);
    expect(seen?['rects'], isEmpty);
  });

  test('setBottomInset sends the inset in logical pixels', () async {
    var seenInset = -1.0;
    mockHandler((call) async {
      expect(call.method, 'setBottomInset');
      seenInset = (call.arguments['inset'] as num).toDouble();
      return null;
    });

    await NativeWebView().setBottomInset(62.0);
    expect(seenInset, 62.0);

    await NativeWebView().setBottomInset(0);
    expect(seenInset, 0.0);
  });

  test('incoming page events fire the Dart callbacks with tab id',
      () async {
    final webView = NativeWebView();
    final started = <String>[];
    final finished = <String>[];
    webView.onPageStarted =
        (tabId, url) => started.add('$tabId:$url');
    webView.onPageFinished =
        (tabId, url) => finished.add('$tabId:$url');

    // Simulate Kotlin invoking a method on Dart: encode the call
    // and feed it to the binary messenger as a platform message.
    const codec = StandardMethodCodec();
    Future<void> sendFromNative(
        String method, String tabId, String url) async {
      final data = codec.encodeMethodCall(
        MethodCall(method, {'tabId': tabId, 'url': url}),
      );
      await TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .handlePlatformMessage(channelName, data, (_) {});
    }

    await sendFromNative(
        'onPageStarted', 'tab-1', 'https://zen-browser.app');
    await sendFromNative(
        'onPageFinished', 'tab-1', 'https://zen-browser.app');
    expect(started, ['tab-1:https://zen-browser.app']);
    expect(finished, ['tab-1:https://zen-browser.app']);
  });
}
