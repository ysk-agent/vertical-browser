package dev.moriya.verticalbrowser

import android.annotation.SuppressLint
import android.graphics.Rect
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.RenderProcessGoneDetail
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts the browser WebView natively, outside Flutter's view tree.
 *
 * Measured on moto g05 (2026-12-14): a WebView inside Flutter's tree
 * (webview_flutter, hybrid composition) scrolled a heavy Google search
 * page at ~60fps while the same page in a native-only Kotlin app
 * reached ~74fps and Brave ~74fps — even a minimal Flutter app with
 * no overlay UI was capped at ~60fps. The Flutter engine's per-frame
 * work (UI thread layer tree, raster thread, vsync submission) runs
 * for every platform-view frame and competes with the WebView
 * renderer for the Helio G81's CPU/GPU. The fix is to take the
 * WebView out of Flutter's compositor: MainActivity owns a single
 * `android.webkit.WebView`, added to the decor view behind the
 * FlutterView, with the FlutterView transparent so the WebView shows
 * through. The WebView's frames then go straight to SurfaceFlinger
 * (the Kotlin probe's 74fps path) while Flutter draws only its small
 * overlay UI — and when that UI is static the engine idles instead
 * of re-compositing a platform view every frame.
 *
 * Two things make this work, and both are load-bearing:
 * - Transparency: [getBackgroundMode] returns transparent (which
 *   switches Flutter to a TextureView + translucent surface) and
 *   `NormalTheme` carries `android:windowIsTranslucent`, so the
 *   window's surface has an alpha channel and the WebView layer
 *   below shows through where Flutter draws nothing.
 * - Touch routing: [FlutterView.onTouchEvent] consumes every touch
 *   and forwards it to the engine, so a native view behind it would
 *   never see a gesture. [dispatchTouchEvent] therefore routes each
 *   gesture at ACTION_DOWN: touches inside a Flutter overlay rect
 *   (reported by Dart) or while a Flutter modal/popup owns the
 *   screen go to Flutter, everything else is dispatched straight to
 *   the WebView. The target is fixed for the whole gesture.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val TAG = "VB_NATIVE_WEBVIEW"
        private const val CHANNEL_NATIVE_WEBVIEW =
            "dev.moriya.verticalbrowser/native_webview"
    }

    /// The single natively-hosted WebView, created once at startup
    /// (warm) and reused across tabs and subpages. Dart drives it
    /// through [CHANNEL_NATIVE_WEBVIEW]; only the active tab's URL is
    /// ever loaded into it.
    private var nativeWebView: WebView? = null

    private var nativeWebViewChannel: MethodChannel? = null

    /// Screen rects (FlutterView coordinates) of the small overlay
    /// widgets that must receive touches (left pill, bottom pill,
    /// search button). Reported by Dart after layout; empty until the
    /// first report arrives, in which case every touch goes to the
    /// WebView (correct for the content area).
    private var flutterTouchRects: List<Rect> = emptyList()

    /// True while a Flutter modal, popup, or the sidebar owns the
    /// screen (sidebar open, voice modal, search/project sheet,
    /// pill drawer or bottom-pill chips open). While set, every
    /// touch goes to Flutter.
    private var flutterHandlesAllTouches = false

    private enum class TouchTarget { FLUTTER, WEBVIEW }

    /// Target of the gesture currently in progress, fixed at
    /// ACTION_DOWN so a gesture never switches target mid-stream.
    private var activeTouchTarget: TouchTarget? = null

    /// Transparent Flutter background: the FlutterView renders into
    /// a translucent TextureView so the native WebView behind it
    /// shows through where Flutter draws nothing. The window
    /// background is also made transparent by the embedding (see
    /// `configureWindowForTransparency`); `NormalTheme` must carry
    /// `android:windowIsTranslucent` for this to work.
    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode {
        return FlutterActivityLaunchConfigs.BackgroundMode.transparent
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Attach after the current traversal, when the FlutterView
        // is already in the content view. Idempotent.
        window.decorView.post { attachNativeWebView() }
    }

    override fun onPause() {
        super.onPause()
        // Pause the WebView's rendering and JS timers while the app
        // is backgrounded so it does not keep working (or playing
        // media) behind other apps.
        nativeWebView?.onPause()
    }

    override fun onResume() {
        super.onResume()
        nativeWebView?.onResume()
        attachNativeWebView()
    }

    override fun onDestroy() {
        destroyNativeWebView()
        super.onDestroy()
    }

    /**
     * Routes every touch gesture. FlutterView consumes all touches
     * it receives, so without this the native WebView behind it
     * would never see a scroll or a link tap. The target is decided
     * once, at ACTION_DOWN, from Dart's reported overlay rects, and
     * kept for the whole gesture.
     */
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        val webView = nativeWebView
        if (webView == null || webView.visibility != View.VISIBLE) {
            return super.dispatchTouchEvent(ev)
        }
        val action = ev.actionMasked
        if (action == MotionEvent.ACTION_DOWN) {
            val index = ev.actionIndex
            // MotionEvent coordinates are physical pixels, but the
            // overlay rects Dart reports are logical pixels
            // (Flutter's coordinate space). Divide by the display
            // density to compare like with like — without this a
            // tap on a small overlay (e.g. the 56px search button)
            // misses its rect and falls through to the WebView.
            val density = resources.displayMetrics.density
            activeTouchTarget =
                if (shouldRouteToFlutter(
                        ev.getX(index) / density,
                        ev.getY(index) / density,
                    )) {
                    TouchTarget.FLUTTER
                } else {
                    TouchTarget.WEBVIEW
                }
        }
        val handled = if (activeTouchTarget == TouchTarget.WEBVIEW) {
            webView.dispatchTouchEvent(ev)
            true
        } else {
            super.dispatchTouchEvent(ev)
        }
        if (action == MotionEvent.ACTION_UP ||
            action == MotionEvent.ACTION_CANCEL
        ) {
            activeTouchTarget = null
        }
        return handled
    }

    private fun shouldRouteToFlutter(x: Float, y: Float): Boolean {
        if (flutterHandlesAllTouches) return true
        val xi = x.toInt()
        val yi = y.toInt()
        for (rect in flutterTouchRects) {
            if (rect.contains(xi, yi)) return true
        }
        return false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val mainHandler = Handler(Looper.getMainLooper())
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.moriya.verticalbrowser/ripgrep",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "workspaceRoot" -> {
                    result.success(RipgrepRunner.workspaceRoot(this).absolutePath)
                }
                "install" -> {
                    // Blocking work goes off the platform thread; the
                    // result is posted back onto it.
                    Thread {
                        try {
                            val version = RipgrepRunner.install(this)
                            mainHandler.post { result.success(version) }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("RG_INSTALL_FAILED", e.message, null)
                            }
                        }
                    }.start()
                }
                "search" -> {
                    val root = call.argument<String>("root")
                    val query = call.argument<String>("query")
                    if (root == null || query == null) {
                        result.error("RG_BAD_ARGS", "root and query are required", null)
                        return@setMethodCallHandler
                    }
                    val maxResults =
                        call.argument<Int>("maxResults")
                            ?: RipgrepRunner.DEFAULT_MAX_RESULTS
                    val timeoutMs =
                        (call.argument<Int>("timeoutMs")
                            ?: RipgrepRunner.DEFAULT_TIMEOUT_MS.toInt()).toLong()
                    Thread {
                        try {
                            val r = RipgrepRunner.search(
                                this, root, query, maxResults, timeoutMs
                            )
                            mainHandler.post {
                                result.success(
                                    mapOf(
                                        "json" to r.jsonLines,
                                        "truncated" to r.truncated,
                                    )
                                )
                            }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("RG_SEARCH_FAILED", e.message, null)
                            }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
        createNativeWebView()
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NATIVE_WEBVIEW,
        )
        nativeWebViewChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "loadUrl" -> {
                    val url = call.argument<String>("url")
                    if (url == null) {
                        result.error("NO_URL", "url is required", null)
                    } else {
                        nativeWebView?.loadUrl(url)
                        result.success(true)
                    }
                }
                "goBack" -> {
                    val webView = nativeWebView
                    if (webView != null && webView.canGoBack()) {
                        webView.goBack()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "canGoBack" -> {
                    result.success(nativeWebView?.canGoBack() ?: false)
                }
                "goForward" -> {
                    val webView = nativeWebView
                    if (webView != null && webView.canGoForward()) {
                        webView.goForward()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "reload" -> {
                    nativeWebView?.reload()
                    result.success(null)
                }
                "evaluateJavascript" -> {
                    val script = call.argument<String>("script")
                    val webView = nativeWebView
                    if (script == null) {
                        result.error("NO_SCRIPT", "script is required", null)
                    } else if (webView == null) {
                        result.error("NO_WEBVIEW", "WebView is not ready", null)
                    } else {
                        // The callback runs on the main thread; the
                        // result is the JSON-encoded script value
                        // (a string comes back quoted, null stays
                        // null) — the Dart side strips the quotes.
                        webView.evaluateJavascript(script) { value ->
                            result.success(value)
                        }
                    }
                }
                "setVisible" -> {
                    val visible = call.argument<Boolean>("visible") ?: true
                    nativeWebView?.visibility =
                        if (visible) View.VISIBLE else View.GONE
                    result.success(null)
                }
                "setTouchRegions" -> {
                    flutterHandlesAllTouches =
                        call.argument<Boolean>("flutterHandlesAll") ?: false
                    val rawRects = call.argument<List<*>>("rects")
                    flutterTouchRects = rawRects?.mapNotNull { item ->
                        val nums = item as? List<*> ?: return@mapNotNull null
                        if (nums.size < 4) return@mapNotNull null
                        val left = (nums[0] as? Number)?.toInt() ?: return@mapNotNull null
                        val top = (nums[1] as? Number)?.toInt() ?: return@mapNotNull null
                        val right = (nums[2] as? Number)?.toInt() ?: return@mapNotNull null
                        val bottom = (nums[3] as? Number)?.toInt() ?: return@mapNotNull null
                        Rect(left, top, right, bottom)
                    } ?: emptyList()
                    Log.i(TAG, "touch regions: all=$flutterHandlesAllTouches " +
                        "density=${resources.displayMetrics.density} " +
                        "rects=$flutterTouchRects")
                    result.success(null)
                }
                "destroy" -> {
                    destroyNativeWebView()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /// Creates the single natively-hosted WebView (once; reused if
    /// the engine is recreated). JavaScript and DOM storage match
    /// the previous webview_flutter setup; link taps navigate in
    /// place (shouldOverrideUrlLoading returns false), exactly as
    /// before. The renderer priority is applied directly at
    /// creation — no view-hierarchy walk is needed any more.
    @SuppressLint("SetJavaScriptEnabled")
    private fun createNativeWebView() {
        if (nativeWebView != null) return
        val webView = WebView(this)
        webView.settings.javaScriptEnabled = true
        webView.settings.domStorageEnabled = true
        webView.setRendererPriorityPolicy(
            WebView.RENDERER_PRIORITY_BOUND,
            true,
        )
        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView,
                request: WebResourceRequest,
            ): Boolean {
                // Links navigate in place, as with webview_flutter.
                return false
            }

            override fun onPageStarted(
                view: WebView,
                url: String,
                favicon: android.graphics.Bitmap?,
            ) {
                nativeWebViewChannel?.invokeMethod(
                    "onPageStarted",
                    mapOf("url" to url),
                )
            }

            override fun onPageFinished(view: WebView, url: String) {
                nativeWebViewChannel?.invokeMethod(
                    "onPageFinished",
                    mapOf("url" to url),
                )
            }

            override fun doUpdateVisitedHistory(
                view: WebView,
                url: String,
                isReload: Boolean,
            ) {
                nativeWebViewChannel?.invokeMethod(
                    "onUrlChanged",
                    mapOf("url" to url),
                )
            }

            override fun onRenderProcessGone(
                view: WebView,
                detail: RenderProcessGoneDetail,
            ): Boolean {
                // The renderer was killed (on this 4GB device usually
                // OOM under memory pressure). Returning false lets
                // Chromium kill the whole app ("wasn't handled by all
                // associated webviews"); returning true keeps the app
                // alive and reloads the page instead. The WebView is
                // blank until the reload finishes.
                Log.i(TAG, "WebView render process gone " +
                    "(didCrash=${detail.didCrash()}), reloading")
                view.reload()
                return true
            }
        }
        webView.webChromeClient = object : WebChromeClient() {
            override fun onReceivedTitle(view: WebView, title: String?) {
                nativeWebViewChannel?.invokeMethod(
                    "onTitleChanged",
                    mapOf("title" to (title ?: "")),
                )
            }
        }
        nativeWebView = webView
        Log.i(TAG, "native WebView created")
    }

    /// Adds the native WebView to the content view at index 0, so it
    /// sits behind the FlutterView. Idempotent: a second call (e.g.
    /// from onResume) is a no-op once it has a parent.
    private fun attachNativeWebView() {
        val webView = nativeWebView ?: return
        if (webView.parent != null) return
        val content = findViewById<ViewGroup>(android.R.id.content) ?: return
        content.addView(
            webView,
            0,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        Log.i(TAG, "native WebView attached behind FlutterView")
    }

    private fun destroyNativeWebView() {
        val webView = nativeWebView ?: return
        nativeWebView = null
        (webView.parent as? ViewGroup)?.removeView(webView)
        webView.destroy()
        Log.i(TAG, "native WebView destroyed")
    }
}
