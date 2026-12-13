import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// WebView rendering performance: raises the renderer process
/// priority so the page keeps presenting near the display refresh
/// rate when the phone is busy.
///
/// Measured on moto g05 (2026-12-14): the WebView's SurfaceView
/// layer presented at ~41fps with 13-37ms jitter during a scroll
/// while the display runs at 90Hz and Flutter's UI thread was fine
/// (0% janky) — the renderer was starved for CPU by competing
/// processes. The fix is `WebView.setRendererPriorityPolicy(
/// RENDERER_PRIORITY_BOUND, waivedWhenNotVisible=true)` on the
/// Kotlin side; webview_flutter exposes no such API, so this service
/// drives it through the MethodChannel
/// (`dev.moriya.verticalbrowser/webview`, following the ripgrep
/// channel pattern in MainActivity.kt).
///
/// The call is made after the WebViewWidget is attached (from
/// `_ensureController` via a post-frame callback). If the platform
/// view is not attached yet the Kotlin side returns 0 and this
/// service retries a few times with a short delay.
class WebViewPerformance {
  WebViewPerformance({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel(_channelName);

  static const String _channelName =
      'dev.moriya.verticalbrowser/webview';

  /// Exposed for tests (channel/method name assertions).
  @visibleForTesting
  static String get channelName => _channelName;

  static const String methodName = 'setRendererPriority';

  /// How many times to retry when the platform view is not attached
  /// yet (Kotlin returns 0). Each retry waits [retryDelay].
  static const int maxAttempts = 5;

  static const Duration retryDelay = Duration(milliseconds: 200);

  final MethodChannel _channel;

  /// Asks the Kotlin side to raise the WebView renderer priority.
  /// Returns true once at least one WebView was boosted, false when
  /// no WebView was found after [maxAttempts] tries.
  Future<bool> boostRendererPriority() async {
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      int count;
      try {
        final value = await _channel.invokeMethod<int>(methodName);
        count = value ?? 0;
      } on PlatformException catch (e) {
        debugPrint('VB_WEBVIEW setRendererPriority failed: $e');
        return false;
      }
      if (count > 0) {
        debugPrint(
            'VB_WEBVIEW renderer priority boosted: $count webview(s)');
        return true;
      }
      if (attempt < maxAttempts) {
        await Future<void>.delayed(retryDelay);
      }
    }
    debugPrint(
        'VB_WEBVIEW renderer priority not boosted: no webview found');
    return false;
  }
}
