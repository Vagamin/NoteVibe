import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:notevibe/data/attachment_storage.dart';
import 'package:notevibe/data/note_store.dart';

/// Builds a demo data folder for README screenshots. Never touches real data.
/// Run: flutter test tools/demo/make_demo_test.dart --no-pub
const demoDir = 'D:/VibeCoding/NoteVibe/demo-data';

void main() {
  test('build demo data', () async {
    final dir = Directory(demoDir);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);

    final store = NoteStore.open(p.join(demoDir, 'notevibe.db'), deviceId: 'demo-pc');
    final files = AttachmentStorage(dir);

    void note(String title, String body, {bool important = false}) {
      final n = store.createNote(title: title, content: body, plainText: body);
      if (important) store.setImportant(n.id, true);
    }

    note('Список покупок', 'Молоко\nХлеб\nЯблоки\nСыр\nКофе');
    note('Идеи для проекта', 'Добавить тёмную тему\nСинхронизация по Wi-Fi\nЭкспорт в Markdown', important: true);
    note('Встреча в понедельник', 'Обсудить план на неделю\nПроверить отчёт за октябрь');
    note('Рецепт пирога', 'Мука 300 г\nЯйца 3 шт\nСахар 150 г\nВыпекать 40 минут при 180°');
    note('Книги на осень', 'Дюна\nМастер и Маргарита\nКраткая история времени', important: true);
    note('Путешествие в Казань', 'Билеты на поезд\nГостиница рядом с Кремлём\nКафе «Старый двор»');

    final target = store.listNotes().firstWhere((n) => n.title == 'Список покупок');
    final bytes = File('windows/runner/resources/app_icon.ico').readAsBytesSync();
    final hash = await files.save(bytes);
    store.addAttachment(
      noteId: target.id,
      name: 'список.txt',
      mime: 'text/plain',
      size: bytes.length,
      sha256: hash,
    );
    expect(store.listNotes().length, 6);
    store.dispose();
  });
}
