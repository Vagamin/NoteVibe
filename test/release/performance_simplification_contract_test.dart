import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('economy mode removes interaction effects and isolates cards', () {
    final theme = File('lib/ui/theme/app_theme.dart').readAsStringSync();
    final list = File('lib/ui/notes_list/notes_list.dart').readAsStringSync();
    expect(theme, contains('NoSplash.splashFactory'));
    expect(theme, contains('splashFactory: economy ? NoSplash.splashFactory'));
    expect(list, contains('RepaintBoundary(child: itemBuilder'));
    expect(list, contains('key: ValueKey(n.id)'));
    expect(list, contains('overlayColor: economy'));
  });
}
