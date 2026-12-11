import 'dart:convert';
import 'dart:io';

import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/data/vault/vault_database.dart';
import 'package:notevibe/data/vault/vault_key.dart';
import 'package:notevibe/data/vault/vault_lock.dart';
import 'package:notevibe/data/vault/vault_note_store.dart';
import 'package:notevibe/data/vault/vault_snapshots.dart';

/// Synthetic data only. Never accepts a user database or attachment directory.
/// Run: dart run tools/benchmark_storage.dart [notes=500] [rounds=5]
Future<void> main(List<String> args) async {
  final count = args.isEmpty ? 500 : int.parse(args[0]);
  final rounds = args.length < 2 ? 5 : int.parse(args[1]);
  if (args.length > 2 || count < 1 || count > 10000 || rounds < 1 || rounds > 30) {
    throw ArgumentError('Usage: dart run tools/benchmark_storage.dart [1..10000 notes] [1..30 rounds]');
  }
  final results = <Map<String, Object>>[];
  for (final bulk in [false, true]) {
    final timings = <int>[];
    var notifications = 0;
    // One warm-up round is excluded from timings.
    for (var round = -1; round < rounds; round++) {
      final store = NoteStore.inMemory(deviceId: 'benchmark');
      try {
        final notes = List.generate(count, (i) => store.createNote(title: 'Synthetic $i',
          content: jsonEncode([{'insert': '  Text\t$i\n\n'}]), plainText: '  Text\t$i\n\n'));
        var events = 0;
        final subscription = store.persistenceChanges.listen((_) => events++);
        try {
          final before = store.logSeq;
          final watch = Stopwatch()..start();
          if (bulk) {
            store.setImportantBatch(notes.map((n) => n.id), true);
          } else {
            for (final note in notes) { store.setImportant(note.id, true); }
          }
          watch.stop();
          if (store.logSeq - before != count || events != (bulk ? 1 : count)) {
            throw StateError('Incorrect change count');
          }
          for (final note in notes) {
            final saved = store.getNote(note.id)!;
            if (!saved.important || saved.content != note.content || saved.version['benchmark'] != 2) {
              throw StateError('Data verification failed');
            }
          }
          if (round >= 0) { timings.add(watch.elapsedMicroseconds); notifications = events; }
        } finally { await subscription.cancel(); }
      } finally { store.dispose(); }
    }
    timings.sort();
    results.add({'scenario': bulk ? 'bulk_importance' : 'individual_importance',
      'notes': count, 'rounds': rounds, 'median_us': timings[timings.length ~/ 2],
      'min_us': timings.first, 'max_us': timings.last, 'persistence_events': notifications});
  }

  final directory = await Directory.systemTemp.createTemp('notevibe-synthetic-benchmark-');
  VaultNoteStore? vault;
  try {
    final snapshots = VaultSnapshots(directory, await VaultKey.create());
    vault = VaultNoteStore(VaultDatabase.create(), snapshots, deviceId: 'benchmark');
    await vault.flush();
    final before = (await snapshots.generations()).length;
    final watch = Stopwatch()..start();
    for (var i = 0; i < count; i++) { vault.store.setSetting('synthetic_$i', '  value\t$i\n'); }
    await vault.flush();
    watch.stop();
    final generations = await snapshots.generations();
    if (generations.length - before != 1) throw StateError('Burst created redundant snapshots');
    var bytes = 0;
    await for (final entity in directory.list()) {
      if (entity is File) bytes += await entity.length();
    }
    await vault.close();
    vault = null;
    // A raw restore avoids creating an extra generation just for verification.
    final database = await snapshots.restoreLatest();
    final restored = NoteStore.fromVaultDatabase(database.database, deviceId: 'verification');
    try {
      for (var i = 0; i < count; i++) {
        if (restored.getSetting('synthetic_$i') != '  value\t$i\n') throw StateError('Restore mismatch');
      }
    } finally { restored.dispose(); database.dispose(); }
    results.add({'scenario': 'encrypted_settings_burst', 'settings': count,
      'elapsed_us': watch.elapsedMicroseconds, 'new_snapshots': generations.length - before,
      'total_snapshot_bytes': bytes, 'restore_verified': true});
  } finally {
    // Never remove synthetic files if closing fails: preserve them for diagnosis.
    await vault?.close();
    await directory.delete(recursive: true);
  }
  for (final retainRecent in [false, true]) {
    results.add(await _benchmarkRetention(count, retainRecent: retainRecent));
  }
  stdout.writeln(const JsonEncoder.withIndent('  ').convert({
    'platform': Platform.operatingSystem, 'dart': Platform.version,
    'warning': 'Host storage microbenchmark, not UI frame timings or Android FPS.',
    'results': results,
  }));
}

Future<Map<String, Object>> _benchmarkRetention(int count, {required bool retainRecent}) async {
  const saves = 12;
  const setting = 'synthetic_revision';
  final directory = await Directory.systemTemp.createTemp('notevibe-retention-benchmark-');
  try {
    final lock = await VaultLock.acquire(directory);
    try {
      final path = Directory('${directory.path}/snapshots');
      final key = await VaultKey.create();
      final snapshots = retainRecent ? VaultSnapshots.forLockedVault(path, key) : VaultSnapshots(path, key);
      final database = VaultDatabase.create();
      final store = NoteStore.fromVaultDatabase(database.database, deviceId: 'benchmark');
      final timings = <int>[];
      try {
        for (var i = 0; i < count; i++) {
          final text = '  Synthetic note $i\twith tabs\nand line breaks.\n';
          store.createNote(title: 'Synthetic $i', content: jsonEncode([{'insert': text}]), plainText: text);
        }
        for (var generation = 1; generation <= saves; generation++) {
          store.setSetting(setting, '$generation');
          final watch = Stopwatch()..start();
          if (await snapshots.save(database) != generation) throw StateError('Unexpected generation number');
          watch.stop();
          // Both policies have three snapshots before the first timed save.
          if (generation > 3) timings.add(watch.elapsedMicroseconds);
        }
      } finally {
        store.dispose();
        database.dispose();
      }

      final generations = await snapshots.generations();
      final first = retainRecent ? saves - 2 : 1;
      if (generations.length != saves - first + 1 ||
          generations.asMap().entries.any((e) => e.value != first + e.key)) {
        throw StateError('Unexpected retained history');
      }
      for (final generation in generations) {
        final restored = await snapshots.restoreGeneration(generation);
        try {
          final reader = NoteStore.fromVaultDatabase(restored.database, deviceId: 'verification');
          try {
            if (reader.getSetting(setting) != '$generation' || reader.listNotes().length != count) {
              throw StateError('Restore mismatch in generation $generation');
            }
          } finally { reader.dispose(); }
        } finally { restored.dispose(); }
      }
      var bytes = 0;
      await for (final entity in path.list(followLinks: false)) {
        if (entity is File) bytes += await entity.length();
      }
      timings.sort();
      return {'scenario': retainRecent ? 'retention_three' : 'retention_disabled',
        'notes': count, 'saves': saves, 'timed_saves': timings.length,
        'median_us': timings[timings.length ~/ 2], 'min_us': timings.first, 'max_us': timings.last,
        'retained_snapshots': generations.length, 'total_snapshot_bytes': bytes, 'restore_verified': true};
    } finally { await lock.release(); }
  } finally { await directory.delete(recursive: true); }
}
