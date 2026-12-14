import 'dart:async';
import 'dart:io';

import 'package:marionette_mcp/src/mcp/mcp.dart';
import 'package:marionette_mcp/src/mcp/native_tools/native_tools.dart';
import 'package:marionette_mcp/src/native_service/native_exceptions.dart';
import 'package:marionette_mcp/src/native_service/native_service_context.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../native/support/fake_native_connector.dart';
import '../vm_service/fake_vm_service.dart';

const _canary = 'CANARY-7f3a-not-a-real-secret';

void main() {
  late Directory tempDir;
  late FakeVmService app;
  late FakeNativeConnector device;
  late McpClient client;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('lane_sessions_test_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    app = await FakeVmService.start();
    addTearDown(app.close);
    device = FakeNativeConnector();

    final vmService = VmServiceContext();
    final native = NativeServiceContext(
      connectorFactory: (platform, {serial, udid}) async => device,
    );
    final server = McpServer(
      const Implementation(name: 'test-server', version: '0.0.0'),
      options: const McpServerOptions(
        capabilities: ServerCapabilities(
          tools: ServerCapabilitiesTools(listChanged: true),
        ),
      ),
    );
    registerMcpTools(server, context: vmService);
    registerNativeTools(server, native, stepLogger: vmService.stepLogger);
    final toServer = StreamController<List<int>>();
    final toClient = StreamController<List<int>>();
    await server.connect(
      IOStreamTransport(stream: toServer.stream, sink: toClient.sink),
    );
    client = McpClient(
      const Implementation(name: 'test-client', version: '0.0.0'),
    );
    await client.connect(
      IOStreamTransport(stream: toClient.stream, sink: toServer.sink),
    );
    addTearDown(() async {
      await client.close();
      await server.close();
      await native.dispose();
      await vmService.dispose();
    });
  });

  Future<CallToolResult> call(String name, [Map<String, dynamic>? args]) =>
      client.callTool(CallToolRequest(name: name, arguments: args ?? {}));

  Future<void> nativeConnect({String? title}) => call('native_connect', {
        'platform': 'android',
        if (title != null) 'session_title': title,
        'session_dir': tempDir.path,
      });

  Future<void> connect({String? title}) => call('connect', {
        'uri': app.uri,
        if (title != null) 'session_title': title,
        'session_dir': tempDir.path,
      });

  /// The steps.md lines of every session directory, by directory name.
  Map<String, List<String>> reports() {
    final sessions = Directory(p.join(tempDir.path, '.marionette', 'sessions'));
    if (!sessions.existsSync()) return {};
    return {
      for (final dir in sessions.listSync().whereType<Directory>())
        p.basename(dir.path):
            File(p.join(dir.path, 'steps.md')).readAsLinesSync(),
    };
  }

  test('native steps before connect and Flutter steps share one report',
      () async {
    await nativeConnect(title: 'checkout');
    await call('native_tap', {'x': 10, 'y': 20});
    await connect(title: 'checkout');
    await call('enter_text', {'key': 'email', 'input': _canary});
    await call('native_enter_text', {'text': _canary});
    await call('disconnect');

    final steps = reports().values.single;
    expect(
      steps.map((line) => line.split(' ')[2]),
      [
        'native_connect',
        'native_tap',
        'connect',
        'enter_text',
        'native_enter_text',
        'disconnect',
      ],
    );
    expect(steps.join('\n'), isNot(contains(_canary)));
  });

  test('connect first, then native steps, share one report', () async {
    await connect(title: 'checkout');
    await nativeConnect(title: 'checkout');
    await call('native_tap', {'x': 10, 'y': 20});
    await call('disconnect');

    expect(reports().values.single, hasLength(4));
  });

  test('a connect with another title opens its own report', () async {
    await nativeConnect(title: 'permissions');
    await connect(title: 'checkout');

    expect(reports().keys, hasLength(2));
  });

  test('a native-only run gets one report, ended by native_disconnect',
      () async {
    final connected = await call('native_connect', {
      'platform': 'android',
      'session_title': 'permissions',
      'session_dir': tempDir.path,
    });
    await call('native_tap', {'x': 10, 'y': 20});
    device.errorsOnce.add(
      NativeOperationFailedException('Could not type "$_canary"'),
    );
    await call('native_enter_text', {'text': _canary});
    final disconnected = await call('native_disconnect');
    await call('native_tap', {'x': 10, 'y': 20});

    final steps = reports().values.single;
    expect(steps, hasLength(4));
    expect(steps.last, contains('native_disconnect -> Successfully'));
    expect(steps[2], contains('error: Could not type "[redacted]"'));
    expect(steps.join('\n'), isNot(contains(_canary)));
    final disconnectedText = (disconnected.content.single as TextContent).text;
    expect(disconnectedText, contains('Write report.md now.'));
    expect(disconnected.structuredContent, {'message': disconnectedText});
    final connectedText = (connected.content.single as TextContent).text;
    expect(connectedText, contains('Opened session: '));
    expect(connected.structuredContent, {'message': connectedText});
  });

  test('native_connect without a title or directory opens no report', () async {
    await call('native_connect', {'platform': 'android'});
    await call('native_tap', {'x': 10, 'y': 20});

    expect(reports(), isEmpty);
  });
}
