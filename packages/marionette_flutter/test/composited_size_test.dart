import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marionette_flutter/marionette_flutter.dart';
import 'package:marionette_flutter/src/services/composited_size.dart';
import 'package:marionette_flutter/src/services/screencast_service.dart';

/// Lays the root out at 100x200 logical pixels and composites it into a
/// 400x400 surface, scaled by 2 and shifted 100 pixels right — the way a
/// device simulator fits a simulated screen into the real window.
class _ScaledViewConfiguration extends ViewConfiguration {
  _ScaledViewConfiguration()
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

Future<RenderView> _pumpScaledApp(WidgetTester tester) async {
  // Like a simulator's view, this one reports the simulated screen (100x200
  // at 2x), not the 400x400 surface the configuration composites into.
  tester.view.physicalSize = const Size(200, 400);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const ColoredBox(color: Color(0xFF0000FF)));

  final renderView = tester.binding.renderViews.first;
  renderView.configuration = _ScaledViewConfiguration();
  await tester.pump();
  return renderView;
}

void main() {
  group('compositedPhysicalSize', () {
    testWidgets(
        'Given the default view configuration, Then it is the physical size of the view',
        (tester) async {
      tester.view.physicalSize = const Size(300, 600);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());

      expect(
        compositedPhysicalSize(tester.binding.renderViews.first),
        const Size(300, 600),
      );
    });

    testWidgets(
        'Given a configuration that scales the root into the surface, Then it is the surface size',
        (tester) async {
      final renderView = await _pumpScaledApp(tester);

      expect(renderView.size, const Size(100, 200));
      expect(compositedPhysicalSize(renderView), const Size(400, 400));
    });
  });

  testWidgets(
      'Given a scaled root, When defaultFrameCapturer captures, Then the frame is the whole surface',
      (tester) async {
    final renderView = await _pumpScaledApp(tester);

    final captured = await tester.runAsync(
      () => defaultFrameCapturer(renderView),
    );

    expect(captured!.width, 400);
    expect(captured.height, 400);
    // The app covers x 100..300 of the surface, the full height.
    expect(_pixelAt(captured, 200, 390), [0, 0, 255, 255]);
    expect(_pixelAt(captured, 50, 200), isNot([0, 0, 255, 255]));
    expect(_pixelAt(captured, 350, 200), isNot([0, 0, 255, 255]));
  });

  testWidgets(
      'Given a scaled root, When ScreenshotService captures, Then the image is the whole surface',
      (tester) async {
    await _pumpScaledApp(tester);

    final screenshots = await tester.runAsync(
      () => ScreenshotService().takeScreenshots(),
    );

    expect(screenshots, hasLength(1));
    expect(_pngSize(base64Decode(screenshots!.single)), const Size(400, 400));
  });
  group('Given a scaled root, ScreencastService', () {
    /// Starts a screencast whose capturer records the target sizes it is
    /// asked for and answers with blank RGBA of that size.
    Future<(List<(int?, int?)>, List<ScreencastFrame>)> record(
      WidgetTester tester, {
      Size? maxSize,
    }) async {
      await _pumpScaledApp(tester);

      final targets = <(int?, int?)>[];
      final frames = <ScreencastFrame>[];
      final service = ScreencastService(
        maxSize: maxSize,
        frameCapturer: (renderView, {targetWidth, targetHeight}) async {
          targets.add((targetWidth, targetHeight));
          final width = targetWidth ?? 1;
          final height = targetHeight ?? 1;
          return CapturedFrame(
            bytes: Uint8List(width * height * 4),
            width: width,
            height: height,
          );
        },
      );

      service.start(onFrame: (frame) async => frames.add(frame));
      await tester.pump(const Duration(milliseconds: 40));
      await service.stop();

      return (targets, frames);
    }

    testWidgets(
        'When started, Then frames are requested and delivered at the surface size',
        (tester) async {
      final (targets, frames) = await record(tester);

      expect(targets, isNotEmpty);
      expect(targets, everyElement((400, 400)));
      expect(frames, isNotEmpty);
      for (final frame in frames) {
        expect((frame.width, frame.height), (400, 400));
        expect(frame.rgbaBytes.length, 400 * 400 * 4);
      }
    });

    testWidgets('When started with maxSize, Then the surface is fitted into it',
        (tester) async {
      final (targets, frames) = await record(
        tester,
        maxSize: const Size(200, 200),
      );

      // 400x400 fitted into 200x200; the 200x400 the view reports would
      // give 100x200 instead.
      expect(targets, isNotEmpty);
      expect(targets, everyElement((200, 200)));
      expect(frames, isNotEmpty);
      for (final frame in frames) {
        expect((frame.width, frame.height), (200, 200));
        expect(frame.rgbaBytes.length, 200 * 200 * 4);
      }
    });
  });
}

List<int> _pixelAt(CapturedFrame frame, int x, int y) {
  final offset = (y * frame.width + x) * 4;
  return frame.bytes.sublist(offset, offset + 4);
}

/// Reads the width and height from the IHDR chunk of a PNG.
Size _pngSize(Uint8List png) {
  final data = ByteData.sublistView(png);
  return Size(
    data.getUint32(16).toDouble(),
    data.getUint32(20).toDouble(),
  );
}
