import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notevibe/ui/editor/web_link_menu.dart';
import 'package:notevibe/ui/notes_list/folder_transition.dart';
import 'package:notevibe/ui/providers.dart';

import 'app_test.dart' show makeServices, pumpApp;

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  testWidgets('Windows folder transition animates only the live list and respects economy', (tester) async {
    final services = (await tester.runAsync(makeServices))!;
    services.store.setSetting('updates_auto', 'false');
    final folder = services.store.createFolder('Тестовая папка');
    services.store.createNote(title: 'В папке', folderId: folder.id);
    services.store.createNote(title: 'Вне папки');
    await pumpApp(tester, services);
    final transition = find.byType(FolderTransition);
    final container = ProviderScope.containerOf(tester.element(transition));
    final fade = find.descendant(of: transition, matching: find.byType(FadeTransition)).first;
    container.read(folderSelectionProvider.notifier).select(folder.id);
    await tester.pump();
    expect(tester.widget<FadeTransition>(fade).opacity.value, lessThan(1));
    expect(find.text('Вне папки'), findsNothing);
    await tester.tap(find.text('В папке'));
    await tester.pumpAndSettle();
    expect(find.byType(QuillEditor), findsOneWidget);
    expect(tester.widget<FadeTransition>(fade).opacity.value, 1);
    container.read(performanceModeProvider.notifier).set(PerformanceMode.economy);
    await tester.pumpAndSettle();
    container.read(folderSelectionProvider.notifier).select(null);
    await tester.pump();
    expect(tester.widget<FadeTransition>(fade).opacity.value, 1);
    container.read(performanceModeProvider.notifier).set(PerformanceMode.smooth);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    container.read(folderSelectionProvider.notifier).select(folder.id);
    await tester.pump();
    expect(tester.widget<FadeTransition>(fade).opacity.value, 1);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('right-click on a formatted Windows link offers to open the exact URL', (tester) async {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final opened = <String>[];
    messenger.setMockMethodCallHandler(launcher, (call) async {
      expect(call.method, 'launch');
      opened.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
    final services = (await tester.runAsync(makeServices))!;
    services.store.setSetting('updates_auto', 'false');
    services.store.createNote(title: 'Заметка со ссылкой', content: jsonEncode([
      {'insert': 'Example link', 'attributes': {'link': 'https://example.com/test?a=1'}},
      {'insert': '\nОбычный текст\n'},
    ]));
    await pumpApp(tester, services);
    await tester.tap(find.text('Заметка со ссылкой'));
    await tester.pumpAndSettle();
    final raw = tester.state<QuillRawEditorState>(find.byType(QuillRawEditor));
    Offset point(int i) => raw.renderEditor.localToGlobal(
      raw.renderEditor.getLocalRectForCaret(TextPosition(offset: i)).center);
    await tester.tapAt(point(17), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('Перейти по ссылке'), findsNothing);
    ContextMenuController.removeAny();
    await tester.pumpAndSettle();
    await tester.tapAt(point(3), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('Перейти по ссылке'), findsOneWidget);
    expect(opened, isEmpty);
    await tester.tap(find.text('Перейти по ссылке'));
    await tester.pumpAndSettle();
    expect(opened, ['https://example.com/test?a=1']);
    expect(find.text('Перейти по ссылке'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  test('web action rejects non-web links and accepts an explicitly selected URL', () {
    final controller = QuillController(
      document: Document.fromJson([
        {'insert': 'Local', 'attributes': {'link': 'file:///C:/Windows'}},
        {'insert': '\nhttps://example.com\n'},
      ]),
      selection: const TextSelection.collapsed(offset: 0),
    );
    addTearDown(controller.dispose);
    expect(editorWebLink(controller, clickedOffset: 2), isNull);
    controller.updateSelection(const TextSelection(baseOffset: 6, extentOffset: 25), ChangeSource.local);
    expect(editorWebLink(controller, clickedOffset: 13), Uri.parse('https://example.com'));
    expect(editorWebLink(controller, clickedOffset: 5), isNull);
  });
}
