import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:marionette_cli/src/cli/marionette_command_runner.dart';
import 'package:marionette_cli/src/instance_registry.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late Process app;
  late String uri;
  late InstanceRegistry registry;

  setUpAll(() async {
    app = await Process.start(Platform.resolvedExecutable, [
      '--enable-vm-service=0',
      '--disable-service-auth-codes',
      // DDS would take over the printed URI after start-up and drop the
      // commands already connected to it ("Service connection disposed").
      '--no-dds',
      p.join('test', 'cli', 'fixtures', 'fake_app.dart'),
    ]);
    uri = await app.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .firstWhere((line) => line.startsWith('http'))
        .timeout(const Duration(seconds: 30));
  });

  tearDownAll(() async {
    app.kill();
    await app.exitCode;
  });

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('instance_command_session_');
    registry = InstanceRegistry(baseDir: p.join(tempDir.path, 'instances'));
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  Future<void> run(List<String> args) async {
    final exitCode = await MarionetteCommandRunner(registry: registry)
        .run(['--session-dir', tempDir.path, ...args]);
    expect(exitCode, 0);
  }

  Map<String, int> stepsPerSession() => {
        for (final dir in Directory(
          p.join(tempDir.path, '.marionette', 'sessions'),
        ).listSync().whereType<Directory>())
          p.basename(dir.path):
              File(p.join(dir.path, 'steps.md')).readAsLinesSync().length,
      };

  test('commands with the same --session title log into one session', () async {
    for (var i = 0; i < 3; i++) {
      await run(['--uri', uri, '--session', 'checkout', 'get-logs']);
    }

    expect(stepsPerSession().values, [3]);
  });

  test(
      'untitled commands for one registered instance log into one session, '
      'and registering it again starts another', () async {
    await registry.register('app', uri);
    await run(['-i', 'app', 'get-logs']);
    await run(['-i', 'app', 'get-logs']);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await registry.register('app', uri);
    await run(['-i', 'app', 'get-logs']);

    expect(stepsPerSession().values, unorderedEquals([2, 1]));
  });

  test('untitled commands with --uri get one session each', () async {
    await run(['--uri', uri, 'get-logs']);
    await run(['--uri', uri, 'get-logs']);

    expect(stepsPerSession().values, [1, 1]);
  });

  test('never logs the typed text, even when the app quotes it in an error',
      () async {
    // Fictitious; the quote, backslash and line break arrive JSON-escaped.
    const canary = r'CANARY "q" C:\path' '\nline2';

    final exitCode = await MarionetteCommandRunner(registry: registry).run([
      '--session-dir',
      tempDir.path,
      '--uri',
      uri,
      'enter-text',
      '--key',
      'note',
      '--input',
      canary,
    ]);

    expect(exitCode, 1);
    final steps = Directory(p.join(tempDir.path, '.marionette', 'sessions'))
        .listSync()
        .whereType<Directory>()
        .single;
    final line = File(p.join(steps.path, 'steps.md')).readAsStringSync();
    expect(line, contains('enter-text key=note input_len=24 -> error:'));
    expect(line, contains('Could not type "[redacted]"'));
    for (final leak in ['CANARY', 'C:', 'line2']) {
      expect(line, isNot(contains(leak)));
    }
  });
}
