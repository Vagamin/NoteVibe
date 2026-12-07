import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('economy mode changes rendering only, never note data', () {
    final providers = File('lib/ui/providers.dart').readAsStringSync();
    final pager = File('lib/ui/notes_list/folder_picker.dart').readAsStringSync();
    final voice = File('lib/ui/voice/voice_player.dart').readAsStringSync();
    expect(providers, contains("performance_mode"));
    expect(providers, contains('enum PerformanceMode { smooth, economy }'));
    expect(providers, isNot(contains('enum PerformanceMode { auto')));
    expect(pager, contains('allowImplicitScrolling: !economy'));
    expect(pager, contains('const PageScrollPhysics()'));
    expect(voice, contains("PerformanceMode.economy"));
    expect(providers, isNot(contains('deleteNote')));
    expect(providers, isNot(contains('updateNote')));
  });
}
