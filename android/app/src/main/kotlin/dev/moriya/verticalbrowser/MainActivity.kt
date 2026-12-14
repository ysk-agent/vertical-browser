package dev.moriya.verticalbrowser

import android.annotation.SuppressLint
import android.content.Intent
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
import kotlin.math.roundToInt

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
 * WebView out of Flutter's compositor: MainActivity owns the
 * browser WebViews, added to the decor view behind the
 * FlutterView, with the FlutterView transparent so the WebView
 * shows through. Each WebView's frames then go straight to
 * SurfaceFlinger (the Kotlin probe's 74fps path) while Flutter
 * draws only its small overlay UI — and when that UI is static the
 * engine idles instead of re-compositing a platform view every
 * frame.
 *
 * The WebViews live in a small pool (v0.1.15): at most 3 tabs keep
 * a live WebView, LRU-evicted, so switching to a recently-used tab
 * is just show/hide with no reload. Inactive pooled WebViews are
 * frozen with `onPause()` (JS timers and rendering stop) and
 * thawed with `onResume()` on show; the page stays in memory, so
 * the switch is instant. Freeze does not free RAM — the memory
 * stays allocated — which is why the pool stays at 3 (measured
 * ~32MB for the first WebView, ~6.6MB per additional one in the
 * Meituan 2017 study; the shape holds on modern Chromium).
 * Eviction destroys the WebView; the tab's URL/title/subpages stay
 * in Dart state and reload from the HTTP cache on return. There is
 * no API to serialize a live WebView to disk (and zram is
 * OS-level, not per-tab), so eviction is destroy + cache reload.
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

        /// Live WebViews kept in the pool (LRU). 3 is ~45MB by the
        /// Meituan shape (~32MB first, ~6.6MB per additional one)
        /// and fits the 4GB moto g05; do not grow it without
        /// Yosuke's say-so. The warm spare below is a separate
        /// slot, so the app holds at most 4 WebViews in total
        /// (3 pooled tabs + 1 spare).
        private const val MAX_POOL_SIZE = 3
    }

    /// The pooled natively-hosted WebViews, keyed by tab id.
    /// Access-ordered (LRU): every read moves the entry to the
    /// most-recent end, so the eldest entry is always the
    /// least-recently-used tab. At most [MAX_POOL_SIZE] tabs keep a
    /// live WebView; opening another evicts the LRU one (destroyed,
    /// its tab reloads from cache on return). Each tab's WebView is
    /// created lazily on its first load and attached behind the
    /// FlutterView at index 0; only the active one is VISIBLE, the
    /// pooled inactive ones are INVISIBLE (and paused) so they
    /// neither render nor steal touches.
    private val webViewPool =
        LinkedHashMap<String, WebView>(MAX_POOL_SIZE, 0.75f, true)

    /// The warm spare (v0.1.16): one WebView not bound to any tab,
    /// kept INVISIBLE with about:blank loaded so its renderer is
    /// already up. Handed to the next tab that needs a WebView, so
    /// a new tab (e.g. a search result) never pays the cold
    /// renderer start on this low-spec device. Not in [webViewPool]
    /// and never shown by [showWebView]; it reports no events to
    /// Dart until a tab owns it (it gets that tab's client on
    /// handover). A separate slot from the pool: at most 4 WebViews
    /// in total (3 pooled tabs + 1 spare).
    private var warmSpare: WebView? = null

    /// Id of the tab whose WebView is currently shown, or null
    /// before the first load.
    private var activeTabId: String? = null

    /// True while Dart asked the WebViews to hide (an opaque route
    /// such as the settings screen is on top). `showWebView` keeps
    /// the active WebView GONE while set; `setVisible(true)`
    /// clears it.
    private var webViewsHidden = false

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

    /// Bottom inset (physical px) reserved for the Flutter bottom
    /// pill (v0.1.16): the native WebViews are shortened by this
    /// much so a page's fixed bottom bar (e.g. Google's bottom
    /// search bar) renders above the pill instead of under it.
    /// Set by Dart via `setBottomInset` (logical px); 0 while the
    /// pill is hidden (sidebar open) or the keyboard is up.
    /// Applied to every pooled WebView; resizing only reflows the
    /// page, never reloads it.
    private var bottomInsetPx: Int = 0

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
        // WebViews are created lazily on the first loadUrl and
        // attached then; the warm spare below is the exception.
        // Warm spare: created right after startup so the first new
        // tab never pays the cold renderer start. Posted so it does
        // not block the first frame; if a tab needs a WebView
        // before the post runs, it just creates one cold (the
        // normal fallback) and the spare arrives right after.
        // Re-apply the bottom inset when the content view's height
        // changes (rotation, keyboard resize): the WebViews carry
        // an explicit pixel height once an inset is set, so they
        // would otherwise keep the old height. Changing a WebView's
        // height does not change the content view's height, so this
        // cannot loop.
        findViewById<ViewGroup>(android.R.id.content)
            ?.addOnLayoutChangeListener { _, _, _, _, bottom, _, _, _, oldBottom ->
                if (bottom != oldBottom) applyBottomInset()
            }
        findViewById<ViewGroup>(android.R.id.content)
            ?.post { ensureWarmSpare() }
    }

    override fun onPause() {
        super.onPause()
        // Pause the active WebView's rendering and JS timers while
        // the app is backgrounded so it does not keep working (or
        // playing media) behind other apps. Pooled inactive
        // WebViews are already paused.
        activeWebView()?.onPause()
    }

    override fun onResume() {
        super.onResume()
        activeWebView()?.onResume()
        attachWebView(activeWebView())
    }

    override fun onDestroy() {
        destroyAllWebViews()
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
        val webView = activeWebView()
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
            // Debug-only routing trace (v0.1.19): the v0.1.18
            // session had tab-row taps not respond while the ×
            // button worked, and the only way to tell a routing
            // miss from a Dart gesture miss is to see the target
            // chosen here. Log.d so release logcat stays quiet.
            Log.d(TAG, "touch down (${ev.getX(index) / density}," +
                " ${ev.getY(index) / density}) all=" +
                "$flutterHandlesAllTouches rects=" +
                "${flutterTouchRects.size} -> $activeTouchTarget")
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
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NATIVE_WEBVIEW,
        )
        nativeWebViewChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "loadUrl" -> {
                    val tabId = call.argument<String>("tabId")
                    val url = call.argument<String>("url")
                    if (tabId == null || url == null) {
                        result.error(
                            "NO_ARGS", "tabId and url are required", null)
                    } else {
                        val webView = getOrCreateWebView(tabId)
                        showWebView(tabId)
                        if (webView.url != url) webView.loadUrl(url)
                        result.success(true)
                    }
                }
                "showTab" -> {
                    // True only when this tab's WebView is pooled
                    // and already on the requested URL: Dart then
                    // just shows it, with no reload. Anything else
                    // (no WebView, different URL — a subpage switch
                    // or a link tap moved the page on) returns false
                    // and Dart falls through to loadUrl.
                    val tabId = call.argument<String>("tabId")
                    val url = call.argument<String>("url")
                    if (tabId == null || url == null) {
                        result.error(
                            "NO_ARGS", "tabId and url are required", null)
                    } else {
                        val webView = webViewPool[tabId]
                        if (webView != null && webView.url == url) {
                            showWebView(tabId)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }
                }
                "destroyTab" -> {
                    val tabId = call.argument<String>("tabId")
                    if (tabId == null) {
                        result.error("NO_ARGS", "tabId is required", null)
                    } else {
                        destroyWebView(tabId)
                        result.success(null)
                    }
                }
                "goBack" -> {
                    val webView = activeWebView()
                    if (webView != null && webView.canGoBack()) {
                        webView.goBack()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "canGoBack" -> {
                    result.success(activeWebView()?.canGoBack() ?: false)
                }
                "goForward" -> {
                    val webView = activeWebView()
                    if (webView != null && webView.canGoForward()) {
                        webView.goForward()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "reload" -> {
                    activeWebView()?.reload()
                    result.success(null)
                }
                "evaluateJavascript" -> {
                    val script = call.argument<String>("script")
                    val webView = activeWebView()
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
                    webViewsHidden = !visible
                    val webView = activeWebView()
                    if (webView != null) {
                        webView.visibility =
                            if (visible) View.VISIBLE else View.GONE
                    }
                    result.success(null)
                }
                "shareUrl" -> {
                    // No share_plus dependency: the plugin would
                    // fire the same ACTION_SEND Intent underneath.
                    val url = call.argument<String>("url")
                    if (url == null) {
                        result.error("NO_URL", "url is required", null)
                    } else {
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, url)
                        }
                        startActivity(Intent.createChooser(intent, null))
                        result.success(null)
                    }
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
                "setBottomInset" -> {
                    // Logical px from Dart (the pill's measured
                    // height + its bottom offset + a small margin).
                    val inset = (call.argument<Double>("inset")
                        ?: call.argument<Int>("inset")?.toDouble())
                        ?: 0.0
                    bottomInsetPx = (inset *
                        resources.displayMetrics.density)
                        .roundToInt().coerceAtLeast(0)
                    applyBottomInset()
                    result.success(null)
                }
                "destroy" -> {
                    destroyAllWebViews()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /// The active tab's WebView, or null before the first load.
    private fun activeWebView(): WebView? =
        activeTabId?.let { webViewPool[it] }

    /// Base WebView shared by tabs and the warm spare: JavaScript
    /// and DOM storage match the previous webview_flutter setup,
    /// and the renderer priority is applied directly at creation —
    /// no view-hierarchy walk is needed.
    @SuppressLint("SetJavaScriptEnabled")
    private fun newWebView(): WebView {
        val webView = WebView(this)
        webView.settings.javaScriptEnabled = true
        webView.settings.domStorageEnabled = true
        webView.setRendererPriorityPolicy(
            WebView.RENDERER_PRIORITY_BOUND,
            true,
        )
        return webView
    }

    /// Attaches the tab's event-reporting client: link taps navigate
    /// in place (shouldOverrideUrlLoading returns false), exactly
    /// as with webview_flutter. Events carry the tab id so Dart can
    /// attribute them to the right tab (a pooled WebView may finish
    /// a load after its tab was switched away from).
    private fun attachTabClient(webView: WebView, tabId: String) {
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
                    mapOf("tabId" to tabId, "url" to url),
                )
            }

            override fun onPageFinished(view: WebView, url: String) {
                nativeWebViewChannel?.invokeMethod(
                    "onPageFinished",
                    mapOf("tabId" to tabId, "url" to url),
                )
            }

            override fun doUpdateVisitedHistory(
                view: WebView,
                url: String,
                isReload: Boolean,
            ) {
                nativeWebViewChannel?.invokeMethod(
                    "onUrlChanged",
                    mapOf("tabId" to tabId, "url" to url),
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
                    "(tab=$tabId didCrash=${detail.didCrash()}), reloading")
                view.reload()
                return true
            }
        }
        webView.webChromeClient = object : WebChromeClient() {
            override fun onReceivedTitle(view: WebView, title: String?) {
                nativeWebViewChannel?.invokeMethod(
                    "onTitleChanged",
                    mapOf("tabId" to tabId, "title" to (title ?: "")),
                )
            }
        }
    }

    /// Creates one pooled WebView for [tabId].
    private fun createWebView(tabId: String): WebView {
        val webView = newWebView()
        attachTabClient(webView, tabId)
        Log.i(TAG, "native WebView created for tab=$tabId")
        return webView
    }

    /// Creates the warm spare if there is none: a WebView with
    /// about:blank loaded so its renderer is already up, attached
    /// behind the FlutterView but INVISIBLE and paused, so it
    /// neither renders nor steals touches. It carries only a
    /// minimal client (renderer death → reload); the tab's
    /// event-reporting client is attached on handover, so Dart
    /// never sees events for a tab that does not own it yet.
    /// Idempotent; safe to call from posted runnables.
    private fun ensureWarmSpare() {
        if (warmSpare != null || isFinishing || isDestroyed) return
        val spare = newWebView()
        spare.webViewClient = object : WebViewClient() {
            override fun onRenderProcessGone(
                view: WebView,
                detail: RenderProcessGoneDetail,
            ): Boolean {
                Log.i(TAG, "warm spare render process gone " +
                    "(didCrash=${detail.didCrash()}), reloading")
                view.reload()
                return true
            }
        }
        attachWebView(spare)
        spare.visibility = View.INVISIBLE
        spare.loadUrl("about:blank")
        spare.onPause()
        warmSpare = spare
        Log.i(TAG, "warm spare created")
    }

    /// Returns the tab's WebView, creating it on first use. When
    /// the pool is full and this tab has none, the
    /// least-recently-used WebView is evicted first (destroyed; its
    /// tab reloads from cache on return). Reading the map moves the
    /// entry to the most-recent end, so a lookup is also a use.
    private fun getOrCreateWebView(tabId: String): WebView {
        webViewPool[tabId]?.let { return it }
        // Warm spare first: handing over the already-warm WebView
        // (renderer up, about:blank loaded) makes a new tab show
        // without the cold renderer start. The spare is a separate
        // slot (total max 4: 3 pooled tabs + 1 spare), so if the
        // pool is already full the LRU tab is evicted first, the
        // usual way, keeping the pool at 3. The next spare is
        // started in the background right after the handover
        // (posted, so it never blocks this tab's load).
        warmSpare?.let { spare ->
            warmSpare = null
            if (webViewPool.size >= MAX_POOL_SIZE) {
                val lruId = webViewPool.keys.firstOrNull()
                if (lruId != null) {
                    Log.i(TAG, "pool full, evicting LRU tab=$lruId")
                    destroyWebView(lruId)
                }
            }
            attachTabClient(spare, tabId)
            webViewPool[tabId] = spare
            Log.i(TAG, "warm spare handed to tab=$tabId")
            findViewById<ViewGroup>(android.R.id.content)
                ?.post { ensureWarmSpare() }
            return spare
        }
        if (webViewPool.size >= MAX_POOL_SIZE) {
            val lruId = webViewPool.keys.firstOrNull()
            if (lruId != null) {
                Log.i(TAG, "pool full, evicting LRU tab=$lruId")
                destroyWebView(lruId)
            }
        }
        val webView = createWebView(tabId)
        webViewPool[tabId] = webView
        attachWebView(webView)
        return webView
    }

    /// Shows one tab's WebView and freezes the rest: the active one
    /// is VISIBLE and resumed, every other pooled WebView is
    /// INVISIBLE and paused (JS timers and rendering stop, the page
    /// stays in memory, so the switch back is instant). While the
    /// WebViews are hidden (an opaque route on top), the active one
    /// stays GONE instead of VISIBLE.
    private fun showWebView(tabId: String) {
        for ((id, webView) in webViewPool) {
            if (id == tabId) {
                webView.visibility =
                    if (webViewsHidden) View.GONE else View.VISIBLE
                webView.onResume()
            } else {
                webView.visibility = View.INVISIBLE
                webView.onPause()
            }
        }
        activeTabId = tabId
        Log.i(TAG, "showing tab=$tabId pool=${webViewPool.keys}")
    }

    /// Adds a WebView to the content view at index 0, so it sits
    /// behind the FlutterView. Idempotent: a second call is a no-op
    /// once it has a parent.
    private fun attachWebView(webView: WebView?) {
        if (webView == null || webView.parent != null) return
        val content = findViewById<ViewGroup>(android.R.id.content) ?: return
        content.addView(
            webView,
            0,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        applyBottomInset()
        Log.i(TAG, "native WebView attached behind FlutterView")
    }

    /// Shortens every pooled WebView — and the warm spare, so it
    /// is already the right height when handed to a tab — by
    /// [bottomInsetPx] so the page's fixed bottom bar clears the
    /// Flutter bottom pill. Resizing only reflows the page (no
    /// reload). A no-op until the content view has a height;
    /// retried once laid out.
    private fun applyBottomInset() {
        val content = findViewById<ViewGroup>(android.R.id.content) ?: return
        val contentHeight = content.height
        if (contentHeight <= 0) {
            if (!isFinishing && !isDestroyed) {
                content.post { applyBottomInset() }
            }
            return
        }
        val height = (contentHeight - bottomInsetPx).coerceAtLeast(1)
        for ((_, webView) in webViewPool) {
            val lp = webView.layoutParams
            if (lp != null && lp.height != height) {
                lp.height = height
                webView.layoutParams = lp
            }
        }
        warmSpare?.let { spare ->
            val lp = spare.layoutParams
            if (lp != null && lp.height != height) {
                lp.height = height
                spare.layoutParams = lp
            }
        }
        Log.i(TAG, "bottom inset ${bottomInsetPx}px, " +
            "webView height $height")
    }

    /// Destroys one tab's WebView and drops it from the pool. A
    /// no-op when the tab has none. If it was the active tab, the
    /// active id is cleared; Dart shows another tab right after.
    private fun destroyWebView(tabId: String) {
        val webView = webViewPool.remove(tabId) ?: return
        if (activeTabId == tabId) activeTabId = null
        (webView.parent as? ViewGroup)?.removeView(webView)
        webView.destroy()
        Log.i(TAG, "native WebView destroyed for tab=$tabId")
    }

    private fun destroyAllWebViews() {
        val ids = webViewPool.keys.toList()
        for (id in ids) destroyWebView(id)
        warmSpare?.let { spare ->
            warmSpare = null
            (spare.parent as? ViewGroup)?.removeView(spare)
            spare.destroy()
            Log.i(TAG, "warm spare destroyed")
        }
        activeTabId = null
    }
}
