import 'dart:convert';

import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/ui/providers.dart';
import 'app_test.dart' show makeServices, pumpApp;

void main() {
  testWidgets('remote edit during debounce preserves both versions as a conflict', (tester) async {
    late AppServices services;
    await tester.runAsync(() async => services = await makeServices());
    final peer = NoteStore.inMemory(deviceId: 'B');
    addTearDown(peer.dispose);
    final initial = services.store.createNote(title: 'Concurrent editor',
      content: jsonEncode([{'insert': 'Base\n'}]), plainText: 'Base\n');
    peer.applyRemoteBatch('TEST', [RemoteNote(initial)], newCursor: 1);
    await pumpApp(tester, services);
    await tester.tap(find.text('Concurrent editor'));
    await tester.pumpAndSettle();
    final controller = tester.widget<QuillEditor>(find.byType(QuillEditor)).controller;
    controller.replaceText(0, 0, 'Local ', null);
    await tester.pump(const Duration(milliseconds: 10));
    peer.updateNote(initial.id, content: jsonEncode([{'insert': 'Remote\n'}]), plainText: 'Remote\n');
    services.store.applyRemoteBatch('B', [RemoteNote(peer.getNote(initial.id)!)], newCursor: 2);
    await tester.pump(const Duration(milliseconds: 600));
    expect({services.store.getNote(initial.id)!.plainText,
      services.store.conflictsFor(initial.id).single.other.plainText}, {'Local Base\n', 'Remote\n'});
  });
}
