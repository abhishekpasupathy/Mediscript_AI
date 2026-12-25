import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private var pendingExport: (directory: URL, result: FlutterResult)?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "mediscript/report_export",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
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
      self.exportReport(bytes.data, filename: filename, result: result)
    }
  }

  private func exportReport(_ data: Data, filename: String, result: @escaping FlutterResult) {
    let presenter = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }?.rootViewController
    guard pendingExport == nil, let presenter, presenter.presentedViewController == nil else {
      result(FlutterError(code: "export_unavailable", message: "Cannot open the PDF picker.", details: nil))
      return
    }

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = directory.appendingPathComponent(URL(fileURLWithPath: filename).lastPathComponent)
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
      try data.write(to: file, options: .atomic)
    } catch {
      try? FileManager.default.removeItem(at: directory)
      result(FlutterError(code: "save_failed", message: "Could not prepare the PDF.", details: nil))
      return
    }

    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    } else {
      picker = UIDocumentPickerViewController(url: file, in: .exportToService)
    }
    pendingExport = (directory, result)
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finishReportExport(saved: !urls.isEmpty)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishReportExport(saved: false)
  }

  private func finishReportExport(saved: Bool) {
    guard let export = pendingExport else { return }
    pendingExport = nil
    try? FileManager.default.removeItem(at: export.directory)
    export.result(saved)
  }
}
