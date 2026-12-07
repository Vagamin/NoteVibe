import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notevibe/main.dart';
import 'package:notevibe/ui/providers.dart';

/// Explicit local phone preview only. Never use this entrypoint for releases.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ru');
  final services = await AppServices.init(args);
  const marker = 'phone_code_preview_20261108';
  if (services.store.getSetting(marker) != 'true') {
    final code = StringBuffer('def build_report():\n    rows = []\n');
    for (var i = 0; i < 600; i++) {
      code.writeln('    rows.append({"step": $i, "message": "Проверка строки $i"})');
    }
    code.write('    return rows\n\nprint(build_report())\n');
    final ops = [
      {'insert': 'Тестовая заметка. Проверьте открытие после полного закрытия приложения, сворачивание кода и кнопки перехода.\n'},
      {'insert': code.toString(), 'attributes': {'code-block': true}},
      {'insert': 'Обычный текст между независимыми блоками.\n'},
      {'insert': 'SELECT id, title\nFROM notes\nWHERE deleted = 0;\n', 'attributes': {'code-block': true}},
      {'insert': 'Конец тестовой заметки.\n'},
    ];
    services.store.createNote(title: 'Тест: длинный код и навигация',
      content: jsonEncode(ops), plainText: ops.map((op) => op['insert']).join());
    services.store.setSetting(marker, 'true');
    await services.flush();
  }
  runApp(ProviderScope(overrides: [servicesProvider.overrideWithValue(services)], child: const NoteVibeApp()));
}
