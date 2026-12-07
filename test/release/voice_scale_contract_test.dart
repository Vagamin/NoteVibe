import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all voice player entry points receive the note scale where applicable', () {
    final cards = File('lib/ui/notes_list/notes_list.dart').readAsStringSync();
    final attachments = File('lib/ui/attachments/attachments_panel.dart').readAsStringSync();
    final panel = File('lib/ui/voice/voice_panel.dart').readAsStringSync();
    final player = File('lib/ui/voice/voice_player.dart').readAsStringSync();
    expect(cards, contains('fontScale: fontScale'));
    expect(attachments, contains('fontScale: ref.watch(noteFontSizeProvider).scale'));
    expect(panel, contains('fontScale: ref.watch(noteFontSizeProvider).scale'));
    expect(player, contains('math.max(44.0'));
  });
}
