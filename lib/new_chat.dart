import 'package:material_ui/material_ui.dart';

import 'demo_chats.dart';
import 'chat_api.dart';
import 'vibic_api.dart';
import 'theme.dart';

class NewChatScreen extends StatefulWidget {
  const NewChatScreen({super.key});

  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends State<NewChatScreen> {
  static const _statusByName = {
    'Анна Петрова': 'в сети',
    'Дмитрий': 'был недавно',
    'Елена': 'была сегодня в 10:08',
    'Алексей': 'был вчера',
    'Мария': 'была недавно',
  };
  static final _people = [
    ...demoChats.where((chat) => chat.type == ChatType.personal),
    const PreviewChat(
      name: 'Мария',
      preview: '',
      time: '',
      image: 'new-chat-anna.png',
    ),
  ];

  String _query = '';

  void _showUnavailable() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Создание пока недоступно в демоверсии')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final matches = _people.where(
      (person) => person.name.toLowerCase().contains(_query),
    );

    return ScreenFrame(
      minimum: const EdgeInsets.only(top: 40, bottom: 24),
      child: Column(
        children: [
          SizedBox(
            height: 50,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Text(
                    'Новый чат',
                    style: TextStyle(
                      color: colors[VibicColor.newChatText],
                      fontSize: 20,
                      height: 26 / 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 8,
                  child: IconButton(
                    tooltip: 'Назад',
                    onPressed: () => Navigator.pop(context),
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(48),
                      padding: EdgeInsets.zero,
                    ),
                    icon: const SizedBox(
                      width: 40,
                      height: 48,
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            AssetIcon('new-chat-back-background', 40),
                            AssetIcon('new-chat-back', 20),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              children: [
                TextField(
                  onChanged: (query) =>
                      setState(() => _query = query.trim().toLowerCase()),
                  textInputAction: TextInputAction.search,
                  style: TextStyle(
                    color: colors[VibicColor.newChatText],
                    fontSize: 14,
                    height: 19 / 14,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Поиск людей',
                    hintStyle: TextStyle(
                      color: colors[VibicColor.newChatSecondaryText],
                    ),
                    prefixIcon: const Padding(
                      padding: EdgeInsets.fromLTRB(13, 0, 7, 0),
                      child: AssetIcon('new-chat-search', 19),
                    ),
                    prefixIconConstraints: const BoxConstraints(minHeight: 42),
                    contentPadding: const EdgeInsets.fromLTRB(0, 0, 14, 0),
                    filled: true,
                    fillColor: colors[VibicColor.newChatSearch],
                    isDense: true,
                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.circular(21),
                    ),
                  ),
                  textAlignVertical: TextAlignVertical.center,
                ),
                const SizedBox(height: 17),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _CreationCard(
                          title: 'Сообщество',
                          icon: 'new-chat-users',
                          arrow: 'new-chat-community-arrow',
                          background: colors[VibicColor.communityCard],
                          iconBackground:
                              colors[VibicColor.communityIconBackground],
                          accent: colors[VibicColor.communityAccent],
                          onTap: _showUnavailable,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _CreationCard(
                          title: 'Вайб',
                          icon: 'new-chat-megaphone',
                          arrow: 'new-chat-vibe-arrow',
                          background: colors[VibicColor.vibeCard],
                          iconBackground: colors[VibicColor.vibeIconBackground],
                          accent: colors[VibicColor.vibeAccent],
                          onTap: _showUnavailable,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 34),
                Padding(
                  padding: const EdgeInsets.only(left: 2, bottom: 13),
                  child: Text(
                    'Люди',
                    style: TextStyle(
                      color: colors[VibicColor.newChatText],
                      fontSize: 17,
                      height: 23 / 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (matches.isEmpty)
                  Text(
                    'Люди не найдены',
                    style: TextStyle(
                      color: colors[VibicColor.newChatSecondaryText],
                    ),
                  ),
                for (final person in matches)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 17),
                    child: _PersonRow(
                      person: person,
                      status: _statusByName[person.name]!,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CreationCard extends StatelessWidget {
  const _CreationCard({
    required this.title,
    required this.icon,
    required this.arrow,
    required this.background,
    required this.iconBackground,
    required this.accent,
    required this.onTap,
  });

  final String title;
  final String icon;
  final String arrow;
  final Color background;
  final Color iconBackground;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final radius = BorderRadius.circular(21);
    return Material(
      color: background,
      surfaceTintColor: Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(17, 18, 17, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 1, right: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 50,
                      height: 50,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: iconBackground,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: AssetIcon(icon, 26),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: AssetIcon(arrow, 17),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 36),
              Text(
                'Создать',
                textAlign: TextAlign.start,
                style: TextStyle(
                  color: accent,
                  fontFamily: 'Inter',
                  fontSize: 13,
                  height: 17 / 13,
                  letterSpacing: 0,
                  fontVariations: const [FontVariation('wght', 500)],
                ),
              ),
              const SizedBox(height: 3),
              Text(
                title,
                textAlign: TextAlign.start,
                style: TextStyle(
                  color: colors[VibicColor.newChatText],
                  fontFamily: 'Inter',
                  fontSize: 18,
                  height: 24 / 18,
                  letterSpacing: 0,
                  fontVariations: const [FontVariation('wght', 600)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, required this.status});

  final PreviewChat person;
  final String status;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return InkWell(
      onTap: () => Navigator.pop(context, person),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 3, 0, 5),
          child: Row(
            children: [
              ChatAvatar(
                person,
                size: 48,
                image: person.image?.startsWith('new-chat-') == true
                    ? person.image
                    : 'new-chat-${person.image}',
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      person.name,
                      style: TextStyle(
                        color: colors[VibicColor.newChatText],
                        fontSize: 16,
                        height: 21 / 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      status,
                      style: TextStyle(
                        color:
                            colors[person.online
                                ? VibicColor.newChatOnline
                                : VibicColor.newChatSecondaryText],
                        fontSize: 13,
                        height: 17 / 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ServerNewChatScreen extends StatefulWidget {
  const ServerNewChatScreen({required this.api, super.key});

  final ChatApi api;

  @override
  State<ServerNewChatScreen> createState() => _ServerNewChatScreenState();
}

class _ServerNewChatScreenState extends State<ServerNewChatScreen> {
  final _query = TextEditingController();
  List<VibicJson>? _results;
  bool _busy = false;
  String? _error;

  Future<void> _search() async {
    if (_busy || _query.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    await _run(() async {
      final users = await widget.api.search(_query.text.trim());
      if (mounted) setState(() => _results = users);
    });
  }

  Future<void> _open(VibicJson user) => _run(() async {
    final chat = await widget.api.openPrivate(user['id'] as String);
    if (mounted) Navigator.pop(context, chat);
  });

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScreenFrame(
      child: Column(
        children: [
          Row(
            children: [
              const BackButton(),
              Text('Новый чат', style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              controller: _query,
              readOnly: _busy,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              onChanged: (_) => setState(() {
                _results = null;
                _error = null;
              }),
              decoration: InputDecoration(
                labelText: 'Номер телефона или ник',
                suffixIcon: IconButton(
                  onPressed: _busy ? null : _search,
                  tooltip: 'Найти',
                  icon: const Icon(Icons.search),
                ),
              ),
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(error, textAlign: TextAlign.center),
            ),
          if (_results?.isEmpty == true)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Пользователи не найдены'),
            ),
          Expanded(
            child: ListView(
              children: [
                for (final user in _results ?? const <VibicJson>[])
                  ListTile(
                    title: Text(displayName(user)),
                    subtitle: user['username'] == null
                        ? null
                        : Text('@${user['username']}'),
                    onTap: _busy ? null : () => _open(user),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
