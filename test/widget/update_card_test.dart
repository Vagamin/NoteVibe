import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/ui/providers.dart';
import 'package:notevibe/ui/settings/update_card.dart';
import 'package:notevibe/update/update_service.dart';

class _UpdateServices implements AppServices {
  _UpdateServices(this.calls);
  final List<String> calls;

  @override
  Future<void> flush() async => calls.add('flush');

  @override
  Future<void> close({bool releaseLock = true}) async {
    expect(releaseLock, isTrue);
    calls.add('close');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const release = Release(version: '99.0.0', notes: 'Что нового', pageUrl: 'https://example.com', assets: [
    ReleaseAsset(name: 'NoteVibe.exe', url: 'https://example.com/app', size: 10),
  ]);
  testWidgets('known release shows install step without another manual check', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: UpdateCard(initialRelease: release))));
    await tester.pumpAndSettle();
    expect(find.text('Доступна версия 99.0.0'), findsOneWidget);
    expect(find.text('Установить'), findsOneWidget);
    expect(find.text('Проверить обновления'), findsNothing);
  }, skip: !Platform.isWindows);

  for (final scenario in ['confirm', 'defer', 'launch failure']) {
    testWidgets('Windows update from Install: $scenario', (tester) async {
      final calls = <String>[];
      const launcher = 'fixture/NoteVibe.exe';
      final file = File('fixture/download.exe');
      final actions = WindowsUpdateActions(
        fetchLatest: () async { calls.add('fetch'); return release; },
        launcherPath: () => launcher,
        download: (asset, progress, status) async {
          expect(asset, same(release.assets.single));
          calls.add('download');
          progress(1);
          return file;
        },
        prepare: (download, path) async {
          expect(download, same(file));
          expect(path, launcher);
          calls.add('prepare');
          return launcher;
        },
        launch: (path) async {
          expect(path, launcher);
          calls.add('launch');
          if (scenario == 'launch failure') throw StateError('fixture launch error');
        },
        exitApp: (code) => calls.add('exit:$code'),
      );
      await tester.pumpWidget(ProviderScope(
        overrides: [servicesProvider.overrideWithValue(_UpdateServices(calls))],
        child: MaterialApp(home: Scaffold(body: UpdateCard(initialRelease: release, windowsActions: actions))),
      ));
      await tester.tap(find.text('Установить'));
      await tester.pumpAndSettle();
      expect(find.text('Обновление загружено'), findsOneWidget);
      expect(calls, ['fetch', 'download']);

      if (scenario == 'defer') {
        await tester.tap(find.text('Позже'));
        await tester.pumpAndSettle();
        expect(calls, ['fetch', 'download']);
        expect(find.text('Установить'), findsOneWidget);
        return;
      }
      await tester.tap(find.text('Перезапустить'));
      await tester.pumpAndSettle();
      const handoff = ['fetch', 'download', 'flush', 'prepare', 'close', 'launch'];
      if (scenario == 'launch failure') {
        expect(calls, handoff);
        expect(find.text('Запустите NoteVibe вручную'), findsOneWidget);
        expect(find.textContaining(launcher), findsOneWidget);
        expect(find.text('Установить'), findsNothing);
        await tester.tap(find.text('Закрыть'));
        await tester.pumpAndSettle();
      }
      expect(calls, [...handoff, 'exit:0']);
    }, skip: !Platform.isWindows);
  }
}
