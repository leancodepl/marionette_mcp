import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:marionette_mcp/src/session/session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('session_test_');
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  test('screenshots saved in parallel into one session all keep a file',
      () async {
    // CLI commands of one run share a session and may run in parallel.
    final directory = p.join(tempDir.path, 'session');
    const saves = 16;

    final paths = await Future.wait([
      for (var i = 0; i < saves; i++)
        Isolate.run(
          () => Session.open(Directory(directory)).saveScreenshots(
              [base64Encode(utf8.encode('capture $i'))]).single,
        ),
    ]);

    expect(paths.toSet(), hasLength(saves));
    final contents = {
      for (final path in paths) File(path).readAsStringSync(),
    };
    expect(contents, hasLength(saves));
  });
}
