# 1.0.0

- First release: an optional package for apps built with the `material_ui` widget library. `configuration.withMaterialUi()` lets `get_interactive_elements`, `tap` and `enter_text` work with its buttons, dropdowns, popup menus, sliders, checkboxes, radios, switches, their list tiles and text fields, including the adaptive switch, checkbox and radio on iOS and macOS. It needs Flutter 3.44 or newer and does not depend on `marionette_cupertino`; an app that also uses `cupertino_ui` widgets adds both packages and calls `configuration.withMaterialUi().withCupertinoUi()`, in either order
