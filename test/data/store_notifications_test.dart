import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/ui/providers.dart';

void main() {
  test('100 importance edits produce one revision and no notifications for no-op batches', () async {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    final notes = List.generate(100, (i) => store.createNote(title: 'Note $i'));
    final before = store.logSeq;
    var documents = 0;
    var persistence = 0;
    final sub = store.noteChanges.listen((_) => documents++);
    final saves = store.persistenceChanges.listen((_) => persistence++);
    addTearDown(sub.cancel);
    addTearDown(saves.cancel);
    store.setImportantBatch([...notes.map((n) => n.id), notes.first.id, 'missing'], true);
    expect(documents, 1);
    expect(persistence, 1);
    expect(store.logSeq - before, 100);
    for (final original in notes) {
      final updated = store.getNote(original.id)!;
      expect(updated.important, isTrue);
      expect(updated.version['A'], original.version['A'] + 1);
      expect(updated.content, original.content);
    }
    store.setImportantBatch(notes.map((n) => n.id), true);
    store.setImportantBatch([], false);
    expect(documents, 1);
    expect(persistence, 1);
    expect(store.logSeq - before, 100);
  });

  test('unfiltered main list and all-notes board share the same queried snapshot', () async {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    store.createNote(title: 'Visible');
    final container = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    addTearDown(container.dispose);
    final sub = container.listen(boardNotesProvider(null), (_, _) {});
    addTearDown(sub.close);
    await container.read(noteChangesProvider.future);
    expect(identical(container.read(notesProvider), container.read(boardNotesProvider(null))), isTrue);
    store.createNote(title: 'Next');
    await Future<void>.delayed(Duration.zero);
    expect(identical(container.read(notesProvider), container.read(boardNotesProvider(null))), isTrue);
    expect(container.read(notesProvider), hasLength(2));
  });

  test('first mutation after the initial revision cannot fall into a subscription gap', () async {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    final container = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    addTearDown(container.dispose);
    final notes = container.listen(noteChangesProvider, (_, _) {});
    final all = container.listen(storeChangesProvider, (_, _) {});
    addTearDown(notes.close);
    addTearDown(all.close);
    await Future.wait([container.read(noteChangesProvider.future), container.read(storeChangesProvider.future)]);
    store.createNote(title: 'First edit');
    await Future<void>.delayed(Duration.zero);
    expect(container.read(noteChangesProvider).requireValue, 1);
    expect(container.read(storeChangesProvider).requireValue, 1);
  });

  test('peer updates retain persistence notifications without document events', () async {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    var all = 0;
    var notes = 0;
    final full = store.changes.listen((_) => all++);
    final documents = store.noteChanges.listen((_) => notes++);
    addTearDown(full.cancel);
    addTearDown(documents.cancel);
    store.upsertPeer(deviceId: 'B', name: 'B', publicKey: List.filled(32, 0));
    store.updatePeerSeen('B', synced: true);
    store.setFileHolders('B', ['hash']);
    store.removePeer('B');
    expect(all, 4);
    expect(notes, 0);
    final note = store.createNote(title: 'Original');
    store.updateNote(note.id, title: 'Edited');
    store.deleteNote(note.id);
    expect(all, 7);
    expect(notes, 3);
  });

  test('boards reuse snapshots for peer changes but refresh after edits', () async {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    final folder = store.createFolder('Folder');
    final note = store.createNote(title: 'Original', folderId: folder.id);
    final container = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    addTearDown(container.dispose);
    final subscription = container.listen(boardNotesProvider(folder.id), (_, _) {});
    addTearDown(subscription.close);
    await container.read(noteChangesProvider.future);
    final before = container.read(boardNotesProvider(folder.id));
    final folders = container.read(foldersProvider);
    store.upsertPeer(deviceId: 'B', name: 'B', publicKey: List.filled(32, 0));
    store.setFileHolders('B', ['hash']);
    await Future<void>.delayed(Duration.zero);
    expect(identical(container.read(boardNotesProvider(folder.id)), before), isTrue);
    expect(identical(container.read(foldersProvider), folders), isTrue);
    store.updateNote(note.id, title: 'Edited');
    await Future<void>.delayed(Duration.zero);
    expect(container.read(boardNotesProvider(folder.id)).single.title, 'Edited');
    store.deleteFolder(folder.id);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(foldersProvider), isEmpty);
    expect(container.read(boardNotesProvider('')).single.id, note.id);
  });
}
