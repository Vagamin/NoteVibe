import 'dart:developer' as developer;
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import 'vault_database.dart';

/// Immutable snapshot generations. A verified encrypted snapshot is published
/// by rename, so an interrupted new generation never replaces the last
/// committed one. This directory must have exactly one writer.
class VaultSnapshots {
  final Directory directory;
  final SecretKey key;
  final bool _retainRecent;
  bool _writing = false;
  VaultSnapshots(this.directory, this.key) : _retainRecent = false;

  /// Only for a live vault whose exclusive lock covers saving and cleanup.
  VaultSnapshots.forLockedVault(this.directory, this.key) : _retainRecent = true;

  static final _committed = RegExp(r'^snapshot-(\d{12})\.nhv$');
  static const _retainedCount = 3;

  Future<List<int>> generations() => _generations();

  Future<List<int>> _generations({bool strict = false}) async {
    if (!await directory.exists()) return [];
    final result = <int>[];
    await for (final entity in directory.list(followLinks: false)) {
      // Directory URIs end in '/', unlike file URIs.
      final name = p.basename(entity.path);
      final match = _committed.firstMatch(name);
      if (match == null) continue;
      if (entity is File) {
        result.add(int.parse(match[1]!));
      } else if (strict) {
        throw const FileSystemException('Неожиданный тип файла снимка');
      }
    }
    result.sort();
    return result;
  }

  File _file(int generation) => File('${directory.path}/snapshot-${generation.toString().padLeft(12, '0')}.nhv');

  /// No fallback on authentication failure: a damaged latest generation is
  /// reported, rather than silently rolling the user's notes back in time.
  Future<VaultDatabase> restoreLatest() async {
    final all = await generations();
    if (all.isEmpty) throw const FileSystemException('Нет сохранённых снимков базы');
    return VaultDatabase.restore(_file(all.last), key);
  }

  /// Explicit recovery, to be offered with a data-loss warning by the UI.
  Future<VaultDatabase> restoreGeneration(int generation) async {
    if (!(await generations()).contains(generation)) {
      throw const FileSystemException('Снимок не найден');
    }
    return VaultDatabase.restore(_file(generation), key);
  }

  Future<int> save(VaultDatabase database) async {
    if (_writing) throw StateError('Сохранение уже выполняется');
    _writing = true;
    Directory? staging;
    var published = false;
    try {
      await directory.create(recursive: true);
      final all = await generations();
      final next = all.isEmpty ? 1 : all.last + 1;
      if (next > 999999999999) throw StateError('Исчерпаны номера снимков');
      staging = await directory.createTemp('.pending-');
      final candidate = File('${staging.path}/database.nhv');
      await database.snapshot(candidate, key);
      final verified = await VaultDatabase.restore(candidate, key);
      verified.dispose();
      final destination = _file(next);
      if (await FileSystemEntity.type(destination.path, followLinks: false) != FileSystemEntityType.notFound) {
        throw const FileSystemException('Конфликт сохранения снимка');
      }
      // Same-volume rename publishes a fully written, flushed and verified
      // encrypted container before any old generation can be removed.
      await candidate.rename(destination.path);
      published = true;
      if (_retainRecent && all.length >= _retainedCount) {
        await _prune(all, next);
      }
      return next;
    } finally {
      try {
        if (staging != null && await staging.exists()) await staging.delete(recursive: true);
      } on FileSystemException {
        if (published) _maintenanceWarning('Не удалось убрать временный каталог снимка');
        // Do not mask a failed save or report an already published save as failed.
      } finally {
        _writing = false;
      }
    }
  }

  Future<void> _prune(List<int> previous, int latest) async {
    try {
      if (await FileSystemEntity.type(directory.path, followLinks: false) != FileSystemEntityType.directory) {
        throw const FileSystemException('Каталог снимков недоступен');
      }
      final expected = [...previous, latest];
      final actual = await _generations(strict: true);
      if (actual.length != expected.length ||
          Iterable<int>.generate(expected.length).any((i) => actual[i] != expected[i])) {
        throw const FileSystemException('Список снимков изменился');
      }
      final firstKept = expected.length - _retainedCount;
      // Latest was just verified before rename. Verify both older recovery
      // points before deleting anything. Never fall back or skip a bad point.
      for (final generation in expected.getRange(firstKept, expected.length - 1)) {
        final file = _file(generation);
        if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file) {
          throw const FileSystemException('Снимок недоступен');
        }
        final verified = await VaultDatabase.restore(file, key);
        verified.dispose();
      }
      for (final generation in expected.take(firstKept)) {
        final file = _file(generation);
        if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file) {
          throw const FileSystemException('Снимок недоступен');
        }
        await file.delete();
      }
    } catch (_) {
      // Maintenance cannot mark a successfully published revision as unsaved.
      _maintenanceWarning('Очистка старых снимков не завершена');
    }
  }

  void _maintenanceWarning(String message) => developer.log(message, name: 'notevibe.vault', level: 900);
}
