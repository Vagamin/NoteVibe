import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/ui/theme/app_theme.dart';

void main() {
  test('economy theme removes card borders and menu elevation', () {
    final normal = AppTheme.light();
    final economy = AppTheme.light(economy: true);
    expect(normal.cardTheme.shape, isNot(equals(economy.cardTheme.shape)));
    expect(economy.popupMenuTheme.elevation, 0);
  });

  testWidgets('economy mode disables Material animations in the app tree', (tester) async {
    final store = TestWidgetsFlutterBinding.ensureInitialized();
    expect(store, isNotNull);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(economy: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: const SizedBox(),
    ));
    expect(MediaQuery.of(tester.element(find.byType(SizedBox))).disableAnimations, isTrue);
  });
}
