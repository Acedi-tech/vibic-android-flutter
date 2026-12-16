import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'account_ui.dart';
import 'demo_chats.dart';
import 'theme.dart';

String folderChatId(PreviewChat c) => c.serverId ?? c.peerId ?? c.name;

class ChatFolder {
  const ChatFolder(this.id, this.name, this.chatIds);
  final String id;
  final String name;
  final Set<String> chatIds;
  bool contains(PreviewChat c) =>
      !c.isChannel && chatIds.contains(folderChatId(c));
  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'chats': chatIds.toList(),
  };
}

class FolderStore {
  FolderStore(Uri server, String account)
    : _key =
          'vibic.folders.v1.${server.origin}.${Uri.encodeComponent(account)}';
  final String _key;
  static const _storage = FlutterSecureStorage();

  Future<List<ChatFolder>> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return [];
    return [
      for (final row in jsonDecode(raw) as List)
        ChatFolder(
          row['id'] as String,
          row['name'] as String,
          (row['chats'] as List).cast<String>().toSet(),
        ),
    ];
  }

  Future<void> write(List<ChatFolder> folders) =>
      _storage.write(key: _key, value: jsonEncode(folders));
}

class ChatFoldersPage extends StatefulWidget {
  const ChatFoldersPage({
    super.key,
    required this.chats,
    required this.folders,
    required this.onSave,
    this.loadMedia,
  });
  final List<PreviewChat> chats;
  final List<ChatFolder> folders;
  final Future<void> Function(List<ChatFolder>) onSave;
  final Future<Uri> Function(String)? loadMedia;

  @override
  State<ChatFoldersPage> createState() => _ChatFoldersPageState();
}

class _ChatFoldersPageState extends State<ChatFoldersPage> {
  late List<ChatFolder> _items = widget.folders;

  Future<void> _edit([ChatFolder? original]) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FolderEditor(
          chats: widget.chats,
          folder: original,
          loadMedia: widget.loadMedia,
          reservedNames: {
            'все',
            'личные',
            'сообщества',
            for (final f in _items)
              if (f != original) f.name.toLowerCase(),
          },
          onSave: (folder) async {
            final next = [..._items];
            if (folder == null) {
              next.remove(original);
            } else if (original == null) {
              next.add(folder);
            } else {
              next[next.indexOf(original)] = folder;
            }
            await widget.onSave(next);
            if (mounted) setState(() => _items = next);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AccountPage(
    title: 'Папки чатов',
    child: ListView(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 16),
      children: [
        AccountPanel(
          rows: [
            AccountRow(
              title: 'Создать папку',
              leading: const Icon(Icons.create_new_folder_outlined),
              titleColor: VibicPalette.of(context)[VibicColor.accent],
              onTap: () => _edit(),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 10, 12, 24),
          child: AccountHint(
            'Папки хранятся на этом устройстве. Один чат можно добавить в несколько папок.',
            size: 13,
          ),
        ),
        if (_items.isNotEmpty) ...[
          const AccountSection('МОИ ПАПКИ'),
          AccountPanel(
            rows: [
              for (final folder in _items)
                AccountRow(
                  title: folder.name,
                  leading: const Icon(Icons.folder_outlined),
                  subtitle:
                      'Чатов: ${widget.chats.where(folder.contains).length}',
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _edit(folder),
                ),
            ],
          ),
        ],
      ],
    ),
  );
}

class FolderEditor extends StatefulWidget {
  const FolderEditor({
    super.key,
    required this.chats,
    required this.reservedNames,
    required this.onSave,
    this.folder,
    this.loadMedia,
  });
  final List<PreviewChat> chats;
  final Set<String> reservedNames;
  final ChatFolder? folder;
  final Future<void> Function(ChatFolder?) onSave;
  final Future<Uri> Function(String)? loadMedia;

  @override
  State<FolderEditor> createState() => _FolderEditorState();
}

class _FolderEditorState extends State<FolderEditor> {
  late final _name = TextEditingController(text: widget.folder?.name);
  late final _selected = {...?widget.folder?.chatIds};
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save({bool remove = false}) async {
    if (_busy) return;
    final name = _name.text.trim();
    if (!remove &&
        (name.isEmpty || widget.reservedNames.contains(name.toLowerCase()))) {
      setState(
        () => _error = name.isEmpty
            ? 'Введите название'
            : 'Это название уже занято',
      );
      return;
    }
    if (remove &&
        await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text('Удалить папку?'),
                content: const Text('Все чаты останутся на месте.'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('Отмена'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('Удалить'),
                  ),
                ],
              ),
            ) !=
            true)
      return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await widget.onSave(
        remove
            ? null
            : ChatFolder(
                widget.folder?.id ?? const Uuid().v4(),
                name,
                Set.of(_selected),
              ),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted)
        setState(() {
          _busy = false;
          _error = 'Не удалось сохранить папку. Попробуйте ещё раз.';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final chats = widget.chats.where((c) => !c.isChannel).toList();
    final colors = VibicPalette.of(context);
    return AccountPage(
      title: widget.folder == null ? 'Новая папка' : 'Изменить папку',
      busy: _busy,
      footer: FilledButton(
        onPressed: _busy ? null : () => _save(),
        style: FilledButton.styleFrom(
          backgroundColor: colors[VibicColor.composeAction],
          foregroundColor: Colors.white,
        ),
        child: const Text('Сохранить'),
      ),
      child: ListView.builder(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
        itemCount: chats.length + 1,
        itemBuilder: (context, i) {
          if (i == 0)
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AccountSection('НАЗВАНИЕ ПАПКИ'),
                TextField(
                  controller: _name,
                  maxLength: 24,
                  enabled: !_busy,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: InputDecoration(
                    hintText: 'Название папки',
                    errorText: _error,
                  ),
                ),
                if (widget.folder != null)
                  TextButton(
                    onPressed: _busy ? null : () => _save(remove: true),
                    child: Text(
                      'Удалить папку',
                      style: TextStyle(color: colors[VibicColor.error]),
                    ),
                  ),
                const SizedBox(height: 18),
                AccountSection(
                  'ЧАТЫ · ${chats.where((c) => _selected.contains(folderChatId(c))).length}',
                ),
                if (chats.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Чатов пока нет'),
                  ),
              ],
            );
          final chat = chats[i - 1];
          final id = folderChatId(chat);
          return CheckboxListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            secondary: ChatAvatar(chat, size: 40, loadMedia: widget.loadMedia),
            title: Text(
              chat.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            value: _selected.contains(id),
            checkboxShape: const CircleBorder(),
            onChanged: _busy
                ? null
                : (checked) => setState(() {
                    if (checked == true) {
                      _selected.add(id);
                    } else {
                      _selected.remove(id);
                    }
                  }),
          );
        },
      ),
    );
  }
}
