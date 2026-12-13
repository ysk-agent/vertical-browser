import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Warms up the WebView so the first tab opens fast.
///
/// A warm [WebViewController] is created at app startup (engine
/// initialised, blank page loaded). When a tab needs a controller it
/// takes the warm one and a fresh warm controller is prepared, so
/// opening a tab never starts from a cold engine. Warm-up is
/// best-effort: if the platform is unavailable, a cold controller is
/// created on demand instead.
///
/// The pool holds at most one spare warm controller: take() replaces
/// the taken one, never accumulates one per tab.
///
/// The spare is rebuilt after a delay, not synchronously inside
/// take(). Rebuilding it inline meant the spare WebView initialised
/// at the exact moment the active tab started loading a page — on a
/// 4GB phone (moto g05) two WebViews initialising at once while a
/// heavy page loads is exactly the jank users feel as "もっさり" inside
/// a tab. The spare is only needed for the *next* tab switch, so
/// rebuilding it [warmDelay] later costs nothing and keeps the load
/// path clean.
class WebViewWarmPool {
  WebViewWarmPool({this.warmDelay = const Duration(seconds: 2)});

  /// Delay before the spare warm controller is rebuilt after a take().
  final Duration warmDelay;

  WebViewController? _warm;
  bool _warming = false;
  Timer? _warmTimer;

  /// Whether a spare warm controller is currently held. Test-only:
  /// lets tests assert the spare is not rebuilt synchronously.
  @visibleForTesting
  bool get hasSpare => _warm != null;

  void warm() {
    if (_warm != null || _warming) return;
    _warming = true;
    try {
      _warm = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..loadRequest(Uri.parse('about:blank'));
    } catch (_) {
      _warm = null;
    } finally {
      _warming = false;
    }
  }

  void _scheduleWarm() {
    _warmTimer?.cancel();
    _warmTimer = Timer(warmDelay, warm);
  }

  WebViewController take() {
    final controller = _warm ??
        (WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted));
    _warm = null;
    // Deferred: the next spare is rebuilt after [warmDelay], so the
    // active tab's page load doesn't compete with a WebView that
    // nobody needs yet. A second take() before the timer fires
    // cancels it and re-schedules, so the spare is never built twice.
    _scheduleWarm();
    return controller;
  }

  /// Drops any pending deferred warm-up (e.g. on dispose).
  void dispose() {
    _warmTimer?.cancel();
    _warmTimer = null;
  }
}
