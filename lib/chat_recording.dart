import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'demo_chats.dart';
import 'theme.dart';

String mediaDuration(Duration duration, {bool padMinutes = false}) {
  final minutes = duration.inMinutes.toString().padLeft(
    padMinutes ? 2 : 1,
    '0',
  );
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

class ChatRecorder extends ChangeNotifier {
  ChatRecorder({
    required this.onSend,
    required this.onError,
    this.simulateCamera = false,
  });

  // Only the debug simulator build can preview without camera hardware.
  final bool simulateCamera;
  bool get previewOnly => kDebugMode && simulateCamera && video;

  final ValueChanged<PreviewMessage> onSend;
  final ValueChanged<String> onError;
  final _clock = Stopwatch();
  final _samples = <double>[];
  static const lockLiftDuration = Duration(milliseconds: 170);
  AudioRecorder? _audio;
  StreamSubscription<Amplitude>? _amplitude;
  CameraController? _camera;
  List<CameraDescription> _cameras = [];
  Timer? _timer;
  Timer? _lockTimer;
  Timer? _hintTimer;
  String? _hint;
  String? get hint => _hint;
  Future<void>? _operation;
  MessageType? type;
  bool locked = false;
  bool paused = false;
  double lift = 0;
  bool _finishing = false;
  bool _disposed = false;

  bool get busy => _operation != null || _finishing;
  bool get video => type == MessageType.videoNote;
  Duration get elapsed => _clock.elapsed;
  Duration get limit =>
      video ? const Duration(minutes: 1) : const Duration(minutes: 15);
  CameraController? get camera => _camera;
  bool get canFlip => _cameras.length > 1 && !busy;
  List<double> get recentSamples =>
      _samples.skip(math.max(0, _samples.length - 30)).toList();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void showHoldHint() => _showHint('Удерживай кнопку для записи');

  void _showHint(String text) {
    _hintTimer?.cancel();
    _hint = text;
    _hintTimer = Timer(const Duration(seconds: 2), () {
      _hint = null;
      _notify();
    });
    _notify();
  }

  Future<void> start(MessageType messageType, {required bool handsFree}) async {
    if (type != null || _disposed) return;
    _hintTimer?.cancel();
    _hint = null;
    type = messageType;
    if (handsFree) lock();
    if (previewOnly) {
      _notify();
      return;
    }
    final operation = _startCapture();
    _operation = operation;
    _notify();
    try {
      await operation;
      if (_finishing || _disposed) return;
      _clock.start();
      _timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
        if (elapsed >= limit) {
          unawaited(finish(send: true));
        } else {
          _notify();
        }
      });
      if (_audio case final audio?) {
        _amplitude = audio
            .onAmplitudeChanged(const Duration(milliseconds: 120))
            .listen((amplitude) {
              if (paused || !amplitude.current.isFinite) return;
              _samples.add(((amplitude.current + 55) / 55).clamp(0.12, 1.0));
            }, onError: (Object _) {});
      }
    } catch (error) {
      if (!_finishing && !_disposed) {
        onError(switch (error) {
          CameraException(code: final code) when code.contains('AudioAccess') =>
            'Разрешите доступ к микрофону в настройках телефона.',
          CameraException(code: final code)
              when code.contains('AccessDenied') ||
                  code.contains('AccessRestricted') =>
            'Разрешите доступ к камере в настройках телефона.',
          _CaptureUnavailable(:final message) => message,
          _ => 'Не удалось начать запись.',
        });
      }
      _operation = null;
      if (!_finishing) await finish(send: false);
    } finally {
      _operation = null;
      _notify();
    }
  }

  Future<void> _startCapture() async {
    if (video) {
      _cameras = await availableCameras();
      if (_finishing || _disposed) return;
      if (_cameras.isEmpty) {
        throw const _CaptureUnavailable('Камера недоступна.');
      }
      final front = _cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.front,
        orElse: () => _cameras.first,
      );
      final controller = CameraController(
        front,
        ResolutionPreset.medium,
        enableAudio: true,
      );
      _camera = controller;
      await controller.initialize();
      if (_finishing || _disposed) return;
      _notify();
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      if (_finishing || _disposed) return;
      await controller.startVideoRecording();
      return;
    }
    final recorder = AudioRecorder();
    _audio = recorder;
    if (!await recorder.hasPermission()) {
      throw const _CaptureUnavailable(
        'Разрешите доступ к микрофону в настройках телефона.',
      );
    }
    if (_finishing || _disposed) return;
    final directory = await getTemporaryDirectory();
    if (_finishing || _disposed) return;
    await recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 64000,
        sampleRate: 24000,
        numChannels: 1,
      ),
      path:
          '${directory.path}${Platform.pathSeparator}vibic-${DateTime.now().microsecondsSinceEpoch}.m4a',
    );
  }

  void drag(Offset delta) {
    if (type == null || locked || _lockTimer != null || _finishing) return;
    if (delta.dx < -66 && delta.dx.abs() >= delta.dy.abs()) {
      unawaited(finish(send: false));
      return;
    }
    if (delta.dy <= -54) {
      lock();
      return;
    }
    final dragLift = (-delta.dy / 54).clamp(0.0, 1.0);
    if (lift == dragLift) return;
    lift = dragLift;
    _notify();
  }

  void lock() {
    if (type == null || locked || _lockTimer != null || _finishing) return;
    lift = 1;
    _lockTimer = Timer(lockLiftDuration, () {
      _lockTimer = null;
      locked = true;
      _notify();
    });
    _notify();
  }

  void release() {
    if (!locked && _lockTimer == null) unawaited(finish(send: true));
  }

  void cancelHold() {
    if (!locked && _lockTimer == null) unawaited(finish(send: false));
  }

  Future<void> togglePause() async {
    if (!locked || busy || type == null) return;
    await _changeCapture(() async {
      if (video) {
        if (paused) {
          await _camera!.resumeVideoRecording();
        } else {
          await _camera!.pauseVideoRecording();
        }
      } else if (paused) {
        await _audio!.resume();
      } else {
        await _audio!.pause();
      }
      paused = !paused;
      if (paused) {
        _clock.stop();
      } else {
        _clock.start();
      }
    }, 'Не удалось переключить паузу записи.');
  }

  Future<void> flipCamera() async {
    final camera = _camera;
    if (!canFlip || camera == null) return;
    final index = _cameras.indexOf(camera.description);
    await _changeCapture(
      () => camera.setDescription(_cameras[(index + 1) % _cameras.length]),
      'Не удалось переключить камеру.',
    );
  }

  Future<void> _changeCapture(
    Future<void> Function() change,
    String error,
  ) async {
    final operation = change();
    _operation = operation;
    _notify();
    try {
      await operation;
    } catch (_) {
      if (!_disposed && !_finishing) onError(error);
    } finally {
      _operation = null;
      _notify();
    }
  }

  Future<void> finish({required bool send}) async {
    final messageType = type;
    if (messageType == null || _finishing) return;
    if (previewOnly) send = false;
    _finishing = true;
    _notify();
    _timer?.cancel();
    _lockTimer?.cancel();
    _lockTimer = null;
    _clock.stop();
    try {
      try {
        await _operation;
      } catch (_) {
        send = false;
      }
      await _amplitude?.cancel();
      _amplitude = null;
      final duration = elapsed > limit ? limit : elapsed;
      final keep = send && !_disposed && duration.inMilliseconds >= 350;
      String? path;
      if (video && (_camera?.value.isRecordingVideo ?? false)) {
        path = (await _camera!.stopVideoRecording()).path;
      } else if (!video && _audio != null && await _audio!.isRecording()) {
        if (keep) {
          path = await _audio!.stop();
        } else {
          await _audio!.cancel();
        }
      }
      if (keep && path != null && !_disposed) {
        final now = TimeOfDay.now();
        final hour = now.hour.toString().padLeft(2, '0');
        final minute = now.minute.toString().padLeft(2, '0');
        onSend(
          PreviewMessage(
            mediaDuration(duration),
            '$hour:$minute',
            type: messageType,
            outgoing: true,
            mediaPath: path,
            duration: duration,
            waveform: _messageWaveform(),
          ),
        );
      } else if (path != null) {
        await File(path).delete();
      }
      if (send && !keep && !_disposed) {
        _showHint('Запись слишком короткая.');
      }
    } catch (_) {
      if (!_disposed) onError('Не удалось сохранить запись.');
    } finally {
      final camera = _camera;
      final audio = _audio;
      _camera = null;
      _audio = null;
      await Future.wait([
        if (camera != null) camera.dispose().catchError((Object _) {}),
        if (audio != null) audio.dispose().catchError((Object _) {}),
      ]);
      _clock
        ..stop()
        ..reset();
      _samples.clear();
      type = null;
      paused = false;
      locked = false;
      lift = 0;
      _finishing = false;
      _notify();
    }
  }

  List<double> _messageWaveform() {
    if (_samples.isEmpty) return const [];
    const count = 22;
    return List.generate(count, (index) {
      final start = index * _samples.length ~/ count;
      final end = (index + 1) * _samples.length ~/ count;
      return _samples.sublist(start, math.max(start + 1, end)).reduce(math.max);
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _hintTimer?.cancel();
    unawaited(finish(send: false));
    super.dispose();
  }
}

class _CaptureUnavailable implements Exception {
  const _CaptureUnavailable(this.message);
  final String message;
}

class RecordingGestureButton extends StatefulWidget {
  const RecordingGestureButton({
    required this.label,
    required this.icon,
    required this.onHint,
    required this.onHold,
    required this.onDrag,
    required this.onRelease,
    required this.onCancel,
    required this.onHandsFree,
    super.key,
  });

  final String label;
  final String icon;
  final VoidCallback onHint;
  final VoidCallback onHold;
  final ValueChanged<Offset> onDrag;
  final VoidCallback onRelease;
  final VoidCallback onCancel;
  final VoidCallback onHandsFree;

  @override
  State<RecordingGestureButton> createState() => _RecordingGestureButtonState();
}

class _RecordingGestureButtonState extends State<RecordingGestureButton> {
  static const _holdDelay = Duration(milliseconds: 220);

  Timer? _timer;
  int? _pointer;
  Offset _origin = Offset.zero;
  bool _holding = false;
  bool _pressed = false;

  void _down(PointerDownEvent event) {
    if (_pointer != null || event.buttons != kPrimaryButton) return;
    _pointer = event.pointer;
    _origin = event.position;
    setState(() => _pressed = true);
    _timer = Timer(_holdDelay, () {
      _holding = true;
      widget.onHold();
    });
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final delta = event.position - _origin;
    if (_holding) {
      widget.onDrag(delta);
    } else if (delta.distance > kTouchSlop) {
      _clear();
    }
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    final held = _holding;
    _clear();
    if (held) {
      widget.onRelease();
    } else {
      widget.onHint();
    }
  }

  void _cancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    final held = _holding;
    _clear();
    if (held) widget.onCancel();
  }

  void _clear() {
    _timer?.cancel();
    _pointer = null;
    _holding = false;
    setState(() => _pressed = false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: widget.label,
    triggerMode: TooltipTriggerMode.manual,
    excludeFromSemantics: true,
    child: Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onHandsFree,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _cancel,
        child: SizedBox.square(
          dimension: 42,
          child: Center(
            child: AnimatedScale(
              scale: _pressed ? .86 : 1,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 100),
              child: AssetIcon(widget.icon, 22),
            ),
          ),
        ),
      ),
    ),
  );
}

class ChatRecordingOverlay extends StatelessWidget {
  const ChatRecordingOverlay({
    required this.recorder,
    required this.composerBottom,
    this.cameraPreview,
    super.key,
  });

  final ChatRecorder recorder;
  final double composerBottom;
  final Widget? cameraPreview;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final video = recorder.video;
    if (recorder.previewOnly) {
      return Stack(
        fit: StackFit.expand,
        children: [
          VideoNoteEntrance(
            bottom: composerBottom + 110,
            preview: Image.asset(
              'assets/profile-photo-1.png',
              fit: BoxFit.cover,
            ),
            progress: 0,
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: composerBottom,
            child: Column(
              children: [
                Text(
                  'Симулятор · без записи',
                  style: TextStyle(color: colors[VibicColor.secondaryText]),
                ),
                TextButton(
                  onPressed: () => recorder.finish(send: false),
                  child: const Text('Закрыть'),
                ),
              ],
            ),
          ),
        ],
      );
    }
    final locked = recorder.locked;
    final time = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors[VibicColor.recordingDot],
            shape: BoxShape.circle,
          ),
          child: const SizedBox.square(dimension: 8),
        ),
        const SizedBox(width: 10),
        Text(
          mediaDuration(recorder.elapsed, padMinutes: true),
          style: const TextStyle(fontSize: 15),
        ),
      ],
    );

    return Stack(
      children: [
        if (video) ...[
          Positioned.fill(
            child: VideoNoteEntrance(
              bottom: composerBottom + 110,
              preview: cameraPreview ?? _CameraCircle(camera: recorder.camera),
              progress:
                  (recorder.elapsed.inMilliseconds /
                          recorder.limit.inMilliseconds)
                      .clamp(0, 1),
            ),
          ),
          Positioned(
            bottom: composerBottom + 64,
            left: 12,
            right: 22,
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Сменить камеру',
                  onPressed: recorder.canFlip ? recorder.flipCamera : null,
                  icon: const AssetIcon('record-camera-flip', 24),
                ),
                const Spacer(),
                time,
                const Spacer(),
                if (!locked)
                  IconButton(
                    tooltip: 'Зафиксировать запись',
                    onPressed: recorder.lock,
                    icon: const AssetIcon('record-video-lock', 24),
                  )
                else
                  const SizedBox(width: 48),
              ],
            ),
          ),
        ],
        if (!video && !locked)
          Positioned(
            right: 0,
            bottom: composerBottom + 62,
            child: IconButton(
              tooltip: 'Зафиксировать запись',
              onPressed: recorder.lock,
              icon: const AssetIcon('record-voice-lock', 20),
            ),
          ),
        Positioned(
          bottom: math.max(0, composerBottom - 14),
          left: 0,
          right: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: video
                  ? colors[VibicColor.background].withValues(alpha: .90)
                  : colors[VibicColor.background],
              border: Border(
                top: BorderSide(color: colors[VibicColor.chatDivider]),
              ),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, locked ? 4 : 0, 12, 0),
              child: locked
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!video)
                          Container(
                            height: 39,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: colors[VibicColor.recordingWaveTray],
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                time,
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _LiveWave(
                                    samples: recorder.recentSamples,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton(
                              tooltip: 'Удалить запись',
                              onPressed: () => recorder.finish(send: false),
                              icon: AssetIcon(
                                video
                                    ? 'record-video-delete'
                                    : 'record-voice-delete',
                                video ? 24 : 22,
                              ),
                            ),
                            IconButton(
                              tooltip: recorder.paused
                                  ? 'Продолжить запись'
                                  : 'Пауза',
                              onPressed: recorder.busy
                                  ? null
                                  : recorder.togglePause,
                              icon: recorder.paused
                                  ? const Icon(Icons.play_arrow_rounded)
                                  : AssetIcon(
                                      video
                                          ? 'record-video-pause'
                                          : 'record-voice-pause',
                                      video ? 24 : 22,
                                    ),
                            ),
                            _RecordingButton(
                              onPressed: recorder.busy
                                  ? null
                                  : () => recorder.finish(send: true),
                              label: 'Отправить запись',
                              size: 42,
                              icon: const AssetIcon('record-send', 24),
                            ),
                          ],
                        ),
                      ],
                    )
                  : SizedBox(
                      height: 62,
                      child: Row(
                        children: [
                          if (!video) time,
                          const Spacer(),
                          TextButton(
                            onPressed: () => recorder.finish(send: false),
                            child: Text(
                              '‹  Отменить',
                              style: TextStyle(
                                color: colors[VibicColor.secondaryText],
                              ),
                            ),
                          ),
                          const Spacer(),
                          TweenAnimationBuilder<double>(
                            tween: Tween(
                              begin: 0,
                              end: 10 + 42 * recorder.lift,
                            ),
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : ChatRecorder.lockLiftDuration,
                            curve: Curves.easeOutCubic,
                            builder: (context, offset, button) =>
                                Transform.translate(
                                  offset: Offset(0, -offset),
                                  child: button,
                                ),
                            child: _RecordingButton(
                              label: 'Запись',
                              size: 62,
                              icon: AssetIcon(
                                video ? 'record-video' : 'record-voice',
                                video ? 24 : 32,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// From the front-camera cutout to the recording position. Keep the camera
/// texture mounted while the timer, lock state and capture progress change.
class VideoNoteEntrance extends StatelessWidget {
  const VideoNoteEntrance({
    super.key,
    required this.preview,
    required this.bottom,
    required this.progress,
  });
  final Widget preview;
  final double bottom, progress;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final top = MediaQuery.viewPaddingOf(context).top;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final height = box.maxHeight;
        final diameter = math.max(
          0.0,
          math.min(math.min(width - 32, 420.0), height - top - bottom - 16),
        );
        final target = (height + top - bottom) / 2;
        final origin = math.max(0.0, top * .52);
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: reduced ? 1.0 : 0.0, end: 1.0),
          duration: reduced ? Duration.zero : const Duration(milliseconds: 800),
          builder: (context, t, camera) {
            final fade = Curves.easeOut.transform((t / .30).clamp(0.0, 1.0));
            final travel = const Interval(
              .22,
              .76,
              curve: Cubic(.37, 0, .61, 1),
            ).transform(t);
            final grow = const Interval(
              .21,
              1,
              curve: Cubic(.38, .03, .53, 1),
            ).transform(t);
            final center = origin + (target - origin) * travel;
            final scale = .035 + .965 * grow;
            return Stack(
              fit: StackFit.expand,
              children: [
                ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: 18 * fade,
                      sigmaY: 18 * fade,
                    ),
                    child: ColoredBox(
                      color: colors[VibicColor.background].withValues(
                        alpha: .92 * fade,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: center - diameter / 2,
                  left: (width - diameter) / 2,
                  width: diameter,
                  height: diameter,
                  child: Transform.scale(
                    scale: scale,
                    child: Opacity(
                      opacity: ((t - .17) / .07).clamp(0, 1),
                      child: camera,
                    ),
                  ),
                ),
              ],
            );
          },
          child: DecoratedBox(
            key: const ValueKey('recording-circle'),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 16,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipOval(
                  child: ColoredBox(
                    color: const Color(0xff080709),
                    child: preview,
                  ),
                ),
                if (progress > 0)
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: CircularProgressIndicator(
                      value: progress,
                      strokeCap: StrokeCap.round,
                      strokeWidth: 3,
                      color: colors[VibicColor.accent],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CameraCircle extends StatelessWidget {
  const _CameraCircle({required this.camera});

  final CameraController? camera;

  @override
  Widget build(BuildContext context) {
    final controller = camera;
    final size = controller?.value.previewSize;
    if (controller == null || size == null || !controller.value.isInitialized) {
      return const SizedBox.expand();
    }
    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: math.min(size.width, size.height),
        height: math.max(size.width, size.height),
        child: CameraPreview(controller),
      ),
    );
  }
}

class _LiveWave extends StatelessWidget {
  const _LiveWave({required this.samples});
  final List<double> samples;

  @override
  Widget build(BuildContext context) {
    final color = VibicPalette.of(context)[VibicColor.wavePlayed];
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (var i = 0; i < 30; i++)
          Flexible(
            child: Container(
              height: 2 + (i < samples.length ? samples[i] * 15 : 0),
              width: 2,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
      ],
    );
  }
}

class _RecordingButton extends StatelessWidget {
  const _RecordingButton({
    required this.label,
    required this.size,
    required this.icon,
    this.onPressed,
  });

  final String label;
  final double size;
  final Widget icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Material(
    color: VibicPalette.of(context)[VibicColor.recordingAction],
    shape: const CircleBorder(),
    child: SizedBox.square(
      dimension: size,
      child: onPressed == null
          ? Center(child: icon)
          : IconButton(tooltip: label, onPressed: onPressed, icon: icon),
    ),
  );
}
