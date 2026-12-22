import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marionette_flutter/src/services/composited_size.dart';

import 'screencast_test_helpers.dart';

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
      final renderView = await pumpScaledApp(tester);

      expect(renderView.size, const Size(100, 200));
      expect(compositedPhysicalSize(renderView), const Size(400, 400));
    });

    testWidgets(
        'Given a view without a configuration, Then it is the physical size of the view',
        (tester) async {
      tester.view.physicalSize = const Size(300, 600);
      addTearDown(tester.view.reset);

      expect(
        compositedPhysicalSize(RenderView(view: tester.view)),
        const Size(300, 600),
      );
    });
  });
}
