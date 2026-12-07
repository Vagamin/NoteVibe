import 'dart:convert';

import 'version_vector.dart';

/// Empty Quill document in Delta JSON form.
const emptyDeltaJson = '[{"insert":"\\n"}]';

/// Validate a stored document, not an editing delta (retain/delete operations
/// need a base document and must never be accepted as standalone contents).
/// Unknown formatting and embed types are preserved for forward compatibility.
void validateDocumentDelta(String content) {
  final document = jsonDecode(content);
  if (document is! List) throw const FormatException('Содержимое заметки должно быть списком операций Delta');
  for (final operation in document) {
    if (operation is! Map<String, dynamic> || !operation.containsKey('insert') ||
        operation.containsKey('retain') || operation.containsKey('delete')) {
      throw const FormatException('Недопустимая операция документа Delta');
    }
    final insert = operation['insert'];
    if (insert is! String && (insert is! Map<String, dynamic> || insert.length != 1)) {
      throw const FormatException('Вставка Delta должна содержать текст или один объект');
    }
    final attributes = operation['attributes'];
    if (attributes != null && attributes is! Map<String, dynamic>) {
      throw const FormatException('Атрибуты Delta должны быть объектом');
    }
  }
}

/// One line of a note as shown in the list preview.
class NoteLine {
  final String text;

  /// `plain`, `bullet`, `unchecked` or `checked`.
  final String kind;
  final List<NoteRun> runs;
  final Map<String, dynamic> attributes;
  const NoteLine(this.text, this.kind, {this.runs = const [], this.attributes = const {}});
}

class NoteRun {
  final String text;
  final Map<String, dynamic> attributes;
  const NoteRun(this.text, this.attributes);
}

/// Splits Quill Delta JSON, retaining inline formatting and block attributes.
/// Falls back to [plainText] if the Delta cannot be read.
List<NoteLine> noteLines(String deltaJson, String plainText) {
  try {
    final ops = jsonDecode(deltaJson) as List;
    final lines = <NoteLine>[];
    final buf = StringBuffer();
    final runs = <NoteRun>[];
    for (final op in ops) {
      if (op is! Map) continue;
      final insert = op['insert'];
      if (insert is! String) continue;
      final attrs = op['attributes'] is Map ? Map<String, dynamic>.from(op['attributes'] as Map) : <String, dynamic>{};
      void append(String text) {
        if (text.isEmpty) return;
        buf.write(text);
        runs.add(NoteRun(text, attrs));
      }
      var start = 0;
      while (true) {
        final nl = insert.indexOf('\n', start);
        if (nl < 0) {
          append(insert.substring(start));
          break;
        }
        append(insert.substring(start, nl));
        final list = attrs['list'];
        final kind = switch (list) {
          'checked' => 'checked',
          'unchecked' => 'unchecked',
          'bullet' => 'bullet',
          'ordered' => 'ordered',
          _ => 'plain',
        };
        lines.add(NoteLine(buf.toString(), kind, runs: List.of(runs), attributes: attrs));
        buf.clear();
        runs.clear();
        start = nl + 1;
      }
    }
    if (buf.isNotEmpty) lines.add(NoteLine(buf.toString(), 'plain', runs: List.of(runs)));
    return lines;
  } catch (_) {
    return [for (final l in plainText.split('\n')) NoteLine(l.trim(), 'plain')];
  }
}

class Note {
  final String id;
  final String title;

  /// Quill Delta serialized as JSON.
  final String content;

  /// Plain-text projection of [content], used for search and previews.
  final String plainText;
  final DateTime createdAt;
  final DateTime updatedAt;
  final VersionVector version;

  /// Device that produced this version.
  final String lastDevice;
  final bool deleted;

  /// User marked the note as important (shown on top, highlighted).
  final bool important;

  /// Moved to the archive: hidden from the main list, kept for reading.
  final bool archived;

  /// When the note was moved to the trash; null when it is not in the trash.
  final DateTime? trashedAt;

  /// Place in the manual order: smaller values are higher in the list.
  final int position;

  /// `text` for a usual note, `voice` for a note made of voice recordings.
  final String kind;
  final String? folderId;

  /// Computed: there are unresolved conflicting versions for this note.
  final bool hasConflict;

  const Note({
    required this.id,
    required this.title,
    required this.content,
    required this.plainText,
    required this.createdAt,
    required this.updatedAt,
    required this.version,
    required this.lastDevice,
    this.deleted = false,
    this.important = false,
    this.archived = false,
    this.trashedAt,
    this.position = 0,
    this.kind = 'text',
    this.folderId,
    this.hasConflict = false,
  });

  bool get isVoice => kind == 'voice';

  Note copyWith({
    String? title,
    String? content,
    String? plainText,
    DateTime? updatedAt,
    VersionVector? version,
    String? lastDevice,
    bool? deleted,
    bool? important,
    bool? archived,
    DateTime? trashedAt,
    bool clearTrashed = false,
    int? position,
    String? kind,
    String? folderId,
    bool clearFolder = false,
    bool? hasConflict,
  }) =>
      Note(
        id: id,
        title: title ?? this.title,
        content: content ?? this.content,
        plainText: plainText ?? this.plainText,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        version: version ?? this.version,
        lastDevice: lastDevice ?? this.lastDevice,
        deleted: deleted ?? this.deleted,
        important: important ?? this.important,
        archived: archived ?? this.archived,
        trashedAt: clearTrashed ? null : (trashedAt ?? this.trashedAt),
        position: position ?? this.position,
        kind: kind ?? this.kind,
        folderId: clearFolder ? null : folderId ?? this.folderId,
        hasConflict: hasConflict ?? this.hasConflict,
      );

  /// Whether user-visible data is identical (ignores metadata).
  bool sameDataAs(Note other) =>
      title == other.title &&
      content == other.content &&
      deleted == other.deleted &&
      important == other.important &&
      archived == other.archived &&
      (trashedAt == null) == (other.trashedAt == null) &&
      kind == other.kind && folderId == other.folderId;

  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    final firstLine = plainText.trim().split('\n').first.trim();
    return firstLine.isEmpty ? 'Без названия' : firstLine;
  }

  Map<String, dynamic> toWire() => {
        'id': id,
        'title': title,
        'content': content,
        'plain': plainText,
        'created': createdAt.millisecondsSinceEpoch,
        'updated': updatedAt.millisecondsSinceEpoch,
        'vv': version.toJson(),
        'dev': lastDevice,
        'del': deleted,
        'imp': important,
        'arc': archived,
        'trs': trashedAt?.millisecondsSinceEpoch ?? 0,
        'pos': position,
        'knd': kind,
        'fld': folderId,
      };

  static Note fromWire(Map<String, dynamic> m) {
    final content = m['content'] as String? ?? emptyDeltaJson;
    validateDocumentDelta(content);
    final trs = (m['trs'] as num?)?.toInt() ?? 0;
    return Note(
      id: m['id'] as String,
      title: m['title'] as String? ?? '',
      content: content,
      plainText: m['plain'] as String? ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch((m['created'] as num).toInt()),
      updatedAt: DateTime.fromMillisecondsSinceEpoch((m['updated'] as num).toInt()),
      version: VersionVector.fromJson(m['vv']),
      lastDevice: m['dev'] as String? ?? '',
      deleted: m['del'] as bool? ?? false,
      important: m['imp'] as bool? ?? false,
      archived: m['arc'] as bool? ?? false,
      trashedAt: trs == 0 ? null : DateTime.fromMillisecondsSinceEpoch(trs),
      position: (m['pos'] as num?)?.toInt() ?? 0,
      kind: m['knd'] as String? ?? 'text',
      folderId: m['fld'] as String?,
    );
  }

  @override
  String toString() => 'Note($id, "$title", $version, deleted=$deleted)';
}
