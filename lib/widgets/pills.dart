import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'sidebar.dart';

/// Bottom-centre single pill: the current subpage switcher.
/// Shows the current subpage name + dots (active dot elongated).
/// Long-press opens the candidates above it in a horizontal row of
/// chips; sliding the pill horizontally also switches.
class BottomPill extends StatefulWidget {
  const BottomPill({
    super.key,
    required this.tab,
    required this.onSelectSubpage,
  });

  final BrowserTab tab;
  final ValueChanged<int> onSelectSubpage;

  @override
  State<BottomPill> createState() => _BottomPillState();
}

class _BottomPillState extends State<BottomPill> {
  bool _showChips = false;
  double _dragDx = 0;

  void _select(int i) {
    widget.onSelectSubpage(i);
    setState(() => _showChips = false);
  }

  @override
  Widget build(BuildContext context) {
    final tab = widget.tab;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_showChips)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(tab.subpages.length, (i) {
                final active = i == tab.activeSubpage;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ActionChip(
                    label: Text(tab.subpages[i].title),
                    backgroundColor:
                        active ? VbColors.text : VbColors.surface,
                    labelStyle: TextStyle(
                      color:
                          active ? VbColors.surface : VbColors.text,
                      fontSize: 12,
                    ),
                    side: const BorderSide(color: VbColors.border),
                    onPressed: () => _select(i),
                  ),
                );
              }),
            ),
          ),
        GestureDetector(
          onLongPress: () => setState(() => _showChips = !_showChips),
          onHorizontalDragUpdate: (d) => _dragDx += d.delta.dx,
          onHorizontalDragEnd: (_) {
            if (_dragDx > 24 && tab.activeSubpage < tab.subpages.length - 1) {
              _select(tab.activeSubpage + 1);
            } else if (_dragDx < -24 && tab.activeSubpage > 0) {
              _select(tab.activeSubpage - 1);
            }
            _dragDx = 0;
          },
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: VbColors.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: VbColors.border),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black12,
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tab.activeTitle,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: VbColors.text,
                  ),
                ),
                const SizedBox(width: 10),
                Row(
                  children: List.generate(tab.subpages.length, (i) {
                    final active = i == tab.activeSubpage;
                    return GestureDetector(
                      onTap: () => _select(i),
                      child: Container(
                        width: active ? 16 : 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: active ? VbColors.text : VbColors.silver,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class DrawerCommand {
  const DrawerCommand(this.label, this.shortcut);
  final String label;
  final String shortcut;
}

const List<DrawerCommand> kDrawerCommands = [
  DrawerCommand('新しいタブ', 'Ctrl+T'),
  DrawerCommand('MD Clipper', 'Ctrl+Shift+M'),
  DrawerCommand('uBlock Origin', 'Ctrl+Shift+U'),
  DrawerCommand('FFMonkey', 'Ctrl+Shift+F'),
  DrawerCommand('翻訳', 'Ctrl+Shift+L'),
];

/// Left-edge pill: tap only opens the sidebar. Long-press (420ms)
/// expands an arc drawer around the pill; sliding the finger and
/// releasing sends that shortcut to the extension (v0: stub that
/// reports the send). Dragging the pill moves it.
class LeftPill extends StatefulWidget {
  const LeftPill({
    super.key,
    required this.onOpenSidebar,
    required this.onSendShortcut,
    required this.top,
    required this.onMoved,
  });

  final VoidCallback onOpenSidebar;
  final ValueChanged<String> onSendShortcut;
  final double top;
  final ValueChanged<double> onMoved;

  @override
  State<LeftPill> createState() => _LeftPillState();
}

class _LeftPillState extends State<LeftPill> {
  bool _drawerOpen = false;
  int _hoverIndex = -1;
  double _dragDy = 0;

  // Arc offsets (right of the pill) for the drawer items.
  static const List<Offset> _arc = [
    Offset(56, -72),
    Offset(76, -28),
    Offset(76, 20),
    Offset(56, 64),
    Offset(28, 96),
  ];

  void _send(int i) {
    widget.onSendShortcut(kDrawerCommands[i].shortcut);
    setState(() {
      _drawerOpen = false;
      _hoverIndex = -1;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      top: widget.top + _dragDy,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (_drawerOpen)
            ...List.generate(kDrawerCommands.length, (i) {
              final cmd = kDrawerCommands[i];
              final hovered = i == _hoverIndex;
              return Positioned(
                left: _arc[i].dx,
                top: _arc[i].dy,
                child: GestureDetector(
                  onTap: () => _send(i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color:
                          hovered ? VbColors.text : VbColors.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: VbColors.border),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black12,
                          blurRadius: 6,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Text(
                      '${cmd.label} ・ ${cmd.shortcut}',
                      style: TextStyle(
                        fontSize: 12,
                        color: hovered ? VbColors.surface : VbColors.text,
                      ),
                    ),
                  ),
                ),
              );
            }),
          GestureDetector(
            onTap: widget.onOpenSidebar,
            onLongPressStart: (_) =>
                setState(() => _drawerOpen = true),
            onLongPressMoveUpdate: (details) {
              // Nearest arc item to the finger.
              var best = -1;
              var bestDist = 48.0;
              for (var i = 0; i < _arc.length; i++) {
                final dx = details.localPosition.dx - _arc[i].dx - 20;
                final dy = details.localPosition.dy - _arc[i].dy - 8;
                final dist = dx * dx + dy * dy;
                if (dist < bestDist * bestDist) {
                  bestDist = dist;
                  best = i;
                }
              }
              setState(() => _hoverIndex = best);
            },
            onLongPressEnd: (_) {
              if (_hoverIndex >= 0) {
                _send(_hoverIndex);
              } else {
                setState(() => _drawerOpen = false);
              }
            },
            onVerticalDragUpdate: (details) {
              setState(() => _dragDy += details.delta.dy);
            },
            onVerticalDragEnd: (_) {
              widget.onMoved(widget.top + _dragDy);
              setState(() => _dragDy = 0);
            },
            child: Container(
              width: 28,
              height: 64,
              decoration: const BoxDecoration(
                color: VbColors.surface,
                borderRadius: BorderRadius.only(
                  topRight: Radius.circular(14),
                  bottomRight: Radius.circular(14),
                ),
                border: Border(
                  top: BorderSide(color: VbColors.border),
                  right: BorderSide(color: VbColors.border),
                  bottom: BorderSide(color: VbColors.border),
                ),
              ),
              child: const Icon(Icons.chevron_right,
                  size: 18, color: VbColors.muted),
            ),
          ),
        ],
      ),
    );
  }
}
