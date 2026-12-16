import Flutter
import UIKit
import Network

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let videoNotes = VideoNoteEncoder()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    videoNotes.register(messenger)
    FlutterEventChannel(name: "vibic/wifi", binaryMessenger: messenger)
      .setStreamHandler(PhotoNetworkMonitor())
    FlutterMethodChannel(name: "vibic/media", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "freeBytes" else {
          result(FlutterMethodNotImplemented)
          return
        }
        DispatchQueue.global(qos: .utility).async {
          let path = FileManager.default.temporaryDirectory.path
          let values = try? FileManager.default.attributesOfFileSystem(forPath: path)
          let available = (values?[.systemFreeSize] as? NSNumber)?.int64Value
          DispatchQueue.main.async { result(available) }
        }
      }
  }
}

private final class PhotoNetworkMonitor: NSObject, FlutterStreamHandler {
  private var monitor: NWPathMonitor?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    monitor?.cancel()
    let source = NWPathMonitor()
    monitor = source
    source.pathUpdateHandler = { [weak self, weak source] path in
      guard let source = source, self?.monitor === source else { return }
      events(path.status == .satisfied && path.usesInterfaceType(.wifi)
        && !path.usesInterfaceType(.cellular) && !path.isConstrained)
    }
    source.start(queue: .main)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    monitor?.cancel()
    monitor = nil
    return nil
  }

  deinit { monitor?.cancel() }
}
