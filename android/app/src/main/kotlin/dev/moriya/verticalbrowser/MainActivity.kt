package dev.moriya.verticalbrowser

import android.os.Handler
import android.os.Looper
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
    }
}
