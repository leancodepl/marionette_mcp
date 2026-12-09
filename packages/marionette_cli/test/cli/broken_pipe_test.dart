@TestOn('!windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:marionette_cli/src/cli/broken_pipe.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// What `head -5` does to a command whose output it no longer reads.
///
/// The CLI writes to stdout through an asynchronous consumer, so the `EPIPE`
/// that comes back from a write to a closed pipe is not an exception a command
/// can catch. Without handling in the entrypoint it escapes as an unhandled
/// error: a stack trace on stderr and exit code 255.
void main() {
  test(
    'exits quietly when the reader closes the output pipe',
    () async {
      final home = Directory.systemTemp.createTempSync('marionette_cli_pipe');
      addTearDown(() => home.deleteSync(recursive: true));
      final instances =
          Directory(p.join(home.path, '.marionette', 'instances'))
            ..createSync(recursive: true);
      // Enough registered instances that `list` writes past a pipe buffer
      // (64 KiB on Linux), so it is still writing when the reader goes away.
      for (var i = 0; i < 1000; i++) {
        final name = 'instance-${i.toString().padLeft(4, '0')}';
        File(p.join(instances.path, '$name.json')).writeAsStringSync(
          jsonEncode({
            'name': name,
            'uri': 'http://127.0.0.1:${8000 + i}/AbCdEf=/',
            'registeredAt': '2026-12-01T10:00:00.000Z',
          }),
        );
      }

      final process = await Process.start(
        Platform.resolvedExecutable,
        ['bin/marionette.dart', 'list'],
        environment: {'HOME': home.path},
      );
      final stderrText = process.stderr.transform(utf8.decoder).join();
      late StreamSubscription<List<int>> stdoutSubscription;
      final firstChunk = Completer<void>();
      stdoutSubscription = process.stdout.listen(
        (_) {
          if (firstChunk.isCompleted) return;
          firstChunk.complete();
          stdoutSubscription.cancel();
        },
        onDone: () {
          if (!firstChunk.isCompleted) firstChunk.complete();
        },
      );

      await firstChunk.future;

      expect(await process.exitCode, brokenPipeExitCode);
      expect(await stderrText, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
