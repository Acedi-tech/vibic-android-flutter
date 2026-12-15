/// Use the same host as the current profile QR. This does not register any
/// platform link association or authorize redirects to another host.
sealed class VibicLink {
  const VibicLink();
  static final _profile = RegExp(
    r'^(?:https://)?vibic\.app/([a-z_][a-z0-9_]{4,31})/?$',
    caseSensitive: false,
  );
  static final _invite = RegExp(
    r'^(?:https://)?vibic\.app/join/([a-zA-Z0-9_-]{8,64})/?$',
    caseSensitive: false,
  );

  static VibicLink? parse(String raw) {
    final value = raw.trim();
    if (value.length > 96 || value.codeUnits.any((c) => c < 33 || c > 126))
      return null;
    final user = _profile.firstMatch(value);
    if (user != null) return UsernameLink(user[1]!.toLowerCase());
    final invite = _invite.firstMatch(value);
    if (invite != null) return InvitationLink._(invite[1]!);
    return null;
  }

  static bool looksLikeLink(String raw) {
    final value = raw.toLowerCase();
    return value.contains('://') ||
        value.contains('vibic.app/') ||
        value.contains('/join/');
  }
}

final class UsernameLink extends VibicLink {
  const UsernameLink(this.username);
  final String username;
  String get url => 'https://vibic.app/$username';
}

final class InvitationLink extends VibicLink {
  const InvitationLink._(this.token);
  final String token;
}
