import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notevibe/main.dart';
import 'package:notevibe/ui/notes_list/notes_list.dart';
import 'package:notevibe/ui/providers.dart';
import 'app_test.dart' show makeServices;

void main() {
  testWidgets('note metadata follows the configured note scale', (tester) async {
    late AppServices services;
    await tester.runAsync(() async => services = await makeServices());
    final folder = services.store.createFolder('Работа');
    final note = services.store.createNote(title: 'Масштаб', folderId: folder.id);
    services.store.setImportant(note.id, true);
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(services)],
      child: const NoteVibeApp(),
    ));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(NoteVibeApp)));
    final normalImportant = tester.widget<Text>(find.text('ВАЖНОЕ')).style!.fontSize!;
    container.read(noteFontSizeProvider.notifier).set(NoteFontSize.maximum);
    await tester.pumpAndSettle();
    final largeImportant = tester.widget<Text>(find.text('ВАЖНОЕ')).style!.fontSize!;
    expect(largeImportant, greaterThan(normalImportant));
    expect(find.byType(NoteCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('attachment indicator appears only when note has attachments and scales with font', (tester) async {
    late AppServices services;
    await tester.runAsync(() async => services = await makeServices());
    final noteWith = services.store.createNote(title: 'С файлом');
    final attachment = services.store.addAttachment(
      noteId: noteWith.id,
      name: 'doc.pdf',
      mime: 'application/pdf',
      size: 1024,
      sha256: 'a' * 64,
    );
    services.store.createNote(title: 'Без файла');

    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(services)],
      child: const NoteVibeApp(),
    ));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.attach_file), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(NoteVibeApp)));
    final initialSize = tester.widget<Text>(find.text('1')).style!.fontSize!;

    container.read(noteFontSizeProvider.notifier).set(NoteFontSize.maximum);
    await tester.pumpAndSettle();
    final scaledSize = tester.widget<Text>(find.text('1')).style!.fontSize!;
    expect(scaledSize, greaterThan(initialSize));

    final second = services.store.addAttachment(
      noteId: noteWith.id,
      name: 'other.pdf',
      mime: 'application/pdf',
      size: 2048,
      sha256: 'b' * 64,
    );
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);

    services.store.removeAttachment(attachment.id);
    services.store.removeAttachment(second.id);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.attach_file), findsNothing);
  });
}
