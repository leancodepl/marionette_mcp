import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

/// The size, in physical pixels, at which [view]'s layer tree is composited.
///
/// This is the size [RenderView.compositeFrame] hands to the engine, so a
/// capture of the root layer at this size holds exactly what is on screen.
/// It equals the [ui.FlutterView.physicalSize] of the view unless the binding
/// installs a [ViewConfiguration] that paints the root at another size — as a
/// device simulator does when it lays the app out at a simulated screen size
/// and scales it into the real window.
///
/// Falls back to [ui.FlutterView.physicalSize] before the view has a
/// configuration and a layout.
ui.Size compositedPhysicalSize(RenderView view) {
  if (!view.hasConfiguration || view.size.isEmpty) {
    return view.flutterView.physicalSize;
  }
  return view.configuration.toPhysicalSize(view.size);
}
