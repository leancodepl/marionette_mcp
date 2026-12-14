import 'dart:io';

/// 128 + `SIGPIPE`, the status a shell reports for a process that `SIGPIPE`
/// ended.
const brokenPipeExitCode = 141;

const _epipe = 32;
const _errorBrokenPipe = 109;
const _errorNoData = 232;

/// Whether [error] is a write to a pipe whose reader is gone.
///
/// The codes are matched per platform, because 32 is `EPIPE` on Linux and
/// macOS but `ERROR_SHARING_VIOLATION`, a locked file, on Windows.
/// [operatingSystem] is the host OS in [Platform.operatingSystem] form.
bool isBrokenPipe(Object error, {String? operatingSystem}) {
  if (error is! FileSystemException) return false;
  final errorCode = error.osError?.errorCode;
  return (operatingSystem ?? Platform.operatingSystem) == 'windows'
      ? errorCode == _errorBrokenPipe || errorCode == _errorNoData
      : errorCode == _epipe;
}
