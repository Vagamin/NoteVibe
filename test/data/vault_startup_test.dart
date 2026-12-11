import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/data/vault/vault_key.dart';
import 'package:notevibe/data/vault/vault_key_store.dart';
import 'package:notevibe/data/vault/vault_lock.dart';
import 'package:notevibe/data/vault/vault_migration.dart';
import 'package:notevibe/data/vault/vault_mode.dart';
import 'package:notevibe/sync/crypto/keys.dart';
import 'package:notevibe/ui/providers.dart';
import 'package:notevibe/update/update_service.dart';
import 'package:notevibe/update/windows_restart.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('encrypted Windows startup and update reopen preserve edits and identity', () async {
    final dir = await Directory.systemTemp.createTemp('notehub-startup-test-');
    addTearDown(() => dir.delete(recursive: true));
    final legacyFile = File('${dir.path}/notevibe.db');
    final legacy = NoteStore.open(legacyFile.path, deviceId: 'PC');
    final note = legacy.createNote(title: 'Protected note');
    legacy.dispose();
    final sourceKeys = MemoryKeyStore();
    final identity = await DeviceIdentity.loadOrCreate(sourceKeys, 'PC', 'Computer');
    await File('${dir.path}/device_id').writeAsString('PC');
    await VaultMigration.prepare(legacyDatabase: legacyFile, legacyFiles: dir,
      destination: Directory('${dir.path}/vault'), deviceId: 'PC', password: 'Startup password', sourceKeys: sourceKeys);
    await File('${dir.path}/storage-mode.json').writeAsString('{"v":1,"mode":"encrypted"}');
    final args = ['--data-dir', dir.path];
    await expectLater(AppServices.init(args), throwsA(isA<VaultLocked>()));
    await expectLater(AppServices.init(args, 'wrong'), throwsException);
    final services = await AppServices.init(args, 'Startup password');
    const editedTitle = 'Saved by the pending editor before restart';
    try {
      expect(services.vault, isNotNull);
      expect(services.store.getNote(note.id)!.title, 'Protected note');
      expect(services.sync.identity.publicKey, identity.publicKey);
      void persistEdit() => services.store.updateNote(note.id, title: editedTitle);
      services.pendingEditors.add(persistEdit);
      final launcher = await File('${dir.path}/NoteVibe.exe').writeAsString('old fixture');
      final download = await File('${dir.path}/download.exe').writeAsString('new fixture');
      await restartWindowsSafely(
        flush: services.flush,
        prepare: () async {
          // Replacement runs with the original owner still holding the data lock.
          await expectLater(VaultLock.acquire(dir), throwsA(isA<FileSystemException>()));
          expect(services.vault!.notes.hasUnsavedChanges, isFalse);
          return UpdateService.replaceWindowsLauncher(download, launcher.path);
        },
        close: services.close,
        launch: (path) async {
          // Never execute fixture bytes: reopen with the same real startup path.
          expect(await File(path).readAsString(), 'new fixture');
          final reopened = await AppServices.init(args, 'Startup password');
          try {
            expect(reopened.store.getNote(note.id)!.title, editedTitle);
            expect(reopened.sync.identity.publicKey, identity.publicKey);
          } finally {
            await reopened.close();
          }
        },
      );
    } finally {
      await services.close();
    }
    // Inject damaged encrypted identity: startup must fail but release its lock.
    final vaultDir = Directory('${dir.path}/vault');
    final key = await VaultKey.unwrap(await File('${vaultDir.path}/key.json').readAsString(), 'Startup password');
    final keys = VaultKeyStore(Directory('${vaultDir.path}/keys'), key);
    await keys.write('identity_x25519', [1]);
    await expectLater(AppServices.init(args, 'Startup password'), throwsException);
    await keys.write('identity_x25519', (await sourceKeys.read('identity_x25519'))!);
    final retried = await AppServices.init(args, 'Startup password');
    await retried.close();
  }, skip: !Platform.isWindows, timeout: const Timeout(Duration(minutes: 3)));
}
