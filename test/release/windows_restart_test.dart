import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/update/windows_restart.dart';

void main() {
  test('Windows restart saves, prepares and releases services before launch', () async {
    final calls = <String>[];
    await restartWindowsSafely(
      flush: () async { calls.add('flush'); },
      prepare: () async { calls.add('prepare'); return 'NoteVibe.exe'; },
      close: () async { calls.add('close'); },
      launch: (path) async { calls.add('launch:$path'); },
    );
    expect(calls, ['flush', 'prepare', 'close', 'launch:NoteVibe.exe']);
  });
  for (final failure in ['flush', 'prepare', 'close']) {
    test('failed $failure prevents launching another instance', () async {
      var launched = false;
      Future<void> step(String name) async { if (failure == name) throw StateError(name); }
      await expectLater(restartWindowsSafely(
        flush: () => step('flush'),
        prepare: () async { await step('prepare'); return 'NoteVibe.exe'; },
        close: () => step('close'),
        launch: (_) async { launched = true; },
      ), throwsStateError);
      expect(launched, isFalse);
    });
  }
}
