import 'dart:io';

import '../widgets/note_list_marker.dart';
import 'note_preview_text.dart';
import '../widgets/overflow_title_hint.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../domain/attachment.dart';
import '../../domain/note.dart';
import '../attachments/attachment_service.dart';
import '../attachments/attachments_panel.dart';
import '../providers.dart';
import '../select_dot.dart';
import '../voice/voice_player.dart';

String formatShortDate(DateTime d) {
  final now = DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) {
    return DateFormat('HH:mm').format(d);
  }
  if (d.year == now.year) return DateFormat('d MMM', 'ru').format(d);
  return DateFormat('d.MM.yy').format(d);
}

class SearchField extends ConsumerStatefulWidget {
  final FocusNode? focusNode;
  const SearchField({super.key, this.focusNode});

  @override
  ConsumerState<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends ConsumerState<SearchField> {
  final _c = TextEditingController();

  @override
  void initState() {
    super.initState();
    _c.text = ref.read(searchQueryProvider);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 40,
      child: TextField(
        controller: _c,
        focusNode: widget.focusNode,
        onChanged: (v) {
          ref.read(searchQueryProvider.notifier).set(v);
          setState(() {});
        },
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Поиск или фильтр (Ctrl+F)',
          hintStyle: TextStyle(
            fontSize: 13,
            color: isDark ? const Color(0xFF64748B) : s.outline,
          ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          fillColor: s.surfaceContainerLow,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(
              color: isDark
                  ? const Color(0xFF2B3441)
                  : s.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(
              color: isDark
                  ? const Color(0xFF2B3441)
                  : s.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: s.primary, width: 1.5),
          ),
          prefixIcon: Icon(
            Icons.search,
            size: 20,
            color: isDark ? const Color(0xFF94A3B8) : s.onSurfaceVariant,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 36,
            minHeight: 36,
          ),
          suffixIcon: _c.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Очистить',
                  icon: const Icon(Icons.close, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  onPressed: () {
                    _c.clear();
                    ref.read(searchQueryProvider.notifier).set('');
                    setState(() {});
                  },
                ),
        ),
      ),
    );
  }
}

class NotesList extends ConsumerWidget {
  final String? selectedId;
  final ValueChanged<Note> onOpen;
  final void Function(Note, Offset)? onContextMenu;
  final bool large;

  /// Shows archived notes instead of the main list.
  final bool archived;

  /// Shows notes in the trash instead of the main list.
  final bool trashed;
  final double topInset;
  final bool filterBoard;
  final String? boardId;
  const NotesList({
    super.key,
    required this.onOpen,
    this.onContextMenu,
    this.selectedId,
    this.large = false,
    this.archived = false,
    this.trashed = false,
    this.topInset = 0,
    this.filterBoard = false,
    this.boardId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(searchQueryProvider);
    ref.watch(noteChangesProvider);
    final showFolderLabels = filterBoard
        ? boardId == null
        : ref.watch(folderSelectionProvider) == null;
    final folderNames =
        showFolderLabels &&
            ref.watch(foldersEnabledProvider) &&
            ref.watch(folderLabelsEnabledProvider)
        ? {for (final f in ref.watch(foldersProvider)) f.id: f.title}
        : null;
    final notes = filterBoard && query.trim().isEmpty
        ? ref.watch(boardNotesProvider(boardId))
        : ref.watch(
            trashed
                ? trashedNotesProvider
                : archived
                ? archivedNotesProvider
                : notesProvider,
          );
    final previewLines = ref.watch(previewLinesProvider);
    final voicePreview = ref.watch(voicePreviewProvider);
    final fontScale = ref.watch(noteFontSizeProvider).scale;
    final picked = ref.watch(selectionProvider);
    final manual =
        ref.watch(manualOrderProvider) &&
        !archived &&
        !trashed &&
        query.isEmpty &&
        (picked == null || Platform.isAndroid);
    if (notes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                query.isEmpty
                    ? (trashed
                          ? Icons.delete_outline
                          : archived
                          ? Icons.archive_outlined
                          : Icons.edit_note)
                    : Icons.search_off,
                size: 56,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                query.isNotEmpty
                    ? 'Ничего не найдено'
                    : trashed
                    ? 'Корзина пуста.'
                    : archived
                    ? 'Архив пуст.\nЗаметки сюда попадают через «В архив» в режиме выбора.'
                    : 'Заметок пока нет.\nНажмите «+», чтобы создать первую.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.outline),
              ),
            ],
          ),
        ),
      );
    }
    final attachmentCounts = ref.watch(attachmentCountsProvider);
    final economy =
        ref.watch(performanceModeProvider) == PerformanceMode.economy;
    Widget itemBuilder(BuildContext context, int i) {
      final n = notes[i];
      final inSelection = picked?.contains(n.id) ?? false;
      final selecting = picked != null;
      return NoteCard(
        key: ValueKey(n.id),
        note: n,
        attachmentCount: attachmentCounts[n.id] ?? 0,
        folderName: folderNames == null
            ? null
            : folderNames[n.folderId] ?? 'Без папки',
        voice: n.isVoice
            ? ref
                  .read(storeProvider)
                  .attachmentsFor(n.id)
                  .where((a) => a.mime.startsWith('audio/'))
                  .toList()
            : null,
        voiceService: ref.read(attachmentServiceProvider),
        selected: n.id == selectedId || inSelection,
        large: large,
        previewLines: previewLines,
        voicePreview: voicePreview,
        fontScale: fontScale,
        economy: economy,
        checked: selecting ? inSelection : null,
        onTap: () {
          if (selecting) {
            ref.read(selectionProvider.notifier).toggle(n.id);
          } else {
            onOpen(n);
          }
        },
        onLongPress: Platform.isAndroid && selecting && manual
            ? null
            : () => ref.read(selectionProvider.notifier).toggle(n.id),
        onCtrlTap: () => ref.read(selectionProvider.notifier).toggle(n.id),
        onContextMenu: selecting || onContextMenu == null
            ? null
            : (details) => onContextMenu!(n, details.globalPosition),
      );
    }

    if (manual) {
      final isDesktop = Platform.isWindows;
      return ReorderableListView.builder(
        padding: EdgeInsets.fromLTRB(16, 10 + topInset, 16, 100),
        itemCount: notes.length,
        buildDefaultDragHandles: false,
        proxyDecorator: economy
            ? (child, index, animation) => child
            : (child, index, animation) => AnimatedBuilder(
                animation: animation,
                builder: (context, child) {
                  final t = Curves.easeOut.transform(animation.value);
                  return Transform.scale(
                    scale: 1 + 0.02 * t,
                    child: Material(
                      type: MaterialType.transparency,
                      elevation: 0,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.28 * t),
                              blurRadius: 18 * t,
                              offset: Offset(0, 6 * t),
                            ),
                          ],
                        ),
                        child: child,
                      ),
                    ),
                  );
                },
                child: child,
              ),
        onReorderItem: (from, to) {
          final ids = notes.map((n) => n.id).toList();
          ids.insert(to, ids.removeAt(from));
          ref.read(storeProvider).setOrder(ids);
        },
        itemBuilder: (context, i) => RepaintBoundary(
          key: ValueKey(notes[i].id),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: isDesktop
                ? ReorderableDragStartListener(
                    index: i,
                    child: itemBuilder(context, i),
                  )
                : picked == null
                ? itemBuilder(context, i)
                : ReorderableDelayedDragStartListener(
                    index: i,
                    child: itemBuilder(context, i),
                  ),
          ),
        ),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(16, 10 + topInset, 16, 100),
      itemCount: notes.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) =>
          RepaintBoundary(child: itemBuilder(context, i)),
    );
  }
}

class NoteCard extends StatelessWidget {
  final String? folderName;
  final Note note;

  /// Recordings of a voice note, played by the card's mini player. Null for text notes.
  final List<Attachment>? voice;
  final AttachmentService? voiceService;
  final bool selected;
  final bool large;
  final PreviewLines previewLines;
  final int attachmentCount;
  final VoicePreview voicePreview;
  final double fontScale;
  final bool economy;

  /// Null when selection mode is off; otherwise whether the card is checked.
  final bool? checked;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onCtrlTap;
  final GestureTapDownCallback? onContextMenu;

  const NoteCard({
    super.key,
    this.attachmentCount = 0,
    this.folderName,
    required this.note,
    this.voice,
    this.voiceService,
    required this.onTap,
    this.selected = false,
    this.large = false,
    this.previewLines = PreviewLines.two,
    this.voicePreview = VoicePreview.all,
    this.fontScale = 1.0,
    this.checked,
    this.economy = false,
    this.onLongPress,
    this.onCtrlTap,
    this.onContextMenu,
  });

  @override
  Widget build(BuildContext context) {
    return _ParsedNotePreview(
      note: note,
      builder: (context, parsedLines) {
        final s = Theme.of(context).colorScheme;
        final t = Theme.of(context).textTheme;
        final lines = parsedLines
            .where(
              (l) => l.text.isNotEmpty && l.attributes['code-block'] == null,
            )
            .toList();
        final titleLines = List<NoteLine>.of(lines);
        if (note.title.trim().isEmpty && lines.isNotEmpty) lines.removeAt(0);
        final limit = previewLines.lines < 0
            ? lines.length
            : previewLines.lines;
        final shown = previewLines == PreviewLines.titleOnly
            ? <NoteLine>[]
            : lines.take(limit).toList();
        final orderedNumbers = <NoteLine, int>{};
        var orderedCount = 0;
        for (final line in shown) {
          if (line.kind == 'ordered') orderedNumbers[line] = ++orderedCount;
        }
        final checkItems = lines
            .where((l) => l.kind == 'checked' || l.kind == 'unchecked')
            .toList();
        final doneCount = checkItems.where((l) => l.kind == 'checked').length;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final bodyStyle = t.bodyMedium?.copyWith(
          color: isDark ? const Color(0xFF94A3B8) : s.onSurfaceVariant,
          fontSize: 14 * fontScale,
          height: 1.35,
        );
        final hasCode = parsedLines.any(
          (line) => line.attributes['code-block'] != null,
        );
        final hasFooter =
            attachmentCount > 0 ||
            note.important ||
            (checkItems.isNotEmpty && previewLines != PreviewLines.titleOnly) ||
            folderName != null;
        const warmAmber = Color(0xFFF59E0B);
        const amberText = Color(0xFFFBBF24);
        final selectedBorderColor = const Color(0xFF3B82F6);
        final selectedBg = isDark
            ? const Color(0xFF1E293B)
            : Color.alphaBlend(
                selectedBorderColor.withValues(alpha: 0.08),
                Colors.white,
              );
        final background = note.important
            ? Color.alphaBlend(
                warmAmber.withValues(alpha: isDark ? 0.08 : 0.06),
                s.surfaceContainerLow,
              )
            : null;

        final cardBorder = selected
            ? Border.all(color: selectedBorderColor, width: 1.5)
            : (note.important
                  ? Border.all(
                      color: warmAmber.withValues(alpha: 0.35),
                      width: 1.0,
                    )
                  : (economy
                        ? null
                        : Border.all(
                            color: isDark
                                ? const Color(0xFF2B3441)
                                : s.outlineVariant.withValues(alpha: 0.5),
                          )));

        return Card(
          color: selected ? selectedBg : background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: cardBorder,
            ),
            foregroundDecoration: selected
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: const Border(
                      left: BorderSide(color: Color(0xFF3B82F6), width: 3.5),
                    ),
                  )
                : null,
            child: InkWell(
              splashFactory: economy ? NoSplash.splashFactory : null,
              overlayColor: economy
                  ? WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.focused)
                          ? s.primary.withValues(alpha: 0.12)
                          : Colors.transparent,
                    )
                  : null,
              onTap: () {
                if (onCtrlTap != null &&
                    HardwareKeyboard.instance.isControlPressed) {
                  onCtrlTap!();
                } else {
                  onTap();
                }
              },
              onLongPress: onLongPress,
              onSecondaryTapDown: onContextMenu,
              child: Padding(
                padding: EdgeInsets.all(large ? 18 : 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (checked != null) ...[
                          SelectDot(checked: checked!),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: OverflowTitleHint(
                            title: note.title.trim().isNotEmpty
                                ? note.title
                                : titleLines.any(
                                    (line) => line.text.trim().isNotEmpty,
                                  )
                                ? titleLines
                                      .firstWhere(
                                        (line) => line.text.trim().isNotEmpty,
                                      )
                                      .text
                                : 'Без названия',
                            style: (large ? t.titleMedium : t.titleSmall)
                                ?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? const Color(0xFFF1F5F9)
                                      : null,
                                  fontSize:
                                      (large
                                          ? t.titleMedium?.fontSize
                                          : t.titleSmall?.fontSize)! *
                                      fontScale,
                                ),
                            child:
                                note.title.trim().isEmpty &&
                                    titleLines.any(
                                      (line) => line.text.trim().isNotEmpty,
                                    )
                                ? NotePreviewText(
                                    line: titleLines.firstWhere(
                                      (line) => line.text.trim().isNotEmpty,
                                    ),
                                    style:
                                        (large ? t.titleMedium : t.titleSmall)
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: isDark
                                                  ? const Color(0xFFF1F5F9)
                                                  : null,
                                              fontSize:
                                                  (large
                                                      ? t.titleMedium?.fontSize
                                                      : t
                                                            .titleSmall
                                                            ?.fontSize)! *
                                                  fontScale,
                                            ),
                                  )
                                : Text(
                                    note.title.trim().isEmpty && hasCode
                                        ? 'Без названия'
                                        : note.displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        (large ? t.titleMedium : t.titleSmall)
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: isDark
                                                  ? const Color(0xFFF1F5F9)
                                                  : null,
                                              fontSize:
                                                  (large
                                                      ? t.titleMedium?.fontSize
                                                      : t
                                                            .titleSmall
                                                            ?.fontSize)! *
                                                  fontScale,
                                            ),
                                  ),
                          ),
                        ),
                        if (note.important) ...[
                          SizedBox(width: 6 * fontScale),
                          Icon(
                            Icons.star,
                            size: 16 * fontScale,
                            color: warmAmber,
                          ),
                        ],
                        if (note.hasConflict)
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Tooltip(
                              message: 'Конфликт версий',
                              child: Icon(
                                Icons.call_split,
                                size: 18 * fontScale,
                                color: s.error,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (shown.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      for (final l in shown)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (l.kind == 'checked' ||
                                  l.kind == 'unchecked' ||
                                  l.kind == 'bullet')
                                NoteListMarker(
                                  kind: l.kind,
                                  fontSize: (Theme.of(context).platform == TargetPlatform.android
                                      ? NoteListMarker.editorFontSize : 14) * fontScale,
                                  lineHeight: Theme.of(context).platform == TargetPlatform.android
                                      ? 1.5 : bodyStyle?.height ?? 1.35,
                                )
                              else if (l.kind == 'ordered') ...[
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: Text(
                                    '${orderedNumbers[l]}.',
                                    style: bodyStyle,
                                  ),
                                ),
                              ],
                              Expanded(
                                child: NotePreviewText(
                                  line: l,
                                  style: Theme.of(context).platform == TargetPlatform.android &&
                                          (l.kind == 'checked' || l.kind == 'unchecked' || l.kind == 'bullet')
                                      ? bodyStyle?.copyWith(
                                          fontSize: NoteListMarker.editorFontSize * fontScale,
                                          height: 1.5,
                                        )
                                      : bodyStyle,
                                  unlimited: previewLines.lines < 0,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    if (previewLines.lines >= 0 && lines.length > shown.length)
                      Padding(
                        padding: EdgeInsets.only(top: 2 * fontScale),
                        child: Tooltip(
                          message: 'В заметке есть продолжение',
                          child: Semantics(
                            label: 'В заметке есть продолжение',
                            child: Icon(
                              Icons.more_horiz,
                              size: 20 * fontScale,
                              color: s.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    if (note.isVoice && voice != null && voice!.isNotEmpty) ...[
                      SizedBox(height: 8 * fontScale),
                      for (final a in voice!.take(voicePreview.count))
                        Padding(
                          padding: EdgeInsets.only(bottom: 6 * fontScale),
                          child: VoicePlayer(
                            attachment: a,
                            svc: voiceService!,
                            remoteHeld: false,
                            compact: true,
                            fontScale: fontScale,
                          ),
                        ),
                      if (voice!.length > voicePreview.count)
                        Text(
                          voicePreview.count == 0
                              ? 'Записей: ${voice!.length}'
                              : 'Ещё записей: ${voice!.length - voicePreview.count}',
                          style: t.bodySmall?.copyWith(
                            color: s.onSurfaceVariant,
                            fontSize: (t.bodySmall?.fontSize ?? 12) * fontScale,
                          ),
                        ),
                    ] else if (note.isVoice) ...[
                      SizedBox(height: 4 * fontScale),
                      Row(
                        children: [
                          Icon(
                            Icons.mic,
                            size: 14 * fontScale,
                            color: s.outline,
                          ),
                          SizedBox(width: 4 * fontScale),
                          Text(
                            'Голосовая заметка',
                            style: t.labelSmall?.copyWith(
                              color: s.outline,
                              fontSize:
                                  (t.labelSmall?.fontSize ?? 11) * fontScale,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (hasCode) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: EdgeInsets.symmetric(
                          horizontal: 8 * fontScale,
                          vertical: 4 * fontScale,
                        ),
                        decoration: BoxDecoration(
                          color: s.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: s.outlineVariant),
                        ),
                        child: Text(
                          'Есть программный код',
                          textAlign: TextAlign.center,
                          style: t.labelSmall?.copyWith(
                            color: s.onSurfaceVariant,
                            fontSize:
                                (t.labelSmall?.fontSize ?? 11) * fontScale,
                          ),
                        ),
                      ),
                    ],
                    if (hasFooter) ...[
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (attachmentCount > 0) ...[
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: 5 * fontScale,
                                vertical: 1.5 * fontScale,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    (isDark
                                            ? const Color(0xFF2B3441)
                                            : s.surfaceContainerHighest)
                                        .withValues(alpha: 0.5),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.attach_file,
                                    size: 14 * fontScale,
                                    color: isDark
                                        ? const Color(0xFF94A3B8)
                                        : s.outline,
                                  ),
                                  SizedBox(width: 2 * fontScale),
                                  Text(
                                    '$attachmentCount',
                                    style: t.labelSmall?.copyWith(
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : s.outline,
                                      fontSize: 10 * fontScale,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (note.important) ...[
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: 5 * fontScale,
                                vertical: 1.5 * fontScale,
                              ),
                              decoration: BoxDecoration(
                                color: warmAmber.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'ВАЖНОЕ',
                                style: t.labelSmall?.copyWith(
                                  color: amberText,
                                  fontSize: 10 * fontScale,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (checkItems.isNotEmpty &&
                              previewLines != PreviewLines.titleOnly) ...[
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: 5 * fontScale,
                                vertical: 1.5 * fontScale,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    (isDark
                                            ? const Color(0xFF2B3441)
                                            : s.surfaceContainerHighest)
                                        .withValues(alpha: 0.5),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.checklist,
                                    size: 14 * fontScale,
                                    color: isDark
                                        ? const Color(0xFF94A3B8)
                                        : s.outline,
                                  ),
                                  SizedBox(width: 3 * fontScale),
                                  Text(
                                    '$doneCount/${checkItems.length}',
                                    style: t.labelSmall?.copyWith(
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : s.outline,
                                      fontSize: 10 * fontScale,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          const Spacer(),
                          if (folderName != null)
                            Flexible(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 6 * fontScale,
                                    vertical: 1.5 * fontScale,
                                  ),
                                  decoration: BoxDecoration(
                                    color:
                                        (isDark
                                                ? const Color(0xFF2B3441)
                                                : s.surfaceContainerHighest)
                                            .withValues(alpha: 0.4),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    folderName!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.right,
                                    style: t.labelSmall?.copyWith(
                                      color: isDark
                                          ? const Color(0xFF64748B)
                                          : s.outline,
                                      fontSize: 10 * fontScale,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Cache only while this card is mounted. Metadata changes and inherited theme
/// changes do not invalidate document parsing; source text changes always do,
/// even when a sync/import preserves the note's timestamp.
class _ParsedNotePreview extends StatefulWidget {
  final Note note;
  final Widget Function(BuildContext, List<NoteLine>) builder;
  const _ParsedNotePreview({required this.note, required this.builder});

  @override
  State<_ParsedNotePreview> createState() => _ParsedNotePreviewState();
}

class _ParsedNotePreviewState extends State<_ParsedNotePreview> {
  late List<NoteLine> _lines;

  @override
  void initState() {
    super.initState();
    _parse();
  }

  void _parse() =>
      _lines = noteLines(widget.note.content, widget.note.plainText);

  @override
  void didUpdateWidget(_ParsedNotePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note.content != widget.note.content ||
        oldWidget.note.plainText != widget.note.plainText) {
      _parse();
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _lines);
}
