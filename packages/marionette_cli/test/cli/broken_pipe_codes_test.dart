import 'dart:io';

import 'package:marionette_cli/src/cli/broken_pipe.dart';
import 'package:test/test.dart';

FileSystemException _writeFailed(int code) => FileSystemException(
      'Failed to write to stdout',
      null,
      OSError('os error $code', code),
    );

void main() {
  test('32 is a broken pipe on Linux and macOS', () {
    for (final os in ['linux', 'macos']) {
      expect(isBrokenPipe(_writeFailed(32), operatingSystem: os), isTrue);
    }
  });

  test('109 and 232 are a broken pipe on Windows', () {
    for (final code in [109, 232]) {
      expect(
        isBrokenPipe(_writeFailed(code), operatingSystem: 'windows'),
        isTrue,
      );
    }
  });

  test('32 is not a broken pipe on Windows', () {
    expect(isBrokenPipe(_writeFailed(32), operatingSystem: 'windows'), isFalse);
  });

  test('an error without an OS error is not a broken pipe', () {
    expect(isBrokenPipe(StateError('not a pipe')), isFalse);
    expect(isBrokenPipe(const FileSystemException('no OS error')), isFalse);
  });
}
