import 'dart:async';

import '../note_store.dart';
import 'vault_database.dart';
import 'vault_snapshots.dart';

/// Coordinates a real NoteStore and encrypted snapshot persistence.
/// Edits are synchronous in RAM; callers must await flush() before reporting
/// durable saves or closing. A failed save remains dirty and is retryable.
/// Startup uses this coordinator after an encrypted vault is unlocked.
class VaultNoteStore {
  final VaultDatabase database;
  final VaultSnapshots snapshots;
  late final NoteStore store;
  late final StreamSubscription<void> _subscription;
  final _errors = StreamController<Object>.broadcast();
  final _status = StreamController<void>.broadcast();
  Object? lastSaveError;
  Future<void>? _saving;
  int _revision = 1;
  int _savedRevision = 0;
  bool _closing = false;
  bool _closed = false;
  bool _autoSaveScheduled = false;

  VaultNoteStore(this.database, this.snapshots, {required String deviceId, bool restored = false}) {
    final before = restored ? _migrationState() : null;
    store = NoteStore.fromVaultDatabase(database.database, deviceId: deviceId);
    if (before != null && before == _migrationState()) _savedRevision = _revision;
    _subscription = store.persistenceChanges.listen((_) {
      _revision++;
      // Coalesce synchronous mutations without introducing a timed durability
      // delay. Explicit flush/close bypass this microtask immediately.
      if (_autoSaveScheduled || _saving != null) return;
      _autoSaveScheduled = true;
      scheduleMicrotask(() {
        if (!_autoSaveScheduled || _closed) return;
        _autoSaveScheduled = false;
        // One error per save attempt, not per mutation in the same burst.
        unawaited(flush().catchError((Object error) {
          if (!_errors.isClosed) _errors.add(error);
        }));
      });
    });
  }

  // Reopening a snapshot is not a new edit. The schema cookie catches DDL
  // repairs even when the recorded migration version hasn't changed.
  (Object?, Object?, Object?) _migrationState() => (
    database.database.select('PRAGMA schema_version').single.values.single,
    database.database.select('PRAGMA user_version').single.values.single,
    database.database.select('SELECT total_changes()').single.values.single,
  );

  Stream<Object> get errors => _errors.stream;
  Stream<void> get persistenceChanges => _status.stream;
  bool get hasUnsavedChanges => _revision != _savedRevision;

  Future<void> flush() {
    if (_closed) return Future.error(StateError('Хранилище закрыто'));
    _autoSaveScheduled = false;
    if (_saving == null && !hasUnsavedChanges) return Future<void>.value();
    return _saving ??= _drain();
  }

  Future<void> _drain() async {
    try {
      while (_savedRevision != _revision) {
        final revision = _revision;
        await snapshots.save(database);
        _savedRevision = revision;
      }
      lastSaveError = null;
    } catch (error) {
      lastSaveError = error;
      rethrow;
    } finally {
      _saving = null;
      if (!_status.isClosed) _status.add(null);
    }
  }

  /// Stop sync and editing before calling. Failed flush deliberately leaves
  /// the store open, allowing retry instead of discarding in-memory edits.
  Future<void> close() async {
    if (_closed) return;
    if (_closing) throw StateError('Закрытие уже выполняется');
    _closing = true;
    try {
      await flush();
      await _subscription.cancel();
      store.dispose();
      database.dispose();
      _closed = true;
      await _errors.close();
      await _status.close();
    } finally {
      _closing = false;
    }
  }
}
