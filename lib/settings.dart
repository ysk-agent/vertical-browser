import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// UI settings for the vertical browser.
///
/// All values live in SharedPreferences under plain, readable key
/// names, so a setting can be read back later with adb:
///
///   adb logcat -s flutter | grep VB_SETTINGS
///     — every change prints one line per changed key, e.g.
///       VB_SETTINGS vb_title_font_size=16.0
///
///   adb shell run-as dev.moriya.verticalbrowser cat \
///     shared_prefs/dev.moriya.verticalbrowser.xml
///     — dumps the whole preference file (works on debuggable builds;
///       on a release build use the logcat lines above, which carry
///       the same key names and values).
///
/// Keys are prefixed `vb_` and keep the names they had in v0.1.1-0.1.3
/// where they already existed (vb_list_length, vb_row_height,
/// vb_pill_top), so an upgrade keeps the user's settings.
class VbSettingKeys {
  static const listLength = 'vb_list_length';
  static const rowHeight = 'vb_row_height';
  static const rowHeightPx = 'vb_row_height_px';
  static const titleFontSize = 'vb_title_font_size';
  static const metaFontSize = 'vb_meta_font_size';
  static const projectFontSize = 'vb_project_font_size';
  static const widgetAreaMax = 'vb_widget_area_max';
  static const widgetAreaVisible = 'vb_widget_area_visible';
  static const pillTop = 'vb_pill_top';
  static const deleteHintShown = 'vb_delete_hint_shown';
}

/// One snapshot of every UI setting the settings screen can change.
/// Immutable: change one field with [copyWith] and hand the new value
/// to [VbSettingsStore.save], which persists the diff and logs it.
class VbSettings {
  const VbSettings({
    required this.listLength,
    required this.rowHeight,
    required this.rowHeightPx,
    required this.titleFontSize,
    required this.metaFontSize,
    required this.projectFontSize,
    required this.widgetAreaMax,
    required this.widgetAreaVisible,
    required this.pillTop,
    required this.deleteHintShown,
  });

  /// Preset index for the tab-list length: 0 short, 1 standard, 2 long.
  final int listLength;

  /// Preset index for the row height: 0 compact, 1 standard, 2 roomy.
  /// The preset is a shortcut; the exact height is [rowHeightPx].
  final int rowHeight;

  /// Exact tab-row height in logical pixels, 40-64, 1px steps.
  /// Presets set 44 / 52 / 60; the slider can fine-tune between them.
  final double rowHeightPx;

  /// Tab-title font size in sp, 12-18, 1sp steps.
  final double titleFontSize;

  /// Tab domain / state line font size in sp, 10-16, 1sp steps.
  final double metaFontSize;

  /// Project-bar name font size in sp, 12-18, 1sp steps.
  final double projectFontSize;

  /// Widget-area height cap as a fraction of the screen height,
  /// 0.20-0.40. The widget area takes its content height up to this cap.
  final double widgetAreaMax;

  /// Whether the top widget area is shown at all.
  final bool widgetAreaVisible;

  /// Left-pill top offset in logical pixels. -1 means "not set": the
  /// pill defaults to 56% of the screen height (thumb reach, like the
  /// mock). Dragging the pill stores the dragged position here.
  final double pillTop;

  /// Whether the one-time "swipe right to delete" hint in the tab
  /// list has been shown (and dismissed or acted on). Shown once, on
  /// the first sidebar open after the gesture exists; never again.
  final bool deleteHintShown;

  static const defaults = VbSettings(
    listLength: 1,
    rowHeight: 1,
    rowHeightPx: 52,
    titleFontSize: 14,
    metaFontSize: 11,
    projectFontSize: 14,
    widgetAreaMax: 0.30,
    widgetAreaVisible: true,
    pillTop: -1,
    deleteHintShown: false,
  );

  /// Max visible tab rows per list-length preset (short / standard /
  /// long), matching the settings screen labels.
  static const maxTabRows = [4, 7, 12];

  /// Row-height preset values in logical pixels.
  static const rowHeightPresets = [44.0, 52.0, 60.0];

  VbSettings copyWith({
    int? listLength,
    int? rowHeight,
    double? rowHeightPx,
    double? titleFontSize,
    double? metaFontSize,
    double? projectFontSize,
    double? widgetAreaMax,
    bool? widgetAreaVisible,
    double? pillTop,
    bool? deleteHintShown,
  }) {
    return VbSettings(
      listLength: listLength ?? this.listLength,
      rowHeight: rowHeight ?? this.rowHeight,
      rowHeightPx: rowHeightPx ?? this.rowHeightPx,
      titleFontSize: titleFontSize ?? this.titleFontSize,
      metaFontSize: metaFontSize ?? this.metaFontSize,
      projectFontSize: projectFontSize ?? this.projectFontSize,
      widgetAreaMax: widgetAreaMax ?? this.widgetAreaMax,
      widgetAreaVisible: widgetAreaVisible ?? this.widgetAreaVisible,
      pillTop: pillTop ?? this.pillTop,
      deleteHintShown: deleteHintShown ?? this.deleteHintShown,
    );
  }

  /// The exact settings as key/value pairs, in the same order the
  /// settings screen shows them. Used for logging and for tests.
  Map<String, Object> toMap() => {
        VbSettingKeys.listLength: listLength,
        VbSettingKeys.rowHeight: rowHeight,
        VbSettingKeys.rowHeightPx: rowHeightPx,
        VbSettingKeys.titleFontSize: titleFontSize,
        VbSettingKeys.metaFontSize: metaFontSize,
        VbSettingKeys.projectFontSize: projectFontSize,
        VbSettingKeys.widgetAreaMax: widgetAreaMax,
        VbSettingKeys.widgetAreaVisible: widgetAreaVisible,
        VbSettingKeys.pillTop: pillTop,
        VbSettingKeys.deleteHintShown: deleteHintShown,
      };

  @override
  bool operator ==(Object other) =>
      other is VbSettings &&
      other.listLength == listLength &&
      other.rowHeight == rowHeight &&
      other.rowHeightPx == rowHeightPx &&
      other.titleFontSize == titleFontSize &&
      other.metaFontSize == metaFontSize &&
      other.projectFontSize == projectFontSize &&
      other.widgetAreaMax == widgetAreaMax &&
      other.widgetAreaVisible == widgetAreaVisible &&
      other.pillTop == pillTop &&
      other.deleteHintShown == deleteHintShown;

  @override
  int get hashCode => Object.hash(
        listLength,
        rowHeight,
        rowHeightPx,
        titleFontSize,
        metaFontSize,
        projectFontSize,
        widgetAreaMax,
        widgetAreaVisible,
        pillTop,
        deleteHintShown,
      );
}

/// Loads and saves [VbSettings] in SharedPreferences.
///
/// Every change is printed with [debugPrint] as one `VB_SETTINGS`
/// line per changed key, so the change is visible in `adb logcat`
/// without a screenshot:
///   VB_SETTINGS vb_title_font_size=16.0
/// A reset prints the key with its default value.
class VbSettingsStore {
  /// Reads the stored settings, falling back to [VbSettings.defaults]
  /// for any key that was never written.
  static Future<VbSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return _fromPrefs(prefs);
  }

  /// Reads the stored settings from an already-obtained instance
  /// (handy in tests).
  static VbSettings fromPrefs(SharedPreferences prefs) =>
      _fromPrefs(prefs);

  static VbSettings _fromPrefs(SharedPreferences prefs) {
    final d = VbSettings.defaults;
    return VbSettings(
      listLength: prefs.getInt(VbSettingKeys.listLength) ?? d.listLength,
      rowHeight: prefs.getInt(VbSettingKeys.rowHeight) ?? d.rowHeight,
      rowHeightPx:
          prefs.getDouble(VbSettingKeys.rowHeightPx) ?? d.rowHeightPx,
      titleFontSize:
          prefs.getDouble(VbSettingKeys.titleFontSize) ?? d.titleFontSize,
      metaFontSize:
          prefs.getDouble(VbSettingKeys.metaFontSize) ?? d.metaFontSize,
      projectFontSize: prefs.getDouble(VbSettingKeys.projectFontSize) ??
          d.projectFontSize,
      widgetAreaMax:
          prefs.getDouble(VbSettingKeys.widgetAreaMax) ?? d.widgetAreaMax,
      widgetAreaVisible:
          prefs.getBool(VbSettingKeys.widgetAreaVisible) ??
              d.widgetAreaVisible,
      pillTop: prefs.getDouble(VbSettingKeys.pillTop) ?? d.pillTop,
      deleteHintShown:
          prefs.getBool(VbSettingKeys.deleteHintShown) ??
              d.deleteHintShown,
    );
  }

  /// Persists [next], writing only the keys whose values differ from
  /// [prev], and debugPrints one `VB_SETTINGS key=value` line per
  /// changed key. Returns the list of changed keys (empty when
  /// nothing changed).
  static Future<List<String>> save(
      VbSettings next, VbSettings prev) async {
    final prefs = await SharedPreferences.getInstance();
    return saveTo(prefs, next, prev);
  }

  /// Same as [save] but against an already-obtained instance.
  static Future<List<String>> saveTo(
    SharedPreferences prefs,
    VbSettings next,
    VbSettings prev,
  ) async {
    final changed = <String>[];
    final values = next.toMap();
    final oldValues = prev.toMap();
    for (final entry in values.entries) {
      if (entry.value == oldValues[entry.key]) continue;
      changed.add(entry.key);
      final value = entry.value;
      if (value is int) {
        await prefs.setInt(entry.key, value);
      } else if (value is double) {
        await prefs.setDouble(entry.key, value);
      } else if (value is bool) {
        await prefs.setBool(entry.key, value);
      }
      logSettingChange(entry.key, value);
    }
    return changed;
  }

  /// Prints one line per setting, for the settings screen's
  /// "設定をログに出力" button: `adb logcat` then shows the whole
  /// current configuration at once.
  static void logAll(VbSettings settings) {
    for (final entry in settings.toMap().entries) {
      logSettingChange(entry.key, entry.value);
    }
  }

  /// The single log line format for a setting change. Kept in one
  /// place so logcat greps (`VB_SETTINGS`) and tests agree.
  static void logSettingChange(String key, Object value) {
    debugPrint('VB_SETTINGS $key=$value');
  }
}
