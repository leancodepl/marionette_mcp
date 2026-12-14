import 'package:mcp_dart/mcp_dart.dart';

import '../session/report_steps.dart';
import '../session/session.dart';

// Record built-in confirmations, but summarize listing/extension payloads to
// avoid persisting application data. Error details remain diagnostic output.
const _shortConfirmationTools = {
  'connect',
  'disconnect',
  'tap',
  'secondary_tap',
  'double_tap',
  'long_press',
  'swipe',
  'pinch_zoom',
  'scroll_to',
  'press_back_button',
  'enter_text',
  'press_key',
  'set_device_config',
  'hot_reload',
  'hot_restart',
  'take_screenshots',
  'native_connect',
  'native_disconnect',
  'native_tap',
  'native_swipe',
  'native_scroll',
  'native_enter_text',
  'native_press_key',
  'native_hide_keyboard',
  'native_notifications',
  'native_take_screenshot',
};

// Session paths and report prompts are redundant inside the report itself.
const _firstLineOnlyTools = {
  'connect',
  'disconnect',
  'native_connect',
  'native_disconnect',
};

/// Records one bounded outcome per call without persisting application payloads.
class StepLogger {
  /// Current report session supplied by runtime lifecycle callbacks.
  /// In-flight calls and disconnect retain their own session snapshots.
  Session? session;

  /// Set while [session] is one `native_connect` opened and no Flutter
  /// `connect` has joined: the slug of its title, null when untitled. A
  /// Flutter `connect` with the same title joins it; `native_disconnect`
  /// ends it.
  ({String? slug})? nativeSession;

  void logStep(
    String toolName,
    Map<String, dynamic> args,
    CallToolResult result,
  ) =>
      _logStep(session, toolName, args, result);

  void _logStep(
    Session? activeSession,
    String toolName,
    Map<String, dynamic> args,
    CallToolResult result,
  ) {
    if (activeSession == null) return;

    appendReportStep(
      activeSession,
      toolName,
      args,
      describeStepOutcome(
        toolName,
        result,
        activeSession,
        typedText: typedTextOf(toolName, args),
      ),
    );
  }
}

/// The outcome part of a step line for [result] of [toolName]. Shared
/// between [StepLogger] (MCP tool calls) and the CLI's native commands,
/// whose names (`native-tap`) are the tool names in kebab case.
///
/// [typedText] (see [typedTextOf]) is replaced by `[redacted]` wherever the
/// result quotes it.
String describeStepOutcome(
  String toolName,
  CallToolResult result,
  Session session, {
  String? typedText,
}) {
  if (result.isError) {
    return describeStepError(_firstNonEmptyText(result), typedText: typedText);
  }

  final tool = toolName.replaceAll('-', '_');
  if (_shortConfirmationTools.contains(tool)) {
    var text = _firstNonEmptyText(result);
    if (_firstLineOnlyTools.contains(tool)) {
      text = text.split('\n').first;
    }
    final confirmation =
        describeStepConfirmation(text, session, typedText: typedText);
    if (confirmation != null) return confirmation;
  }

  final imageCount = result.content.whereType<ImageContent>().length;
  return imageCount > 0 ? '$imageCount screenshot(s) captured' : 'ok';
}

String _firstNonEmptyText(CallToolResult result) => result.content
    .whereType<TextContent>()
    .map((c) => c.text)
    .firstWhere((t) => t.isNotEmpty, orElse: () => '');

/// Records results and thrown failures against the invocation's original session.
/// Capturing before the await prevents reconnects from reattributing results.
ToolFunction withStepLogging(
  StepLogger stepLogger,
  String name,
  ToolFunction callback,
) {
  return (args, extra) async {
    final session = stepLogger.session;
    try {
      final result = await callback(args, extra);
      stepLogger._logStep(session, name, args, result);
      return result;
    } catch (err) {
      stepLogger._logStep(
        session,
        name,
        args,
        CallToolResult(
          isError: true,
          content: [TextContent(text: 'error: $err')],
        ),
      );
      rethrow;
    }
  };
}

/// A [McpServer] substitute whose `registerTool` logs every call to the
/// active session's steps.md (see [withStepLogging]). The native lane's
/// tools register through it; the Flutter lane uses typed tools instead.
class LoggedMcpServer {
  LoggedMcpServer(this._server, this.stepLogger);

  final McpServer _server;

  /// Exposed so a tool that needs the active session directly (to save
  /// screenshots into it) can reach it.
  final StepLogger stepLogger;

  RegisteredTool registerTool(
    String name, {
    String? title,
    String? description,
    ToolInputSchema? inputSchema,
    ToolOutputSchema? outputSchema,
    ToolAnnotations? annotations,
    Map<String, dynamic>? meta,
    required ToolFunction callback,
  }) {
    return _server.registerTool(
      name,
      title: title,
      description: description,
      inputSchema: inputSchema,
      outputSchema: outputSchema,
      annotations: annotations,
      meta: meta,
      callback: withStepLogging(stepLogger, name, callback),
    );
  }
}
