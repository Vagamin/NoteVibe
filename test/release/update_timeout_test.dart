import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('automatic update checks have one bounded retry budget', () {
    final source = File('lib/update/update_service.dart').readAsStringSync();
    expect(source, contains("add(const Duration(seconds: 20))"));
    expect(source, contains('.timeout(remaining)'));
    expect(source, contains('Проверка обновлений превысила допустимое время.'));
  });
}
