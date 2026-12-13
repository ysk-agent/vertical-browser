import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../search.dart';
import 'sidebar.dart';

/// Bottom-left search button with a mic badge.
/// Tap opens the smart search sheet: type a query and run a Google
/// search (or Google AI Mode) in the WebView. This is NOT a tab
/// search — tabs, history and references are not filtered here.
/// Long-press shows the voice modal only while held; releasing
/// opens the smart search sheet with the recognised text, sliding up
/// cancels. Voice recognition is a stub in v0.
class SearchButton extends StatelessWidget {
  const SearchButton({
    super.key,
    required this.onTap,
    required this.onVoiceStart,
    required this.onVoiceMove,
    required this.onVoiceEnd,
  });

  final VoidCallback onTap;
  final VoidCallback onVoiceStart;
  final ValueChanged<bool> onVoiceMove;
  final VoidCallback onVoiceEnd;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPressStart: (_) => onVoiceStart(),
      onLongPressMoveUpdate: (details) {
        // Slide up to cancel.
        onVoiceMove(details.offsetFromOrigin.dy < -80);
      },
      onLongPressEnd: (_) => onVoiceEnd(),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: VbColors.surface,
              shape: BoxShape.circle,
              border: Border.all(color: VbColors.border),
              // No BoxShadow: a blurred shadow forces the raster
              // thread to do offscreen blur rendering every frame
              // while the WebView scrolls, and on the moto g05's
              // Mali-G52 that cost is paid out of the WebView
              // renderer's frame budget. The border alone marks
              // the button.
            ),
            child: const Icon(Icons.search, color: VbColors.text),
          ),
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: VbColors.text,
                shape: BoxShape.circle,
                border: Border.all(color: VbColors.surface, width: 2),
              ),
              child: const Icon(Icons.mic, size: 11, color: VbColors.surface),
            ),
          ),
        ],
      ),
    );
  }
}

/// Voice modal shown only while the search button is held.
/// In v0 the recognised text is a mock that appears step by step.
class VoiceModal extends StatelessWidget {
  const VoiceModal({
    super.key,
    required this.elapsedSeconds,
    required this.recognised,
    required this.cancelled,
  });

  final int elapsedSeconds;
  final String recognised;
  final bool cancelled;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black54,
      child: Center(
        child: Container(
          width: 280,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: VbColors.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                cancelled ? Icons.close : Icons.mic,
                size: 32,
                color: cancelled ? VbColors.waiting : VbColors.running,
              ),
              const SizedBox(height: 12),
              // Waveform (mock bars).
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(7, (i) {
                  final h = 8.0 + ((i * 7) % 16);
                  return Container(
                    width: 4,
                    height: h,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: VbColors.text,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 12),
              Text(
                cancelled ? 'キャンセルします' : recognised,
                style: const TextStyle(fontSize: 16, color: VbColors.text),
              ),
              const SizedBox(height: 6),
              Text(
                '$elapsedSeconds秒',
                style:
                    const TextStyle(fontSize: 12, color: VbColors.muted),
              ),
              const SizedBox(height: 6),
              const Text(
                '離すと検索 / 上にスライドでキャンセル',
                style: TextStyle(fontSize: 11, color: VbColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Damped-spring ease-out, modelled on iOS sheet / sidebar motion:
/// the panel covers most of the distance in the first ~60ms, then
/// settles smoothly with a barely visible (~0.6%) overshoot — fast
/// initial velocity, smooth deceleration, no bounce.
///
/// This is the underdamped spring step response
///   x(t) = 1 - e^(-ζωt)·(cos(ωd·t) + (ζ/√(1-ζ²))·sin(ωd·t)),
/// with damping ratio ζ = 0.85 and ω = 16. It is a curve, not a
/// simulation, so it can drive the dialog's route animation directly.
/// Yosuke's note on Apple (2026-12-13) is the reason this is here:
/// their essence is making low-spec devices feel comfortable, and
/// that is what the vertical browser is optimising for on moto g05.
class IosSpringCurve extends Curve {
  const IosSpringCurve();

  static const _zeta = 0.85;
  static const _omega = 16.0;

  @override
  double transform(double t) {
    final omegaD = _omega * math.sqrt(1 - _zeta * _zeta);
    final decay = math.exp(-_zeta * _omega * t);
    final ratio = _zeta / math.sqrt(1 - _zeta * _zeta);
    return 1 -
        decay *
            (math.cos(omegaD * t) + ratio * math.sin(omegaD * t));
  }
}

/// Called when the user runs a smart search: the trimmed [query] and
/// the chosen [mode] (Google search or AI Mode).
typedef SmartSearchCallback = void Function(String query, SearchMode mode);

/// Smart search sheet: a query field, a Google検索 / AI Mode switch,
/// and the past search history.
///
/// The sheet slides in from the LEFT, not from the bottom: a 200ms
/// ease-out slide, so it feels immediate. It opens as a full-height
/// panel (86% of the screen width, like the sidebar) and the query
/// field takes focus at once so the keyboard is already up.
///
/// The result opens in the WebView (as a subpage of the current tab,
/// via [onSmartSearch]); nothing here filters tabs, history or
/// references — that is deliberately not this button's job.
Future<void> showSearchSheet(
  BuildContext context, {
  required String initialQuery,
  required SearchMode initialMode,
  required List<String> searchHistory,
  required SmartSearchCallback onSmartSearch,
  required VoidCallback onClearHistory,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '検索を閉じる',
    barrierColor: Colors.black54,
    // Fast slide-in from the left on an iOS-style spring; the old
    // bottom sheet felt slow. ~60ms to cover most of the distance,
    // then a smooth settle inside 300ms.
    transitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (context, animation, secondaryAnimation) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Material(
          color: VbColors.background,
          child: SizedBox(
            width: MediaQuery.of(context).size.width * 0.86,
            height: double.infinity,
            child: SafeArea(
              child: _SearchSheet(
                initialQuery: initialQuery,
                initialMode: initialMode,
                searchHistory: searchHistory,
                onSmartSearch: onSmartSearch,
                onClearHistory: onClearHistory,
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      return SlideTransition(
        position:
            Tween<Offset>(begin: const Offset(-1, 0), end: Offset.zero)
                .animate(CurvedAnimation(
                    parent: animation, curve: const IosSpringCurve())),
        child: child,
      );
    },
  );
}

class _SearchSheet extends StatefulWidget {
  const _SearchSheet({
    required this.initialQuery,
    required this.initialMode,
    required this.searchHistory,
    required this.onSmartSearch,
    required this.onClearHistory,
  });

  final String initialQuery;
  final SearchMode initialMode;
  final List<String> searchHistory;
  final SmartSearchCallback onSmartSearch;
  final VoidCallback onClearHistory;

  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  late final TextEditingController _controller;
  late SearchMode _mode;
  late List<String> _history;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    // Cursor at the end, so a voice-recognised query can be edited
    // or searched as-is without moving the cursor first.
    _controller.selection =
        TextSelection.collapsed(offset: _controller.text.length);
    _mode = widget.initialMode;
    _history = List<String>.from(widget.searchHistory);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _canSearch => _controller.text.trim().isNotEmpty;

  void _submit([String? query]) {
    final q = (query ?? _controller.text).trim();
    if (q.isEmpty) return;
    Navigator.pop(context);
    widget.onSmartSearch(q, _mode);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Column(
        // Full-height panel: the history list expands to fill it.
        mainAxisSize: MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            // Focus at once so the keyboard is already up when the
            // panel slides in — no extra tap to start typing.
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              hintText: 'Googleで検索',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: SearchMode.values.map((m) {
              return ChoiceChip(
                label: Text(m.label),
                selected: _mode == m,
                onSelected: (_) => setState(() => _mode = m),
                selectedColor: VbColors.silver,
                backgroundColor: VbColors.surface,
                labelStyle: const TextStyle(color: VbColors.text),
                side: const BorderSide(color: VbColors.border),
              );
            }).toList(),
          ),
          if (_mode == SearchMode.aiMode)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'AI Mode で開きます（udm=50）',
                style: TextStyle(fontSize: 11, color: VbColors.muted),
              ),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _canSearch ? _submit : null,
              style: FilledButton.styleFrom(
                backgroundColor: VbColors.text,
                foregroundColor: VbColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                  _mode == SearchMode.aiMode ? 'AI Mode で検索' : '検索する'),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('検索履歴',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const Spacer(),
              if (_history.isNotEmpty)
                TextButton(
                  onPressed: () {
                    widget.onClearHistory();
                    setState(() => _history = []);
                  },
                  child: const Text('消去',
                      style: TextStyle(color: VbColors.muted)),
                ),
            ],
          ),
          if (_history.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('まだ検索履歴がありません',
                  style: TextStyle(color: VbColors.muted)),
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final h in _history)
                    ListTile(
                      leading:
                          const Icon(Icons.history, color: VbColors.muted),
                      title: Text(h),
                      contentPadding: EdgeInsets.zero,
                      onTap: () => _submit(h),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
