import '../widgets/rounded_popup_menu_item.dart';
import '../notes_list/folder_picker.dart';
import '../notes_list/folder_transition.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/note.dart';
import '../../sync/sync_service.dart';
import '../archive/archive_screen.dart';
import '../conflicts/conflict_screen.dart';
import '../devices/devices_screen.dart';
import '../editor/note_editor.dart';
import '../notes_list/notes_list.dart';
import '../providers.dart';
import '../settings/settings_screen.dart';
import '../theme/app_theme.dart';
import '../trash/trash_screen.dart';
import '../widgets/sync_status_chip.dart';
import '../widgets/transfers_button.dart';
import '../widgets/note_info_button.dart';
import '../widgets/reminder_button.dart';
import '../widgets/update_banner.dart';
import '../widgets/notevibe_heading.dart';
import '../transfer/transfer_screen.dart';
import 'dart:io';
import '../attachments/attachments_panel.dart';
import '../../update/update_service.dart';
import '../../app_version.dart';

/// Adaptive root: list + editor side-by-side on wide screens,
/// list -> editor navigation on phones.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});
  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with WidgetsBindingObserver {
  void _stepBoard(int delta) {
    if (ref.read(selectionProvider) != null) return;
    final ids = boardIds(ref.read(storeProvider));
    final index = ids.indexOf(ref.read(folderSelectionProvider));
    ref.read(folderSelectionProvider.notifier).select(ids[((index < 0 ? 0 : index) + delta) % ids.length]);
  }
  final _searchFocus = FocusNode();
  bool _searchVisible = false;

  void _openSearch() {
    setState(() => _searchVisible = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchFocus.unfocus();
    ref.read(searchQueryProvider.notifier).set('');
    setState(() => _searchVisible = false);
  }
  bool _checkingUpdate = false;
  String? _notifiedVersion;
  String? _availableUpdate;
  Release? _availableRelease;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUpdate();
      _openReminder();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (ref.read(servicesProvider).mobileLocked) return;
      _openReminder();
      ref.read(syncProvider).wakeUp();
      _checkUpdate();
    }
  }

  Future<void> _openReminder() async {
    if (!Platform.isAndroid) return;
    try {
      final id = await reminderChannel.invokeMethod<String>('reminderOpenNote');
      if (id == null || !mounted) return;
      final note = ref.read(storeProvider).getNote(id);
      if (note == null || note.deleted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Заметка больше недоступна')));
        return;
      }
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => MobileEditorPage(noteId: id)));
    } catch (_) { /* A notification must not interrupt startup. */ }
  }

  Future<void> _checkUpdate() async {
    if (!mounted || _checkingUpdate || ref.read(servicesProvider).mobileLocked) return;
    final store = ref.read(storeProvider);
    if (store.getSetting('updates_auto') == 'false') return;
    final last = int.tryParse(store.getSetting('updates_last_check') ?? '') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!UpdateService.demo && now - last < const Duration(minutes: 5).inMilliseconds) return;
    _checkingUpdate = true;
    store.setSetting('updates_last_check', '$now');
    try {
      final release = await UpdateService.fetchLatest().timeout(const Duration(seconds: 20));
      if (!mounted || store.getSetting('updates_auto') == 'false' || !UpdateService.isNewer(release.version, appReleaseVersion) || _notifiedVersion == release.version) return;
      _notifiedVersion = release.version;
      setState(() { _availableUpdate = release.version; _availableRelease = release; });
    } catch (_) {
      // A failed background check must not interrupt editing or offline use.
    } finally {
      _checkingUpdate = false;
    }
  }

  void _newNote(bool wide) {
    ref.read(searchQueryProvider.notifier).set('');
    final folder = ref.read(storeProvider).getSetting('folders_enabled') == 'false' ? null : ref.read(folderSelectionProvider);
    final n = ref.read(storeProvider).createNote(folderId: folder == '' ? null : folder);
    _open(n, wide);
  }

  void _newVoiceNote(bool wide) {
    ref.read(searchQueryProvider.notifier).set('');
    final folder = ref.read(storeProvider).getSetting('folders_enabled') == 'false' ? null : ref.read(folderSelectionProvider);
    final n = ref.read(storeProvider).createNote(kind: 'voice', folderId: folder == '' ? null : folder);
    _open(n, wide);
  }

  void _open(Note n, bool wide) {
    if (wide) {
      ref.read(selectedNoteProvider.notifier).select(n.id);
    } else {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => MobileEditorPage(noteId: n.id)));
    }
  }

  void _onStatusTap(SyncStatus s) {
    if (s.state == SyncState.conflict) {
      openConflicts(context);
    } else {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const DevicesScreen()));
    }
  }

  void _bulkArchive(Set<String> ids) {
    ref.read(storeProvider).setArchived(ids, true);
    ref.read(selectionProvider.notifier).clear();
  }

  void _bulkImportant(Set<String> ids) {
    final store = ref.read(storeProvider);
    final allImportant = ids.every((id) => store.getNote(id)?.important ?? false);
    store.setImportantBatch(ids, !allImportant);
    ref.read(selectionProvider.notifier).clear();
  }

  Future<void> _bulkDelete(Set<String> ids) async {
    final store = ref.read(storeProvider);
    final toTrash = store.trashDays != 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(toTrash ? 'В корзину (${ids.length})?' : 'Удалить заметки (${ids.length})?'),
        content: Text(toTrash
            ? 'Заметки попадут в корзину и удалятся автоматически по сроку из настроек.'
            : 'Заметки будут удалены на всех синхронизированных устройствах.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(toTrash ? 'В корзину' : 'Удалить')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final selectedNote = ref.read(selectedNoteProvider);
    store.removeNotes(ids);
    if (selectedNote != null && ids.contains(selectedNote)) {
      ref.read(selectedNoteProvider.notifier).select(null);
    }
    ref.read(selectionProvider.notifier).clear();
  }

  Future<void> _noteMenu(Note note, Offset position) async {
    final theme = Theme.of(context);
    final overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final point = overlay.globalToLocal(position);
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromSize(point & Size.zero, overlay.size),
      constraints: const BoxConstraints(minWidth: 248, maxWidth: 360),
      menuPadding: const EdgeInsets.all(8),
      color: theme.cardTheme.color,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.colorScheme.outlineVariant)),
      items: [
        RoundedPopupMenuItem(value: 'delete', child: _HomeMenuLabel(icon: Icons.delete_outline,
          text: ref.read(storeProvider).trashDays == 0 ? 'Удалить заметку…' : 'Удалить заметку в корзину')),
        const RoundedPopupMenuItem(value: 'archive', child: _HomeMenuLabel(icon: Icons.archive_outlined, text: 'Отправить в архив')),
        if (ref.read(foldersEnabledProvider))
          const RoundedPopupMenuItem(value: 'move', child: _HomeMenuLabel(icon: Icons.drive_file_move_outlined, text: 'Переместить в папку…')),
      ],
    );
    if (!mounted || action == null) return;
    final current = ref.read(storeProvider).getNote(note.id);
    if (current == null || current.deleted || current.trashedAt != null || current.archived) return;
    switch (action) {
      case 'delete':
        await _bulkDelete({note.id});
      case 'archive':
        _bulkArchive({note.id});
        if (ref.read(selectedNoteProvider) == note.id) ref.read(selectedNoteProvider.notifier).select(null);
      case 'move':
        await FolderPicker.moveNote(context, ref, current);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= kWideLayout;
    final sync = ref.watch(syncProvider);
    final status = ref.watch(syncStatusProvider).value ?? sync.currentStatus;
    final selected = ref.watch(selectedNoteProvider);
    final selecting = ref.watch(selectionProvider);
    final desktop = defaultTargetPlatform == TargetPlatform.windows;
    final desktopFolders = desktop && ref.watch(foldersEnabledProvider);
    final desktopBoard = desktopFolders && selecting == null && ref.watch(searchQueryProvider).trim().isEmpty;
    final board = desktopBoard ? ref.watch(folderSelectionProvider) : null;
    final animateFolders = desktopBoard && ref.watch(performanceModeProvider) != PerformanceMode.economy &&
        !MediaQuery.disableAnimationsOf(context);
    final transferSelecting = ref.watch(transferSelectionProvider);

    final actions = <Widget>[
      if (wide) IconButton(
        tooltip: 'Разовая передача',
        icon: const Icon(Icons.qr_code_2),
        onPressed: () => showTransferMenu(context, ref),
      ),
      IconButton(
        tooltip: _searchVisible ? 'Закрыть поиск' : 'Поиск заметок',
        icon: Icon(_searchVisible ? Icons.close : Icons.search),
        onPressed: _searchVisible ? _closeSearch : _openSearch,
      ),
      if (wide) ...[
      if (selecting == null)
        IconButton(
          tooltip: 'Выбрать заметки',
          icon: const Icon(Icons.checklist),
          onPressed: () => ref.read(selectionProvider.notifier).start(),
        ),
      IconButton(
        tooltip: 'Архив',
        icon: const Icon(Icons.archive_outlined),
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ArchiveScreen())),
      ),
      IconButton(
        tooltip: 'Корзина',
        icon: const Icon(Icons.delete_outline),
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TrashScreen())),
      ),
      const SizedBox(width: 8),
      ] else ...[
        SyncStatusChip(status: status, compact: true, onTap: () => _onStatusTap(status)),
        const TransfersButton(),
        PopupMenuButton<String>(
          tooltip: 'Меню',
          position: PopupMenuPosition.under,
          offset: const Offset(-8, 8),
          constraints: const BoxConstraints(minWidth: 224, maxWidth: 280),
          menuPadding: const EdgeInsets.all(8),
          color: Theme.of(context).cardTheme.color,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.black.withValues(alpha: 0.16),
          elevation: 6,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          popUpAnimationStyle: const AnimationStyle(
            duration: Duration(milliseconds: 280),
            reverseDuration: Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
          onSelected: (value) {
            final Widget page = switch (value) {
              'archive' => const ArchiveScreen(),
              'trash' => const TrashScreen(),
              'devices' => const DevicesScreen(),
              _ => const SettingsScreen(),
            };
            Navigator.push(context, MaterialPageRoute(builder: (_) => page));
          },
          itemBuilder: (_) => const [
            RoundedPopupMenuItem(value: 'archive', child: _HomeMenuLabel(icon: Icons.archive_outlined, text: 'Архив')),
            RoundedPopupMenuItem(value: 'trash', child: _HomeMenuLabel(icon: Icons.delete_outline, text: 'Корзина')),
            RoundedPopupMenuItem(value: 'devices', child: _HomeMenuLabel(icon: Icons.devices_outlined, text: 'Устройства')),
            RoundedPopupMenuItem(value: 'settings', child: _HomeMenuLabel(icon: Icons.settings_outlined, text: 'Настройки')),
          ],
        ),
      ],
      if (wide) ...[
      SyncStatusChip(status: status, compact: !wide, onTap: () => _onStatusTap(status)),
      const TransfersButton(),
      const SizedBox(width: 8),
      IconButton(
        tooltip: 'Устройства',
        icon: const Icon(Icons.devices_outlined),
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DevicesScreen())),
      ),
      IconButton(
        tooltip: 'Настройки',
        icon: const Icon(Icons.settings_outlined),
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
      ),
      const SizedBox(width: 8),
      ],
    ];

    final listPane = Column(children: [
      if (selecting != null) const FolderPicker(),
      if (wide && selecting == null) Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Row(children: [
          Expanded(child: SizedBox(height: 40, child: FilledButton.icon(
            style: FilledButton.styleFrom(fixedSize: const Size.fromHeight(40),
              visualDensity: VisualDensity.standard, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            onPressed: () => _newNote(true),
            icon: const Icon(Icons.add), label: const Text('Новая заметка')))),
          const SizedBox(width: 8),
          Tooltip(message: 'Новая голосовая заметка', child: SizedBox.square(dimension: 40,
            child: FilledButton(
              style: FilledButton.styleFrom(fixedSize: const Size(40, 40), minimumSize: const Size(40, 40), padding: EdgeInsets.zero,
                visualDensity: VisualDensity.standard, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              onPressed: () => _newVoiceNote(true), child: const Icon(Icons.mic)))),
        ]),
      ),
      Expanded(
        child: !desktop && !wide && ref.watch(foldersEnabledProvider) &&
            selecting == null && ref.watch(searchQueryProvider).trim().isEmpty
          ? BoardNotesPager(onOpen: (n) => _open(n, false))
          : FolderTransition(
               board: board,
               boards: desktopBoard ? boardIds(ref.watch(storeProvider), folders: ref.watch(foldersProvider)) : const [],
              enabled: animateFolders,
               child: NotesList(
                 key: desktopBoard ? PageStorageKey(('desktop-board', board)) : null,
                 filterBoard: desktopBoard,
                 boardId: board,
                 selectedId: wide ? selected : null,
                 large: !wide,
                 onOpen: (n) => _open(n, wide),
                 onContextMenu: desktop ? _noteMenu : null,
              ),
            ),
      ),
    ]);

    final body = wide
        ? Row(children: [
            SizedBox(width: 360, child: listPane),
            VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color),
            Expanded(
              child: selected == null || ref.watch(storeProvider).getNote(selected)?.deleted != false
                  ? _EmptyEditor(
                      onCreate: () => _newNote(true),
                      onCreateVoice: () => _newVoiceNote(true),
                    )
                  : selecting != null ? const Center(child: Text('Действия с выбранными заметками — в верхней панели')) : NoteEditor(
                      key: ValueKey(selected),
                      noteId: selected,
                      onDeleted: () => ref.read(selectedNoteProvider.notifier).select(null),
                    ),
            ),
          ])
        : listPane;

    return CallbackShortcuts(
      bindings: {
        if (ref.watch(foldersEnabledProvider)) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () => _stepBoard(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () => _stepBoard(1),
        },
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () => _newNote(wide),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _openSearch,
        if (!transferSelecting && selecting != null && selecting.isNotEmpty)
          const SingleActivator(LogicalKeyboardKey.delete): () {
            final focus = FocusManager.instance.primaryFocus;
            if (focus?.context?.findAncestorWidgetOfExactType<EditableText>() == null) _bulkDelete(selecting);
          },
      },
      child: PopScope(
        canPop: selecting == null && !transferSelecting && !_searchVisible,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (selecting != null || transferSelecting) {
            ref.read(selectionProvider.notifier).clear();
            ref.read(transferSelectionProvider.notifier).set(false);
          } else if (_searchVisible) {
            _closeSearch();
          }
        },
        child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: PreferredSize(
            preferredSize: Size.fromHeight(kToolbarHeight + (selecting == null && _searchVisible ? 60 : 0)),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              reverseDuration: const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: selecting != null
              ? AppBar(
                  key: const ValueKey('selection'),
                  leading: IconButton(
                    tooltip: 'Отменить выбор',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      ref.read(selectionProvider.notifier).clear();
                      ref.read(transferSelectionProvider.notifier).set(false);
                    },
                  ),
                  title: Text(transferSelecting ? 'Отправить: ${selecting.length}' : 'Выбрано: ${selecting.length}'),
                  actions: [
                    if (transferSelecting) IconButton(
                      tooltip: 'Отправить выбранные', icon: const Icon(Icons.send_outlined),
                      onPressed: selecting.isEmpty || selecting.length > 100 ? null : () async {
                        final ids = Set<String>.of(selecting);
                        ref.read(selectionProvider.notifier).clear();
                        ref.read(transferSelectionProvider.notifier).set(false);
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => TransferScreen(selectedIds: ids)));
                      },
                    ),
                    if (!transferSelecting) ...[
                    IconButton(
                      tooltip: selecting.isEmpty ? 'Нет выбранных' : 'В архив',
                      icon: const Icon(Icons.archive_outlined),
                      onPressed: selecting.isEmpty ? null : () => _bulkArchive(selecting),
                    ),
                    IconButton(
                      tooltip: selecting.isEmpty ? 'Нет выбранных' : 'Отметить важными',
                      icon: const Icon(Icons.star_outline),
                      onPressed: selecting.isEmpty ? null : () => _bulkImportant(selecting),
                    ),
                    IconButton(
                      tooltip: 'Переместить выбранные в корзину',
                      icon: const Icon(Icons.delete_sweep_outlined),
                      onPressed: selecting.isEmpty ? null : () => _bulkDelete(selecting),
                    ),
                    ],
                    const SizedBox(width: 8),
                  ],
                )
              : AppBar(
                   key: const ValueKey('normal'),
                    title: ref.watch(foldersEnabledProvider) ? const FolderPicker() : Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
                      Flexible(child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      splashFactory: NoSplash.splashFactory,
                      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                      onTap: () => UpdateService.openUrl('https://github.com/$updateRepo'),
                         child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8, vertical: 8), child: NoteVibeHeading(
                         style: TextStyle(shadows: [Shadow(color: Color(0x30000000), offset: Offset(0, 2), blurRadius: 4)]))),
                    )),
                   ]),
                   bottom: !_searchVisible ? null : PreferredSize(
                     preferredSize: const Size.fromHeight(60),
                     child: Padding(
                       padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                       child: Align(
                         alignment: Alignment.centerLeft,
                         child: SizedBox(width: wide ? 328 : double.infinity, child: SearchField(focusNode: _searchFocus)),
                       ),
                     ),
                   ),
                   actions: actions,
                ),
            ),
          ),
           body: Column(children: [
             if (_availableUpdate != null) UpdateBanner(version: _availableUpdate!,
               onLater: () => setState(() => _availableUpdate = null),
               onOpen: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => SettingsScreen(focusUpdates: true, initialRelease: _availableRelease)))),
             Expanded(child: body),
           ]),
          floatingActionButton: wide || selecting != null
              ? null
               : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  FloatingActionButton(
                    heroTag: 'transfer', tooltip: 'Разовая передача',
                    onPressed: () => showTransferMenu(context, ref),
                    child: const Icon(Icons.qr_code_2),
                  ),
                  const SizedBox(height: 12),
                  FloatingActionButton(
                    heroTag: 'voice',
                    tooltip: 'Голосовая заметка',
                    onPressed: () => _newVoiceNote(false),
                    child: const Icon(Icons.mic),
                  ),
                  const SizedBox(height: 12),
                  FloatingActionButton(
                    heroTag: 'note',
                    tooltip: 'Новая заметка',
                    onPressed: () => _newNote(false),
                    child: const Icon(Icons.add),
                  ),
                ]),
        ),
      )),
    );
  }
}

class _HomeMenuLabel extends StatelessWidget {
  final IconData icon;
  final String text;
  const _HomeMenuLabel({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Row(children: [
    Icon(icon, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
    const SizedBox(width: 14),
    Flexible(child: Text(text, style: Theme.of(context).textTheme.bodyLarge)),
  ]);
}

class _EmptyEditor extends ConsumerWidget {
  final VoidCallback onCreate;
  final VoidCallback onCreateVoice;
  const _EmptyEditor({required this.onCreate, required this.onCreateVoice});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const accentBlue = Color(0xFF3B82F6);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 36),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1A212A) : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? const Color(0xFF2B3441) : s.outlineVariant.withValues(alpha: 0.5),
            ),
            boxShadow: [
              BoxShadow(
                color: accentBlue.withValues(alpha: isDark ? 0.06 : 0.04),
                blurRadius: 24,
                spreadRadius: 2,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: accentBlue.withValues(alpha: isDark ? 0.15 : 0.1),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: accentBlue.withValues(alpha: 0.25),
                      blurRadius: 16,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.description_outlined,
                  size: 32,
                  color: accentBlue,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Выберите заметку для просмотра или начните новую',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: isDark ? const Color(0xFF94A3B8) : s.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: accentBlue,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(200, 42),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: onCreate,
                icon: const Icon(Icons.add, size: 20),
                label: const Text(
                  'Новая заметка (Ctrl+N)',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: onCreateVoice,
                    icon: const Icon(Icons.mic, size: 18),
                    label: const Text('Голосовая заметка'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () => showTransferMenu(context, ref),
                    icon: const Icon(Icons.qr_code_2, size: 18),
                    label: const Text('Разовая передача'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MobileEditorPage extends ConsumerStatefulWidget {
  final String noteId;
  const MobileEditorPage({super.key, required this.noteId});
  @override
  ConsumerState<MobileEditorPage> createState() => _MobileEditorPageState();
}

class _MobileEditorPageState extends ConsumerState<MobileEditorPage> {
  final _editorKey = GlobalKey<NoteEditorState>();

  @override
  Widget build(BuildContext context) {
    final noteId = widget.noteId;
    final status = ref.watch(syncStatusProvider).value ?? ref.read(syncProvider).currentStatus;
    final note = ref.watch(storeProvider).getNote(noteId);
    ref.watch(storeChangesProvider);
    final important = note?.important ?? false;
    final archived = note?.archived ?? false;
    return Scaffold(
      appBar: AppBar(
        actions: [
          if (note != null) NoteInfoButton(createdAt: note.createdAt, updatedAt: note.updatedAt, content: note.content),
          IconButton(
            tooltip: 'Добавить вложения',
            icon: const Icon(Icons.attach_file),
            onPressed: () => addNoteAttachments(context, ref, noteId),
          ),
          SyncStatusChip(
            status: status,
            compact: true,
            onTap: status.state == SyncState.conflict ? () => openConflicts(context, noteId) : null,
          ),
          IconButton(
            tooltip: important ? 'Снять отметку «важное»' : 'Отметить как важное',
            iconSize: 26,
            icon: Icon(important ? Icons.star : Icons.star_outline,
                color: important ? Colors.amber.shade700 : null),
            onPressed: () => ref.read(storeProvider).setImportant(noteId, !important),
          ),
          IconButton(
            tooltip: archived ? 'Вернуть из архива' : 'В архив',
            iconSize: 26,
            icon: Icon(archived ? Icons.unarchive_outlined : Icons.archive_outlined),
            onPressed: () {
              ref.read(storeProvider).setArchived([noteId], !archived);
              Navigator.of(context).maybePop();
            },
          ),
          IconButton(
            tooltip: 'Переместить в корзину',
            iconSize: 26,
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () => _editorKey.currentState?.confirmDelete(),
          ),
        ],
      ),
      body: NoteEditor(
        key: _editorKey,
        noteId: noteId,
        compact: true,
        onDeleted: () => Navigator.of(context).maybePop(),
      ),
    );
  }
}
