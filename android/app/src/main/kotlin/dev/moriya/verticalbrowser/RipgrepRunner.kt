package dev.moriya.verticalbrowser

import android.content.Context
import java.io.BufferedReader
import java.io.File
import java.io.IOException
import java.io.InputStreamReader
import java.util.concurrent.TimeoutException

/**
 * Bundled ripgrep (rg) runner for the in-app agent's "search MD" tool.
 *
 * The agent's data policy is MD + JSONL, plain text, so the agent can
 * search the whole workspace with one tool instead of parsing binary
 * formats. The rg binary is built by CI (cargo-ndk, pinned
 * [RG_VERSION]) and shipped in the APK as a native library
 * (`jniLibs/<abi>/librg.so`, extracted by the installer to the
 * native library dir); see `android/app/src/main/jniLibs/README.md`.
 *
 * It must ship as a native library, not as an asset copied to the
 * private files dir: SELinux denies `execute_no_trans` on
 * `app_data_file`, so a binary in `<filesDir>/rg/rg` can never run
 * even with the executable bit set (error=13, Permission denied —
 * the mode was 0711 and the mount was not noexec). The native
 * library dir is the executable location: its files come from the
 * signed APK, so the app may execute them. This needs
 * `packagingOptions.jniLibs.useLegacyPackaging = true` in
 * `android/app/build.gradle.kts` (the Flutter default leaves the
 * native library dir empty because the .so files are loaded
 * straight from the APK).
 *
 * Call shape (mirrors the Dart [RgArgs] builder in lib/ripgrep.dart):
 * `rg --json --no-ignore -j 2 -g *.md -g *.jsonl -- <query> <root>`.
 * Execution is always through [ProcessBuilder] with an argument list —
 * never through a shell — and the search root is always confined to
 * the workspace ([workspaceRoot]).
 *
 * Low-spec note (moto g05): threads are capped at [THREADS] and every
 * search carries a [DEFAULT_TIMEOUT_MS] timeout plus a
 * [DEFAULT_MAX_RESULTS] result cap, so a broad query cannot pin the
 * phone or flood the agent with matches.
 */
object RipgrepRunner {
    /** ripgrep release the CI build pins (tag `14.1.1`). */
    const val RG_VERSION = "14.1.1"

    /** Default cap on matches returned to the agent per search. */
    const val DEFAULT_MAX_RESULTS = 200

    /** Default wall-clock timeout per search (moto g05 is low-spec). */
    const val DEFAULT_TIMEOUT_MS = 10_000L

    /** Worker threads for rg. Kept low on purpose for a low-spec phone. */
    const val THREADS = 2

    /** The agent's data root on-device: `<filesDir>/workspace`. */
    fun workspaceRoot(context: Context): File = File(context.filesDir, "workspace")

    /**
     * Where the rg binary lives: the native library dir,
     * `librg.so`, extracted there by the installer with exec
     * permission. The installer picks the ABI matching the device,
     * so no ABI lookup is needed here.
     */
    fun installedBinary(context: Context): File =
        File(context.applicationInfo.nativeLibraryDir, "librg.so")

    /**
     * Returns the first line of `rg --version`.
     *
     * There is nothing to copy: the binary is already installed by
     * the APK installer (see [installedBinary]). This only verifies
     * it is present and executable, then runs it. Idempotent.
     */
    fun install(context: Context): String {
        val dest = installedBinary(context)
        if (!dest.exists() || !dest.canExecute()) {
            throw IOException(
                "ripgrep binary not installed: ${dest.absolutePath} " +
                    "(expected the jniLibs librg.so for this ABI)"
            )
        }
        val proc = ProcessBuilder(listOf(dest.absolutePath, "--version"))
            .redirectErrorStream(true)
            .start()
        val out = proc.inputStream.bufferedReader().readText().trim()
        proc.waitFor()
        if (proc.exitValue() != 0) {
            throw IOException("rg --version failed: $out")
        }
        return out.lineSequence().first()
    }

    /** One search run: the raw `--json` lines, and whether it was capped. */
    data class SearchResult(val jsonLines: String, val truncated: Boolean)

    /**
     * Runs `rg --json` for [query] under [root].
     *
     * Guards (all enforced here, even though the Dart side checks them
     * too — the Kotlin side is the trust boundary):
     * - [root] must be the workspace root or a directory below it
     *   (canonical-path check, so `..` cannot escape).
     * - only `*.md` and `*.jsonl` are searched (the unified data
     *   formats); `--no-ignore` is passed so a `.gitignore` in the
     *   workspace can never hide the user's own notes from the agent.
     * - at most [maxResults] match lines are kept; the process is then
     *   destroyed. A search that produces nothing more than the timeout
     *   throws [TimeoutException].
     *
     * rg exit code 1 means "no matches" and returns an empty result;
     * exit code 2 is an error and throws [IOException].
     */
    fun search(
        context: Context,
        root: String,
        query: String,
        maxResults: Int = DEFAULT_MAX_RESULTS,
        timeoutMs: Long = DEFAULT_TIMEOUT_MS,
    ): SearchResult {
        require(query.isNotBlank()) { "query must not be blank" }
        require(maxResults > 0) { "maxResults must be > 0" }
        val ws = workspaceRoot(context).canonicalFile
        val rootFile = File(root).canonicalFile
        require(rootFile == ws || rootFile.path.startsWith(ws.path + File.separator)) {
            "search root is outside the workspace: $root"
        }
        val rg = installedBinary(context)
        require(rg.exists() && rg.canExecute()) {
            "rg is not installed; call install() first"
        }
        val args = listOf(
            rg.absolutePath,
            "--json",
            "--no-ignore",
            "-j", THREADS.toString(),
            "-g", "*.md",
            "-g", "*.jsonl",
            "--",
            query,
            rootFile.path,
        )
        val process = ProcessBuilder(args).redirectErrorStream(true).start()
        val lines = mutableListOf<String>()
        var truncated = false
        // Read on a thread so a stalled process cannot block the caller
        // past the timeout: join with a deadline, then destroy it.
        // (Thread.join(long) works on every API level; Process.waitFor
        // with a timeout and destroyForcibly() both need API 26.)
        val reader = Thread {
            try {
                val input: BufferedReader =
                    BufferedReader(InputStreamReader(process.inputStream))
                while (true) {
                    val line = try {
                        input.readLine()
                    } catch (_: IOException) {
                        null
                    } ?: break
                    synchronized(lines) {
                        if (lines.size < maxResults) {
                            lines.add(line)
                        } else {
                            truncated = true
                            break
                        }
                    }
                }
            } catch (_: IOException) {
                // Stream closed by destroy(); the search is over.
            }
        }
        reader.start()
        reader.join(timeoutMs)
        if (reader.isAlive) {
            process.destroy()
            reader.join(2000)
            throw TimeoutException("rg search timed out after ${timeoutMs}ms")
        }
        if (truncated && process.isAlive) {
            process.destroy()
        }
        val exit = try {
            process.waitFor()
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            -1
        }
        if (exit == 2) {
            throw IOException(
                "rg failed (exit 2): " + lines.take(5).joinToString("\n")
            )
        }
        return SearchResult(lines.joinToString("\n"), truncated)
    }
}
