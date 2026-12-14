import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:marionette_mcp/src/mcp/native_tools/native_tools.dart';
import 'package:marionette_mcp/src/mcp/step_logging.dart';
import 'package:marionette_mcp/src/native_service/native_service_context.dart';
import 'package:marionette_mcp/src/session/session.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:test/test.dart';

import '../support/fake_native_connector.dart';

String _text(CallToolResult result) =>
    result.content.whereType<TextContent>().map((c) => c.text).join('\n');

void main() {
  // Both McpServer and McpClient validate a successful result against the
  // advertised outputSchema, so every success below passes both checks.
  for (final protocol in [McpProtocol.legacy, McpProtocol.stable]) {
    group('native tools on $protocol', () {
      late FakeNativeConnector connector;
      late StepLogger stepLogger;
      late McpClient client;

      Future<CallToolResult> call(
        String name, [
        Map<String, dynamic> args = const {},
      ]) =>
          client.callTool(CallToolRequest(name: name, arguments: args));

      setUp(() async {
        connector = FakeNativeConnector.single([
          nativeElement(text: 'OK', id: 'ok', x: 100, y: 100),
        ]);
        final native = NativeServiceContext(
          connectorFactory: (platform, {serial, udid}) async => connector,
        );
        stepLogger = StepLogger();
        final server = McpServer(
          const Implementation(name: 'native-contract', version: '1'),
          options: const McpServerOptions(
            capabilities: ServerCapabilities(tools: ServerCapabilitiesTools()),
          ),
        );
        registerNativeTools(server, native, stepLogger: stepLogger);
        client = McpClient(
          const Implementation(name: 'native-contract-client', version: '1'),
          options: McpClientOptions(protocol: protocol),
        );
        final toServer = StreamController<List<int>>();
        final toClient = StreamController<List<int>>();
        addTearDown(() async {
          await client.close();
          await native.dispose();
          await server.close();
        });
        await server.connect(
          IOStreamTransport(stream: toServer.stream, sink: toClient.sink),
        );
        await client.connect(
          IOStreamTransport(stream: toClient.stream, sink: toServer.sink),
        );
        await client.listTools();
      });

      test('every native tool advertises an object schema with required keys',
          () async {
        final tools = (await client.listTools()).tools;
        expect(tools.map((t) => t.name), hasLength(12));
        for (final tool in tools) {
          final schema = tool.outputSchema?.toJson();
          expect(schema?['type'], 'object', reason: tool.name);
          expect(schema?['required'], isNotEmpty, reason: tool.name);
        }
      });

      test('action tools mirror their confirmation text as message', () async {
        Future<void> expectMessage(
          String name,
          Map<String, dynamic> args,
          String message,
        ) async {
          final result = await call(name, args);
          expect(result.isError, isFalse, reason: name);
          expect(_text(result), message, reason: name);
          expect(result.structuredContent, {'message': message}, reason: name);
        }

        await expectMessage(
          'native_connect',
          {'platform': 'android'},
          'Successfully connected native connector (platform=android)',
        );
        await expectMessage(
          'native_tap',
          {'x': 10, 'y': 20},
          'Successfully tapped at (10, 20)',
        );
        await expectMessage(
          'native_tap',
          {'text': 'OK'},
          'Successfully tapped native element text="OK"',
        );
        await expectMessage(
          'native_swipe',
          {'startX': 500, 'startY': 1500, 'endX': 500, 'endY': 500},
          'Successfully swiped from (500, 1500) to (500, 500)',
        );
        await expectMessage(
          'native_scroll',
          {'direction': 'down', 'text': 'OK'},
          'Found native element text="OK" after 0 swipe(s)',
        );
        await expectMessage(
          'native_press_key',
          {'key': 'enter'},
          'Pressed enter',
        );
        await expectMessage(
          'native_enter_text',
          {'text': 'hello'},
          'Successfully entered text into the focused field',
        );
        await expectMessage(
          'native_notifications',
          {'action': 'close'},
          'Closed the notifications.',
        );
        await expectMessage(
          'native_disconnect',
          {},
          'Successfully disconnected native connector',
        );
      });

      test('scroll without a target reports the swipe as message', () async {
        await call('native_connect', {'platform': 'android'});
        final result = await call('native_scroll', {'direction': 'down'});
        expect(result.structuredContent, {'message': _text(result)});
        expect(_text(result), startsWith('Successfully swiped down'));
      });

      test('hide_keyboard reports whether a keyboard was shown', () async {
        await call('native_connect', {'platform': 'android'});
        for (final shown in [true, false]) {
          connector.keyboardShown = shown;
          final result = await call('native_hide_keyboard');
          final message = shown ? 'Keyboard hidden' : 'Keyboard was not shown';
          expect(_text(result), message);
          expect(
            result.structuredContent,
            {'message': message, 'wasShown': shown},
          );
        }
      });

      test('get_elements keeps the JSON text and adds count', () async {
        await call('native_connect', {'platform': 'android'});

        final listed = await call('native_get_elements');
        expect(
          listed.structuredContent,
          {...jsonDecode(_text(listed)) as Map<String, dynamic>, 'count': 1},
        );
        expect(listed.structuredContent!['foregroundApp'], 'com.example.app');

        connector.foregroundAppError = Exception('no lookup');
        final unknownApp = await call('native_get_elements');
        expect(
            unknownApp.structuredContent, containsPair('foregroundApp', null));

        final withoutApp = await call(
          'native_get_elements',
          {'includeForegroundApp': false, 'text': 'missing'},
        );
        expect(withoutApp.structuredContent, {'elements': [], 'count': 0});
        expect(_text(withoutApp), '{"elements":[]}');
      });

      test('wait_for returns its JSON text as structured content', () async {
        await call('native_connect', {'platform': 'android'});

        final visible = await call('native_wait_for', {'text': 'OK'});
        expect(visible.structuredContent, jsonDecode(_text(visible)));
        expect(visible.structuredContent, contains('element'));

        final gone = await call(
          'native_wait_for',
          {'text': 'missing', 'state': 'gone'},
        );
        expect(gone.structuredContent, jsonDecode(_text(gone)));
        expect(gone.structuredContent, isNot(contains('element')));
        expect(gone.structuredContent!['state'], 'gone');
      });

      test('take_screenshot keeps the image and reports count and mode',
          () async {
        await call('native_connect', {'platform': 'android'});
        connector.screenshot = 'cG5n';

        final inline = await call('native_take_screenshot');
        expect(inline.content.whereType<ImageContent>().single.data, 'cG5n');
        expect(inline.structuredContent, {'count': 1, 'inline': true});

        connector.screenshot = base64Encode(
          img.encodePng(img.Image(width: 1320, height: 2868)),
        );
        final scaled = await call('native_take_screenshot');
        expect(scaled.structuredContent, {
          'count': 1,
          'inline': true,
          'note': _text(scaled),
        });

        final dir = Directory.systemTemp.createTempSync('native_contract_');
        addTearDown(() => dir.deleteSync(recursive: true));
        stepLogger.session = Session.open(Directory('${dir.path}/run'));
        connector.screenshot = 'cG5n';
        final saved = await call('native_take_screenshot', {'inline': false});
        final path = '${stepLogger.session!.screenshotsDir.path}/01.png';
        expect(saved.structuredContent, {
          'count': 1,
          'inline': false,
          'paths': [path],
        });
        expect(_text(saved), 'Saved 1 screenshot(s):\n$path');
      });

      test('errors keep their text and carry no structured content', () async {
        final notConnected = await call('native_tap', {'x': 1, 'y': 1});
        expect(notConnected.isError, isTrue);
        expect(notConnected.structuredContent, isNull);

        await call('native_connect', {'platform': 'android'});
        final invalid = await call('native_tap', {});
        expect(invalid.isError, isTrue);
        expect(invalid.structuredContent, isNull);

        final offScreen = await call(
          'native_swipe',
          {'startX': 5000, 'startY': 1, 'endX': 1, 'endY': 1},
        );
        expect(offScreen.isError, isTrue);
        expect(offScreen.structuredContent, isNull);

        final timedOut = await call(
          'native_wait_for',
          {'text': 'missing', 'timeoutMs': 1, 'intervalMs': 1},
        );
        expect(timedOut.isError, isTrue);
        expect(timedOut.structuredContent, isNull);

        connector.error = StateError('device offline');
        for (final name in ['native_get_elements', 'native_take_screenshot']) {
          final failed = await call(name);
          expect(failed.isError, isTrue, reason: name);
          expect(failed.structuredContent, isNull, reason: name);
          expect(_text(failed), contains('device offline'), reason: name);
        }
      });
    });
  }
}
