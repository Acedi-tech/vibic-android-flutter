import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

final _baseUrl = Uri.parse('https://test.vibic.invalid/v2');
const _storageKey = 'vibic.refresh.https://test.vibic.invalid/v2';

Map<String, Object> _tokens(String suffix) => {
  'access_token': 'access-$suffix',
  'refresh_token': 'refresh-$suffix',
  'access_expires_at': '2099-01-01T00:00:00Z',
};

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('SMS registration opens server chat and sends text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final requests = <String>[];
    final client = MockClient((request) async {
      final action = '${request.method} ${request.url.path}';
      requests.add(action);
      final body = request.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(request.body) as Map<String, dynamic>;
      switch (action) {
        case 'POST /v2/auth/send-code':
          expectSync(body, {'phone': '+79991234567'});
          return _json({'retry_after': 60, 'code_length': 6}, 202);
        case 'POST /v2/auth/verify-code':
          expectSync(body['phone'], '+79991234567');
          expectSync(body['code'], '482913');
          return _json({
            ..._tokens('registration'),
            'user': {'id': 'me', 'first_name': null},
            'is_new_user': true,
          });
        case 'PATCH /v2/me':
          expectSync(
            request.headers['authorization'],
            'Bearer access-registration',
          );
          expectSync(body, {'first_name': 'Анна'});
          return _json({
            'id': 'me',
            'first_name': 'Анна',
            'tokens': _tokens('registered'),
          });
        case 'GET /v2/chats':
          expectSync(
            request.headers['authorization'],
            'Bearer access-registered',
          );
          return _json({
            'items': [
              if (!request.url.queryParameters.containsKey('type'))
                {
                  'id': 'chat-id',
                  'type': 'private',
                  'peer': {'id': 'boris-id', 'first_name': 'Борис'},
                  'created_at': '2026-10-03T10:00:00Z',
                },
            ],
            'next_cursor': null,
          });
        case 'GET /v2/chats/chat-id/messages':
          return _json({
            'items': [
              {
                'id': 'incoming-id',
                'seq': 1,
                'type': 'text',
                'content': 'Доброе утро!',
                'created_at': '2026-10-03T10:01:00Z',
                'is_mine': false,
              },
            ],
            'has_more_before': false,
          });
        case 'GET /v2/users/search':
          expectSync(request.url.queryParameters, {'username': 'boris'});
          return _json({
            'items': [
              {'id': 'boris-id', 'first_name': 'Борис', 'username': 'boris'},
            ],
          });
        case 'POST /v2/chats/private':
          expectSync(body, {'user_id': 'boris-id'});
          return _json({
            'id': 'chat-id',
            'type': 'private',
            'peer': {
              'id': 'boris-id',
              'first_name': 'Борис',
              'username': 'boris',
            },
          });
        case 'PUT /v2/chats/chat-id/mute':
          return http.Response('', 204);
        case 'POST /v2/chats/group':
          expectSync(body, {
            'name': 'Команда',
            'invite_user_ids': ['boris-id'],
          });
          return _json({
            'chat': {'id': 'group-id', 'type': 'group', 'name': 'Команда'},
            'invites': [
              {'user_id': 'boris-id', 'result': 'sent'},
            ],
          }, 201);
        case 'GET /v2/chats/group-id/messages':
          return _json({'items': [], 'has_more_before': false});
        case 'POST /v2/chats/chat-id/messages':
          expectSync(body['type'], 'text');
          expectSync(body['content'], 'Привет!');
          expectSync(
            body['client_message_id'],
            matches(RegExp(r'^[0-9a-f-]{36}$')),
          );
          return _json({
            'id': 'outgoing-id',
            'seq': 2,
            'type': 'text',
            'content': body['content'],
            'created_at': '2026-10-03T10:02:00Z',
            'is_mine': true,
          }, 201);
        default:
          throw StateError('Unexpected request $action');
      }
    });
    final api = VibicApi(baseUrl: _baseUrl, client: client);
    await tester.pumpWidget(VibicApp(api: api));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '9991234567');
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '482913');
    await tester.pumpAndSettle();
    expect(find.text('Как вас зовут?'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Анна');
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    expect(
      await const FlutterSecureStorage().read(key: _storageKey),
      'refresh-registered',
    );

    await tester.tap(find.byTooltip('Новый чат'));
    await tester.pumpAndSettle();
    expect(find.text('Сообщество'), findsOneWidget);
    expect(find.text('Вайб'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '@boris');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('@boris'), findsNWidgets(2));
    await tester.tap(find.text('Борис'));
    await tester.pumpAndSettle();
    expect(find.text('Доброе утро!'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Привет!');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();
    expect(find.text('Привет!'), findsOneWidget);
    expect(
      requests.where((request) => request == 'POST /v2/chats/chat-id/messages'),
      hasLength(1),
    );
    await tester.tap(find.text('Борис'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Звук'));
    await tester.pumpAndSettle();
    expect(find.text('Без звука'), findsOneWidget);
    expect(requests, contains('PUT /v2/chats/chat-id/mute'));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Новый чат'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сообщество'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Борис'));
    await tester.pump();
    await tester.tap(find.widgetWithIcon(FilledButton, Icons.arrow_forward));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Команда');
    await tester.tap(find.widgetWithText(FilledButton, 'Создать сообщество'));
    await tester.pumpAndSettle();
    expect(find.text('Команда'), findsOneWidget);
    expect(requests, contains('GET /v2/chats/group-id/messages'));
  });

  test(
    'server history keeps media and resolves a signed download URL',
    () async {
      const storage = FlutterSecureStorage();
      await storage.write(key: _storageKey, value: 'previous-token');
      var mediaRequests = 0;
      final client = MockClient((request) async {
        switch (request.url.path) {
          case '/v2/auth/refresh':
            return _json(_tokens('media'));
          case '/v2/me':
            return _json({'first_name': 'Анна'});
          case '/v2/chats/chat-id/messages':
            return _json({
              'items': [
                {
                  'id': 'voice-id',
                  'seq': 2,
                  'type': 'voice',
                  'is_mine': true,
                  'created_at': '2026-10-03T10:00:00Z',
                  'forwarded_from': {
                    'type': 'user',
                    'user': {'first_name': 'Борис'},
                  },
                  'attachments': [
                    {
                      'id': 'media-id',
                      'kind': 'voice',
                      'duration_ms': 1350,
                      'waveform': [0, 255],
                    },
                  ],
                },
              ],
              'has_more_before': false,
            });
          case '/v2/media/media-id/url':
            expect(request.headers['authorization'], 'Bearer access-media');
            mediaRequests++;
            return _json({
              'url': 'https://media.vibic.invalid/voice.ogg?sig=test',
              'expires_at': '2099-01-01T00:00:00Z',
            });
          default:
            throw StateError('Unexpected request ${request.url.path}');
        }
      });
      final api = VibicApi(baseUrl: _baseUrl, client: client);
      await api.restoreSession();
      final chats = ChatApi(api);
      final page = await chats.history('chat-id', readByOthers: 2);
      final message = page.messages.single;
      expect(message.type, MessageType.voice);
      expect(message.duration, const Duration(milliseconds: 1350));
      expect(message.waveform, [0, 1]);
      expect(message.forwardedFrom, 'Борис');
      expect(message.read, isTrue);
      final urls = await Future.wait([
        chats.mediaUrl(message.mediaId!),
        chats.mediaUrl(message.mediaId!),
      ]);
      expect(
        urls.first,
        Uri.parse('https://media.vibic.invalid/voice.ogg?sig=test'),
      );
      expect(urls.last, urls.first);
      expect(mediaRequests, 1);
    },
  );

  test('restores and rotates a saved refresh token', () async {
    const storage = FlutterSecureStorage();
    await storage.write(key: _storageKey, value: 'previous-token');
    final client = MockClient((request) async {
      if (request.url.path == '/v2/auth/refresh') {
        expect(jsonDecode(request.body), {'refresh_token': 'previous-token'});
        return _json(_tokens('rotated'));
      }
      expect(request.url.path, '/v2/me');
      expect(request.headers['authorization'], 'Bearer access-rotated');
      return _json({'first_name': 'Анна'});
    });

    final api = VibicApi(baseUrl: _baseUrl, client: client);
    expect(await api.restoreSession(), {'first_name': 'Анна'});
    expect(await storage.read(key: _storageKey), 'refresh-rotated');
  });
}
