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
/// the OS error, and those codes are the host's own: `EPIPE` (32) on Linux and
/// macOS, `ERROR_BROKEN_PIPE` (109) or `ERROR_NO_DATA` (232) on Windows.
///
/// **Matched per platform rather than as one set, because 32 is not a pipe
/// error on Windows.** There it is `ERROR_SHARING_VIOLATION` — a file another
/// process holds open — so a `register` or `unregister` that met a locked file
/// would have been read as the reader hanging up, exited 141 and said nothing,
/// leaving the user with a command that failed for a reason it never printed.
///
/// [onWindows] overrides the platform the codes are read as, so a test can hold
/// both sides of that on one machine.
bool isBrokenPipe(Object error, {bool? onWindows}) {
  if (error is! FileSystemException) return false;
  final errorCode = error.osError?.errorCode;
  if (errorCode == null) return false;
  return (onWindows ?? Platform.isWindows)
      ? errorCode == 109 || errorCode == 232
      : errorCode == 32;
}
