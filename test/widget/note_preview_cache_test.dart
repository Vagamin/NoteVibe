import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/domain/note.dart';
import 'package:notevibe/ui/notes_list/notes_list.dart';
import 'package:notevibe/ui/providers.dart';
import 'package:notevibe/ui/widgets/note_list_marker.dart';

void main() {
  testWidgets('Android checklist preview uses editor indentation', (tester) async {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    final note = store.createNote(title: 'List', content: jsonEncode([
      {'insert': 'Task'}, {'insert': '\n', 'attributes': {'list': 'unchecked'}},
    ]));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(body: NoteCard(note: note, onTap: () {})),
    ));
    final marker = find.byType(NoteListMarker);
    expect(tester.getSize(marker).width, 24);
    expect(tester.getTopLeft(find.text('Task', findRichText: true)).dx,
        tester.getTopRight(marker).dx);
    final checkbox = find.descendant(of: marker, matching: find.byType(DecoratedBox));
    expect(tester.getTopRight(marker).dx - tester.getTopRight(checkbox).dx, closeTo(7, 0.01));
  });
  testWidgets('Android cards share one body size across list and plain lines', (tester) async {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    final checklist = store.createNote(title: 'List', content: jsonEncode([
      for (final kind in ['unchecked', 'checked', 'bullet', 'ordered']) ...[
        {'insert': kind}, {'insert': '\n', 'attributes': {'list': kind}},
      ],
    ]));
    final plain = store.createNote(title: 'Plain', content: jsonEncode([
      {'insert': 'paragraph\n'},
    ]));
    const fontScale = 1.25;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(body: ListView(children: [
        for (final note in [checklist, plain])
          NoteCard(note: note, onTap: () {}, previewLines: PreviewLines.full, fontScale: fontScale),
      ])),
    ));
    for (final label in ['unchecked', 'checked', 'bullet', 'ordered', 'paragraph']) {
      final text = tester.widget<Text>(find.byWidgetPredicate(
        (widget) => widget is Text && widget.textSpan?.toPlainText() == label,
      ));
      expect(text.textSpan!.style!.fontSize, 14 * fontScale, reason: label);
      expect(text.textSpan!.style!.height, 1.35, reason: label);
    }
  });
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
