import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/ui/attachments/attachment_service.dart';

import 'app_test.dart' show makeServices;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('notevibe/update');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('gallery batch saves both photos, skips errors and cleans up temporary copies', () async {
    final services = await makeServices();
    final svc = AttachmentService(services.store, services.attachments, services.sync);
    final note = services.store.createNote(title: 'Фото');
    final first = await File('${services.attachments.root.path}/first.tmp').writeAsBytes([1, 2]);
    final second = await File('${services.attachments.root.path}/second.tmp').writeAsBytes([3, 4]);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickPhotos');
      return [
        {'name': 'first.jpg', 'mime': 'image/jpeg', 'path': first.path},
        {'name': 'invalid.jpg', 'error': 'Не удалось прочитать фото'},
        {'name': 'second.png', 'mime': 'image/png', 'path': second.path},
      ];
    });

    final result = await svc.pickPhotos(note.id);

    expect(result.added, 2);
    expect(result.failed.single, startsWith('invalid.jpg:'));
    final attachments = services.store.attachmentsFor(note.id);
    expect(attachments.map((a) => a.name), unorderedEquals(['first.jpg', 'second.png']));
    expect(attachments.every((a) => services.attachments.has(a.sha256)), isTrue);
    expect(await first.exists(), isFalse);
    expect(await second.exists(), isFalse);

    messenger.setMockMethodCallHandler(channel, (_) async => []);
    final cancelled = await svc.pickPhotos(note.id);
    expect(cancelled.added, 0);
    expect(cancelled.failed, isEmpty);
    expect(services.store.attachmentsFor(note.id), hasLength(2));
  });
}
