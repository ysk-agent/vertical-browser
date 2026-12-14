import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vertical_browser/agent_tools.dart';
import 'package:vertical_browser/models.dart';
import 'package:vertical_browser/ripgrep.dart';

/// One realistic `rg --json` match line, plus the surrounding
/// begin/end/summary lines the parser must skip.
const _sampleJson = '''
{"type":"begin","data":{"path":{"text":"notes.md"}}}
{"type":"match","data":{"path":{"text":"notes.md"},"lines":{"text":"vertical browser notes\\n"},"line_number":1,"absolute_offset":0,"submatches":[{"match":{"text":"vertical"},"start":0,"end":8}]}}
{"type":"match","data":{"path":{"text":"notes.md"},"lines":{"text":"second vertical line\\n"},"line_number":3,"absolute_offset":25,"submatches":[{"match":{"text":"vertical"},"start":7,"end":15}]}}
{"type":"end","data":{"path":{"text":"notes.md"},"binary_offset":null,"stats":{"elapsed":{"secs":0,"nanos":1},"searches":1,"searches_with_match":1,"bytes_searched":20,"bytes_printed":100,"matched_lines":2,"matches":2}}}
{"type":"summary","data":{"elapsed_total":{"human":"0.001s","secs":0,"nanos":1000},"stats":{"elapsed":{"secs":0,"nanos":1000},"searches":1,"searches_with_match":1,"bytes_searched":20,"bytes_printed":100,"matched_lines":2,"matches":2}}}
''';

void main() {
  group('RgArgs.build', () {
    const ws = '/data/data/dev.moriya.verticalbrowser/files/workspace';

    test('builds the exact argument list', () {
      final args = RgArgs.build(
        query: 'vertical',
        root: '$ws/browser',
        workspaceRoot: ws,
      );
      expect(args, [
        '--json',
        '--no-ignore',
        '-j',
        '2',
        '-g',
        '*.md',
        '-g',
        '*.jsonl',
        '--',
        'vertical',
        '$ws/browser',
      ]);
    });

    test('accepts the workspace root itself', () {
      final args = RgArgs.build(
        query: 'x',
        root: ws,
        workspaceRoot: ws,
      );
      expect(args.last, ws);
    });

    test('rejects a root outside the workspace', () {
      expect(
        () => RgArgs.build(
          query: 'x',
          root: '/data/data/dev.moriya.verticalbrowser/files/other',
          workspaceRoot: ws,
        ),
        throwsArgumentError,
      );
      // A sibling whose name merely starts with "workspace" is not inside.
      expect(
        () => RgArgs.build(
          query: 'x',
          root: '${ws}2',
          workspaceRoot: ws,
        ),
        throwsArgumentError,
      );
      // `..` cannot escape either.
      expect(
        () => RgArgs.build(
          query: 'x',
          root: '$ws/../other',
          workspaceRoot: ws,
        ),
        throwsArgumentError,
      );
    });

    test('rejects a blank query', () {
      expect(
        () => RgArgs.build(query: '  ', root: ws, workspaceRoot: ws),
        throwsArgumentError,
      );
    });
  });

  group('RgJson', () {
    test('parses match lines and skips begin/end/summary', () {
      final matches = RgJson.parseLines(_sampleJson);
      expect(matches, [
        const RgMatch(
          path: 'notes.md',
          lineNumber: 1,
          text: 'vertical browser notes',
        ),
        const RgMatch(
          path: 'notes.md',
          lineNumber: 3,
          text: 'second vertical line',
        ),
      ]);
    });

    test('ignores malformed and non-match lines', () {
      expect(RgJson.parseLine('not json'), isNull);
      expect(RgJson.parseLine('{"type":"begin","data":{}}'), isNull);
      expect(RgJson.parseLine(''), isNull);
      expect(RgJson.parseLines('garbage\n{"type":"summary","data":{}}'), isEmpty);
    });
  });

  group('RgProcessRunner with a real rg binary', () {
    late Directory tmp;
    late Directory ws;
    late String rg;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('rg-test-');
      ws = Directory('${tmp.path}/workspace')..createSync(recursive: true);
      File('${ws.path}/notes.md').writeAsStringSync(
        'vertical browser notes\nsecond line\n',
      );
      Directory('${ws.path}/sub').createSync();
      File('${ws.path}/sub/nested.md').writeAsStringSync('a vertical line\n');
      File('${ws.path}/log.jsonl').writeAsStringSync(
        '{"msg": "vertical event"}\n{"msg": "other"}\n',
      );
      File('${ws.path}/ignored.txt').writeAsStringSync('vertical in txt\n');
      // A .gitignore that hides *.md: --no-ignore must still find them.
      File('${ws.path}/.gitignore').writeAsStringSync('*.md\n');
      File('${ws.path}/many.md').writeAsStringSync(
        List.generate(10, (i) => 'capword line $i\n').join(),
      );

      // "Install" fixture: stage a runnable rg binary. On-device
      // the Kotlin side runs the native-library binary
      // (`nativeLibraryDir/librg.so`); here the VM path just needs
      // a real rg to execute, so the system binary is copied and
      // chmod +x'd the same way any staged binary would be.
      final systemRg = File('/usr/bin/rg');
      if (!systemRg.existsSync()) {
        // The VM is expected to have rg; skip instead of failing
        // somewhere it does not.
        return;
      }
      final installDir = Directory('${tmp.path}/rg')..createSync();
      rg = '${installDir.path}/rg';
      await systemRg.copy(rg);
      final chmod = await Process.run('chmod', ['755', rg]);
      expect(chmod.exitCode, 0);
    });

    tearDown(() async {
      await tmp.delete(recursive: true);
    });

    test('copied binary runs and searches MD/JSONL as --json', () async {
      if (!File('/usr/bin/rg').existsSync()) return;
      final version = await Process.run(rg, ['--version']);
      expect(version.exitCode, 0);
      expect(version.stdout as String, contains('ripgrep'));

      final args = RgArgs.build(
        query: 'vertical',
        root: ws.path,
        workspaceRoot: ws.path,
      );
      final res = await RgProcessRunner.run(
        binary: rg,
        args: args,
        maxResults: 200,
        timeout: const Duration(seconds: 10),
      );
      expect(res.truncated, isFalse);
      final paths = res.matches.map((m) => m.path).toList();
      expect(paths, contains('${ws.path}/notes.md'));
      expect(paths, contains('${ws.path}/sub/nested.md'));
      expect(paths, contains('${ws.path}/log.jsonl'));
      // Globs restrict the search to *.md / *.jsonl, and --no-ignore
      // defeats the .gitignore that hides *.md.
      expect(paths.every((p) => p.endsWith('.md') || p.endsWith('.jsonl')),
          isTrue);
      expect(
        res.matches.map((m) => m.text),
        contains('vertical browser notes'),
      );
    });

    test('maxResults caps the matches and reports truncation', () async {
      if (!File('/usr/bin/rg').existsSync()) return;
      final args = RgArgs.build(
        query: 'capword',
        root: ws.path,
        workspaceRoot: ws.path,
      );
      final res = await RgProcessRunner.run(
        binary: rg,
        args: args,
        maxResults: 3,
        timeout: const Duration(seconds: 10),
      );
      expect(res.matches, hasLength(3));
      expect(res.truncated, isTrue);
    });

    test('no matches returns empty instead of an error', () async {
      if (!File('/usr/bin/rg').existsSync()) return;
      final args = RgArgs.build(
        query: 'zzz-no-such-word-123',
        root: ws.path,
        workspaceRoot: ws.path,
      );
      final res = await RgProcessRunner.run(
        binary: rg,
        args: args,
        maxResults: 200,
        timeout: const Duration(seconds: 10),
      );
      expect(res.matches, isEmpty);
      expect(res.truncated, isFalse);
    });

    test('timeout kills a slow run', () async {
      expect(
        () => RgProcessRunner.run(
          binary: '/bin/sleep',
          args: const ['5'],
          maxResults: 10,
          timeout: const Duration(milliseconds: 200),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('AgentTools', () {
    test('searchTabs filters the in-memory tab list', () async {
      final tools = AgentTools.build(
        ripgrep: RipgrepService(),
        tabs: seedTabs,
      );
      final searchTabs =
          tools.firstWhere((t) => t.name == 'searchTabs');
      expect(await searchTabs.run({'query': 'zen'}),
          contains('Zen Browser'));
      expect(await searchTabs.run({'query': 'zzz'}), contains('no tabs match'));
      expect(await searchTabs.run({}), contains('query is required'));
    });

    test('searchMd goes through the channel and parses --json', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('dev.moriya.verticalbrowser/ripgrep'),
        (MethodCall call) async {
          switch (call.method) {
            case 'workspaceRoot':
              return '/tmp/ws';
            case 'install':
              return 'ripgrep 14.1.1';
            case 'search':
              expect(call.arguments['root'], '/tmp/ws');
              expect(call.arguments['query'], 'vertical');
              return {'json': _sampleJson, 'truncated': false};
            default:
              return null;
          }
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('dev.moriya.verticalbrowser/ripgrep'),
          null,
        );
      });

      final service = RipgrepService();
      expect(await service.ensureInstalled(), contains('ripgrep 14.1.1'));
      final tools = AgentTools.build(ripgrep: service, tabs: seedTabs);
      final searchMd = tools.firstWhere((t) => t.name == 'searchMd');
      final out = await searchMd.run({'query': 'vertical'});
      expect(out, contains('notes.md:1: vertical browser notes'));
      expect(out, contains('notes.md:3: second vertical line'));
    });

    test('registry lists the five agent tools', () {
      final tools = AgentTools.build(
        ripgrep: RipgrepService(),
        tabs: seedTabs,
      );
      expect(
        tools.map((t) => t.name),
        ['readPage', 'saveMd', 'searchTabs', 'summarise', 'searchMd'],
      );
    });
  });
}
