import 'dart:async';
import 'dart:io';

// Exercises the platform interface locked alongside camera in pubspec.lock.
// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibic_flutter_preview/chat_recording.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';

class Lens extends CameraPlatform {
  final calls = <String>[];
  final problems = StreamController<CameraErrorEvent>.broadcast();
  String? denial;
  Completer<void>? waiting;
  final dir = Directory.systemTemp.createTempSync('vibic-camera-check-');
  late final output = File('${dir.path}/capture.mov');
  @override
  Future<List<CameraDescription>> availableCameras() async => const [
    CameraDescription(
      name: 'rear',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    ),
    CameraDescription(
      name: 'front',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 90,
    ),
  ];
  @override
  Future<int> createCameraWithSettings(
    CameraDescription d,
    MediaSettings settings,
  ) async {
    calls.add(d.name);
    expect(settings.enableAudio, isTrue);
    if (denial != null) throw CameraException(denial!, 'denied');
    return 5;
  }

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int id) => Stream.value(
    CameraInitializedEvent(
      id,
      640,
      480,
      ExposureMode.auto,
      true,
      FocusMode.auto,
      true,
    ),
  );
  @override
  Stream<CameraErrorEvent> onCameraError(int id) => problems.stream;
  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      const Stream.empty();
  @override
  Future<void> initializeCamera(
    int id, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {
    if (waiting != null) await waiting!.future;
  }

  @override
  Future<void> lockCaptureOrientation(
    int id,
    DeviceOrientation orientation,
  ) async {
    expect(orientation, DeviceOrientation.portraitUp);
  }

  @override
  Future<void> startVideoCapturing(VideoCaptureOptions options) async {
    calls.add('start');
  }

  @override
  Future<void> pauseVideoRecording(int id) async {
    calls.add('pause');
  }

  @override
  Future<void> resumeVideoRecording(int id) async {
    calls.add('resume');
  }

  @override
  Future<void> setDescriptionWhileRecording(
    CameraDescription description,
  ) async {
    calls.add(description.name);
  }

  @override
  Future<XFile> stopVideoRecording(int id) async {
    calls.add('stop');
    await output.writeAsBytes([1, 2, 3]);
    return XFile(output.path);
  }

  @override
  Future<void> dispose(int id) async {
    calls.add('dispose');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Lens camera;
  late ChatRecorder recording;
  final errors = <String>[];
  final sent = <PreviewMessage>[];
  setUp(() {
    final previous = CameraPlatform.instance;
    camera = Lens();
    CameraPlatform.instance = camera;
    recording = ChatRecorder(onSend: sent.add, onError: errors.add);
    errors.clear();
    sent.clear();
    addTearDown(() async {
      await recording.finish(send: false);
      recording.dispose();
      // The controller listens for the first event for its entire lifetime.
      // Finish that listener only after disposal, before closing the test stream.
      camera.problems.add(const CameraErrorEvent(5, 'test complete'));
      await camera.problems.close();
      CameraPlatform.instance = previous;
      await camera.dir.delete(recursive: true);
    });
  });
  Future<void> waitForStop() async {
    for (var i = 0; i < 100 && recording.type != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    expect(recording.type, isNull);
  }

  for (final cause in ['CameraAccessDenied', 'AudioAccessDenied']) {
    test('denied $cause can start again', () async {
      camera.denial = cause;
      await recording.start(MessageType.videoNote, handsFree: false);
      expect(
        errors.single,
        contains(cause.startsWith('Audio') ? 'микрофону' : 'камере'),
      );
      expect(recording.type, isNull);
      camera.denial = null;
      await recording.start(MessageType.videoNote, handsFree: false);
      expect(recording.camera?.value.isRecordingVideo, isTrue);
    });
  }
  test('cancel before camera initialization never starts capture', () async {
    camera.waiting = Completer<void>();
    final start = recording.start(MessageType.videoNote, handsFree: false);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    recording.cancelHold();
    camera.waiting!.complete();
    await start;
    await waitForStop();
    expect(camera.calls, ['front', 'dispose']);
    expect(sent, isEmpty);
  });
  for (final cause in ['drag', 'pointer', 'background', 'short', 'release']) {
    test('finish $cause captures once and removes discarded files', () async {
      await recording.start(MessageType.videoNote, handsFree: false);
      if (cause != 'short')
        await Future<void>.delayed(const Duration(milliseconds: 410));
      switch (cause) {
        case 'drag':
          recording.drag(const Offset(-80, 0));
        case 'pointer':
          recording.cancelHold();
        case 'background':
          await recording.finish(send: false);
        default:
          recording.release();
      }
      recording.release();
      await waitForStop();
      expect(camera.calls, ['front', 'start', 'stop', 'dispose']);
      expect(camera.output.existsSync(), cause == 'release');
      expect(sent.length, cause == 'release' ? 1 : 0);
      if (cause == 'release') {
        expect(sent.single.mediaPath, camera.output.path);
        expect(sent.single.type, MessageType.videoNote);
        expect(sent.single.duration!.inMilliseconds, greaterThanOrEqualTo(350));
      }
      expect(errors, isEmpty);
      expect(
        recording.hint,
        cause == 'short' ? 'Запись слишком короткая.' : null,
      );
    });
  }
  // The recorder measures real capture duration with Stopwatch. Keep this
  // minute-long check separate from the fast widget suite.
  test('a locked minute-long note is finalized exactly once', () async {
    final ended = Completer<void>();
    recording.addListener(() {
      if (recording.type == null && !ended.isCompleted) ended.complete();
    });
    await recording.start(MessageType.videoNote, handsFree: true);
    await ended.future.timeout(const Duration(seconds: 75));
    expect(sent.single.duration, const Duration(minutes: 1));
    expect(sent.single.mediaPath, camera.output.path);
    expect(camera.calls, ['front', 'start', 'stop', 'dispose']);
    expect(errors, isEmpty);
  }, timeout: const Timeout(Duration(seconds: 90)));
  test('hands free lock, pause, switch lens, resume, double finish', () async {
    await recording.start(MessageType.videoNote, handsFree: false);
    recording.drag(const Offset(0, -80));
    recording.release();
    await Future<void>.delayed(const Duration(milliseconds: 220));
    expect(recording.locked, isTrue);
    await recording.togglePause();
    final elapsed = recording.elapsed;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(recording.elapsed, elapsed);
    await recording.togglePause();
    await recording.flipCamera();
    await Future<void>.delayed(const Duration(milliseconds: 240));
    await Future.wait([
      recording.finish(send: true),
      recording.finish(send: true),
    ]);
    expect(sent, hasLength(1));
    expect(errors, isEmpty);
    expect(camera.calls, [
      'front',
      'start',
      'pause',
      'resume',
      'rear',
      'stop',
      'dispose',
    ]);
  });
}
