import 'dart:convert';

import 'package:flutter/services.dart';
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
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const contactsChannel = MethodChannel('flutter_contacts');

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      contactsChannel,
      (_) async => 'notDetermined',
    );
  });
  tearDown(
    () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
      contactsChannel,
      null,
    ),
  );

  testWidgets(
    'failed stand check cannot show an offline profile or demo chats',
    (t) async {
      var requests = 0;
      final api = VibicApi(
        baseUrl: Uri.parse(internalV2Url),
        client: MockClient((request) async {
          expectSync(request.url.path, '/v2/health');
          expectSync(request.method, 'GET');
          expectSync(request.headers.containsKey('authorization'), isFalse);
          return _json({'status': ++requests == 1 ? 'down' : 'ok'});
        }),
      );
      await t.pumpWidget(VibicApp(api: api));
      await t.pumpAndSettle();
      expect(find.text('Повторить'), findsOneWidget);
      expect(find.text('Анна Петрова'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      await t.tap(find.text('Повторить'));
      await t.pumpAndSettle();
      expect(find.text('Вход в Vibic'), findsOneWidget);
      expect(requests, 2);
    },
  );

  testWidgets(
    'iOS test stand uses server authorization and never persists HTTP credentials',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(402, 874);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final calls = <String>[];
      final client = MockClient((request) async {
        expectSync(request.url.origin, Uri.parse(internalV2Url).origin);
        expectSync(request.followRedirects, isFalse);
        final route = '${request.method} ${request.url.path}';
        calls.add(route);
        switch (route) {
          case 'GET /v2/health':
            expectSync(request.headers, isNot(contains('authorization')));
            return _json({'status': 'ok'});
          case 'POST /v2/auth/send-code':
            expectSync(jsonDecode(request.body), {'phone': '+79991234567'});
            return _json({'retry_after': 60, 'code_length': 6}, 202);
          case 'POST /v2/auth/verify-code':
            if (jsonDecode(request.body)['code'] == '123456') {
              return _json({'code': 'invalid_code'}, 422);
            }
            expectSync(jsonDecode(request.body), {
              'phone': '+79991234567',
              'code': '482913',
              'platform': 'ios',
              'device_name': 'iPhone',
            });
            return _json({
              ..._tokens('ios'),
              'user': {'id': 'me', 'first_name': 'Анна'},
            });
          case 'GET /v2/chats':
            expectSync(request.headers['authorization'], 'Bearer access-ios');
            return _json({'items': [], 'next_cursor': null});
          default:
            throw StateError('Unexpected operation $route');
        }
      });
      VibicApi fresh() => VibicApi(
        baseUrl: Uri.parse(internalV2Url),
        client: client,
        socketConnector: null,
      );
      final api = fresh();

      await tester.pumpWidget(VibicApp(api: api));
      await tester.pumpAndSettle();
      expect(find.textContaining('тестовый номер'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '9991234567');
      await tester.tap(find.text('Продолжить'));
      await tester.pump();

      await tester.pumpAndSettle();
      expect(find.text('Введите код'), findsOneWidget);
      expect(find.textContaining('123456'), findsNothing);
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pumpAndSettle();
      expect(find.text('Сервер отклонил тестовый код.'), findsOneWidget);
      expect(find.text('Профиль'), findsNothing);
      expect(calls.where((r) => r.endsWith('/chats')), isEmpty);
      await tester.enterText(find.byType(TextField), '482913');
      await tester.pumpAndSettle();
      expect(find.text('Профиль'), findsOneWidget);
      expect(find.text('Чатов пока нет'), findsOneWidget);
      expect(find.text('Анна Петрова'), findsNothing);
      expect(find.text('Команда студии'), findsNothing);
      expect(calls.first, 'GET /v2/health');
      expect(calls.where((r) => r.endsWith('/chats')), hasLength(2));
      expect(calls.where((r) => r.endsWith('/send-code')), hasLength(1));
      expect(calls.where((r) => r.endsWith('/verify-code')), hasLength(2));
      expect(calls, contains('GET /v2/chats'));
      expect(
        await const FlutterSecureStorage().read(
          key: 'vibic.refresh.$internalV2Url',
        ),
        isNull,
      );
      expect(await fresh().restoreSession(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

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
                  'block': 'none',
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
            'block': 'none',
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
    final api = VibicApi(
      baseUrl: _baseUrl,
      client: client,
      socketConnector: null,
    );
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
    expect(
      find.bySemanticsLabel('Записать голосовое сообщение'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Записать видеосообщение'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Записать видеосообщение'));
    await tester.pumpAndSettle();
    expect(find.text('Удерживай кнопку для записи'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Удерживай кнопку для записи'), findsNothing);
    await tester.tap(find.byTooltip('Вложение'));
    await tester.pumpAndSettle();
    for (final option in [
      'Фото из галереи',
      'Снять фото',
      'Видео из галереи',
      'Снять видео',
    ]) {
      expect(find.text(option), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.contains('/media/uploads')), isEmpty);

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

  testWidgets(
    'own profile reads and saves data, settings and device sessions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const storage = FlutterSecureStorage();
      await storage.write(key: _storageKey, value: 'previous-token');
      final profile = <String, Object?>{
        'id': 'me',
        'first_name': 'Анна',
        'last_name': null,
        'phone': '+79991234567',
        'username': 'anna_demo',
        'bio': 'На связи',
      };
      final settings = <String, Object>{
        'last_seen': 'contacts',
        'phone': 'nobody',
        'findable_by_phone': true,
        'push_enabled': true,
        'show_preview': true,
      };
      var remoteSession = true;
      var profileReads = 0;
      final client = MockClient((request) async {
        final action = '${request.method} ${request.url.path}';
        final body = request.body.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(request.body) as Map<String, dynamic>;
        switch (action) {
          case 'POST /v2/auth/refresh':
            return _json(_tokens('profile'));
          case 'GET /v2/me':
            profileReads++;
            return _json(profile);
          case 'GET /v2/chats':
            return _json({'items': [], 'next_cursor': null});
          case 'PATCH /v2/me':
            expectSync(body, {'first_name': 'Анна-Мария'});
            profile.addAll(body);
            return _json(profile);
          case 'GET /v2/me/settings':
            return _json(settings);
          case 'PATCH /v2/me/settings':
            expectSync(
              body,
              anyOf({'push_enabled': false}, {'last_seen': 'nobody'}),
            );
            settings.addAll(body.cast<String, Object>());
            return _json(settings);
          case 'GET /v2/me/sessions':
            return _json({
              'items': [
                {
                  'id': 'current',
                  'is_current': true,
                  'device_name': 'Pixel',
                  'platform': 'android',
                },
                if (remoteSession)
                  {
                    'id': 'other',
                    'is_current': false,
                    'device_name': 'Другой телефон',
                    'platform': 'android',
                  },
              ],
            });
          case 'DELETE /v2/me/sessions/other':
            remoteSession = false;
            return http.Response('', 204);
          default:
            throw StateError('Unexpected request $action');
        }
      });
      final api = VibicApi(
        baseUrl: _baseUrl,
        client: client,
        socketConnector: null,
      );
      await tester.pumpWidget(VibicApp(api: api));
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Профиль'));
      expect(find.text('Анна'), findsWidgets);
      expect(find.text('+7 (999) 123-45-67'), findsOneWidget);
      expect(find.text('@anna_demo'), findsOneWidget);
      expect(find.text('Выйти из аккаунта?'), findsNothing);
      await tap(find.byTooltip('Редактировать профиль'));
      await tester.enterText(find.byType(TextFormField).first, 'Анна-Мария');
      await tap(find.text('Сохранить'));
      expect(find.text('Анна-Мария'), findsOneWidget);

      await tap(find.text('Уведомления'));
      await tap(find.text('Push-уведомления'));
      expect(settings['push_enabled'], false);
      await tap(find.byTooltip('Назад'));

      await tap(find.text('Конфиденциальность'));
      await tap(find.text('Был(а) в сети'));
      await tap(find.text('Никто'));
      expect(settings['last_seen'], 'nobody');
      await tap(find.byTooltip('Назад'));
      await tap(find.byTooltip('Назад'));

      expect(find.text('2'), findsOneWidget);
      await tap(find.text('Подключённые устройства'));
      expect(find.text('Это устройство'), findsOneWidget);
      await tap(find.text('Завершить'));
      await tap(find.text('Завершить').last);
      expect(remoteSession, false);
      expect(find.text('Другой телефон'), findsNothing);
      await tap(find.byTooltip('Назад'));

      expect(find.text('1'), findsOneWidget);
      await tap(find.text('Тема оформления'));
      await tap(find.text('Светлая'));
      expect(find.text('Выберите тему оформления'), findsOneWidget);
      expect(
        Theme.of(tester.element(find.text('Светлая'))).brightness,
        Brightness.light,
      );
      await tap(find.byTooltip('Назад'));
      expect(
        Theme.of(tester.element(find.text('Анна-Мария'))).brightness,
        Brightness.light,
      );
      expect(await storage.read(key: 'vibic.appearance'), 'light');
      await tap(find.text('Чаты'));
      await tap(find.text('Профиль'));
      expect(profileReads, 3);
      expect(find.text('Анна-Мария'), findsOneWidget);
    },
  );

  test(
    'avatar bytes go to signed storage and are confirmed through the API',
    () async {
      const storage = FlutterSecureStorage();
      await storage.write(key: _storageKey, value: 'previous-token');
      final bytes = Uint8List.fromList([1, 2, 3]);
      final actions = <String>[];
      final client = MockClient((request) async {
        final action =
            '${request.method} ${request.url.host}${request.url.path}';
        actions.add(action);
        switch (action) {
          case 'POST test.vibic.invalid/v2/auth/refresh':
            return _json(_tokens('avatar'));
          case 'GET test.vibic.invalid/v2/me':
            return _json({'first_name': 'Анна'});
          case 'POST test.vibic.invalid/v2/media/uploads':
            expect(jsonDecode(request.body), {'kind': 'avatar', 'size': 3});
            return _json({
              'media_id': 'asset-id',
              'upload': {
                'url': 'https://media.vibic.invalid/avatar?sig=test',
                'method': 'PUT',
                'expires_at': '2099-01-01T00:00:00Z',
                'headers': {'Content-Length': '3'},
              },
            }, 201);
          case 'PUT media.vibic.invalid/avatar':
            expect(request.bodyBytes, bytes);
            expect(request.headers['authorization'], isNull);
            return http.Response('', 200);
          case 'POST test.vibic.invalid/v2/media/asset-id/complete':
            return _json({
              'id': 'asset-id',
              'kind': 'avatar',
              'file_size': 3,
              'blocked': false,
            });
          default:
            throw StateError('Unexpected request $action');
        }
      });
      final api = VibicApi(baseUrl: _baseUrl, client: client);
      await api.restoreSession();
      expect(await api.uploadAvatar(bytes), 'asset-id');
      expect(actions.skip(2), hasLength(3));
    },
  );
}
