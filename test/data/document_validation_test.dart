import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/domain/note.dart';

void main() {
  test('accepts documents without rewriting whitespace, attributes or embeds', () {
    final content = jsonEncode([
      {'insert': '\t  код\n', 'attributes': {'code-block': true, 'future-format': 'value'}},
      {'insert': {'future-embed': {'text': '  original\n'}}},
      {'insert': '\n'},
    ]);
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    final wire = store.createNote(content: content).toWire();
    expect(Note.fromWire(wire).content, content);
    expect(() => validateDocumentDelta('[]'), returnsNormally);
  });

  for (final content in ['{}', 'null', '[1]', '[{}]', '[{"retain":1}]',
    '[{"insert":"text","delete":1}]', '[{"insert":42}]',
    '[{"insert":{}}]', '[{"insert":{"a":1,"b":2}}]',
    '[{"insert":"text","attributes":[]}]']) {
    test('rejects invalid document $content', () {
      expect(() => validateDocumentDelta(content), throwsFormatException);
    });
  }
}
