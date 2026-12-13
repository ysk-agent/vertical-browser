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
// Search history is kept in SharedPreferences under plain, readable
// keys, so it can be read back later with adb (same pattern as
// settings.dart):
//
//   adb logcat -s flutter | grep VB_SEARCH
//     — every search prints one line, e.g.
//       VB_SEARCH mode=ai query=Zen Browser
//
//   adb shell run-as dev.moriya.verticalbrowser cat \
//     shared_prefs/dev.moriya.verticalbrowser.xml
//     — dumps the whole preference file (works on debuggable builds;
//       on a release build use the logcat lines above).
import 'package:flutter/foundation.dart';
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

  /// Short tag used in the `VB_SEARCH` log line.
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

/// Past smart-search queries, most recent first.
class SearchHistory {
  static const historyKey = 'vb_search_history';
  static const modeKey = 'vb_search_mode';
  static const maxEntries = 20;

  /// Loads the stored history (most recent first, at most
  /// [maxEntries]). Empty when nothing was ever searched.
  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return loadFrom(prefs);
  }

  /// Same as [load] but against an already-obtained instance.
  static List<String> loadFrom(SharedPreferences prefs) =>
      List<String>.from(prefs.getStringList(historyKey) ?? const []);

  /// Loads the last-used search mode. Defaults to [SearchMode.web].
  static Future<SearchMode> loadMode() async {
    final prefs = await SharedPreferences.getInstance();
    return loadModeFrom(prefs);
  }

  /// Same as [loadMode] but against an already-obtained instance.
  static SearchMode loadModeFrom(SharedPreferences prefs) {
    switch (prefs.getString(modeKey)) {
      case 'ai':
        return SearchMode.aiMode;
      default:
        return SearchMode.web;
    }
  }

  /// Records a search: the query goes to the front of the history
  /// (deduped, capped at [maxEntries]) and the mode becomes the
  /// last-used mode. Prints one `VB_SEARCH` line per search, so the
  /// search is visible in `adb logcat` without a screenshot:
  ///   VB_SEARCH mode=ai query=Zen Browser
  static Future<void> record(String query, SearchMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await recordTo(prefs, query, mode);
  }

  /// Same as [record] but against an already-obtained instance.
  static Future<void> recordTo(
      SharedPreferences prefs, String query, SearchMode mode) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final entries = loadFrom(prefs)
      ..remove(trimmed)
      ..insert(0, trimmed);
    await prefs.setStringList(
        historyKey, entries.take(maxEntries).toList());
    await prefs.setString(modeKey, mode.logTag);
    debugPrint('VB_SEARCH mode=${mode.logTag} query=$trimmed');
  }

  /// Clears the stored history. Prints one `VB_SEARCH` line.
  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(historyKey);
    debugPrint('VB_SEARCH history cleared');
  }
}
