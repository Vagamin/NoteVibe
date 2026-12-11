import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_version.dart';
import '../../update/update_service.dart';
import '../../update/windows_restart.dart';
import '../providers.dart';

enum _Phase { idle, checking, upToDate, available, downloading, failed }

/// Boundaries for the Windows update flow; production uses the standard
/// release source, downloader and launcher.
class WindowsUpdateActions {
  final Future<Release> Function() fetchLatest;
  final String? Function() launcherPath;
  final Future<File> Function(ReleaseAsset, void Function(double), void Function(String)) download;
  final Future<String> Function(File, String) prepare;
  final Future<void> Function(String) launch;
  final void Function(int) exitApp;

  const WindowsUpdateActions({
    this.fetchLatest = UpdateService.fetchLatest,
    this.launcherPath = UpdateService.windowsLauncherPath,
    this.download = _downloadWindowsUpdate,
    this.prepare = UpdateService.replaceWindowsLauncher,
    this.launch = UpdateService.launchWindows,
    this.exitApp = exit,
  });
}

Future<File> _downloadWindowsUpdate(ReleaseAsset asset, void Function(double) progress,
    void Function(String) status) async =>
    UpdateService.download(asset, await UpdateService.downloadDir(), progress, onStatus: status);

/// "Проверить обновления" block for the settings screen. Works on Android and Windows.
class UpdateCard extends StatefulWidget {
  final Release? initialRelease;
  final WindowsUpdateActions windowsActions;
  const UpdateCard({super.key, this.initialRelease, this.windowsActions = const WindowsUpdateActions()});

  @override
  State<UpdateCard> createState() => _UpdateCardState();
}

class _UpdateCardState extends State<UpdateCard> with WidgetsBindingObserver {
  Completer<void>? _foreground;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.initialRelease != null) {
      _release = widget.initialRelease;
      _phase = _Phase.checking;
      _prepareInitial();
    }
  }

  Future<void> _prepareInitial() async {
    final abi = Platform.isAndroid ? await UpdateService.androidAbi() : '';
    if (!mounted) return;
    setState(() {
      _asset = UpdateService.pickAsset(_release!, abi: abi);
      _phase = _asset == null ? _Phase.failed : _Phase.available;
      if (_asset == null) _error = 'Нет файла обновления для этого устройства.';
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground?.complete();
      _foreground = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _foreground?.complete();
    _foreground = null;
    super.dispose();
  }

  Future<void> _waitForForeground() async {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) return;
    _foreground ??= Completer<void>();
    await _foreground!.future;
  }
  _Phase _phase = _Phase.idle;
  Release? _release;
  ReleaseAsset? _asset;
  double _progress = 0;
  String? _error;
  String? _downloadStatus;

  bool get _supported => Platform.isAndroid || Platform.isWindows;

  Future<void> _check() async {
    setState(() {
      _phase = _Phase.checking;
      _error = null;
      _downloadStatus = null;
    });
    try {
      final r = await (Platform.isWindows ? widget.windowsActions.fetchLatest() : UpdateService.fetchLatest());
      final abi = Platform.isAndroid ? await UpdateService.androidAbi() : '';
      final asset = UpdateService.pickAsset(r, abi: abi);
      if (!mounted) return;
      final newer = UpdateService.isNewer(r.version, appReleaseVersion);
      setState(() {
        _release = r;
        _asset = asset;
        _phase = !newer
            ? _Phase.upToDate
            : asset == null
                ? _Phase.failed
                : _Phase.available;
        if (newer && asset == null) _error = 'В релизе ${r.version} нет файла для этой платформы.';
      });
    } on UpdateException catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = 'Не удалось проверить обновления: $e';
        });
      }
    }
  }

  Future<void> _install() async {
    if (_asset == null) return;
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _error = null;
      _downloadStatus = null;
    });
    try {
      // Recheck at install time: the settings page may have stayed open while
      // newer releases were published. Updates are full packages, not patches.
      final windows = widget.windowsActions;
      final latest = await (Platform.isWindows ? windows.fetchLatest() : UpdateService.fetchLatest());
      if (!UpdateService.isNewer(latest.version, appReleaseVersion)) {
        if (mounted) setState(() => _phase = _Phase.upToDate);
        return;
      }
      final abi = Platform.isAndroid ? await UpdateService.androidAbi() : '';
      final asset = UpdateService.pickAsset(latest, abi: abi);
      if (asset == null) throw const UpdateException('Нет файла обновления для этого устройства.');
      _release = latest;
      _asset = asset;
      if (Platform.isAndroid) {
        if (!await UpdateService.canInstallApks()) {
          if (!mounted) return;
          await _askInstallPermission();
          setState(() => _phase = _Phase.available);
          return;
        }
        final dir = await UpdateService.downloadDir();
        final file = await UpdateService.download(asset, dir, _onProgress, onStatus: _onDownloadStatus);
        if (!mounted) return;
        await _waitForForeground();
        if (!mounted) return;
        await UpdateService.installApk(file);
        if (mounted) {
          setState(() => _phase = _Phase.available);
        }
      } else {
        final launcher = windows.launcherPath();
        final file = await windows.download(asset, _onProgress, _onDownloadStatus);
        if (!mounted) return;
        if (launcher == null) {
        if (mounted) {
          setState(() {
            _phase = _Phase.available;
            _error = 'Файл скачан в ${file.path}. Запустите его вместо текущей версии.';
          });
        }
          return;
        }
        final restart = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
          title: const Text('Обновление загружено'),
          content: const Text('Для установки NoteVibe закроется и запустится снова. Перезапустить сейчас?'),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Позже')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Перезапустить'))]));
        if (!mounted) return;
        if (restart != true) { setState(() => _phase = _Phase.available); return; }
        if (UpdateService.demo) {
          setState(() => _phase = _Phase.available);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('ДЕМО завершено. В обычной сборке сейчас произошёл бы перезапуск. EXE не изменён.')));
          return;
        }
        final services = ProviderScope.containerOf(context).read(servicesProvider);
        await restartWindowsSafely(
          flush: services.flush,
          prepare: () => windows.prepare(file, launcher),
          close: services.close,
          launch: (path) async {
            try {
              await windows.launch(path);
            } catch (e) {
              // The store is already closed: do not return to an editable UI.
              if (mounted) {
                await showDialog<void>(context: context, barrierDismissible: false,
                  builder: (c) => PopScope(canPop: false, child: AlertDialog(
                    title: const Text('Запустите NoteVibe вручную'),
                    content: Text('Данные сохранены. Не удалось запустить обновление: $e\n\nФайл: $path'),
                    actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Закрыть'))],
                  )));
              }
            }
          },
        );
        windows.exitApp(0);
      }
    } on UpdateException catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = 'Ошибка установки: $e';
        });
      }
    }
  }

  void _onProgress(double v) {
    if (mounted) {
      setState(() { _progress = v.clamp(0, 1); _downloadStatus = null; });
    }
  }

  void _onDownloadStatus(String status) {
    if (mounted) setState(() => _downloadStatus = status);
  }

  Future<void> _askInstallPermission() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Разрешите установку'),
        content: const Text(
          'Чтобы установить обновление, разрешите NoteVibe устанавливать приложения. '
          'Откроется системная настройка: включите переключатель и вернитесь в приложение.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Открыть настройки')),
        ],
      ),
    );
    if (go == true) await UpdateService.openInstallSettings();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _phase == _Phase.checking || _phase == _Phase.downloading;

    final String status = switch (_phase) {
      _Phase.idle => 'Текущая версия $appVersion',
      _Phase.checking => 'Проверяем GitHub…',
      _Phase.upToDate => 'Установлена последняя версия ($appVersion)',
      _Phase.available => 'Доступна версия ${_release?.version}',
      _Phase.downloading => 'Загрузка ${_asset?.name} · ${(_progress * 100).round()}%',
      _Phase.failed => _error ?? 'Ошибка',
    };

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          SizedBox(width: 24, child: Icon(Icons.system_update_alt, size: 22, color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(width: 12),
          Expanded(child: Text(status, style: theme.textTheme.bodyLarge?.copyWith(fontSize: 16, height: 1.3, fontWeight: FontWeight.w600))),
        ]),
        if (_phase == _Phase.downloading) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress > 0 ? _progress : null),
          if (_downloadStatus != null) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(_downloadStatus!, style: theme.textTheme.bodySmall)),
        ],
        if (_phase == _Phase.available && _release != null && _release!.notes.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(_release!.notes.trim(), style: theme.textTheme.bodySmall, maxLines: 8, overflow: TextOverflow.ellipsis),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!_supported)
              Text('Автообновление доступно на Android и Windows.', style: theme.textTheme.bodySmall)
            else if (_phase == _Phase.available)
              FilledButton.icon(
                onPressed: busy ? null : _install,
                icon: const Icon(Icons.system_update_alt),
                label: const Text('Установить', maxLines: 1, softWrap: false),
              )
            else
               OutlinedButton.icon(
                onPressed: busy ? null : _check,
                icon: const Icon(Icons.refresh),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('Проверить обновления', maxLines: 1, softWrap: false),
                ),
              ),
            if (_release != null && _phase == _Phase.available)
              TextButton(onPressed: () => openUrl(_release!.pageUrl), child: const Text('Что нового')),
          ],
        ),
      ],
    ),
      ),
    );
  }
}

/// Opens a link in the system browser.
Future<void> openUrl(String url) => UpdateService.openUrl(url);
