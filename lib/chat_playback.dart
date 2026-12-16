import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'chat_photo.dart';
import 'chat_recording.dart' show mediaDuration;
import 'demo_chats.dart';
import 'theme.dart';

class ChatPlayback extends ChangeNotifier {
  ChatPlayback({required this.onError, this.loadMedia});

  final VoidCallback onError;
  final Future<Uri> Function(String)? loadMedia;
  AudioPlayer? _audio;
  StreamSubscription<PlayerState>? _audioState;
  StreamSubscription<Duration>? _position;
  VideoPlayerController? video;
  PreviewMessage? active;
  PreviewMessage? _opening;
  PreviewMessage? get current => _opening ?? active;
  int _revision = 0;
  bool _loading = false;
  bool _disposed = false;

  bool get playing {
    if (video case final player?) return player.value.isPlaying;
    final player = _audio;
    return player != null &&
        player.playing &&
        player.processingState != ProcessingState.completed;
  }

  double get progress {
    final position = video?.value.position ?? _audio?.position;
    final duration = video?.value.duration ?? _audio?.duration;
    if (position == null || duration == null || duration.inMilliseconds == 0) {
      return 0;
    }
    return (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> toggle(PreviewMessage message) async {
    final path = message.mediaPath;
    final id = message.mediaId;
    if ((path == null && (id == null || loadMedia == null)) ||
        _loading ||
        _disposed)
      return;
    _loading = true;
    _opening = message;
    try {
      if (!identical(active, message)) {
        final revision = _revision;
        await _pausePlayers();
        await _clearVideo();
        if (_disposed || revision != _revision) return;
        active = null;
        final url = path == null ? await loadMedia!(id!) : null;
        if (_disposed || revision != _revision) return;
        if (message.type == MessageType.videoNote) {
          final controller = url == null
              ? VideoPlayerController.file(File(path!))
              : VideoPlayerController.networkUrl(url);
          video = controller;
          await controller.initialize();
          if (_disposed) return;
          controller.addListener(_notify);
        } else {
          final player = _audio ??= AudioPlayer();
          _audioState ??= player.playerStateStream.listen((_) => _notify());
          _position ??= player.positionStream.listen((_) => _notify());
          if (url == null) {
            await player.setFilePath(path!);
          } else {
            await player.setUrl(url.toString());
          }
        }
        if (_disposed || revision != _revision) return;
        active = message;
      } else if (playing) {
        await pause();
        return;
      }
      if (video case final controller?) {
        if (controller.value.isCompleted)
          await controller.seekTo(Duration.zero);
        await controller.play();
      } else {
        final player = _audio!;
        if (player.processingState == ProcessingState.completed) {
          await player.seek(Duration.zero);
        }
        unawaited(
          player.play().catchError((Object _) {
            if (!_disposed) onError();
          }),
        );
      }
    } catch (_) {
      active = null;
      await _clearVideo();
      if (!_disposed) onError();
    } finally {
      _opening = null;
      _loading = false;
      _notify();
    }
  }

  Future<void> pause() {
    // Do not resume a pending download after the app went into background.
    _revision++;
    return _pausePlayers();
  }

  Future<void> _pausePlayers() async {
    try {
      await video?.pause();
      await _audio?.pause();
    } catch (_) {
      if (!_disposed) onError();
    }
  }

  Future<void> _clearVideo() async {
    final controller = video;
    video = null;
    controller?.removeListener(_notify);
    await controller?.dispose();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_audioState?.cancel());
    unawaited(_position?.cancel());
    unawaited(_audio?.dispose());
    unawaited(_clearVideo());
    super.dispose();
  }
}

class VideoNoteBubble extends StatelessWidget {
  const VideoNoteBubble({
    required this.message,
    required this.playback,
    this.photos,
    this.receipt,
    super.key,
  });

  final PreviewMessage message;
  final ChatPlayback playback;
  final PhotoLoader? photos;
  final Widget? receipt;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    const fallback = SizedBox.expand();
    final thumbnail = message.thumbnailId;
    final label = switch (message.duration) {
      final duration? when duration > Duration.zero => mediaDuration(duration),
      _ => message.content,
    };
    final cover = thumbnail == null || photos == null
        ? fallback
        : ChatPhoto(
            id: thumbnail,
            loader: photos!,
            fit: BoxFit.cover,
            semanticLabel: 'Обложка видеосообщения',
            fallback: fallback,
          );
    return ListenableBuilder(
      listenable: playback,
      builder: (context, _) {
        final current = identical(playback.active, message);
        final video = current ? playback.video : null;
        final playing = current && playback.playing;
        final size = video?.value.size;
        return AspectRatio(
          aspectRatio: 1,
          child: Stack(
            alignment: Alignment.center,
            fit: StackFit.expand,
            children: [
              ClipOval(
                child: ColoredBox(
                  color: colors[VibicColor.surface],
                  child: size == null || size.isEmpty
                      ? cover
                      : FittedBox(
                          fit: BoxFit.cover,
                          child: SizedBox(
                            width: size.width,
                            height: size.height,
                            child: VideoPlayer(video!),
                          ),
                        ),
                ),
              ),
              if (current && playback.progress > 0)
                IgnorePointer(
                  child: CircularProgressIndicator(
                    value: playback.progress,
                    strokeWidth: 3,
                    color: colors[VibicColor.accent],
                    backgroundColor: Colors.transparent,
                  ),
                ),
              Center(
                child: Material(
                  color: const Color(0x99141315),
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: playing
                        ? 'Пауза видеосообщения'
                        : 'Воспроизвести видеосообщение',
                    color: colors[VibicColor.playIcon],
                    onPressed: () => playback.toggle(message),
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 11),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xcb141315),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              '$label · ${message.time}',
                              style: TextStyle(
                                fontSize: math.min(
                                  12,
                                  MediaQuery.sizeOf(context).width / 24,
                                ),
                                color: colors[VibicColor.onPhotoTimestamp],
                              ),
                            ),
                          ),
                          ?receipt,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
