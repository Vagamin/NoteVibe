import 'note.dart';
import 'attachment.dart';

/// An alternative version of a note that lost automatic conflict resolution.
/// It is kept until the user decides what to do with it.
class NoteConflict {
  final int id;
  final String noteId;

  /// The alternative (non-winning) version.
  final Note other;
  /// Null for historical conflicts that did not store attachment metadata.
  final List<Attachment>? attachments;
  final DateTime detectedAt;

  const NoteConflict({
    required this.id,
    required this.noteId,
    required this.other,
    this.attachments,
    required this.detectedAt,
  });
}

enum ConflictChoice {
  /// Keep the current (winning) version and drop the alternative.
  keepCurrent,

  /// Replace the current version with the alternative.
  takeOther,

  /// Keep current and save the alternative as a separate new note.
  keepBoth,
}
