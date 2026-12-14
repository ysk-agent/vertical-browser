import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The natively-hosted WebViews (v0.1.14 single WebView, v0.1.15
/// pool of 3).
///
/// The WebViews live outside Flutter's view tree: MainActivity owns
/// them, added to the decor view behind the transparent FlutterView,
/// so their frames go straight to SurfaceFlinger while Flutter
/// draws only its small overlay UI. This service is Dart's handle
/// on them, over the MethodChannel
/// `dev.moriya.verticalbrowser/native_webview` (following the ripgrep
/// channel pattern in MainActivity.kt).
///
/// The pool (v0.1.15): at most 3 tabs keep a live WebView, LRU.
/// Switching to a pooled tab is just show/hide, no reload; the
/// 4th tab evicts the least-recently-used WebView, whose tab then
/// reloads from the HTTP cache on return. Inactive pooled WebViews
/// are frozen with `WebView.onPause()` (JS timers and rendering
/// stop, the page stays in memory) and thawed with `onResume()` on
/// show. Freeze does not free RAM — the memory stays allocated —
/// which is why the pool stays at 3.
///
/// Why not webview_flutter: measured on moto g05 (2026-12-14), a
/// WebView inside Flutter's tree (hybrid composition) scrolled a
/// heavy Google search page at ~60fps while a native-only Kotlin app
/// reached ~74fps — even a minimal Flutter app with no overlay UI was
/// capped at ~60fps. The engine's per-frame work for a platform view
/// competes with the WebView renderer on the Helio G81. Hosting the
/// WebView natively removes that work from Flutter's frame pipeline.
///
/// Events from Kotlin arrive on the same channel
/// (`onPageStarted` / `onPageFinished` / `onTitleChanged` /
/// `onUrlChanged`); the BrowserScreen sets the callbacks. The
/// renderer priority (`RENDERER_PRIORITY_BOUND`) is applied by
/// Kotlin at WebView creation, so there is no separate boost call.
class NativeWebView {
  NativeWebView({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(_channelName) {
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  static const String _channelName =
      'dev.moriya.verticalbrowser/native_webview';

  /// Exposed for tests (channel/method name assertions).
  @visibleForTesting
  static String get channelName => _channelName;

  final MethodChannel _channel;

  /// Fired when a navigation starts. The arguments are the tab id
  /// and the URL. Events carry the tab id because a pooled WebView
  /// may finish a load after its tab was switched away from; the
  /// caller ignores events for tabs that are not active.
  void Function(String tabId, String url)? onPageStarted;

  /// Fired when a page finishes loading. The arguments are the tab
  /// id and the URL.
  void Function(String tabId, String url)? onPageFinished;

  /// Fired when the page sets its title. The arguments are the tab
  /// id and the title (empty when the page has none). Logged by the
  /// caller; the tab title itself still comes from the deferred
  /// JavaScript fetch, which catches titles set late by page
  /// scripts.
  void Function(String tabId, String title)? onTitleChanged;

  /// Fired when the visited URL changes (e.g. a link tap navigates
  /// the WebView in place). The arguments are the tab id and the
  /// URL. Logged by the caller; the tab model is not updated for
  /// it, matching the previous webview_flutter behaviour where
  /// in-page navigation stayed inside the WebView.
  void Function(String tabId, String url)? onUrlChanged;

  Future<void> _handleMethodCall(MethodCall call) async {
    final args = call.arguments;
    final tabId =
        args is Map ? args['tabId'] as String? : null;
    final url = args is Map ? args['url'] as String? : null;
    switch (call.method) {
      case 'onPageStarted':
        if (tabId != null && url != null) {
          onPageStarted?.call(tabId, url);
        }
      case 'onPageFinished':
        if (tabId != null && url != null) {
          onPageFinished?.call(tabId, url);
        }
      case 'onTitleChanged':
        final title = args is Map ? args['title'] as String? : null;
        if (tabId != null && title != null) {
          onTitleChanged?.call(tabId, title);
        }
      case 'onUrlChanged':
        if (tabId != null && url != null) {
          onUrlChanged?.call(tabId, url);
        }
    }
  }

  /// Loads [url] into [tabId]'s WebView, creating it first when the
  /// tab has none (evicting the LRU tab when the pool is full) and
  /// showing it. Returns false when the call could not be delivered
  /// (e.g. no native side in tests).
  Future<bool> loadUrl(String tabId, String url) async {
    try {
      await _channel.invokeMethod<void>(
          'loadUrl', {'tabId': tabId, 'url': url});
      return true;
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW loadUrl failed: $e');
      return false;
    }
  }

  /// Shows [tabId]'s WebView when it is pooled and already on
  /// [url]: the switch is instant, no reload. Returns false when
  /// the tab has no WebView or its URL differs — the caller then
  /// falls through to [loadUrl].
  Future<bool> showTab(String tabId, String url) async {
    try {
      return await _channel.invokeMethod<bool>(
              'showTab', {'tabId': tabId, 'url': url}) ??
          false;
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW showTab failed: $e');
      return false;
    }
  }

  /// Evicts [tabId]'s WebView from the pool (a no-op when the tab
  /// has none). Called when a tab is deleted, so the pool slot
  /// frees at once instead of waiting for LRU eviction.
  Future<void> destroyTab(String tabId) async {
    try {
      await _channel.invokeMethod<void>(
          'destroyTab', {'tabId': tabId});
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW destroyTab failed: $e');
    }
  }

  /// Navigates back in the WebView's history. Returns true when it
  /// went back.
  Future<bool> goBack() async {
    try {
      return await _channel.invokeMethod<bool>('goBack') ?? false;
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW goBack failed: $e');
      return false;
    }
  }

  Future<bool> canGoBack() async {
    try {
      return await _channel.invokeMethod<bool>('canGoBack') ?? false;
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW canGoBack failed: $e');
      return false;
    }
  }

  Future<bool> goForward() async {
    try {
      return await _channel.invokeMethod<bool>('goForward') ?? false;
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW goForward failed: $e');
      return false;
    }
  }

  Future<void> reload() async {
    try {
      await _channel.invokeMethod<void>('reload');
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW reload failed: $e');
    }
  }

  /// Evaluates [script] in the page and returns the result as a
  /// string. The native side returns the JSON-encoded value, so a
  /// string result comes back quoted (`"title"`) and a script with
  /// no value returns null. Callers strip the quotes, as the
  /// previous `runJavaScriptReturningResult` callers did.
  Future<String?> evaluateJavascript(String script) async {
    try {
      return await _channel.invokeMethod<String>(
        'evaluateJavascript',
        {'script': script},
      );
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW evaluateJavascript failed: $e');
      return null;
    }
  }

  /// Shares [url] with Android's share sheet (ACTION_SEND). The
  /// native side opens the chooser; no new dependency (share_plus
  /// would do the same Intent underneath). Returns false when the
  /// call could not be delivered.
  Future<bool> shareUrl(String url) async {
    try {
      await _channel.invokeMethod<void>('shareUrl', {'url': url});
      return true;
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW shareUrl failed: $e');
      return false;
    }
  }

  /// Shows or hides the native WebView. Hiding is for opaque routes
  /// pushed on top of the browser (e.g. the settings screen), so
  /// the WebView does not keep rendering behind them.
  Future<void> setVisible(bool visible) async {
    try {
      await _channel.invokeMethod<void>(
        'setVisible',
        {'visible': visible},
      );
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW setVisible failed: $e');
    }
  }

  /// Reserves [logicalPixels] of space at the bottom of the native
  /// WebView (v0.1.16): the WebView is shortened by that much, so a
  /// page's fixed bottom bar renders above the Flutter bottom pill
  /// instead of under it. The page only reflows, never reloads.
  /// 0 while the pill is hidden (sidebar open) or the keyboard is
  /// up, so the page gets the full height above the keyboard.
  Future<void> setBottomInset(double logicalPixels) async {
    try {
      await _channel.invokeMethod<void>(
        'setBottomInset',
        {'inset': logicalPixels},
      );
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW setBottomInset failed: $e');
    }
  }

  /// Reports the screen rects (FlutterView coordinates) of the
  /// small overlay widgets that must receive touches, and whether
  /// Flutter currently owns the whole screen (sidebar, voice modal,
  /// sheet, or a pill popup open). Kotlin routes each gesture at
  /// ACTION_DOWN from this: inside a rect or while Flutter owns the
  /// screen the touch goes to Flutter, otherwise it is dispatched
  /// straight to the native WebView.
  Future<void> setTouchRegions({
    required List<Rect> rects,
    required bool flutterHandlesAll,
  }) async {
    try {
      await _channel.invokeMethod<void>('setTouchRegions', {
        'rects': rects
            .map((r) => [r.left, r.top, r.right, r.bottom])
            .toList(),
        'flutterHandlesAll': flutterHandlesAll,
      });
    } on Exception catch (e) {
      debugPrint('VB_NATIVE_WEBVIEW setTouchRegions failed: $e');
    }
  }
}
