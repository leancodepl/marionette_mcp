import 'package:marionette_mcp/src/native_service/native_connector.dart';
import 'package:marionette_mcp/src/native_service/native_service_context.dart';
import 'package:marionette_mcp/src/mcp/native_tools/arg_validation.dart';
import 'package:marionette_mcp/src/mcp/native_tools/native_tool_runner.dart';
import 'package:marionette_mcp/src/mcp/step_logging.dart';
import 'package:marionette_mcp/src/mcp/tools/tool_results.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Registers native key and software-keyboard tools.
void registerNativeKeyboardTools(
  LoggedMcpServer server,
  NativeServiceContext context,
) {
  server
    ..registerTool(
      'native_press_key',
      description: 'Presses a system or hardware key on the device: '
          '${NativeKey.values.map((k) => k.wireName).join(', ')}. enter, tab '
          'and backspace act on the focused field (also Flutter fields), '
          'like the software keyboard. back, recents and tab exist only on '
          'Android; on iOS the call fails with a hint. For key presses inside '
          'a Flutter app prefer the Flutter press_key tool. '
          'Requires native_connect.',
      annotations: const ToolAnnotations(title: 'Native Press Key'),
      outputSchema: messageOutputSchema,
      inputSchema: ToolInputSchema(
        properties: {
          'key': JsonSchema.string(
            description: 'Key to press. '
                '${NativeKey.values.map((k) => '${k.wireName}: ${k.summary}').join(' ')}',
          ),
        },
        required: ['key'],
      ),
      callback: (args, extra) => handleNativePressKey(context, args),
    )
    ..registerTool(
      'native_hide_keyboard',
      description:
          'Hides the software keyboard if it is shown, so that UI it covers '
          '(e.g. a bottom navigation bar) is reachable again. Reports whether '
          'the keyboard was shown. Android: presses Back only while the '
          'keyboard is shown (never navigates), and refuses when only '
          'Gboard\'s floating toolbar is shown (hardware keyboard). iOS: uses '
          'the keyboard\'s '
          'Done / dismiss key; keyboards without one (e.g. number pad) fail '
          'with a hint. '
          'Requires native_connect.',
      annotations: const ToolAnnotations(
        title: 'Native Hide Keyboard',
        idempotentHint: true,
      ),
      outputSchema: _hideKeyboardOutputSchema,
      inputSchema: const ToolInputSchema(properties: {}),
      callback: (args, extra) => handleNativeHideKeyboard(context),
    );
}

/// Handles `native_press_key`.
Future<CallToolResult> handleNativePressKey(
  NativeServiceContext context,
  Map<String, dynamic> args,
) async {
  final logger = context.logger;
  final key = enumArg(
    args,
    'key',
    NativeKey.values,
    wireName: (key) => key.wireName,
  );
  if (key == null) {
    return invalidArguments(
      'native_press_key requires key to be one of: '
      '${NativeKey.values.map((k) => k.wireName).join(', ')}.',
    );
  }

  logger.info('Native pressing key ${key.wireName}');
  return runNativeTool(logger, 'native press key', () async {
    await context.requireConnector().pressKey(key);
    return messageResult('Pressed ${key.wireName}');
  });
}

/// Handles `native_hide_keyboard`.
Future<CallToolResult> handleNativeHideKeyboard(
  NativeServiceContext context,
) {
  final logger = context.logger;
  logger.info('Native hiding keyboard');
  return runNativeTool(logger, 'native hide keyboard', () async {
    final wasShown = await context.requireConnector().hideKeyboard();
    return messageResult(
      wasShown ? 'Keyboard hidden' : 'Keyboard was not shown',
      fields: {'wasShown': wasShown},
    );
  });
}

final _hideKeyboardOutputSchema = ToolOutputSchema(
  properties: {
    'message': JsonSchema.string(),
    'wasShown': JsonSchema.boolean(
      description: 'Whether a keyboard was on screen before the call.',
    ),
  },
  required: ['message', 'wasShown'],
);
