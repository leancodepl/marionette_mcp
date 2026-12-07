import 'dart:io';

/// The exit code the CLI ends with when nothing is reading its output any
/// more, as when `marionette get-interactive-elements | head -5` stops after
/// five lines. It is `128 + 13`, the status a shell reports for a process the
/// kernel ended with `SIGPIPE`, which is what tools like `git` and `grep` exit
/// with in the same situation.
const brokenPipeExitCode = 141;

/// Whether [error] is the OS reporting that the other end of the pipe is gone.
///
/// Dart reports a write to a closed pipe as a [FileSystemException] carrying
/// the OS error, so match on its code: `EPIPE` (32) on Linux and macOS,
/// `ERROR_BROKEN_PIPE` (109) or `ERROR_NO_DATA` (232) on Windows.
bool isBrokenPipe(Object error) {
  if (error is! FileSystemException) return false;
  final errorCode = error.osError?.errorCode;
  return errorCode == 32 || errorCode == 109 || errorCode == 232;
}
