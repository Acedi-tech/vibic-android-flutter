import 'package:uuid/uuid.dart';

import 'vibic_api.dart';

enum ReportReason {
  childAbuse('child_abuse'),
  drugsExtremism('drugs_extremism'),
  pornography('pornography'),
  fraud('fraud'),
  violence('violence'),
  spam('spam'),
  other('other');

  const ReportReason(this.value);
  final String value;
}

final _uuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
const _invalid = VibicProblem('Проверьте, на что вы хотите пожаловаться.');

/// One explicit choice. A manual retry reuses its key and immutable selection.
/// The API resolves the target and captures evidence. Never upload a local copy.
class ReportSubmission {
  ReportSubmission._(this._api, ReportReason reason, VibicJson fields)
    : _session = _api.activeSession,
      _body = Map.unmodifiable({
        'client_report_id': const Uuid().v4(),
        'reason': reason.value,
        ...fields,
      }) {
    if (_session == null)
      throw const VibicProblem('Войдите снова.', status: 401);
  }
  factory ReportSubmission.user(VibicApi api, ReportReason reason, String id) {
    if (!_uuid.hasMatch(id) ||
        id.toLowerCase() == api.activeSession?.account.toLowerCase())
      throw _invalid;
    return ReportSubmission._(api, reason, {'subject': 'user', 'user_id': id});
  }
  factory ReportSubmission.channel(
    VibicApi api,
    ReportReason reason,
    String id, {
    required String? role,
  }) {
    if (!_uuid.hasMatch(id) || !const {null, 'subscriber'}.contains(role))
      throw _invalid;
    return ReportSubmission._(api, reason, {
      'subject': 'channel',
      'chat_id': id,
    });
  }
  factory ReportSubmission.messages(
    VibicApi api,
    ReportReason reason, {
    required String chatId,
    required String chatType,
    required String? role,
    required List<VibicJson> messages,
  }) {
    final channel = chatType == 'channel';
    if (!_uuid.hasMatch(chatId) ||
        !const {'private', 'group', 'channel'}.contains(chatType) ||
        messages.isEmpty ||
        messages.length > 10 ||
        (channel && !const {null, 'subscriber'}.contains(role)))
      throw _invalid;
    final ids = <String>[];
    String? author;
    for (final message in messages) {
      final id = message['id'];
      if (id is! String ||
          !_uuid.hasMatch(id) ||
          message['chat_id'] != chatId ||
          message['type'] == 'system' ||
          message['deleted'] == true ||
          ids.contains(id.toLowerCase()))
        throw _invalid;
      if (!channel) {
        final sender = message['sender'];
        if (sender is! VibicJson || message['is_mine'] != false) throw _invalid;
        final user = sender['id'];
        if (user is! String ||
            !_uuid.hasMatch(user) ||
            user.toLowerCase() == api.activeSession?.account.toLowerCase() ||
            (author != null && author != user.toLowerCase()))
          throw _invalid;
        author = user.toLowerCase();
      }
      ids.add(id.toLowerCase());
    }
    return ReportSubmission._(api, reason, {
      'subject': 'messages',
      'chat_id': chatId,
      'message_ids': List<String>.unmodifiable(ids),
    });
  }
  final VibicApi _api;
  final ({Uri server, String account, int generation})? _session;
  final VibicJson _body;
  Future<void>? _pending;
  bool _submitted = false;
  Future<void> submit() async {
    if (_session != _api.activeSession)
      throw const VibicProblem('Войдите снова.', status: 401);
    if (_submitted) return;
    await (_pending ??= _send().whenComplete(() {
      _pending = null;
    }));
  }

  Future<void> _send() async {
    final result = await _api.authorized(
      'POST',
      '/reports',
      body: _body,
      expectedStatuses: const {200, 201},
    );
    final id = result['id'], time = result['created_at'];
    if (id is! String ||
        !_uuid.hasMatch(id) ||
        time is! String ||
        DateTime.tryParse(time) == null) {
      throw const VibicProblem('Сервер не подтвердил получение жалобы.');
    }
    _submitted = true;
  }
}
