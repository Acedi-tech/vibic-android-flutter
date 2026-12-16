import Flutter
import UIKit
import AVFoundation
import CoreImage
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
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "VibicPreview") else { return }
    let channel = FlutterMethodChannel(name: "vibic/ios-preview", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "chatVideoPoster":
        guard let path = call.arguments as? String,
              let source = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path),
              source.isFileURL || source.scheme == "https" else {
          result(nil)
          return
        }
        DispatchQueue.global(qos: .utility).async {
          let image = ChatVideoExport.poster(AVURLAsset(url: source))
          DispatchQueue.main.async { result(image) }
        }
      case "prepareChatVideo":
        ChatVideoExport.prepare(call.arguments, result: result)
      case "copyPNG":
        guard let bytes = call.arguments as? FlutterStandardTypedData,
              let image = UIImage(data: bytes.data) else {
          result(FlutterError(code: "png", message: nil, details: nil))
          return
        }
        UIPasteboard.general.image = image
        result(nil)
      case "scan":
        guard let path = call.arguments as? String else { result(nil); return }
        DispatchQueue.global(qos: .userInitiated).async {
          var value: String?
          if let image = CIImage(contentsOf: URL(fileURLWithPath: path)),
             let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                       options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
            value = (detector.features(in: image).first as? CIQRCodeFeature)?.messageString
          }
          let scanned = value
          DispatchQueue.main.async { result(scanned) }
        }
      case "sampleVoice":
        let text = call.arguments as? String ?? ""
        let sample = VoiceSample()
        sample.make(text: text, result: result)
      case "openSampleLink":
        guard let url = call.arguments as? String,
              ["https://yandex.ru/maps", "https://ostrovok.ru"].contains(url),
              let target = URL(string: url) else { result(false); return }
        UIApplication.shared.open(target, options: [:]) { result($0) }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
}

// Render the two example voice messages locally, without microphone access.
private final class VoiceSample {
  private let synth = AVSpeechSynthesizer()
  private var file: AVAudioFile?
  private var done = false

  func make(text: String, result: @escaping FlutterResult) {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
    let speech = AVSpeechUtterance(string: text)
    speech.voice = AVSpeechSynthesisVoice(language: "ru-RU")
    synth.write(speech) { [self] buffer in
      guard !done else { return }
      do {
        guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
          done = true
          let success = file != nil
          file = nil
          DispatchQueue.main.async { result(success ? url.path : nil) }
          return
        }
        if file == nil {
          file = try AVAudioFile(forWriting: url, settings: pcm.format.settings)
        }
        try file?.write(from: pcm)
      } catch {
        done = true
        file = nil
        DispatchQueue.main.async { result(nil) }
      }
    }
  }
}

// Re-encode captures as a portrait-correct MP4. A note uses the same centered
// square shown inside the circular viewfinder. Exporting the source asset keeps
// its audio track. The server receives the dimensions of the exported file.
private enum ChatVideoExport {
  static func poster(_ asset: AVAsset) -> FlutterStandardTypedData? {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 560, height: 560)
    // Skip the brief dark frame while the camera adjusts exposure.
    for time in [CMTime(seconds: 0.18, preferredTimescale: 600), .zero] {
      if let frame = try? generator.copyCGImage(at: time, actualTime: nil),
         let data = UIImage(cgImage: frame).jpegData(compressionQuality: 0.78) {
        return FlutterStandardTypedData(bytes: data)
      }
    }
    return nil
  }

  static func prepare(_ args: Any?, result: @escaping FlutterResult) {
    guard let args = args as? [String: Any],
          let path = args["path"] as? String, let circle = args["circle"] as? Bool else {
      result(FlutterError(code: "input", message: nil, details: nil))
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let input = AVURLAsset(url: URL(fileURLWithPath: path))
      let output = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
      func fail(_ code: String) {
        try? FileManager.default.removeItem(at: output)
        DispatchQueue.main.async { result(FlutterError(code: code, message: nil, details: nil)) }
      }
      guard let track = input.tracks(withMediaType: .video).first,
            input.duration.seconds.isFinite, input.duration.seconds > 0 else { fail("input"); return }
      let oriented = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform)
      guard oriented.width >= 2, oriented.height >= 2 else { fail("input"); return }
      let scale = min(1, 1920 / max(oriented.width, oriented.height))
      let side = min(640, floor(min(oriented.width, oriented.height) / 2) * 2)
      let size = circle ? CGSize(width: side, height: side)
        : CGSize(width: floor(oriented.width * scale / 2) * 2, height: floor(oriented.height * scale / 2) * 2)
      let zoom = max(size.width / oriented.width, size.height / oriented.height)
      let transform = track.preferredTransform
        .concatenating(CGAffineTransform(translationX: -oriented.midX, y: -oriented.midY))
        .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
        .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
      let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
      layer.setTransform(transform, at: .zero)
      let rule = AVMutableVideoCompositionInstruction()
      let duration = circle ? min(input.duration, CMTime(seconds: 60, preferredTimescale: 600)) : input.duration
      rule.timeRange = CMTimeRange(start: .zero, duration: duration)
      rule.layerInstructions = [layer]
      let composition = AVMutableVideoComposition()
      composition.renderSize = size
      composition.frameDuration = CMTime(value: 1, timescale: 30)
      composition.instructions = [rule]
      guard let exporter = AVAssetExportSession(asset: input,
        presetName: circle ? AVAssetExportPresetMediumQuality : AVAssetExportPresetHighestQuality)
        else { fail("export"); return }
      exporter.outputURL = output
      exporter.outputFileType = .mp4
      exporter.shouldOptimizeForNetworkUse = true
      exporter.videoComposition = composition
      exporter.timeRange = rule.timeRange
      exporter.exportAsynchronously {
        guard exporter.status == .completed else { fail("export"); return }
        let file = AVURLAsset(url: output)
        guard let exported = file.tracks(withMediaType: .video).first,
              file.duration.seconds.isFinite,
              input.tracks(withMediaType: .audio).isEmpty || !file.tracks(withMediaType: .audio).isEmpty
              else { fail("export"); return }
        var metadata: [String: Any] = ["path": output.path,
          "width": Int(exported.naturalSize.width), "height": Int(exported.naturalSize.height),
          "duration": Int((file.duration.seconds * 1000).rounded())]
        metadata["poster"] = poster(file)
        let response = metadata
        DispatchQueue.main.async { result(response) }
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
