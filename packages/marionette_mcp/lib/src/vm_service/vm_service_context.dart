import 'dart:async';

import 'package:logging/logging.dart' as logging;
import 'package:marionette_mcp/src/formatting.dart';
import 'package:marionette_mcp/src/session/session.dart';
import 'package:marionette_mcp/src/session/session_manager.dart';
import 'package:marionette_mcp/src/session/step_logger.dart';
import 'package:marionette_mcp/src/version.g.dart' as v;
import 'package:marionette_mcp/src/vm_service/dynamic_extension_tools.dart';
import 'package:marionette_mcp/src/vm_service/tools/device_tools.dart';
import 'package:marionette_mcp/src/vm_service/tools/extension_tools.dart';
import 'package:marionette_mcp/src/vm_service/tools/gesture_tools.dart';
import 'package:marionette_mcp/src/vm_service/tools/inspection_tools.dart';
import 'package:marionette_mcp/src/vm_service/tools/keyboard_tools.dart';
import 'package:marionette_mcp/src/vm_service/tools/system_tools.dart';
import 'package:marionette_mcp/src/vm_service/tools/text_tools.dart';
import 'package:marionette_mcp/src/vm_service/ui_support_library.dart';
import 'package:marionette_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Context for managing VM service connection and registering MCP tools.
final class VmServiceContext {
  VmServiceContext({
    Duration connectTimeout = VmServiceConnector.defaultConnectTimeout,
  })  : connector = VmServiceConnector(),
        _connectTimeout = connectTimeout,
        _logger = logging.Logger('VmServiceContext'),
        _sessionManager = SessionManager(),
        _stepLogger = StepLogger();

  final VmServiceConnector connector;

  /// How long the `connect` tool waits for the app, from opening the
  /// connection to the last setup call.
  final Duration _connectTimeout;

  /// Bumped by every `connect` call and when one times out, so a call that
  /// was timed out or replaced can tell it must stop changing state.
  var _connectCalls = 0;

  final logging.Logger _logger;
  final SessionManager _sessionManager;
  final StepLogger _stepLogger;

  /// The UI libraries a source preflight confirmed for the connected app,
  /// from `connect`'s `required_ui_libraries`; null when it gave none. Holds
  /// only for the current connection and code, so a reconnect, hot reload or
  /// hot restart clears it.
  Set<UiSupportLibrary>? _requiredUiLibraries;

  /// Records tool calls into the session `connect` opens; shared with the
  /// native lane so its calls land in the same steps.md.
  StepLogger get stepLogger => _stepLogger;

  /// Owns the registry of dynamic extension tools across the lifetime of
  /// this context. Reused across connect/disconnect cycles so a previously
  /// disabled tool can be revived in place — see [DynamicExtensionTools].
  late final DynamicExtensionTools _dynamicTools;

  /// Registers all VM service related tools with the MCP server.
  ///
  /// Every tool is registered through [LoggedMcpServer] so each call is
  /// recorded to the active session's steps.md (see [StepLogger]) — except
  /// `connect`/`disconnect`, registered on the raw server: they own the
  /// version-compatibility handshake with the binding and the session
  /// lifecycle itself (`connect` clearing it before every attempt and
  /// setting it fresh on success; `disconnect` clearing it right after
  /// logging its own step, which the generic wrapper has no hook for), so
  /// they log manually instead of going through [LoggedMcpServer].
  /// Everything else is delegated to themed registration functions.
  ///
  /// With [enableNativeLane], `get_interactive_elements` points to
  /// `native_get_elements` when the app is not in front.
  void registerTools(McpServer server, {required bool enableNativeLane}) {
    final loggedServer = LoggedMcpServer(server, _stepLogger);
    _dynamicTools = DynamicExtensionTools(
      server: server,
      connector: connector,
      logger: _logger,
      stepLogger: _stepLogger,
    );
    _registerConnectionTools(server);
    registerInspectionTools(
      loggedServer,
      connector,
      _logger,
      nativeElements: enableNativeLane ? 'native_get_elements' : null,
      requiredUiLibraries: () => _requiredUiLibraries,
    );
    registerGestureTools(loggedServer, connector, _logger);
    registerTextTools(loggedServer, connector, _logger);
    registerKeyboardTools(loggedServer, connector, _logger);
    registerDeviceTools(loggedServer, connector, _logger);
    registerExtensionTools(loggedServer, connector, _logger);
    registerSystemTools(
      loggedServer,
      connector,
      _logger,
      onAppCodeChanged: () => _requiredUiLibraries = null,
    );
  }

  void _registerConnectionTools(McpServer server) {
    server
      ..registerTool(
        'connect',
        description:
            'Connects to a Flutter app via its VM service URI. This must be called before using any other tools. Pass the VM service URI as `flutter run` prints it (http://127.0.0.1:PORT/TOKEN=/); its ws://…/ws form and a DevTools link work as well. If the app enabled session reports (MarionetteConfiguration.enableSessionReports), this also opens a fresh session directory under .marionette/sessions/ where the step log and screenshots for this run are kept.',
        annotations: const ToolAnnotations(title: 'Connect to App'),
        inputSchema: ToolInputSchema(
          properties: {
            'uri': JsonSchema.string(
              description:
                  'VM service URI as `flutter run` prints it (e.g., http://127.0.0.1:8181/AbC=/), or its ws://…/ws form.',
            ),
            'session_title': JsonSchema.string(
              description:
                  'A short title for this run, e.g. "profile validation". '
                  'Keep it under ~60 characters — longer is truncated. '
                  'Ignored unless the app enabled session reports. '
                  'Slugified and timestamped into the session directory '
                  'name. Purely a human-readable label — every connect '
                  'opens its own fresh session directory, even if this '
                  'matches an earlier title. Falls back to "run-<timestamp>" '
                  'when omitted.',
            ),
            'required_ui_libraries': JsonSchema.array(
              items: JsonSchema.string(
                enumValues: [
                  for (final library in UiSupportLibrary.values)
                    library.wireName,
                ],
              ),
              uniqueItems: true,
              description:
                  'The extracted UI libraries the app uses, as found by '
                  "checking its active entrypoint's source imports, not its "
                  'lockfile: a library a dependency loads needs no '
                  'integration. connect then reports whether the app '
                  'configures their Marionette integrations. Omit when the '
                  'source was not checked; pass [] when it uses none.',
            ),
            'session_dir': JsonSchema.string(
              description:
                  'Base directory .marionette/sessions/ is created under. '
                  'Overrides the MARIONETTE_SESSION_DIR environment variable. '
                  'Only needed when the MCP client hasn\'t set that variable '
                  'and the process\'s working directory isn\'t the project root.',
            ),
          },
          required: ['uri'],
        ),
        callback: (args, extra) async {
          final uri = args['uri'] as String;
          // The input schema already rejects unknown and repeated names.
          final requiredUiLibraries = switch (args['required_ui_libraries']) {
            null => null,
            final wireNames => UiSupportLibrary.parseAll(wireNames),
          };
          _logger.info('Connecting to app at $uri');
          // A new connect attempt immediately supersedes whatever session
          // was active before, regardless of whether this attempt itself
          // succeeds — otherwise a call that slips in while this attempt is
          // still in flight (or after it fails) would append to a session
          // that's no longer the one actually in use. The exception is a
          // session native_connect opened under the same title: it stays
          // the run's session, and a successful connect joins it.
          final nativeSession = _stepLogger.nativeSession;
          final joinable = nativeSession != null &&
                  nativeSession.slug ==
                      slugifySessionTitle(args['session_title'] as String?)
              ? _stepLogger.session
              : null;
          if (joinable == null) {
            _stepLogger
              ..session = null
              ..nativeSession = null;
          }
          _requiredUiLibraries = null;

          final call = ++_connectCalls;
          bool isCurrent() => call == _connectCalls;
          CallToolResult result;
          try {
            result = await _connect(
              args,
              requiredUiLibraries,
              isCurrent,
              joinable,
            ).timeout(_connectTimeout);
          } on TimeoutException {
            _logger.severe('Timed out connecting to app at $uri');
            if (isCurrent()) {
              _connectCalls++;
              _disableDynamicTools();
              unawaited(connector.disconnect());
            }
            result = CallToolResult(
              isError: true,
              content: [
                TextContent(
                  text: 'Failed to connect to app at $uri: it did not answer '
                      'within ${_connectTimeout.inSeconds}s. Make sure the '
                      'app is still running, is not paused in the debugger, '
                      'and its device is awake, then call connect again.',
                ),
              ],
            );
          }
          // Logged here, not through withStepLogging: a call that timed out
          // or was replaced must not write into a newer call's session.
          if (isCurrent()) _stepLogger.logStep('connect', args, result);
          return result;
        },
      )
      ..registerTool(
        'disconnect',
        description:
            'Disconnects from the currently connected Flutter app. After disconnecting, you must call connect again to use any other tools.',
        annotations: const ToolAnnotations(title: 'Disconnect from App'),
        inputSchema: const ToolInputSchema(properties: {}),
        callback: (args, extra) async {
          _logger.info('Disconnecting from app');

          try {
            // Retire dynamic tools before tearing down the connection so a
            // mid-disconnect tools/list reflects only what's still callable.
            _disableDynamicTools();
            _requiredUiLibraries = null;
            await connector.disconnect();

            final session = _stepLogger.session;
            final nudge = session == null
                ? ''
                : '\nSession: ${session.directory.path}\n$reportNudge';
            final result = CallToolResult(
              content: [
                TextContent(
                  text: 'Successfully disconnected from app$nudge',
                ),
              ],
            );
            // Registered on the raw server (not LoggedMcpServer), so this
            // step is logged manually here — and only now, right after, is
            // the session cleared. That order matters: clearing it first
            // would mean disconnect's own line never lands anywhere, and a
            // stray call made after disconnecting — or a later failed
            // reconnect — would otherwise silently append to a session
            // whose report may already be written.
            _stepLogger.logStep('disconnect', args, result);
            _stepLogger
              ..session = null
              ..nativeSession = null;
            return result;
          } catch (err) {
            _logger.severe('Error during disconnect', err);
            final result = CallToolResult(
              isError: true,
              content: [TextContent(text: 'Error during disconnect: $err')],
            );
            _stepLogger.logStep('disconnect', args, result);
            return result;
          }
        },
      );
  }

  /// Connects to the app at the `connect` tool's [args], sets up the dynamic
  /// tools and the session, and reports the app's UI integrations against
  /// [requiredUiLibraries].
  ///
  /// Runs under the tool's deadline, and keeps running in the background
  /// when it fires, so it changes the connection, the tools and the session
  /// only while [isCurrent] says this call wasn't timed out or replaced.
  ///
  /// [joinable] is the session native_connect opened under the same title:
  /// with session reports on, the Flutter steps log into it instead of a
  /// fresh one; with them off, it stays the native lane's session.
  Future<CallToolResult> _connect(
    Map<String, dynamic> args,
    Set<UiSupportLibrary>? requiredUiLibraries,
    bool Function() isCurrent,
    Session? joinable,
  ) async {
    final uri = args['uri'] as String;
    try {
      await connector.connect(uri, timeout: _connectTimeout);

      // Version compatibility check — unwind the connection on mismatch
      // so the next call to connect can start fresh.
      try {
        final bindingVersion = await connector.getVersion();
        if (bindingVersion != v.version) {
          if (isCurrent()) {
            await connector.disconnect();
          }
          return CallToolResult(
            isError: true,
            content: [
              TextContent(
                text: 'Version mismatch: marionette_mcp is ${v.version}, '
                    'but marionette_flutter binding is $bindingVersion. '
                    'Please ensure both packages are the same version.',
              ),
            ],
          );
        }
      } catch (err) {
        _logger.warning('Failed to check binding version', err);
        if (isCurrent()) {
          await connector.disconnect();
        }
        return CallToolResult(
          isError: true,
          content: [
            TextContent(
              text: 'Failed to verify marionette_flutter binding version. '
                  'Please ensure marionette_flutter is up to date. '
                  'Error: $err',
            ),
          ],
        );
      }

      if (!isCurrent()) return _replacedResult;

      // Promote each schema-bearing custom extension into a first-class
      // MCP tool. Failures here are logged but don't fail the connect —
      // the generic call_custom_extension fallback keeps working.
      await _registerDynamicTools();

      // Session reports are opt-in app-side
      // (MarionetteConfiguration.enableSessionReports): with them off,
      // connect writes nothing to disk and steps go unlogged. Failing
      // to even determine that counts as off too, same as a session
      // directory that fails to open below — the app connection and
      // every other tool already work fine either way, so neither is
      // worth dropping an otherwise-working connection over.
      var sessionReportsEnabled = false;
      try {
        sessionReportsEnabled = await connector.getSessionReportsEnabled();
      } catch (err) {
        _logger.warning(
          'Failed to read binding configuration; continuing without '
          'session reports',
          err,
        );
      }
      final uiSupport = await _uiSupportStatus(requiredUiLibraries);
      if (!isCurrent()) return _replacedResult;
      _requiredUiLibraries = requiredUiLibraries;
      final connected = 'Successfully connected to app at $uri\n$uiSupport';
      if (!sessionReportsEnabled) {
        if (joinable == null) _stepLogger.session = null;
        return CallToolResult(content: [TextContent(text: connected)]);
      }

      if (joinable != null) {
        _stepLogger
          ..session = joinable
          ..nativeSession = null;
        return CallToolResult(
          content: [
            TextContent(
              text: '$connected\n'
                  'Opened session: ${joinable.directory.path} '
                  '(the one native_connect opened)',
            ),
          ],
        );
      }

      try {
        final session = _sessionManager.create(
          title: args['session_title'] as String?,
          baseDirOverride: args['session_dir'] as String?,
        );
        _stepLogger.session = session;

        return CallToolResult(
          content: [
            TextContent(
              text: '$connected\n'
                  'Opened session: ${session.directory.path}',
            ),
          ],
        );
      } catch (err) {
        // Session setup is best-effort: the app connection and every
        // other tool already work fine without it, so a directory
        // creation failure (e.g. an unwritable session_dir) shouldn't
        // drop an otherwise-working connection. Degrade the same way
        // an app that opted out of session reports already does —
        // connect succeeds, just without step logging.
        _logger.warning(
          'Failed to open session directory; continuing without '
          'session reports',
          err,
        );
        _stepLogger.session = null;
        return CallToolResult(
          content: [
            TextContent(
              text: '$connected\n'
                  'Could not open a session directory, so this run '
                  'will not be logged: $err',
            ),
          ],
        );
      }
    } catch (err) {
      _logger.severe('Failed to connect to app', err);
      return CallToolResult(
        isError: true,
        content: [TextContent(text: 'Failed to connect to app: $err')],
      );
    }
  }

  /// The `connect` result line on the app's UI integrations, or on why they
  /// could not be checked: the connection works either way.
  Future<String> _uiSupportStatus(
    Set<UiSupportLibrary>? requiredUiLibraries,
  ) async {
    try {
      final report = await connector.inspectUiSupport(
        requiredLibraries: requiredUiLibraries,
      );
      return describeUiSupport(report, scopeHint: uiSupportScopeHint);
    } catch (err) {
      _logger.warning('Failed to check UI integrations', err);
      return 'UI integrations: could not be checked: $err';
    }
  }

  static final _replacedResult = CallToolResult(
    isError: true,
    content: [
      TextContent(
        text: 'Failed to connect to app: a newer connect call replaced this '
            'one',
      ),
    ],
  );

  Future<void> _registerDynamicTools() async {
    // A reconnect without a clean disconnect would leak the previous
    // batch — disable any leftovers before registering fresh ones.
    _dynamicTools.disableAll();
    await _dynamicTools.registerAll();
  }

  void _disableDynamicTools() => _dynamicTools.disableAll();
}
