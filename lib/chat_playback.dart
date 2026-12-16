import 'dart:async';
import 'dart:typed_data';
import 'dart:io';
import 'dart:math' as math;

import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'chat_photo.dart';
import 'chat_recording.dart' show mediaDuration;
import 'demo_chats.dart';
import 'prototype_tools.dart';
import 'theme.dart';
import 'vibic_api.dart';
import 'voice_autoplay.dart';

class ChatPlayback extends ChangeNotifier {
  ChatPlayback({required this.onError, this.loadMedia, this.nextVoice});

  final PreviewMessage? Function(PreviewMessage current)? nextVoice;
  PreviewMessage? _armedVoice;

  void _playerChanged(PlayerState state) {
    _notify();
    final current = _armedVoice;
    if (_disposed ||
        current == null ||
        !state.playing ||
        state.processingState != ProcessingState.completed)
      return;
    _armedVoice = null;
    // The player can report completion repeatedly. Only advance once per play.
    unawaited(_advance(current, _pauseRevision));
  }

  Future<void> _advance(PreviewMessage current, int revision) async {
    final next = nextVoice;
    if (next == null || !await VoiceAutoplay.read()) return;
    if (_disposed ||
        revision != _pauseRevision ||
        !identical(active, current) ||
        _audio?.processingState != ProcessingState.completed)
      return;
    final following = next(current);
    if (following != null) await _start(following, after: current);
  }

  final VoidCallback onError;
  final Future<Uri> Function(String)? loadMedia;
  AudioPlayer? _audio;
  StreamSubscription<PlayerState>? _audioState;
  StreamSubscription<Duration>? _position;
  VideoPlayerController? video;
  PreviewMessage? active;
  PreviewMessage? _opening;
  PreviewMessage? get current => _opening ?? active;

  bool _loading = false;
  bool _disposed = false;
  String? _sample;
  Directory? _download;
  HttpClient? _downloadClient;
  int _pauseRevision = 0;
  bool get loading => _loading;

  // Cache by media ID only in the open chat. Do not retain signed URLs.
  final _posters = <String, Uint8List>{};
  final _requests = <String, Future<Uint8List?>>{};
  final _clients = <HttpClient>{};
  Future<void> _posterQueue = Future.value();

  void rememberPoster(String key, Uint8List bytes) {
    if (_disposed || bytes.isEmpty) return;
    _posters.remove(key);
    _posters[key] = bytes;
    if (_posters.length > 30) _posters.remove(_posters.keys.first);
  }

  Uint8List? cachedPoster(PreviewMessage message) =>
      _posters[message.mediaId ?? message.mediaPath];

  Future<Uint8List?> poster(PreviewMessage message) {
    final key = message.mediaId ?? message.mediaPath;
    if (_disposed || key == null || !Platform.isIOS) return Future.value();
    if (_posters.containsKey(key)) return Future.value(_posters[key]);
    return _requests.putIfAbsent(key, () {
      final result = _posterQueue.then((_) async {
        try {
          if (_disposed || _posters.containsKey(key)) return _posters[key];
          var source = message.mediaPath;
          Directory? folder;
          try {
            if (source == null) {
              if (loadMedia == null) return null;
              final url = await loadMedia!(key);
              if (_disposed) return null;
              if (url.scheme == 'https') {
                source = url.toString();
              } else {
                if (mediaEndpoint(url.toString(), testStand: true) == null ||
                    !url.path.startsWith('/v2/media/'))
                  return null;
                folder = await Directory.systemTemp.createTemp('vibic-frame-');
                if (_disposed) return null;
                source = await _firstFrames(url, folder);
              }
            }
            if (_disposed) return null;
            final bytes = await prototypePlatform
                .invokeMethod<Uint8List>('chatVideoPoster', source)
                .timeout(const Duration(seconds: 8));
            if (bytes != null) rememberPoster(key, bytes);
            return bytes;
          } finally {
            if (folder != null) await folder.delete(recursive: true);
          }
        } catch (_) {
          // Failure to load a still must not prevent playback.
          return null;
        } finally {
          _requests.remove(key);
        }
      });
      _posterQueue = result.then<void>((_) {});
      return result;
    });
  }

  // The test server is HTTP. Request a bounded prefix of the fast-start MP4
  // instead of downloading the whole chat history or disabling iOS ATS.
  Future<String> _firstFrames(Uri url, Directory folder) async {
    const maxBytes = 1024 * 1024;
    const timeout = Duration(seconds: 6);
    final client = HttpClient()..connectionTimeout = timeout;
    _clients.add(client);
    try {
      final request = await client.getUrl(url);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${maxBytes - 1}');
      final response = await request.close().timeout(timeout);
      if (response.statusCode != 206 && response.statusCode != 200) {
        throw const FormatException();
      }
      final file = File('${folder.path}/poster.mp4');
      final sink = file.openWrite();
      var remaining = maxBytes;
      try {
        await for (final chunk in response.timeout(timeout)) {
          if (_disposed) break;
          sink.add(
            chunk.length > remaining ? chunk.sublist(0, remaining) : chunk,
          );
          remaining -= chunk.length;
          if (remaining <= 0) break;
        }
      } finally {
        await sink.close();
      }
      return file.path;
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  // AVPlayer can reject HTTP streams. Download only the signed stand URL
  // to the app's temporary directory. Keep HTTPS streaming in normal builds.
  Future<String> _fetchStandMedia(Uri url, MessageType type) async {
    if (mediaEndpoint(url.toString(), testStand: true) == null ||
        !url.path.startsWith('/v2/media/')) {
      throw const FormatException();
    }
    final folder = await Directory.systemTemp.createTemp('vibic-play-');
    if (_disposed) {
      await folder.delete();
      throw StateError('Closed');
    }
    _download = folder;
    final audio = type == MessageType.voice;
    final file = File('${folder.path}/media.${audio ? "m4a" : "mp4"}');
    final limit =
        (type == MessageType.video
                ? MediaKind.video
                : audio
                ? MediaKind.voice
                : MediaKind.videoNote)
            .mebibytes *
        1024 *
        1024;
    final client = _downloadClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(url);
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != 200 || response.contentLength > limit)
        throw const FormatException();
      var bytes = 0;
      await response
          .timeout(const Duration(seconds: 20))
          .map((chunk) {
            bytes += chunk.length;
            if (bytes > limit || _disposed) throw const FormatException();
            return chunk;
          })
          .pipe(file.openWrite());
      if (bytes == 0 ||
          (response.contentLength >= 0 && bytes != response.contentLength))
        throw const FormatException();
      return file.path;
    } finally {
      client.close(force: true);
      _downloadClient = null;
    }
  }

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
    if (_disposed) return;
    if (_loading) {
      if (identical(current, message)) await pause();
      return;
    }
    await _start(message);
  }

  Future<void> _start(PreviewMessage message, {PreviewMessage? after}) async {
    var revision = _pauseRevision;
    var path = message.mediaPath;
    if (_loading || _disposed) return;
    if (path == null &&
        message.mediaId == null &&
        message.serverId == null &&
        message.type == MessageType.voice) {
      if (active == message && _audio != null) {
        path = _sample;
      } else {
        _loading = true;
        try {
          path = _sample ??= await prototypePlatform.invokeMethod<String>(
            'sampleVoice',
            'Привет! Посмотри, какой я нашла маршрут на выходные. Там красивый вид на озеро, можно взять с собой камеру и устроить небольшой пикник. Я предлагаю встретиться утром у входа в парк. Давай в восемь?',
          );
        } catch (_) {
          if (!_disposed) onError();
          return;
        } finally {
          _loading = false;
        }
        if (path == null && !_disposed) onError();
      }
    }
    if (revision != _pauseRevision) return;
    final id = message.mediaId;
    if ((path == null && (id == null || loadMedia == null)) ||
        _loading ||
        _disposed)
      return;
    _loading = true;
    _opening = message;
    try {
      if (!identical(active, message)) {
        final paused = pause();
        revision = _pauseRevision;
        await paused;
        if (_disposed || revision != _pauseRevision) return;
        await _clearVideo();
        if (_disposed || revision != _pauseRevision) {
          active = null;
          return;
        }
        active = null;
        _notify();
        var url = path == null ? await loadMedia!(id!) : null;
        if (_disposed || revision != _pauseRevision) return;
        if (url != null && url.scheme == 'http' && Platform.isIOS) {
          path = await _fetchStandMedia(url, message.type);
          url = null;
        }
        if (_disposed || revision != _pauseRevision) return;
        if (message.type == MessageType.videoNote ||
            message.type == MessageType.video) {
          final controller = url == null
              ? VideoPlayerController.file(File(path!))
              : VideoPlayerController.networkUrl(url);
          video = controller;
          await controller.initialize();
          if (!_disposed &&
              path != null &&
              Platform.isIOS &&
              cachedPoster(message) == null) {
            unawaited(_rememberLocalFrame(message, path));
          }
          if (_disposed) return;
          controller.addListener(_notify);
        } else {
          final player = _audio ??= AudioPlayer();
          _audioState ??= player.playerStateStream.listen(_playerChanged);
          _position ??= player.positionStream.listen((_) => _notify());
          if (url == null) {
            await player.setFilePath(path!);
          } else {
            await player.setUrl(url.toString());
          }
        }
        if (_disposed || revision != _pauseRevision) return;
        active = message;
      } else if (playing) {
        await pause();
        return;
      }
      if (video case final controller?) {
        if (controller.value.isCompleted)
          await controller.seekTo(Duration.zero);
        if (_disposed || revision != _pauseRevision) return;
        await controller.play();
      } else {
        final player = _audio!;
        if (player.processingState == ProcessingState.completed) {
          await player.seek(Duration.zero);
        }
        if (_disposed || revision != _pauseRevision) return;
        if (after != null && !identical(nextVoice?.call(after), message))
          return;
        _armedVoice = message;
        unawaited(
          player.play().catchError((Object _) {
            if (!_disposed && revision == _pauseRevision) {
              _armedVoice = null;
              onError();
            }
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

  Future<void> _rememberLocalFrame(PreviewMessage message, String path) async {
    try {
      final frame = await prototypePlatform.invokeMethod<Uint8List>(
        'chatVideoPoster',
        path,
      );
      if (frame != null) {
        rememberPoster(message.mediaId ?? path, frame);
        _notify();
      }
    } catch (_) {
      // Playback does not depend on frame extraction.
    }
  }

  Future<void> pause() async {
    _armedVoice = null;
    _pauseRevision++;
    try {
      await video?.pause();
      await _audio?.pause();
    } catch (_) {
      if (!_disposed) onError();
    }
  }

  Future<void> _clearVideo() async {
    final folder = _download;
    _download = null;
    final controller = video;
    video = null;
    controller?.removeListener(_notify);
    await controller?.dispose();
    if (folder != null) {
      try {
        await folder.delete(recursive: true);
      } on FileSystemException {
        /* Discarded OS cache */
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _posters.clear();
    for (final client in _clients) {
      client.close(force: true);
    }
    _downloadClient?.close(force: true);
    unawaited(_audioState?.cancel());
    unawaited(_position?.cancel());
    unawaited(_audio?.dispose());
    unawaited(_clearVideo());
    super.dispose();
  }
}

class _Poster extends StatefulWidget {
  const _Poster(this.message, this.playback);
  final PreviewMessage message;
  final ChatPlayback playback;

  @override
  State<_Poster> createState() => _PosterState();
}

class _PosterState extends State<_Poster> {
  late Future<Uint8List?> frame = widget.playback.poster(widget.message);

  @override
  void didUpdateWidget(_Poster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playback != widget.playback ||
        oldWidget.message.mediaId != widget.message.mediaId ||
        oldWidget.message.mediaPath != widget.message.mediaPath) {
      frame = widget.playback.poster(widget.message);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: frame,
    builder: (context, snapshot) {
      final bytes =
          widget.playback.cachedPoster(widget.message) ??
          (snapshot.connectionState == ConnectionState.done
              ? snapshot.data
              : null);
      if (bytes == null) return const SizedBox.expand();
      return Image.memory(bytes, fit: BoxFit.cover, excludeFromSemantics: true);
    },
  );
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
    final thumbnail = message.thumbnailId;
    final fallback = thumbnail == null || playback.cachedPoster(message) != null
        ? _Poster(message, playback)
        : const SizedBox.expand();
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
        final current = identical(playback.current, message);
        final video = current ? playback.video : null;
        final playing = current && playback.playing;
        final size = video?.value.size;
        final circle = message.type == MessageType.videoNote;
        final duration = message.duration;
        final label = duration == null
            ? message.content
            : mediaDuration(duration);
        return AspectRatio(
          aspectRatio: circle
              ? 1
              : size == null || size.isEmpty
              ? 16 / 9
              : (size.width / size.height).clamp(0.70, 2.0),
          child: Stack(
            alignment: Alignment.center,
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(circle ? 600 : 18),
                child: ColoredBox(
                  color: colors[VibicColor.surface],
                  child: size == null || size.isEmpty
                      ? cover
                      : FittedBox(
                          fit: circle ? BoxFit.cover : BoxFit.contain,
                          child: SizedBox(
                            width: size.width,
                            height: size.height,
                            child: VideoPlayer(video!),
                          ),
                        ),
                ),
              ),
              if (!circle && current)
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 5,
                  child: LinearProgressIndicator(
                    value: playback.progress,
                    minHeight: 2,
                    color: colors[VibicColor.accent],
                  ),
                ),
              if (circle && current && playback.progress > 0)
                IgnorePointer(
                  child: CircularProgressIndicator(
                    value: playback.progress,
                    strokeWidth: 3,
                    color: colors[VibicColor.accent],
                    backgroundColor: Colors.transparent,
                  ),
                ),
              if (current && playback.loading)
                const Center(child: CircularProgressIndicator())
              else
                Center(
                  child: Material(
                    color: const Color(0x99141315),
                    shape: const CircleBorder(),
                    child: IconButton(
                      color: colors[VibicColor.playIcon],
                      tooltip: circle
                          ? (playing
                                ? 'Пауза видеосообщения'
                                : 'Воспроизвести видеосообщение')
                          : (playing ? 'Пауза видео' : 'Воспроизвести видео'),
                      onPressed: () => playback.toggle(message),
                      icon: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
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
