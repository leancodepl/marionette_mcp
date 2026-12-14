import 'dart:async';
import 'dart:io';

import 'package:marionette_cli/src/cli/broken_pipe.dart';
import 'package:marionette_cli/src/cli/marionette_command_runner.dart';

const _unhandledErrorExitCode = 255;

Future<void> main(List<String> arguments) async {
  // A failed stdout write is reported after the write call returned, so only
  // the zone sees it.
  await runZonedGuarded(() async {
    final exitCode = await MarionetteCommandRunner().run(arguments);
    // exit() drops buffered output.
    await stdout.flush();
    exit(exitCode);
  }, _handleUncaughtError);
}

void _handleUncaughtError(Object error, StackTrace stackTrace) {
  if (isBrokenPipe(error)) exit(brokenPipeExitCode);

  stderr
    ..writeln('Unhandled exception:')
    ..writeln(error)
    ..writeln(stackTrace);
  exit(_unhandledErrorExitCode);
}
