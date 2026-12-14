import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSwitch;
import 'package:material_ui/material_ui.dart';

import 'account_api.dart';
import 'account_ui.dart';
import 'chat_api.dart';
import 'theme.dart';
import 'vibic_api.dart';

const _privacyLabels = {
  'everybody': 'Все',
  'contacts': 'Собеседники',
  'nobody': 'Никто',
};

class AccountSettingsPage extends StatefulWidget {
  const AccountSettingsPage({
    required this.api,
    required this.loadMedia,
    this.notifications = false,
    this.onPushChanged,
    super.key,
  });

  final VibicApi api;
  final Future<Uri> Function(String) loadMedia;
  final bool notifications;
  final ValueChanged<bool>? onPushChanged;

  @override
  State<AccountSettingsPage> createState() => _AccountSettingsPageState();
}

class _AccountSettingsPageState extends State<AccountSettingsPage> {
  VibicJson? _settings;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final settings = await widget.api.accountSettings();
      if (mounted) setState(() => _settings = settings);
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<bool> _update(String field, Object value) async {
    if (_saving) return false;
    setState(() => _saving = true);
    try {
      final settings = await widget.api.accountSettings(
        field: field,
        value: value,
      );
      if (field == 'push_enabled' && settings['push_enabled'] is bool) {
        widget.onPushChanged?.call(settings['push_enabled'] as bool);
      }
      if (mounted) setState(() => _settings = settings);
      return true;
    } on VibicProblem catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _toggle(String key, String label, String hint) {
    final colors = VibicPalette.of(context);
    final value = _settings![key] == true;
    final onChanged = _saving ? null : (bool enabled) => _update(key, enabled);
    return AccountRow(
      title: label,
      subtitle: hint,
      height: 66,
      onTap: onChanged == null ? null : () => onChanged(!value),
      trailing: Semantics(
        label: label,
        child: CupertinoSwitch(
          value: value,
          onChanged: onChanged,
          activeTrackColor: colors[VibicColor.loginAction],
        ),
      ),
    );
  }

  Widget _visibility(String key, String title, String prompt) => AccountRow(
    title: title,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AccountHint(_privacyLabels[_settings![key]] ?? '', size: 13),
        const SizedBox(width: 10),
        const AssetIcon('account-next', 15),
      ],
    ),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _PrivacyChoicePage(
          title: title,
          prompt: prompt,
          selected: _settings![key] as String?,
          onSelect: (value) => _update(key, value),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final notifications = widget.notifications;
    final error = _error;
    return AccountPage(
      title: notifications ? 'Уведомления' : 'Конфиденциальность',
      busy: _saving,
      child: error != null
          ? _AccountRetry(error, _load)
          : _settings == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 31, 16, 24),
              children: [
                AccountSection(notifications ? 'УВЕДОМЛЕНИЯ' : 'ВИДИМОСТЬ'),
                if (notifications) ...[
                  AccountPanel(
                    rows: [
                      _toggle(
                        'push_enabled',
                        'Push-уведомления',
                        'Получать уведомления о сообщениях',
                      ),
                      _toggle(
                        'show_preview',
                        'Текст сообщения',
                        'Показывать содержимое в уведомлении',
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 16, 12, 0),
                    child: AccountHint(
                      'Если скрыть текст, в уведомлении будет «Vibic · Новое сообщение».',
                    ),
                  ),
                ] else ...[
                  AccountPanel(
                    rows: [
                      _visibility(
                        'last_seen',
                        'Был(а) в сети',
                        'Кто видит, когда вы были в сети?',
                      ),
                      _visibility(
                        'phone',
                        'Номер телефона',
                        'Кто видит ваш номер телефона?',
                      ),
                      _toggle(
                        'findable_by_phone',
                        'Поиск по номеру',
                        'Разрешить находить меня по телефону',
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  AccountPanel(
                    rows: [
                      AccountRow(
                        title: 'Чёрный список',
                        trailing: const AssetIcon('account-next', 15),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => AccountCollectionPage(
                              api: widget.api,
                              loadMedia: widget.loadMedia,
                              blocked: true,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}

class _PrivacyChoicePage extends StatefulWidget {
  const _PrivacyChoicePage({
    required this.title,
    required this.prompt,
    required this.selected,
    required this.onSelect,
  });

  final String title;
  final String prompt;
  final String? selected;
  final Future<bool> Function(String) onSelect;

  @override
  State<_PrivacyChoicePage> createState() => _PrivacyChoicePageState();
}

class _PrivacyChoicePageState extends State<_PrivacyChoicePage> {
  late String? _selected = widget.selected;
  bool _saving = false;

  Future<void> _select(String choice) async {
    if (_saving || _selected == choice) return;
    setState(() => _saving = true);
    final saved = await widget.onSelect(choice);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved) _selected = choice;
    });
  }

  @override
  Widget build(BuildContext context) => AccountPage(
    title: widget.title,
    busy: _saving,
    child: ListView(
      padding: const EdgeInsets.fromLTRB(16, 34, 16, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
          child: Text(widget.prompt, style: const TextStyle(fontSize: 14)),
        ),
        AccountPanel(
          rows: [
            for (final choice in _privacyLabels.entries)
              Semantics(
                selected: _selected == choice.key,
                child: AccountRow(
                  title: choice.value,
                  trailing: _selected == choice.key
                      ? const AssetIcon('account-check', 18)
                      : null,
                  onTap: _saving ? null : () => _select(choice.key),
                ),
              ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 16, 12, 0),
          child: AccountHint(
            'Собеседники — люди, с которыми у вас есть взаимный личный чат.',
          ),
        ),
      ],
    ),
  );
}

class AccountCollectionPage extends StatefulWidget {
  const AccountCollectionPage({
    required this.api,
    required this.loadMedia,
    this.blocked = false,
    this.onCountChanged,
    super.key,
  });

  final VibicApi api;
  final Future<Uri> Function(String) loadMedia;
  final bool blocked;
  final ValueChanged<int>? onCountChanged;

  @override
  State<AccountCollectionPage> createState() => _AccountCollectionPageState();
}

class _AccountCollectionPageState extends State<AccountCollectionPage> {
  List<VibicJson>? _items;
  String? _error;
  bool _busy = false;

  String get _path => widget.blocked ? '/me/blocks' : '/me/sessions';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final items = await widget.api.accountCollection(blocked: widget.blocked);
      if (mounted) {
        setState(() => _items = items);
        widget.onCountChanged?.call(items.length);
      }
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _remove({String? id}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final url = id == null ? _path : '$_path/${Uri.encodeComponent(id)}';
      await widget.api.authorized('DELETE', url, expectedStatuses: const {204});
      if (mounted) {
        setState(() {
          _items!.removeWhere((row) {
            if (widget.blocked) return (row['user'] as VibicJson)['id'] == id;
            return id == null ? row['is_current'] != true : row['id'] == id;
          });
        });
        widget.onCountChanged?.call(_items!.length);
      }
    } on VibicProblem catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke(String? id) async {
    if (_busy) return;
    final confirmed = await confirmAccountAction(
      context,
      title: id == null ? 'Завершить все другие сеансы?' : 'Завершить сеанс?',
      action: 'Завершить',
      destructive: true,
    );
    if (mounted && confirmed) await _remove(id: id);
  }

  Widget _session(VibicJson session) {
    final platform = switch (session['platform']) {
      'android' => 'Android',
      'ios' => 'iOS',
      'web' => 'Браузер',
      _ => 'Устройство',
    };
    final stamp = DateTime.tryParse(session['last_used_at'] as String? ?? '')
        ?.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final current = session['is_current'] == true;
    final name = session['device_name'] as String?;
    return AccountRow(
      title: name == null || name.isEmpty ? platform : name,
      subtitle: current || stamp == null
          ? platform
          : '$platform · ${localizations.formatShortDate(stamp)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(stamp))}',
      leading: const AccountIconTile('account-session', size: 22, width: 38),
      height: 75,
      trailing: current
          ? Text(
              'Это устройство',
              style: TextStyle(
                fontSize: 13,
                color: VibicPalette.of(context)[VibicColor.accent],
              ),
            )
          : TextButton(
              onPressed: _busy ? null : () => _revoke(session['id'] as String),
              style: TextButton.styleFrom(foregroundColor: accountDanger),
              child: const Text('Завершить', style: TextStyle(fontSize: 13)),
            ),
    );
  }

  Widget _blockedUser(VibicJson user) {
    final person = userPreview(user);
    return AccountRow(
      title: person.name,
      subtitle: person.username == null ? null : '@${person.username}',
      leading: ChatAvatar(person, size: 44, loadMedia: widget.loadMedia),
      height: 75,
      trailing: TextButton(
        onPressed: _busy ? null : () => _remove(id: user['id'] as String),
        child: const Text('Разблокировать', style: TextStyle(fontSize: 13)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final error = _error;
    return AccountPage(
      title: widget.blocked ? 'Чёрный список' : 'Устройства',
      child: error != null
          ? _AccountRetry(error, _load)
          : items == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _busy ? () async {} : _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 31, 16, 24),
                children: widget.blocked
                    ? _blockedContent(items)
                    : _sessionContent(items),
              ),
            ),
    );
  }

  List<Widget> _blockedContent(List<VibicJson> items) => [
    const AccountSection('ЗАБЛОКИРОВАННЫЕ'),
    if (items.isEmpty)
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: AccountHint('Заблокированных пользователей нет', size: 14),
      )
    else ...[
      AccountPanel(
        rows: [
          for (final item in items) _blockedUser(item['user'] as VibicJson),
        ],
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(12, 16, 12, 0),
        child: AccountHint(
          'В личном чате с заблокированным человеком вы не можете писать друг другу.',
        ),
      ),
    ],
  ];

  List<Widget> _sessionContent(List<VibicJson> items) {
    final current = items.where((row) => row['is_current'] == true);
    final others = items.where((row) => row['is_current'] != true).toList();
    return [
      if (current.isNotEmpty) ...[
        const AccountSection('ТЕКУЩИЙ СЕАНС'),
        AccountPanel(rows: current.map(_session).toList()),
        const SizedBox(height: 28),
      ],
      AccountSection('ДРУГИЕ СЕАНСЫ · ${others.length}'),
      if (others.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: AccountHint('Других активных сеансов нет', size: 14),
        )
      else ...[
        AccountPanel(rows: others.map(_session).toList()),
        const SizedBox(height: 16),
        AccountPanel(
          rows: [
            TextButton(
              onPressed: _busy ? null : () => _revoke(null),
              style: TextButton.styleFrom(
                foregroundColor: accountDanger,
                minimumSize: const Size(0, 50),
              ),
              child: const Text('Завершить все другие сеансы'),
            ),
          ],
        ),
      ],
    ];
  }
}

class _AccountRetry extends StatelessWidget {
  const _AccountRetry(this.message, this.retry);
  final String message;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message, textAlign: TextAlign.center),
          TextButton(onPressed: retry, child: const Text('Повторить')),
        ],
      ),
    ),
  );
}
