// Standalone smoke target. Do not package as a release.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/data/vault/vault_database.dart';
import 'package:notevibe/data/vault/vault_key.dart';
import 'package:notevibe/data/vault/vault_session.dart';
import 'package:notevibe/data/vault/vault_snapshots.dart';
import 'package:notevibe/main.dart' show NoteVibeApp;
import 'package:notevibe/sync/crypto/keys.dart';
import 'package:notevibe/sync/sync_service.dart';
import 'package:notevibe/ui/providers.dart';
import 'package:notevibe/ui/settings/update_card.dart';
import 'package:notevibe/update/update_service.dart';
import 'package:path/path.dart' as p;

const _device = 'windows-update-smoke';
const _password = 'Synthetic fixture only';
const _edited = 'Pending edit survived the update';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final executable = File(Platform.resolvedExecutable);
  final root = executable.parent;
  // Accept neither a user data path nor a launcher path from the command line.
  if (!Platform.isWindows || !await File(p.join(root.path, '.nv-update-smoke')).exists()) {
    throw StateError('Requires a dedicated smoke-test directory');
  }
  final path = p.join(root.path, 'synthetic-vault');
  final withCleanup = await File(p.join(root.path, '.expect-cleanup')).exists();
  final closeOnly = await File(p.join(root.path, '.close-only')).exists();
  final seedGenerations = withCleanup ? 3 : 2;
  if (p.basename(executable.path).toLowerCase() == 'notevibe.exe') {
    final vault = await VaultSession.unlock(Directory(path), _password, deviceId: _device);
    try {
      final notes = vault.notes.store.listNotes();
      if (notes.length != 2000 || notes.where((note) => note.title == _edited).length != 1) {
        throw StateError('Pending edit or fixture notes were not saved');
      }
      final generations = await vault.notes.snapshots.generations();
      final expected = withCleanup ? '2,3,4' : '1,2,3';
      if (generations.join(',') != expected) throw StateError('Unexpected snapshot history: $generations');
    } finally {
      await vault.close();
    }
    runApp(const MaterialApp(home: Scaffold(body: Center(child: Text(_edited)))));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      File(p.join(root.path, 'reopened.pid')).writeAsStringSync('$pid', flush: true);
    });
    return;
  }
  if (p.basename(executable.path) != 'smoke-source.exe') throw StateError('Unexpected source executable');
  final dir = await Directory(path).create();
  final database = VaultDatabase.create();
  final seedStore = NoteStore.fromVaultDatabase(database.database, deviceId: _device);
  final note = seedStore.createNote(title: 'Before update');
  seedStore.setSetting('updates_auto', 'false');
  for (var i = 1; i < 2000; i++) {
    final text = '  Synthetic note $i\twith tabs\nand line breaks.\n';
    seedStore.createNote(title: 'Synthetic $i', plainText: text);
  }
  final key = await VaultKey.create();
  await File(p.join(path, 'key.json')).writeAsString(await VaultKey.wrap(key, _password));
  final snapshots = VaultSnapshots(Directory(p.join(path, 'snapshots')), key);
  for (var i = 0; i < seedGenerations; i++) {
    seedStore.setSetting('synthetic_revision', '$i');
    await snapshots.save(database);
  }
  seedStore.dispose();
  database.dispose();
  final vault = await VaultSession.unlock(dir, _password, deviceId: _device);
  final identity = await DeviceIdentity.fromSeed(_device, 'Smoke', List.filled(32, 17));
  final sync = SyncService(store: vault.notes.store, identity: identity,
    peerKeys: PeerKeys(MemoryKeyStore()), enableDiscovery: false);
  final services = AppServices(vault.notes.store, sync, vault.attachments, vault: vault);
  final flushTimer = Stopwatch();
  services.pendingEditors.add(() {
    if (closeOnly && !File(p.join(root.path, 'request-close')).existsSync()) return;
    if (!flushTimer.isRunning) flushTimer.start();
    final current = services.store.getNote(note.id);
    if (current?.title != _edited) services.store.updateNote(note.id, title: _edited);
  });
  if (closeOnly) {
    await initializeDateFormatting('ru');
    runApp(ProviderScope(overrides: [servicesProvider.overrideWithValue(services)],
      child: const NoteVibeApp()));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      File(p.join(root.path, 'ready.pid')).writeAsStringSync('$pid', flush: true);
    });
    return;
  }
  final launcher = File(p.join(root.path, 'NoteVibe.exe'));
  if (await launcher.exists()) throw StateError('Expected a fresh smoke-test directory');
  await launcher.writeAsString('old test launcher');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final length = await executable.length();
  final digest = await sha256.bind(executable.openRead()).first;
  server.listen((request) async {
    if (request.method == 'GET' && request.uri.path == '/NoteVibe.exe') {
      request.response.contentLength = length;
      await request.response.addStream(executable.openRead());
    } else {
      request.response.statusCode = HttpStatus.notFound;
    }
    await request.response.close();
  });
  final release = Release(version: '99.0.0', notes: 'Windows update smoke test',
    pageUrl: 'http://127.0.0.1:${server.port}/', assets: [
      ReleaseAsset(name: 'NoteVibe.exe', url: 'http://127.0.0.1:${server.port}/NoteVibe.exe',
        size: length, digest: 'sha256:$digest'),
    ]);
  runApp(ProviderScope(overrides: [servicesProvider.overrideWithValue(services)],
    child: MaterialApp(home: Scaffold(body: UpdateCard(initialRelease: release,
      windowsActions: WindowsUpdateActions(
        fetchLatest: () async => release,
        launcherPath: () => launcher.path,
        download: (asset, progress, status) => UpdateService.download(asset,
          Directory(p.join(root.path, 'downloads')), progress, onStatus: status),
        prepare: (file, path) async {
          flushTimer.stop();
          if (vault.notes.hasUnsavedChanges || flushTimer.elapsedMicroseconds == 0) {
            throw StateError('Snapshot flush was not completed before replacement');
          }
          await File(p.join(root.path, 'flush-us.txt')).writeAsString('${flushTimer.elapsedMicroseconds}');
          return UpdateService.replaceWindowsLauncher(file, path);
        },
      ),
    )))));
  // Drive the real onPressed handlers, without injecting input into the desktop.
  final binding = WidgetsBinding.instance;
  final semantics = binding.ensureSemantics();
  try {
    await _tap('Установить');
    await _tap('Перезапустить');
  } finally {
    semantics.dispose();
  }
}

Future<void> _tap(String label) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < const Duration(seconds: 20)) {
    final owner = WidgetsBinding.instance.renderViews.firstOrNull?.owner?.semanticsOwner;
    final root = owner?.rootSemanticsNode;
    int? target;
    bool find(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (data.label == label && data.hasAction(SemanticsAction.tap)) {
        target = node.id;
        return false;
      }
      node.visitChildren(find);
      return target == null;
    }
    if (root != null) find(root);
    if (target case final id?) {
      owner!.performAction(id, SemanticsAction.tap);
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Smoke button not found: $label');
}
