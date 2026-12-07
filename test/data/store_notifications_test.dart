import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/ui/providers.dart';

void main() {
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
