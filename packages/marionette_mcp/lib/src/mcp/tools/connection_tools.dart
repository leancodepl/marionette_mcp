import 'package:marionette_mcp/src/formatting.dart';
import 'package:marionette_mcp/src/mcp/step_logging.dart';
import 'package:marionette_mcp/src/session/report_steps.dart';
import 'package:marionette_mcp/src/session/session_manager.dart';
import 'package:marionette_mcp/src/vm_service/app_connection_service.dart';
import 'package:marionette_mcp/src/vm_service/ui_support_library.dart';
import 'package:mcp_dart/mcp_dart.dart';

import '../server_context.dart';
import 'base_tool.dart';
import 'inspection_tools.dart';

/// Connection tools log their own session transitions instead of using the
/// ordinary invocation wrapper, which captures the session before execution.
abstract class ConnectionTool extends BaseTool {
  ConnectionTool(this.context);

  final VmServiceContext context;
}

/// Connects an app and opens its optional report session.
class ConnectTool extends ConnectionTool {
  ConnectTool(super.context);

  @override
  String get name => 'connect';

  @override
  String get description =>
      'Connects to a Flutter app via its VM service URI. This must be called before using any other tools. Pass the VM service URI as `flutter run` prints it (http://127.0.0.1:PORT/TOKEN=/); its ws://…/ws form and a DevTools link work as well. If the app enabled session reports (MarionetteConfiguration.enableSessionReports), this also opens a fresh session directory under .marionette/sessions/ where the step log and screenshots for this run are kept.';

  @override
  ToolAnnotations get annotations =>
      const ToolAnnotations(title: 'Connect to App');

  @override
  ToolInputSchema get inputSchema => ToolInputSchema(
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
                for (final library in UiSupportLibrary.values) library.wireName,
              ],
            ),
            uniqueItems: true,
            description: 'The extracted UI libraries the app uses, as found by '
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
      );

  @override
  ToolOutputSchema get outputSchema => ToolOutputSchema(
        properties: {
          'uri':
              JsonSchema.string(description: 'The connected VM service URI.'),
          'sessionReportsEnabled': JsonSchema.boolean(),
          'sessionPath': JsonSchema.string(
              description: 'The new report directory, when enabled.'),
          'warning':
              JsonSchema.string(description: 'Nonfatal report setup failure.'),
          'uiIntegrations': JsonSchema.string(
              description: "The app's UI integration status."),
        },
        required: ['uri', 'sessionReportsEnabled', 'uiIntegrations'],
      );

  @override
  Future<CallToolResult> execute(
      Map<String, dynamic> args, RequestHandlerExtra extra) async {
    // A session native_connect opened under the same title stays the run's
    // session; any other is left behind like a previous connect's.
    final stepLogger = context.stepLogger;
    final nativeSession = stepLogger.nativeSession;
    final joinSession = nativeSession != null &&
            nativeSession.slug ==
                slugifySessionTitle(args['session_title'] as String?)
        ? stepLogger.session
        : null;
    if (joinSession == null) stepLogger.nativeSession = null;
    final outcome = await context.connection.connect(
      joinSession: joinSession,
      uri: args['uri'] as String,
      sessionTitle: args['session_title'] as String?,
      sessionDir: args['session_dir'] as String?,
      // The input schema already rejects unknown and repeated names.
      requiredUiLibraries: switch (args['required_ui_libraries']) {
        null => null,
        final wireNames => UiSupportLibrary.parseAll(wireNames),
      },
    );
    if (outcome.joinedSession) stepLogger.nativeSession = null;
    final result = _result(outcome);
    if (context.connection.ownsConnection(outcome.generation)) {
      context.stepLogger.logStep(name, args, result);
    }
    return result;
  }

  CallToolResult _result(AppConnectionResult outcome) {
    final failure = outcome.failure;
    if (failure != null) {
      final text = switch (failure.kind) {
        AppConnectionFailureKind.versionMismatch =>
          'Version mismatch: marionette_mcp is ${context.connection.expectedVersion}, '
              'but marionette_flutter binding is ${failure.actualVersion}. '
              'Please ensure both packages are the same version.',
        AppConnectionFailureKind.versionCheck =>
          'Failed to verify marionette_flutter binding version. '
              'Please ensure marionette_flutter is up to date. '
              'Error: ${failure.cause}',
        AppConnectionFailureKind.connection =>
          'Failed to connect to app: ${failure.cause}',
        AppConnectionFailureKind.timeout =>
          'Failed to connect to app at ${outcome.uri}: it did not answer '
              'within ${context.connection.connectTimeout.inSeconds}s. Make '
              'sure the app is still running, is not paused in the debugger, '
              'and its device is awake, then call connect again.',
      };
      return CallToolResult(isError: true, content: [TextContent(text: text)]);
    }
    final session = outcome.session;
    final warning = outcome.reportWarning;
    final uiSupport = switch (outcome.uiSupport) {
      final report? => describeUiSupport(report, scopeHint: uiSupportScopeHint),
      null => 'UI integrations: could not be checked: '
          '${outcome.uiSupportError}',
    };
    final text = 'Successfully connected to app at ${outcome.uri}\n$uiSupport';
    return CallToolResult(
      structuredContent: {
        'uri': outcome.uri,
        'sessionReportsEnabled': session != null,
        if (session != null) 'sessionPath': session.directory.path,
        if (warning != null) 'warning': warning.toString(),
        'uiIntegrations': uiSupport,
      },
      content: [
        TextContent(
          text: session != null
              ? '$text\nOpened session: ${session.directory.path}'
                  '${outcome.joinedSession ? ' (the one native_connect opened)' : ''}'
              : warning != null
                  ? '$text\nCould not open a session directory, so this run '
                      'will not be logged: $warning'
                  : text,
        ),
      ],
    );
  }
}

/// Disconnects an app while retaining its report until the final step is logged.
class DisconnectTool extends ConnectionTool {
  DisconnectTool(super.context);

  @override
  String get name => 'disconnect';

  @override
  String get description =>
      'Disconnects from the currently connected Flutter app. After disconnecting, you must call connect again to use any other tools.';

  @override
  ToolAnnotations get annotations =>
      const ToolAnnotations(title: 'Disconnect from App');

  @override
  ToolInputSchema get inputSchema => const ToolInputSchema(properties: {});

  @override
  ToolOutputSchema get outputSchema => ToolOutputSchema(
        properties: {
          'disconnected': JsonSchema.boolean(),
          'sessionPath': JsonSchema.string(
              description: 'The report directory of the closed session.'),
        },
        required: ['disconnected'],
      );

  @override
  Future<CallToolResult> execute(
      Map<String, dynamic> args, RequestHandlerExtra extra) async {
    final outcome = await context.connection.disconnect();
    final disconnectLogger = StepLogger()..session = outcome.closingSession;
    final session = outcome.closingSession;
    final error = outcome.error;
    final nudge = session == null
        ? ''
        : '\nSession: ${session.directory.path}\n$reportNudge';
    final result = error == null
        ? CallToolResult(
            structuredContent: {
              'disconnected': true,
              if (session != null) 'sessionPath': session.directory.path,
            },
            content: [
              TextContent(text: 'Successfully disconnected from app$nudge'),
            ],
          )
        : CallToolResult(
            isError: true,
            content: [TextContent(text: 'Error during disconnect: $error')],
          );
    if (!context.isDisposed) {
      disconnectLogger.logStep('disconnect', args, result);
    }
    context.stepLogger.nativeSession = null;
    return result;
  }
}
