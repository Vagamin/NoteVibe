import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/domain/note.dart';
import 'package:notevibe/ui/notes_list/notes_list.dart';
import 'package:notevibe/ui/providers.dart';

void main() {
  testWidgets('ordered preview numbering survives mixed lists and title removal', (tester) async {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    final note = store.createNote(content: jsonEncode([
      {'insert': 'Заголовок\n'},
      {'insert': 'Первый'}, {'insert': '\n', 'attributes': {'list': 'ordered'}},
      {'insert': 'Обычный\n'},
      {'insert': 'Маркер'}, {'insert': '\n', 'attributes': {'list': 'bullet'}},
      {'insert': 'Второй'}, {'insert': '\n', 'attributes': {'list': 'ordered'}},
      {'insert': 'Третий'}, {'insert': '\n', 'attributes': {'list': 'ordered'}},
    ]));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: NoteCard(note: note, onTap: () {}, previewLines: PreviewLines.full)))));
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('2.'), findsOneWidget);
    expect(find.text('3.'), findsOneWidget);
    expect(find.text('null.'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('preview refreshes for same-date edits and fallback text', (tester) async {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    final note = store.createNote(title: 'Заголовок', content: jsonEncode([{'insert': 'Первый текст\n'}]));
    Future<void> show(Note value, {bool selected = false}) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: NoteCard(
        note: value, onTap: () {}, selected: selected,
      ))));
      await tester.pumpAndSettle();
    }

    await show(note);
    expect(find.text('Первый текст', findRichText: true), findsOneWidget);
    await show(note, selected: true);
    expect(find.text('Первый текст', findRichText: true), findsOneWidget);
    final edited = note.copyWith(content: jsonEncode([{'insert': 'Новый текст\n'}]));
    expect(edited.updatedAt, note.updatedAt);
    await show(edited);
    expect(find.text('Новый текст', findRichText: true), findsOneWidget);
    expect(find.text('Первый текст', findRichText: true), findsNothing);
    await show(edited.copyWith(content: 'invalid', plainText: 'Резервный текст'));
    expect(find.text('Резервный текст', findRichText: true), findsOneWidget);
    await show(edited.copyWith(content: 'invalid', plainText: 'Обновлённый резервный текст'));
    expect(find.text('Обновлённый резервный текст', findRichText: true), findsOneWidget);
  });
}
