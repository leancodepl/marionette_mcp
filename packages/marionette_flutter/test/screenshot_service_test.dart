import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:marionette_flutter/marionette_flutter.dart';

import 'screencast_test_helpers.dart';

void main() {
  group('ScreenshotService.calculateScaledSize', () {
    test('returns null when within limits', () {
      final size = ScreenshotService.calculateScaledSize(
        const Size(1000, 1000),
        const Size(2000, 2000),
      );

      expect(size, isNull);
    });

    test('scales down based on the wider dimension', () {
      final size = ScreenshotService.calculateScaledSize(
        const Size(4000, 2000),
        const Size(2000, 2000),
      );

      expect(size, const Size(2000, 1000));
    });

    test('scales down based on the taller dimension', () {
      final size = ScreenshotService.calculateScaledSize(
        const Size(2000, 4000),
        const Size(2000, 2000),
      );

      expect(size, const Size(1000, 2000));
    });
  });

  testWidgets(
      'Given a scaled root, When ScreenshotService captures, Then the image is the whole surface',
      (tester) async {
    await pumpScaledApp(tester);

    final screenshots = await tester.runAsync(
      () => ScreenshotService().takeScreenshots(),
    );

    expect(screenshots, hasLength(1));
    expect(_pngSize(base64Decode(screenshots!.single)), const Size(400, 400));
  });
}

/// Reads the width and height from the IHDR chunk of a PNG.
Size _pngSize(Uint8List png) {
  final data = ByteData.sublistView(png);
  return Size(
    data.getUint32(16).toDouble(),
    data.getUint32(20).toDouble(),
  );
}
