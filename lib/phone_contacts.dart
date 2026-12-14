import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_api.dart';
import 'demo_chats.dart';
import 'phone_numbers.dart';
import 'theme.dart';

typedef ContactNumber = ({String label, String value});

String _nameKey(String value) => value.toLowerCase().replaceAll('ё', 'е');

class PhoneContact {
  PhoneContact(this.name, this.numbers) : nameKey = _nameKey(name);

  final String name;
  final List<ContactNumber> numbers;
  final String nameKey;
}

class PhoneBook extends ChangeNotifier {
  List<PhoneContact> _contacts = const [];
  PermissionStatus? _permission;
  Future<void>? _loading;
  bool _disposed = false;
  String? error;

  bool get loading => _loading != null;
  bool get imported =>
      _permission == PermissionStatus.granted ||
      _permission == PermissionStatus.limited;
  bool get needsSettings =>
      _permission == PermissionStatus.permanentlyDenied ||
      _permission == PermissionStatus.restricted;

  List<PhoneContact> search(String query, {int? limit}) {
    final text = _nameKey(query.trim());
    if (text.startsWith('@')) return const [];
    final tokens = text
        .split(RegExp(r'[\s\-‐‑–—]+'))
        .where((part) => part.isNotEmpty);
    final number = RegExp(r'^\+?[\d\s().\-‐‑–—]+$').hasMatch(text)
        ? text.replaceAll(RegExp(r'\D'), '')
        : '';
    final results = <PhoneContact>[];
    for (final contact in _contacts) {
      if (tokens.every(contact.nameKey.contains) ||
          (number.isNotEmpty &&
              contact.numbers.any(
                (phone) =>
                    phone.value.contains(number) ||
                    phone.label.replaceAll(RegExp(r'\D'), '').contains(number),
              ))) {
        results.add(contact);
        if (results.length == limit) break;
      }
    }
    return results;
  }

  Future<void> importContacts() async {
    if (needsSettings) {
      try {
        await FlutterContacts.permissions.openSettings();
      } on PlatformException {
        if (_disposed) return;
        error = 'Не удалось открыть настройки устройства.';
        notifyListeners();
      }
    } else {
      await refresh(requestPermission: true);
    }
  }

  Future<void> refresh({bool requestPermission = false}) {
    if (_disposed) return Future.value();
    if (_loading case final pending?) return pending;
    final request = _read(requestPermission).whenComplete(() {
      _loading = null;
      if (!_disposed) notifyListeners();
    });
    _loading = request;
    notifyListeners();
    return request;
  }

  Future<void> _read(bool requestPermission) async {
    error = null;
    try {
      var permission = await FlutterContacts.permissions
          .check(PermissionType.read)
          .timeout(const Duration(seconds: 5));
      if (_disposed) return;
      if (requestPermission &&
          (permission == PermissionStatus.denied ||
              permission == PermissionStatus.notDetermined)) {
        permission = await FlutterContacts.permissions.request(
          PermissionType.read,
        );
      }
      if (_disposed) return;
      _permission = permission;
      if (!imported) {
        _contacts = const [];
        if (requestPermission) error = 'Для импорта нужен доступ к контактам.';
        return;
      }
      final source = await FlutterContacts.getAll(
        properties: {ContactProperty.phone},
      ).timeout(const Duration(seconds: 15));
      if (_disposed) return;
      _contacts = [
        for (final entry in source)
          if (_toPhoneContact(entry) case final contact?) contact,
      ]..sort((first, second) => first.nameKey.compareTo(second.nameKey));
    } on PlatformException {
      _contacts = const [];
      error = 'Не удалось прочитать контакты. Повторите попытку.';
    } on TimeoutException {
      _contacts = const [];
      error = 'Телефонная книга долго не отвечает. Повторите попытку.';
    } on MissingPluginException {
      _contacts = const [];
      if (requestPermission)
        error = 'На этом устройстве импорт контактов недоступен.';
    }
  }

  PhoneContact? _toPhoneContact(Contact entry) {
    final numbers = <String, ContactNumber>{};
    for (final phone in entry.phones) {
      final display = phone.number.trim();
      final value =
          normalizePhoneNumber(phone.normalizedNumber ?? '') ??
          normalizePhoneNumber(display);
      if (value != null) {
        numbers.putIfAbsent(
          value,
          () => (label: display.isEmpty ? value : display, value: value),
        );
      }
    }
    if (numbers.isEmpty) return null;
    final name = entry.displayName?.trim() ?? '';
    return PhoneContact(
      name.isEmpty ? numbers.values.first.label : name,
      List.unmodifiable(numbers.values),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _contacts = const [];
    super.dispose();
  }
}

Future<String?> pickContactNumber(
  BuildContext context,
  PhoneContact contact,
) async {
  if (contact.numbers.length == 1) return contact.numbers.single.value;
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .65,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(contact.name),
              subtitle: const Text('Выберите номер для поиска в Vibic'),
            ),
            for (final number in contact.numbers)
              ListTile(
                leading: const Icon(Icons.phone_outlined),
                title: Text(number.label),
                onTap: () => Navigator.pop(context, number.value),
              ),
          ],
        ),
      ),
    ),
  );
}

class PhoneContactTile extends StatelessWidget {
  const PhoneContactTile(this.contact, {required this.onTap, super.key});

  final PhoneContact contact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return ListTile(
      leading: ChatAvatar(
        PreviewChat(
          name: contact.name,
          preview: '',
          time: '',
          initials: chatInitials(contact.name),
        ),
      ),
      title: Text(
        contact.name,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        contact.numbers.length == 1
            ? contact.numbers.single.label
            : 'Выбрать номер телефона',
        style: TextStyle(fontSize: 13, color: colors[VibicColor.secondaryText]),
      ),
      onTap: onTap,
    );
  }
}

class PhoneBookControls extends StatelessWidget {
  const PhoneBookControls({
    required this.book,
    required this.disabled,
    super.key,
  });

  final PhoneBook book;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const AssetIcon('profile-contacts', 20),
          title: Text(
            book.imported
                ? 'Контакты телефона'
                : book.needsSettings
                ? 'Разрешить доступ в настройках'
                : 'Импортировать контакты',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          trailing: book.loading
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : book.imported
              ? IconButton(
                  tooltip: 'Обновить контакты',
                  icon: const Icon(Icons.refresh),
                  onPressed: disabled ? null : () => book.refresh(),
                )
              : const AssetIcon('profile-next', 14),
          onTap: book.imported || book.loading || disabled
              ? null
              : book.importContacts,
        ),
        if (book.error case final error?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              error,
              style: TextStyle(
                color: VibicPalette.of(context)[VibicColor.error],
              ),
            ),
          ),
      ],
    );
  }
}
