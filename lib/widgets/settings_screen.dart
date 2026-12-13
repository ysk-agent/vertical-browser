import 'package:material_ui/material_ui.dart';

import '../settings.dart';
import 'sidebar.dart';

/// Dedicated settings screen: the canonical entry for UI settings.
/// Opened from the sidebar's settings button (the old bottom sheet is
/// kept in sidebar.dart as a legacy quick path, but this screen is
/// where settings live now).
///
/// Every control updates live: the value is applied to the browser
/// behind the screen at once, persisted to SharedPreferences, and one
/// `VB_SETTINGS key=value` line per changed key is printed with
/// debugPrint, so the change is visible in `adb logcat` without a
/// screenshot. Sliders move in fine steps, not just 3 presets:
/// font sizes in 1sp steps, row height in 1px steps, widget-area cap
/// in 1% steps.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
  });

  final VbSettings settings;
  final ValueChanged<VbSettings> onSettingsChanged;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late VbSettings _s;

  @override
  void initState() {
    super.initState();
    _s = widget.settings;
  }

  void _update(VbSettings next) {
    setState(() => _s = next);
    widget.onSettingsChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: VbColors.background,
      appBar: AppBar(
        title: const Text('設定'),
        backgroundColor: VbColors.surface,
        foregroundColor: VbColors.text,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _sectionTitle('タブ一覧'),
          _presetRow(
            label: '縦の長さ',
            labels: const ['短め', '標準', '長め'],
            selected: _s.listLength,
            onSelected: (i) => _update(_s.copyWith(listLength: i)),
          ),
          Text(
            '表示件数の目安: 約${VbSettings.maxTabRows[_s.listLength]}件',
            style: const TextStyle(color: VbColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 4),
          const Text(
            'タブを右へスワイプすると削除できます。削除したタブは「履歴」からタップで復元できます。右スワイプは一般的な慣習とは違いますが、スマホでは片手で届く削除方法として採用しています。',
            style: TextStyle(color: VbColors.muted, fontSize: 12),
          ),
          _sliderRow(
            label: '行の高さ',
            valueLabel: '${_s.rowHeightPx.round()}px',
            value: _s.rowHeightPx,
            min: 40,
            max: 64,
            divisions: 24,
            onChanged: (v) => _update(_s.copyWith(
              rowHeightPx: v,
              // Keep the preset in sync: the nearest preset is the
              // label the old sheet showed.
              rowHeight: _nearestPreset(
                  v, VbSettings.rowHeightPresets),
            )),
          ),
          _presetRow(
            label: '行の高さ（プリセット）',
            labels: const ['コンパクト', '標準', 'ゆったり'],
            selected: _s.rowHeight,
            onSelected: (i) => _update(_s.copyWith(
              rowHeight: i,
              rowHeightPx: VbSettings.rowHeightPresets[i],
            )),
          ),
          const Divider(),
          _sectionTitle('文字サイズ'),
          const Text(
            '1sp刻みで細かく変えられます。プレビューで確認できます。',
            style: TextStyle(color: VbColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 8),
          // Live preview: a sample tab row in the current sizes.
          Container(
            key: const ValueKey('fontPreview'),
            decoration: BoxDecoration(
              color: VbColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: VbColors.border),
            ),
            child: TabRow(
              title: 'プレビュー — Zen Browser',
              domain: 'zen-browser.app',
              stateLabel: '読み込み中',
              height: _s.rowHeightPx,
              titleFontSize: _s.titleFontSize,
              metaFontSize: _s.metaFontSize,
            ),
          ),
          _sliderRow(
            label: 'タブのタイトル',
            valueLabel: '${_s.titleFontSize.round()}sp',
            value: _s.titleFontSize,
            min: 12,
            max: 18,
            divisions: 6,
            onChanged: (v) => _update(_s.copyWith(titleFontSize: v)),
          ),
          _sliderRow(
            label: 'ドメイン・状態',
            valueLabel: '${_s.metaFontSize.round()}sp',
            value: _s.metaFontSize,
            min: 10,
            max: 16,
            divisions: 6,
            onChanged: (v) => _update(_s.copyWith(metaFontSize: v)),
          ),
          _sliderRow(
            label: 'プロジェクトバー',
            valueLabel: '${_s.projectFontSize.round()}sp',
            value: _s.projectFontSize,
            min: 12,
            max: 18,
            divisions: 6,
            onChanged: (v) => _update(_s.copyWith(projectFontSize: v)),
          ),
          const Divider(),
          _sectionTitle('ウィジェット領域'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('ウィジェット領域を表示する'),
            subtitle: const Text(
              'オフにするとサイドバー上部の領域がなくなります',
              style: TextStyle(fontSize: 12, color: VbColors.muted),
            ),
            value: _s.widgetAreaVisible,
            activeThumbColor: VbColors.text,
            onChanged: (v) => _update(_s.copyWith(widgetAreaVisible: v)),
          ),
          _sliderRow(
            label: 'ウィジェット領域の上限',
            valueLabel: '画面高さの${(_s.widgetAreaMax * 100).round()}%',
            value: _s.widgetAreaMax * 100,
            min: 20,
            max: 40,
            divisions: 20,
            enabled: _s.widgetAreaVisible,
            onChanged: (v) =>
                _update(_s.copyWith(widgetAreaMax: v / 100)),
          ),
          const Divider(),
          _sectionTitle('左ピル'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('ピルの位置を初期位置に戻す'),
            subtitle: Text(
              _s.pillTop < 0
                  ? '現在は初期位置（画面高さの56%）です'
                  : '現在はドラッグした位置を記憶しています',
              style: const TextStyle(fontSize: 12, color: VbColors.muted),
            ),
            trailing: OutlinedButton(
              onPressed: _s.pillTop < 0
                  ? null
                  : () => _update(_s.copyWith(pillTop: -1)),
              child: const Text('リセット'),
            ),
          ),
          const Divider(),
          _sectionTitle('設定の確認'),
          const Text(
            '変更するたびに logcat に設定名と値が出ます。\n'
            'adb logcat -s flutter | grep VB_SETTINGS\n'
            '保存先は SharedPreferences（キー名は vb_ ではじまる分かりやすい名前です）。',
            style: TextStyle(fontSize: 12, color: VbColors.muted),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => VbSettingsStore.logAll(_s),
            icon: const Icon(Icons.terminal, size: 18),
            label: const Text('現在の設定をログに出力'),
            style: OutlinedButton.styleFrom(
              foregroundColor: VbColors.text,
              side: const BorderSide(color: VbColors.border),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _update(VbSettings.defaults),
            icon: const Icon(Icons.restart_alt, size: 18),
            label: const Text('すべての設定を初期値に戻す'),
            style: OutlinedButton.styleFrom(
              foregroundColor: VbColors.text,
              side: const BorderSide(color: VbColors.border),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  int _nearestPreset(double value, List<double> presets) {
    var best = 0;
    var bestDist = double.infinity;
    for (var i = 0; i < presets.length; i++) {
      final d = (presets[i] - value).abs();
      if (d < bestDist) {
        bestDist = d;
        best = i;
      }
    }
    return best;
  }

  Widget _sectionTitle(String title) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: VbColors.text,
          ),
        ),
      );

  Widget _presetRow({
    required String label,
    required List<String> labels,
    required int selected,
    required ValueChanged<int> onSelected,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: List.generate(labels.length, (i) {
              return ChoiceChip(
                label: Text(labels[i]),
                selected: selected == i,
                onSelected: (_) => onSelected(i),
                selectedColor: VbColors.silver,
                backgroundColor: VbColors.surface,
                labelStyle: const TextStyle(color: VbColors.text),
                side: const BorderSide(color: VbColors.border),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _sliderRow({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    bool enabled = true,
  }) {
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(label, style: const TextStyle(fontSize: 13)),
                const Spacer(),
                Text(
                  valueLabel,
                  style:
                      const TextStyle(fontSize: 13, color: VbColors.muted),
                ),
              ],
            ),
            Slider(
              value: value,
              min: min,
              max: max,
              divisions: divisions,
              label: valueLabel,
              activeColor: VbColors.text,
              inactiveColor: VbColors.border,
              onChanged: enabled ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }
}
