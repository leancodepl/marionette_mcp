# Unreleased

- Fix `tap(text:)` not finding an `IconButton` or `FloatingActionButton` by its tooltip: `get_interactive_elements` reports the tooltip as `text` when the button shows no text, also for `BackButton`, `CloseButton` and the drawer button of an `AppBar`. The tooltip takes the place of an `Icon`'s `semanticLabel`, which `tap(text:)` does not match. A button that shows text, such as an extended `FloatingActionButton` or a `Text` with a `semanticsLabel`, keeps reporting it

# 1.0.0

- First release: an optional package for apps built with the `material_ui` widget library. `configuration.withMaterialUi()` lets `get_interactive_elements`, `tap` and `enter_text` work with its buttons, dropdowns, popup menus, sliders, checkboxes, radios, switches, their list tiles and text fields, including the adaptive switch, checkbox and radio on iOS and macOS. It needs Flutter 3.44 or newer and does not depend on `marionette_cupertino`; an app that also uses `cupertino_ui` widgets adds both packages and calls `configuration.withMaterialUi().withCupertinoUi()`, in either order
