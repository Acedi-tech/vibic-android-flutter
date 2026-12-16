// Explicit local demo entry point. The regular app never imports this file.
import 'dart:typed_data';

import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_mode.dart';
import 'demo_space.dart';
import 'session_home.dart';
import 'account_profile.dart';
import 'chats.dart';
import 'chat_api.dart';
import 'demo_chats.dart';
import 'login.dart';
import 'main.dart' show VibicApp;
import 'vibic_api.dart';

void main() {
  if (!localDemoEnabled)
    throw UnsupportedError('Missing isolated demo configuration.');
  runApp(const VibicApp.preview(LocalPreview()));
}

class LocalPreview extends StatefulWidget {
  const LocalPreview({super.key});

  @override
  State<LocalPreview> createState() => _LocalPreviewState();
}

class _LocalPreviewState extends State<LocalPreview> {
  _LocalAccount? _account;
  final _deleted = <String>{};
  bool _needsName = false;

  @override
  Widget build(BuildContext context) {
    final account = _account;
    if (account == null) {
      return LoginScreen.preview((phone) {
        setState(() {
          _needsName = _deleted.contains(phone);
          _account = _LocalAccount(phone, () {
            if (mounted) setState(() => _account = null);
          }, () => _deleted.add(phone));
        });
      });
    }
    if (_needsName)
      return RegistrationNameScreen(
        api: account,
        onSaved: (user) => setState(() {
          _deleted.remove(user['phone']);
          _needsName = false;
        }),
      );
    return ChatsScreen.preview(
      space: account.space,
      creationApi: account.creator,
      user: account.user,
      profile: (bottom) => OwnAccountProfile(
        bottomPadding: bottom,
        user: account.user,
        api: account,
        loadMedia: (_) async => throw _offline,
        onChanged: (updated) => setState(() => account.user = updated),
      ),
    );
  }
}

const _offline = VibicProblem('В демоверсии это действие недоступно.');

// Use the real profile screens, with no live network or server credentials.
class _LocalAccount extends VibicApi implements DemoAccount {
  _LocalAccount(String phone, this._onLogout, this._onDelete)
    : super(
        client: MockClient((_) async => throw _offline),
        socketConnector: null,
      ) {
    user['phone'] = phone;
  }

  final VoidCallback _onLogout, _onDelete;
  @override
  final space = DemoSpace();
  Uint8List? _avatar;
  final _sessions = <VibicJson>[
    {
      'id': 'local',
      'device_name': 'Этот iPhone',
      'platform': 'ios',
      'is_current': true,
    },
    {
      'id': 'tablet',
      'device_name': 'iPad · демо',
      'platform': 'ios',
      'is_current': false,
    },
    {
      'id': 'phone',
      'device_name': 'Pixel · демо',
      'platform': 'android',
      'is_current': false,
    },
  ];

  @override
  Future<SmsChallenge> sendDeletionCode() async =>
      const SmsChallenge(retryAfter: 30, codeLength: 6);
  @override
  Future<void> deleteAccount(String code) async {
    if (code != '123456')
      throw const VibicProblem('Неверный код. Попробуйте 123456.');
    _onDelete();
    _onLogout();
  }

  @override
  Future<VibicJson> completeRegistration(String name) async => user = {
    'id': 'local-preview',
    'first_name': name,
    'phone': user['phone'],
  };

  late final creator = _DemoCreator(this);

  @override
  Future<void> signOut() async => _onLogout();

  VibicJson user = {
    'id': 'local-preview',
    'first_name': 'Саша',
    'last_name': 'Миронов',
    'username': 'vibic_demo',
  };

  final VibicJson _settings = {
    'last_seen': 'contacts',
    'phone': 'contacts',
    'findable_by_phone': true,
    'push_enabled': false,
    'show_preview': true,
  };

  @override
  Future<VibicJson> getProfile() async => user;

  @override
  Future<VibicJson> updateProfile(VibicJson changes) async {
    if (changes.containsKey('avatar_media_id')) {
      if (changes['avatar_media_id'] == null) _avatar = null;
      changes = {
        ...changes,
        'avatar': _avatar == null ? null : {'bytes': _avatar},
      };
    }
    return user = {...user, ...changes};
  }

  @override
  Future<String> uploadAvatar(Uint8List bytes) async {
    _avatar = bytes;
    return 'local-avatar';
  }

  @override
  Future<VibicJson> authorized(
    String method,
    String path, {
    VibicJson? body,
    Map<String, String>? query,
    Set<int>? expectedStatuses,
    UploadCancellation? cancellation,
  }) async {
    switch ((method, path)) {
      case ('GET', '/me/sessions'):
        return {
          'items': [..._sessions],
        };
      case ('DELETE', '/me/sessions'):
        _sessions.removeWhere((s) => s['is_current'] != true);
        return {};
      case ('DELETE', final url) when url.startsWith('/me/sessions/'):
        _sessions.removeWhere(
          (s) => s['is_current'] != true && s['id'] == url.split('/').last,
        );
        return {};
      case ('GET', '/me/blocks'):
        return {
          'items': [
            for (final e in space.blocked.entries)
              {
                'user': <String, dynamic>{
                  'id': e.key,
                  'first_name': e.value.name,
                  'username': e.value.username,
                },
              },
          ],
        };
      case ('DELETE', final url) when url.startsWith('/me/blocks/'):
        space.blocked.remove(url.split('/').last);
        return {};
      case ('PATCH', '/me/settings'):
        _settings.addAll(body!);
        return {..._settings};
      case ('GET', '/me/settings'):
        return {..._settings};
      default:
        throw _offline;
    }
  }
}

// Only used by the creation forms. Conversations stay in local mode.
class _DemoCreator extends ChatApi {
  _DemoCreator(super.api);

  final _usernames = {
    for (final chat in [...demoChats, ...demoChannels])
      if (chat.username != null) chat.username!,
  };

  @override
  Future<PreviewChat> createChannel({
    required String name,
    required String username,
    required String description,
  }) async {
    if (!_usernames.add(username)) {
      throw const VibicProblem('Это публичное имя уже занято');
    }
    return PreviewChat(
      type: ChatType.community,
      name: name,
      username: username,
      isChannel: true,
      bio: description,
      initials: chatInitials(name),
      preview: '',
      time: '',
    );
  }

  @override
  Future<({PreviewChat chat, int? skipped})> createGroup({
    required String name,
    required String description,
    required List<String> invitees,
  }) async => (
    chat: PreviewChat(
      type: ChatType.community,
      name: name,
      bio: description,
      initials: chatInitials(name),
      preview: '',
      time: '',
      localMembers: List.unmodifiable(invitees),
    ),
    skipped: 0,
  );
}
