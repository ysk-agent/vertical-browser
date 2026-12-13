import 'dart:convert';

import 'models.dart';
import 'native_webview.dart';
import 'ripgrep.dart';

/// Tool registry for the in-app agent (pi-harness-style minimal Kotlin
/// harness, browser + MD specialised).
///
/// The agent is always an executor, never an information unit: these
/// tools are what it can do, and nothing else. The registry is the
/// single place a tool is added — a new tool is one [AgentTool] entry.
///
/// Status in v0:
/// - `searchMd` is fully implemented: the bundled ripgrep binary
///   ([RipgrepService]) searches the workspace MD/JSONL.
/// - `searchTabs` is implemented over the in-memory tab list.
/// - `readPage`, `saveMd`, and `summarise` are harness stubs for now:
///   the v0 agent widget is display-only and the Kotlin harness that
///   will drive them (read via the WebView controller, save to MD,
///   summarise) is not built yet. A stub answers with what is missing
///   instead of pretending to work.
typedef AgentToolRun = Future<String> Function(Map<String, Object?> args);

class AgentTool {
  const AgentTool({
    required this.name,
    required this.description,
    required this.run,
  });

  final String name;
  final String description;
  final AgentToolRun run;
}

class AgentTools {
  /// Builds the tool list. [ripgrep] serves `searchMd`; [tabs] is a
  /// getter for the current tab list, used by `searchTabs`.
  /// [webView] serves `readPage` through the natively-hosted
  /// WebView; without it `readPage` stays a stub.
  static List<AgentTool> build({
    required RipgrepService ripgrep,
    required List<BrowserTab> Function() tabs,
    NativeWebView? webView,
  }) {
    return [
      AgentTool(
        name: 'readPage',
        description: 'Read the active tab page as text.',
        run: (args) async {
          if (webView == null) return 'not yet wired in the v0 harness';
          final raw = await webView
              .evaluateJavascript('document.body.innerText');
          if (raw == null) return 'the page has no readable text';
          // The native side returns the JSON-encoded value, so a
          // string comes back quoted with escapes. Decode it
          // properly instead of stripping quotes (which would eat
          // quotation marks inside the text).
          String text;
          try {
            final decoded = jsonDecode(raw);
            text = decoded is String ? decoded : raw;
          } catch (_) {
            text = raw.replaceAll('"', '');
          }
          text = text.trim();
          if (text.isEmpty) return 'the page has no readable text';
          return text;
        },
      ),
      const AgentTool(
        name: 'saveMd',
        description: 'Save a page summary as Markdown in the workspace.',
        run: _notYetWired,
      ),
      AgentTool(
        name: 'searchTabs',
        description: 'Search open tabs by title or domain.',
        run: (args) async {
          final query = (args['query'] as String? ?? '').trim().toLowerCase();
          if (query.isEmpty) return 'query is required';
          final hits = tabs()
              .where((t) =>
                  t.title.toLowerCase().contains(query) ||
                  t.domain.toLowerCase().contains(query))
              .toList();
          if (hits.isEmpty) return 'no tabs match "$query"';
          return hits.map((t) => '${t.title} (${t.domain})').join('\n');
        },
      ),
      const AgentTool(
        name: 'summarise',
        description: 'Summarise a page into Markdown.',
        run: _notYetWired,
      ),
      AgentTool(
        name: 'searchMd',
        description:
            'Search the workspace MD/JSONL with ripgrep. args: query '
            '(required), subpath (optional, below the workspace root), '
            'maxResults (optional, default 200).',
        run: (args) async {
          final query = args['query'] as String? ?? '';
          final subpath = args['subpath'] as String?;
          final maxResults =
              args['maxResults'] as int? ?? RipgrepService.defaultMaxResults;
          final matches = await ripgrep.searchMd(
            query: query,
            subpath: subpath,
            maxResults: maxResults,
          );
          if (matches.isEmpty) return 'no matches for "$query"';
          return matches.map((m) => m.toString()).join('\n');
        },
      ),
    ];
  }

  static Future<String> _notYetWired(Map<String, Object?> args) async {
    return 'not yet wired in the v0 harness';
  }
}
