import 'package:flutter_test/flutter_test.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
import 'package:vibic_flutter_preview/voice_autoplay.dart';

void main() {
  PreviewMessage voice(int seq, {String? id}) => PreviewMessage(
    '0:03',
    '12:00',
    type: MessageType.voice,
    serverId: 'm$seq',
    serverSeq: seq,
    mediaId: id ?? 'a$seq',
  );
  final first = voice(1), second = voice(2), third = voice(3);
  test('advances to the immediate newer voice in chronological history', () {
    final history = [first, second, third];
    expect(VoiceAutoplay.next(history, first), same(second));
    expect(VoiceAutoplay.next(history, second), same(third));
    expect(VoiceAutoplay.next(history, third), isNull);
    expect(VoiceAutoplay.next(history, voice(1)), same(second));
  });
  for (final type in MessageType.values.where((t) => t != MessageType.voice)) {
    test('does not skip $type to play another voice', () {
      final divider = PreviewMessage('', '', type: type, serverSeq: 2);
      final history = [first, divider, third];
      expect(VoiceAutoplay.next(history, first), isNull);
      expect(VoiceAutoplay.next(history, divider), isNull);
    });
  }
  test('does not cross a gap, missing media or removed message', () {
    expect(VoiceAutoplay.next([first, third], first), isNull);
    expect(VoiceAutoplay.next([second, third], first), isNull);
    expect(
      VoiceAutoplay.next([first, second], voice(1, id: 'changed')),
      isNull,
    );
    expect(
      VoiceAutoplay.next([
        first,
        const PreviewMessage(
          '',
          '',
          type: MessageType.voice,
          serverSeq: 2,
          serverId: 'm2',
        ),
      ], first),
      isNull,
    );
  });
}
