class Sanction {
  const Sanction._(this.channel, this.rule, this.until, this.email);
  final bool channel;
  final String rule;
  final DateTime? until;
  final String email;

  static Sanction? parse(Object? data) {
    if (data is! Map<String, dynamic> || !data.containsKey('until'))
      return null;
    final type = data['type'],
        rule = data['rule'],
        email = data['appeal_email'],
        raw = data['until'];
    if (!const {'account_ban', 'channel_takedown'}.contains(type) ||
        rule is! String ||
        rule.trim().isEmpty ||
        rule.length > 100 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(rule) ||
        email is! String ||
        email.length > 254 ||
        !RegExp(r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$')
            .hasMatch(email))
      return null;
    final until = raw is String ? DateTime.tryParse(raw) : null;
    if (raw != null && (until == null || !until.isUtc)) return null;
    return Sanction._(type == 'channel_takedown', rule.trim(), until, email);
  }

  String get message {
    final subject = channel ? 'Вайб снят с публикации' : 'Аккаунт заблокирован';
    final t = until?.toLocal();
    String two(int i) => i.toString().padLeft(2, '0');
    final duration = t == null
        ? 'бессрочно'
        : 'до ${two(t.day)}.${two(t.month)}.${t.year} в ${two(t.hour)}:${two(t.minute)} по местному времени';
    return '$subject $duration. Пункт правил $rule. Для обжалования напишите на $email.';
  }
}
