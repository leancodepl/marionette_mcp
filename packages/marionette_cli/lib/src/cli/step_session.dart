import 'dart:io';

import 'package:marionette_cli/src/instance_registry.dart';
import 'package:marionette_mcp/src/session/session.dart';
import 'package:marionette_mcp/src/session/session_manager.dart';

/// Creates the session directory a CLI command logs its step into. A
/// directory that cannot be created only warns on stderr and returns null:
/// the command still runs, without a step log.
Session? createCliStepSession({String? title, String? baseDirOverride}) =>
    _openOrWarn(
      () => SessionManager()
          .create(title: title, baseDirOverride: baseDirOverride),
    );

/// Like [createCliStepSession], but resumes the run's session directory:
/// the one created under the same [title], or, without a title, for the
/// same [instanceKey] (see [SessionManager.createOrResume]).
Session? resumeCliStepSession({
  String? title,
  String? instanceKey,
  String? baseDirOverride,
}) =>
    _openOrWarn(
      () => SessionManager().createOrResume(
        title: title,
        instanceKey: instanceKey,
        baseDirOverride: baseDirOverride,
      ),
    );

/// The key a session directory of [instance] is marked with: its name and
/// registration time, so registering it again starts another run.
String cliInstanceKey(InstanceInfo instance) =>
    '${instance.name}@${instance.registeredAt.toUtc().toIso8601String()}';

Session? _openOrWarn(Session Function() open) {
  try {
    return open();
  } on FileSystemException catch (e) {
    stderr.writeln(
      'Warning: could not open a session directory, so this run will not be '
      'logged: $e',
    );
    return null;
  }
}

/// Appends [line] to the steps.md of [session], for a CLI command. A failed
/// write only warns on stderr: the command has already run.
///
/// Commands of one run may run in parallel, and [FileMode.append] seeks to
/// the end once when the file opens instead of on every write, so the
/// write seeks to the end only while it holds an exclusive lock.
void appendStepLine(Session session, String line) {
  try {
    final file = session.stepsFile.openSync(mode: FileMode.append)
      ..lockSync(FileLock.blockingExclusive);
    try {
      file
        ..setPositionSync(file.lengthSync())
        ..writeStringSync('$line\n');
    } finally {
      file.closeSync();
    }
  } on FileSystemException catch (e) {
    stderr.writeln('Warning: could not write to steps.md: $e');
  }
}
