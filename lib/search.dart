// Smart search: Google search from the search button.
//
// The search button is NOT a tab search. It runs a Google search and
// opens the result in the WebView. Two modes:
//
// - [SearchMode.web]: plain Google search,
//   https://www.google.com/search?q=<query>
// - [SearchMode.aiMode]: Google AI Mode, the same URL with `udm=50`,
//   https://www.google.com/search?q=<query>&udm=50
//
// Note on the parameter name: Yosuke's message wrote "utm=50", but
// `utm_*` is the Urchin tracking family (utm_source, utm_medium, ...)
// and has no `utm=50` value. The AI Mode switch is `udm=50` —
// "udm" (display mode) is what Google's own result tabs put in the
// address (udm=14 Web, udm=50 AI Mode, ...). Google does not document
// these values, so if AI Mode ever stops opening, `udm` is the first
// thing to re-check against a live result page.
//
// Search history is JSONL, per the data policy in AGENT.md: history
// is append-only plain text, one JSON object per line, kept per
// Project. The file lives in the app's documents directory:
//
//   <documents>/search_history.jsonl
//   {"ts":"...","project":"browser","query":"Zen Browser","mode":"ai"}
//
// It can be read back later with adb:
//
//   adb logcat -s flutter | grep VB_SEARCH
//     — every search prints one line, e.g.
//       VB_SEARCH mode=ai query=Zen Browser
//
//   adb shell run-as dev.moriya.verticalbrowser cat \
//     files/search_history.jsonl
//     — dumps the whole history file (works on debuggable builds;
//       on a release build use the logcat lines above).
//
// The last-used mode is a setting, not a log, so it stays in
// SharedPreferences (`vb_search_mode`).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which Google surface a smart search opens.
enum SearchMode {
  /// Plain Google search: `google.com/search?q=...`
  web,

  /// Google AI Mode: the same URL with `udm=50`.
  aiMode,
}

extension SearchModeLabel on SearchMode {
  /// Label shown in the search sheet.
  String get label => switch (this) {
        SearchMode.web => 'Google検索',
        SearchMode.aiMode => 'AI Mode',
      };

  /// Short tag used in the `VB_SEARCH` log line and in JSONL.
  String get logTag => switch (this) {
        SearchMode.web => 'web',
        SearchMode.aiMode => 'ai',
      };
}

/// Builds the Google search URL for [query].
///
/// The query is trimmed; an empty query still produces a URL with an
/// empty `q` (the sheet guards against submitting one).
Uri buildGoogleSearchUrl(String query, {SearchMode mode = SearchMode.web}) {
  final params = <String, String>{'q': query.trim()};
  if (mode == SearchMode.aiMode) {
    // AI Mode switch. See the file header for why this is udm, not utm.
    params['udm'] = '50';
  }
  return Uri.https('www.google.com', '/search', params);
}

/// Past smart-search queries, stored as append-only JSONL
/// (`search_history.jsonl` in the app documents directory).
///
/// One JSON object per line, appended, never rewritten in place:
/// `{"ts": ..., "project": ..., "query": ..., "mode": "web"|"ai"}`.
/// Reading dedupes (keeping the most recent) and returns the newest
/// [maxEntries] for one Project. Clearing deletes the file — a reset,
/// not a rewrite.
class SearchHistory {
  static const fileName = 'search_history.jsonl';
  static const modeKey = 'vb_search_mode';
  static const maxEntries = 20;

  /// Test-only override for the documents directory. Set in tests to
  /// a temp dir so no platform channel is involved.
  @visibleForTesting
  static Directory? testDirectory;

  static Future<File> _file() async {
    final dir =
        testDirectory ?? await getApplicationDocumentsDirectory();
    return File('${dir.path}/$fileName');
  }

  /// Loads the stored history for [projectId] (most recent first,
  /// at most [maxEntries]). Empty when nothing was ever searched.
  static Future<List<String>> load({required String projectId}) async {
    final file = await _file();
    if (!await file.exists()) return [];
    final lines = await file.readAsLines();
    final entries = <String>[];
    // Lines are appended oldest-first; walk backwards for newest.
    for (final line in lines.reversed) {
      if (line.trim().isEmpty) continue;
      try {
        final record = jsonDecode(line) as Map<String, dynamic>;
        if (record['project'] != projectId) continue;
        final query = record['query'];
        if (query is! String || query.isEmpty) continue;
        if (!entries.contains(query)) entries.add(query);
        if (entries.length >= maxEntries) break;
      } catch (_) {
        // A torn or hand-edited line is skipped, never fatal.
        continue;
      }
    }
    return entries;
  }

  /// Loads the last-used search mode. Defaults to [SearchMode.web].
  static Future<SearchMode> loadMode() async {
    final prefs = await SharedPreferences.getInstance();
    switch (prefs.getString(modeKey)) {
      case 'ai':
        return SearchMode.aiMode;
      default:
        return SearchMode.web;
    }
  }

  /// Records a search: one JSON line appended to the history file,
  /// and the mode saved as the last-used mode. Prints one
  /// `VB_SEARCH` line per search, so the search is visible in
  /// `adb logcat` without a screenshot:
  ///   VB_SEARCH mode=ai query=Zen Browser
  static Future<void> record(
    String query,
    SearchMode mode, {
    required String projectId,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final file = await _file();
    final record = jsonEncode({
      'ts': DateTime.now().toUtc().toIso8601String(),
      'project': projectId,
      'query': trimmed,
      'mode': mode.logTag,
    });
    await file.writeAsString('$record\n', mode: FileMode.append);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(modeKey, mode.logTag);
    debugPrint('VB_SEARCH mode=${mode.logTag} query=$trimmed');
  }

  /// Clears the stored history by deleting the file. Prints one
  /// `VB_SEARCH` line.
  static Future<void> clear() async {
    final file = await _file();
    if (await file.exists()) await file.delete();
    debugPrint('VB_SEARCH history cleared');
  }
}
