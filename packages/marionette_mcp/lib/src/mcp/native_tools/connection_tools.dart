import 'dart:io';

import 'package:marionette_mcp/src/native_service/native_connector.dart';
import 'package:marionette_mcp/src/native_service/native_service_context.dart';
import 'package:marionette_mcp/src/mcp/native_tools/arg_validation.dart';
import 'package:marionette_mcp/src/mcp/step_logging.dart';
import 'package:marionette_mcp/src/mcp/tools/tool_runner.dart';
import 'package:marionette_mcp/src/session/report_steps.dart';
import 'package:marionette_mcp/src/session/session.dart';
import 'package:marionette_mcp/src/session/session_manager.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Registers native-connector connection lifecycle tools.
void registerNativeConnectionTools(
  LoggedMcpServer server,
  NativeServiceContext context,
) {
  server
    ..registerTool(
      'native_connect',
      description:
          'The native_* tools are for UI outside the Flutter widget tree; '
          'Flutter tools stay first for in-app widgets, and native screen '
          'pixels never mix with Flutter logical coordinates. '
          'Starts a native automation session (UIAutomator2 on Android, '
          'WebDriverAgent on iOS) for permission dialogs, system sheets and '
          'other system UI. Independent of the Flutter "connect" tool; both '
          'lanes may be used together. '
          'Call it before the flow opens system UI: starting WebDriverAgent '
          'can dismiss an alert already on screen. If a native call later '
          'says the device-side server or session is gone, call it again. '
          'Requires platform=android|ios; optionally pass serial (Android) or '
          'udid (iOS simulator). Pass session_title (or session_dir) to log '
          'the native steps into a session report when no Flutter connect '
          'has opened one; a Flutter connect with the same session_title '
          'then joins it.',
      annotations: const ToolAnnotations(title: 'Connect Native Connector'),
      inputSchema: ToolInputSchema(
        properties: {
          'platform': JsonSchema.string(
            description: 'Target platform: "android" (UIAutomator2) or "ios" '
                '(WebDriverAgent on simulator).',
          ),
          'serial': JsonSchema.string(
            description:
                'Optional Android device serial (adb -s). When omitted, '
                'uses the default adb device.',
          ),
          'udid': JsonSchema.string(
            description: 'Optional iOS Simulator UDID. When omitted, uses the '
                'booted simulator.',
          ),
          'session_title': JsonSchema.string(
            description: 'A short title for this run, as for connect. '
                'Opens a session directory under .marionette/sessions/ for '
                'the native steps when no session is open; ignored when '
                'one is. Pass the same title to connect so the Flutter '
                'steps log into the same report.',
          ),
          'session_dir': JsonSchema.string(
            description: 'Base directory .marionette/sessions/ is created '
                'under, as for connect. Opens a session directory like '
                'session_title.',
          ),
        },
        required: ['platform'],
      ),
      callback: (args, extra) async {
        final result = await handleNativeConnect(context, args);
        return result.isError
            ? result
            : _openNativeSession(server.stepLogger, args, result);
      },
    )
    ..registerTool(
      'native_disconnect',
      description:
          'Stops the native automation session started by native_connect '
          'and releases device-side processes (UIAutomator2 / WDA). '
          'Does not affect the Flutter VM-service connection. Ends the '
          'session report native_connect opened, unless a Flutter connect '
          'joined it.',
      annotations: const ToolAnnotations(title: 'Disconnect Native Connector'),
      inputSchema: const ToolInputSchema(properties: {}),
      callback: (args, extra) async {
        final result = await handleNativeDisconnect(context);
        return _endNativeSession(server.stepLogger, args, result);
      },
    );
}

/// Opens a session for the native steps when `native_connect`'s [args] ask
/// for one and no session is open, and names it in [result]. A session it
/// opens gets this call's own step here: the logging wrapper logs into the
/// session that was open when the call started.
CallToolResult _openNativeSession(
  StepLogger stepLogger,
  Map<String, dynamic> args,
  CallToolResult result,
) {
  final title = args['session_title'] as String?;
  final baseDir = args['session_dir'] as String?;
  final active = stepLogger.session;
  String note;
  Session? opened;
  if (active != null) {
    note = 'Logging into the open session: ${active.directory.path}';
  } else if (title == null && baseDir == null) {
    return result;
  } else {
    try {
      final session = SessionManager().create(
        title: title,
        baseDirOverride: baseDir,
      );
      stepLogger
        ..session = session
        ..nativeSession = (slug: slugifySessionTitle(title));
      opened = session;
      note = 'Opened session: ${session.directory.path}';
    } on FileSystemException catch (e) {
      note = 'Could not open a session directory, so this run will not be '
          'logged: $e';
    }
  }
  final noted = CallToolResult(
    content: [
      for (final content in result.content)
        if (content case TextContent(:final text))
          TextContent(text: '$text\n$note')
        else
          content,
    ],
  );
  if (opened != null) stepLogger.logStep('native_connect', args, noted);
  return noted;
}

/// Ends the session `native_connect` opened, unless a Flutter `connect`
/// joined it, and points [result] at the report. The logging wrapper still
/// logs this call into it: it logs into the session open when the call
/// started.
CallToolResult _endNativeSession(
  StepLogger stepLogger,
  Map<String, dynamic> args,
  CallToolResult result,
) {
  final session = stepLogger.session;
  if (stepLogger.nativeSession == null || session == null || result.isError) {
    return result;
  }
  final ended = CallToolResult(
    content: [
      TextContent(
        text: 'Successfully disconnected native connector\n'
            'Session: ${session.directory.path}\n$reportNudge',
      ),
    ],
  );
  stepLogger
    ..session = null
    ..nativeSession = null;
  return ended;
}

/// Handles `native_connect`.
Future<CallToolResult> handleNativeConnect(
  NativeServiceContext context,
  Map<String, dynamic> args,
) async {
  final logger = context.logger;
  final platform = enumArg(args, 'platform', NativePlatform.values);
  final serial = args['serial'] as String?;
  final udid = args['udid'] as String?;

  if (platform == null) {
    return invalidArguments(
      'native_connect requires platform to be "android" or "ios".',
    );
  }

  logger.info(
    'Connecting native connector: platform=${platform.name} '
    'serial=$serial udid=$udid',
  );
  return runTool(logger, 'connect native connector', () async {
    await context.connect(platform, serial: serial, udid: udid);
    return CallToolResult(
      content: [
        TextContent(
          text: 'Successfully connected native connector '
              '(platform=${platform.name})',
        ),
      ],
    );
  });
}

/// Handles `native_disconnect`.
Future<CallToolResult> handleNativeDisconnect(NativeServiceContext context) {
  final logger = context.logger;
  logger.info('Disconnecting native connector');
  return runTool(logger, 'disconnect native connector', () async {
    await context.dispose();
    return CallToolResult(
      content: [
        const TextContent(text: 'Successfully disconnected native connector'),
      ],
    );
  });
}
