import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../update/update_service.dart';
import '../providers.dart';
import '../widgets/settings_switch_card.dart';

class WindowsAutoStartCard extends ConsumerStatefulWidget {
  const WindowsAutoStartCard({super.key});

  @override
  ConsumerState<WindowsAutoStartCard> createState() =>
      _WindowsAutoStartCardState();
}

class _WindowsAutoStartCardState extends ConsumerState<WindowsAutoStartCard> {
  static const _channel = MethodChannel('notehub/lifecycle');
  bool? _enabled;
  bool _busy = false;
  bool _readFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final enabled = await _channel.invokeMethod<bool>('getAutoStart');
      if (mounted) setState(() => _enabled = enabled ?? false);
    } catch (_) {
      if (mounted) setState(() => _readFailed = true);
    }
  }

  Future<void> _change(bool enabled) async {
    setState(() => _busy = true);
    try {
      Object command = false;
      if (enabled) {
        final launcher = UpdateService.windowsLauncherPath();
        final args = ref.read(servicesProvider).startupArgs;
        final data = AppServices.portableDataDir(args);
        final exe = launcher ?? Platform.resolvedExecutable;
        command = '"$exe" --start-in-tray';
        if (launcher == null && data != null) {
          command =
              '$command --data-dir "${p.normalize(data.absolute.path).replaceFirst(RegExp(r'\\+$'), '')}"';
        }
      }
      await _channel.invokeMethod<void>('setAutoStart', command);
      if (mounted) setState(() => _enabled = enabled);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось изменить автозапуск Windows.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsSwitchCard(
    icon: Icons.rocket_launch_outlined,
    title: const Text('Автозапуск Windows'),
    subtitle: Text(
      _readFailed
          ? 'Не удалось прочитать настройку Windows.'
          : 'При входе в Windows NoteVibe запустится в трее, не открывая окно.',
    ),
    value: _enabled ?? false,
    onChanged: _busy || _enabled == null ? null : _change,
  );
}
