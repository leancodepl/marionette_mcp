import 'dart:async';
import 'dart:io';

import 'package:marionette_cli/src/cli/broken_pipe.dart';
import 'package:marionette_cli/src/cli/marionette_command_runner.dart';

Future<void> main(List<String> arguments) async {
  // Everything the CLI does runs in this zone, so an error that no command
  // handled ends here. The stdout writes of a long-running command (`mcp`,
  // `record-video`) are reported asynchronously, long after the write call
  // returned.
  await runZonedGuarded(
    () async {
      try {
        final exitCode = await MarionetteCommandRunner().run(arguments);
        // exit() drops whatever is still buffered, so let the last lines reach
        // the pipe first. The reader may have stopped reading by now, and that
        // write is the one that reports the broken pipe.
        await stdout.flush();
        exit(exitCode);
      } catch (error, stackTrace) {
        _handleUncaughtError(error, stackTrace);
      }
    },
    _handleUncaughtError,
  );
}

/// Ends the process on an error no command handled: quietly when nothing is
/// reading the output any more, since there is nowhere left to write a
/// message, and the way the VM reports an unhandled error otherwise.
void _handleUncaughtError(Object error, StackTrace stackTrace) {
  if (isBrokenPipe(error)) {
    exit(brokenPipeExitCode);
  }

  stderr
    ..writeln('Unhandled exception:')
    ..writeln(error)
    ..writeln(stackTrace);
  exit(255);
}
