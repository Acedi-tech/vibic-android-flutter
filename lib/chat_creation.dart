import 'package:material_ui/material_ui.dart';

import 'chat_api.dart';
import 'demo_chats.dart';
import 'theme.dart';
import 'vibic_api.dart';

class GroupParticipantsScreen extends StatefulWidget {
  const GroupParticipantsScreen({
    required this.api,
    required this.people,
    super.key,
  });

  final ChatApi api;
  final List<PreviewChat> people;

  @override
  State<GroupParticipantsScreen> createState() =>
      _GroupParticipantsScreenState();
}

class _GroupParticipantsScreenState extends State<GroupParticipantsScreen> {
  final _selected = <String>{};
  String _query = '';

  Future<void> _next() async {
    FocusScope.of(context).unfocus();
    final chat = await Navigator.of(context).push<PreviewChat>(
      MaterialPageRoute(
        builder: (_) =>
            ChatCreationScreen(api: widget.api, invitees: _selected.toList()),
      ),
    );
    if (mounted && chat != null) Navigator.pop(context, chat);
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final people = <String, PreviewChat>{
      for (final person in widget.people)
        if (person.peerId case final id?) id: person,
    };
    return ScreenFrame(
      minimum: const EdgeInsets.only(top: 40, bottom: 40),
      child: Column(
        children: [
          const _CreationHeader('Выбрать участников'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              onChanged: (query) =>
                  setState(() => _query = query.trim().toLowerCase()),
              decoration: InputDecoration(
                hintText: 'Поиск в личных чатах',
                prefixIcon: const Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: AssetIcon('search', 18),
                ),
                filled: true,
                isDense: true,
                fillColor: colors[VibicColor.surface],
                contentPadding: const EdgeInsets.symmetric(vertical: 13),
                border: OutlineInputBorder(
                  borderSide: BorderSide.none,
                  borderRadius: BorderRadius.circular(22),
                ),
              ),
              style: const TextStyle(fontSize: 14),
            ),
          ),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                if (people.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('Личных чатов пока нет'),
                  ),
                for (final MapEntry(:key, :value) in people.entries)
                  if (value.name.toLowerCase().contains(_query) ||
                      (value.username ?? '').toLowerCase().contains(_query))
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: ChatAvatar(
                        value,
                        loadMedia: widget.api.mediaUrl,
                      ),
                      title: Text(value.name),
                      subtitle: value.online
                          ? const Text('в сети')
                          : value.username == null
                          ? null
                          : Text('@${value.username}'),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      checkboxShape: const CircleBorder(),
                      value: _selected.contains(key),
                      onChanged:
                          _selected.length >= 50 && !_selected.contains(key)
                          ? null
                          : (selected) => setState(() {
                              if (selected == true) {
                                _selected.add(key);
                              } else {
                                _selected.remove(key);
                              }
                            }),
                      visualDensity: const VisualDensity(vertical: 1),
                    ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Align(
              alignment: Alignment.centerRight,
              child: SizedBox.square(
                dimension: 52,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colors[VibicColor.composeAction],
                    padding: EdgeInsets.zero,
                    shape: const CircleBorder(),
                  ),
                  onPressed: _next,
                  child: const Icon(
                    Icons.arrow_forward,
                    semanticLabel: 'Далее',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ChatCreationScreen extends StatefulWidget {
  const ChatCreationScreen({required this.api, this.invitees, super.key});

  final ChatApi api;
  final List<String>? invitees;

  @override
  State<ChatCreationScreen> createState() => _ChatCreationScreenState();
}

class _ChatCreationScreenState extends State<ChatCreationScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _description = TextEditingController();
  bool _saving = false;
  String? _error;

  bool get _channel => widget.invitees == null;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final name = _name.text.trim();
      final description = _description.text.trim();
      final PreviewChat chat;
      if (_channel) {
        chat = await widget.api.createChannel(
          name: name,
          username: _username.text.trim().toLowerCase(),
          description: description,
        );
      } else {
        final result = await widget.api.createGroup(
          name: name,
          description: description,
          invitees: widget.invitees!,
        );
        chat = result.chat;
        final skipped = result.skipped;
        if (mounted && skipped != 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                skipped == null
                    ? 'Группа создана. Сервер не подтвердил результат приглашений.'
                    : 'Не отправлено приглашений: $skipped',
              ),
            ),
          );
        }
      }
      if (mounted) Navigator.pop(context, chat);
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final action = _channel ? 'Создать вайб' : 'Создать сообщество';
    return PopScope(
      canPop: !_saving,
      child: ScreenFrame(
        minimum: const EdgeInsets.only(top: 40, bottom: 40),
        child: Column(
          children: [
            _CreationHeader(
              _channel ? 'Новый вайб' : action,
              canGoBack: !_saving,
            ),
            Expanded(
              child: Form(
                key: _form,
                child: ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                  children: [
                    Center(
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _name,
                        builder: (context, value, _) => CircleAvatar(
                          radius: 44,
                          backgroundColor: const Color(0xff4b59a0),
                          foregroundColor: Colors.white,
                          child: Text(
                            value.text
                                    .trim()
                                    .characters
                                    .firstOrNull
                                    ?.toUpperCase() ??
                                (_channel ? 'В' : 'С'),
                            style: const TextStyle(
                              fontSize: 27,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 54),
                    _field(
                      label: _channel ? 'НАЗВАНИЕ ВАЙБА' : 'НАЗВАНИЕ',
                      hint: _channel ? 'Название вайба' : 'Название сообщества',
                      controller: _name,
                      limit: 128,
                      validator: (value) =>
                          value!.trim().isEmpty ? 'Введите название' : null,
                    ),
                    if (_channel) ...[
                      const SizedBox(height: 20),
                      _field(
                        label: 'ПУБЛИЧНОЕ ИМЯ',
                        hint: 'имя_вайба',
                        prefix: '@',
                        controller: _username,
                        validator: (value) =>
                            RegExp(r'^[A-Za-z_][A-Za-z0-9_]{4,31}$')
                                .hasMatch(value!.trim())
                            ? null
                            : 'Введите имя из 5–32 латинских букв, цифр или «_»',
                      ),
                    ],
                    const SizedBox(height: 20),
                    _field(
                      label: _channel ? 'ОПИСАНИЕ · НЕОБЯЗАТЕЛЬНО' : 'ОПИСАНИЕ',
                      hint: 'Краткое описание',
                      controller: _description,
                      limit: 255,
                      lines: 3,
                    ),
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          error,
                          style: TextStyle(color: colors[VibicColor.error]),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors[VibicColor.composeAction],
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  child: Text(_saving ? 'Создаём…' : action),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field({
    required String label,
    required String hint,
    required TextEditingController controller,
    String? prefix,
    String? Function(String?)? validator,
    int? limit,
    int lines = 1,
  }) {
    final colors = VibicPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
          child: Text(
            label,
            style: TextStyle(
              color: colors[VibicColor.secondaryText],
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        TextFormField(
          controller: controller,
          enabled: !_saving,
          maxLines: lines,
          maxLength: limit,
          autocorrect: prefix == null,
          textCapitalization: prefix == null
              ? TextCapitalization.sentences
              : TextCapitalization.none,
          validator: validator,
          decoration: InputDecoration(
            hintText: hint,
            prefixText: prefix,
            filled: true,
            fillColor: colors[VibicColor.surface],
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 20,
            ),
            border: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ],
    );
  }
}

class _CreationHeader extends StatelessWidget {
  const _CreationHeader(this.title, {this.canGoBack = true});

  final String title;
  final bool canGoBack;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 40,
    child: Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 56),
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        Positioned(
          left: 12,
          child: IconButton(
            tooltip: 'Назад',
            onPressed: canGoBack ? () => Navigator.of(context).pop() : null,
            style: IconButton.styleFrom(
              backgroundColor: VibicPalette.of(context)[VibicColor.chatMenu],
            ),
            icon: const AssetIcon('profile-back', 18),
          ),
        ),
      ],
    ),
  );
}
