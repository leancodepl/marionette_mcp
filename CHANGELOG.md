# Unreleased

- **Behaviour change:** compact `get_interactive_elements` drops properties at the default value their widget declares, as the widget inspector does. An untouched `TextField` no longer carries `obscureText`, `smartDashesType`, `maxLines` and a dozen more, and an enabled button no longer reports `enabled: true`. Values that differ from the default, such as `obscureText: true` or `enabled: false`, are still reported, and `CompactionMode.none` keeps every value

# 1.1.0

- Add output schemas and structured success results to MCP tools while preserving existing text and images
- Fix `tap(text:)` not finding an `IconButton` or `FloatingActionButton` by its tooltip with `marionette_material`: `get_interactive_elements` reports the tooltip as `text` when the button shows no text, also for `BackButton`, `CloseButton` and the drawer button of an `AppBar`. The tooltip takes the place of an `Icon`'s `semanticLabel`, which `tap(text:)` does not match. A button that shows text, such as an extended `FloatingActionButton` or a `Text` with a `semanticsLabel`, keeps reporting it
- Add output schemas and structured success results to the `native_*` tools. `native_get_elements` and `native_wait_for` return the same object as their JSON text, `native_get_elements` with a `count`; `native_hide_keyboard` reports `wasShown`
- Upgrade `mcp_dart` to `^2.4.3` and use its fixed dynamic-tool removal on reconnect
- Fix `marionette` ending with an unhandled `FileSystemException` when its reader closes the pipe, as in `marionette get-interactive-elements | head -5`: it now writes what it buffered and exits quietly with 141, the status of a process that `SIGPIPE` ended ([#160](https://github.com/leancodepl/marionette_mcp/issues/160))
- Fix the MCP server leaving an app connection open when it shuts down while `connect` is still in progress
- Keep in-flight tool steps in their original report across reconnects, and clear connection status when the app disconnects
- Fix `take_screenshots` and `record-video` capturing a frame of the wrong size, cropped or with blank space, when the binding draws the app at another size than its view reports, as `device_preview` does: they now capture the whole window, simulated device included. `bounds` and `tap` coordinates stay in the app's logical pixels, so with such a binding a screenshot pixel does not map to them by the pixel ratio alone. Apps on the default binding are not affected ([#161](https://github.com/leancodepl/marionette_mcp/issues/161))
- Reject invalid SSE ports in the standalone MCP executable instead of falling back to stdio, and exit with 1 instead of 0 on any invalid option or startup failure, including log-file setup
- Expose public server and app-connection entrypoints, with typed MCP tools separated from startup and configuration
- Fix the CLI splitting one run into one session report per command. Commands with the same `--session` title, Flutter and `native-*` alike, log into one session directory, until it has a `report.md` or a logged `disconnect`; without a title, commands for one registered `--instance` share a directory until it is registered again, a `native-*` command with `-i <instance>` logs into it when the app enables session reports, whichever lane runs first, and `native-*` commands without either share one per `native-connect`. `--uri` commands without a title still open a fresh directory each, and so does the MCP `connect`, unless it joins the session of a `native_connect` with the same `session_title`
- Add `session_title` and `session_dir` to `native_connect`: with no session open, it opens one for the native steps, a `connect` with the same `session_title` joins it, and `native_disconnect` ends it unless `connect` joined it
- Fix `pinch_zoom` on an element reporting success while the element did not zoom: with the default `start_distance` of 200 pixels, a finger started outside an element narrower than that and pressed the widget next to it. On an element, `start_distance` is now capped at 80% of its width, and `pinch_zoom` fails when a finger would start on a widget that covers the element
- Fix `steps.md` keeping the typed text of `enter_text` and `native_enter_text` when an error from the app or the device quoted it: it is replaced by `[redacted]`. `disconnect` and `native_disconnect` now remind the agent to keep typed values out of `report.md`

# 1.0.0

- **Breaking:** Remove the `MarionetteConfiguration` API deprecated in 0.7.0. Replace `isInteractiveWidget` with `isInteractiveElement`, `shouldStopTraversal` with `shouldStopTraversalAtElement`, `isInteractiveWidgetType` with `isElementInteractive` and `shouldStopAtType` with `shouldStopAtElement`. The `Element` callbacks match generic widgets and subclasses, which a `Type` compared with `==` misses
- Add `marionette_cupertino`, an optional package for apps built with the `cupertino_ui` widget library: `configuration.withCupertinoUi()` lets `get_interactive_elements`, `tap` and `enter_text` work with its buttons, text and search fields, checkboxes, radios, switches, sliders and segmented controls. It needs Flutter 3.44 or newer; `marionette_flutter` keeps its Flutter 3.27 minimum
- Add `marionette_material`, an optional package for apps built with the `material_ui` widget library: `configuration.withMaterialUi()` lets `get_interactive_elements`, `tap` and `enter_text` work with its buttons, dropdowns, popup menus, sliders, checkboxes, radios, switches, their list tiles and text fields, including the adaptive switch, checkbox and radio on iOS and macOS. It needs Flutter 3.44 or newer and does not depend on `marionette_cupertino`; an app that also uses `cupertino_ui` widgets adds both packages and calls `configuration.withMaterialUi().withCupertinoUi()`, in either order
- Add the `controlKind` and `extractFieldLabel` callbacks to `MarionetteConfiguration`: `controlKind` marks an app widget as a text field, toggle or radio (`MarionetteControlKind`), so `get_interactive_elements` reads its value or state, and `extractFieldLabel` returns a field's label, reported apart from its value. Add `withAdditionalWidgetSupport`, which composes the rules of one `MarionetteUiLibrary` into a configuration and which the integration packages use, and the `uiLibraries` getter, which lists the composed libraries and which `marionette.getConfiguration` reports
- Add a UI integration check: `connect` and `marionette doctor` report whether the app configures the `marionette_material` and `marionette_cupertino` integrations, and name the package and extension to add when one is missing. Pass the UI libraries the app's source uses as `required_ui_libraries` to `connect`, or `--required-ui-library` (with `--instance`) to `doctor`; without them the result stays unverified, because a library loaded only by a dependency, such as `cupertino_ui` under `material_ui`, needs no integration. `get_interactive_elements` repeats a missing integration as a warning, and `marionette get-interactive-elements` writes its warnings to stderr. `marionette doctor --instance <name>` now checks only that instance
- Add the native lane for UI outside the Flutter widget tree — permission dialogs, system alerts, pickers and sheets, WebView content, native views and screens, notifications — on an Android device or emulator (UIAutomator2) and the iOS Simulator (WebDriverAgent). New MCP tools `native_connect`, `native_disconnect`, `native_get_elements`, `native_wait_for`, `native_tap`, `native_enter_text`, `native_scroll`, `native_swipe`, `native_press_key`, `native_hide_keyboard`, `native_take_screenshot` and `native_notifications`, mirrored by `marionette native-*` CLI commands (the device-side server keeps running between commands; `--native-device` names a connection). Native screenshots are fitted in 2000×2000 like `take_screenshots`, with the factor to native coordinates. Native calls are logged to session reports, `get_interactive_elements` warns when system UI covers the app, and the `marionette-flutter-drive-app` Agent Skill explains when and how to switch lanes. The native lane runs on macOS and Linux hosts and drives one iOS Simulator at a time; use one client (MCP server or CLI) per device. See [Native lane](https://marionette.leancode.co/docs/native/)
- Add `--no-native` to `marionette_mcp` and `marionette mcp` to run the server without the native lane: no `native_*` tools, no native instructions, and `get_interactive_elements` no longer points to `native_get_elements`
- Add `appLifecycleState` (Android and iOS) to the `marionette.interactiveElements` response, so `get_interactive_elements` can tell when the app is not in front
- Fix the MCP server's log lines leaving out the error of a failed tool call
- Fix the stdio server not exiting on stdin EOF while connected to an app (the VM service connection kept the process alive)
- **Behaviour change:** compact `get_interactive_elements` drops icon-font glyphs: text made only of Unicode private-use characters, which is how an icon font draws an `Icon`. An `Icon` outside an interactive widget was listed as a `RichText` whose text reads as empty and can't be matched; it is no longer listed unless the `Icon` has a key. An icon's `semanticLabel` is still reported, as the `text` of the `Semantics` widget that the `Icon` wraps around the glyph, and `CompactionMode.none` keeps the glyphs ([#147](https://github.com/leancodepl/marionette_mcp/issues/147))
- Fix `get_interactive_elements` not reporting form state: checkboxes and switches report `value`, radios report `selected`, text fields built without a `controller` report the typed text, and a `TextFormField` reports its `label`. `CupertinoCheckbox`, `CupertinoRadio` and `CupertinoSwitch` are now recognized as interactive ([#132](https://github.com/leancodepl/marionette_mcp/issues/132))
- Add `MarionetteBindingMixin` so Marionette can be combined with another binding, such as `class AppBinding extends WidgetsFlutterBinding with OtherBindingMixin, MarionetteBindingMixin { AppBinding(this.configuration); @override final MarionetteConfiguration configuration; }`. Configure the combined binding through its `configuration` getter and create it with `MarionetteBindingMixin.ensureInitialized(() => AppBinding(const MarionetteConfiguration()))` before startup; `MarionetteBinding.ensureInitialized()` keeps its existing behavior
- Split the `marionette-flutter-drive-app` Agent Skill: app setup moves to the new `marionette-flutter-setup`, so a run that only drives the app no longer loads it. Add `marionette-flutter-to-patrol`, which turns a verified session (`steps.md`, `report.md`, screenshots) into Patrol tests. Run `dart run skills@ get` again to install them
- Fix `record-video --width/--height` recording only the top-left corner of the screen at full scale instead of the whole screen scaled down to that size. Web recordings were not affected ([#134](https://github.com/leancodepl/marionette_mcp/issues/134))
- Fix `get_interactive_elements` reporting no `text` for a control that stops traversal, such as `ElevatedButton`, `FilledButton`, `OutlinedButton`, `TextButton`, `FloatingActionButton`, `CheckboxListTile`, `SwitchListTile`, or an app widget matched by `shouldStopTraversalAtElement`, so two of them on one screen could only be told apart by key or position. They now report the text their children show and the `Semantics` labels below them (an icon's `semanticLabel`), line by line in tree order, with `WidgetSpan` content in place and without what `ExcludeSemantics`, `Offstage` or an `IndexedStack` hides. A `Text` reports its visible text even when its `semanticsLabel` differs, so this is not what a screen reader announces. The label is for discovery: `tap(text:)` still matches one `Text` at a time, so a label joined from several children, taken from `Semantics` alone or filled with `WidgetSpan` content does not match. A control that holds a text field reports no label ([#149](https://github.com/leancodepl/marionette_mcp/issues/149))
- Fix `get_interactive_elements` ignoring a `Semantics` widget's `attributedLabel` when it has no `label`
- Fix `get_interactive_elements` splitting an element over several lines when a value holds a line break. The MCP and CLI output now print a line break as `\n`, a carriage return as `\r` and a backslash as `\\`, so unescape a copied value before you pass it back as a selector
- Fix `connect` waiting indefinitely when the app stops answering, for example while its device is asleep or the app is paused in the debugger: it now fails after 30 seconds with an error that says what to check, and no longer waits for a previously connected app that stopped responding to close its connection ([#131](https://github.com/leancodepl/marionette_mcp/issues/131))
- Fix CLI gesture commands accepting invalid arguments: `tap`, `secondary-tap` and `long-press` now require `--x` and `--y` together, like `double-tap` and `pinch-zoom`; coordinates, `--scale`, `--start-distance` and `--distance` must be finite numbers; `long-press --duration` and `swipe --distance` must be positive. A usage error raised by a command now exits with 64 instead of 1 ([#153](https://github.com/leancodepl/marionette_mcp/pull/153))
- Accept the VM service URI as `flutter run` prints it (`http://127.0.0.1:PORT/TOKEN=/`) in `connect`, `--uri` and `marionette register`, as well as its `https` form and a DevTools link; the `ws://…/ws` form keeps working ([#155](https://github.com/leancodepl/marionette_mcp/issues/155))
- Fix `swipe` on an element acting on a widget hidden behind a dialog or another route: like `tap`, it now targets the element that receives the pointer, and fails when the matching element is covered. `distance` must be a positive number and swipe coordinates must be finite ([#151](https://github.com/leancodepl/marionette_mcp/pull/151))
- Add `hold_duration` to `swipe` (`--hold-duration` in the CLI): it holds the pointer down for that many milliseconds before it moves, in both modes, so widgets that start a drag on long press can be dragged, such as a `ReorderableListView` item on Android and iOS ([#156](https://github.com/leancodepl/marionette_mcp/issues/156))

# 0.7.0

- **Behaviour change:** `get_interactive_elements` now reports only primitive-valued properties (`bool`, `num`, `String`, `Enum`) for every caller. The `ButtonStyle`, `TextStyle`, `InputDecoration` and colour blobs that previously dominated the payload are gone from every level of output, which shrank by about a quarter on the example app. A `TextField`'s `decoration.labelText`/`hintText` is now surfaced as `label` so keyless fields keep a human-readable handle
- **Behaviour change:** `get_interactive_elements` now compacts its payload by default (`MarionetteConfiguration.compaction` defaults to `CompactionMode.compact`). On top of the primitive filter it drops rendering details and text font metrics, drops a `Text` element's duplicated `data`, rounds `bounds` to whole logical pixels, and reports `visible` only when an element is not visible — about 65% smaller than before on the example app. Nothing it drops is read by `tap`, `enter_text`, `scroll_to` or `swipe`, which match on key, identifier, text, type or coordinates. Set `compaction: CompactionMode.none` to get the full property dump back
- Add a `compaction` parameter to `get_interactive_elements` (`--compaction=<none|compact>` in the CLI) that overrides `MarionetteConfiguration.compaction` in both directions, so an agent can ask for the full payload on an app that keeps the default. `CompactionMode` deliberately has only `none` and `compact`: a third level is planned, but shipping a value that behaves exactly like `compact` would mislead, and enum values can be added later
- Add `isInteractiveElement` and `shouldStopTraversalAtElement` configuration callbacks that receive an `Element`, and deprecate the `Type`-based `isInteractiveWidget` and `shouldStopTraversal` ([#125](https://github.com/leancodepl/marionette_mcp/issues/125))
- Fix `get_interactive_elements` not recognizing generic built-in widgets (`DropdownButton<T>`, `DropdownButtonFormField<T>`, `Radio<T>`, `RadioListTile<T>`, `PopupMenuButton<T>`) and subclasses of built-in widgets, such as `ElevatedButton.icon`
- Fix `press_back_button` on a page-based `Navigator` (as produced by `go_router`) that refuses the pop while a route is still animating in — it now waits for the route transition to finish before popping (other animations, such as a loading spinner, don't hold it up) instead of tripping `navigator.dart`'s internal route-lifecycle assertion, which used to fail every navigation for the rest of the session ([#113](https://github.com/leancodepl/marionette_mcp/issues/113))
- Fix `register`/`unregister` rejecting instance names with dots or colons, such as device IDs like `192.168.1.1:5555` — only `/`, `\`, and control characters are disallowed now, and names are encoded into portable, Windows-safe file names on disk
- Add `marionette-flutter-drive-app`, an Agent Skill shipped inside the `marionette_flutter` package, installable via `dart run skills@ get` (Dart's [package skills](https://dart.dev/tools/pub/package-skills) convention) or `npx skills add leancodepl/marionette_mcp` — see the new "Agent Skill" section in the README
- Add opt-in session reports: with `MarionetteConfiguration(enableSessionReports: true)`, `connect`/CLI commands log to a per-run `.marionette/sessions/` directory (`steps.md`, screenshots, and an agent-written `report.md`) — see [Session Reports](https://marionette.leancode.co/docs/reports/)
- Add `set_device_config` tool and `set-device-config` CLI command for overriding text scale, bold text, and platform brightness in a running app — opt in by wrapping your root widget in the new `MarionetteDeviceConfig`
- Add `ancestor_keys` to `tap`, `secondary_tap`, `double_tap`, `long_press`, `swipe`, `pinch_zoom`, `scroll_to` and `enter_text`, and a repeatable `--ancestor-keys` to the matching CLI commands, to scope a match to one subtree when the same key repeats across identical subtrees (grid cells, repeated cards, embedded app instances) — keys nest outermost first, only descendants of the last one match, and a key with no element fails the call by name instead of widening the search; `scroll_to` keeps scrolling first, so a scope inside a lazily built list works
- Add `ancestor_keys` to `get_interactive_elements`, and `--ancestor-keys` to `get-interactive-elements`, to list only one subtree — the same chain can then be passed to the matcher tools to act inside it
- Add matching by Semantics `identifier` to the matcher tools (`--identifier` in the CLI), and report each element's `identifier` in `get_interactive_elements` ([#90](https://github.com/leancodepl/marionette_mcp/pull/90))
- Fix extension errors being reported as the generic `Server error` instead of the detail the extension returned — this silently swallowed every validation message and setup instruction, including the `get_logs` log-collector onboarding help
- Fix `press_key` with `enter` not submitting the focused text field: it now performs the field's text input action, so `onSubmitted` runs, while a multiline field still gets a new line ([#117](https://github.com/leancodepl/marionette_mcp/pull/117))
- Fix `MarionetteBinding.ensureInitialized()` silently hanging the app when another binding, such as the one `SentryFlutter.init` installs, was created first — it now throws an error that says to initialize `MarionetteBinding` first ([#96](https://github.com/leancodepl/marionette_mcp/issues/96))
- Fix `connect` hanging forever when the app's Dart Development Service stops answering stream subscriptions: it now waits at most 500 ms for the Service stream and continues, and `hot_reload`/`hot_restart` report failure in that state ([#127](https://github.com/leancodepl/marionette_mcp/pull/127))
- Fix `scroll_to` on layered UIs: scroll the list the user can reach and stop at the reachable copy of the target, instead of dragging a screen covered by a bottom sheet, dialog, or pushed route
- Fix `scroll_to` missing a target that only comes into view on its final drag, at either end of a list
- Fix `scroll_to` being unable to reach targets in long lists: it now scrolls by a share of the visible viewport instead of a fixed 64px, so lists past roughly 170 rows are reachable and shorter ones take far fewer gestures
- Fix `scroll_to` on screens with more than one scrollable: when the target is not built yet it now tries the two best-ranked reachable scrollables in turn rather than committing to a single guess, so a chip row, tab strip or nav rail no longer swallows the gesture
- Fix `scroll_to` reporting an attempt count instead of the cause when no scrollable could move at all: it now fails with `no Scrollable could be scrolled to reveal it`
- Fix every pointer gesture (`tap`, `double_tap`, `long_press`, `secondary_tap`, `swipe`, `pinch_zoom`, `scroll_to`) silently doing nothing, and every element being reported `visible: false`, in an app whose content is not in the implicit view — as with the desktop windowing API: gestures are now dispatched to, and visibility measured against, the view the element is actually in

# 0.6.0

- Promote schema-bearing custom extensions to first-class MCP tools via the new `ExtensionInputSchema`/`ExtensionParam` DSL
- Add `press_key` tool for dispatching hardware key events with modifiers
- Add `hot_restart` tool for fully restarting the app from `main()`
- Add `secondary_tap` tool for right mouse button clicks on desktop
- Add `swipe` CLI command for element- and coordinate-based swipe/drag gestures
- Surface `Semantics(label:)` and `Semantics(value:)` in `get_interactive_elements`
- Exit the stdio MCP server on stdin EOF to prevent orphaned processes
- Bump `mcp_dart` to `^2.1.0` and drop the bespoke Copilot-compat stdio transport
- Add a `Dockerfile` for building `marionette_mcp` as a container image

# 0.5.0

- **Breaking:** Pass `Element` instead of `Widget` to the `extractText` configuration callback, giving access to the full element context. Migration: change `(widget)` to `(element)` and use `element.widget` to access the widget.
- Add gesture support across all layers: `swipe/drag`, `long_press`, `double_tap`, `pinch_zoom`, and `press_back_button`.
- Add video recording with TCP/WS transport and Android auto-fallback.
- Improve screencast stability with broken-pipe race handling, concurrent stop safety, and orphaned session cleanup.
- Improve runtime robustness around input validation, resource cleanup, and non-monotonic timestamp handling.
- Strengthen release CI with explicit minimum-version compatibility checks and Flutter version sourced from `.fvmrc`.

# 0.4.0

- Add `marionette_cli` package with multi-instance CLI support
- Add `call_custom_extension` tool for arbitrary VM service extensions
- Add custom extension registry with `registerMarionetteExtension`
- Add focused selector to `enter_text`
- Add version compatibility check on connect
- Decouple logging from `marionette_flutter` into `marionette_logger` and `marionette_logging`
- Improve `ScrollSimulator` with reverse scrolling direction and configurable max scroll attempts
- Fix tap matching widgets behind modal route barriers
- Fix `onChanged` not being called on `enter_text`
- Fix pointer device collision with macOS mouse cursor
- Fix extracted text not being exposed in interactive elements
- Ensure correct status code range in `MarionetteExtensionError`

# 0.3.0

- Add screenshot resizing configuration
- Fix SIGTERM handling on Windows
- Add GitHub Copilot support
- Require Dart 3.10 for the MCP server
- Fix `hot_reload` tool response handling

# 0.2.4

- Add CI workflow with analyze, format, and version checks
- Add version generation script with validation and robustness
- Replace example symlinks with actual directories in both packages
- Improve project structure and dependencies

# 0.2.3

- Add example symlinks for improved pub.dev package scoring
- Fix documentation lints for angle brackets in code references

# 0.2.2

- Add compatibility for Copilot `initialize` call
- Make configuration parameter optional in `MarionetteBinding.ensureInitialized()`

# 0.2.1

- Update README

# 0.2.0

- Support tapping by widget type
- Support tapping by coordinates
- Return more info in `get_interactive_elements`
- Add hot reload tool, and return logs only since last hot reload
- `get_interactive_elements` returns only hittable elements now
- The tools have better naming to conform to the MCP implementations
- `scroll_to` does not assume that the widget is in the tree
- `Text` is a stopwidget now

# 0.1.0

- Initial version of Marionette MCP
- Support for getting the interactive widget tree
- Support for entering text
- Support for tapping and scrolling
- Support for getting logs from `logging` package
