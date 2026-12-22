import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marionette_flutter/src/services/screencast_service.dart';

/// A fake ScreencastService that doesn't use timers or rendering.
class FakeScreencastService extends ScreencastService {
  FakeScreencastService()
      : super(
            frameCapturer: (_, {int? targetWidth, int? targetHeight}) async =>
                null);

  Future<void> Function(ScreencastFrame frame)? onFrameCallback;

  @override
  void start({
    required Future<void> Function(ScreencastFrame frame) onFrame,
    Duration interval = const Duration(milliseconds: 40),
  }) {
    onFrameCallback = onFrame;
  }

  @override
  bool get isActive => onFrameCallback != null;

  @override
  Future<void> stop() async {
    onFrameCallback = null;
  }

  /// Simulate delivering a frame from the capture loop.
  Future<void> deliverFrame(ScreencastFrame frame) async {
    await onFrameCallback?.call(frame);
  }
}

/// Lays the root out at 100x200 logical pixels and composites it into a
/// 400x400 surface, scaled by 2 and shifted 100 pixels right — the way a
/// device simulator fits a simulated screen into the real window.
class ScaledViewConfiguration extends ViewConfiguration {
  ScaledViewConfiguration()
      : super(
          logicalConstraints: BoxConstraints.tight(const Size(100, 200)),
          physicalConstraints: BoxConstraints.tight(const Size(400, 400)),
          devicePixelRatio: 2,
        );

  @override
  Matrix4 toMatrix() =>
      Matrix4.diagonal3Values(2, 2, 1)..setTranslationRaw(100, 0, 0);

  @override
  Size toPhysicalSize(Size logicalSize) => const Size(400, 400);
}

/// Pumps a blue app under a [ScaledViewConfiguration] and returns its view.
Future<RenderView> pumpScaledApp(WidgetTester tester) async {
  // Like a simulator's view, this one reports the simulated screen (100x200
  // at 2x), not the 400x400 surface the configuration composites into.
  tester.view.physicalSize = const Size(200, 400);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const ColoredBox(color: Color(0xFF0000FF)));

  final renderView = tester.binding.renderViews.first;
  renderView.configuration = ScaledViewConfiguration();
  await tester.pump();
  return renderView;
}

/// The RGBA values of the pixel at [x], [y] in [frame].
List<int> pixelAt(CapturedFrame frame, int x, int y) {
  final offset = (y * frame.width + x) * 4;
  return frame.bytes.sublist(offset, offset + 4);
}

/// Creates a fake [ScreencastFrame] with synthetic RGBA data.
ScreencastFrame fakeFrame({
  int timestampMs = 1000,
  int width = 4,
  int height = 2,
}) {
  final bytes = Uint8List(width * height * 4);
  bytes.fillRange(0, bytes.length, 0xAB);
  return ScreencastFrame(
    rgbaBytes: bytes,
    timestampMs: timestampMs,
    width: width,
    height: height,
  );
}

/// A fake WebSocket server that records received binary messages.
///
/// Simulates the MCP-side WebSocketFrameServer for testing.
class FakeWsServer {
  FakeWsServer._(this._httpServer, this.port, this.receivedMessages);

  final HttpServer _httpServer;

  /// The port this server is listening on.
  final int port;

  /// All binary messages received from the client.
  final List<Uint8List> receivedMessages;

  /// Binds an HTTP server on localhost with an OS-assigned port.
  static Future<FakeWsServer> bind() async {
    final received = <Uint8List>[];
    final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final server = FakeWsServer._(httpServer, httpServer.port, received);
    server._startListening();
    return server;
  }

  void _startListening() {
    _httpServer.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final ws = await WebSocketTransformer.upgrade(request);
        ws.listen((message) {
          if (message is List<int>) {
            receivedMessages.add(
              message is Uint8List ? message : Uint8List.fromList(message),
            );
          }
        });
      } else {
        request.response
          ..statusCode = HttpStatus.badRequest
          ..close();
      }
    });
  }

  /// Closes the server.
  Future<void> close() async {
    await _httpServer.close(force: true);
  }
}
