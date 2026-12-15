import 'dart:async';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'account_api.dart';
import 'account_settings.dart';
import 'account_ui.dart';
import 'chat_api.dart';
import 'theme.dart';
import 'vibic_api.dart';
import 'vibic_link.dart';

class OwnAccountProfile extends StatefulWidget {
  const OwnAccountProfile({
    required this.bottomPadding,
    required this.user,
    required this.api,
    required this.loadMedia,
    required this.onChanged,
    this.onPushChanged,
    super.key,
  });

  final VibicJson user;
  final VibicApi api;
  final Future<Uri> Function(String) loadMedia;
  final double bottomPadding;
  final ValueChanged<VibicJson> onChanged;
  final ValueChanged<bool>? onPushChanged;

  @override
  State<OwnAccountProfile> createState() => _OwnAccountProfileState();
}

class _OwnAccountProfileState extends State<OwnAccountProfile> {
  bool _refreshing = false;
  bool _signingOut = false;
  int? _sessionCount;
  int _countRevision = 0;

  void _showSessions(int count) {
    if (!mounted) return;
    _countRevision++;
    setState(() => _sessionCount = count);
  }

  Future<void> _refreshSessionCount() async {
    final revision = ++_countRevision;
    try {
      final items = await widget.api.accountCollection(blocked: false);
      if (revision == _countRevision) _showSessions(items.length);
    } on VibicProblem {
      // An unavailable list must not be displayed as zero active devices.
      if (mounted && revision == _countRevision)
        setState(() => _sessionCount = null);
    }
  }

  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    unawaited(_refreshSessionCount());
    setState(() {
      _refreshing = true;
      _error = null;
    });
    try {
      final user = await widget.api.getProfile();
      if (mounted) widget.onChanged(user);
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _edit() async {
    final updated = await Navigator.of(context).push<VibicJson>(
      MaterialPageRoute(
        builder: (_) => _EditAccountProfile(
          user: widget.user,
          api: widget.api,
          loadMedia: widget.loadMedia,
        ),
      ),
    );
    if (mounted && updated != null) widget.onChanged(updated);
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    final confirmed = await confirmAccountAction(
      context,
      title: 'Выйти из аккаунта?',
      action: 'Выйти',
    );
    if (!mounted || !confirmed) return;
    setState(() => _signingOut = true);
    try {
      await widget.api.signOut();
    } on VibicProblem catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  void _qr(String username) {
    final url = UsernameLink(username).url;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('@$username'),
        content: Center(
          heightFactor: 1,
          child: QrImageView(
            data: url,
            size: 176,
            backgroundColor: Colors.white,
            semanticsLabel: 'QR-код профиля',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Скопировать ссылку'),
          ),
        ],
      ),
    );
  }

  void _comingSoon() {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Раздел готовится')));
  }

  void _appearance() => _open(const _AppearancePage());

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final colors = VibicPalette.of(context);
    final username = (user['username'] as String?)?.trim() ?? '';
    final phone = user['phone'] as String?;
    final bio = (user['bio'] as String?)?.trim() ?? '';
    final theme = _themeNames[VibicAppearance.of(context).mode]!;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, 0, 16, widget.bottomPadding),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 15, bottom: 8),
                  child: Column(
                    children: [
                      _AccountAvatar(
                        user: user,
                        size: 76,
                        loadMedia: widget.loadMedia,
                      ),
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 36),
                        child: Text(
                          displayName(user),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: colors[VibicColor.text],
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (phone != null)
                        AccountHint(_displayPhone(phone), size: 14),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 0,
                right: -4,
                child: Row(
                  children: [
                    if (username.isNotEmpty) ...[
                      AccountIconButton(
                        label: 'QR-код профиля',
                        icon: 'account-qr',
                        onPressed: () => _qr(username),
                      ),
                      const SizedBox(width: 8),
                    ],
                    AccountIconButton(
                      label: 'Редактировать профиль',
                      icon: 'account-pencil',
                      onPressed: _refreshing ? null : _edit,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AccountRow(
                title: error,
                trailing: TextButton(
                  onPressed: _refresh,
                  child: const Text('Повторить'),
                ),
              ),
            ),
          if (username.isNotEmpty)
            _ProfileField(
              value: '@$username',
              label: 'username',
              onTap: _refreshing ? null : _edit,
              trailing: SizedBox.square(
                dimension: 36,
                child: IconButton(
                  tooltip: 'QR-код username',
                  onPressed: () => _qr(username),
                  icon: const AssetIcon('account-field-qr', 19),
                  padding: EdgeInsets.zero,
                ),
              ),
            ),
          if (username.isNotEmpty && bio.isNotEmpty) const SizedBox(height: 4),
          if (bio.isNotEmpty)
            _ProfileField(
              value: bio,
              label: 'О себе',
              onTap: _refreshing ? null : _edit,
            ),
          if (username.isNotEmpty || bio.isNotEmpty) const SizedBox(height: 7),
          const AccountSection('АККАУНТ'),
          AccountPanel(
            rows: [
              _profileRow('Уведомления', 'account-bell', 'Звуки, вибрация', () {
                _open(
                  AccountSettingsPage(
                    api: widget.api,
                    loadMedia: widget.loadMedia,
                    notifications: true,
                    onPushChanged: widget.onPushChanged,
                  ),
                );
              }),
              _profileRow(
                'Конфиденциальность',
                'account-shield',
                'Блокировка, скрытие',
                () {
                  _open(
                    AccountSettingsPage(
                      api: widget.api,
                      loadMedia: widget.loadMedia,
                    ),
                  );
                },
              ),
              _profileRow(
                'Подключённые устройства',
                'account-device',
                _sessionCount?.toString(),
                () {
                  _open(
                    AccountCollectionPage(
                      api: widget.api,
                      onCountChanged: _showSessions,
                      loadMedia: widget.loadMedia,
                    ),
                  );
                },
              ),
              _profileRow(
                'Тема оформления',
                'account-theme',
                theme,
                _appearance,
              ),
              _profileRow('О приложении', 'account-info', 'Версия 0.1.0', () {
                showAboutDialog(
                  context: context,
                  applicationName: 'Vibic',
                  applicationVersion: '0.1.0',
                );
              }),
            ],
          ),
          const SizedBox(height: 10),
          const AccountSection('ПОДДЕРЖКА'),
          AccountPanel(
            rows: [
              _profileRow(
                'Помощь',
                'account-help',
                'Часто задаваемые вопросы',
                _comingSoon,
              ),
              _profileRow('Оценить Vibic', 'account-star', null, _comingSoon),
            ],
          ),
          const SizedBox(height: 10),
          AccountPanel(
            rows: [
              AccountRow(
                title: _signingOut ? 'Выходим…' : 'Выйти из аккаунта',
                titleColor: colors[VibicColor.error],
                height: 48,
                onTap: _signingOut ? null : _signOut,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _profileRow(
    String title,
    String icon,
    String? subtitle,
    VoidCallback onTap,
  ) => AccountRow(
    title: title,
    subtitle: subtitle,
    leading: AccountIconTile(icon),
    titleColor: VibicPalette.of(context)[VibicColor.text],
    trailing: AssetIcon(
      'account-next',
      16,
      tint: VibicPalette.of(context)[VibicColor.secondaryText],
    ),
    height: 47,
    compact: true,
    onTap: onTap,
  );
}

const _themeNames = {ThemeMode.dark: 'Тёмная', ThemeMode.light: 'Светлая'};

class _AppearancePage extends StatelessWidget {
  const _AppearancePage();

  @override
  Widget build(BuildContext context) {
    final appearance = VibicAppearance.of(context);
    final colors = VibicPalette.of(context);
    return AccountPage(
      title: 'Тема оформления',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 29, 16, 16),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: AccountHint('Выберите тему оформления', size: 13),
          ),
          AccountPanel(
            rows: [
              for (final option in _themeNames.entries)
                Semantics(
                  checked: appearance.mode == option.key,
                  inMutuallyExclusiveGroup: true,
                  child: InkWell(
                    onTap: () {
                      if (appearance.mode != option.key)
                        appearance.onChanged(option.key);
                    },
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 52),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 16,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                option.value,
                                style: TextStyle(
                                  color: colors[VibicColor.text],
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            if (appearance.mode == option.key)
                              AssetIcon(
                                'account-check',
                                20,
                                tint: colors[VibicColor.accent],
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProfileField extends StatelessWidget {
  const _ProfileField({
    required this.value,
    required this.label,
    required this.onTap,
    this.trailing,
  });
  final String value;
  final String label;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Material(
    color: VibicPalette.of(context)[VibicColor.surface],
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 49),
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      height: 1.24,
                      color: VibicPalette.of(context)[VibicColor.text],
                    ),
                  ),
                  const SizedBox(height: 2),
                  AccountHint(label),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    ),
  );
}

class _AccountAvatar extends StatelessWidget {
  const _AccountAvatar({
    required this.user,
    required this.size,
    required this.loadMedia,
    this.preview,
    this.removed = false,
  });

  final VibicJson user;
  final double size;
  final Future<Uri> Function(String) loadMedia;
  final Uint8List? preview;
  final bool removed;

  @override
  Widget build(BuildContext context) {
    final initial = chatInitials(displayName(user)).characters
        .take(1)
        .toString();
    final initials = CircleAvatar(
      radius: size / 2,
      backgroundColor: const Color(0xffb260f3),
      foregroundColor: const Color(0xff2a1838),
      child: Text(
        initial,
        style: TextStyle(fontSize: size * 0.48, fontWeight: FontWeight.w700),
      ),
    );
    final image = preview;
    final mediaId = (user['avatar'] as VibicJson?)?['id'] as String?;
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: image != null
            ? Image.memory(
                image,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => initials,
              )
            : mediaId != null && !removed
            ? ServerImage(
                id: mediaId,
                loadMedia: loadMedia,
                fit: BoxFit.cover,
                fallback: initials,
              )
            : initials,
      ),
    );
  }
}

String _displayPhone(String phone) {
  if (!RegExp(r'^\+7\d{10}$').hasMatch(phone)) return phone;
  return '+7 (${phone.substring(2, 5)}) ${phone.substring(5, 8)}-${phone.substring(8, 10)}-${phone.substring(10)}';
}

class _EditAccountProfile extends StatefulWidget {
  const _EditAccountProfile({
    required this.user,
    required this.api,
    required this.loadMedia,
  });
  final VibicJson user;
  final VibicApi api;
  final Future<Uri> Function(String) loadMedia;

  @override
  State<_EditAccountProfile> createState() => _EditAccountProfileState();
}

enum _AvatarAction { gallery, camera, remove }

class _EditAccountProfileState extends State<_EditAccountProfile> {
  final _form = GlobalKey<FormState>();
  late final _first = TextEditingController(
    text: widget.user['first_name'] as String?,
  );
  late final _last = TextEditingController(
    text: widget.user['last_name'] as String?,
  );
  late final _username = TextEditingController(
    text: widget.user['username'] as String?,
  );
  late final _bio = TextEditingController(text: widget.user['bio'] as String?);
  Uint8List? _photo;
  String? _uploaded;
  bool _removePhoto = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _username.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _choosePhoto() async {
    final action = await showModalBottomSheet<_AvatarAction>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Выбрать из галереи'),
              onTap: () => Navigator.pop(context, _AvatarAction.gallery),
            ),
            ListTile(
              title: const Text('Сделать фото'),
              onTap: () => Navigator.pop(context, _AvatarAction.camera),
            ),
            if (_photo != null ||
                (widget.user['avatar'] != null && !_removePhoto))
              ListTile(
                title: const Text('Удалить фотографию'),
                onTap: () => Navigator.pop(context, _AvatarAction.remove),
              ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == _AvatarAction.remove) {
      setState(() {
        _photo = null;
        _uploaded = null;
        _removePhoto = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final image = await ImagePicker().pickImage(
        source: action == _AvatarAction.camera
            ? ImageSource.camera
            : ImageSource.gallery,
        preferredCameraDevice: CameraDevice.front,
        maxWidth: 640,
        maxHeight: 640,
        imageQuality: 88,
        requestFullMetadata: false,
      );
      if (image == null || !mounted) return;
      if (await image.length() > 5 * 1024 * 1024) {
        throw const VibicProblem('Выберите фотографию размером до 5 МБ.');
      }
      final bytes = await image.readAsBytes();
      if (mounted)
        setState(() {
          _photo = bytes;
          _uploaded = null;
          _removePhoto = false;
        });
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) setState(() => _error = 'Не удалось открыть фотографию.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final current = widget.user;
      final changes = <String, dynamic>{};
      final fields = {
        'first_name': _first.text.trim(),
        'last_name': _last.text.trim(),
        'username': _username.text.trim().toLowerCase(),
        'bio': _bio.text.trim(),
      };
      for (final entry in fields.entries) {
        final value = entry.value.isEmpty ? null : entry.value;
        if (value != current[entry.key]) changes[entry.key] = value;
      }
      if (_photo case final photo?) {
        changes['avatar_media_id'] = _uploaded ??= await widget.api
            .uploadAvatar(photo);
      } else if (_removePhoto && current['avatar'] != null) {
        changes['avatar_media_id'] = null;
      }
      final updated = changes.isEmpty
          ? current
          : await widget.api.updateProfile(changes);
      if (mounted) Navigator.pop(context, updated);
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deletion() async {
    final confirmed = await confirmAccountAction(
      context,
      title: 'Удалить аккаунт?',
      action: 'Отправить SMS',
      description:
          'После подтверждения кодом из SMS аккаунт будет удалён без возможности восстановления. '
          'Все сеансы завершатся. Сообщения останутся от имени удалённого аккаунта.\n\n'
          'Ваши группы перейдут к старейшему администратору или участнику. '
          'Каналы перейдут к старейшему администратору. Каналы без администраторов будут удалены.',
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _AccountDeletionPage(api: widget.api),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = widget.user['phone'] as String?;
    return AccountPage(
      title: 'Редактировать профиль',
      busy: _busy,
      footer: FilledButton(
        onPressed: _busy ? null : _save,
        style: FilledButton.styleFrom(
          backgroundColor: VibicPalette.of(context)[VibicColor.composeAction],
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        child: Text(_busy ? 'Подождите…' : 'Сохранить'),
      ),
      child: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 15, 16, 8),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            Center(
              child: SizedBox.square(
                dimension: 88,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    _AccountAvatar(
                      user: widget.user,
                      size: 88,
                      loadMedia: widget.loadMedia,
                      preview: _photo,
                      removed: _removePhoto,
                    ),
                    Positioned(
                      right: -4,
                      bottom: 3,
                      child: SizedBox.square(
                        dimension: 32,
                        child: IconButton(
                          tooltip: 'Изменить фотографию',
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                            backgroundColor: VibicPalette.of(
                              context,
                            )[VibicColor.composeAction],
                          ),
                          onPressed: _busy ? null : _choosePhoto,
                          icon: const AssetIcon('account-camera', 16),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            const AccountSection('Ваше имя'),
            _field(
              _first,
              'Имя',
              limit: 64,
              validator: (name) => name!.trim().isEmpty ? 'Введите имя' : null,
            ),
            const SizedBox(height: 8),
            _field(_last, 'Фамилия', limit: 64),
            const SizedBox(height: 18),
            const AccountSection('Информация о вас'),
            if (phone != null) ...[
              Semantics(
                label: 'Номер телефона',
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: VibicPalette.of(context)[VibicColor.surface],
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const AssetIcon('account-phone', 20),
                      const SizedBox(width: 10),
                      Expanded(child: Text(_displayPhone(phone))),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            _field(
              _username,
              'username',
              prefix: '@',
              limit: 32,
              validator: (input) {
                final value = input!.trim();
                return value.isEmpty ||
                        RegExp(r'^[A-Za-z_][A-Za-z0-9_]{4,31}$').hasMatch(value)
                    ? null
                    : 'От 5 до 32 латинских букв, цифр или «_». Первый символ не цифра.';
              },
            ),
            const SizedBox(height: 18),
            const AccountSection('О себе'),
            _field(_bio, 'О себе', limit: 150, lines: 3),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error,
                  style: const TextStyle(color: accountDanger),
                ),
              ),
            const SizedBox(height: 12),
            AccountPanel(
              rows: [
                AccountRow(
                  title: 'Удалить аккаунт',
                  titleColor: accountDanger,
                  height: 48,
                  onTap: _busy ? null : _deletion,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    required int limit,
    String? prefix,
    int lines = 1,
    String? Function(String?)? validator,
  }) => Semantics(
    label: label,
    child: TextFormField(
      controller: controller,
      enabled: !_busy,
      maxLength: limit,
      maxLines: lines,
      validator: validator,
      autocorrect: prefix == null,
      textCapitalization: prefix == null
          ? TextCapitalization.sentences
          : TextCapitalization.none,
      textInputAction: lines == 1
          ? TextInputAction.next
          : TextInputAction.newline,
      style: const TextStyle(fontSize: 15, letterSpacing: 0),
      decoration: InputDecoration(
        hintText: label,
        prefixText: prefix,
        filled: true,
        fillColor: VibicPalette.of(context)[VibicColor.surface],
        counterText: lines == 1 ? '' : null,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
    ),
  );
}

class _AccountDeletionPage extends StatefulWidget {
  const _AccountDeletionPage({required this.api});
  final VibicApi api;

  @override
  State<_AccountDeletionPage> createState() => _AccountDeletionPageState();
}

class _AccountDeletionPageState extends State<_AccountDeletionPage> {
  final _code = TextEditingController();
  Timer? _timer;
  DateTime? _resendAt;
  int? _codeLength;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sendCode();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  int get _seconds {
    final remaining = _resendAt?.difference(DateTime.now()).inMilliseconds ?? 0;
    return remaining < 0 ? 0 : (remaining / 1000).ceil();
  }

  Future<void> _request(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } on VibicProblem catch (error) {
      if (mounted)
        setState(() {
          _error = error.message;
          if (error.retryAfter case final seconds? when seconds > 0)
            _startCountdown(seconds);
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _startCountdown(int seconds) {
    _resendAt = DateTime.now().add(Duration(seconds: seconds));
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_seconds == 0) timer.cancel();
      if (mounted) setState(() {});
    });
  }

  Future<void> _sendCode() => _request(() async {
    final sms = await widget.api.sendDeletionCode();
    if (mounted)
      setState(() {
        _codeLength = sms.codeLength;
        _code.clear();
        _startCountdown(sms.retryAfter);
      });
  });

  @override
  Widget build(BuildContext context) => AccountPage(
    title: 'Удалить аккаунт',
    busy: _busy,
    child: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (_codeLength case final length?) ...[
          const Text(
            'Введите код из SMS, чтобы подтвердить удаление аккаунта.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _code,
            readOnly: _busy,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            maxLength: length,
            decoration: const InputDecoration(labelText: 'Код из SMS'),
          ),
          FilledButton(
            onPressed: _busy || _code.text.length != length
                ? null
                : () => _request(() => widget.api.deleteAccount(_code.text)),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xffaf485d),
              foregroundColor: Colors.white,
            ),
            child: const Text('Удалить аккаунт'),
          ),
        ],
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(error, style: const TextStyle(color: accountDanger)),
          ),
        if (_busy) const LinearProgressIndicator(),
        TextButton(
          onPressed: _busy || _seconds > 0 ? null : _sendCode,
          child: Text(
            _seconds > 0 ? 'Новый код через $_seconds с' : 'Запросить код',
          ),
        ),
      ],
    ),
  );
}
