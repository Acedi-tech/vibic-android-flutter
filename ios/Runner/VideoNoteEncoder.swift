import AVFoundation
import Flutter
import UIKit

final class VideoNoteEncoder {
  private final class Job {
    let video: URL
    let thumbnail: URL
    let result: FlutterResult
    var export: AVAssetExportSession?

    init(_ output: String, _ preview: String, _ result: @escaping FlutterResult) {
      video = URL(fileURLWithPath: output)
      thumbnail = URL(fileURLWithPath: preview)
      self.result = result
    }
  }

  private var active: Job?
  private let worker = DispatchQueue(label: "vibic.video-note", qos: .userInitiated)

  func register(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "vibic/video_note", binaryMessenger: messenger)
      .setMethodCallHandler { [self] call, result in
        guard let args = call.arguments as? [String: String], let output = args["video"] else {
          result(FlutterError(code: "invalid", message: nil, details: nil))
          return
        }
        switch call.method {
        case "prepare":
          guard active == nil, let source = args["source"], let thumb = args["thumbnail"] else {
            result(FlutterError(code: "unavailable", message: nil, details: nil))
            return
          }
          let job = Job(output, thumb, result)
          active = job
          worker.async {
            let encoder = Self.makeExport(URL(fileURLWithPath: source), job.video)
            DispatchQueue.main.async { self.start(job, encoder) }
          }
        case "cancel":
          if let job = active, job.video.path == output {
            job.export?.cancelExport()
            finish(job, nil)
          }
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
  }

  // Only the main queue owns active jobs and delivers channel responses.
  private func start(_ job: Job, _ encoder: AVAssetExportSession?) {
    guard active === job else { return }
    guard let encoder else { return finish(job, nil) }
    job.export = encoder
    encoder.exportAsynchronously {
      self.worker.async {
        let data = encoder.status == .completed ? Self.inspect(job) : nil
        DispatchQueue.main.async { self.finish(job, data) }
      }
    }
  }

  private func finish(_ job: Job, _ data: [String: Int]?) {
    guard active === job else { return }
    active = nil
    if let data {
      job.result(data)
    } else {
      job.result(FlutterError(code: "encode_failed", message: nil, details: nil))
    }
  }

  private static func makeExport(_ source: URL, _ output: URL) -> AVAssetExportSession? {
    let asset = AVURLAsset(url: source)
    guard let track = asset.tracks(withMediaType: .video).first,
          !asset.tracks(withMediaType: .audio).isEmpty,
          let encoder = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality)
    else { return nil }
    let side: CGFloat = 480
    let orientation = track.preferredTransform
    let bounds = CGRect(origin: .zero, size: track.naturalSize).applying(orientation)
    guard bounds.width > 0, bounds.height > 0, asset.duration.seconds.isFinite,
          asset.duration.seconds > 0 else { return nil }
    let scale = side / min(bounds.width, bounds.height)
    let crop = orientation
      .concatenating(CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY))
      .concatenating(CGAffineTransform(scaleX: scale, y: scale))
      .concatenating(CGAffineTransform(translationX: side / 2, y: side / 2))
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    layer.setTransform(crop, at: .zero)
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.layerInstructions = [layer]
    let duration = CMTimeMinimum(asset.duration, CMTime(value: 59800, timescale: 1000))
    instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
    let composition = AVMutableVideoComposition()
    composition.instructions = [instruction]
    composition.renderSize = CGSize(width: side, height: side)
    composition.frameDuration = CMTime(value: 1, timescale: 30)
    encoder.videoComposition = composition
    encoder.timeRange = instruction.timeRange
    encoder.outputURL = output
    encoder.outputFileType = .mp4
    encoder.shouldOptimizeForNetworkUse = true
    return encoder
  }

  private static func inspect(_ job: Job) -> [String: Int]? {
    let video = AVURLAsset(url: job.video)
    let seconds = video.duration.seconds
    guard seconds.isFinite, seconds > 0, seconds <= 60,
          !video.tracks(withMediaType: .audio).isEmpty else { return nil }
    let generator = AVAssetImageGenerator(asset: video)
    generator.appliesPreferredTrackTransform = true
    guard let image = try? generator.copyCGImage(at: .zero, actualTime: nil),
          let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.78)
    else { return nil }
    do {
      try jpeg.write(to: job.thumbnail)
      return ["width": image.width, "height": image.height,
              "durationMs": Int((seconds * 1000).rounded())]
    } catch {
      return nil
    }
  }
}
