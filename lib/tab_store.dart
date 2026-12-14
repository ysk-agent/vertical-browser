// Persisted tabs (v0.1.17).
//
// Tabs live in SharedPreferences under one key, `vb_tabs`, following
// the existing `vb_` convention (see settings.dart): a single JSON
// document with a version, the active tab id, and the tab list:
//
//   {"version":1,"activeTabId":"zen","tabs":[
//     {"id":"zen","title":"Zen Browser","url":"https://…",
//      "searchQuery":null,"pinned":true,"state":"loaded",
//      "subpages":[{"id":"main","title":"メイン","url":"https://…"}],
//      "activeSubpage":0},
//     …]}
//
// Every tab change writes the whole document (see
// BrowserScreen._persistTabs): open, close, select, pin, duplicate,
// navigate, retitle. The write is fire-and-forget, so a slow write
// never blocks the UI. The store is read once at startup; when it
// exists it replaces the seeds, so tabs survive a restart. First
// launch (or a corrupt store) keeps the seeds.
//
// One-time caveat: v0.1.16 and earlier did not persist tabs, so
// installing the first build with this code resets the user's tabs
// to the seeds one last time. From then on, restarts and reinstalls
// keep them.
//
// A corrupt document, a version mismatch, or an empty tab list all
// load as null (seeds), never as a crash: a torn write must not
// brick the browser's startup. Tabs that fail to parse are skipped
// individually; the rest still restore.
//
// Every save prints one `VB_TABS` line, visible in `adb logcat`:
//
//   VB_TABS saved 4 tabs, active=zen
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Tabs as loaded from the store: the list plus which tab was
/// active. The active id is guaranteed to be in the list by the
/// caller (BrowserScreen falls back to the first tab when it is
/// not — e.g. a tab deleted by another write).
class StoredTabs {
  StoredTabs({required this.tabs, required this.activeTabId});

  final List<BrowserTab> tabs;
  final String activeTabId;
}

/// Loads and saves the tab list in SharedPreferences.
class TabStore {
  /// The single SharedPreferences key. Prefixed `vb_` like every
  /// other persisted value in this app.
  static const key = 'vb_tabs';

  /// Document version. A mismatch loads as null (seeds): the
  /// format is only ever extended, never silently reinterpreted.
  static const version = 1;

  /// Reads the stored tabs, or null when nothing was ever saved,
  /// the document is corrupt, the version mismatches, or the tab
  /// list is empty.
  static Future<StoredTabs?> load() async {
    final prefs = await SharedPreferences.getInstance();
    return loadFrom(prefs);
  }

  /// Same as [load] but against an already-obtained instance
  /// (handy in tests).
  static StoredTabs? loadFrom(SharedPreferences prefs) {
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final doc = jsonDecode(raw);
      if (doc is! Map<String, dynamic>) return null;
      if (doc['version'] != version) return null;
      final rawTabs = doc['tabs'];
      if (rawTabs is! List) return null;
      final tabs = <BrowserTab>[];
      for (final t in rawTabs) {
        final tab = t is Map<String, dynamic>
            ? BrowserTab.fromJson(t)
            : t is Map
                ? BrowserTab.fromJson(Map<String, dynamic>.from(t))
                : null;
        if (tab != null) tabs.add(tab);
      }
      if (tabs.isEmpty) return null;
      final activeId = doc['activeTabId'] as String?;
      return StoredTabs(
        tabs: tabs,
        activeTabId: activeId ?? tabs.first.id,
      );
    } catch (_) {
      // A torn or hand-edited document loads as null (seeds).
      return null;
    }
  }

  /// Persists [tabs] with [activeTabId], logging one `VB_TABS`
  /// line (visible in `adb logcat`).
  static Future<void> save(
      List<BrowserTab> tabs, String activeTabId) async {
    final prefs = await SharedPreferences.getInstance();
    await saveTo(prefs, tabs, activeTabId);
  }

  /// Same as [save] but against an already-obtained instance.
  static Future<void> saveTo(SharedPreferences prefs,
      List<BrowserTab> tabs, String activeTabId) async {
    final doc = <String, Object?>{
      'version': version,
      'activeTabId': activeTabId,
      'tabs': tabs.map((t) => t.toJson()).toList(),
    };
    await prefs.setString(key, jsonEncode(doc));
    debugPrint(
        'VB_TABS saved ${tabs.length} tabs, active=$activeTabId');
  }
}
