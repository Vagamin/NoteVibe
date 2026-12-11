import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/ui/theme/app_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notevibe/main.dart';
import 'package:notevibe/ui/providers.dart';
import 'app_test.dart' show makeServices;

void main() {
  test('economy theme removes card borders and menu elevation', () {
    final normal = AppTheme.light();
    final economy = AppTheme.light(economy: true);
    expect(normal.cardTheme.shape, isNot(equals(economy.cardTheme.shape)));
    expect(economy.popupMenuTheme.elevation, 0);
    expect(economy.focusColor.a, greaterThan(0));
  });

  for (final systemReduced in [false, true]) {
    testWidgets('real app respects system reduced motion $systemReduced and manual mode', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: systemReduced);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      late AppServices services;
      await tester.runAsync(() async => services = await makeServices());
      await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(services)], child: const NoteVibeApp()));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(Scaffold).first);
      expect(MediaQuery.of(context).disableAnimations, systemReduced);
      final container = ProviderScope.containerOf(context);
      container.read(performanceModeProvider.notifier).set(PerformanceMode.economy);
      await tester.pumpAndSettle();
      expect(MediaQuery.of(context).disableAnimations, isTrue);
      container.read(performanceModeProvider.notifier).set(PerformanceMode.smooth);
      await tester.pumpAndSettle();
      expect(MediaQuery.of(context).disableAnimations, systemReduced);
    });
  }
}
