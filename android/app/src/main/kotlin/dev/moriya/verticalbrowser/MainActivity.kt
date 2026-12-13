package dev.moriya.verticalbrowser

import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.webkit.WebView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.moriya.verticalbrowser/webview",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setRendererPriority" -> {
                    // Must run on the main thread: it walks the view
                    // hierarchy. The MethodChannel handler already
                    // runs there, so no dispatch is needed.
                    val count = boostWebViewRendererPriority()
                    result.success(count)
                }
                else -> result.notImplemented()
            }
        }
    }

    /// Raises the WebView renderer process priority so the page keeps
    /// rendering at the display refresh rate when the phone is busy.
    ///
    /// Measured on moto g05 (2026-12-14): the WebView's SurfaceView
    /// layer presented at ~41fps with 13-37ms jitter during a scroll
    /// while the display runs at 90Hz and Flutter's UI thread was
    /// fine (0% janky) — the renderer was starved for CPU by
    /// competing processes. `RENDERER_PRIORITY_BOUND` keeps the
    /// renderer bound to the app's priority; `waivedWhenNotVisible`
    /// lowers it again when the WebView is not visible (e.g. the
    /// sidebar is open), so it costs nothing while hidden.
    ///
    /// Returns how many WebView instances were found (0 when the
    /// platform view is not attached yet — the Dart side retries).
    private fun boostWebViewRendererPriority(): Int {
        val root = window?.decorView as? ViewGroup ?: return 0
        var count = 0
        val queue = ArrayDeque<ViewGroup>()
        queue.add(root)
        while (queue.isNotEmpty()) {
            val group = queue.removeFirst()
            for (i in 0 until group.childCount) {
                val child = group.getChildAt(i)
                if (child is WebView) {
                    child.setRendererPriorityPolicy(
                        WebView.RENDERER_PRIORITY_BOUND,
                        true,
                    )
                    count++
                } else if (child is ViewGroup) {
                    queue.add(child)
                }
            }
        }
        return count
    }
}
