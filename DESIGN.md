# NoteVibe design contract

## Карточка заметки

- `noteFontSizeProvider` is the single source of truth for the note list scale.
- Every note-card text and metadata label (title, preview, date, important,
  folder, checklist, voice and code labels) must apply `fontScale`.
- Every note-card icon and visual marker must apply the same scale. Fixed
  touch targets may stay accessible, but their icon must scale inside them.
- Spacing belonging to scaled metadata follows the same scale; card padding
  and hit areas remain accessible and must not become smaller than 44 logical px.
- Folder labels are shown only in the all-notes board and use the date color.
- Dependent folder settings remain visually grouped and disabled when folders
  are disabled.

New note-card UI requires widget coverage at at least the normal and maximum
font sizes, plus an overflow test on 320 px and 1280 px layouts.
