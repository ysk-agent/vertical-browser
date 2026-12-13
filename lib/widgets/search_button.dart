import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'sidebar.dart';

/// Bottom-left search button with a mic badge.
/// Tap opens the search sheet (tabs / history / references).
/// Long-press shows the voice modal only while held; releasing
/// opens the search sheet with the recognised text, sliding up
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
              boxShadow: const [
                BoxShadow(
                  color: Colors.black12,
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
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

Future<void> showSearchSheet(
  BuildContext context, {
  required List<BrowserTab> tabs,
  required List<String> history,
  required List<Project> projects,
  required String initialQuery,
  required ValueChanged<String> onSelectTab,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => _SearchSheet(
      tabs: tabs,
      history: history,
      projects: projects,
      initialQuery: initialQuery,
      onSelectTab: onSelectTab,
    ),
  );
}

class _SearchSheet extends StatefulWidget {
  const _SearchSheet({
    required this.tabs,
    required this.history,
    required this.projects,
    required this.initialQuery,
    required this.onSelectTab,
  });

  final List<BrowserTab> tabs;
  final List<String> history;
  final List<Project> projects;
  final String initialQuery;
  final ValueChanged<String> onSelectTab;

  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  late final TextEditingController _controller;
  late String _query;

  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery;
    _controller = TextEditingController(text: _query);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.toLowerCase();
    final tabHits = widget.tabs
        .where((t) =>
            t.title.toLowerCase().contains(q) ||
            t.domain.toLowerCase().contains(q))
        .toList();
    final historyHits = widget.history
        .where((h) => h.toLowerCase().contains(q))
        .toList();
    final refHits = widget.projects
        .expand((p) => p.references)
        .where((r) => r.toLowerCase().contains(q))
        .toList();
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: _query.isEmpty,
            decoration: const InputDecoration(
              hintText: 'タブ・履歴・参照を検索',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 12),
          if (tabHits.isNotEmpty) ...[
            const Text('タブ',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final t in tabHits)
              ListTile(
                title: Text(t.title),
                subtitle: Text(t.domain),
                onTap: () {
                  Navigator.pop(context);
                  widget.onSelectTab(t.id);
                },
              ),
          ],
          if (historyHits.isNotEmpty) ...[
            const Text('履歴',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final h in historyHits) ListTile(title: Text(h)),
          ],
          if (refHits.isNotEmpty) ...[
            const Text('参照',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final r in refHits) ListTile(title: Text(r)),
          ],
          if (tabHits.isEmpty && historyHits.isEmpty && refHits.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('候補がありません',
                  style: TextStyle(color: VbColors.muted)),
            ),
        ],
      ),
    );
  }
}
