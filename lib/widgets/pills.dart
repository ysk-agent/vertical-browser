import 'dart:async';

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
    this.onChipsChanged,
  });

  final BrowserTab tab;
  final ValueChanged<int> onSelectSubpage;

  /// Reports when the long-press chip row opens or closes. The
  /// parent (BrowserScreen) uses it for touch routing: while the
  /// chips are open every touch goes to Flutter, because the chips
  /// extend above the pill's own bounds.
  final ValueChanged<bool>? onChipsChanged;

  @override
  State<BottomPill> createState() => _BottomPillState();
}

class _BottomPillState extends State<BottomPill> {
  bool _showChips = false;
  double _dragDx = 0;

  void _select(int i) {
    widget.onSelectSubpage(i);
    setState(() => _showChips = false);
    widget.onChipsChanged?.call(false);
  }

  void _toggleChips() {
    final next = !_showChips;
    setState(() => _showChips = next);
    widget.onChipsChanged?.call(next);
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
          onLongPress: _toggleChips,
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
              // No BoxShadow: a blurred shadow forces the raster
              // thread to do offscreen blur rendering every frame
              // while the WebView scrolls, and on the moto g05's
              // Mali-G52 that cost is paid out of the WebView
              // renderer's frame budget. The border alone marks
              // the pill.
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
///
/// Pointer handling is done with a raw [Listener] on purpose: the
/// previous version put onTap + onLongPress + onVerticalDragUpdate in
/// one GestureDetector, and on a real device the long-press recognizer
/// won the gesture arena whenever the finger paused even briefly
/// before moving, so the pill would not move at all. Here the states
/// are explicit — pending, dragging, drawer — and a drag that starts
/// before the 420ms long-press timer fires cancels the timer, so a
/// drag always moves the pill.
class LeftPill extends StatefulWidget {
  const LeftPill({
    super.key,
    required this.onOpenSidebar,
    required this.onSendShortcut,
    required this.top,
    required this.onMoved,
    this.onDrawerChanged,
  });

  final VoidCallback onOpenSidebar;
  final ValueChanged<String> onSendShortcut;
  final double top;
  final ValueChanged<double> onMoved;

  /// Reports when the long-press arc drawer opens or closes. The
  /// parent (BrowserScreen) uses it for touch routing: while the
  /// drawer is open every touch goes to Flutter, because the drawer
  /// items extend beyond the pill's own bounds.
  final ValueChanged<bool>? onDrawerChanged;

  @override
  State<LeftPill> createState() => _LeftPillState();
}

enum _PillMode { pending, dragging, drawer }

class _LeftPillState extends State<LeftPill> {
  bool _drawerOpen = false;
  int _hoverIndex = -1;

  // Raw-pointer drag/long-press state.
  _PillMode _mode = _PillMode.pending;
  Offset _downPos = Offset.zero;
  DateTime _downTime = DateTime.now();
  double _dragTop = 0;
  double _screenHeight = 800;
  Timer? _longPressTimer;

  // Arc offsets (right of the pill) for the drawer items.
  static const List<Offset> _arc = [
    Offset(56, -72),
    Offset(76, -28),
    Offset(76, 20),
    Offset(56, 64),
    Offset(28, 96),
  ];

  static const double _kDragSlop = 10;
  static const Duration _kLongPressDelay = Duration(milliseconds: 420);

  @override
  void dispose() {
    _longPressTimer?.cancel();
    super.dispose();
  }

  void _send(int i) {
    widget.onSendShortcut(kDrawerCommands[i].shortcut);
    setState(() {
      _drawerOpen = false;
      _hoverIndex = -1;
      _mode = _PillMode.pending;
    });
    widget.onDrawerChanged?.call(false);
  }

  // On the first frame after a cold start the window may not be
  // laid out yet, so MediaQuery height can be tiny (0 with a
  // translucent window, where the FlutterView is a TextureView) and
  // clamp(70, height - 70) would throw because the upper bound is
  // below the lower one. Pin to the lower bound until the window
  // reports its real size; the next rebuild fixes the position.
  double _clampTop(double top) {
    final max = _screenHeight - 70;
    if (max <= 70) return 70;
    return top.clamp(70, max);
  }

  void _onPointerDown(PointerDownEvent e) {
    _longPressTimer?.cancel();
    _mode = _PillMode.pending;
    _downPos = e.position;
    _downTime = DateTime.now();
    _dragTop = widget.top;
    _longPressTimer = Timer(_kLongPressDelay, () {
      if (!mounted || _mode != _PillMode.pending) return;
      setState(() {
        _mode = _PillMode.drawer;
        _drawerOpen = true;
      });
      widget.onDrawerChanged?.call(true);
    });
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_mode == _PillMode.drawer) {
      // Slide-and-release over the arc: nearest item to the finger.
      var best = -1;
      var bestDist = 48.0;
      final local = e.localPosition;
      for (var i = 0; i < _arc.length; i++) {
        final dx = local.dx - _arc[i].dx - 20;
        final dy = local.dy - _arc[i].dy - 8;
        final dist = dx * dx + dy * dy;
        if (dist < bestDist * bestDist) {
          bestDist = dist;
          best = i;
        }
      }
      if (best != _hoverIndex) setState(() => _hoverIndex = best);
      return;
    }
    if (_mode == _PillMode.pending) {
      final dy = e.position.dy - _downPos.dy;
      if (dy.abs() > _kDragSlop) {
        // Drag wins: cancel the pending long-press so the pill
        // always moves, even if the finger paused first.
        _longPressTimer?.cancel();
        setState(() {
          _mode = _PillMode.dragging;
          _dragTop = _clampTop(widget.top + dy);
        });
      }
      return;
    }
    if (_mode == _PillMode.dragging) {
      setState(() {
        _dragTop = _clampTop(widget.top + (e.position.dy - _downPos.dy));
      });
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    _longPressTimer?.cancel();
    if (_mode == _PillMode.drawer) {
      if (_hoverIndex >= 0) {
        _send(_hoverIndex);
      } else {
        setState(() {
          _drawerOpen = false;
          _hoverIndex = -1;
          _mode = _PillMode.pending;
        });
        widget.onDrawerChanged?.call(false);
      }
      return;
    }
    if (_mode == _PillMode.dragging) {
      final top = _dragTop;
      setState(() => _mode = _PillMode.pending);
      widget.onMoved(top);
      return;
    }
    // Pending + released quickly without moving: a tap.
    setState(() => _mode = _PillMode.pending);
    if (DateTime.now().difference(_downTime) <
        const Duration(milliseconds: 500)) {
      widget.onOpenSidebar();
    }
  }

  void _onPointerCancel(PointerCancelEvent e) {
    _longPressTimer?.cancel();
    if (_mode == _PillMode.drawer) {
      setState(() {
        _drawerOpen = false;
        _hoverIndex = -1;
        _mode = _PillMode.pending;
      });
      widget.onDrawerChanged?.call(false);
    } else if (_mode == _PillMode.dragging) {
      final top = _dragTop;
      setState(() => _mode = _PillMode.pending);
      widget.onMoved(top);
    } else {
      setState(() => _mode = _PillMode.pending);
    }
  }

  @override
  Widget build(BuildContext context) {
    _screenHeight = MediaQuery.of(context).size.height;
    final top = _mode == _PillMode.dragging
        ? _dragTop
        : _clampTop(widget.top);
    return Positioned(
      left: 0,
      top: top,
      // RepaintBoundary caches the pill's rasterization: it is
      // static while the WebView scrolls, so the raster thread
      // reuses the layer instead of re-rasterizing it every frame.
      // The boundary sits inside the Positioned (not around it),
      // because a Positioned must stay a direct child of the Stack.
      child: RepaintBoundary(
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
                      // No BoxShadow: same raster-cost reason as the
                      // bottom pill (see above) — the border alone
                      // marks the item.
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
          Listener(
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            // Wider transparent hit area than the visible pill so
            // the 28px edge is easy to grab with a thumb.
            child: Container(
              width: 40,
              height: 64,
              color: Colors.transparent,
              alignment: Alignment.centerLeft,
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
          ),
        ],
        ),
      ),
    );
  }
}
