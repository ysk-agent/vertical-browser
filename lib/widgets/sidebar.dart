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
    // History rows carry no domain, so a state label alone must not
    // render as a dangling " ・ 復元" — show the label on its own.
    final meta = stateLabel.isEmpty
        ? domain
        : (domain.isEmpty ? stateLabel : '$domain ・ $stateLabel');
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
                    meta,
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

/// A tab row that can be swiped right to delete it.
///
/// Right swipe is not the usual convention — the usual right swipe
/// elsewhere goes back or opens something — but on a phone it is the
/// one-handed way to reach a delete, and Yosuke accepted that
/// trade-off. The gesture is discoverable: a one-time hint is shown
/// above the list until the first delete, and the settings screen
/// explains it.
///
/// Drag handling uses raw [Listener] pointer events (like the left
/// pill's state machine in v0.1.2), not a gesture recognizer, so it
/// never competes with the sidebar panel's own left-swipe-to-close
/// recognizer: the panel ignores rightward movement, and the row
/// ignores leftward movement. A drag only becomes a delete swipe
/// once it is clearly horizontal (dx > 10 and dx > 1.5x |dy|); a
/// clearly vertical drag is a list scroll and is ignored.
///
/// While dragging, the row follows the finger and reveals a red
/// delete background (trash icon + 削除). Releasing past 80px — or
/// past 40px with a rightward fling faster than 500px/s — slides the
/// row out and deletes the tab; releasing short of that slides the
/// row back. There is no undo SnackBar: a deleted tab always lands
/// in the history (closed tabs) slot, and tapping its row there
/// restores it.
class SwipeToDeleteTabRow extends StatefulWidget {
  const SwipeToDeleteTabRow({
    super.key,
    required this.child,
    required this.onDelete,
    this.onLongPress,
  });

  final Widget child;
  final VoidCallback onDelete;

  /// Long-press on the row (e.g. to open the tab menu). Fired with
  /// the press's global position so the menu can open near the row.
  /// Distinct from the swipe: a long-press needs a still finger for
  /// ~500ms, a delete swipe needs clear rightward movement — the
  /// gesture arena sorts them out, and the raw Listener tracking
  /// below does not participate in it.
  final ValueChanged<Offset>? onLongPress;

  @override
  State<SwipeToDeleteTabRow> createState() => _SwipeToDeleteTabRowState();
}

class _SwipeToDeleteTabRowState extends State<SwipeToDeleteTabRow>
    with SingleTickerProviderStateMixin {
  /// Release past this offset deletes, whatever the speed.
  static const double _confirmDx = 80;

  /// With a fast rightward fling this smaller offset is enough.
  static const double _flingDx = 40;

  /// Fling speed (logical pixels per second) for the short confirm.
  static const double _flingVelocity = 500;

  late final AnimationController _anim;
  double _animFrom = 0;
  double _animTo = 0;
  VoidCallback? _animDone;

  double _dragDx = 0;
  bool _tracking = false;
  bool _dragging = false;
  bool _dismissing = false;
  double _startX = 0;
  double _startY = 0;
  double _lastX = 0;
  Duration _lastTime = Duration.zero;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    )
      ..addListener(() {
        if (!mounted) return;
        final t = Curves.easeOut.transform(_anim.value);
        setState(() => _dragDx = _animFrom + (_animTo - _animFrom) * t);
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          final done = _animDone;
          _animDone = null;
          done?.call();
        }
      });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  /// Slides the row to [target], calling [onDone] when it arrives.
  /// One listener pair, created once in initState, drives every
  /// slide, so a new slide mid-flight just restarts from the
  /// current offset.
  void _animateTo(double target, {VoidCallback? onDone}) {
    _animFrom = _dragDx;
    _animTo = target;
    _animDone = onDone;
    _anim.forward(from: 0);
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_dismissing) return;
    _anim.stop();
    _tracking = true;
    _dragging = false;
    _startX = event.position.dx;
    _startY = event.position.dy;
    _lastX = event.position.dx;
    _lastTime = event.timeStamp;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_tracking || _dismissing) return;
    final dx = event.position.dx - _startX;
    final dy = event.position.dy - _startY;
    if (!_dragging) {
      if (dx > 10 && dx > dy.abs() * 1.5) {
        _dragging = true;
      } else if (dy.abs() > 16 && dy.abs() > dx) {
        // Clearly vertical: this is a list scroll, not a delete.
        _tracking = false;
        return;
      } else {
        return;
      }
    }
    _lastX = event.position.dx;
    _lastTime = event.timeStamp;
    setState(() => _dragDx = dx > 160 ? 160.0 : dx);
  }

  void _onPointerUp(PointerUpEvent event) {
    if (!_tracking) return;
    _tracking = false;
    if (!_dragging) return;
    final dtMicros = (event.timeStamp - _lastTime).inMicroseconds;
    final velocity = dtMicros > 0
        ? (event.position.dx - _lastX) / dtMicros * 1000000
        : 0.0;
    if (_dragDx >= _confirmDx ||
        (_dragDx >= _flingDx && velocity > _flingVelocity)) {
      _dismissing = true;
      final width = context.size?.width ?? 320.0;
      _animateTo(width, onDone: () {
        if (mounted) widget.onDelete();
      });
    } else {
      _animateTo(0);
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (!_tracking) return;
    _tracking = false;
    if (_dragging) _animateTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final reveal = _dragDx >= _confirmDx ? 1.0 : _dragDx / _confirmDx;
    return GestureDetector(
      onLongPressStart: widget.onLongPress == null
          ? null
          : (details) {
              if (_dismissing) return;
              widget.onLongPress!(details.globalPosition);
            },
      child: Listener(
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: Stack(
        children: [
          // Delete background, revealed as the row slides right.
          Positioned.fill(
            child: Container(
              color: const Color(0xFFB3261E),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.centerLeft,
              child: Opacity(
                opacity: reveal,
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.delete_outline,
                        size: 20, color: Colors.white),
                    SizedBox(width: 6),
                    Text(
                      '削除',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Transform.translate(
            offset: Offset(_dragDx, 0),
            child: widget.child,
          ),
        ],
      ),
      ),
    );
  }
}

/// The sidebar overlay: opened only by tapping the floating pill.
/// Top is a minimal user-chosen widget area (empty by default: just
/// the 52px add button; it grows only as widgets stack, capped at
/// the settings screen's fraction of the screen height); the tab
/// list is a dense vertical list whose height is capped by the
/// list-length setting, and the slack the list does not use sits
/// below the last tab row, not between the widget area and the
/// list; the bottom has the project bar at thumb reach and the
/// fixed 3 slots (本体 / 子 / 履歴) plus the widget-picker grid
/// button. Closes by left swipe, scrim tap, or ×. Tab rows can
/// be swiped right to delete them; a deleted tab lands in the history
/// slot, where tapping its row restores it.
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
    required this.onDeleteTab,
    required this.onRestoreHistory,
    required this.onAddTab,
    required this.onTogglePinTab,
    required this.onDuplicateTab,
    required this.onCopyTabUrl,
    required this.onShareTabUrl,
    this.restorableHistory = const {},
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

  /// Deletes the tab with this id (right swipe on its row).
  final ValueChanged<String> onDeleteTab;

  /// Restores a tab closed earlier, by its history display string.
  final ValueChanged<String> onRestoreHistory;

  /// Adds a new blank tab (the + button in the tab list header).
  final VoidCallback onAddTab;

  /// Toggles the tab's pin (long-press menu). The sidebar stays
  /// open after the toggle.
  final ValueChanged<String> onTogglePinTab;

  /// Duplicates the tab (long-press menu): a copy right after the
  /// original, made active.
  final ValueChanged<String> onDuplicateTab;

  /// Copies the tab's current URL to the clipboard (long-press
  /// menu).
  final ValueChanged<String> onCopyTabUrl;

  /// Shares the tab's URL with Android's share sheet (long-press
  /// menu).
  final ValueChanged<String> onShareTabUrl;

  /// History entries that can be restored (a closed tab was stored
  /// for them). Every history entry has one now: seed entries are
  /// backed by the seed closed tabs, so all of them restore.
  final Set<String> restorableHistory;

  final List<String> history;

  @override
  State<SidebarOverlay> createState() => SidebarOverlayState();
}

/// Public so the parent can trigger the animated close (for the
/// system back gesture) via a GlobalKey.
class SidebarOverlayState extends State<SidebarOverlay>
    with SingleTickerProviderStateMixin {
  // Bottom slots: 0 本体 (tabs) / 1 子 (subtabs) / 2 履歴 (history).
  int _slotIndex = 0;
  double _dragDx = 0;

  /// Slide/fade animation: 0 = fully closed (panel off-screen left,
  /// scrim transparent), 1 = fully open. Plays forward on open and
  /// reverses on close, so the close is the exact reverse of the
  /// open — the panel retracts left instead of vanishing, which
  /// read as the sidebar "spreading" when the close was instant.
  /// 150ms with an ease-out curve: fast at first, settling gently
  /// (iOS-style). A linear 250ms slide read as slow and mechanical.
  late final AnimationController _slide;

  /// The eased slide value driving the panel offset and the scrim
  /// opacity. The forward curve is easeOutCubic (fast start, gentle
  /// settle on open). The reverse curve is easeInCubic — not a
  /// different feel, but the mirror that makes the close ease out
  /// too: CurvedAnimation applies the reverse curve to the
  /// controller value as it falls 1→0, so easeInCubic there is fast
  /// at the start of the close and slow at the end, the same
  /// ease-out feel as the open. Using easeOutCubic for both would
  /// make the close start slow and accelerate away (ease-in).
  late final Animation<double> _slideEased;

  /// True once a close animation has started; guards against the
  /// × button, scrim, and drag end all firing at once.
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );
    _slideEased = CurvedAnimation(
      parent: _slide,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    // Slide in from the left on open.
    _slide.forward();
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  /// Closes with the slide-out animation, then removes the overlay.
  /// The panel slides left and the scrim fades; only when the
  /// animation finishes is the parent told to drop the overlay, so
  /// the close reads as a retraction, not a vanish.
  void closeAnimated() {
    if (_closing) return;
    _closing = true;
    _slide.reverse().then((_) {
      if (mounted) widget.onClose();
    });
  }

  /// Long-press menu for a tab row, opened near the row. Choosing
  /// an item runs it and closes the menu; tapping outside closes
  /// only the menu (showMenu's own route), leaving the sidebar
  /// open. The pin item reflects the tab's state.
  Future<void> _showTabMenu(BrowserTab tab, Offset position) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final size = overlay?.size ?? MediaQuery.of(context).size;
    final result = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        size.width - position.dx,
        size.height - position.dy,
      ),
      items: [
        PopupMenuItem(
          value: 'pin',
          child: Text(tab.pinned ? 'ピン留めを外す' : 'ピン留めする'),
        ),
        const PopupMenuItem(
          value: 'close',
          child: Text('タブを閉じる'),
        ),
        const PopupMenuItem(
          value: 'duplicate',
          child: Text('タブを複製する'),
        ),
        const PopupMenuItem(
          value: 'copy',
          child: Text('URLをコピー'),
        ),
        const PopupMenuItem(
          value: 'share',
          child: Text('共有'),
        ),
      ],
    );
    switch (result) {
      case 'pin':
        widget.onTogglePinTab(tab.id);
      case 'close':
        widget.onDeleteTab(tab.id);
      case 'duplicate':
        widget.onDuplicateTab(tab.id);
      case 'copy':
        widget.onCopyTabUrl(tab.id);
      case 'share':
        widget.onShareTabUrl(tab.id);
    }
  }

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
      closeAnimated();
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
      // Child slot lists subpages only: the main page is the tab
      // itself (shown in the 本体 slot and as the pill), so listing
      // it here as "メイン" made a search result sitting in the tab
      // look like it was a child page.
      rows = _activeTab.subpages.length - 1 < 0
          ? 0
          : _activeTab.subpages.length - 1;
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

    final panelWidth = MediaQuery.of(context).size.width * 0.86;

    // The slide drives both the panel and the scrim, so open and
    // close are exact reverses: the panel slides in from the left
    // while the scrim fades in, and slides back out to the left
    // while the scrim fades out. The drag offset adds to the slide
    // offset, so a swipe-to-close continues smoothly from where
    // the finger left the panel.
    return AnimatedBuilder(
      animation: _slideEased,
      builder: (context, child) {
        final slideDx = -panelWidth * (1 - _slideEased.value) + _dragDx;
        return Stack(
          children: [
            // Scrim, fading with the slide.
            Opacity(
              opacity: _slideEased.value,
              child: GestureDetector(
                onTap: closeAnimated,
                child: Container(color: Colors.black54),
              ),
            ),
            // Panel, following the finger while swiping left. The
            // panel content is the AnimatedBuilder's child, so it is
            // built once and cached: the slide only moves the layer
            // instead of rebuilding the whole tab list every frame.
            Transform.translate(
              offset: Offset(slideDx, 0),
              child: child,
            ),
          ],
        );
      },
      // The panel content, cached across animation ticks and
      // rasterized once into its own layer (RepaintBoundary), so
      // the slide is a cheap layer transform on the GPU instead
      // of a full re-raster of the tab list every frame. The drag
      // recognizer lives here (inside the cached child) so the
      // panel still follows the finger while swiping.
      child: RepaintBoundary(
        child: Align(
          alignment: Alignment.centerLeft,
          child: GestureDetector(
            onHorizontalDragUpdate: _onDragUpdate,
            onHorizontalDragEnd: _onDragEnd,
            child: Container(
              width: panelWidth,
              height: double.infinity,
              color: VbColors.background,
                child: SafeArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Widget area: minimal when empty. The old
                      // bordered box plus the "下の ⊞ から選ぶ" hint
                      // made an empty frame ~14% of the screen tall,
                      // and the Spacer below it left a ~29% blank band
                      // between the widget area and the tab list — a
                      // hole in the middle of the sidebar. Now the
                      // area is just its content: the 52px add button
                      // when empty, the 52px agent row when a widget
                      // is added. It grows only as widgets stack,
                      // still capped at the settings screen's fraction
                      // of the screen height. The hint text was
                      // redundant: the grid button at the bottom
                      // already opens the widget picker. The area can
                      // still be hidden entirely from the settings
                      // screen. The slack the tab list does not use
                      // now sits below the list (the Spacer after it),
                      // never between the widget area and the tabs, so
                      // the widget area, tab header, and tab rows form
                      // one contiguous block at the top, like the mock.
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
                                key: const ValueKey('widgetArea'),
                                padding: const EdgeInsets.all(12),
                                child: widget.agentJob != null
                                    ? _AgentWidgetRow(job: widget.agentJob!)
                                    : _AddWidgetButton(
                                        onTap: widget.onAddAgentWidget),
                              ),
                            ),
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
                              icon: const Icon(Icons.add, size: 20),
                              tooltip: '新しいタブ',
                              onPressed: widget.onAddTab,
                            ),
                            IconButton(
                              icon: const Icon(Icons.settings, size: 20),
                              tooltip: '設定',
                              onPressed: widget.onOpenSettings,
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 20),
                              tooltip: '閉じる',
                              onPressed: closeAnimated,
                            ),
                          ],
                        ),
                      ),
                      // One-time hint for the right-swipe delete: shown
                      // until the first delete (or until it is
                      // dismissed), then never again. The settings
                      // screen explains the gesture permanently.
                      if (!widget.settings.deleteHintShown)
                        Padding(
                          padding:
                              const EdgeInsets.fromLTRB(12, 4, 12, 0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: VbColors.surfaceMuted,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: VbColors.border),
                            ),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'タブを右へスワイプすると削除できます。削除したタブは履歴から復元できます。',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: VbColors.muted,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      widget.onSettingsChanged(
                                    widget.settings.copyWith(
                                        deleteHintShown: true),
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: VbColors.text,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8),
                                    minimumSize: const Size(0, 32),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: const Text('わかった'),
                                ),
                              ],
                            ),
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
                                    SwipeToDeleteTabRow(
                                      key: ValueKey('delete-${t.id}'),
                                      onDelete: () =>
                                          widget.onDeleteTab(t.id),
                                      onLongPress: (pos) =>
                                          _showTabMenu(t, pos),
                                      child: TabRow(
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
                                        onTap: () =>
                                            widget.onSelectTab(t.id),
                                      ),
                                    ),
                                  const _SectionHeader(label: '今日'),
                                  for (final t in today)
                                    SwipeToDeleteTabRow(
                                      key: ValueKey('delete-${t.id}'),
                                      onDelete: () =>
                                          widget.onDeleteTab(t.id),
                                      onLongPress: (pos) =>
                                          _showTabMenu(t, pos),
                                      child: TabRow(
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
                                        onTap: () =>
                                            widget.onSelectTab(t.id),
                                      ),
                                    ),
                                ],
                              )
                            : _slotIndex == 1
                                ? ListView(
                                    children: [
                                      if (_activeTab.subpages.length <= 1)
                                        const Padding(
                                          padding: EdgeInsets.fromLTRB(
                                              12, 10, 12, 4),
                                          child: Text(
                                            'サブページはありません',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: VbColors.muted,
                                            ),
                                          ),
                                        ),
                                      // Subpages only: index 0 is
                                      // the main page, not a child.
                                      for (var i = 1;
                                          i < _activeTab.subpages.length;
                                          i++)
                                        TabRow(
                                          title: _activeTab
                                              .subpages[i].title,
                                          domain: BrowserTab.domainOf(
                                              _activeTab.subpages[i].url),
                                          stateLabel:
                                              i == _activeTab.activeSubpage
                                                  ? '表示中'
                                                  : '$iページ目',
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
                                          stateLabel: widget
                                                  .restorableHistory
                                                  .contains(h)
                                              ? 'タップで復元'
                                              : '',
                                          height: rowHeight,
                                          titleFontSize: widget
                                              .settings.titleFontSize,
                                          metaFontSize:
                                              widget.settings.metaFontSize,
                                          onTap: widget.restorableHistory
                                                  .contains(h)
                                              ? () => widget
                                                  .onRestoreHistory(h)
                                              : null,
                                        ),
                                    ],
                                  ),
                      ),
                      // Slack: the space the tab list does not use. It
                      // sits below the last tab row, inside the list
                      // region, where empty list space is expected —
                      // never between the widget area and the tab list,
                      // where it read as a hole in the middle of the
                      // sidebar. The tab list itself keeps its content
                      // height (rows never stretch; the 4/7/12 cap
                      // still applies), so the blank is list padding,
                      // not stretched rows.
                      const Spacer(),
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
