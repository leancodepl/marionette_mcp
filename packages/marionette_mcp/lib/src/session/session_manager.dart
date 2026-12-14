import 'dart:io';

import 'package:marionette_mcp/src/session/session.dart';
import 'package:path/path.dart' as p;

/// Environment variable an MCP client sets to the project directory session
/// reports should live under. Read instead of the process's working
/// directory, which an MCP host does not reliably set to the repo root.
const sessionDirEnvVar = 'MARIONETTE_SESSION_DIR';

/// Number of most-recently-used session directories kept per project;
/// older ones are deleted the next time a session is created.
const defaultMaxSessions = 20;

/// Marker file recording the exact slug a CLI session directory was created
/// under. Resuming by title reads it back instead of matching a prefix of
/// the directory name, which would let "checkout" resume "checkout-flow-…"
/// and a title of "run" resume every untitled `run-<timestamp>` directory.
const _slugMarkerFileName = '.session-slug';

/// Marker file recording the registered instance (name and registration
/// time) an untitled CLI session directory was created for.
const _instanceMarkerFileName = '.session-instance';

/// A `disconnect` line in `steps.md`; `disconnect` never has a selector.
final _disconnectStepLine = RegExp(r'^- \[\d\d:\d\d:\d\d\] disconnect -> ');

/// Creates session directories under `.marionette/sessions/`, and prunes old
/// ones so the directory doesn't grow without bound.
class SessionManager {
  SessionManager({this.maxSessions = defaultMaxSessions});

  final int maxSessions;

  /// Creates a fresh session directory, named from the slugified [title] and
  /// a creation timestamp. One `connect` always produces exactly one session
  /// directory — there is no resuming: a title is purely a human-readable
  /// label, never a lookup key.
  ///
  /// [baseDirOverride] (a `connect` argument) takes priority over the
  /// [sessionDirEnvVar] environment variable; if neither is set, the base
  /// directory falls back to the process's current directory.
  Session create({String? title, String? baseDirOverride}) {
    final sessionsDir = _sessionsDir(baseDirOverride);
    final session =
        Session.open(_freshDirectory(sessionsDir, slugifySessionTitle(title)));
    _prune(sessionsDir, keep: session.directory.path);
    return session;
  }

  /// For the CLI, where every command is its own process: resumes the most
  /// recently used unconcluded session directory created under the same
  /// slugified [title], or, without a title, for the same [instanceKey];
  /// otherwise creates one and marks it with that key. With neither, this
  /// is [create].
  ///
  /// The lookup and the creation hold an exclusive lock on the sessions
  /// directory, so commands run in parallel for one run still share one
  /// directory.
  Session createOrResume({
    String? title,
    String? instanceKey,
    String? baseDirOverride,
  }) {
    final slug = slugifySessionTitle(title);
    final (markerFileName, key) = switch ((slug, instanceKey)) {
      (final String slug, _) => (_slugMarkerFileName, slug),
      (null, final String instanceKey) => (
          _instanceMarkerFileName,
          instanceKey
        ),
      (null, null) => (null, null),
    };
    if (markerFileName == null || key == null) {
      return create(title: title, baseDirOverride: baseDirOverride);
    }

    final sessionsDir = _sessionsDir(baseDirOverride);
    final lock = File(p.join(sessionsDir.path, '.lock'))
        .openSync(mode: FileMode.append)
      ..lockSync(FileLock.blockingExclusive);
    try {
      final existing = _mostRecentMatch(
        sessionsDir,
        (dir) =>
            _readMarker(dir, markerFileName) == key ||
            (slug != null && p.basename(dir.path).toLowerCase() == slug),
      );
      final Session session;
      if (existing != null) {
        session = Session.open(existing);
      } else {
        session = Session.open(_freshDirectory(sessionsDir, slug));
        File(p.join(session.directory.path, markerFileName))
            .writeAsStringSync(key);
      }
      _prune(sessionsDir, keep: session.directory.path);
      return session;
    } finally {
      lock.closeSync();
    }
  }

  Directory _sessionsDir(String? baseDirOverride) {
    final marionetteDir = Directory(
      p.join(_resolveBaseDir(baseDirOverride), '.marionette'),
    )..createSync(recursive: true);
    _ensureGitignored(marionetteDir);
    return Directory(p.join(marionetteDir.path, 'sessions'))
      ..createSync(recursive: true);
  }

  /// The most recently used directory in [sessionsDir] that [matches] and
  /// is not concluded (see [_isConcluded]).
  Directory? _mostRecentMatch(
    Directory sessionsDir,
    bool Function(Directory) matches,
  ) {
    final candidates = sessionsDir
        .listSync()
        .whereType<Directory>()
        .where((d) => matches(d) && !_isConcluded(d))
        .toList()
      ..sort((a, b) => _lastUsed(b).compareTo(_lastUsed(a)));
    return candidates.isEmpty ? null : candidates.first;
  }

  /// Whether [dir] holds a finished run: `report.md` exists, or `steps.md`
  /// logged a `disconnect`. A finished run is never resumed, so a later run
  /// under the same title can't append to it or overwrite its report.
  bool _isConcluded(Directory dir) {
    if (_hasReport(dir)) return true;
    final stepsFile = File(p.join(dir.path, 'steps.md'));
    if (!stepsFile.existsSync()) return false;
    return stepsFile.readAsLinesSync().any(_disconnectStepLine.hasMatch);
  }

  String? _readMarker(Directory dir, String fileName) {
    final marker = File(p.join(dir.path, fileName));
    if (!marker.existsSync()) return null;
    final value = marker.readAsStringSync().trim();
    return value.isEmpty ? null : value;
  }

  /// Writes `.marionette/.gitignore` (just `*`) the first time a session is
  /// created under a given base directory, so a consuming project's
  /// `.marionette/` is excluded from version control without the user
  /// having to remember to add it themselves — session reports (and their
  /// screenshots) are runtime output, not something to commit. Left alone
  /// once present, so a user's own edit to it is never overwritten.
  void _ensureGitignored(Directory marionetteDir) {
    final gitignore = File(p.join(marionetteDir.path, '.gitignore'));
    if (!gitignore.existsSync()) {
      gitignore.writeAsStringSync('*\n');
    }
  }

  String _resolveBaseDir(String? baseDirOverride) {
    if (baseDirOverride != null && baseDirOverride.trim().isNotEmpty) {
      return baseDirOverride;
    }
    final envDir = Platform.environment[sessionDirEnvVar];
    if (envDir != null && envDir.trim().isNotEmpty) return envDir;
    return Directory.current.path;
  }

  /// A directory under [sessionsDir] named from [slug] and the time,
  /// disambiguated with a numeric suffix if that name is already taken —
  /// e.g. two sessions created within the same timestamp-resolution window
  /// (minute granularity), which would otherwise silently share one
  /// directory.
  Directory _freshDirectory(Directory sessionsDir, String? slug) {
    final baseName = '${slug ?? 'run'}-${_timestamp()}';
    var candidate = Directory(p.join(sessionsDir.path, baseName));
    var suffix = 2;
    while (candidate.existsSync()) {
      candidate = Directory(p.join(sessionsDir.path, '$baseName-$suffix'));
      suffix++;
    }
    return candidate;
  }

  /// The most recent activity in [dir]: steps.md's own mtime once the
  /// session has logged anything, falling back to the directory's mtime for
  /// one that hasn't logged a step yet.
  DateTime _lastUsed(Directory dir) {
    final stepsFile = File(p.join(dir.path, 'steps.md'));
    if (stepsFile.existsSync()) return stepsFile.statSync().modified;
    return dir.statSync().modified;
  }

  /// Deletes every eligible session directory beyond the [maxSessions] most
  /// recently used (see [_lastUsed]). Never the directory at [keep], and
  /// never one that already has a `report.md` — a concluded run's report is
  /// a deliberately kept artifact, not disposable bookkeeping, so it must
  /// survive regardless of how many newer sessions (from either transport)
  /// get created after it.
  void _prune(Directory sessionsDir, {required String keep}) {
    final dirs = sessionsDir
        .listSync()
        .whereType<Directory>()
        .where((d) => d.path != keep && !_hasReport(d))
        .toList()
      ..sort((a, b) => _lastUsed(b).compareTo(_lastUsed(a)));
    final keepOthers = maxSessions > 0 ? maxSessions - 1 : 0;
    for (final dir in dirs.skip(keepOthers)) {
      dir.deleteSync(recursive: true);
    }
  }

  bool _hasReport(Directory dir) =>
      File(p.join(dir.path, 'report.md')).existsSync();

  String _timestamp() {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}'
        'T${two(now.hour)}${two(now.minute)}';
  }
}

/// Longest slug kept from a session title — well under common filesystem
/// filename limits (255 bytes) even after the `-<timestamp>` suffix and a
/// possible `-<n>` collision suffix are appended.
const _maxSessionSlugLength = 60;

/// The slug a session directory is named from: [title] lowercased, with
/// runs of other characters turned into `-`, truncated; null when nothing
/// is left.
String? slugifySessionTitle(String? title) {
  if (title == null) return null;
  var slug = title
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > _maxSessionSlugLength) {
    slug =
        slug.substring(0, _maxSessionSlugLength).replaceAll(RegExp(r'-+$'), '');
  }
  return slug.isEmpty ? null : slug;
}
