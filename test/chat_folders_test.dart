import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibic_flutter_preview/chat_folders.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'folders survive a restart but never cross accounts or servers',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final server = Uri.parse('https://vibes.invalid/v2');
      await FolderStore(server, 'alice').write([
        const ChatFolder('work', 'Работа', {'id-1', 'id-2'}),
      ]);
      final folder = (await FolderStore(server, 'alice').read()).single;
      expect(folder.name, 'Работа');
      expect(folder.chatIds, {'id-1', 'id-2'});
      expect(await FolderStore(server, 'bob').read(), isEmpty);
      expect(
        await FolderStore(
          Uri.parse('https://other.invalid/v2'),
          'alice',
        ).read(),
        isEmpty,
      );
      await FolderStore(server, 'alice').write([]);
      expect(await FolderStore(server, 'alice').read(), isEmpty);
    },
  );
}
