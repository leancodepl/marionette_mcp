import 'package:logging/logging.dart' as logging;
import 'package:marionette_mcp/src/formatting.dart';
import 'package:marionette_mcp/src/mcp/tools/tool_runner.dart';
import 'package:marionette_mcp/src/session/screenshot_service.dart';
import 'package:marionette_mcp/src/session/session.dart';
import 'package:marionette_mcp/src/vm_service/ui_support_library.dart';
import 'package:marionette_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

import 'base_tool.dart';

/// How `connect` takes the UI libraries a source preflight confirmed, for
/// the UI integration status.
const uiSupportScopeHint =
    'call connect again with them in required_ui_libraries';

/// MCP tool `get_interactive_elements`.
///
/// [nativeElements] names the tool that reads a covered screen; null when the
/// native lane is off. [requiredUiLibraries] gives the scope `connect` took
/// from a source preflight; the listing warns when the app lacks one of its
/// integrations.
class GetInteractiveElementsTool extends BaseTool {
  GetInteractiveElementsTool(
    this.connector,
    this.logger, {
    required this.nativeElements,
    required this.requiredUiLibraries,
  });

  final VmServiceConnector connector;
  final logging.Logger logger;
  final String? nativeElements;
  final Set<UiSupportLibrary>? Function() requiredUiLibraries;

  @override
  String get name => 'get_interactive_elements';

  @override
  String get description =>
      'Returns a list of all interactive elements currently visible in the Flutter app UI tree, one line per element. Each element includes its type, text content (if any), key (if any), and other identifying properties. This is useful for understanding what can be interacted with in the app. Inside a value a line break prints as \\n, a carriage return as \\r and a backslash as \\\\: unescape them before you pass a copied value back as a selector. A control such as a button or list tile reports the labels of its children as its text. When that text joins several labels (usually printed with \\n between them), comes from a Semantics label, or includes the content of a WidgetSpan ("Hi Bob" from Text.rich with WidgetSpan(child: Text("Bob"))), it is for discovery only and the text matcher does not match it: select the element by key, identifier, the text of one visible Text widget, or coordinates. Style, decoration and colour blobs are never reported. Set compaction to "compact" (the default for most apps) to also drop icon-font glyphs, properties at their default value (enabled: true, obscureText: false; a missing enabled does not prove the control is enabled, because some widgets never report it) and rendering details no interaction tool reads (textAlign, softWrap, overflow, font metrics, …), report visible only when an element is not visible, round bounds to whole logical pixels, and drop a Text element\'s duplicated data field — much more token-efficient for agent loops. Set compaction to "none" to force the full payload. Omit compaction to use the app\'s MarionetteConfiguration.compaction default. On Android and iOS, when the app is not in front (a system dialog, the notification shade, a biometric prompt, a browser or a native screen covers it) the result starts with a warning: the listed widgets may not be reachable${nativeElements == null ? '' : ' — use $nativeElements'}. Requires an active connection established via connect.';

  @override
  ToolAnnotations get annotations => const ToolAnnotations(
        title: 'Get Interactive Elements',
        readOnlyHint: true,
        idempotentHint: true,
      );

  @override
  ToolOutputSchema get outputSchema => ToolOutputSchema(
        properties: {
          'elements': JsonSchema.array(
            items: JsonSchema.object(
              properties: {},
              additionalProperties: true,
            ),
          ),
          'count': JsonSchema.integer(),
          'warnings': JsonSchema.array(
            items: JsonSchema.string(),
            description: 'Covered-app and UI integration warnings.',
          ),
        },
        required: ['elements', 'count'],
      );

  @override
  ToolInputSchema get inputSchema => ToolInputSchema(
        properties: {
          'ancestor_keys': JsonSchema.array(
            items: JsonSchema.string(),
            description: _ancestorKeysDescription,
          ),
          'compaction': JsonSchema.string(
            description:
                'How much to reduce the payload. "compact" drops icon-font glyphs, properties at their default value, rendering details, font metrics, a Text element\'s duplicated data, rounds bounds to whole logical pixels, and reports visible only when false. "none" forces the full payload. Omit to use the app\'s MarionetteConfiguration.compaction default.',
            enumValues: supportedCompactionModes.toList(),
          ),
        },
      );

  @override
  Future<CallToolResult> execute(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) async {
    final compaction = args['compaction'] as String?;
    if (invalidCompactionError(compaction) case final error?) {
      return CallToolResult(isError: true, content: [TextContent(text: error)]);
    }

    logger.info('Getting interactive elements (compaction: $compaction)');
    return runTool(logger, 'get interactive elements', () async {
      final response = await connector.getInteractiveElements(
        ancestorKeys:
            (args['ancestor_keys'] as List<dynamic>?)?.cast<String>() ??
                const [],
        compaction: compaction,
      );
      final elements = response['elements'] as List<dynamic>;

      final warnings = [
        if (coveredAppWarning(response, nativeElements: nativeElements)
            case final warning?)
          warning,
        if (await _uiSupportWarning(requiredUiLibraries()) case final warning?)
          warning,
      ];
      final buffer = StringBuffer();
      for (final warning in warnings) {
        buffer.writeln('$warning\n');
      }
      buffer.writeln('Found ${elements.length} interactive element(s):\n');

      for (final element in elements) {
        buffer.writeln(formatElement(element as Map<String, dynamic>));
      }

      return CallToolResult(
        content: [TextContent(text: buffer.toString())],
        structuredContent: {
          'elements': elements,
          'count': elements.length,
          if (warnings.isNotEmpty) 'warnings': warnings,
        },
      );
    });
  }
}

/// The listing's warning about the app's UI integrations against
/// [requiredUiLibraries]. Null without a confirmed scope, which `connect`
/// already reported on, and when the scope is covered.
extension on GetInteractiveElementsTool {
  Future<String?> _uiSupportWarning(
    Set<UiSupportLibrary>? requiredUiLibraries,
  ) async {
    if (requiredUiLibraries == null) return null;
    try {
      final report = await connector.inspectUiSupport(
        requiredLibraries: requiredUiLibraries,
      );
      return uiSupportWarning(report, scopeHint: uiSupportScopeHint);
    } catch (err) {
      logger.warning('Failed to check UI integrations', err);
      return 'Warning: could not check UI integrations: $err';
    }
  }
}

/// MCP tool `get_logs`.
class GetLogsTool extends BaseTool {
  GetLogsTool(this.connector, this.logger);

  final VmServiceConnector connector;
  final logging.Logger logger;

  @override
  String get name => 'get_logs';

  @override
  String get description =>
      'Retrieves all application logs collected from the Flutter app since app start or since the last hot reload. This includes debug messages, errors, and other log output from the running app. Requires an active connection established via connect.';

  @override
  ToolAnnotations get annotations =>
      const ToolAnnotations(title: 'Get Application Logs', readOnlyHint: true);

  @override
  ToolOutputSchema get outputSchema => ToolOutputSchema(
        properties: {
          'logs': JsonSchema.array(items: JsonSchema.string()),
          'count': JsonSchema.integer(),
        },
        required: ['logs', 'count'],
      );

  @override
  ToolInputSchema get inputSchema => const ToolInputSchema(properties: {});

  @override
  Future<CallToolResult> execute(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) async {
    logger.info('Getting application logs');

    try {
      final response = await connector.getLogs();
      final logs = response['logs'] as List;
      final count = response['count'] as int;

      if (count == 0) {
        return CallToolResult(
          content: [const TextContent(text: 'No logs collected')],
          structuredContent: {'logs': logs, 'count': count},
        );
      }

      final buffer = StringBuffer()
        ..writeln('Collected $count log entr${count == 1 ? 'y' : 'ies'}:\n');

      for (final log in logs) {
        buffer.writeln(log);
      }

      return CallToolResult(
        content: [TextContent(text: buffer.toString())],
        structuredContent: {'logs': logs, 'count': count},
      );
    } on VmServiceExtensionException catch (err) {
      // Surface the VM service's own error message verbatim — it carries
      // setup instructions for enabling log collection.
      logger.warning('Failed to get logs', err);
      return CallToolResult(
        isError: true,
        content: [TextContent(text: err.error ?? err.message)],
      );
    } catch (err) {
      logger.warning('Failed to get logs', err);
      return CallToolResult(
        isError: true,
        content: [TextContent(text: err.toString())],
      );
    }
  }
}

/// MCP tool `take_screenshots`.
class TakeScreenshotsTool extends BaseTool {
  TakeScreenshotsTool(this.screenshotService, this.logger, this.currentSession);

  final ScreenshotService screenshotService;
  final logging.Logger logger;
  final Session? Function() currentSession;

  @override
  String get name => 'take_screenshots';

  @override
  String get description =>
      'Takes screenshots of all views in the Flutter app. By default returns base64-encoded PNG images inline, which can be decoded and saved. Set inline: false to instead save the screenshots straight into the active session directory (only available when the app enables session reports) and get back their paths — evidence you plan to cite in a report but don\'t need to look at right now, since each inline screenshot costs real visual tokens. Requires an active connection established via connect.';

  @override
  ToolAnnotations get annotations =>
      const ToolAnnotations(title: 'Take Screenshots', readOnlyHint: true);

  @override
  ToolOutputSchema get outputSchema => ToolOutputSchema(
        properties: {
          'count': JsonSchema.integer(),
          'inline': JsonSchema.boolean(),
          'paths': JsonSchema.array(items: JsonSchema.string()),
        },
        required: ['count', 'inline'],
      );

  @override
  ToolInputSchema get inputSchema => ToolInputSchema(
        properties: {
          'inline': JsonSchema.boolean(
            description:
                'If false, saves the screenshots into the session directory '
                'and returns their paths instead of the image data. '
                'Defaults to true.',
          ),
        },
      );

  @override
  Future<CallToolResult> execute(
    Map<String, dynamic> args,
    RequestHandlerExtra extra,
  ) async {
    logger.info('Taking screenshots');
    return runTool(logger, 'take screenshots', () async {
      try {
        final capture = await screenshotService.capture(
          inline: args['inline'] != false,
          session: currentSession(),
        );
        return _screenshotResult(capture);
      } on ScreenshotSessionRequired {
        return CallToolResult(
          isError: true,
          content: [
            const TextContent(
              text: 'inline: false requires an active session, which is '
                  'only created once connect succeeds and only when the app '
                  'enables session reports '
                  '(MarionetteConfiguration.enableSessionReports).',
            ),
          ],
        );
      }
    });
  }
}

CallToolResult _screenshotResult(ScreenshotCapture capture) {
  if (capture.count == 0) {
    return CallToolResult(
      content: [const TextContent(text: 'No screenshots captured')],
      structuredContent: {'count': 0, 'inline': capture.inline},
    );
  }

  if (capture.inline) {
    return CallToolResult(
      structuredContent: {'count': capture.count, 'inline': true},
      content: capture.images
          .map((image) => ImageContent(data: image, mimeType: 'image/png'))
          .toList(),
    );
  }

  return CallToolResult(
    structuredContent: {
      'count': capture.count,
      'inline': false,
      'paths': capture.paths,
    },
    content: [
      TextContent(
        text:
            'Saved ${capture.count} screenshot(s):\n${capture.paths.join('\n')}',
      ),
    ],
  );
}

/// `ancestor_keys` as worded for `get_interactive_elements`, which lists a
/// subtree rather than matching one element inside it.
///
/// Kept separate from the matcher tools' `ancestorKeysDescription` because
/// the field means something else here: the scope alone is the whole request,
/// and it lists that subtree instead of limiting where one element is
/// searched for.
const _ancestorKeysDescription =
    'Optional wrapper keys (ValueKey<String>), outermost first; each is '
    'looked up inside the previous one. Lists only that subtree. Fails if a '
    'key has no element.';
