import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'dart:io';

import 'demo_space.dart';
import 'prototype_tools.dart';

import 'demo_chats.dart';
import 'photo_viewer.dart';
import 'chat_photo.dart';
import 'theme.dart';
import 'vibic_api.dart';

enum _ProfileTab {
  media('Медиа'),
  files('Файлы'),
  links('Ссылки'),
  vibes('Вайбы');

  const _ProfileTab(this.label);
  final String label;
}

class ContactProfileScreen extends StatefulWidget {
  const ContactProfileScreen({
    required this.chat,
    required this.messages,
    required this.contactAdded,
    required this.muted,
    required this.onContactChanged,
    required this.onMuteChanged,
    required this.onSearch,
    this.photos,
    this.loadMedia,
    this.space,
    this.onOpenLocal,
    this.online,
    super.key,
  });

  final PhotoLoader? photos;
  final PreviewChat chat;
  final DemoSpace? space;
  final ValueChanged<PreviewChat>? onOpenLocal;
  final bool? online;
  final List<PreviewMessage> messages;
  final bool contactAdded;
  final bool muted;
  final ValueChanged<bool>? onContactChanged;
  final Future<void> Function(bool) onMuteChanged;
  final VoidCallback onSearch;
  final Future<Uri> Function(String)? loadMedia;

  @override
  State<ContactProfileScreen> createState() => _ContactProfileScreenState();
}

class _ContactProfileScreenState extends State<ContactProfileScreen> {
  _ProfileTab _tab = _ProfileTab.media;
  late bool _contactAdded = widget.contactAdded;
  late bool _muted = widget.muted;
  bool _savingMute = false;
  bool _large = false;

  static const _annaPhotos = [
    'profile-photo-1.png',
    'profile-photo-2.png',
    'profile-photo-3.png',
    'profile-photo-4.png',
    'profile-anna.png',
    'profile-photo-6.png',
    'profile-photo-7.png',
    'profile-photo-8.png',
  ];
  static const _annaFiles = [
    ('Маршрут.pdf', 'PDF · 2,4 МБ', 'profile-file'),
    ('Список вещей.txt', 'TXT · 12 КБ', 'profile-file'),
  ];
  static const _annaLinks = [
    ('Маршрут до смотровой', 'yandex.ru/maps', 'profile-link'),
    ('Дом у озера', 'ostrovok.ru', 'profile-link'),
  ];
  static const _annaVibes = [
    ('Планы на выходные', 'Сообщество · 12 участников', 'profile-vibe'),
    ('Команда студии', 'Сообщество · 8 участников', 'profile-vibe'),
  ];

  bool get _isAnna =>
      widget.chat.serverId == null && widget.chat.username == 'anna_petrova';

  Future<void> _copy(String value, String feedback) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(feedback)));
    }
  }

  void _showPhoto(String asset) {
    showDialog<void>(
      context: context,
      builder: (context) =>
          Dialog(child: InteractiveViewer(child: Image.asset('assets/$asset'))),
    );
  }

  void _showServerPhoto(String id, {String? time}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhotoViewer(
          mediaId: id,
          photos: widget.photos,
          author: widget.chat.name,
          time: time,
        ),
      ),
    );
  }

  Future<void> _toggleSound() async {
    if (_savingMute) return;
    final next = !_muted;
    setState(() => _savingMute = true);
    try {
      await widget.onMuteChanged(next);
      if (mounted) setState(() => _muted = next);
    } on VibicProblem catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _savingMute = false);
    }
  }

  void _showQrCode(String username) => showVibicCode(
    context,
    name: '@$username',
    url: 'https://vibic.app/$username',
    space: widget.space,
  );

  Future<void> _openItem(String title, String subtitle) async {
    if (_tab == _ProfileTab.vibes) {
      final target = demoChats.firstWhere((c) => c.name == title);
      if (widget.space?.chats.contains(target) == true &&
          widget.onOpenLocal != null) {
        Navigator.pop(context);
        widget.onOpenLocal!(target);
      } else {
        notice(context, 'Сообщество недоступно');
      }
    } else if (_tab == _ProfileTab.links) {
      try {
        if (await prototypePlatform.invokeMethod<bool>(
              'openSampleLink',
              'https://$subtitle',
            ) ==
            true)
          return;
      } catch (_) {}
      if (mounted) await _copy('https://$subtitle', 'Ссылка скопирована');
    } else {
      final text = title.endsWith('pdf')
          ? 'Маршрут на выходные\n\n08:00  Вход в парк\n09:15  Сосновая тропа\n11:00  Смотровая площадка\n12:30  Привал у озера'
          : 'Список вещей\n\n• Вода и перекус\n• Дождевик\n• Фотоаппарат и плёнка\n• Карта маршрута';
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: SelectableText(text),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(c);
                _copy(text, 'Текст скопирован');
              },
              child: const Text('Скопировать текст'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Закрыть'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    final colors = VibicPalette.of(context);
    final avatar = _isAnna ? 'profile-anna.png' : chat.image;
    final avatarId = chat.avatarId;
    return ScreenFrame(
      minimum: const EdgeInsets.only(top: 40, bottom: 16),
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          Stack(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 7, bottom: 14),
                child: Center(
                  child: Column(
                    children: [
                      if (widget.space != null && avatar != null)
                        GestureDetector(
                          onTap: () => setState(() => _large = !_large),
                          onVerticalDragEnd: (v) => setState(
                            () => _large = (v.primaryVelocity ?? 0) > 0,
                          ),
                          child: AnimatedContainer(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 260),
                            curve: Curves.easeOutCubic,
                            width: _large
                                ? MediaQuery.sizeOf(context).width
                                : 90,
                            height: _large ? 300 : 90,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                _large ? 0 : 45,
                              ),
                              image: DecorationImage(
                                image: AssetImage('assets/$avatar'),
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                        )
                      else
                        InkWell(
                          customBorder: const CircleBorder(),
                          onTap: widget.photos != null && avatarId != null
                              ? () => _showServerPhoto(avatarId)
                              : avatar == null
                              ? null
                              : () => _showPhoto(avatar),
                          child: ChatAvatar(
                            chat,
                            size: 90,
                            image: avatar,
                            loadMedia: widget.loadMedia,
                          ),
                        ),
                      const SizedBox(height: 9),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          chat.name,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 24,
                            height: 1.12,
                            fontWeight: FontWeight.w700,
                            color: colors[VibicColor.text],
                          ),
                        ),
                      ),
                      if (widget.online ?? chat.online)
                        Text(
                          'В сети',
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.25,
                            color: colors[VibicColor.online],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 12,
                child: _ProfileIconButton(
                  label: 'Назад',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const AssetIcon('profile-back', 20),
                ),
              ),
              Positioned(
                right: 12,
                child: Row(
                  children: [
                    _ProfileIconButton(
                      label: 'Поиск в переписке',
                      onPressed: widget.onSearch,
                      icon: const AssetIcon('profile-search', 18),
                    ),
                    const SizedBox(width: 8),
                    Material(
                      shape: const CircleBorder(),
                      color: colors[VibicColor.chatMenu],
                      child: SizedBox.square(
                        dimension: 40,
                        child: PopupMenuButton<void>(
                          tooltip: 'Меню профиля',
                          padding: EdgeInsets.zero,
                          offset: const Offset(0, 48),
                          icon: Icon(
                            Icons.more_vert,
                            size: 20,
                            color: colors[VibicColor.backIcon],
                          ),
                          itemBuilder: (_) => [
                            if (chat.username case final username?
                                when username.trim().isNotEmpty)
                              PopupMenuItem<void>(
                                onTap: () => _copy(
                                  'https://vibic.app/$username',
                                  'Ссылка на профиль скопирована',
                                ),
                                child: const Text('Поделиться профилем'),
                              ),
                            if (widget.space != null && chat.peerId != null)
                              PopupMenuItem<void>(
                                onTap: () => setState(() {
                                  final blocks = widget.space!.blocked;
                                  if (blocks.remove(chat.peerId) == null)
                                    blocks[chat.peerId!] = chat;
                                }),
                                child: Text(
                                  widget.space!.blocked.containsKey(chat.peerId)
                                      ? 'Разблокировать'
                                      : 'Заблокировать',
                                ),
                              ),
                            PopupMenuItem<void>(
                              onTap: () => _copy(chat.name, 'Имя скопировано'),
                              child: const Text('Скопировать имя'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _ProfileAction(
                        label: 'Чат',
                        icon: const AssetIcon('profile-chat', 19),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ProfileAction(
                        label: _muted ? 'Без звука' : 'Звук',
                        icon: _muted
                            ? Icon(
                                Icons.notifications_off_outlined,
                                color: colors[VibicColor.backIcon],
                                size: 19,
                              )
                            : const AssetIcon('profile-bell', 19),
                        onPressed: _toggleSound,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (chat.username case final username?
                    when username.trim().isNotEmpty)
                  _ProfileField(
                    value: '@$username',
                    label: 'username',
                    trailing: SizedBox.square(
                      dimension: 40,
                      child: IconButton(
                        tooltip: 'QR-код профиля',
                        onPressed: () => _showQrCode(username),
                        icon: const AssetIcon('profile-qr', 21),
                      ),
                    ),
                  ),
                if (chat.phone case final phone?)
                  _ProfileField(value: phone, label: 'Телефон'),
                if (chat.bio case final bio? when bio.trim().isNotEmpty)
                  _ProfileField(value: bio, label: 'О себе', emphasis: false),
                if (widget.onContactChanged case final onContactChanged?)
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      setState(() => _contactAdded = !_contactAdded);
                      onContactChanged(_contactAdded);
                    },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(11, 8, 18, 8),
                      child: Row(
                        children: [
                          const AssetIcon('profile-contacts', 20),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              _contactAdded
                                  ? 'В контактах'
                                  : 'Добавить в контакты',
                              style: TextStyle(
                                fontSize: 14,
                                color: colors[VibicColor.accent],
                              ),
                            ),
                          ),
                          _contactAdded
                              ? const Icon(Icons.check, size: 14)
                              : const AssetIcon('profile-next', 14),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors[VibicColor.surface],
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Row(
                      children: [
                        for (final tab in _ProfileTab.values)
                          Expanded(
                            child: Semantics(
                              selected: _tab == tab,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () => setState(() => _tab = tab),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: _tab == tab
                                        ? colors[VibicColor.profileTab]
                                        : null,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                    ),
                                    child: Text(
                                      tab.label,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 14,
                                        height: 19 / 14,
                                        color:
                                            colors[_tab == tab
                                                ? VibicColor.accent
                                                : VibicColor.secondaryText],
                                        fontWeight: _tab == tab
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _tabContent(),
        ],
      ),
    );
  }

  Widget _tabContent() {
    if (_tab == _ProfileTab.media) {
      final serverPhotos = widget.messages.where(
        (message) =>
            message.type == MessageType.photo && message.mediaId != null,
      );
      if (widget.photos case final photos? when serverPhotos.isNotEmpty) {
        return GridView.count(
          crossAxisCount: 4,
          crossAxisSpacing: 2,
          mainAxisSpacing: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final message in serverPhotos)
              InkWell(
                onTap: () =>
                    _showServerPhoto(message.mediaId!, time: message.time),
                child: ChatPhoto(
                  id: message.mediaId!,
                  loader: photos,
                  fit: BoxFit.cover,
                  semanticLabel: 'Фото',
                  fallback: const ColoredBox(color: Colors.black12),
                ),
              ),
          ],
        );
      }
      final local = widget.messages.where(
        (m) => m.type == MessageType.photo && m.mediaPath != null,
      );
      final photos = _isAnna
          ? _annaPhotos
          : widget.messages
                .where(
                  (message) =>
                      message.type == MessageType.photo &&
                      message.mediaId == null &&
                      message.mediaPath == null,
                )
                .map((message) => message.content)
                .toList();
      if (photos.isNotEmpty || local.isNotEmpty) {
        return GridView.count(
          crossAxisCount: 4,
          crossAxisSpacing: 2,
          mainAxisSpacing: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final m in local)
              InkWell(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PhotoViewer(
                      localPath: m.mediaPath,
                      author: m.outgoing ? 'Вы' : widget.chat.name,
                      time: m.time,
                    ),
                  ),
                ),
                child: Image.file(File(m.mediaPath!), fit: BoxFit.cover),
              ),
            for (final asset in photos)
              InkWell(
                onTap: () => _showPhoto(asset),
                child: Image.asset(
                  'assets/$asset',
                  fit: BoxFit.cover,
                  semanticLabel: 'Фото',
                ),
              ),
          ],
        );
      }
    }
    final entries = _isAnna
        ? switch (_tab) {
            _ProfileTab.media => const <(String, String, String)>[],
            _ProfileTab.files => _annaFiles,
            _ProfileTab.links => _annaLinks,
            _ProfileTab.vibes => _annaVibes,
          }
        : const <(String, String, String)>[];
    if (entries.isEmpty) {
      return Center(
        child: Text(
          'Здесь пока пусто',
          style: TextStyle(
            color: VibicPalette.of(context)[VibicColor.secondaryText],
          ),
        ),
      );
    }
    return Column(
      children: [
        for (final (title, subtitle, icon) in entries)
          ListTile(
            onTap: () => _openItem(title, subtitle),
            contentPadding: const EdgeInsets.only(left: 14, right: 14),
            title: Text(
              title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              subtitle,
              style: TextStyle(
                fontSize: 13,
                color: VibicPalette.of(context)[VibicColor.secondaryText],
              ),
            ),
            leading: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: VibicPalette.of(context)[VibicColor.profileItemIcon],
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: AssetIcon(icon, 22),
            ),
          ),
      ],
    );
  }
}

class _ProfileIconButton extends StatelessWidget {
  const _ProfileIconButton({
    required this.label,
    required this.onPressed,
    required this.icon,
  });

  final String label;
  final VoidCallback onPressed;
  final Widget icon;

  @override
  Widget build(BuildContext context) => Material(
    color: VibicPalette.of(context)[VibicColor.chatMenu],
    shape: const CircleBorder(),
    child: SizedBox.square(
      dimension: 40,
      child: IconButton(tooltip: label, onPressed: onPressed, icon: icon),
    ),
  );
}

class _ProfileAction extends StatelessWidget {
  const _ProfileAction({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final Widget icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Material(
    color: VibicPalette.of(context)[VibicColor.surface],
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          children: [
            icon,
            const SizedBox(height: 3),
            Text(
              label,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ProfileField extends StatelessWidget {
  const _ProfileField({
    required this.value,
    required this.label,
    this.trailing,
    this.emphasis = true,
  });

  final String value;
  final String label;
  final Widget? trailing;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: EdgeInsets.fromLTRB(16, 8, trailing == null ? 16 : 3, 8),
      constraints: const BoxConstraints(minHeight: 57),
      decoration: BoxDecoration(
        color: colors[VibicColor.surface],
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: emphasis ? 16 : 14,
                    fontWeight: emphasis ? FontWeight.w600 : FontWeight.w400,
                    color: colors[VibicColor.text],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors[VibicColor.secondaryText],
                  ),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

// Only the search route owns the scanned pages. Searching never advances the
// read cursor or replaces the chat's visible history until the user picks a hit.
class ProfileMessageSearch extends StatefulWidget {
  const ProfileMessageSearch({
    super.key,
    required this.messages,
    required this.headerHeight,
    this.loadMore,
  });

  final List<PreviewMessage> messages;
  final double headerHeight;
  final Future<bool> Function()? loadMore;

  @override
  State<ProfileMessageSearch> createState() => _ProfileMessageSearchState();
}

class _ProfileMessageSearchState extends State<ProfileMessageSearch> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = VibicPalette.of(context);
    final background = palette[VibicColor.background];
    return Material(
      type: MaterialType.transparency,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _controller,
        builder: (context, value, _) {
          final query = value.text.trim().toLowerCase();
          return Column(
            children: [
              Material(
                color: background,
                child: SizedBox(
                  height: widget.headerHeight,
                  child: SafeArea(
                    bottom: false,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Назад',
                              icon: const Icon(
                                Icons.arrow_back_ios_new_rounded,
                                size: 20,
                              ),
                              onPressed: () => Navigator.pop(context),
                            ),
                            Expanded(
                              child: TextField(
                                controller: _controller,
                                focusNode: _focus,
                                autofocus: true,
                                textInputAction: TextInputAction.search,
                                style: TextStyle(
                                  color: palette[VibicColor.text],
                                  fontSize: 16,
                                ),
                                decoration: InputDecoration(
                                  hintText: 'Поиск в переписке',
                                  isDense: true,
                                  filled: true,
                                  fillColor: palette[VibicColor.surface],
                                  border: OutlineInputBorder(
                                    borderSide: BorderSide.none,
                                    borderRadius: BorderRadius.circular(22),
                                  ),
                                  suffixIcon: value.text.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: 'Очистить поиск',
                                          icon: const Icon(Icons.close),
                                          onPressed: () {
                                            _controller.clear();
                                            _focus.requestFocus();
                                          },
                                        ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // The transparent route leaves the actual chat painted where it
              // was. The barrier prevents taps and read receipts behind search.
              if (query.isEmpty)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _focus.unfocus,
                    child: const SizedBox.expand(),
                  ),
                )
              else
                Expanded(
                  child: Material(
                    color: background,
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: EdgeInsets.only(
                          bottom: MediaQuery.viewInsetsOf(context).bottom,
                        ),
                        child: _MessageResults(
                          query: query,
                          messages: widget.messages,
                          loadMore: widget.loadMore,
                          select: (m) => Navigator.of(context).pop(m),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _MessageResults extends StatefulWidget {
  const _MessageResults({
    required this.query,
    required this.messages,
    required this.loadMore,
    required this.select,
  });
  final String query;
  final List<PreviewMessage> messages;
  final Future<bool> Function()? loadMore;
  final ValueChanged<PreviewMessage> select;
  @override
  State<_MessageResults> createState() => _MessageResultsState();
}

class _MessageResultsState extends State<_MessageResults> {
  bool _loading = false;
  bool _failed = false;
  late bool _more = widget.loadMore != null;
  Timer? _delay;

  void _schedule() {
    _delay?.cancel();
    if (_more && widget.query.isNotEmpty && !_loading) {
      _delay = Timer(const Duration(milliseconds: 320), _scan);
    }
  }

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(_MessageResults old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _schedule();
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  Future<void> _scan() async {
    if (!mounted || _loading || !_more || widget.query.isEmpty) return;
    _delay?.cancel();
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      // Bound automatic traffic for very long histories. The user can continue.
      for (var i = 0; i < 8 && _more; i++) {
        if (!mounted ||
            widget.query.isEmpty ||
            ModalRoute.isCurrentOf(context) != true)
          break;
        _more = await widget.loadMore!();
        if (!mounted) return;
        setState(() {});
      }
    } on VibicProblem {
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final matches = widget.messages.reversed
        .where((m) => m.preview.toLowerCase().contains(widget.query))
        .toList();
    final pending = _loading || (_delay?.isActive ?? false);
    if (matches.isEmpty && !_more && !pending)
      return const Center(child: Text('Сообщения не найдены'));
    return Column(
      children: [
        if (pending) const LinearProgressIndicator(),
        Expanded(
          child: ListView.builder(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: matches.length,
            itemBuilder: (_, i) {
              final m = matches[i];
              final d = m.createdAt?.toLocal();
              return ListTile(
                title: Text(
                  m.preview,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  d == null
                      ? m.time
                      : '${d.day}.${d.month}.${d.year} · ${m.time}',
                ),
                onTap: () => widget.select(m),
              );
            },
          ),
        ),
        if (_more && !pending)
          SafeArea(
            top: false,
            child: TextButton(
              onPressed: _scan,
              child: Text(
                _failed ? 'Не удалось загрузить. Повторить' : 'Искать дальше',
              ),
            ),
          ),
      ],
    );
  }
}
