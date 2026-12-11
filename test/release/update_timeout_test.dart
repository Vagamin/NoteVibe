import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notevibe/update/update_service.dart';

void main() {
  test('timeout aborts the HTTP response, not just the waiting caller', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final disconnected = Completer<void>();
    var requests = 0;
    server.listen((socket) {
      requests++;
      addTearDown(socket.destroy);
      var responded = false;
      socket.listen((_) {
        if (responded) return;
        responded = true;
        socket.write('HTTP/1.1 200 OK\r\nContent-Length: 100\r\nContent-Type: application/json\r\n\r\n{');
      }, onDone: () {
        if (!disconnected.isCompleted) disconnected.complete();
      });
    });
    await expectLater(UpdateService.fetchLatest(
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/latest'),
      budget: const Duration(seconds: 1),
    ), throwsA(isA<UpdateException>()));
    await disconnected.future.timeout(const Duration(seconds: 3));
    expect(requests, 1);
  });

  test('fetch and compare before and after installing the same release', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write(jsonEncode({'tag_name': 'v1.7.9+2107', 'assets': []}));
      await request.response.close();
    });
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/latest');
    final before = await UpdateService.fetchLatest(endpoint: endpoint);
    expect(UpdateService.isNewer(before.version, '1.7.8+2106'), isTrue);
    final installed = before.version;
    final after = await UpdateService.fetchLatest(endpoint: endpoint);
    expect(UpdateService.isNewer(after.version, installed), isFalse);
  });
}
