import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/domain/conflict.dart';

void main() {
  test('stale and equal batches cannot erase current attachment metadata', () {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    final initial = store.createNote(title: 'Файл');
    final file = store.addAttachment(noteId: initial.id, name: 'a.txt', mime: 'text/plain', size: 1, sha256: 'a' * 64);
    store.applyRemoteBatch('B', [RemoteNote(initial)], newCursor: 1);
    expect(store.attachmentsFor(initial.id).single.id, file.id);
    store.applyRemoteBatch('B', [RemoteNote(store.getNote(initial.id)!)], newCursor: 2);
    expect(store.attachmentsFor(initial.id).single.id, file.id);
  });

  for (final choice in [ConflictChoice.takeOther, ConflictChoice.keepBoth]) {
    test('conflict $choice restores properties and version-specific attachments', () {
      final a = NoteStore.inMemory(deviceId: 'A');
      final b = NoteStore.inMemory(deviceId: 'B');
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      final initial = a.createNote(title: 'Base');
      b.applyRemoteBatch('A', [RemoteNote(initial)], newCursor: 1);
      final folder = a.createFolder('Folder');
      a.moveToFolder([initial.id], folder.id);
      a.setImportant(initial.id, true);
      final file = a.addAttachment(noteId: initial.id, name: 'a.txt', mime: 'text/plain', size: 1, sha256: 'a' * 64);
      b.updateNote(initial.id, title: 'Winner');
      final remote = b.getNote(initial.id)!.copyWith(updatedAt: DateTime(2100));
      a.applyRemoteBatch('B', [RemoteNote(remote)], newCursor: 2);
      expect(a.attachmentsFor(initial.id), isEmpty);
      final conflict = a.conflictsFor(initial.id).single;
      expect(conflict.attachments!.single.id, file.id);
      expect(a.allAttachmentHashes(), contains(file.sha256));
      a.resolveConflict(conflict.id, choice);
      final restored = choice == ConflictChoice.takeOther ? a.getNote(initial.id)! :
          a.backupNotes().map((r) => r.note).singleWhere((n) => n.title.contains('копия конфликта'));
      expect(restored.folderId, folder.id);
      expect(restored.important, isTrue);
      expect(a.attachmentsFor(restored.id).single.sha256, file.sha256);
      expect(a.conflictsFor(initial.id), isEmpty);
    });
  }

  test('saving from an old editor base preserves both concurrent texts', () {
    final a = NoteStore.inMemory(deviceId: 'A');
    final b = NoteStore.inMemory(deviceId: 'B');
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    final base = a.createNote(title: 'Base');
    b.applyRemoteBatch('A', [RemoteNote(base)], newCursor: 1);
    b.updateNote(base.id, title: 'Remote');
    a.applyRemoteBatch('B', [RemoteNote(b.getNote(base.id)!)], newCursor: 2);
    a.updateNote(base.id, base: base, title: 'Local', content: jsonEncode([{'insert': 'Local\n'}]), plainText: 'Local\n');
    expect({a.getNote(base.id)!.title, a.conflictsFor(base.id).single.other.title}, {'Local', 'Remote'});
  });

  test('delayed editor save is preserved when its old vector is dominated', () {
    final a = NoteStore.inMemory(deviceId: 'A');
    addTearDown(a.dispose);
    final base = a.createNote(title: 'Base');
    a.updateNote(base.id, title: 'First local save');
    final current = a.getNote(base.id)!;
    final remote = current.copyWith(title: 'Remote descendant', version: current.version.increment('B'));
    a.applyRemoteBatch('B', [RemoteNote(remote)], newCursor: 1);
    a.updateNote(base.id, base: base, title: 'Delayed editor');
    expect(a.getNote(base.id)!.title, 'Delayed editor');
    expect(a.conflictsFor(base.id).single.other.title, 'Remote descendant');
  });
}
