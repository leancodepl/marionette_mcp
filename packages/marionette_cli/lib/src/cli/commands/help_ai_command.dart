import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:marionette_cli/src/cli/native_command.dart';
import 'package:marionette_mcp/src/mcp/native_tools/gesture_tools.dart';
import 'package:marionette_mcp/src/mcp/native_tools/inspection_tools.dart';
import 'package:marionette_mcp/src/session/session_manager.dart';

class HelpAiCommand extends Command<int> {
  @override
  String get name => 'help-ai';

  @override
  String get description =>
      'Print a comprehensive CLI reference designed for AI agent consumption.';

  @override
  int run() {
    stdout.writeln(_reference);
    return 0;
  }
}

const _reference = '''
# Marionette CLI — AI Agent Reference

Marionette CLI controls Flutter apps running in debug mode. It supports
multiple simultaneous app instances via a named instance registry, or direct
URI connections for fully stateless operation.

## Workflow

### Option A: Named Instances (stateful)

1. Start your Flutter app(s) in debug mode and note VM service URI(s)
   (printed by flutter run, e.g., http://127.0.0.1:XXXXX/AbC=/).
2. Register each app: `marionette register <name> <uri>`
3. Interact using: `marionette -i <name> <command> [args]`
4. Clean up when done: `marionette unregister <name>`

### Option B: Direct URI (stateless)

1. Start your Flutter app in debug mode and note the VM service URI.
2. Interact directly: `marionette --uri <uri> <command> [args]`

No registration, no cleanup. Each command opens a fresh WebSocket connection,
executes, and disconnects. If the app enables session reports
(MarionetteConfiguration(enableSessionReports: true)), every invocation also
appends one line to the run's steps.md: commands with the same --session title
share one directory, and without a title so do commands for one registered
--instance, until that instance is registered again (see --session below).

### UI libraries

Before a control or QA session, check which extracted UI libraries the active
app's source imports: material_ui, cupertino_ui, both or neither. In a
monorepo, look only at the app you run, its entrypoint and the design-system
packages it imports. A library that only the lockfile lists, or that another
one loads (material_ui loads cupertino_ui), needs no integration.

1. Register the app and run
   `marionette -i <name> doctor --required-ui-library <library>`, repeating
   the option for each library the source imports.
2. When doctor reports a missing integration, add the package and extension
   it names, run `flutter pub get`, then hot restart or relaunch the app (a
   hot reload does not run main() again) and run doctor again.
3. Check that a visible button, field and toggle on the screen, where there
   are any, are listed with their text or state and respond. Say which
   screens, platform and build mode you checked.

Check again after a change to the app's dependencies, entrypoint or
Marionette configuration.

## Global Options

  -i, --instance <name>    Target instance (required unless --uri is used)
      --uri <uri>          VM service URI as flutter run prints it, or its
                           ws://…/ws form — bypasses registry, mutually
                           exclusive with --instance
      --timeout <seconds>  Connection timeout (default: 5)
      --native-device <name>
                           Device connection (from native-connect) for
                           native-* commands (default: "$defaultNativeSession")
      --session <title>    Session title for this command's directory
                           (.marionette/sessions/<title>-<timestamp>/).
                           Keep it under ~60 characters — longer is
                           truncated. Commands with the same title,
                           Flutter and native-* alike, share the
                           directory until it has a report.md; without
                           it, -i commands share one per registration
                           and --uri commands get one each.
      --session-dir <path> Base directory .marionette/sessions/ is created
                           under (default: current directory, or
                           \$$sessionDirEnvVar if set)
                           native-* commands with -i follow the app's
                           session reports setting; without -i they log
                           only when --session, --session-dir or
                           \$$sessionDirEnvVar is given

## Commands

### register <name> <uri>

Register a Flutter app instance.

  Arguments:
    name   Any identifier without "/", "\\", or control characters (e.g. my-app, 192.168.1.1:5555)
    uri    VM service URI as flutter run prints it (e.g., http://127.0.0.1:8181/AbC=/), or its ws://…/ws form

  Example:
    marionette register my-app ws://127.0.0.1:8181/ws

  Output (stdout):
    Registered instance "my-app" → ws://127.0.0.1:8181/ws

  Output if overwriting (stderr):
    Updated existing instance "my-app" → ws://127.0.0.1:8181/ws

  Exit codes: 0 success, 64 invalid name/usage

---

### unregister <name>

Remove a registered instance.

  Arguments:
    name   Instance name to remove

  Example:
    marionette unregister my-app

  Output (stdout):
    Unregistered instance "my-app".

  Output if not found (stderr, exit 1):
    Instance "my-app" not found.

---

### list

List all registered instances.

  Example:
    marionette list

  Output (stdout):
    Registered instances:

      my-app
        URI: ws://127.0.0.1:8181/ws
        Registered: 2026-02-12 15:30:00.000

  Output if empty (stdout):
    No instances registered.

---

### get-interactive-elements

List interactive UI elements in the app's widget tree.

  Requires: -i <instance> or --uri <uri>

  Options:
    --ancestor-keys <str>  List only the elements inside the subtree of the
                           element with this key (grid cells, repeated
                           cards). Repeat it, outermost first, to go deeper
    --compaction=compact   Reduce the payload further: drop icon-font
                           glyphs, properties at their default value
                           (enabled: true, obscureText: false; a missing
                           enabled does not prove the control is enabled,
                           because some widgets never report it), rendering
                           details (textAlign, softWrap, overflow, ...) and
                           text font metrics, drop a Text element's
                           duplicated data field, round bounds to whole
                           logical pixels, and report visible only when an
                           element is not visible. This is the default for
                           most apps.
    --compaction=none      Force the full payload.

  Omit --compaction to use the app's MarionetteConfiguration.compaction
  default.

  Examples:
    marionette -i my-app get-interactive-elements
    marionette -i my-app get-interactive-elements --ancestor-keys grid.cell_2
    marionette -i my-app get-interactive-elements --compaction=none
    marionette --uri ws://127.0.0.1:8181/ws get-interactive-elements

  Output (stdout), one line per element; inside a value a line break prints
  as \n, a carriage return as \r and a backslash as \\. Unescape a copied
  value before you pass it to --text or --key: Text: "C:\\temp" is
  --text 'C:\temp'.
    Found 3 interactive element(s):

    Type: ElevatedButton, Key: "submit_button", Text: "Submit"
    Type: TextField, Key: "email_field"
    Type: IconButton, Text: ""

  A warning about the app's UI integrations goes to stderr, so stdout stays
  the listing.

  Each element may have: type, key, text, identifier, and additional
  properties. To act on an element, pass its key or identifier, the text of
  one visible Text widget, or its coordinates. A button or tile reports the
  labels of its children as its text. When that text joins several labels
  ("Accept terms\nRequired"), comes from a Semantics label (an icon's
  semanticLabel), or includes the content of a WidgetSpan ("Hi Bob" from
  Text.rich with WidgetSpan(child: Text("Bob"))), it is for discovery only:
  --text does not match it.
  On a screen that repeats the same subtree, pass
  --ancestor-keys <wrapper key> to list just that subtree, then reuse the same
  keys as --ancestor-keys on tap/enter-text to act inside it.

---

### tap

Tap an element. Provide exactly one matching strategy.

  Requires: -i <instance> or --uri <uri>

  Options:
    --key <string>        Match by ValueKey<String> (most reliable)
    --identifier <string> Match by Semantics identifier (stable alternative)
    --text <string>       Match by visible text content
    --type <string>       Match by widget type name (e.g., ElevatedButton)
    --x <number>          X screen coordinate (use with --y)
    --y <number>          Y screen coordinate (use with --x)
    --ancestor-keys <str> Limit the search to the subtree of the element with
                          this key (repeated cards, grid cells, embedded apps).
                          Repeat it, outermost first, to go deeper

  Examples:
    marionette -i my-app tap --key submit_button
    marionette -i my-app tap --identifier submit_button
    marionette -i my-app tap --text "Submit"
    marionette --uri ws://127.0.0.1:8181/ws tap --key submit_button
    marionette -i my-app tap --x 100 --y 200
    marionette -i my-app tap --key cell.joinButton --ancestor-keys grid.cell_2
    marionette -i my-app tap --key cell.joinButton \\
      --ancestor-keys session_2 --ancestor-keys grid.cell_3

  Output (stdout):
    Tapped element matching {key: submit_button}

---

### secondary-tap

Secondary (right mouse button) tap an element. Desktop only — triggers
Flutter's onSecondaryTap (e.g. context menus). Provide exactly one matching
strategy.

  Requires: -i <instance> or --uri <uri>

  Options:
    --key <string>        Match by ValueKey<String> (most reliable)
    --identifier <string> Match by Semantics identifier (stable alternative)
    --text <string>       Match by visible text content
    --type <string>       Match by widget type name (e.g., ElevatedButton)
    --x <number>          X screen coordinate (use with --y)
    --y <number>          Y screen coordinate (use with --x)
    --ancestor-keys <str> Limit the search to the subtree of the element with
                          this key (repeated cards, grid cells, embedded apps).
                          Repeat it, outermost first, to go deeper

  Examples:
    marionette -i my-app secondary-tap --key file_item
    marionette -i my-app secondary-tap --identifier file_item
    marionette -i my-app secondary-tap --text "Document"
    marionette -i my-app secondary-tap --x 100 --y 200

  Output (stdout):
    Secondary tapped element matching {key: file_item}

---

### enter-text

Enter text into a text field.

  Requires: -i <instance> or --uri <uri>

  Options:
    --key <string>        Match text field by key
    --identifier <string> Match text field by Semantics identifier
    --text <string>       Match text field by visible text
    --focused             Target the currently focused text field
    --ancestor-keys <str> Limit the search to the subtree of the element with
                          this key (repeated cards, grid cells, embedded apps).
                          Repeat it, outermost first, to go deeper
    --input <string>      Text to enter (mandatory)

  Example:
    marionette -i my-app enter-text --key email_field --input "user@example.com"
    marionette -i my-app enter-text --identifier email_field --input "user@example.com"

  Output (stdout):
    Entered text into element matching {key: email_field}

---

### press-key

Press a keyboard key on the currently focused element. Unlike enter-text
(which rewrites a field's value), this sends a real key event through the focus
system, so onSubmitted, Shortcuts/Actions, and focus traversal all respond.
The key goes to whatever has focus — focus a target first (e.g. with tap).

  Requires: -i <instance> or --uri <uri>

  Options:
    --key <string>        Key to press (mandatory). Named keys: enter, tab,
                          escape, backspace, delete, space, arrowUp, arrowDown,
                          arrowLeft, arrowRight, home, end, pageUp, pageDown.
                          Also a single character a-z or 0-9.
    --modifiers <list>    Comma-separated modifiers to hold: control, shift,
                          alt, meta. On macOS use meta for the Command key.

  Examples:
    marionette -i my-app press-key --key enter
    marionette -i my-app press-key --key tab
    marionette -i my-app press-key --key a --modifiers control
    marionette --uri ws://127.0.0.1:8181/ws press-key --key arrowDown

  Output (stdout):
    Pressed key: enter
    Pressed key: control+a

  Notes:
    - A character is only typed for an unmodified (or shift-only) printable
      key; control+a activates select-all rather than typing "a".
    - Modifier combos match Flutter Shortcuts/SingleActivator.

---

### press-back-button

Simulate a system back button press (Android back / iOS swipe-back).

  Requires: -i <instance> or --uri <uri>

  Example:
    marionette -i my-app press-back-button

  Output (stdout):
    Back button pressed, route was popped

  Output if on root route (stdout):
    Back button pressed, no route to pop (app may exit)

  Notes:
    - Works with Navigator, GoRouter, and other routing solutions.
    - If the app is on the root route, the system may minimize or close the
      app (same as real back button behavior on Android).
    - Respects PopScope / WillPopScope widgets.

---

### swipe

Swipe/drag on the app. Useful for PageView, Dismissible, Drawer, and Slider.
Use either element-based mode (matcher + direction) or coordinate-based mode.

  Requires: -i <instance> or --uri <uri>

  Element-based options:
    --key <string>        Match by ValueKey<String> (most reliable)
    --identifier <string> Match by Semantics identifier (stable alternative)
    --text <string>       Match by visible text content
    --type <string>       Match by widget type name (e.g., PageView)
    --ancestor-keys <str> Limit the search to the subtree of the element with
                          this key (repeated cards, grid cells, embedded apps).
                          Repeat it, outermost first, to go deeper
    --direction <dir>     left, right, up, or down (required for this mode)
    --distance <number>   Swipe distance in pixels (default: 200)

  Coordinate-based options (all required together):
    --start-x <number>    Start X coordinate
    --start-y <number>    Start Y coordinate
    --end-x <number>      End X coordinate
    --end-y <number>      End Y coordinate

  Options for both modes:
    --hold-duration <ms>  Hold the pointer down before it moves, for widgets
                          that start a drag on long press (ReorderableListView
                          items on Android and iOS)

  Examples:
    marionette -i my-app swipe --type PageView --direction left
    marionette -i my-app swipe --key carousel --direction right --distance 300
    marionette -i my-app swipe --start-x 300 --start-y 400 --end-x 50 --end-y 400
    marionette -i my-app swipe --key item_1 --direction down --hold-duration 600

  Output (stdout):
    Swiped left on element matching: {type: PageView}
    Swiped from (300.0, 400.0) to (50.0, 400.0)

---

### scroll-to

Scroll until an element becomes visible.

  Requires: -i <instance> or --uri <uri>

  Options:
    --key <string>        Match by ValueKey<String>
    --identifier <string> Match by Semantics identifier
    --text <string>       Match by visible text content
    --ancestor-keys <str> Limit the search to the subtree of the element with
                          this key (repeated cards, grid cells, embedded apps).
                          Repeat it, outermost first, to go deeper

  Example:
    marionette -i my-app scroll-to --text "Bottom Item"

  Output (stdout):
    Scrolled to element matching {text: Bottom Item}

---

### take-screenshots

Capture screenshots and save to PNG files.

  Requires: -i <instance> or --uri <uri>

  Options:
    -o, --output <path>   Output file path (mandatory)
    --open                Open the file after saving

  Example:
    marionette -i my-app take-screenshots --output ./screenshot.png

  Output (stdout):
    Saved screenshot: ./screenshot.png

  Multi-view apps produce numbered files:
    Saved screenshot: ./screenshot.png
    Saved screenshot: ./screenshot_1.png

---

### record-video

Record a video of the running Flutter app and save to a WebM file.
Requires ffmpeg to be installed.

  Requires: -i <instance> or --uri <uri>

  Options:
    -o, --output <path>       Output file path (mandatory, must end with .webm)
    -d, --duration <seconds>  Recording duration — records until Ctrl+C if not set
    --width <pixels>          Video width in pixels
    --height <pixels>         Video height in pixels
    --open                    Open the video after recording
    --ffmpeg-path <path>      Path to ffmpeg binary (default: ffmpeg)
    -v, --verbose             Print diagnostic details (probe response, frame counts)
    --transport <mode>        Frame transport: auto (default), tcp, ws
                              auto: try TCP, fall back to reverse-WS via adb
                              tcp:  force TCP (fail if unreachable)
                              ws:   force reverse-WS (requires adb)
    --frame-port <port>       Use a specific TCP port for frame streaming instead
                              of auto-negotiation (mutually exclusive with --transport ws)

  Examples:
    marionette -i my-app record-video --output ./recording.webm
    marionette -i my-app record-video -o ./demo.webm -d 10
    marionette --uri ws://127.0.0.1:8181/ws record-video -o ./recording.webm --width 1280 --height 720
    marionette -i my-app record-video -o ./demo.webm --transport ws

  Output (stdout):
    Starting screencast...
    Recording 640x480 video to ./recording.webm...
    Press Ctrl+C to stop recording.
    Recording complete: ./recording.webm (10s, 250 frames)

  Prerequisites:
    ffmpeg must be installed and on PATH (or specify --ffmpeg-path).
      macOS:   brew install ffmpeg
      Ubuntu:  sudo apt install ffmpeg
      Windows: winget install ffmpeg

  Exit codes: 0 success, 1 ffmpeg not found or recording failed, 64 invalid options

---

### get-logs

Retrieve collected application logs.

  Requires: -i <instance> or --uri <uri>

  Example:
    marionette -i my-app get-logs

  Output (stdout):
    Collected 5 log entries:

    [INFO] App started
    [DEBUG] Loading data...
    ...

  Output if empty (stdout):
    No logs collected.

---

### set-device-config

Override the device configuration the running app sees — text scale, bold text,
light/dark appearance — without touching real device settings. Use it to sweep
a screen under accessibility or appearance conditions.

Requires the app to wrap its root widget in MarionetteDeviceConfig:

    runApp(const MarionetteDeviceConfig(child: MyApp()));

  Requires: -i <instance> or --uri <uri>
  At least one of: --text-scale, --bold-text, --platform-brightness, --reset

  Options:
    --text-scale <n>              Linear text scale, > 0 (1.0 default, 2.0 very
                                  large; real devices top out around 3.0)
    --bold-text <true|false>      System bold-text setting
    --platform-brightness <light|dark>
                                  System light/dark appearance
    --reset                       Clear every override; applied before the
                                  other options in the same call

  Examples:
    marionette -i my-app set-device-config --text-scale 2.0
    marionette -i my-app set-device-config --platform-brightness dark
    marionette -i my-app set-device-config --reset --text-scale 1.5
    marionette -i my-app set-device-config --reset

  Output (stdout, exit 0):
    Device config updated

  Output if the app did not opt in (stderr, exit 1):
    Error: Device config overrides are not available in this app. ...

  Omitted options keep their current override. Reverting a single field means
  --reset plus the fields worth keeping.

---

### hot-reload

Perform a hot reload of the Flutter app.

  Requires: -i <instance> or --uri <uri>

  Example:
    marionette -i my-app hot-reload

  Output (stdout, exit 0):
    Hot reload completed successfully.

  Output on failure (stderr, exit 1):
    Hot reload failed. The app may need a full restart.

---

### hot-restart

Perform a hot restart of the Flutter app. Fully restarts the app from main()
and resets all state. Use it for changes a hot reload cannot pick up (e.g.
main()/bootstrap edits, global singletons, or state shape). Requires the app
to be running via `flutter run`.

  Requires: -i <instance> or --uri <uri>

  Example:
    marionette -i my-app hot-restart

  Output (stdout, exit 0):
    Hot restart completed successfully.

  Output on failure (stderr, exit 1):
    Hot restart failed or is unavailable. Make sure the app is running via `flutter run`.

---

### doctor

Check connectivity and UI integrations of all registered instances, or of the
one --instance names.

  Options:
    --required-ui-library <name>  material_ui or cupertino_ui, a UI library
                                  the app's source imports. Repeat it for
                                  each library. Needs --instance

  Without --required-ui-library the UI integration check stays unverified.

  Examples:
    marionette doctor
    marionette -i my-app doctor --required-ui-library material_ui

  Output (stdout):
    Checking 2 instance(s)...

      my-app (ws://127.0.0.1:8181/ws) ... OK
        UI integrations: unverified (configured: none; loaded: none). ...
      other-app (ws://127.0.0.1:9090/ws) ... FAILED

    Some instances are unreachable. Use "marionette unregister --stale" to remove them.

  Output with a missing integration (stdout, exit 1):
    Checking instance my-app...

      my-app (ws://127.0.0.1:8181/ws) ... OK
        UI integrations: missing material_ui. Add marionette_material (flutter pub add marionette_material) and call .withMaterialUi() on the MarionetteConfiguration. Then hot restart or relaunch the app: a hot reload does not run main() again.

  Exit codes: 0 all reachable and no required integration missing,
    1 any unreachable, a required integration missing, or the UI
      integration check failed with --required-ui-library,
    64 --required-ui-library without --instance, or an unknown instance

---

### mcp

Run the Marionette MCP server (preserves original marionette_mcp behavior).

  Options:
    -l, --log-level <level>   FINEST|FINER|FINE|CONFIG|INFO|WARNING|SEVERE (default: INFO)
    --log-file <path>         Log file path (default: stderr)
    --sse-port <port>         Use SSE transport on this port (default: stdio)
    --[no-]native             Register the native_* tools and their instructions (default: on)

  Example:
    marionette mcp
    marionette mcp --sse-port 3000

---

## Native lane (system UI outside Flutter)

Flutter commands only see the app's widget tree. Permission dialogs, system
alerts, share sheets, pickers, notifications, browser sign-in, native
screens and WebView content are only reachable through the
native-* commands (UIAutomator2 on Android, WebDriverAgent on an iOS
Simulator). While system UI covers the app, get-interactive-elements still
lists the Flutter widgets underneath as if they were reachable — check
native-get-elements when an action has no effect.

The native-* commands run on macOS and Linux hosts (not Windows). They drive
an Android device or emulator, or one iOS Simulator at a time.

### Workflow

1. Before the flow opens system UI (starting WebDriverAgent can dismiss an
   alert already on screen):
   `marionette native-connect --platform android [--serial <serial>]`
   or `marionette native-connect --platform ios [--udid <udid>]`.
   Starts the device-side server once (the first Android start downloads
   it; iOS needs a prebuilt WebDriverAgent — see https://marionette.leancode.co/docs/native/#setup). The
   server keeps running between commands.
2. Run native-* commands. They reuse the session; no per-command setup.
3. `marionette native-disconnect` when done (stops the server it started).

Several devices at once: give each a name with
`--native-device <name>` (before the command), e.g.
`marionette --native-device iphone native-tap --text Allow`.
Use one client per device: the device-side server has a single session,
so an MCP server and a CLI session on the same device take it from each
other, and the MCP server then needs native_connect again (native-connect
warns when it reuses another process's server).

### Selectors and coordinates

Element commands take a selector: `--text` (exact; `--label` in
native-enter-text), `--text-contains`, `--id` (Android resource id / iOS
accessibility identifier; on Android the full resource id
package:id/name only), `--type`, `--index`. All given options must
match. If several elements match and only one is tappable, that one is
used; otherwise the command fails and lists the candidates — add --index
or a more specific option. Coordinates (--x/--y, --start-x …) are
screen pixels, the units of bounds in native-get-elements, on both
platforms — never Flutter logical pixels. native-take-screenshot fits the
image in 2000x2000 and then prints the factor that turns image
coordinates into screen pixels.

### Session commands

  native-connect --platform android|ios [--serial S] [--udid U]
      Start or reuse the server and save the session. Exit 1 with the
      reason and a hint when the device or server is not available.
  native-sessions
      List sessions: name, platform, device, URL, running / not running.
  native-disconnect
      Delete the session; stop the server if native-connect started it.

### Commands (each mirrors the MCP tool native_<name>)

  native-get-elements [selector without --index] [--clickable-only]
                      [--no-include-foreground-app]
      JSON {"elements": [...], "foregroundApp": "..."}; each element has
      type, text, id, bounds {x, y, width, height} (screen pixels),
      clickable, and state when informative: value (typed content),
      enabled, focused, checked, selected, scrollable.
  native-wait-for [selector without --index] [--state visible|gone]
                  [--timeout-ms $defaultWaitTimeoutMs] [--interval-ms $defaultWaitIntervalMs]
      Prints the element (visible) or the elapsed time (gone); exit 1 on
      timeout, naming the foreground app. Wait for an element of the
      expected screen, not for a package name (not element text; see
      foregroundApp of native-get-elements).
  native-tap <selector> | --x X --y Y
  native-swipe --start-x --start-y --end-x --end-y [--duration-ms $defaultSwipeDurationMs]
      iOS back gesture: start at x=1. It does not wait for the content to
      settle — on iOS a tap right after a fling only stops the scrolling;
      use native-wait-for (or native-scroll, which settles) before tapping.
  native-scroll --direction up|down|left|right [target selector]
                [--within-text|--within-text-contains|--within-id|
                 --within-type|--within-index] [--max-swipes $defaultMaxSwipes]
                [--distance D] [--start-x X --start-y Y]
      Direction is the finger's. With a target, swipes until it is visible
      and stops at the end of the list; --within-* swipes inside that
      container (nested lists, pickers).
  native-enter-text --text T [--label|--text-contains|--id|--type|--index]
                    [--clear]
      Appends to the field content; --clear replaces the content. Without
      a selector types into the focused field (also Flutter fields on
      Android).
  native-press-key --key back|home|enter|backspace|tab|recents|volume_up|
                         volume_down
      back, recents, tab: Android only.
  native-hide-keyboard
  native-take-screenshot --output file.png
  native-notifications --action open|close

  Messages and hints are shared with the MCP tools: an argument named in
  camelCase (maxSwipes, timeoutMs, action=close) is the option in kebab
  case (--max-swipes, --timeout-ms, --action close).

  Examples:
    marionette native-connect --platform android
    marionette native-wait-for --text Allow --timeout-ms 5000
    marionette native-tap --text Allow
    marionette native-enter-text --label "User name" --text "Jan"
    marionette native-scroll --direction up --within-id "File View" \\
        --text marionette_file_37.txt

### Platform notes

- iOS Notification Center: notifications of one app are grouped, and the
  first tap on a group expands it. Open a notification by swiping it right
  across its full width (native-swipe at its vertical center); a tap does
  not open it. A collapsed "N Notifications" button must be
  tapped first. Opened over the app it is not in the tree — background the
  app first (native-press-key --key home). A banner can be tapped.
- Toasts cannot be read on recent Android (a tree read fails while one
  shows; older versions list them read-only) or on iOS;
  native-take-screenshot shows them. Android heads-up banners are visible
  only on screenshots.
- Android with a hardware keyboard shows Gboard's floating toolbar:
  native-hide-keyboard refuses (Back would close the screen).
- iOS WebView: once the keyboard has scrolled it, WebKit can report its
  elements shifted until the WebView is opened again. If a tap there hits the
  wrong thing, compare with a screenshot and tap by coordinates.
- Permission dialogs show only while the permission is undecided. To see
  one again, reset it outside Marionette (`adb shell pm revoke <package>
  <permission>`, `xcrun simctl privacy <udid> reset all <bundle id>`); this
  ends the app's Flutter connection.
- get-interactive-elements warns when the app is not in front (system UI or
  another screen covers it). The warning lags a moment: after system UI
  opens or closes, native-wait-for the expected screen first. On iOS an alert or sheet shown by the app
  itself gives no warning — if a Flutter action has no effect, check
  native-get-elements.
- native-tap and native-enter-text refuse a disabled element
  (enabled: false). On iOS the app's elements stay listed under a sheet,
  picker or alert, and not all of them are disabled (the app's own alerts
  disable none) — act on what is in front or close it first.
- A focused Flutter text field on iOS shows its hint as a second line of
  its label; --label matches the first line, --text of
  native-get-elements needs the whole text (use --text-contains).

## Exit Codes

  0    Success
  1    Runtime error (connection failed, command failed, app unreachable)
  64   Usage error (missing arguments, invalid options)

## Error Recovery

If a command fails with a connection error, the app may have stopped.

- **--instance mode**: Run `marionette doctor` to check all instances, then
  `marionette unregister <name>` to clean up stale entries.
- **--uri mode**: Verify the URI is correct and the app is still running.
  Re-run `flutter run` if needed and use the new URI.

## Tips

- Prefer --uri for one-off interactions (no setup/cleanup overhead)
- Prefer --instance for repeated interactions with the same app (shorter commands)
- Prefer --key over --text for matching elements (keys are stable, text may change)
- --identifier (Semantics identifier) is an equally stable alternative to --key
  when a widget has no ValueKey but does set an accessibility identifier
- --ancestor-keys scopes a match to one subtree when the same key repeats across
  identical subtrees; repeat it (outermost first) when the wrapper key itself
  repeats. Every key must exist or the command fails
- Run `get-interactive-elements` first to discover what's on screen before interacting;
  add --ancestor-keys to list just one subtree on busy screens
- Instance names allow any characters except "/", "\\", or control characters (e.g. device IDs like 192.168.1.1:5555)
- Flutter commands are stateless — each opens a fresh connection; pass the same --session (or -i) to keep one report
- native-* commands share a session started by native-connect; run native-disconnect at the end
''';
