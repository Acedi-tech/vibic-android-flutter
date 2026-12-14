import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart' show Phone;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

http.Response _json(Object body, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), code);

void main() {
  testWidgets(
    'imports contacts with consent, searches aliases and looks up only the selected number',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final baseUrl = Uri.parse('https://vibic.test/v2');
      FlutterSecureStorage.setMockInitialValues({
        'vibic.refresh.$baseUrl': 'old-token',
      });
      const contactsChannel = MethodChannel('flutter_contacts');
      final messenger = tester.binding.defaultBinaryMessenger;
      var permission = 'notDetermined';
      var permissionRequests = 0;
      var contactReads = 0;
      messenger.setMockMethodCallHandler(contactsChannel, (call) async {
        switch (call.method) {
          case 'permissions.check':
            expect(call.arguments, {'type': 'read'});
            return permission;
          case 'permissions.request':
            expect(call.arguments, {'type': 'read'});
            permission = ++permissionRequests == 1 ? 'denied' : 'granted';
            return permission;
          case 'crud.getAll':
            expect(permission, 'granted');
            expect((call.arguments as Map)['properties'], ['phone']);
            contactReads++;
            return [
              {
                'id': 'one',
                'displayName': 'Артём с работы',
                'phones': [
                  const Phone(number: '8 (999) 123-45-67').toJson(),
                  const Phone(number: '+7 999 123 45 67').toJson(),
                  const Phone(number: '+44 7700 900123').toJson(),
                ],
              },
              {
                'id': 'two',
                'displayName': 'Света мастер',
                'phones': [const Phone(number: '9991112233').toJson()],
              },
            ];
          default:
            throw StateError('Unexpected contacts method ${call.method}');
        }
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(contactsChannel, null),
      );

      final lookedUp = <String>[];
      final client = MockClient((request) async {
        switch ('${request.method} ${request.url.path}') {
          case 'POST /v2/auth/refresh':
            return _json({
              'access_token': 'access',
              'refresh_token': 'refresh',
              'access_expires_at': '2099-01-01T00:00:00Z',
            });
          case 'GET /v2/me':
            return _json({'id': 'me', 'first_name': 'Анна'});
          case 'GET /v2/chats':
            return _json({'items': [], 'next_cursor': null});
          case 'POST /v2/users/lookup':
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body.keys, ['phone']);
            expect(request.headers['authorization'], 'Bearer access');
            final phone = body['phone'] as String;
            lookedUp.add(phone);
            return phone == '+79991234567'
                ? _json({'id': 'friend', 'first_name': 'Имя в Vibic'})
                : _json({'code': 'not_found'}, 404);
          case 'POST /v2/chats/private':
            expect(jsonDecode(request.body), {'user_id': 'friend'});
            return _json({
              'id': 'private-chat',
              'type': 'private',
              'block': 'none',
              'peer': {'id': 'friend', 'first_name': 'Имя в Vibic'},
            }, 201);
          case 'GET /v2/chats/private-chat/messages':
            return _json({'items': []});
          default:
            throw StateError('Unexpected request ${request.url.path}');
        }
      });
      final api = VibicApi(
        baseUrl: baseUrl,
        client: client,
        socketConnector: null,
      );
      await tester.pumpWidget(VibicApp(api: api));
      await tester.pumpAndSettle();
      expect(permissionRequests, 0);
      expect(contactReads, 0);

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('Новый чат'));
      await tap(find.text('Импортировать контакты'));
      expect(
        find.text('Для импорта нужен доступ к контактам.'),
        findsOneWidget,
      );
      expect(contactReads, 0);
      await tap(find.text('Импортировать контакты'));
      expect(contactReads, 1);
      expect(lookedUp, isEmpty);

      await tester.enterText(find.byType(TextField), 'работы артем');
      await tester.pumpAndSettle();
      expect(find.text('Артём с работы'), findsOneWidget);
      expect(find.text('Света мастер'), findsNothing);
      expect(lookedUp, isEmpty);
      await tap(find.text('Артём с работы'));
      expect(find.text('Выберите номер для поиска в Vibic'), findsOneWidget);
      expect(find.text('+7 999 123 45 67'), findsNothing);
      expect(lookedUp, isEmpty);
      await tap(find.text('8 (999) 123-45-67'));
      expect(lookedUp, ['+79991234567']);
      expect(find.text('Имя в Vibic'), findsOneWidget);

      await tap(find.byTooltip('Назад'));
      await tester.enterText(find.byType(TextField), 'артем');
      await tester.pumpAndSettle();
      expect(find.text('Артём с работы'), findsOneWidget);
      await tap(find.text('Артём с работы'));
      await tap(find.text('+44 7700 900123'));
      expect(lookedUp, ['+79991234567', '+447700900123']);
      expect(
        find.text('Пользователь Vibic по этому номеру не найден.'),
        findsOneWidget,
      );
    },
  );
}
