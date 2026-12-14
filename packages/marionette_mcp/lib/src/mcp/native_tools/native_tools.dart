import 'package:marionette_mcp/src/mcp/native_tools/connection_tools.dart';
import 'package:marionette_mcp/src/mcp/native_tools/gesture_tools.dart';
import 'package:marionette_mcp/src/mcp/native_tools/inspection_tools.dart';
import 'package:marionette_mcp/src/mcp/native_tools/keyboard_tools.dart';
import 'package:marionette_mcp/src/mcp/native_tools/notification_tools.dart';
import 'package:marionette_mcp/src/mcp/native_tools/screenshot_tools.dart';
import 'package:marionette_mcp/src/mcp/native_tools/text_tools.dart';
import 'package:marionette_mcp/src/mcp/step_logging.dart';
import 'package:marionette_mcp/src/native_service/native_service_context.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Registers all native-lane MCP tools of [native] with [server].
///
/// Every call is recorded to the active session's steps.md through
/// [stepLogger] — the one the Flutter lane's `connect` opens a session in,
/// so both lanes log into the same run.
void registerNativeTools(
  McpServer server,
  NativeServiceContext native, {
  required StepLogger stepLogger,
}) {
  final loggedServer = LoggedMcpServer(server, stepLogger);
  registerNativeConnectionTools(loggedServer, native);
  registerNativeInspectionTools(loggedServer, native);
  registerNativeGestureTools(loggedServer, native);
  registerNativeTextTools(loggedServer, native);
  registerNativeKeyboardTools(loggedServer, native);
  registerNativeScreenshotTools(loggedServer, native);
  registerNativeNotificationTools(loggedServer, native);
}
