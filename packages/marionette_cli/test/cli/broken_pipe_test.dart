@TestOn('!windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:marionette_cli/src/cli/broken_pipe.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test(
    'exits quietly when the reader closes the output pipe',
    () async {
      final home = Directory.systemTemp.createTempSync('marionette_cli_pipe');
      addTearDown(() => home.deleteSync(recursive: true));
      final instances = Directory(p.join(home.path, '.marionette', 'instances'))
        ..createSync(recursive: true);
      // About 1 MiB of output, many times a pipe buffer, so `list` is still
      // blocked on a write when the test stops reading after the first chunk.
      final padding = 'a' * 1000;
      for (var i = 0; i < 1000; i++) {
        final name = 'instance-${i.toString().padLeft(4, '0')}';
        File(p.join(instances.path, '$name.json')).writeAsStringSync(
          jsonEncode({
            'name': name,
            'uri': 'http://127.0.0.1:${8000 + i}/$padding=/',
            'registeredAt': '2026-12-01T10:00:00.000Z',
          }),
        );
      }

      final process = await Process.start(
        Platform.resolvedExecutable,
        ['bin/marionette.dart', 'list'],
        environment: {'HOME': home.path},
      );
      addTearDown(process.kill);
      final stderrText = process.stderr.transform(utf8.decoder).join();

      // Like `head`, read one chunk and close the pipe.
      await process.stdout.first;

      expect(await process.exitCode, brokenPipeExitCode);
      expect(await stderrText, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
