import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/data/vault/vault_database.dart';
import 'package:notevibe/data/vault/vault_key.dart';
import 'package:notevibe/data/vault/vault_note_store.dart';
import 'package:notevibe/data/vault/vault_snapshots.dart';

void main() {
  test('restored database persists a schema repair without an edit', () async {
    final dir = await Directory.systemTemp.createTemp('nv-repair-snapshot-');
    addTearDown(() => dir.delete(recursive: true));
    final snapshots = VaultSnapshots(dir, await VaultKey.create());
    final initial = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    initial.store.createNote(title: 'Preserved');
    initial.database.database.execute('DROP INDEX notes_important');
    await initial.close();

    final reopened = VaultNoteStore(await snapshots.restoreLatest(), snapshots,
      deviceId: 'PC', restored: true);
    expect(reopened.hasUnsavedChanges, isTrue);
    await reopened.close();
    expect(await snapshots.generations(), [1, 2]);
    final saved = await snapshots.restoreLatest();
    addTearDown(saved.dispose);
    expect(saved.database.select("SELECT name FROM sqlite_master WHERE name = 'notes_important'"), hasLength(1));
    expect(saved.database.select('SELECT title FROM notes').single['title'], 'Preserved');
  });

  test('edits arriving during an in-flight save are drained by the same flush', () async {
    final dir = await Directory.systemTemp.createTemp('nv-inflight-');
    addTearDown(() => dir.delete(recursive: true));
    final snapshots = _PausedSnapshots(dir, await VaultKey.create());
    final vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    await vault.flush();
    final gate = Completer<void>();
    snapshots.pause = gate;
    snapshots.entered = Completer<void>();
    vault.store.setSetting('during_save', 'first');
    final flushing = vault.flush();
    await snapshots.entered!.future;
    vault.store.setSetting('during_save', 'last');
    vault.store.createNote(title: 'Written during save');
    gate.complete();
    await flushing;
    expect(vault.hasUnsavedChanges, isFalse);
    await vault.close();
    final restored = VaultNoteStore(await snapshots.restoreLatest(), snapshots, deviceId: 'PC');
    expect(restored.store.getSetting('during_save'), 'last');
    expect(restored.store.listNotes().single.title, 'Written during save');
    await restored.close();
  });

  test('one failed automatic burst reports one error and remains retryable', () async {
    final dir = await Directory.systemTemp.createTemp('nv-auto-failure-');
    addTearDown(() => dir.delete(recursive: true));
    final blocked = File('${dir.path}/blocked');
    await blocked.writeAsString('not a directory');
    final snapshots = VaultSnapshots(Directory(blocked.path), await VaultKey.create());
    final vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    final errors = <Object>[];
    final reported = Completer<void>();
    final sub = vault.errors.listen((error) {
      errors.add(error);
      if (!reported.isCompleted) reported.complete();
    });
    for (var i = 0; i < 100; i++) {
      vault.store.setSetting('failure_$i', '$i');
    }
    await reported.future;
    expect(errors, hasLength(1));
    expect(vault.hasUnsavedChanges, isTrue);
    expect(vault.lastSaveError, isA<FileSystemException>());
    await blocked.delete();
    await vault.flush();
    expect(vault.hasUnsavedChanges, isFalse);
    expect(vault.lastSaveError, isNull);
    await sub.cancel();
    await vault.close();
    final restored = VaultNoteStore(await snapshots.restoreLatest(), snapshots, deviceId: 'PC');
    expect(restored.store.getSetting('failure_99'), '99');
    await restored.close();
  });

  test('automatic burst save completes without an explicit flush', () async {
    final dir = await Directory.systemTemp.createTemp('nv-auto-burst-');
    addTearDown(() => dir.delete(recursive: true));
    final snapshots = VaultSnapshots(dir, await VaultKey.create());
    final vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    await vault.flush();
    final saved = vault.persistenceChanges.first;
    for (var i = 0; i < 50; i++) {
      vault.store.setSetting('auto_$i', '$i');
    }
    await saved;
    expect(vault.hasUnsavedChanges, isFalse);
    expect(await snapshots.generations(), hasLength(2));
    await vault.close();
  });

  test('immediate close drains a scheduled save before disposing the database', () async {
    final dir = await Directory.systemTemp.createTemp('nv-close-burst-');
    addTearDown(() => dir.delete(recursive: true));
    final snapshots = VaultSnapshots(dir, await VaultKey.create());
    final vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    await vault.flush();
    vault.store.setSetting('before_close', 'safe');
    await vault.close();
    final restored = VaultNoteStore(await snapshots.restoreLatest(), snapshots, deviceId: 'PC');
    expect(restored.store.getSetting('before_close'), 'safe');
    await restored.close();
  });

  test('synchronous burst publishes one snapshot and explicit flush bypasses scheduling', () async {
    final dir = await Directory.systemTemp.createTemp('nv-burst-');
    addTearDown(() => dir.delete(recursive: true));
    final snapshots = VaultSnapshots(dir, await VaultKey.create());
    final vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    await vault.flush();
    final before = (await snapshots.generations()).length;
    for (var i = 0; i < 100; i++) {
      vault.store.setSetting('setting_$i', 'value_$i');
    }
    expect(vault.hasUnsavedChanges, isTrue);
    await vault.flush();
    expect(vault.hasUnsavedChanges, isFalse);
    expect((await snapshots.generations()).length - before, 1);
    await vault.close();
    final restored = VaultNoteStore(await snapshots.restoreLatest(), snapshots, deviceId: 'PC');
    for (var i = 0; i < 100; i++) {
      expect(restored.store.getSetting('setting_$i'), 'value_$i');
    }
    await restored.close();
  });

  test('clean flush does not leave a cached future that prevents later saves', () async {
    final dir = await Directory.systemTemp.createTemp('nv-clean-flush-');
    addTearDown(() => dir.delete(recursive: true));
    final snapshots = VaultSnapshots(dir, await VaultKey.create());
    final vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    await vault.flush();
    await vault.flush();
    vault.store.setSetting('after_clean_flush', 'preserved');
    await vault.flush();
    expect(vault.hasUnsavedChanges, isFalse);
    await vault.close();
    final restored = VaultNoteStore(await snapshots.restoreLatest(), snapshots, deviceId: 'PC');
    expect(restored.store.getSetting('after_clean_flush'), 'preserved');
    await restored.close();
  });

  test('settings-only change survives flush, close and encrypted reopen without UI/sync events', () async {
    final dir = await Directory.systemTemp.createTemp('nv-settings-persistence-');
    addTearDown(() => dir.delete(recursive: true));
    final snapshots = VaultSnapshots(dir, await VaultKey.create());
    final vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    await vault.flush();
    var events = 0;
    final sub = vault.store.changes.listen((_) => events++);
    vault.store.setSetting('performance_mode', 'economy');
    await vault.flush();
    expect(events, 0);
    await sub.cancel();
    await vault.close();
    final reopened = VaultNoteStore(await snapshots.restoreLatest(), snapshots, deviceId: 'PC');
    expect(reopened.store.getSetting('performance_mode'), 'economy');
    await reopened.close();
  });

  test('real note store survives encrypted save and reopen with metadata', () async {
    final dir = await Directory.systemTemp.createTemp('notehub-vault-store-test-');
    addTearDown(() => dir.delete(recursive: true));
    final key = await VaultKey.create();
    final snapshots = VaultSnapshots(dir, key);
    final vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    final n = vault.store.createNote(title: 'Секретная заметка');
    final a = vault.store.addAttachment(noteId: n.id, name: 'original.pdf', mime: 'application/pdf', size: 3, sha256: 'a' * 64);
    vault.store.renameAttachment(a.id, 'Мой документ');
    vault.store.setSetting('device_name', 'Мой ПК');
    vault.store.updateNote(n.id, title: 'Последняя версия');
    await vault.flush();
    expect(vault.hasUnsavedChanges, isFalse);
    await vault.close();
    final reopened = VaultNoteStore(await snapshots.restoreLatest(), snapshots, deviceId: 'PC');
    expect(reopened.store.getNote(n.id)!.title, 'Последняя версия');
    expect(reopened.store.attachmentsFor(n.id).single.label, 'Мой документ');
    expect(reopened.store.getSetting('device_name'), 'Мой ПК');
    await reopened.close();
    final entries = await dir.list().toList();
    expect(entries.every((e) => e.path.endsWith('.nhv')), isTrue);
  });

  test('failed persistence stays dirty, close refuses data loss and retry works', () async {
    final dir = await Directory.systemTemp.createTemp('notehub-vault-store-test-');
    addTearDown(() => dir.delete(recursive: true));
    final blocked = File('${dir.path}/blocked');
    await blocked.writeAsString('not a directory');
    final snapshots = VaultSnapshots(Directory(blocked.path), await VaultKey.create());
    final vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'PC');
    vault.store.createNote(title: 'Не потерять');
    await expectLater(vault.flush(), throwsA(isA<FileSystemException>()));
    expect(vault.lastSaveError, isA<FileSystemException>());
    expect(vault.hasUnsavedChanges, isTrue);
    await expectLater(vault.close(), throwsA(isA<FileSystemException>()));
    expect(vault.store.listNotes().single.title, 'Не потерять');
    await blocked.delete();
    await vault.flush();
    expect(vault.hasUnsavedChanges, isFalse);
    expect(vault.lastSaveError, isNull);
    await vault.close();
    final restored = VaultNoteStore(await snapshots.restoreLatest(), snapshots, deviceId: 'PC');
    expect(restored.store.listNotes().single.title, 'Не потерять');
    await restored.close();
  });
}

/// Pause after a real snapshot is published but before the coordinator marks
/// that revision saved, allowing deterministic edits during the save await.
class _PausedSnapshots extends VaultSnapshots {
  Completer<void>? pause;
  Completer<void>? entered;
  _PausedSnapshots(super.directory, super.key);

  @override
  Future<int> save(VaultDatabase database) async {
    final generation = await super.save(database);
    final gate = pause;
    if (gate != null) {
      pause = null;
      entered!.complete();
      await gate.future;
    }
    return generation;
  }
}
