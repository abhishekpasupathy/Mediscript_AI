import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let channel = FlutterMethodChannel(
      name: "mediscript/report_export", binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "save" else { result(FlutterMethodNotImplemented); return }
      guard let self, let args = call.arguments as? [String: Any],
        let bytes = args["bytes"] as? FlutterStandardTypedData,
        let filename = args["filename"] as? String
      else {
        result(FlutterError(code: "export_unavailable", message: "Cannot start PDF export.", details: nil))
        return
      }
      let panel = NSSavePanel()
      panel.nameFieldStringValue = filename
      panel.allowedFileTypes = ["pdf"]
      panel.beginSheetModal(for: self) { response in
        guard response == .OK, let url = panel.url else { result(false); return }
        do {
          try bytes.data.write(to: url, options: .atomic)
          result(true)
        } catch {
          result(FlutterError(code: "save_failed", message: "Could not write the PDF.", details: nil))
        }
      }
    }

    super.awakeFromNib()
  }
}
