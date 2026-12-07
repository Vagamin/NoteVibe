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
    final normalDate = tester.widget<Text>(find.text(formatShortDate(note.updatedAt))).style!.fontSize!;
    final normalImportant = tester.widget<Text>(find.text('ВАЖНОЕ')).style!.fontSize!;
    container.read(noteFontSizeProvider.notifier).set(NoteFontSize.maximum);
    await tester.pumpAndSettle();
    final largeDate = tester.widget<Text>(find.text(formatShortDate(note.updatedAt))).style!.fontSize!;
    final largeImportant = tester.widget<Text>(find.text('ВАЖНОЕ')).style!.fontSize!;
    expect(largeDate, greaterThan(normalDate));
    expect(largeImportant, greaterThan(normalImportant));
    expect(find.byType(NoteCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
