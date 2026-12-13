import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../settings.dart';

/// Neutral palette for the whole app. No blue accent anywhere.
class VbColors {
  static const background = Color(0xFFFAF9F6);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceMuted = Color(0xFFF1EEE8);
  static const text = Color(0xFF1F1E1C);
  static const muted = Color(0xFF6B6862);
  static const border = Color(0xFFE3E0D9);
  static const silver = Color(0xFFDEDBD2);
  static const running = Color(0xFF4C7A57);
  static const waiting = Color(0xFFB98A2F);
}

/// Row-height preset values live in [VbSettings.rowHeightPresets]
/// (44 / 52 / 60); the exact height is settings.rowHeightPx and can
/// be fine-tuned 1px at a time from the settings screen.
///
/// Max visible tab rows per list-length setting (短め / 標準 / 長め).
/// The setting caps the tab list itself: the lower limit used to be
/// ~7 rows and the list still filled the whole sidebar because it was
/// an Expanded; now 短め really shows at most 4 rows.
const List<int> kMaxTabRows = [4, 7, 12];

/// Default widget-area cap, as a fraction of the screen height. The
/// live value is settings.widgetAreaMax (20-40%, changeable from the
/// settings screen); this const is only the default.
const double kWidgetAreaMaxFraction = 0.30;

/// Capped widget-area height for a given content height: the content's
/// own height, but never more than [maxFraction] of the screen height.
/// Pure, so tests can check the bound directly.
double cappedWidgetAreaHeight({
  required double contentHeight,
  required double screenHeight,
  double maxFraction = kWidgetAreaMaxFraction,
}) {
  final cap = screenHeight * maxFraction;
  return contentHeight < cap ? contentHeight : cap;
}

/// One dense tab row: favicon + title + domain + state, 52px by default.
/// [subCount] is the number of subpages beyond the main page; when it
/// is > 0 a small "サブ N" pill is shown, like the mock.
class TabRow extends StatelessWidget {
  const TabRow({
    super.key,
    required this.title,
    required this.domain,
    required this.stateLabel,
    required this.height,
    this.active = false,
    this.subCount = 0,
    this.titleFontSize = 14,
    this.metaFontSize = 11,
    this.onTap,
  });

  final String title;
  final String domain;
  final String stateLabel;
  final double height;
  final bool active;
  final int subCount;

  /// Title font size in sp (12-18, 1sp steps, from the settings screen).
  final double titleFontSize;

  /// Domain / state line font size in sp (10-16, 1sp steps).
  final double metaFontSize;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final letter = domain.isEmpty ? '?' : domain[0].toUpperCase();
    return InkWell(
      onTap: onTap,
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active ? VbColors.surfaceMuted : VbColors.surface,
          border: Border(
            bottom: BorderSide(color: VbColors.border, width: 0.5),
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: VbColors.silver,
              child: Text(
                letter,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: VbColors.text,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: titleFontSize,
                      color: VbColors.text,
                    ),
                  ),
                  Text(
                    stateLabel.isEmpty ? domain : '$domain ・ $stateLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: metaFontSize,
                      color: VbColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (subCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: VbColors.surfaceMuted,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: VbColors.border),
                ),
                child: Text(
                  'サブ $subCount',
                  style: const TextStyle(
                    fontSize: 11,
                    color: VbColors.text,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The sidebar overlay: opened only by tapping the floating pill.
/// Top is a flexible user-chosen widget area (empty by default); the
/// tab list is a dense vertical list whose height is capped by the
/// list-length setting; the bottom has the project bar at thumb reach
/// and the fixed 3 slots (本体 / 子 / 履歴) plus the widget-picker
/// grid button. Closes by left swipe, scrim tap, or ×.
class SidebarOverlay extends StatefulWidget {
  const SidebarOverlay({
    super.key,
    required this.tabs,
    required this.activeTabId,
    required this.onSelectTab,
    required this.onClose,
    required this.projects,
    required this.activeProjectId,
    required this.onSelectProject,
    required this.onOpenProjectSheet,
    required this.agentJob,
    required this.onAddAgentWidget,
    required this.settings,
    required this.onSettingsChanged,
    required this.onOpenSettings,
    required this.history,
  });

  final List<BrowserTab> tabs;
  final String activeTabId;
  final ValueChanged<String> onSelectTab;
  final VoidCallback onClose;
  final List<Project> projects;
  final String activeProjectId;
  final ValueChanged<String> onSelectProject;
  final VoidCallback onOpenProjectSheet;
  final AgentJob? agentJob;
  final VoidCallback onAddAgentWidget;

  /// All UI settings in one snapshot (list length, row height,
  /// font sizes, widget-area cap and visibility, pill position).
  final VbSettings settings;

  /// Called with the new snapshot whenever a setting changes;
  /// the owner persists it (and logs it for adb logcat).
  final ValueChanged<VbSettings> onSettingsChanged;

  /// Opens the dedicated settings screen.
  final VoidCallback onOpenSettings;
  final List<String> history;

  @override
  State<SidebarOverlay> createState() => _SidebarOverlayState();
}

class _SidebarOverlayState extends State<SidebarOverlay> {
  // Bottom slots: 0 本体 (tabs) / 1 子 (subtabs) / 2 履歴 (history).
  int _slotIndex = 0;
  double _dragDx = 0;

  BrowserTab get _activeTab =>
      widget.tabs.firstWhere((t) => t.id == widget.activeTabId,
          orElse: () => widget.tabs.first);

  String _stateLabel(TabState state) => switch (state) {
        TabState.loading => '読み込み中',
        TabState.unread => '未読',
        TabState.loaded => '',
      };

  void _onDragUpdate(DragUpdateDetails details) {
    if (details.delta.dx < 0) {
      setState(() => _dragDx = (_dragDx + details.delta.dx).clamp(-320, 0));
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_dragDx < -56 || velocity < -350) {
      widget.onClose();
    } else {
      setState(() => _dragDx = 0);
    }
  }

  /// Height of the tab list: content height capped by the list-length
  /// setting, so the setting really changes how many rows show
  /// (short: at most 4 rows, standard: 7, long: 12).
  double _tabListHeight(
      double rowHeight, List<BrowserTab> pinned, List<BrowserTab> today) {
    final int rows;
    final int headers;
    if (_slotIndex == 0) {
      rows = widget.tabs.length;
      headers = (pinned.isNotEmpty ? 1 : 0) + 1;
    } else if (_slotIndex == 1) {
      rows = _activeTab.subpages.length;
      headers = 0;
    } else {
      rows = widget.history.length;
      headers = 0;
    }
    final content = rows * rowHeight + headers * 28;
    final maxH =
        VbSettings.maxTabRows[widget.settings.listLength] * rowHeight +
            headers * 28;
    final h = content < maxH ? content : maxH;
    return h < rowHeight ? rowHeight : h;
  }

  @override
  Widget build(BuildContext context) {
    final rowHeight = widget.settings.rowHeightPx;
    final pinned = widget.tabs.where((t) => t.pinned).toList();
    final today = widget.tabs.where((t) => !t.pinned).toList();
    final activeProject = widget.projects.firstWhere(
        (p) => p.id == widget.activeProjectId,
        orElse: () => widget.projects.first);

    return Stack(
      children: [
        // Scrim.
        GestureDetector(
          onTap: widget.onClose,
          child: Container(color: Colors.black54),
        ),
        // Panel, following the finger while swiping left.
        Transform.translate(
          offset: Offset(_dragDx, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: GestureDetector(
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              child: Container(
                width: MediaQuery.of(context).size.width * 0.86,
                height: double.infinity,
                color: VbColors.background,
                child: SafeArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Widget area: flexible top zone, user-chosen and
                      // empty by default (like the mock). It takes only
                      // its content height, capped at the settings
                      // screen's fraction of the screen height, and
                      // can be hidden entirely from the settings
                      // screen. The slack the tab list does not use
                      // stays as plain space below (the Spacer), never
                      // inside the box, so the tab list keeps its
                      // height and the project bar stays at thumb
                      // reach. The scroll view keeps a long tab list
                      // from overflowing when the flexible share
                      // shrinks to nothing.
                      if (widget.settings.widgetAreaVisible)
                        Flexible(
                          fit: FlexFit.loose,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight:
                                  MediaQuery.of(context).size.height *
                                      widget.settings.widgetAreaMax,
                            ),
                          child: SingleChildScrollView(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Container(
                                key: const ValueKey('widgetArea'),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: VbColors.border),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (widget.agentJob != null)
                                      _AgentWidgetRow(job: widget.agentJob!)
                                    else ...[
                                      _AddWidgetButton(
                                          onTap: widget.onAddAgentWidget),
                                      const SizedBox(height: 8),
                                      const Text(
                                        '下の ⊞ から選ぶ',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: VbColors.muted,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Slack: plain empty space, not a stretched box.
                      const Spacer(),
                      // Tab list header + settings button.
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            Text(
                              'タブ（${widget.tabs.length}）',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: VbColors.text,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              icon: const Icon(Icons.settings, size: 20),
                              tooltip: '設定',
                              onPressed: widget.onOpenSettings,
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 20),
                              tooltip: '閉じる',
                              onPressed: widget.onClose,
                            ),
                          ],
                        ),
                      ),
                      // Tab list: height is content height capped by
                      // the list-length setting, never an Expanded that
                      // fills the whole sidebar with empty space.
                      SizedBox(
                        height: _tabListHeight(rowHeight, pinned, today),
                        child: _slotIndex == 0
                            ? ListView(
                                children: [
                                  if (pinned.isNotEmpty)
                                    const _SectionHeader(label: 'ピン留め'),
                                  for (final t in pinned)
                                    TabRow(
                                      title: t.title,
                                      domain: t.domain,
                                      stateLabel: _stateLabel(t.state),
                                      height: rowHeight,
                                      active: t.id == widget.activeTabId,
                                      subCount: t.subpages.length > 1
                                          ? t.subpages.length - 1
                                          : 0,
                                      titleFontSize:
                                          widget.settings.titleFontSize,
                                      metaFontSize:
                                          widget.settings.metaFontSize,
                                      onTap: () => widget.onSelectTab(t.id),
                                    ),
                                  const _SectionHeader(label: '今日'),
                                  for (final t in today)
                                    TabRow(
                                      title: t.title,
                                      domain: t.domain,
                                      stateLabel: _stateLabel(t.state),
                                      height: rowHeight,
                                      active: t.id == widget.activeTabId,
                                      subCount: t.subpages.length > 1
                                          ? t.subpages.length - 1
                                          : 0,
                                      titleFontSize:
                                          widget.settings.titleFontSize,
                                      metaFontSize:
                                          widget.settings.metaFontSize,
                                      onTap: () => widget.onSelectTab(t.id),
                                    ),
                                ],
                              )
                            : _slotIndex == 1
                                ? ListView(
                                    children: [
                                      for (var i = 0;
                                          i < _activeTab.subpages.length;
                                          i++)
                                        TabRow(
                                          title: _activeTab
                                              .subpages[i].title,
                                          domain: _activeTab.domain,
                                          stateLabel:
                                              i == _activeTab.activeSubpage
                                                  ? '表示中'
                                                  : '${i + 1}ページ目',
                                          height: rowHeight,
                                          active:
                                              i == _activeTab.activeSubpage,
                                          titleFontSize: widget
                                              .settings.titleFontSize,
                                          metaFontSize:
                                              widget.settings.metaFontSize,
                                          onTap: () {},
                                        ),
                                    ],
                                  )
                                : ListView(
                                    children: [
                                      for (final h in widget.history)
                                        TabRow(
                                          title: h,
                                          domain: '',
                                          stateLabel: '',
                                          height: rowHeight,
                                          titleFontSize: widget
                                              .settings.titleFontSize,
                                          metaFontSize:
                                              widget.settings.metaFontSize,
                                        ),
                                    ],
                                  ),
                      ),
                      // Project bar at thumb reach, just above the
                      // bottom slots: the mock's project bar moved down,
                      // because the top chips were unreachable with one
                      // hand. Tap the name to switch project; the
                      // 参照/ゴール chips open the detail sheet.
                      // Workspace stays behind the UI (path only, in
                      // the sheet) and never appears here.
                      _ProjectBar(
                        project: activeProject,
                        projectFontSize: widget.settings.projectFontSize,
                        onPickProject: () => showProjectPickerSheet(
                          context,
                          projects: widget.projects,
                          activeProjectId: widget.activeProjectId,
                          onSelectProject: widget.onSelectProject,
                        ),
                        onOpenProjectSheet: widget.onOpenProjectSheet,
                      ),
                      // Bottom fixed 3 slots: 本体 / 子 / 履歴, plus the
                      // grid button that opens the widget picker.
                      Container(
                        decoration: const BoxDecoration(
                          color: VbColors.surface,
                          border: Border(
                              top: BorderSide(color: VbColors.border)),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            ...['本体', '子', '履歴']
                                .asMap()
                                .entries
                                .map((e) {
                              final active = e.key == _slotIndex;
                              return Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4),
                                  child: FilledButton(
                                    onPressed: () => setState(
                                        () => _slotIndex = e.key),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: active
                                          ? VbColors.text
                                          : VbColors.surfaceMuted,
                                      foregroundColor: active
                                          ? VbColors.surface
                                          : VbColors.text,
                                      shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(10),
                                      ),
                                    ),
                                    child: Text(e.value),
                                  ),
                                ),
                              );
                            }),
                            IconButton(
                              icon: const Icon(Icons.grid_view, size: 20),
                              tooltip: 'ウィジェットを選ぶ',
                              onPressed: () => showWidgetPickerSheet(
                                context,
                                hasAgentWidget: widget.agentJob != null,
                                onAddAgentWidget: widget.onAddAgentWidget,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: VbColors.muted,
        ),
      ),
    );
  }
}

/// Project bar (mock's project bar, moved to thumb reach): colour dot
/// + name, and 参照 / ゴール count chips. The name area switches
/// project, the chips open the detail sheet.
class _ProjectBar extends StatelessWidget {
  const _ProjectBar({
    required this.project,
    required this.projectFontSize,
    required this.onPickProject,
    required this.onOpenProjectSheet,
  });

  final Project project;

  /// Project-name font size in sp (12-18, 1sp steps, settings screen).
  final double projectFontSize;
  final VoidCallback onPickProject;
  final VoidCallback onOpenProjectSheet;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: VbColors.surface,
        border: Border(top: BorderSide(color: VbColors.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          GestureDetector(
            onTap: onPickProject,
            behavior: HitTestBehavior.opaque,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: Color(project.colorValue),
                    shape: BoxShape.circle,
                    border: Border.all(color: VbColors.border),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  project.name,
                  style: TextStyle(
                    fontSize: projectFontSize,
                    fontWeight: FontWeight.bold,
                    color: VbColors.text,
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  size: 16,
                  color: VbColors.muted,
                ),
              ],
            ),
          ),
          const Expanded(child: SizedBox()),
          _CountChip(
            label: '参照 ${project.references.length}',
            onTap: onOpenProjectSheet,
          ),
          const SizedBox(width: 6),
          _CountChip(
            label: 'ゴール ${project.goals.length}',
            onTap: onOpenProjectSheet,
          ),
        ],
      ),
    );
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: VbColors.surfaceMuted,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: VbColors.border),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 12, color: VbColors.text),
        ),
      ),
    );
  }
}

/// Project picker sheet: thumb-reach switching, opened from the
/// bottom project bar.
Future<void> showProjectPickerSheet(
  BuildContext context, {
  required List<Project> projects,
  required String activeProjectId,
  required ValueChanged<String> onSelectProject,
}) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'プロジェクト',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          for (final p in projects)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: Color(p.colorValue),
                  shape: BoxShape.circle,
                  border: Border.all(color: VbColors.border),
                ),
              ),
              title: Text(p.name),
              subtitle: Text(
                '参照 ${p.references.length} ・ ゴール ${p.goals.length}',
                style: const TextStyle(
                    fontSize: 12, color: VbColors.muted),
              ),
              trailing: p.id == activeProjectId
                  ? const Icon(Icons.check, size: 18)
                  : null,
              onTap: () {
                onSelectProject(p.id);
                Navigator.pop(context);
              },
            ),
        ],
      ),
    ),
  );
}

/// Widget picker sheet, opened from the bottom grid button.
/// Only the agent widget exists in v0; the rest are listed as
/// coming later rather than faked.
Future<void> showWidgetPickerSheet(
  BuildContext context, {
  required bool hasAgentWidget,
  required VoidCallback onAddAgentWidget,
}) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'ウィジェットを選ぶ',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.smart_toy, size: 20),
            title: const Text('エージェント'),
            subtitle: const Text(
              'バックグラウンドの実行状況を表示',
              style: TextStyle(fontSize: 12, color: VbColors.muted),
            ),
            trailing: hasAgentWidget
                ? const Text('追加済み',
                    style: TextStyle(
                        fontSize: 12, color: VbColors.muted))
                : null,
            onTap: hasAgentWidget
                ? null
                : () {
                    onAddAgentWidget();
                    Navigator.pop(context);
                  },
          ),
          const Text(
            'MDメモ・再生中・ダウンロード・時計は今後追加します',
            style: TextStyle(fontSize: 12, color: VbColors.muted),
          ),
        ],
      ),
    ),
  );
}

/// Display-only agent widget: one 52px tab row, progress as a 3px
/// line at the bottom edge. The agent is an executor, not an
/// information unit, so this widget never navigates anywhere.
class _AgentWidgetRow extends StatelessWidget {
  const _AgentWidgetRow({required this.job});
  final AgentJob job;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      decoration: BoxDecoration(
        color: VbColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: VbColors.border),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                const Icon(Icons.smart_toy, size: 18, color: VbColors.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'エージェント ・ ${job.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: VbColors.text),
                  ),
                ),
                Text(
                  '${(job.progress * 100).round()}%',
                  style: const TextStyle(fontSize: 12, color: VbColors.muted),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: LinearProgressIndicator(
              value: job.progress,
              minHeight: 3,
              backgroundColor: VbColors.surfaceMuted,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(VbColors.running),
            ),
          ),
        ],
      ),
    );
  }
}

class _AddWidgetButton extends StatelessWidget {
  const _AddWidgetButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: const Icon(Icons.add, size: 18),
        label: const Text('ウィジェットを追加'),
        style: OutlinedButton.styleFrom(
          foregroundColor: VbColors.muted,
          side: const BorderSide(color: VbColors.border),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }
}

/// Legacy quick settings sheet: tab-list vertical length and row
/// height only. Kept for now, but the dedicated settings screen
/// (SettingsScreen) is the canonical entry — the sidebar's settings
/// button opens that screen, which covers everything here plus font
/// sizes, the widget-area cap and visibility, and the pill reset.
Future<void> showTabSettingsSheet(
  BuildContext context, {
  required int listLength,
  required int rowHeight,
  required ValueChanged<int> onListLengthChanged,
  required ValueChanged<int> onRowHeightChanged,
}) {
  const lengthLabels = ['短め', '標準', '長め'];
  const rowLabels = ['コンパクト', '標準', 'ゆったり'];
  // Local sheet state: the builder closes over the parameters, which
  // never change after the sheet opens, so the sheet must track the
  // current selection itself (otherwise tapping a preset updates the
  // setting but the sheet keeps showing the old value).
  var currentLength = listLength;
  var currentRowHeight = rowHeight;
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheetState) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'タブ一覧の縦の長さ',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: List.generate(3, (i) {
                return ChoiceChip(
                  label: Text(lengthLabels[i]),
                  selected: currentLength == i,
                  onSelected: (_) {
                    onListLengthChanged(i);
                    setSheetState(() => currentLength = i);
                  },
                );
              }),
            ),
            Slider(
              value: currentLength.toDouble(),
              min: 0,
              max: 2,
              divisions: 2,
              label: lengthLabels[currentLength],
              onChanged: (v) {
                onListLengthChanged(v.round());
                setSheetState(() => currentLength = v.round());
              },
            ),
            Text(
              '表示件数の目安: 約${[4, 7, 12][currentLength]}件',
              style: const TextStyle(color: VbColors.muted, fontSize: 12),
            ),
            const SizedBox(height: 16),
            const Text(
              '行の高さ',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: List.generate(3, (i) {
                return ChoiceChip(
                  label: Text(rowLabels[i]),
                  selected: currentRowHeight == i,
                  onSelected: (_) {
                    onRowHeightChanged(i);
                    setSheetState(() => currentRowHeight = i);
                  },
                );
              }),
            ),
            Slider(
              value: currentRowHeight.toDouble(),
              min: 0,
              max: 2,
              divisions: 2,
              label: rowLabels[currentRowHeight],
              onChanged: (v) {
                onRowHeightChanged(v.round());
                setSheetState(() => currentRowHeight = v.round());
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
}
