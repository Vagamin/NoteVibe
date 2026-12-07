import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:path/path.dart' as p;

void main() {
  test('create isolated mixed code demo', () {
    final path = Platform.environment['NOTEVIBE_CODE_DEMO_DIR'];
    if (path == null) throw StateError('Set NOTEVIBE_CODE_DEMO_DIR to a new demo folder');
    final dir = Directory(path);
    if (dir.existsSync()) throw StateError('Demo folder already exists');
    dir.createSync(recursive: true);
    final store = NoteStore.open(p.join(path, 'notevibe.db'), deviceId: 'code-demo-pc');
    try {
      store.setSetting('updates_auto', 'false');
      final ops = <Map<String, dynamic>>[];
      void text(String value) => ops.add({'insert': '$value\n'});
      void code(String value) {
        for (final line in value.split('\n')) {
          if (line.isNotEmpty) ops.add({'insert': line});
          ops.add({'insert': '\n', 'attributes': {'code-block': true}});
        }
      }
      text('Это тестовая заметка. Слева от языка нажмите стрелку, чтобы свернуть код. Меню справа позволяет редактировать, копировать или удалить только этот блок.');
      code('def greet(name):\n    print(f"Привет, {name}!")\n\ngreet("NoteVibe")');
      text('Обычный текст между блоками. Его можно свободно редактировать.');
      code('fn main() {\n    let mut count = 0;\n    count += 1;\n    println!("Счётчик: {}", count);\n}');
      text('');
      code('const message = "Независимый блок";\nconsole.log(message);');
      text('Продолжение заметки после кода. Здесь можно написать текст и вставить новый блок кнопкой <> в панели форматирования.');
      store.createNote(title: 'Демо: текст и несколько блоков кода',
        content: jsonEncode(ops), plainText: ops.map((op) => op['insert']).join());
      store.createNote(title: 'Пустая заметка для экспериментов');
      final longCode = StringBuffer('import json\n\ndef build_report(items):\n    report = []\n');
      for (var i = 1; i <= 100; i++) {
        longCode.writeln('    # Шаг $i: проверка прокрутки и сохранения отступов');
        longCode.writeln('    value_$i = {"step": $i, "message": "Тестовая строка $i"}');
        longCode.writeln('    report.append(value_$i)');
        if (i % 10 == 0) longCode.writeln();
      }
      longCode.write('    return report\n\nprint(json.dumps(build_report([]), ensure_ascii=False, indent=4))');
      ops.clear();
      text('Прокручивайте колёсиком длинный блок: ползунок должен двигаться без скачков. Сверните блок стрелкой и проверьте размер подсветки при наведении.');
      code(longCode.toString());
      text('Конец длинного блока. Ниже — ещё один независимый блок.');
      code('SELECT id, title\nFROM notes\nWHERE deleted = 0\nORDER BY updated_at DESC;');
      text('Конец заметки. Кнопка «В начало заметки» возвращает к заголовку.');
      store.createNote(title: 'Проверка прокрутки: длинный Python и SQL',
        content: jsonEncode(ops), plainText: ops.map((op) => op['insert']).join());
    } finally {
      store.dispose();
    }
  });
}
