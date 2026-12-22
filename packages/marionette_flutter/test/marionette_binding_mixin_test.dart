import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marionette_flutter/marionette_flutter.dart';

import 'screencast_test_helpers.dart';

class _CombinedBinding extends WidgetsFlutterBinding
    with _OtherBindingMixin, MarionetteBindingMixin {
  _CombinedBinding(this._configuration);

  final MarionetteConfiguration _configuration;

  @override
  MarionetteConfiguration get configuration => _configuration;

  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) =>
      ScaledViewConfiguration();
}

void main() {
  test(
      'a custom binding mixing in MarionetteBindingMixin is installed with '
      'its configuration', () {
    const configuration = MarionetteConfiguration(
      maxScreenshotSize: Size(100, 100),
    );
    final binding = MarionetteBindingMixin.ensureInitialized(
      () => _CombinedBinding(configuration),
    );

    expect(MarionetteBindingMixin.instance, same(binding));
    expect(WidgetsBinding.instance, same(binding));
    expect(binding.configuration, same(configuration));
    expect(MarionetteBindingMixin.maybeDeviceConfigService, isNotNull);
    expect(binding.instancesInitialized, isTrue);
    expect(binding.extensionsInitialized, isTrue);
    final calls = <int>[];
    final second = MarionetteBindingMixin.ensureInitialized(() {
      calls.add(1);
      return _CombinedBinding(const MarionetteConfiguration());
    });
    expect(second, same(binding));
    expect(calls, isEmpty);

    expect(
      () => MarionetteBinding.instance,
      throwsA(
        predicate<FlutterError>(
          (error) =>
              error.toString().contains('not MarionetteBinding') &&
              error.toString().contains('MarionetteBindingMixin.instance'),
        ),
      ),
    );

    final service = MarionetteBindingMixin.maybeDeviceConfigService!;
    expect(service.setOverrides(textScale: 1.5).textScale, 1.5);
  });

  test(
      'the screencast viewport is the composited size when the binding scales '
      'the root into another surface', () async {
    final binding = MarionetteBindingMixin.ensureInitialized(
      () => _CombinedBinding(const MarionetteConfiguration()),
    );
    runApp(const SizedBox());
    await binding.endOfFrame;
    expect(
      binding.renderViews.single.flutterView.physicalSize,
      isNot(const Size(400, 400)),
    );

    final server = binding.screencastServer;
    addTearDown(server.stopScreencast);
    final info = await server.startScreencast();

    expect(info['viewportWidth'], 400);
    expect(info['viewportHeight'], 400);
  });
}

mixin _OtherBindingMixin on WidgetsBinding {
  bool instancesInitialized = false;
  bool extensionsInitialized = false;

  @override
  void initInstances() {
    super.initInstances();
    instancesInitialized = true;
  }

  @override
  void initServiceExtensions() {
    super.initServiceExtensions();
    extensionsInitialized = true;
  }
}
