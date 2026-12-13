import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'sidebar.dart';

/// Project detail sheet: references and goals live here, not in the
/// tab list. The workspace is shown only as a path, labelled as
/// behind the UI. Tasks are also behind the UI, opened from here.
Future<void> showProjectSheet(
  BuildContext context, {
  required Project project,
}) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: Color(project.colorValue),
                  shape: BoxShape.circle,
                  border: Border.all(color: VbColors.border),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                project.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text('references',
              style: TextStyle(fontWeight: FontWeight.bold)),
          if (project.references.isEmpty)
            const Text('なし', style: TextStyle(color: VbColors.muted))
          else
            for (final r in project.references)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description, size: 18),
                title: Text(r, style: const TextStyle(fontSize: 13)),
              ),
          const SizedBox(height: 8),
          const Text('goals',
              style: TextStyle(fontWeight: FontWeight.bold)),
          if (project.goals.isEmpty)
            const Text('なし', style: TextStyle(color: VbColors.muted))
          else
            for (final g in project.goals)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.flag, size: 18),
                title: Text(g, style: const TextStyle(fontSize: 13)),
              ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.folder, size: 18),
            title: const Text('裏側（Workspace）',
                style: TextStyle(fontSize: 13)),
            subtitle: Text(
              project.workspacePath,
              style: const TextStyle(
                  fontSize: 12, color: VbColors.muted),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () {
                Navigator.pop(context);
                showTaskSheet(context);
              },
              child: const Text('タスクを見る'),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Tasks, behind the UI: fixed concepts task / subtasks / task
/// history, so the user can predict what comes next.
Future<void> showTaskSheet(BuildContext context) {
  const slots = ['タスク', 'サブタスク', '履歴'];
  const rows = [
    ['v0 の土台を作る', 'モックを Flutter に移す'],
    ['スキャフォールド', 'WebView の warm', 'CI の配線'],
    ['モック v4 を確認', '青アクセントを除去'],
  ];
  var slot = 0;
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheetState) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: List.generate(3, (i) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(slots[i]),
                    selected: slot == i,
                    onSelected: (_) => setSheetState(() => slot = i),
                  ),
                );
              }),
            ),
            const SizedBox(height: 8),
            for (final r in rows[slot])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.check_box_outline_blank,
                    size: 18),
                title: Text(r, style: const TextStyle(fontSize: 13)),
              ),
          ],
        ),
      ),
    ),
  );
}
