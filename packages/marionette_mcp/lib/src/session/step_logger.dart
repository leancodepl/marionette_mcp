import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart' as logging;
import 'package:marionette_mcp/src/session/session.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:stack_trace/stack_trace.dart';

/// Field names that hint at a sensitive value (a password, PIN, token,
/// etc.) — matched against `enter_text`'s selector (key/identifier) to
/// decide how hard to redact the entered value in steps.md.
final _sensitiveSelectorPattern = RegExp(
  r'pass|pin|token|secret|cvv',
  caseSensitive: false,
);

/// What `disconnect` and `native_disconnect` tell the agent after the
/// session path: the agent writes report.md, so only it can keep the typed
/// values steps.md redacts out of the report.
const reportNudge =
    'Write report.md now. Never quote typed text (passwords, test data) in it.';

const _maxOutcomeLength = 200;

/// A longer budget for an error outcome that carries a summarized stack
/// trace (see [describeStepError]) — a bare message fits the normal budget
/// comfortably, but a message plus a few compact frames often doesn't.
const _maxErrorOutcomeLength = 500;

/// Stack frames kept when an error carries a structured exception/stack
/// (see [describeStepError]) — enough to usually show where the failure
/// actually happened, without pasting the whole trace.
const _maxStackFrames = 4;

/// Arg names shown in a step's selector summary. Deliberately excludes
/// free-text payload fields (e.g. `enter_text`'s `input`) — steps.md
/// records what was acted on, not the payload.
const _selectorArgKeys = ['key', 'identifier', 'text', 'type', 'uri', 'x', 'y'];

/// Extra arg names shown for the native lane's tools (`native_*`) and CLI
/// commands (`native-*`), which select elements by these fields and name
/// what they act on with them (`direction`, `action`, `state`, `platform`).
/// `within` (a container selector) is summarized separately, and the typed
/// text of `native_enter_text` is left out like other payloads.
const _nativeSelectorArgKeys = [
  'label',
  'textContains',
  'id',
  'index',
  'startX',
  'startY',
  'endX',
  'endY',
  'direction',
  'action',
  'state',
  'platform',
];

/// Tools whose successful result is a short, synthesized confirmation
/// message (e.g. "Successfully tapped"), never a dump of application data —
/// safe to echo verbatim (truncated) in steps.md. Everything else —
/// data-listing tools (`get_interactive_elements`, `get_logs`,
/// `call_custom_extension`, `list_custom_extensions`) and any
/// dynamically-promoted custom extension tool, whose result may carry
/// arbitrary app data — gets a generic outcome on success instead, so
/// steps.md never ends up persisting a payload. Error messages are shown
/// regardless of the tool (see [describeStepOutcome]): they're diagnostic
/// context the report contract explicitly wants, not a payload.
const _shortConfirmationTools = {
  'connect',
  'disconnect',
  'tap',
  'secondary_tap',
  'double_tap',
  'long_press',
  'swipe',
  'pinch_zoom',
  'scroll_to',
  'press_back_button',
  'enter_text',
  'press_key',
  'set_device_config',
  'hot_reload',
  'hot_restart',
  'take_screenshots',
  'native_connect',
  'native_disconnect',
  'native_tap',
  'native_swipe',
  'native_scroll',
  'native_enter_text',
  'native_press_key',
  'native_hide_keyboard',
  'native_notifications',
  'native_take_screenshot',
};

/// Tools whose success message is one status line followed by session
/// bookkeeping aimed at the agent — `connect`'s and `native_connect`'s
/// "Opened session: <path>", `disconnect`'s and `native_disconnect`'s
/// "Session: <path>" and its report nudge. That tail is
/// redundant inside the very session it points at (and, being an absolute
/// path, mostly lost to truncation), so only the first line is logged.
const _firstLineOnlyTools = {
  'connect',
  'disconnect',
  'native_connect',
  'native_disconnect',
};

/// Appends one line per tool call to the active session's steps.md: tool,
/// selector, outcome. No payloads. No-ops when there is no active session
/// (nothing connected yet).
class StepLogger {
  final _logger = logging.Logger('StepLogger');

  /// The session tool calls are currently logged into. Set by `connect` on
  /// success; cleared both at the very start of every `connect` attempt and
  /// once `disconnect`'s own step has been logged (see `VmServiceContext`),
  /// so neither a stray call made while disconnected nor one that slips in
  /// during a reconnect attempt — successful or not — can silently append
  /// to a session whose report may already be written.
  Session? session;

  /// Set while [session] is one `native_connect` opened and no Flutter
  /// `connect` has joined: the slug of its title, null when untitled. A
  /// Flutter `connect` with the same title joins it; `native_disconnect`
  /// ends it.
  ({String? slug})? nativeSession;

  void logStep(
    String toolName,
    Map<String, dynamic> args,
    CallToolResult result,
  ) {
    final activeSession = session;
    if (activeSession == null) return;

    final selector = describeStepSelector(toolName, args);
    final outcome = describeStepOutcome(
      toolName,
      result,
      activeSession,
      typedText: typedTextOf(toolName, args),
    );
    final line = formatStepLine(toolName, selector, outcome);

    // steps.md is best-effort bookkeeping, not the tool call itself — a
    // failed write here (a full disk, a since-removed session directory)
    // must never turn an already-completed action into a reported error.
    // Still worth a warning, though, so a persistent problem doesn't go
    // completely unnoticed.
    try {
      activeSession.stepsFile
          .writeAsStringSync('$line\n', mode: FileMode.append);
    } on FileSystemException catch (err) {
      _logger.warning('Failed to write steps.md', err);
    }
  }
}

/// The text [toolName] typed: `enter_text`'s `input` or
/// `native_enter_text`'s `text`, also under their CLI command names. Null
/// for every other tool.
String? typedTextOf(String toolName, Map<String, dynamic> args) =>
    switch (toolName.replaceAll('-', '_')) {
      'enter_text' => args['input'],
      'native_enter_text' => args['text'],
      _ => null,
    } as String?;

/// The outcome part of a step line for [result] of [toolName]. Shared
/// between [StepLogger] (MCP tool calls) and the CLI's native commands,
/// whose names (`native-tap`) are the tool names in kebab case.
///
/// [typedText] (see [typedTextOf]) is replaced by `[redacted]` wherever the
/// result quotes it.
String describeStepOutcome(
  String toolName,
  CallToolResult result,
  Session session, {
  String? typedText,
}) {
  if (result.isError) {
    return describeStepError(_firstNonEmptyText(result), typedText: typedText);
  }

  final tool = toolName.replaceAll('-', '_');
  if (_shortConfirmationTools.contains(tool)) {
    var text = _redactTypedText(_firstNonEmptyText(result), typedText);
    if (_firstLineOnlyTools.contains(tool)) {
      text = text.split('\n').first;
    }
    text = _relativizeSessionPaths(text, session);
    if (text.isNotEmpty) return _truncateText(_oneLine(_redactUrisIn(text)));
  }

  final imageCount = result.content.whereType<ImageContent>().length;
  return imageCount > 0 ? '$imageCount screenshot(s) captured' : 'ok';
}

/// [text] with every occurrence of [typedText] replaced, before any
/// truncation could cut a quoted value in half. Also replaces the value as
/// a JSON string body, escaped once or twice, which is how an error passed
/// on as JSON (the VM service extension error shape, see
/// [describeStepError]) quotes a value with a quote, backslash or line
/// break.
String _redactTypedText(String text, String? typedText) {
  if (typedText == null || typedText.isEmpty) return text;
  final escaped = _jsonStringBody(typedText);
  for (final form in {_jsonStringBody(escaped), escaped, typedText}) {
    text = text.replaceAll(form, '[redacted]');
  }
  return text;
}

String _jsonStringBody(String value) {
  final encoded = jsonEncode(value);
  return encoded.substring(1, encoded.length - 1);
}

String _firstNonEmptyText(CallToolResult result) => result.content
    .whereType<TextContent>()
    .map((c) => c.text)
    .firstWhere((t) => t.isNotEmpty, orElse: () => '');

/// Builds an error outcome (prefixed `error: `) from raw error text — either
/// an MCP tool result's own message or a CLI command's caught exception's
/// `toString()`. Both transports can surface the same
/// `VmServiceExtensionException`-shaped text
/// (`"Extension X failed\nError: {"exception": "...", "stack": "...", "method": "..."}"`
/// — see `VmServiceExtensionException.toString()` and
/// `registerInternalMarionetteExtension`'s catch-all in
/// `marionette_flutter`), so both get the same treatment: the exception
/// message plus a few compact stack frames when that shape is present,
/// instead of blindly truncating raw JSON apart mid-structure and losing the
/// message entirely on a long selector. A deliberate, expected error (e.g.
/// "no log collector configured") isn't JSON-wrapped and falls back to the
/// plain, redacted, truncated message.
///
/// [typedText] (see [typedTextOf]) is replaced by `[redacted]` wherever
/// [text] quotes it.
String describeStepError(String text, {String? typedText}) {
  text = _redactTypedText(text, typedText);
  if (text.isEmpty) return 'error: failed';

  final exceptionData = _tryParseExceptionJson(text);
  if (exceptionData != null) {
    final exception =
        _oneLine(_redactUrisIn(exceptionData['exception'] as String));
    final frames = _summarizeStackTrace(exceptionData['stack'] as String);
    final body = frames.isEmpty ? exception : '$exception [$frames]';
    return 'error: ${_truncateText(body, _maxErrorOutcomeLength)}';
  }

  return 'error: ${_truncateText(_oneLine(_redactUrisIn(text)))}';
}

/// Looks for the `Error: {...}` suffix `VmServiceExtensionException` appends
/// (see [describeStepError]) and parses it as JSON. Returns null for any
/// text that isn't in exactly this shape — a deliberate error message, a
/// locally-thrown exception's plain `toString()`, or anything else — rather
/// than guessing.
Map<String, dynamic>? _tryParseExceptionJson(String text) {
  const marker = 'Error: ';
  final index = text.indexOf('$marker{');
  if (index == -1) return null;
  try {
    final decoded = jsonDecode(text.substring(index + marker.length));
    if (decoded is! Map<String, dynamic>) return null;
    return decoded['exception'] is String && decoded['stack'] is String
        ? decoded
        : null;
  } on FormatException {
    return null;
  }
}

/// The first [_maxStackFrames] frames of [stackTrace] after [Trace.terse]
/// folds together consecutive Dart-core/SDK frames — so `dart:async`/
/// `dart:developer-patch` zone plumbing collapses to at most one frame (and
/// is dropped entirely if it's trailing, i.e. outermost) instead of eating
/// the whole budget on frames that don't point at application code. Falls
/// back to the raw text, one-lined, if it doesn't parse as a Dart stack
/// trace at all (defensive — the text always comes from a real
/// `StackTrace.toString()` on the app side, but a parse failure here
/// shouldn't break error logging).
String _summarizeStackTrace(String stackTrace) {
  final Trace trace;
  try {
    trace = Trace.parse(stackTrace).terse;
  } on FormatException {
    return _truncateText(_oneLine(stackTrace), _maxErrorOutcomeLength);
  }
  return trace.frames.take(_maxStackFrames).map(_formatFrame).join(' › ');
}

/// `member (path:line)` — `path` package-relative (falling back to
/// [Frame.library]'s pretty-printed form for anything else, e.g. a lone,
/// unfolded `dart:` frame), column dropped. More compact than
/// [Frame.location] (which keeps the full `package:` scheme and the
/// column), which matters against [_maxErrorOutcomeLength].
String _formatFrame(Frame frame) {
  final path = frame.uri.scheme == 'package' ? frame.uri.path : frame.library;
  return frame.line == null
      ? '${frame.member} ($path)'
      : '${frame.member} ($path:${frame.line})';
}

/// Rewrites absolute paths inside [session]'s directory as paths relative
/// to it — e.g. `take_screenshots`' saved paths become `screenshots/01.png`,
/// which is also how a report living next to steps.md cites them.
String _relativizeSessionPaths(String text, Session session) =>
    text.replaceAll('${session.directory.path}${Platform.pathSeparator}', '');

String _truncateText(String text, [int maxLength = _maxOutcomeLength]) =>
    text.length <= maxLength ? text : '${text.substring(0, maxLength)}…';

/// Collapses whitespace (including newlines) into single spaces and trims
/// the ends — keeps a value that might itself span multiple lines (a
/// multiline `text` selector, a multi-line tool message) from breaking
/// steps.md's one-physical-line-per-call format.
String _oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Matches a `ws(s)://`/`http(s)://` URI so one can be found and redacted
/// wherever it appears in free-form text — not just in the `uri` selector
/// field. `connect`'s own success/error text embeds the full uri a second
/// time (`"Successfully connected to app at $uri..."`, and a thrown
/// connection error's message commonly does too), so redacting only the
/// selector still left that same credential reaching steps.md through the
/// outcome.
final _uriPattern = RegExp(r'(?:wss?|https?)://\S+');

/// A VM service (or DevTools) URI stripped to `scheme://host:port`.
/// Flutter's VM service URIs commonly embed an auth token as a path segment
/// (`ws://127.0.0.1:PORT/TOKEN=/ws`) — logging one verbatim would persist a
/// live credential to steps.md.
String _redactUri(String raw) {
  final parsed = Uri.tryParse(raw);
  if (parsed == null || parsed.host.isEmpty) return '[uri]';
  return '${parsed.scheme}://${parsed.host}:${parsed.port}';
}

/// Redacts (see [_redactUri]) every URI found anywhere within [text].
String _redactUrisIn(String text) =>
    text.replaceAllMapped(_uriPattern, (m) => _redactUri(m[0]!));

/// Builds the selector portion of a step line from [args] — the small set
/// of curated fields (key, identifier, text, etc.) that describe what a call
/// acted on, deliberately excluding free-text payload fields. Shared between
/// [StepLogger] (MCP tool calls) and the CLI (command invocations), which
/// use the same field names.
String describeStepSelector(String toolName, Map<String, dynamic> args) {
  final tool = toolName.replaceAll('-', '_');
  final isNative = tool.startsWith('native_');
  // native_enter_text's `text` is what gets typed, not a selector.
  final isNativeEnterText = tool == 'native_enter_text';
  final parts = <String>[
    for (final key in [
      ..._selectorArgKeys,
      if (isNative) ..._nativeSelectorArgKeys,
    ])
      if (args[key] != null && !(isNativeEnterText && key == 'text'))
        key == 'uri'
            ? 'uri=${_redactUri(args[key].toString())}'
            : '$key=${_oneLine(args[key].toString())}',
  ];
  // The MCP field is `ancestor_keys`, the CLI option `--ancestor-keys`. The
  // keys are joined with `>` rather than written as a Dart list, whose
  // `[a, b]` form would put a space inside a single part of the line.
  final ancestorKeys = args['ancestor_keys'] ?? args['ancestor-keys'];
  if (ancestorKeys is List && ancestorKeys.isNotEmpty) {
    parts.add('ancestor_keys=${_oneLine(ancestorKeys.join('>'))}');
  }
  // Only present when the caller overrode the app's default, so the log shows
  // whether a listing was the full payload or the compact one.
  if (args['compaction'] case final String compaction) {
    parts.add('compaction=${_oneLine(compaction)}');
  }
  if (args['focused_element'] == true) parts.add('focused_element=true');
  if (args['coordinates'] case final Map<String, dynamic> coordinates) {
    parts.add('x=${coordinates['x']} y=${coordinates['y']}');
  }
  // Matches both the MCP tool name (enter_text) and the CLI command name
  // (enter-text).
  if (tool == 'enter_text') {
    parts.add(_describeEnterTextInput(args));
  }
  // native_scroll's container, e.g. `within=id:list`.
  if (args['within'] case final Map<String, dynamic> within when isNative) {
    final fields = [
      for (final MapEntry(:key, :value) in within.entries)
        if (value != null) '$key:${_oneLine(value.toString())}',
    ];
    if (fields.isNotEmpty) parts.add('within=${fields.join(',')}');
  }
  if (isNativeEnterText) {
    parts.add(_describeEnterTextInput({
      'key': args['label'] ?? args['id'] ?? args['textContains'],
      'input': args['text'],
    }));
  }
  return parts.join(' ');
}

/// `enter_text`'s value is never written in full: only its length, or — when
/// the selector looks like a sensitive field (password, PIN, token, secret,
/// CVV) — not even that.
String _describeEnterTextInput(Map<String, dynamic> args) {
  final selectorValue = (args['key'] ?? args['identifier'] ?? '').toString();
  if (_sensitiveSelectorPattern.hasMatch(selectorValue)) {
    return 'input=[redacted]';
  }
  final input = args['input'] as String? ?? '';
  return 'input_len=${input.length}';
}

/// Formats one steps.md line: a timestamp, the tool/command name, its
/// selector (if any), and the outcome.
String formatStepLine(String toolName, String selector, String outcome) {
  final time = _formatTime(DateTime.now());
  return selector.isEmpty
      ? '- [$time] $toolName -> $outcome'
      : '- [$time] $toolName $selector -> $outcome';
}

String _formatTime(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

/// Wraps [callback] so every call is recorded as one line in the active
/// session's steps.md via [stepLogger] before the result is returned to the
/// client — including a call [callback] itself throws out of (an
/// unexpected, un-caught error rather than the usual `isError: true`
/// result), so the report contract's `Tested:` line — rendered from
/// steps.md, not the agent's own claim — never silently undercounts an
/// attempt just because it failed in an unanticipated way.
ToolFunction withStepLogging(
  StepLogger stepLogger,
  String name,
  ToolFunction callback,
) {
  return (args, extra) async {
    try {
      final result = await callback(args, extra);
      stepLogger.logStep(name, args, result);
      return result;
    } catch (err) {
      stepLogger.logStep(
        name,
        args,
        CallToolResult(
          isError: true,
          content: [TextContent(text: 'error: $err')],
        ),
      );
      rethrow;
    }
  };
}

/// A drop-in [McpServer] substitute whose `registerTool` logs every call to
/// the active session's steps.md (see [withStepLogging]) before delegating
/// to the real server.
///
/// Passed to every `register*Tools` function in place of the raw server so
/// step logging happens uniformly, without each tool file having to call
/// back into a logger itself. `connect`/`disconnect` are the exception —
/// registered on the raw server so `disconnect` can clear [StepLogger.session]
/// immediately after its own step is logged (see [vm_service_context.dart]).
class LoggedMcpServer {
  LoggedMcpServer(this._server, this.stepLogger);

  final McpServer _server;

  /// Exposed so a tool that needs the active session directly (currently
  /// only `take_screenshots`, to save files into it) can reach it.
  final StepLogger stepLogger;

  RegisteredTool registerTool(
    String name, {
    String? title,
    String? description,
    ToolInputSchema? inputSchema,
    ToolOutputSchema? outputSchema,
    ToolAnnotations? annotations,
    Map<String, dynamic>? meta,
    required ToolFunction callback,
  }) {
    return _server.registerTool(
      name,
      title: title,
      description: description,
      inputSchema: inputSchema,
      outputSchema: outputSchema,
      annotations: annotations,
      meta: meta,
      callback: withStepLogging(stepLogger, name, callback),
    );
  }
}
