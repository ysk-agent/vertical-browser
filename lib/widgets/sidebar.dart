import 'package:material_ui/material_ui.dart';

import '../models.dart';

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

const List<double> kRowHeights = [44, 52, 60];
const List<double> kWidgetAreaHeights = [180, 120, 64];

/// One dense tab row: favicon + title + domain + state, 52px by default.
class TabRow extends StatelessWidget {
  const TabRow({
    super.key,
    required this.title,
    required this.domain,
    required this.stateLabel,
    required this.height,
    this.active = false,
    this.onTap,
  });

  final String title;
  final String domain;
  final String stateLabel;
  final double height;
  final bool active;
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
                    style: const TextStyle(
                      fontSize: 14,
                      color: VbColors.text,
                    ),
                  ),
                  Text(
                    stateLabel.isEmpty ? domain : '$domain ・ $stateLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: VbColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The sidebar overlay: opened only by tapping the floating pill.
/// Top 30% is a user-chosen widget area (empty by default); the tab
/// list is a dense vertical list; the bottom has the fixed 3 slots
/// (本体 / 子 / 履歴). Closes by left swipe, scrim tap, or ×.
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
    required this.listLength,
    required this.rowHeight,
    required this.onListLengthChanged,
    required this.onRowHeightChanged,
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
  final int listLength;
  final int rowHeight;
  final ValueChanged<int> onListLengthChanged;
  final ValueChanged<int> onRowHeightChanged;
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

  @override
  Widget build(BuildContext context) {
    final rowHeight = kRowHeights[widget.rowHeight];
    final pinned = widget.tabs.where((t) => t.pinned).toList();
    final today = widget.tabs.where((t) => !t.pinned).toList();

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
                      // Widget area (top ~30%, user-chosen, empty by default).
                      SizedBox(
                        height: kWidgetAreaHeights[widget.listLength],
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (widget.agentJob != null)
                                _AgentWidgetRow(job: widget.agentJob!)
                              else
                                _AddWidgetButton(onTap: widget.onAddAgentWidget),
                            ],
                          ),
                        ),
                      ),
                      // Project chips.
                      SizedBox(
                        height: 40,
                        child: Row(
                          children: [
                            Expanded(
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12),
                                children: widget.projects.map((p) {
                                  final active =
                                      p.id == widget.activeProjectId;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      label: Text(p.name),
                                      selected: active,
                                      onSelected: (_) =>
                                          widget.onSelectProject(p.id),
                                      selectedColor: VbColors.silver,
                                      backgroundColor: VbColors.surface,
                                      labelStyle: const TextStyle(
                                        color: VbColors.text,
                                        fontSize: 13,
                                      ),
                                      side: const BorderSide(
                                          color: VbColors.border),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.info_outline, size: 20),
                              tooltip: 'プロジェクトの詳細',
                              onPressed: widget.onOpenProjectSheet,
                            ),
                          ],
                        ),
                      ),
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
                              onPressed: () => showTabSettingsSheet(
                                context,
                                listLength: widget.listLength,
                                rowHeight: widget.rowHeight,
                                onListLengthChanged:
                                    widget.onListLengthChanged,
                                onRowHeightChanged: widget.onRowHeightChanged,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 20),
                              tooltip: '閉じる',
                              onPressed: widget.onClose,
                            ),
                          ],
                        ),
                      ),
                      // Tab list.
                      Expanded(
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
                                        ),
                                    ],
                                  ),
                      ),
                      // Bottom fixed 3 slots: 本体 / 子 / 履歴.
                      Container(
                        decoration: const BoxDecoration(
                          color: VbColors.surface,
                          border: Border(
                              top: BorderSide(color: VbColors.border)),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        child: Row(
                          children: ['本体', '子', '履歴']
                              .asMap()
                              .entries
                              .map((e) {
                            final active = e.key == _slotIndex;
                            return Expanded(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 4),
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
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  child: Text(e.value),
                                ),
                              ),
                            );
                          }).toList(),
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

/// Settings sheet: tab-list vertical length and row height.
/// Longer list shortens the widget area above it.
Future<void> showTabSettingsSheet(
  BuildContext context, {
  required int listLength,
  required int rowHeight,
  required ValueChanged<int> onListLengthChanged,
  required ValueChanged<int> onRowHeightChanged,
}) {
  const lengthLabels = ['短め', '標準', '長め'];
  const rowLabels = ['コンパクト', '標準', 'ゆったり'];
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
                  selected: listLength == i,
                  onSelected: (_) {
                    onListLengthChanged(i);
                    setSheetState(() {});
                  },
                );
              }),
            ),
            Slider(
              value: listLength.toDouble(),
              min: 0,
              max: 2,
              divisions: 2,
              label: lengthLabels[listLength],
              onChanged: (v) {
                onListLengthChanged(v.round());
                setSheetState(() {});
              },
            ),
            Text(
              '表示件数の目安: 約${[7, 9, 12][listLength]}件',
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
                  selected: rowHeight == i,
                  onSelected: (_) {
                    onRowHeightChanged(i);
                    setSheetState(() {});
                  },
                );
              }),
            ),
            Slider(
              value: rowHeight.toDouble(),
              min: 0,
              max: 2,
              divisions: 2,
              label: rowLabels[rowHeight],
              onChanged: (v) {
                onRowHeightChanged(v.round());
                setSheetState(() {});
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
}
