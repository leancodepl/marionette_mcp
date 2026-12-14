import 'dart:async';

import 'package:logging/logging.dart' as logging;

import '../session/session.dart';
import '../session/session_manager.dart';
import '../version.g.dart' as v;
import 'ui_support_library.dart';
import 'ui_support_report.dart';
import 'vm_service_connector.dart';

/// The phase in which an app connection failed.
enum AppConnectionFailureKind {
  versionMismatch,
  versionCheck,
  connection,
  timeout,
}

/// A connection failure without transport-specific presentation.
final class AppConnectionFailure {
  const AppConnectionFailure(this.kind, {this.cause, this.actualVersion});

  final AppConnectionFailureKind kind;
  final Object? cause;
  final String? actualVersion;
}

/// The outcome of a connection attempt and optional report setup.
final class AppConnectionResult {
  const AppConnectionResult({
    required this.generation,
    required this.uri,
    this.session,
    this.joinedSession = false,
    this.reportWarning,
    this.uiSupport,
    this.uiSupportError,
    this.failure,
  });

  final int generation;
  final String uri;
  final Session? session;

  /// Whether [session] is the one [AppConnectionService.connect] was asked
  /// to join, not a fresh one.
  final bool joinedSession;
  final Object? reportWarning;

  /// The app's UI integrations against the required scope, or null with
  /// [uiSupportError] when they could not be checked.
  final UiSupportReport? uiSupport;
  final Object? uiSupportError;
  final AppConnectionFailure? failure;
}

/// The outcome of closing a connection, including its original report session.
final class AppDisconnectionResult {
  const AppDisconnectionResult({this.closingSession, this.error});

  final Session? closingSession;
  final Object? error;
}

/// Owns app connection transitions, version checks, and optional report sessions.
class AppConnectionService {
  AppConnectionService({
    VmServiceConnector? connector,
    SessionManager? sessionManager,
    this.expectedVersion = v.version,
    this.connectTimeout = VmServiceConnector.defaultConnectTimeout,
    logging.Logger? logger,
    this.onConnected,
    this.onRetired,
    this.onSessionChanged,
  })  : connector = connector ?? VmServiceConnector(),
        sessionManager = sessionManager ?? SessionManager(),
        logger = logger ?? logging.Logger('AppConnectionService');

  final VmServiceConnector connector;
  final SessionManager sessionManager;
  final String expectedVersion;

  /// How long [connect] waits for the app, from opening the connection to
  /// the last setup call.
  final Duration connectTimeout;
  final logging.Logger logger;
  final Future<void> Function()? onConnected;
  final void Function()? onRetired;
  final void Function(Session?)? onSessionChanged;

  bool _disposed = false;
  int _generation = 0;
  Session? _session;
  Set<UiSupportLibrary>? _requiredUiLibraries;

  bool get isDisposed => _disposed;
  Session? get session => _session;

  /// The UI libraries a source preflight confirmed for the connected app,
  /// from [connect]; null when it gave none. Holds only for the current
  /// connection and code, so a reconnect, [appCodeChanged] or disconnect
  /// clears it.
  Set<UiSupportLibrary>? get requiredUiLibraries => _requiredUiLibraries;

  /// Called before a hot reload or hot restart changes the app's code.
  void appCodeChanged() => _requiredUiLibraries = null;

  /// Whether work belongs to the currently active transition.
  bool ownsConnection(int generation) =>
      !_disposed && generation == _generation;

  void _ensureCurrent(int generation) {
    if (!ownsConnection(generation)) {
      throw StateError('The app connection was closed or superseded.');
    }
  }

  void _setSession(Session? session) {
    _session = session;
    onSessionChanged?.call(session);
  }

  /// Connects and performs the binding handshake before opening a report.
  ///
  /// [requiredUiLibraries] is the scope the app's UI integrations are
  /// reported against. The whole call gives up after [connectTimeout].
  ///
  /// [joinSession] is a session the native lane opened for this run: it
  /// stays the session while connecting, and with session reports on the
  /// app's steps log into it instead of a fresh one.
  Future<AppConnectionResult> connect({
    required String uri,
    String? sessionTitle,
    String? sessionDir,
    Set<UiSupportLibrary>? requiredUiLibraries,
    Session? joinSession,
  }) async {
    final generation = ++_generation;
    logger.info('Connecting to app at $uri');
    _setSession(joinSession);
    _requiredUiLibraries = null;
    onRetired?.call();
    try {
      return await _connect(
        generation,
        uri: uri,
        sessionTitle: sessionTitle,
        sessionDir: sessionDir,
        requiredUiLibraries: requiredUiLibraries,
        joinSession: joinSession,
      ).timeout(connectTimeout);
    } on TimeoutException {
      logger.severe('Timed out connecting to app at $uri');
      // The attempt keeps running in the background; retiring its generation
      // stops it from changing the connection, the tools or the session.
      if (ownsConnection(generation)) {
        ++_generation;
        onRetired?.call();
        unawaited(connector.disconnect());
      }
      return AppConnectionResult(
        generation: generation,
        uri: uri,
        failure: const AppConnectionFailure(AppConnectionFailureKind.timeout),
      );
    }
  }

  Future<AppConnectionResult> _connect(
    int generation, {
    required String uri,
    required String? sessionTitle,
    required String? sessionDir,
    required Set<UiSupportLibrary>? requiredUiLibraries,
    required Session? joinSession,
  }) async {
    UiSupportReport? uiSupport;
    Object? uiSupportError;
    AppConnectionResult result({
      Session? session,
      Object? reportWarning,
      AppConnectionFailure? failure,
    }) =>
        AppConnectionResult(
          generation: generation,
          uri: uri,
          session: session,
          reportWarning: reportWarning,
          uiSupport: uiSupport,
          uiSupportError: uiSupportError,
          failure: failure,
        );

    try {
      _ensureCurrent(generation);
      await connector.connect(uri, timeout: connectTimeout);
      _ensureCurrent(generation);
      try {
        final bindingVersion = await connector.getVersion();
        _ensureCurrent(generation);
        if (bindingVersion != expectedVersion) {
          await connector.disconnect();
          _ensureCurrent(generation);
          return result(
            failure: AppConnectionFailure(
              AppConnectionFailureKind.versionMismatch,
              actualVersion: bindingVersion,
            ),
          );
        }
      } catch (err) {
        logger.warning('Failed to check binding version', err);
        if (ownsConnection(generation)) {
          await connector.disconnect();
        }
        return result(
          failure: AppConnectionFailure(
            AppConnectionFailureKind.versionCheck,
            cause: err,
          ),
        );
      }

      await onConnected?.call();
      _ensureCurrent(generation);
      var reportsEnabled = false;
      try {
        reportsEnabled = await connector.getSessionReportsEnabled();
      } catch (err) {
        logger.warning(
          'Failed to read binding configuration; continuing without '
          'session reports',
          err,
        );
      }
      try {
        uiSupport = await connector.inspectUiSupport(
          requiredLibraries: requiredUiLibraries,
        );
      } catch (err) {
        logger.warning('Failed to check UI integrations', err);
        uiSupportError = err;
      }
      _ensureCurrent(generation);
      _requiredUiLibraries = requiredUiLibraries;
      if (!reportsEnabled) {
        _setSession(joinSession);
        return result();
      }
      if (joinSession != null) {
        _setSession(joinSession);
        return AppConnectionResult(
          generation: generation,
          uri: uri,
          session: joinSession,
          joinedSession: true,
          uiSupport: uiSupport,
          uiSupportError: uiSupportError,
        );
      }
      try {
        final session = sessionManager.create(
          title: sessionTitle,
          baseDirOverride: sessionDir,
        );
        _setSession(session);
        return result(session: session);
      } catch (err) {
        logger.warning(
          'Failed to open session directory; continuing without '
          'session reports',
          err,
        );
        _setSession(null);
        return result(reportWarning: err);
      }
    } catch (err) {
      logger.severe('Failed to connect to app', err);
      return result(
        failure: AppConnectionFailure(
          AppConnectionFailureKind.connection,
          cause: err,
        ),
      );
    }
  }

  /// Retires registrations before closing, preserving a newer session.
  Future<AppDisconnectionResult> disconnect() async {
    final generation = ++_generation;
    final closingSession = _session;
    logger.info('Disconnecting from app');
    _requiredUiLibraries = null;
    try {
      onRetired?.call();
      await connector.disconnect();
      if (ownsConnection(generation)) _setSession(null);
      return AppDisconnectionResult(closingSession: closingSession);
    } catch (err) {
      logger.severe('Error during disconnect', err);
      return AppDisconnectionResult(closingSession: closingSession, error: err);
    }
  }

  /// Retires all work and releases the active connection and report.
  Future<void> dispose() async {
    _disposed = true;
    ++_generation;
    _requiredUiLibraries = null;
    onRetired?.call();
    _setSession(null);
    await connector.disconnect();
  }
}
