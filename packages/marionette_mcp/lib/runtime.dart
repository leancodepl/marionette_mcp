/// App connection APIs for embedding the Marionette MCP server.
library;

export 'src/vm_service/ui_support_library.dart' show UiSupportLibrary;
export 'src/vm_service/ui_support_report.dart' show UiSupportReport;
export 'src/vm_service/ui_support_state.dart' show UiSupportState;
export 'src/vm_service/vm_service_connector.dart'
    show NotConnectedException, VmServiceConnector, VmServiceExtensionException;
