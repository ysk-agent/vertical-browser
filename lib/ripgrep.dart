import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// ripgrep (rg) for the in-app agent's "search MD" tool.
///
/// The agent's data policy is MD + JSONL, plain text, so one search tool
/// can cover the whole workspace. The rg binary is built by CI
/// (cargo-ndk, pinned [RgArgs.rgVersion]) and shipped in the APK as a
/// native library (`jniLibs/<abi>/librg.so`, extracted by the installer
/// to the native library dir); on-device it is run by the Kotlin side
/// (`android/app/src/main/kotlin/dev/moriya/verticalbrowser/RipgrepRunner.kt`)
/// through `ProcessBuilder` with an argument list — never through a
/// shell. It must be a native library, not an asset copied to the
/// private files dir: SELinux denies `execute_no_trans` on
/// `app_data_file`, so a binary there can never run.
///
/// This file owns the parts that are the same on both sides:
/// - [RgArgs.build]: the exact argument list, with the workspace-root
///   guard (a root outside the workspace is rejected on both sides).
/// - [RgJson]: parsing of `rg --json` lines into [RgMatch]es.
/// - [RipgrepService]: the Dart side of the MethodChannel
///   (`dev.moriya.verticalbrowser/ripgrep`).
/// - [RgProcessRunner]: the same arg list + parsing driven with
///   `dart:io` `Process`. It is the VM-test path (flutter test has no
///   Android runtime); on-device the Kotlin `ProcessBuilder` path is
///   used instead, with the same arguments, cap, and timeout.
class RgArgs {
  /// ripgrep release the CI build pins (tag `14.1.1`).
  static const rgVersion = '14.1.1';

  /// Default cap on matches returned to the agent per search.
  static const defaultMaxResults = 200;

  /// Default wall-clock timeout per search (moto g05 is low-spec).
  static const defaultTimeout = Duration(seconds: 10);

  /// Worker threads for rg. Kept low on purpose for a low-spec phone.
  static const threads = 2;

  /// Builds the rg argument list for [query] under [root].
  ///
  /// Throws [ArgumentError] when the query is blank or [root] is not
  /// the workspace root or a directory below it. The check is a plain
  /// string-prefix check on normalised `/`-separated paths; the Kotlin
  /// side repeats it with canonical files, so `..` cannot escape.
  static List<String> build({
    required String query,
    required String root,
    required String workspaceRoot,
  }) {
    if (query.trim().isEmpty) {
      throw ArgumentError('query must not be blank');
    }
    final normRoot = _normalise(root);
    final normWs = _normalise(workspaceRoot);
    if (normRoot != normWs && !normRoot.startsWith('$normWs/')) {
      throw ArgumentError('search root is outside the workspace: $root');
    }
    return [
      '--json',
      '--no-ignore',
      '-j',
      threads.toString(),
      '-g',
      '*.md',
      '-g',
      '*.jsonl',
      '--',
      query,
      normRoot,
    ];
  }

  static String _normalise(String path) {
    var p = path.replaceAll('\\', '/');
    while (p.endsWith('/') && p.length > 1) {
      p = p.substring(0, p.length - 1);
    }
    // Resolve `.` and `..` segments so `workspace/../other` cannot
    // pass the prefix check below. A `..` that would climb above the
    // leading `/` is kept, so the check still rejects it.
    final parts = <String>[];
    for (final segment in p.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        if (parts.isNotEmpty && parts.last != '..') {
          parts.removeLast();
        } else {
          parts.add(segment);
        }
        continue;
      }
      parts.add(segment);
    }
    return (p.startsWith('/') ? '/' : '') + parts.join('/');
  }
}

/// One `rg --json` match: a line in a workspace file.
class RgMatch {
  const RgMatch({
    required this.path,
    required this.lineNumber,
    required this.text,
  });

  /// File path as rg reported it (absolute when the root was absolute).
  final String path;

  /// 1-based line number.
  final int lineNumber;

  /// The matched line, without its trailing newline.
  final String text;

  @override
  bool operator ==(Object other) =>
      other is RgMatch &&
      other.path == path &&
      other.lineNumber == lineNumber &&
      other.text == text;

  @override
  int get hashCode => Object.hash(path, lineNumber, text);

  @override
  String toString() => '$path:$lineNumber: $text';
}

/// Parses `rg --json` output.
///
/// Only lines with `"type": "match"` become [RgMatch]es; `begin`,
/// `end`, `summary`, and any non-JSON line (rg writes errors to
/// stderr, which the runners merge in) are skipped.
class RgJson {
  /// Parses one `--json` line, or returns null when it is not a match.
  static RgMatch? parseLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, Object?>) return null;
    if (decoded['type'] != 'match') return null;
    final data = decoded['data'];
    if (data is! Map<String, Object?>) return null;
    final path = (data['path'] as Map<String, Object?>?)?['text'];
    final lineNumber = data['line_number'];
    final lines = data['lines'];
    if (path is! String || lineNumber is! int || lines is! Map<String, Object?>) {
      return null;
    }
    final text = lines['text'];
    if (text is! String) return null;
    return RgMatch(
      path: path,
      lineNumber: lineNumber,
      text: text.replaceAll(RegExp(r'\r?\n$'), ''),
    );
  }

  /// Parses whole `--json` output into matches, in order.
  static List<RgMatch> parseLines(String output) {
    final matches = <RgMatch>[];
    for (final line in const LineSplitter().convert(output)) {
      final match = parseLine(line);
      if (match != null) matches.add(match);
    }
    return matches;
  }
}

/// Runs an rg binary directly with `dart:io`.
///
/// VM-test path only: flutter test has no Android runtime, so the
/// Kotlin `ProcessBuilder` path cannot run there. The arguments, the
/// result cap, and the timeout are the same ones the Kotlin side uses.
/// [binary] is the installed rg path; [args] comes from [RgArgs.build].
class RgProcessRunner {
  /// Runs rg and returns its matches plus whether the result was
  /// capped at [maxResults]. Throws [TimeoutException] when the run
  /// exceeds [timeout], and [ProcessException] when rg exits with
  /// code 2 (an error; exit code 1 just means "no matches").
  static Future<({List<RgMatch> matches, bool truncated})> run({
    required String binary,
    required List<String> args,
    required int maxResults,
    required Duration timeout,
  }) async {
    final process = await Process.start(binary, args);
    // Drain stderr so a chatty rg can never block on a full pipe.
    unawaited(process.stderr.drain());
    final matches = <RgMatch>[];
    var truncated = false;
    var timedOut = false;
    try {
      await for (final line in process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(timeout, onTimeout: (EventSink<String> sink) {
            timedOut = true;
            sink.close();
          })) {
        final match = RgJson.parseLine(line);
        if (match == null) continue;
        if (matches.length >= maxResults) {
          truncated = true;
          break;
        }
        matches.add(match);
      }
    } on TimeoutException {
      timedOut = true;
    }
    if (timedOut || truncated) {
      process.kill();
    }
    final exitCode = await process.exitCode;
    if (timedOut) {
      throw TimeoutException('rg search timed out after $timeout');
    }
    if (exitCode == 2) {
      throw ProcessException(binary, args, 'rg exited with code 2', exitCode);
    }
    return (matches: matches, truncated: truncated);
  }
}

/// Dart side of the `dev.moriya.verticalbrowser/ripgrep` MethodChannel.
///
/// The Kotlin side owns the binary (install) and the process
/// (search); this class owns the argument validation, the `--json`
/// parsing, and the `RG_SEARCH` log lines, so a search is visible in
/// `adb logcat` without a screenshot:
///
///   adb logcat -s flutter | grep RG_SEARCH
///     RG_SEARCH query=vertical matches=3 truncated=false
class RipgrepService {
  RipgrepService({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel('dev.moriya.verticalbrowser/ripgrep');

  final MethodChannel _channel;

  static const defaultMaxResults = RgArgs.defaultMaxResults;
  static const defaultTimeout = RgArgs.defaultTimeout;

  /// The agent's data root on-device: `<filesDir>/workspace`.
  Future<String> workspaceRoot() async {
    final root = await _channel.invokeMethod<String>('workspaceRoot');
    return root ?? '';
  }

  /// Installs the bundled rg binary (idempotent) and returns its
  /// `--version` first line. Never throws: a missing binary logs
  /// `RG_SEARCH unavailable: ...` and returns it as a string, so the
  /// agent tool can report the problem instead of crashing startup.
  Future<String> ensureInstalled() async {
    try {
      final version = await _channel.invokeMethod<String>('install');
      final line = version ?? 'rg (unknown version)';
      debugPrint('RG_SEARCH ready $line');
      return line;
    } on Exception catch (e) {
      debugPrint('RG_SEARCH unavailable: $e');
      return 'unavailable: $e';
    }
  }

  /// Searches the workspace (or [subpath] below it) for [query] and
  /// returns the matches. Throws [ArgumentError] when the search root
  /// escapes the workspace.
  Future<List<RgMatch>> searchMd({
    required String query,
    String? subpath,
    int maxResults = defaultMaxResults,
    Duration timeout = defaultTimeout,
  }) async {
    final root = await workspaceRoot();
    final target = subpath == null || subpath.isEmpty
        ? root
        : '$root/$subpath';
    // Dart-side validation mirrors the Kotlin guard.
    RgArgs.build(query: query, root: target, workspaceRoot: root);
    final res = await _channel.invokeMethod<Map<Object?, Object?>>('search', {
      'root': target,
      'query': query,
      'maxResults': maxResults,
      'timeoutMs': timeout.inMilliseconds,
    });
    final json = (res?['json'] as String?) ?? '';
    final truncated = res?['truncated'] as bool? ?? false;
    final matches = RgJson.parseLines(json);
    debugPrint(
      'RG_SEARCH query=$query matches=${matches.length} truncated=$truncated',
    );
    return matches;
  }
}
