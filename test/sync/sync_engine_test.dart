import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/domain/conflict.dart';
import 'package:notevibe/sync/engine/sync_engine.dart';

import 'helpers.dart';

void main() {
  late Device a, b;

  setUp(() async {
    a = await Device.create('A');
    // B's clock runs slightly later so "last edit wins" is deterministic.
    b = await Device.create('B', clock: FakeClock(DateTime(2026, 1, 1, 12, 0, 30)));
    a.trust(b);
    b.trust(a);
  });

  tearDown(() {
    a.store.dispose();
    b.store.dispose();
  });

  test('one-way: new notes reach the other device', () async {
    for (var i = 0; i < 5; i++) {
      a.store.createNote(title: 'n$i', plainText: 'text $i');
    }
    final (sa, sb) = await syncPair(a, b);
    expect(sa.sent, 5);
    expect(sb.received, 5);
    expect(b.store.listNotes().map((n) => n.title).toSet(), {'n0', 'n1', 'n2', 'n3', 'n4'});
  });

  test('bulk importance keeps individual versions and syncs every selected note', () async {
    final notes = List.generate(25, (i) => a.store.createNote(title: 'Bulk $i'));
    await syncPair(a, b);
    a.store.setImportantBatch(notes.map((n) => n.id), true);
    final (sent, received) = await syncPair(a, b);
    expect(sent.sent, 25);
    expect(received.received, 25);
    for (final note in notes) {
      expect(b.store.getNote(note.id)!.important, isTrue);
      expect(b.store.getNote(note.id)!.version, a.store.getNote(note.id)!.version);
    }
    a.store.setImportantBatch(notes.map((n) => n.id), true);
    final (idleA, idleB) = await syncPair(a, b);
    expect(idleA.sent + idleB.sent, 0);
  });

  test('attachment-only conflicts and their resolution survive encrypted sync', () async {
    final note = a.store.createNote(title: 'Same text');
    await syncPair(a, b);
    final fileA = a.store.addAttachment(noteId: note.id, name: 'a.txt', mime: 'text/plain', size: 1, sha256: 'a' * 64);
    final fileB = b.store.addAttachment(noteId: note.id, name: 'b.txt', mime: 'text/plain', size: 1, sha256: 'b' * 64);
    await syncPair(a, b);
    for (final device in [a, b]) {
      expect(device.store.attachmentsFor(note.id).single.sha256, fileB.sha256);
      expect(device.store.conflictsFor(note.id).single.attachments!.single.sha256, fileA.sha256);
      expect(device.store.allAttachmentHashes(), containsAll([fileA.sha256, fileB.sha256]));
    }
    b.store.resolveConflict(b.store.conflictsFor(note.id).single.id, ConflictChoice.takeOther);
    await syncPair(b, a);
    for (final device in [a, b]) {
      expect(device.store.attachmentsFor(note.id).single.sha256, fileA.sha256);
      expect(device.store.conflictsFor(note.id), isEmpty);
    }
  });

  test('offline folder creation above local limit keeps all synced folders', () async {
    for (var i = 0; i < 11; i++) {
      a.store.createFolder('A$i');
      b.store.createFolder('B$i');
    }
    await syncPair(a, b);
    expect(a.store.listFolders(), hasLength(22));
    expect(b.store.listFolders(), hasLength(22));
    expect(() => a.store.createFolder('Ещё'), throwsStateError);
    expect(() => b.store.createFolder('Ещё'), throwsStateError);
    final (sa, sb) = await syncPair(a, b);
    expect(sa.sent + sb.sent, 0);
  });

  test('malformed document cannot apply a partially decoded batch', () async {
    final existing = b.store.createNote(title: 'Сохранить');
    a.store.createNote(title: 'Валидная');
    final malformed = a.store.createNote(title: 'Повреждённая', content: '{}');
    final cursor = b.store.getPeer(a.id)!.recvCursor;
    await expectLater(syncPair(a, b), throwsA(anything));
    expect(b.store.listNotes().map((n) => n.id), [existing.id]);
    expect(b.store.getPeer(a.id)!.recvCursor, cursor);
    a.store.updateNote(malformed.id, content: '[{"insert":"Исправлено\\n"}]');
    await syncPair(a, b);
    expect(b.store.listNotes(), hasLength(3));
  });

  test('unsupported folder capability fails before any notes are applied', () async {
    final folder = a.store.createFolder('Работа');
    a.store.createNote(title: 'Не передавать', folderId: folder.id);
    await expectLater(syncPair(a, b, capabilitiesB: const {}), throwsA(isA<SyncProtocolException>()));
    expect(b.store.listNotes(), isEmpty);
    expect(b.store.listFolders(), isEmpty);
    expect(a.store.listNotes().single.folderId, folder.id);
  });

  test('unsupported initiator cannot apply notes in either direction', () async {
    a.store.createNote(title: 'A');
    b.store.createNote(title: 'B');
    await expectLater(syncPair(a, b, capabilitiesA: const {}), throwsA(isA<SyncProtocolException>()));
    expect(a.store.listNotes().single.title, 'A');
    expect(b.store.listNotes().single.title, 'B');
    // An upgrade must resume normally; a rejected handshake must not advance
    // either receive cursor or require pairing the devices again.
    await syncPair(a, b);
    expect(a.store.listNotes(), hasLength(2));
    expect(b.store.listNotes(), hasLength(2));
  });

  test('concurrent folder move and text edit keep both versions on both peers', () async {
    final folder = a.store.createFolder('Работа');
    final note = a.store.createNote(title: 'Начало');
    await syncPair(a, b);
    a.store.moveToFolder([note.id], folder.id);
    b.store.updateNote(note.id, title: 'Изменённый текст');
    await syncPair(a, b);
    for (final device in [a, b]) {
      final versions = [device.store.getNote(note.id)!, ...device.store.conflictsFor(note.id).map((c) => c.other)];
      expect(versions.any((n) => n.folderId == folder.id), isTrue);
      expect(versions.any((n) => n.title == 'Изменённый текст'), isTrue);
    }
    final (sa, sb) = await syncPair(a, b);
    expect(sa.sent + sb.sent, 0);
  });

  test('two-way and only changed notes are transmitted', () async {
    final n1 = a.store.createNote(title: 'from A');
    b.store.createNote(title: 'from B');
    await syncPair(a, b);
    expect(a.store.listNotes(), hasLength(2));
    expect(b.store.listNotes(), hasLength(2));

    // Nothing changed -> nothing sent (no echo back either).
    var (sa, sb) = await syncPair(a, b);
    expect(sa.sent + sb.sent, 0);

    a.store.updateNote(n1.id, title: 'from A edited');
    (sa, sb) = await syncPair(a, b);
    expect(sa.sent, 1);
    expect(sb.sent, 0);
    expect(b.store.getNote(n1.id)!.title, 'from A edited');
    expect(b.store.getNote(n1.id)!.version, a.store.getNote(n1.id)!.version);
  });

  test('sync initiated by the other side works the same', () async {
    final n = b.store.createNote(title: 'phone note');
    await syncPair(a, b);
    a.store.updateNote(n.id, title: 'edited on pc');
    await syncPair(b, a);
    expect(b.store.getNote(n.id)!.title, 'edited on pc');
  });

  test('deletion propagates', () async {
    final n = a.store.createNote(title: 'to delete');
    await syncPair(a, b);
    b.store.deleteNote(n.id);
    await syncPair(a, b);
    expect(a.store.listNotes(), isEmpty);
    expect(a.store.getNote(n.id)!.deleted, isTrue);
  });

  test('concurrent edits produce a conflict, both versions kept', () async {
    final n = a.store.createNote(title: 'base');
    await syncPair(a, b);
    a.store.updateNote(n.id, title: 'edit on A');
    b.store.updateNote(n.id, title: 'edit on B');

    final (sa, sb) = await syncPair(a, b);
    expect(sa.conflicts + sb.conflicts, greaterThan(0));

    // Both converge on the same winner (later edit = B) ...
    final na = a.store.getNote(n.id)!;
    final nb = b.store.getNote(n.id)!;
    expect(na.title, 'edit on B');
    expect(nb.title, 'edit on B');
    expect(na.version, nb.version);
    // ... and both still have the other version as a conflict.
    expect(na.hasConflict, isTrue);
    expect(a.store.conflictsFor(n.id).single.other.title, 'edit on A');
    expect(b.store.conflictsFor(n.id).single.other.title, 'edit on A');
  });

  test('conflict resolution propagates and clears conflict everywhere', () async {
    final n = a.store.createNote(title: 'base');
    await syncPair(a, b);
    a.store.updateNote(n.id, title: 'A');
    b.store.updateNote(n.id, title: 'B');
    await syncPair(a, b);

    final c = a.store.conflictsFor(n.id).single;
    a.store.resolveConflict(c.id, ConflictChoice.takeOther);
    expect(a.store.getNote(n.id)!.title, 'A');
    expect(a.store.conflictCount, 0);

    await syncPair(a, b);
    expect(b.store.getNote(n.id)!.title, 'A');
    expect(b.store.conflictCount, 0);
    // Stable afterwards.
    await syncPair(b, a);
    expect(a.store.conflictCount + b.store.conflictCount, 0);
  });

  test('identical concurrent edits do not create a conflict', () async {
    final n = a.store.createNote(title: 'base');
    await syncPair(a, b);
    a.store.updateNote(n.id, title: 'same');
    b.store.updateNote(n.id, title: 'same');
    await syncPair(a, b);
    expect(a.store.conflictCount + b.store.conflictCount, 0);
  });

  test('edit wins over concurrent delete (no data loss)', () async {
    final n = a.store.createNote(title: 'keep me');
    await syncPair(a, b);
    a.store.deleteNote(n.id);
    b.store.updateNote(n.id, title: 'edited');
    await syncPair(a, b);
    expect(a.store.getNote(n.id)!.deleted, isFalse);
    expect(a.store.getNote(n.id)!.title, 'edited');
    expect(b.store.getNote(n.id)!.deleted, isFalse);
  });

  test('connection drop mid-sync loses nothing and resumes', () async {
    for (var i = 0; i < 9; i++) {
      a.store.createNote(title: 'n$i');
    }
    // Handshake = 2 frames from A, then start, then batches. Drop early.
    await expectLater(syncPair(a, b, dropAfter: 5), throwsA(anything));
    final partial = b.store.listNotes().length;
    expect(partial, lessThan(9));
    // Whatever was applied is consistent (whole batches only).
    expect(partial % 2, 0);

    final (sa, _) = await syncPair(a, b);
    expect(b.store.listNotes(), hasLength(9));
    // Only the remainder was sent on resume.
    expect(sa.sent, 9 - partial);
  });

  test('re-delivery of the same batch is idempotent', () async {
    final n = a.store.createNote(title: 'x');
    await syncPair(a, b);
    final before = b.store.getNote(n.id)!;
    // Force resend by resetting B's cursor.
    final batch = a.store.changesSince(0);
    final r = b.store.applyRemoteBatch('A', batch.notes, newCursor: batch.lastSeq);
    expect(r.applied, 0);
    expect(b.store.getNote(n.id)!.version, before.version);
    expect(b.store.conflictCount, 0);
  });

  test('peer reinstall (new epoch) triggers full resync', () async {
    a.store.createNote(title: 'one');
    a.store.createNote(title: 'two');
    await syncPair(a, b);
    // B reinstalls: fresh DB, same identity.
    b.store.dispose();
    b = await Device.create('B');
    b.trust(a);
    await syncPair(a, b);
    expect(b.store.listNotes(), hasLength(2));
  });

  test('three devices converge', () async {
    final c = await Device.create('C');
    c.trust(a);
    a.trust(c);
    c.trust(b);
    b.trust(c);
    final n = a.store.createNote(title: 'shared');
    await syncPair(a, b);
    await syncPair(b, c);
    c.store.updateNote(n.id, title: 'from C');
    await syncPair(c, a);
    await syncPair(a, b);
    expect(a.store.getNote(n.id)!.title, 'from C');
    expect(b.store.getNote(n.id)!.title, 'from C');
    c.store.dispose();
  });

  test('unpaired peer cannot sync', () async {
    b.store.removePeer('A');
    await expectLater(syncPair(a, b), throwsA(isA<Object>()));
    expect(isNetworkError(Exception()), isFalse);
  });
}
