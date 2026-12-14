final _phoneSeparators = RegExp(r'[\s().\-‐‑–—]');
final _phonePattern = RegExp(r'^\+?\d{10,15}$');

String? normalizePhoneNumber(String input) {
  var value = input.trim().replaceAll(_phoneSeparators, '');
  if (value.startsWith('00')) value = '+${value.substring(2)}';
  if (!_phonePattern.hasMatch(value)) return null;
  if (value.startsWith('+')) return value;
  if (value.length == 10) return '+7$value';
  if (value.length == 11 && value.startsWith('8')) {
    return '+7${value.substring(1)}';
  }
  return '+$value';
}
