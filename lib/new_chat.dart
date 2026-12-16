import 'package:material_ui/material_ui.dart';

import 'chat_api.dart';
import 'chat_creation.dart';
import 'demo_chats.dart';
import 'phone_contacts.dart';
import 'theme.dart';
import 'vibic_api.dart';
import 'vibic_link.dart';

class NewChatScreen extends StatefulWidget {
  const NewChatScreen({
    this.api,
    this.creationApi,
    this.people = const [],
    this.phoneBook,
    this.initialQuery = '',
    super.key,
  });

  final ChatApi? api;
  final ChatApi? creationApi;
  final List<PreviewChat> people;
  final PhoneBook? phoneBook;
  final String initialQuery;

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
  static final _demoPeople = [
    ...demoChats.where((chat) => chat.type == ChatType.personal),
    const PreviewChat(
      name: 'Мария',
      peerId: 'demo-maria',
      preview: '',
      time: '',
      image: 'new-chat-anna.png',
    ),
  ];

  late final _searchText = TextEditingController(text: widget.initialQuery);
  late String _query = widget.initialQuery.trim().toLowerCase();
  List<PreviewChat> _remotePeople = const [];
  final _searchFocus = FocusNode();
  bool _searched = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.phoneBook?.addListener(_contactsChanged);
    if (widget.api != null && _query.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _search();
      });
    }
  }

  @override
  void dispose() {
    widget.phoneBook?.removeListener(_contactsChanged);
    _searchFocus.dispose();
    _searchText.dispose();
    super.dispose();
  }

  void _contactsChanged() => setState(() {});

  Future<void> _request(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on VibicProblem catch (problem) {
      if (mounted) setState(() => _error = problem.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _search() async {
    final api = widget.api;
    final query = _searchText.text.trim();
    if (api == null || query.isEmpty || _busy) return;
    final phoneBook = widget.phoneBook;
    FocusScope.of(context).unfocus();
    if (VibicLink.looksLikeLink(query)) {
      await _request(() async {
        final link = VibicLink.parse(query);
        PreviewChat? match;
        if (link is UsernameLink) {
          try {
            match = await api.resolveUsername(link);
          } on VibicProblem catch (e) {
            if (e.status != 404) rethrow;
          }
        }
        if (mounted && query == _searchText.text.trim()) {
          setState(() {
            _remotePeople = [?match];
            _searched = true;
          });
        }
      });
      return;
    }
    if (phoneBook?.search(query, limit: 1).isNotEmpty == true) return;
    if (phoneBook != null && !query.startsWith('@') && !canSearchUsers(query)) {
      setState(() => _searched = true);
      return;
    }
    await _request(() async {
      final matches = await api.search(query);
      if (!mounted) return;
      setState(() {
        _remotePeople = matches;
        _searched = true;
      });
    });
  }

  Future<void> _selectContact(PhoneContact contact) async {
    FocusScope.of(context).unfocus();
    final phone = await pickContactNumber(context, contact);
    if (!mounted || phone == null) return;
    await _request(() async {
      final chat = await widget.api!.openByPhone(phone);
      if (mounted) Navigator.pop(context, chat);
    });
  }

  void _selectPerson(PreviewChat person) {
    if (_busy) return;
    final api = widget.api;
    if (api != null && person.isChannel) {
      _request(() async {
        final current = await api.openChannel(person.serverId!);
        if (current.username?.toLowerCase() != person.username?.toLowerCase()) {
          throw const VibicProblem('Ссылка изменилась. Повторите поиск.');
        }
        if (mounted) Navigator.pop(context, current);
      });
      return;
    }
    if (api == null || person.serverId != null) {
      Navigator.pop(context, person);
      return;
    }
    final userId = person.peerId;
    if (userId == null) return;
    _request(() async {
      if (VibicLink.parse(_searchText.text) case final UsernameLink link) {
        final current = await api.resolveUsername(link);
        if (current.isChannel || current.peerId != userId) {
          throw const VibicProblem('Ссылка изменилась. Повторите поиск.');
        }
        if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      }
      final chat = await api.openPrivate(userId);
      if (mounted) Navigator.pop(context, chat);
    });
  }

  void _showUnavailable() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Создание пока недоступно')));
  }

  Future<void> _create({required bool channel}) async {
    final api = widget.api ?? widget.creationApi;
    if (api == null) {
      _showUnavailable();
      return;
    }
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final chat = await Navigator.of(context).push<PreviewChat>(
      MaterialPageRoute(
        builder: (_) => channel
            ? ChatCreationScreen(api: api)
            : GroupParticipantsScreen(
                api: api,
                people: widget.api == null ? _demoPeople : widget.people,
              ),
      ),
    );
    if (mounted && chat != null) Navigator.pop(context, chat);
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final linkSearch = widget.api != null && VibicLink.looksLikeLink(_query);
    final known = linkSearch
        ? const <PreviewChat>[]
        : widget.api == null
        ? _demoPeople
        : widget.people;
    final localMatches = known
        .where(
          (person) => [
            person.name,
            person.username ?? '',
            if (person.username != null) '@${person.username}',
            person.phone ?? '',
          ].any((value) => value.toLowerCase().contains(_query)),
        )
        .toList();
    final matches = [
      ...localMatches,
      ..._remotePeople.where(
        (person) => !localMatches.any((match) => match.peerId == person.peerId),
      ),
    ];
    final phoneBook = widget.phoneBook;
    final contacts = linkSearch
        ? const <PhoneContact>[]
        : phoneBook?.search(_query) ?? const <PhoneContact>[];

    return ScreenFrame(
      minimum: const EdgeInsets.only(top: 40, bottom: 24),
      child: Column(
        children: [
          SizedBox(
            height: 45,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Text(
                    'Новый чат',
                    style: TextStyle(
                      color: colors[VibicColor.newChatText],
                      fontSize: 18,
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
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  sliver: SliverList.list(
                    children: [
                      TextField(
                        controller: _searchText,
                        focusNode: _searchFocus,
                        readOnly: _busy,
                        onChanged: (query) => setState(() {
                          _query = query.trim().toLowerCase();
                          _remotePeople = const [];
                          _searched = false;
                          _error = null;
                        }),
                        onSubmitted: (_) => _search(),
                        textInputAction: TextInputAction.search,
                        style: TextStyle(
                          color: colors[VibicColor.newChatText],
                          fontSize: 14,
                          height: 19 / 14,
                          letterSpacing: 0,
                        ),
                        decoration: InputDecoration(
                          hintText: phoneBook == null
                              ? 'Поиск людей'
                              : 'Имя в контактах, ник или номер',
                          hintStyle: TextStyle(
                            color: colors[VibicColor.newChatSecondaryText],
                          ),
                          prefixIcon: InkWell(
                            onTap: _busy
                                ? null
                                : widget.api == null
                                ? () =>
                                      FocusScope.of(context)
                                          .requestFocus(_searchFocus)
                                : _search,
                            child: const Padding(
                              padding: EdgeInsets.fromLTRB(13, 0, 7, 0),
                              child: AssetIcon('new-chat-search', 19),
                            ),
                          ),
                          prefixIconConstraints: const BoxConstraints(
                            minHeight: 42,
                          ),
                          contentPadding: const EdgeInsets.fromLTRB(
                            0,
                            0,
                            14,
                            0,
                          ),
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
                      if (widget.api == null || _query.isEmpty) ...[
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
                                      colors[VibicColor
                                          .communityIconBackground],
                                  accent: colors[VibicColor.communityAccent],
                                  onTap: () => _create(channel: false),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _CreationCard(
                                  title: 'Вайб',
                                  icon: 'new-chat-megaphone',
                                  arrow: 'new-chat-vibe-arrow',
                                  background: colors[VibicColor.vibeCard],
                                  iconBackground:
                                      colors[VibicColor.vibeIconBackground],
                                  accent: colors[VibicColor.vibeAccent],
                                  onTap: () => _create(channel: true),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (_busy) const LinearProgressIndicator(),
                      if (_error case final error?)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            error,
                            style: TextStyle(color: colors[VibicColor.error]),
                          ),
                        ),
                      if (phoneBook != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: PhoneBookControls(
                            book: phoneBook,
                            disabled: _busy,
                          ),
                        ),
                    ],
                  ),
                ),
                if (contacts.isNotEmpty)
                  SliverList.builder(
                    itemCount: contacts.length,
                    itemBuilder: (context, index) => PhoneContactTile(
                      contacts[index],
                      onTap: _busy || phoneBook!.loading
                          ? null
                          : () => _selectContact(contacts[index]),
                    ),
                  )
                else if (!linkSearch &&
                    phoneBook != null &&
                    phoneBook.imported &&
                    !phoneBook.loading &&
                    phoneBook.error == null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        _query.isEmpty
                            ? 'Нет контактов с телефонными номерами'
                            : 'В телефонной книге совпадений нет',
                        style: TextStyle(
                          color: colors[VibicColor.secondaryText],
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverList.list(
                    children: [
                      if (matches.isNotEmpty || contacts.isEmpty) ...[
                        const SizedBox(height: 34),
                        Padding(
                          padding: const EdgeInsets.only(left: 2, bottom: 13),
                          child: Text(
                            matches.isNotEmpty &&
                                    matches.every((p) => p.isChannel)
                                ? 'Вайбы'
                                : 'Люди',
                            style: TextStyle(
                              color: colors[VibicColor.newChatText],
                              fontSize: 17,
                              height: 23 / 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      if (matches.isEmpty &&
                          contacts.isEmpty &&
                          !_busy &&
                          _error == null)
                        Text(
                          widget.api != null && !_searched
                              ? 'Введите ник или номер телефона и нажмите «Поиск».'
                              : 'Люди не найдены',
                          style: TextStyle(
                            color: colors[VibicColor.newChatSecondaryText],
                          ),
                        ),
                      for (final person in matches)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 17),
                          child: _PersonRow(
                            person: person,
                            status: widget.api == null
                                ? _statusByName[person.name]!
                                : person.online
                                ? 'в сети'
                                : person.username == null
                                ? ''
                                : '@${person.username}',
                            loadMedia: widget.api?.mediaUrl,
                            onTap: () => _selectPerson(person),
                          ),
                        ),
                    ],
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
  const _PersonRow({
    required this.person,
    required this.status,
    required this.onTap,
    this.loadMedia,
  });

  final PreviewChat person;
  final String status;
  final VoidCallback onTap;
  final Future<Uri> Function(String)? loadMedia;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 3, 0, 5),
          child: Row(
            children: [
              ChatAvatar(
                person,
                size: 48,
                image: switch (person.image) {
                  final image? when !image.startsWith('new-chat-') =>
                    'new-chat-$image',
                  final image => image,
                },
                loadMedia: loadMedia,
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
                    if (status.isNotEmpty) ...[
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
