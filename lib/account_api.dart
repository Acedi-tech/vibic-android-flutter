import 'chat_api.dart';
import 'vibic_api.dart';

const _levels = {'everybody', 'contacts', 'nobody'};
const _flags = {'findable_by_phone', 'push_enabled', 'show_preview'};
const _privacy = {'last_seen', 'phone'};

/// Refuse an incomplete privacy snapshot instead of displaying missing fields
/// as false. Only the response from the server confirms a saved preference.
extension AccountApi on VibicApi {
  Future<VibicJson> accountSettings({String? field, Object? value}) async {
    if (field != null &&
        !((_flags.contains(field) && value is bool) ||
            (_privacy.contains(field) && _levels.contains(value)))) {
      throw const VibicProblem('Неизвестная настройка аккаунта.');
    }
    final data = await authorized(
      field == null ? 'GET' : 'PATCH',
      '/me/settings',
      body: field == null ? null : {field: value},
    );
    if (_flags.any((name) => data[name] is! bool) ||
        _privacy.any((name) => !_levels.contains(data[name]))) {
      throw const VibicProblem('Сервер вернул неполные настройки аккаунта.');
    }
    if (field != null && data[field] != value) {
      throw const VibicProblem('Сервер не подтвердил изменение настройки.');
    }
    return data;
  }

  Future<List<VibicJson>> accountCollection({required bool blocked}) async {
    const invalid = VibicProblem(
      'Не удалось получить полный список. Повторите попытку.',
    );
    final items = <VibicJson>[];
    final seen = <String>{};
    final ids = <String>{};
    String? cursor;
    var currentCount = 0;
    do {
      final data = await authorized(
        'GET',
        blocked ? '/me/blocks' : '/me/sessions',
        query: {if (cursor != null) 'cursor': cursor},
      );
      final rows = data['items'];
      if (rows is! List) throw invalid;
      for (final row in rows) {
        if (row is! VibicJson) throw invalid;
        final entry = blocked ? row['user'] : row;
        if (entry is! VibicJson) throw invalid;
        final id = entry['id'];
        if (id is! String || !validResourceId(id) || !ids.add(id))
          throw invalid;
        if (blocked) {
          try {
            userPreview(entry);
          } on TypeError {
            throw invalid;
          }
        } else {
          if (row['is_current'] is! bool ||
              row['device_name'] is! String ||
              row['platform'] is! String ||
              (row['last_used_at'] != null && row['last_used_at'] is! String))
            throw invalid;
          if (row['is_current'] == true) currentCount++;
        }
        items.add(row);
      }
      final next = data['next_cursor'];
      // GET /me/sessions has no cursor parameter in v2.
      if (next != null &&
          (!blocked || next is! String || next.isEmpty || !seen.add(next)))
        throw invalid;
      cursor = next as String?;
    } while (cursor != null);
    if (!blocked && currentCount != 1) throw invalid;
    return items;
  }
}
