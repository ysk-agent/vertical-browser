import 'package:webview_flutter/webview_flutter.dart';

/// Warms up the WebView so the first tab opens fast.
///
/// A warm [WebViewController] is created at app startup (engine
/// initialised, blank page loaded). When a tab needs a controller it
/// takes the warm one and a fresh warm controller is prepared in the
/// background, so opening a tab never starts from a cold engine.
/// Warm-up is best-effort: if the platform is unavailable, a cold
/// controller is created on demand instead.
///
/// The pool holds at most one spare warm controller: take() replaces
/// the taken one, never accumulates one per tab.
class WebViewWarmPool {
  WebViewController? _warm;
  bool _warming = false;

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

  WebViewController take() {
    final controller = _warm ??
        (WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted));
    _warm = null;
    warm();
    return controller;
  }
}
