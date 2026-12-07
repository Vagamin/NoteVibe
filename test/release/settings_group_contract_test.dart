import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('appearance and performance settings share one compact card', () {
    final source = File('lib/ui/settings/settings_screen.dart').readAsStringSync();
    final start = source.indexOf("title: const Text('Оформление')");
    final end = source.indexOf("Text('Список заметок'", start);
    final group = source.substring(source.lastIndexOf('Card(', start), end);
    expect(group, contains("title: const Text('Производительность')"));
    expect(group, contains('Divider(height: 1'));
    expect(group.substring(0, group.indexOf('])),')), isNot(contains('SizedBox(height: 24')));
  });
}
