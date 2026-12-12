import 'dart:async';
import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../domain/attachment.dart';
import '../domain/conflict.dart';
import '../domain/note.dart';
import '../domain/peer.dart';
import '../domain/version_vector.dart';
import 'schema.dart';
import 'attachment_storage.dart' show maxAttachmentBytes;

class ApplyResult {
  int applied = 0;
  int ignored = 0;
  int conflicts = 0;
  @override
  String toString() => 'ApplyResult(applied=$applied, ignored=$ignored, conflicts=$conflicts)';
}

/// SQLite-backed storage for notes, change log, conflicts, peers and settings.
///
/// Every mutation runs in a single transaction which updates the note,
/// appends to `change_log` and assigns the note a new monotonically
/// increasing `seq`. Sync uses `seq` as a resumable cursor.
class NoteStore {
  static const maxFolders = 20;
  final Database _db;
  final bool _ownsDatabase;
  final String deviceId;
  final DateTime Function() _now;
  final _changes = StreamController<void>.broadcast(sync: true);
  final _noteChanges = StreamController<void>.broadcast(sync: true);
  final _persistenceChanges = StreamController<void>.broadcast(sync: true);
  static const _uuid = Uuid();

  NoteStore._(this._db, this.deviceId, this._now, [this._ownsDatabase = true]);

  /// Uses an externally owned RAM-backed database. Its owner must flush
  /// encrypted persistence before closing it, and dispose this store first.
  static NoteStore fromVaultDatabase(Database database, {required String deviceId, DateTime Function()? now}) {
    database.execute('PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY;');
    migrate(database);
    return NoteStore._(database, deviceId, now ?? DateTime.now, false);
  }

  static NoteStore open(String path, {required String deviceId, DateTime Function()? now}) {
    final db = sqlite3.open(path);
    db.execute('PRAGMA foreign_keys=ON;');
    migrate(db, backupPath: path);
    db.execute('PRAGMA journal_mode=WAL;');
    db.execute('PRAGMA synchronous=NORMAL;');
    return NoteStore._(db, deviceId, now ?? DateTime.now);
  }

  static NoteStore inMemory({required String deviceId, DateTime Function()? now}) =>
      NoteStore._init(sqlite3.openInMemory(), deviceId, now);

  static NoteStore _init(Database db, String deviceId, DateTime Function()? now) {
    db.execute('PRAGMA foreign_keys=ON;');
    migrate(db);
    return NoteStore._(db, deviceId, now ?? DateTime.now);
  }

  /// Emits whenever notes, conflicts or peers change.
  Stream<void> get changes => _changes.stream;

  /// Every durable mutation, including local-only preferences (no UI/sync echo).
  Stream<void> get persistenceChanges => _persistenceChanges.stream;

  /// Document, folder, attachment and conflict changes only. The full [changes]
  /// stream also includes peer/file-holder updates; preferences use
  /// [persistenceChanges] only.
  Stream<void> get noteChanges => _noteChanges.stream;

  void dispose() {
    _changes.close();
    _noteChanges.close();
    _persistenceChanges.close();
    if (_ownsDatabase) _db.close();
  }

  T _tx<T>(T Function() body) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final r = body();
      _db.execute('COMMIT');
      return r;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _notify({bool notes = true}) {
    _persist();
    if (notes && !_noteChanges.isClosed) _noteChanges.add(null);
    if (!_changes.isClosed) _changes.add(null);
  }

  // ---------------------------------------------------------------- notes

  /// Folder records use the existing versioned change log, conflict handling,
  /// encrypted storage and backup transport, including deletion tombstones.
  List<Note> listFolders() => _listWhere("deleted = 0 AND kind = 'folder'", query: '', order: 'title COLLATE NOCASE, id');

  /// A lightweight existence query: board navigation must not load document
  /// contents merely to decide whether the unfiled board is visible.
  bool hasUnfiledNotes() => _db.select('''
    SELECT 1 FROM notes n
    WHERE n.deleted = 0 AND n.archived = 0 AND n.trashed_at IS NULL
      AND n.kind != 'folder'
      AND NOT EXISTS (
        SELECT 1 FROM notes f
        WHERE f.id = n.folder_id AND f.kind = 'folder' AND f.deleted = 0
      )
    LIMIT 1
  ''').isNotEmpty;

  /// Active-note counts without loading documents or version vectors.
  /// Empty key represents notes without a live folder, including tombstones.
  Map<String, int> folderNoteCounts() => {
    for (final row in _db.select('''
      SELECT COALESCE(f.id, '') AS folder, COUNT(*) AS total
      FROM notes n
      LEFT JOIN notes f ON f.id = n.folder_id AND f.kind = 'folder' AND f.deleted = 0
      WHERE n.deleted = 0 AND n.archived = 0 AND n.trashed_at IS NULL
        AND n.kind != 'folder'
      GROUP BY COALESCE(f.id, '')
    ''')) row['folder'] as String: row['total'] as int,
  };

  Note createFolder(String name) {
    final title = name.trim();
    if (title.isEmpty || title.length > 80) throw ArgumentError('Название папки: от 1 до 80 символов');
    return createNote(title: title, kind: 'folder');
  }

  void _persist() {
    if (!_persistenceChanges.isClosed) _persistenceChanges.add(null);
  }

  void moveToFolder(Iterable<String> ids, String? folderId) {
    if (folderId != null && !listFolders().any((f) => f.id == folderId)) throw ArgumentError('Папка не найдена');
    _tx(() {
      for (final id in ids) {
        final cur = getNote(id);
        if (cur == null || cur.deleted || cur.kind == 'folder' || cur.folderId == folderId) continue;
        final next = cur.copyWith(folderId: folderId, clearFolder: folderId == null,
          version: cur.version.increment(deviceId), lastDevice: deviceId);
        _writeNote(next, _appendLog(id, 'upsert', next.version, deviceId));
      }
    });
    _notify();
  }

  void deleteFolder(String id) {
    final folder = getNote(id);
    if (folder == null || folder.kind != 'folder') return;
    // Keep assignments as references to a tombstone: every client resolves a
    // missing/deleted folder as "unfiled", including offline concurrent moves.
    deleteNotes([id]);
  }

  static const _noteCols =
      'id, title, content, plain, created, updated, vv, dev, deleted, important, archived, trashed_at, position, kind, folder_id, '
      '(SELECT COUNT(*) FROM conflicts c WHERE c.note_id = notes.id) AS nconf';

  Note _rowToNote(Row r) => Note(
        id: r['id'] as String,
        title: r['title'] as String,
        content: r['content'] as String,
        plainText: r['plain'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created'] as int),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated'] as int),
        version: VersionVector.decode(r['vv'] as String),
        lastDevice: r['dev'] as String,
        deleted: (r['deleted'] as int) != 0,
        important: (r['important'] as int) != 0,
        archived: (r['archived'] as int) != 0,
        trashedAt: r['trashed_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['trashed_at'] as int),
        position: r['position'] as int,
        kind: r['kind'] as String,
        folderId: r['folder_id'] as String?,
        hasConflict: ((r['nconf'] as int?) ?? 0) > 0,
      );

  Note? getNote(String id) {
    final rs = _db.select('SELECT $_noteCols FROM notes WHERE id = ?', [id]);
    return rs.isEmpty ? null : _rowToNote(rs.first);
  }

  /// Lists notes that are neither archived nor in the trash: important first,
  /// then by [manual] order or newest first. [query] does a case-insensitive
  /// substring search in title and text (Unicode-aware).
  List<Note> listNotes({String query = '', bool manual = false}) => _listWhere(
        "deleted = 0 AND archived = 0 AND trashed_at IS NULL AND kind != 'folder'",
        query: query,
        order: manual ? 'important DESC, position, updated DESC' : 'important DESC, updated DESC',
      );

  /// Lists archived notes, newest first.
  List<Note> listArchived({String query = ''}) => _listWhere(
        "deleted = 0 AND archived = 1 AND trashed_at IS NULL AND kind != 'folder'",
        query: query,
        order: 'important DESC, updated DESC',
      );

  /// Lists notes in the trash, most recently deleted first.
  List<Note> listTrashed({String query = ''}) => _listWhere(
        "deleted = 0 AND trashed_at IS NOT NULL AND kind != 'folder'",
        query: query,
        order: 'trashed_at DESC',
      );

  List<Note> _listWhere(String where, {required String query, required String order}) {
    final q = query.trim().toLowerCase();
    final rs = q.isEmpty
        ? _db.select('SELECT $_noteCols FROM notes WHERE $where ORDER BY $order')
        : _db.select('SELECT $_noteCols FROM notes WHERE $where AND instr(search, ?) > 0 ORDER BY $order', [q]);
    return rs.map(_rowToNote).toList();
  }

  /// Moves notes to or from the archive in one change. Syncs like any edit.
  void setArchived(Iterable<String> ids, bool value) {
    _tx(() {
      for (final id in ids) {
        final cur = getNote(id);
        if (cur == null || cur.deleted || cur.archived == value) continue;
        final next = cur.copyWith(
          archived: value,
          updatedAt: _now(),
          version: cur.version.increment(deviceId),
          lastDevice: deviceId,
        );
        final seq = _appendLog(id, 'upsert', next.version, deviceId);
        _writeNote(next, seq);
      }
    });
    _notify();
  }

  /// Sets the manual order of the notes: [ids] goes top to bottom. Only notes
  /// whose place changed are written. The edit time is kept, so the order does
  /// not move notes in the date sort.
  void setOrder(List<String> ids) {
    _tx(() {
      for (var i = 0; i < ids.length; i++) {
        final cur = getNote(ids[i]);
        if (cur == null || cur.deleted || cur.position == i) continue;
        final next = cur.copyWith(
          position: i,
          version: cur.version.increment(deviceId),
          lastDevice: deviceId,
        );
        final seq = _appendLog(cur.id, 'upsert', next.version, deviceId);
        _writeNote(next, seq);
      }
    });
    _notify();
  }

  /// Moves notes to the trash. They are hidden everywhere except the trash
  /// until they are restored or purged. Syncs like any edit.
  void trashNotes(Iterable<String> ids) {
    _tx(() {
      for (final id in ids) {
        final cur = getNote(id);
        if (cur == null || cur.deleted || cur.trashedAt != null) continue;
        final now = _now();
        final next = cur.copyWith(
          trashedAt: now,
          updatedAt: now,
          version: cur.version.increment(deviceId),
          lastDevice: deviceId,
        );
        final seq = _appendLog(id, 'upsert', next.version, deviceId);
        _writeNote(next, seq);
      }
    });
    _notify();
  }

  /// Takes notes back out of the trash. Syncs like any edit.
  void restoreNotes(Iterable<String> ids) {
    _tx(() {
      for (final id in ids) {
        final cur = getNote(id);
        if (cur == null || cur.deleted || cur.trashedAt == null) continue;
        final next = cur.copyWith(
          clearTrashed: true,
          updatedAt: _now(),
          version: cur.version.increment(deviceId),
          lastDevice: deviceId,
        );
        final seq = _appendLog(id, 'upsert', next.version, deviceId);
        _writeNote(next, seq);
      }
    });
    _notify();
  }

  /// How many days a deleted note stays in the trash. 0 means it is deleted at once,
  /// -1 means it is kept until the user deletes it.
  int get trashDays => int.tryParse(getSetting(trashDaysSetting) ?? '') ?? 30;

  static const trashDaysSetting = 'trash_days';

  /// Deletes notes the way the user asked: through the trash, or at once when
  /// the trash is turned off.
  void removeNotes(Iterable<String> ids) {
    if (trashDays == 0) {
      deleteNotes(ids);
    } else {
      trashNotes(ids);
    }
  }

  /// Permanently deletes trashed notes older than the trash period. With the
  /// trash turned off, everything in the trash is deleted. With «never» nothing is purged.
  void purgeExpiredTrash() {
    final days = trashDays;
    if (days < 0) return;
    final cutoff = _now().subtract(Duration(days: days)).millisecondsSinceEpoch;
    final rs = _db.select(
      'SELECT id FROM notes WHERE deleted = 0 AND trashed_at IS NOT NULL AND trashed_at <= ?',
      [cutoff],
    );
    if (rs.isEmpty) return;
    deleteNotes(rs.map((r) => r['id'] as String));
  }

  /// Sets or clears the importance flag. It is a regular edit, so it syncs.
  void setImportant(String id, bool value) => setImportantBatch([id], value);

  /// One transaction and one persistence/UI/sync signal for the whole action.
  /// Unchanged, missing and deleted records do not produce new versions.
  void setImportantBatch(Iterable<String> ids, bool value) {
    final changed = _tx(() {
      var changed = false;
      for (final id in ids.toSet()) {
        final cur = getNote(id);
        if (cur == null || cur.deleted || cur.important == value) continue;
        final next = cur.copyWith(
          important: value,
          updatedAt: _now(),
          version: cur.version.increment(deviceId),
          lastDevice: deviceId,
        );
        final seq = _appendLog(id, 'upsert', next.version, deviceId);
        _writeNote(next, seq);
        changed = true;
      }
      return changed;
    });
    if (changed) _notify();
  }

  int _appendLog(String noteId, String op, VersionVector vv, String device) {
    _db.execute(
      'INSERT INTO change_log (note_id, op, vv, device, at) VALUES (?, ?, ?, ?, ?)',
      [noteId, op, vv.encode(), device, _now().millisecondsSinceEpoch],
    );
    return _db.lastInsertRowId;
  }

  /// [src] is the peer a remote version was received from (null for local
  /// edits); it lets sync avoid echoing a note back to where it came from.
  void _writeNote(Note n, int seq, {List<String>? dismissed, String? src}) {
    dismissed ??= _dismissed(n.id);
    _db.execute(
      'INSERT INTO notes (id, title, content, plain, search, created, updated, vv, dev, deleted, important, archived, trashed_at, position, kind, seq, src, dismissed, folder_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET title=excluded.title, content=excluded.content, '
      'plain=excluded.plain, search=excluded.search, created=excluded.created, '
      'updated=excluded.updated, vv=excluded.vv, dev=excluded.dev, deleted=excluded.deleted, '
      'important=excluded.important, archived=excluded.archived, trashed_at=excluded.trashed_at, '
      'position=excluded.position, kind=excluded.kind, seq=excluded.seq, src=excluded.src, dismissed=excluded.dismissed, folder_id=excluded.folder_id',
      [
        n.id,
        n.title,
        n.content,
        n.plainText,
        '${n.title}\n${n.plainText}'.toLowerCase(),
        n.createdAt.millisecondsSinceEpoch,
        n.updatedAt.millisecondsSinceEpoch,
        n.version.encode(),
        n.lastDevice,
        n.deleted ? 1 : 0,
        n.important ? 1 : 0,
        n.archived ? 1 : 0,
        n.trashedAt?.millisecondsSinceEpoch,
        n.position,
        n.kind,
        seq,
        src,
        jsonEncode(dismissed),
        n.folderId,
      ],
    );
  }

  List<String> _dismissed(String noteId) {
    final rs = _db.select('SELECT dismissed FROM notes WHERE id = ?', [noteId]);
    if (rs.isEmpty) return [];
    return (jsonDecode(rs.first['dismissed'] as String) as List).cast<String>();
  }

  Note createNote({String title = '', String content = emptyDeltaJson, String plainText = '', String kind = 'text', String? folderId}) {
    if (kind == 'folder' && listFolders().length >= maxFolders) {
      throw StateError('Можно создать не больше $maxFolders папок');
    }
    final now = _now();
    // New notes go to the top of the manual order.
    final top = _db.select('SELECT COALESCE(MIN(position), 0) - 1 AS p FROM notes WHERE deleted = 0').first['p'] as int;
    final note = Note(
      id: _uuid.v4(),
      title: title,
      content: content,
      plainText: plainText,
      createdAt: now,
      updatedAt: now,
      version: VersionVector.empty.increment(deviceId),
      lastDevice: deviceId,
      position: top,
      kind: kind,
      folderId: folderId,
    );
    _tx(() {
      final seq = _appendLog(note.id, 'upsert', note.version, deviceId);
      _writeNote(note, seq, dismissed: const []);
    });
    _notify();
    return note;
  }

  /// Imports an explicitly accepted one-time transfer as independent local copies.
  /// File bytes must be verified and stored before calling this method.
  /// Sender IDs, history, archive/trash state and pairing are never imported.
  List<Note> importTransferredNotes(List<RemoteNote> items, {bool backup = false, bool replace = false}) {
    if ((!backup && items.isEmpty) || items.length > (backup ? 10000 : 100)) {
      throw const FormatException('Передавайте от 1 до 100 заметок за раз');
    }
    final result = _tx(() {
      if (replace) {
        for (final row in _db.select('SELECT id FROM notes WHERE deleted = 0')) {
          _deleteOne(row['id'] as String);
        }
      }
      final notes = <Note>[];
      final importedIds = {for (final item in items) item.note.id: _uuid.v4()};
      final folderIds = {for (final item in items) if (item.note.kind == 'folder') item.note.id};
      if (importedIds.length != items.length) throw const FormatException('Повторяющиеся ID заметок');
      var position = _db.select('SELECT COALESCE(MIN(position), 0) FROM notes WHERE deleted = 0').first.values.first as int;
      for (final item in items) {
        final source = item.note;
        if (source.deleted || (!backup && source.trashedAt != null) ||
            !(backup ? const ['text', 'voice', 'folder'] : const ['text', 'voice']).contains(source.kind) ||
            source.content.length > 4 * 1024 * 1024 || source.title.length > 10000 || item.attachments.length > 100) {
          throw const FormatException('Некорректная передаваемая заметка');
        }
        final ops = jsonDecode(source.content);
        if (ops is! List || ops.isEmpty || ops.any((op) => op is! Map || op['insert'] is! String ||
            op.containsKey('delete') || op.containsKey('retain')) ||
            !(ops.last['insert'] as String).endsWith('\n')) {
          throw const FormatException('Некорректный текст заметки');
        }
        final plain = ops.map((op) => op['insert'] as String).join();
        final now = _now();
        final note = Note(id: importedIds[source.id]!, title: source.title, content: source.content,
          plainText: plain, createdAt: now, updatedAt: now,
          version: VersionVector.empty.increment(deviceId), lastDevice: deviceId,
          kind: source.kind, position: --position,
          folderId: backup && source.kind != 'folder' && folderIds.contains(source.folderId) ? importedIds[source.folderId] : null,
          important: backup && source.important, archived: backup && source.archived,
          trashedAt: backup ? source.trashedAt : null);
        final seq = _appendLog(note.id, 'upsert', note.version, deviceId);
        _writeNote(note, seq, dismissed: const []);
        for (final a in item.attachments) {
          if (a.size < 0 || a.size > maxAttachmentBytes || !RegExp(r'^[a-f0-9]{64}$').hasMatch(a.sha256) ||
              a.name.isEmpty || a.name.length > 255 || a.name.contains(RegExp(r'[\\/\x00-\x1f]')) ||
              a.name == '.' || a.name == '..' || a.mime.length > 255 ||
              (a.displayName != null && (a.displayName!.length > 200 || a.displayName!.contains(RegExp(r'[\x00-\x1f]'))))) {
            throw const FormatException('Некорректное вложение');
          }
          _db.execute('INSERT INTO attachments (id, note_id, name, mime, size, sha256, created, display_name) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            [_uuid.v4(), note.id, a.name, a.mime, a.size, a.sha256, now.millisecondsSinceEpoch, a.displayName]);
        }
        notes.add(note);
      }
      return notes;
    });
    _notify();
    return result;
  }

  List<RemoteNote> backupNotes() => [
    for (final row in _db.select('SELECT id FROM notes WHERE deleted = 0 ORDER BY position'))
      RemoteNote(getNote(row['id'] as String)!, attachments: attachmentsFor(row['id'] as String)),
  ];

  Future<void> copyDatabase(Database destination) => _db.backup(destination).drain<void>();

  /// Saves a local edit. Returns the updated note, or null if nothing changed.
  Note? updateNote(String id, {String? title, String? content, String? plainText, Note? base,
    List<Attachment>? baseAttachments}) {
    final result = _tx(() {
      final cur = getNote(id);
      if (cur == null) throw StateError('Note $id not found');
      if (base != null && base.version.compare(cur.version) != VvOrder.equal) {
        if (base.id != id) throw ArgumentError('Неверная исходная заметка');
        final edit = base.copyWith(title: title, content: content, plainText: plainText,
          updatedAt: _now(), version: base.version.merge(cur.version).increment(deviceId),
          lastDevice: deviceId, deleted: false);
        // A delayed local save is not based on the new store version. Preserve
        // that version explicitly, even if its vector already contains edits
        // made on this device (incrementing the old vector could be dominated).
        if (!cur.deleted && (!edit.sameDataAs(cur) || baseAttachments != null)) {
          _db.execute('INSERT OR IGNORE INTO conflicts (note_id, loser_key, payload, detected) VALUES (?, ?, ?, ?)',
            [id, conflictKey(cur), jsonEncode({...cur.toWire(),
              'a': [for (final a in attachmentsFor(id)) a.toWire()]}), _now().millisecondsSinceEpoch]);
        }
        _writeNote(edit, _appendLog(id, 'upsert', edit.version, deviceId));
        if (baseAttachments != null) _applyAttachments(RemoteNote(edit, attachments: baseAttachments));
        return edit;
      }
      final next = cur.copyWith(title: title, content: content, plainText: plainText);
      if (next.title == cur.title && next.content == cur.content && !cur.deleted) return null;
      final updated = next.copyWith(
        updatedAt: _now(),
        version: cur.version.increment(deviceId),
        lastDevice: deviceId,
        deleted: false,
      );
      final seq = _appendLog(id, 'upsert', updated.version, deviceId);
      _writeNote(updated, seq);
      return updated;
    });
    if (result != null) _notify();
    return result;
  }

  /// Marks a note as changed (new version) without touching its text, so the
  /// change is synced. Used when its attachments change.
  void touchNote(String id) {
    _tx(() {
      final cur = getNote(id);
      if (cur == null || cur.deleted) return;
      final next = cur.copyWith(
        updatedAt: _now(),
        version: cur.version.increment(deviceId),
        lastDevice: deviceId,
      );
      final seq = _appendLog(id, 'upsert', next.version, deviceId);
      _writeNote(next, seq);
    });
    _notify();
  }

  /// Soft delete (tombstone) so the deletion propagates to other devices.
  void deleteNotes(Iterable<String> ids) {
    _tx(() {
      for (final id in ids) {
        _deleteOne(id);
      }
    });
    _notify();
  }

  /// Soft delete (tombstone) so the deletion propagates to other devices.
  void deleteNote(String id) {
    _tx(() => _deleteOne(id));
    _notify();
  }

  void _deleteOne(String id) {
    final cur = getNote(id);
    if (cur == null || cur.deleted) return;
    final del = cur.copyWith(
      deleted: true,
      updatedAt: _now(),
      version: cur.version.increment(deviceId),
      lastDevice: deviceId,
    );
    final seq = _appendLog(id, 'delete', del.version, deviceId);
    _writeNote(del, seq);
    _db.execute('DELETE FROM attachments WHERE note_id = ?', [id]);
  }

  // ---------------------------------------------------------------- sync

  int get maxSeq =>
      (_db.select('SELECT COALESCE(MAX(seq), 0) AS m FROM notes').first['m'] as int);

  /// Random id of this database instance. If a peer reinstalls the app its
  /// epoch changes and cursors for it are reset.
  String get epoch {
    var e = getSetting('db_epoch');
    if (e == null) {
      e = _uuid.v4();
      setSetting('db_epoch', e);
    }
    return e;
  }

  /// Returns the receive cursor for [peerId], resetting it if the peer's
  /// database epoch changed.
  int recvCursorFor(String peerId, String peerEpoch) {
    final p = _db.select('SELECT epoch, recv_cursor FROM peers WHERE device_id = ?', [peerId]);
    if (p.isEmpty) return 0;
    if (p.first['epoch'] != peerEpoch) {
      _db.execute('UPDATE peers SET epoch = ?, recv_cursor = 0 WHERE device_id = ?', [peerEpoch, peerId]);
      // The peer lost its data: allow re-sending notes it originally sent us.
      _db.execute('UPDATE notes SET src = NULL WHERE src = ?', [peerId]);
      return 0;
    }
    return p.first['recv_cursor'] as int;
  }

  /// Notes changed after [afterSeq], ordered by seq. Only the latest state of
  /// each note is returned, so a note edited many times is sent once.
  /// Versions received from [excludeSrc] are skipped (no echo).
  /// Current position of the change log.
  int get logSeq =>
      (_db.select('SELECT COALESCE(MAX(seq), 0) AS m FROM change_log').first['m'] as int);

  /// Whether this device recorded a local edit after [seq].
  bool hasLocalChangeAfter(int seq) =>
      _db.select('SELECT 1 FROM change_log WHERE seq > ? AND device = ? LIMIT 1', [seq, deviceId]).isNotEmpty;

  ChangeBatch changesSince(int afterSeq, {int limit = 100, String? excludeSrc}) {
    final rs = _db.select(
      'SELECT $_noteCols, seq, src, dismissed FROM notes WHERE seq > ? ORDER BY seq LIMIT ?',
      [afterSeq, limit],
    );
    final items = <RemoteNote>[];
    var last = afterSeq;
    for (final r in rs) {
      last = r['seq'] as int;
      if (excludeSrc != null && r['src'] == excludeSrc) continue;
      final id = r['id'] as String;
      items.add(RemoteNote(
        _rowToNote(r).copyWith(hasConflict: false),
        dismissed: (jsonDecode(r['dismissed'] as String) as List).cast<String>(),
        conflicts: [for (final c in conflictsFor(id)) c.other],
        conflictAttachments: {for (final c in conflictsFor(id)) if (c.attachments != null) conflictKey(c.other): c.attachments!},
        attachments: attachmentsFor(id),
      ));
    }
    return ChangeBatch(items, last, rs.length < limit);
  }

  /// Deterministic winner for concurrent versions: a live note beats a
  /// tombstone (no data loss), then later edit wins, then device id.
  static bool _remoteWins(Note local, Note remote) {
    if (local.deleted != remote.deleted) return local.deleted;
    final c = remote.updatedAt.compareTo(local.updatedAt);
    if (c != 0) return c > 0;
    return remote.lastDevice.compareTo(local.lastDevice) > 0;
  }

  static String conflictKey(Note n) => n.version.encode();

  /// Applies a batch received from [peerId] atomically together with the
  /// new receive cursor. If the process dies midway nothing is committed and
  /// the batch will simply be requested again.
  ApplyResult applyRemoteBatch(
    String peerId,
    List<RemoteNote> batch, {
    required int newCursor,
  }) {
    final result = ApplyResult();
    _tx(() {
      for (final rn in batch) {
        final accepted = _applyOne(rn, result, peerId);
        _importRemoteConflicts(rn);
        if (accepted) _applyAttachments(rn);
      }
      _db.execute(
        'UPDATE peers SET recv_cursor = MAX(recv_cursor, ?) WHERE device_id = ?',
        [newCursor, peerId],
      );
    });
    if (result.applied > 0 || result.conflicts > 0) {
      _notify();
    } else {
      _persist();
    }
    return result;
  }

  /// Imports attachment metadata of a received note. Only the metadata moves:
  /// the bytes stay on the device that added the file.
  void _applyAttachments(RemoteNote rn) {
    if (rn.note.deleted) {
      _db.execute('DELETE FROM attachments WHERE note_id = ?', [rn.note.id]);
      return;
    }
    if (getNote(rn.note.id) == null) return;
    // The remote list is the full set of attachments of that note version.
    _db.execute('DELETE FROM attachments WHERE note_id = ?', [rn.note.id]);
    for (final a in rn.attachments) {
      _db.execute(
        'INSERT OR IGNORE INTO attachments (id, note_id, name, mime, size, sha256, created, display_name) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [a.id, rn.note.id, a.name, a.mime, a.size, a.sha256, a.createdAt.millisecondsSinceEpoch, a.displayName],
      );
    }
  }

  bool _applyOne(RemoteNote rn, ApplyResult result, String peerId) {
    final remote = rn.note;
    final local = getNote(remote.id);
    final remoteDismissed = rn.dismissed;

    // Drop conflict copies the remote author already resolved.
    for (final key in remoteDismissed) {
      _db.execute('DELETE FROM conflicts WHERE note_id = ? AND loser_key = ?', [remote.id, key]);
    }

    if (local == null) {
      final seq = _appendLog(remote.id, remote.deleted ? 'delete' : 'upsert', remote.version, remote.lastDevice);
      _writeNote(remote, seq, dismissed: remoteDismissed, src: peerId);
      result.applied++;
      return true;
    }

    final mergedDismissed = {..._dismissed(remote.id), ...remoteDismissed}.toList();
    if (mergedDismissed.length > 50) mergedDismissed.removeRange(0, mergedDismissed.length - 50);

    switch (local.version.compare(remote.version)) {
      case VvOrder.equal:
      case VvOrder.after:
        if (remoteDismissed.isNotEmpty) {
          _db.execute('UPDATE notes SET dismissed = ? WHERE id = ?', [jsonEncode(mergedDismissed), remote.id]);
        }
        result.ignored++;
        return false;
      case VvOrder.before:
        final seq = _appendLog(remote.id, remote.deleted ? 'delete' : 'upsert', remote.version, remote.lastDevice);
        _writeNote(remote, seq, dismissed: mergedDismissed, src: peerId);
        result.applied++;
        return true;
      case VvOrder.concurrent:
        final merged = local.version.merge(remote.version);
        final remoteWins = _remoteWins(local, remote);
        final winner = remoteWins ? remote : local;
        final loser = remoteWins ? local : remote;
        final localAttachments = attachmentsFor(local.id);
        final sameAttachments = jsonEncode([for (final a in localAttachments) a.toWire()]) ==
            jsonEncode([for (final a in rn.attachments) a.toWire()]);
        final keepLoser = (!local.sameDataAs(remote) || !sameAttachments) &&
            !loser.deleted &&
            !mergedDismissed.contains(conflictKey(loser));
        if (keepLoser) {
          _db.execute(
            'INSERT OR IGNORE INTO conflicts (note_id, loser_key, payload, detected) VALUES (?, ?, ?, ?)',
            [remote.id, conflictKey(loser), jsonEncode({...loser.toWire(),
              'a': [for (final a in remoteWins ? localAttachments : rn.attachments) a.toWire()]}), _now().millisecondsSinceEpoch],
          );
          result.conflicts++;
        }
        final resolved = winner.copyWith(version: merged);
        final seq = _appendLog(remote.id, resolved.deleted ? 'delete' : 'merge', merged, winner.lastDevice);
        _writeNote(resolved, seq, dismissed: mergedDismissed);
        result.applied++;
        return remoteWins;
    }
  }

  /// Imports alternative versions that the sender still keeps as conflicts,
  /// so that a conflict detected on one device is visible on all of them.
  void _importRemoteConflicts(RemoteNote rn) {
    if (rn.conflicts.isEmpty) return;
    final cur = getNote(rn.note.id);
    if (cur == null) return;
    final dismissed = _dismissed(rn.note.id);
    for (final alt in rn.conflicts) {
      final key = conflictKey(alt);
      final files = rn.conflictAttachments[key];
      // Attachment application follows this import. Comparing against the old
      // local list here would drop attachment-only alternatives on the receiver.
      if (dismissed.contains(key) || (files == null && alt.sameDataAs(cur))) continue;
      _db.execute(
        'INSERT OR IGNORE INTO conflicts (note_id, loser_key, payload, detected) VALUES (?, ?, ?, ?)',
        [alt.id, key, jsonEncode({...alt.toWire(),
          if (rn.conflictAttachments.containsKey(key)) 'a': [for (final a in rn.conflictAttachments[key]!) a.toWire()]}), _now().millisecondsSinceEpoch],
      );
    }
  }

  // ---------------------------------------------------------------- attachments

  Attachment _rowToAttachment(Row r) => Attachment(
        id: r['id'] as String,
        noteId: r['note_id'] as String,
        name: r['name'] as String,
        displayName: r['display_name'] as String?,
        mime: r['mime'] as String,
        size: r['size'] as int,
        sha256: r['sha256'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created'] as int),
      );

  List<Attachment> attachmentsFor(String noteId) => _db
      .select('SELECT * FROM attachments WHERE note_id = ? ORDER BY created', [noteId])
      .map(_rowToAttachment)
      .toList();

  /// Returns count of attachments for each note ID that has attachments.
  Map<String, int> attachmentCounts() {
    final rows = _db.select('SELECT note_id, COUNT(*) as c FROM attachments GROUP BY note_id');
    return {for (final r in rows) r['note_id'] as String: r['c'] as int};
  }

  Attachment addAttachment({
    required String noteId,
    required String name,
    required String mime,
    required int size,
    required String sha256,
  }) {
    final a = Attachment(
      id: _uuid.v4(),
      noteId: noteId,
      name: name,
      mime: mime,
      size: size,
      sha256: sha256,
      createdAt: _now(),
    );
    _db.execute(
      'INSERT INTO attachments (id, note_id, name, mime, size, sha256, created) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [a.id, a.noteId, a.name, a.mime, a.size, a.sha256, a.createdAt.millisecondsSinceEpoch],
    );
    touchNote(noteId);
    return a;
  }

  void renameAttachment(String id, String label) {
    final trimmed = label.trim();
    if (trimmed.length > 200 || trimmed.contains(RegExp(r'[\x00-\x1f]'))) {
      throw ArgumentError('Название должно быть до 200 символов без управляющих знаков');
    }
    _tx(() {
      final row = _db.select('SELECT note_id FROM attachments WHERE id = ?', [id]);
      if (row.isEmpty) return;
      _db.execute('UPDATE attachments SET display_name = ? WHERE id = ?', [trimmed.isEmpty ? null : trimmed, id]);
      final note = getNote(row.first['note_id'] as String);
      if (note != null && !note.deleted) {
        final next = note.copyWith(
          updatedAt: _now(),
          version: note.version.increment(deviceId),
          lastDevice: deviceId,
        );
        final seq = _appendLog(note.id, 'upsert', next.version, deviceId);
        _writeNote(next, seq);
      }
    });
    _notify();
  }

  void removeAttachment(String id) {
    final row = _db.select('SELECT note_id FROM attachments WHERE id = ?', [id]);
    _db.execute('DELETE FROM attachments WHERE id = ?', [id]);
    if (row.isNotEmpty) touchNote(row.first['note_id'] as String);
  }

  List<Attachment> allAttachments() => [..._db
      .select('SELECT * FROM attachments ORDER BY created')
      .map(_rowToAttachment),
    for (final c in allConflicts()) ...?c.attachments,
  ];

  Set<String> allAttachmentHashes() => {
    ..._db.select('SELECT DISTINCT sha256 FROM attachments').map((r) => r['sha256'] as String),
    for (final c in allConflicts()) for (final a in c.attachments ?? const <Attachment>[]) a.sha256,
  };

  /// Remembers where the user saved a copy of [sha256] (for "open location").
  void setSavedCopy(String sha256, String path) {
    _db.execute('INSERT OR REPLACE INTO saved_copies (sha256, path) VALUES (?, ?)', [sha256, path]);
    _persist();
  }

  String? savedCopyPath(String sha256) {
    final rs = _db.select('SELECT path FROM saved_copies WHERE sha256 = ?', [sha256]);
    return rs.isEmpty ? null : rs.first['path'] as String;
  }

  // ---------------------------------------------------------------- conflicts

  List<NoteConflict> conflictsFor(String noteId) => _db
      .select('SELECT * FROM conflicts WHERE note_id = ? ORDER BY detected', [noteId])
      .map(_rowToConflict)
      .toList();

  List<NoteConflict> allConflicts() =>
      _db.select('SELECT * FROM conflicts ORDER BY detected').map(_rowToConflict).toList();

  int get conflictCount => _db.select('SELECT COUNT(*) AS c FROM conflicts').first['c'] as int;

  List<Attachment>? _conflictAttachments(String payload, String noteId) {
    final map = jsonDecode(payload) as Map<String, dynamic>;
    if (!map.containsKey('a')) return null;
    return [for (final a in map['a'] as List) Attachment.fromWire(a as Map<String, dynamic>, noteId: noteId)];
  }

  NoteConflict _rowToConflict(Row r) => NoteConflict(
        id: r['id'] as int,
        noteId: r['note_id'] as String,
        other: Note.fromWire(jsonDecode(r['payload'] as String) as Map<String, dynamic>),
        attachments: _conflictAttachments(r['payload'] as String, r['note_id'] as String),
        detectedAt: DateTime.fromMillisecondsSinceEpoch(r['detected'] as int),
      );

  /// Resolves a conflict. The decision becomes a new version which, when
  /// synced, also removes the conflict copy on other devices.
  void resolveConflict(int conflictId, ConflictChoice choice) {
    _tx(() {
      final rs = _db.select('SELECT * FROM conflicts WHERE id = ?', [conflictId]);
      if (rs.isEmpty) return;
      final c = _rowToConflict(rs.first);
      final cur = getNote(c.noteId)!;
      final dismissed = {..._dismissed(c.noteId), conflictKey(c.other)}.toList();
      final version = cur.version.merge(c.other.version).increment(deviceId);
      final now = _now();
      var next = cur.copyWith(version: version, updatedAt: now, lastDevice: deviceId);
      if (choice == ConflictChoice.takeOther) {
        next = c.other.copyWith(version: version, updatedAt: now, lastDevice: deviceId, deleted: false);
      }
      final seq = _appendLog(c.noteId, 'resolve', version, deviceId);
      _writeNote(next, seq, dismissed: dismissed);
      if (choice == ConflictChoice.takeOther && c.attachments != null) {
        _applyAttachments(RemoteNote(next, attachments: c.attachments!));
      }
      _db.execute('DELETE FROM conflicts WHERE id = ?', [conflictId]);

      if (choice == ConflictChoice.keepBoth) {
        final copy = Note(
          id: _uuid.v4(),
          title: '${c.other.displayTitle} (копия конфликта)',
          content: c.other.content,
          plainText: c.other.plainText,
          createdAt: now,
          updatedAt: now,
          version: VersionVector.empty.increment(deviceId),
          lastDevice: deviceId,
          kind: c.other.kind,
          folderId: c.other.folderId,
          important: c.other.important,
          archived: c.other.archived,
          trashedAt: c.other.trashedAt,
          position: c.other.position,
        );
        final s2 = _appendLog(copy.id, 'upsert', copy.version, deviceId);
        _writeNote(copy, s2, dismissed: const []);
        final files = c.attachments ?? attachmentsFor(cur.id);
        _applyAttachments(RemoteNote(copy, attachments: [for (final a in files)
          Attachment(id: _uuid.v4(), noteId: copy.id, name: a.name, mime: a.mime,
            size: a.size, sha256: a.sha256, createdAt: a.createdAt, displayName: a.displayName)]));
      }
    });
    _notify();
  }

  // ---------------------------------------------------------------- change log

  List<Map<String, Object?>> changeLog({int limit = 100}) => _db
      .select('SELECT * FROM change_log ORDER BY seq DESC LIMIT ?', [limit])
      .map((r) => Map<String, Object?>.from(r))
      .toList();

  /// Keeps the log bounded. Sync never relies on log rows (it uses note.seq),
  /// so pruning is safe.
  void pruneChangeLog({int keep = 5000}) {
    _db.execute(
      'DELETE FROM change_log WHERE seq <= (SELECT MAX(seq) FROM change_log) - ?',
      [keep],
    );
  }

  // ---------------------------------------------------------------- peers

  List<Peer> listPeers() =>
      _db.select('SELECT * FROM peers ORDER BY name').map(_rowToPeer).toList();

  Peer? getPeer(String deviceId) {
    final rs = _db.select('SELECT * FROM peers WHERE device_id = ?', [deviceId]);
    return rs.isEmpty ? null : _rowToPeer(rs.first);
  }

  Peer _rowToPeer(Row r) => Peer(
        deviceId: r['device_id'] as String,
        name: r['name'] as String,
        publicKey: base64Decode(r['public_key'] as String),
        pairedAt: DateTime.fromMillisecondsSinceEpoch(r['paired'] as int),
        lastSyncAt: r['last_sync'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(r['last_sync'] as int),
        lastAddress: r['addr'] as String?,
        lastPort: r['port'] as int?,
        recvCursor: r['recv_cursor'] as int,
      );

  void upsertPeer({
    required String deviceId,
    required String name,
    required List<int> publicKey,
  }) {
    _db.execute(
      'INSERT INTO peers (device_id, name, public_key, paired, recv_cursor) VALUES (?, ?, ?, ?, 0) '
      'ON CONFLICT(device_id) DO UPDATE SET name=excluded.name, public_key=excluded.public_key',
      [deviceId, name, base64Encode(publicKey), _now().millisecondsSinceEpoch],
    );
    _notify(notes: false);
  }

  void updatePeerSeen(String deviceId, {String? address, int? port, bool synced = false}) {
    _db.execute(
      'UPDATE peers SET addr = COALESCE(?, addr), port = COALESCE(?, port)'
      '${synced ? ', last_sync = ${_now().millisecondsSinceEpoch}' : ''} WHERE device_id = ?',
      [address, port, deviceId],
    );
    if (synced) _notify(notes: false);
  }

  void removePeer(String deviceId) {
    _db.execute('DELETE FROM peers WHERE device_id = ?', [deviceId]);
    _db.execute('DELETE FROM file_holders WHERE device_id = ?', [deviceId]);
    _notify(notes: false);
  }

  /// Replaces the set of files that [deviceId] reports as stored locally.
  void setFileHolders(String deviceId, Iterable<String> hashes) {
    _tx(() {
      _db.execute('DELETE FROM file_holders WHERE device_id = ?', [deviceId]);
      for (final h in hashes) {
        _db.execute('INSERT OR IGNORE INTO file_holders (sha256, device_id) VALUES (?, ?)', [h, deviceId]);
      }
    });
    _notify(notes: false);
  }

  /// Other paired devices that reported having the file [sha256].
  bool hasRemoteHolder(String sha256) =>
      _db.select('SELECT 1 FROM file_holders WHERE sha256 = ? LIMIT 1', [sha256]).isNotEmpty;

  // ---------------------------------------------------------------- settings

  String? getSetting(String key) {
    final rs = _db.select('SELECT value FROM settings WHERE key = ?', [key]);
    return rs.isEmpty ? null : rs.first['value'] as String?;
  }

  void setSetting(String key, String value) {
    if (getSetting(key) == value) return;
    _db.execute(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
      [key, value],
    );
    _persist();
  }
}

/// A page of outgoing changes. [lastSeq] is the cursor to acknowledge.
class ChangeBatch {
  final List<RemoteNote> notes;
  final int lastSeq;
  final bool done;
  const ChangeBatch(this.notes, this.lastSeq, this.done);
}

/// A note received over the wire plus conflict keys its author dismissed and
/// unresolved alternative versions the author still keeps.
class RemoteNote {
  final Note note;
  final List<String> dismissed;
  final List<Note> conflicts;
  final List<Attachment> attachments;
  final Map<String, List<Attachment>> conflictAttachments;
  const RemoteNote(
    this.note, {
    this.dismissed = const [],
    this.conflicts = const [],
    this.attachments = const [],
    this.conflictAttachments = const {},
  });
}
