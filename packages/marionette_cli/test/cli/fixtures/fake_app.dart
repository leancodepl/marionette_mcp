// A Dart program standing in for a Flutter app with session reports
// enabled (off with --no-reports): it registers only the extensions
// `get-logs` and `enter-text` need and prints its VM service URI.
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

Future<void> main(List<String> args) async {
  registerExtension(
    'ext.flutter.marionette.getLogs',
    (_, __) async => ServiceExtensionResponse.result(
      jsonEncode({'logs': <String>[], 'count': 0}),
    ),
  );
  registerExtension(
    'ext.flutter.marionette.getConfiguration',
    (_, __) async => ServiceExtensionResponse.result(
      jsonEncode({'enableSessionReports': !args.contains('--no-reports')}),
    ),
  );
  // Fails the way the binding reports an uncaught exception, as JSON, with
  // an exception message that quotes the typed text.
  registerExtension(
    'ext.flutter.marionette.enterText',
    (method, params) async => ServiceExtensionResponse.error(
      ServiceExtensionResponse.extensionError,
      jsonEncode({
        'exception': 'FormatException: Could not type "${params['input']}"',
        'stack': StackTrace.current.toString(),
        'method': method,
      }),
    ),
  );
  final info = await Service.getInfo();
  stdout.writeln(info.serverUri);
  await stdin.drain<void>();
}
