import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/ui/providers.dart';

void main() {
  test('legacy automatic setting maps to smooth mode', () {
    final store = NoteStore.inMemory(deviceId: 'A');
    addTearDown(store.dispose);
    store.setSetting('performance_mode', 'auto');
    final container = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    addTearDown(container.dispose);
    expect(container.read(performanceModeProvider), PerformanceMode.smooth);
  });
}
