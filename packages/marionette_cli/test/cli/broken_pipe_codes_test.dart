import 'dart:io';

import 'package:marionette_cli/src/cli/broken_pipe.dart';
import 'package:test/test.dart';

FileSystemException _writeFailed(int code) => FileSystemException(
  'Failed to write to stdout',
  null,
  OSError('os error $code', code),
);

void main() {
  group('on Linux and macOS', () {
    test('EPIPE is a broken pipe', () {
      expect(isBrokenPipe(_writeFailed(32), onWindows: false), isTrue);
    });

    test('the Windows pipe codes are not', () {
      for (final code in [109, 232]) {
        expect(
          isBrokenPipe(_writeFailed(code), onWindows: false),
          isFalse,
          reason: '$code is not an errno this platform raises',
        );
      }
    });
  });

  group('on Windows', () {
    test('ERROR_BROKEN_PIPE and ERROR_NO_DATA are', () {
      for (final code in [109, 232]) {
        expect(
          isBrokenPipe(_writeFailed(code), onWindows: true),
          isTrue,
          reason: '$code is the reader hanging up',
        );
      }
    });

    test('ERROR_SHARING_VIOLATION is not, which is the whole point', () {
      // 32 is EPIPE on Linux and macOS and a locked file on Windows, so it
      // must reach the handler that prints the failure rather than exit 141
      // and say nothing.
      expect(isBrokenPipe(_writeFailed(32), onWindows: true), isFalse);
    });
  });

  test('anything that is not an OS error is not a broken pipe', () {
    expect(isBrokenPipe(StateError('not a pipe')), isFalse);
    expect(isBrokenPipe(const FileSystemException('no OS error')), isFalse);
  });
}
