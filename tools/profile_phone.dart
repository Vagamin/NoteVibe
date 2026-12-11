import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:ffi';
import 'dart:io';
import 'dart:ui' show FramePhase;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ffi/ffi.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:notevibe/data/attachment_storage.dart';
import 'package:notevibe/data/note_store.dart';
import 'package:notevibe/main.dart' show NoteVibeApp;
import 'package:notevibe/sync/crypto/keys.dart';
import 'package:notevibe/sync/crypto/secure_channel.dart';
import 'package:notevibe/sync/sync_service.dart';
import 'package:notevibe/ui/providers.dart';

// Native Android atrace markers share the system trace's clock with the
// engine's GLES events. Embed the Flutter clock for cross-checking alignment.
void Function(String)? _androidTraceMarker() {
  if (!Platform.isAndroid) return null;
  final android = DynamicLibrary.open('libandroid.so');
  final enabled = android.lookupFunction<Bool Function(), bool Function()>('ATrace_isEnabled');
  final begin = android.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('ATrace_beginSection');
  final end = android.lookupFunction<Void Function(), void Function()>('ATrace_endSection');
  return (label) {
    if (!enabled()) return;
    final text = '$label:${Timeline.now}'.toNativeUtf8();
    try {
      begin(text);
      end();
    } finally {
      malloc.free(text);
    }
  };
}

/// Isolated profile entry point: no AppServices.init, pairing, real database,
/// automatic updates or network listener. Never use as a release target.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kProfileMode) throw StateError('This synthetic entry point requires --profile');
  await initializeDateFormatting('ru');
  final store = NoteStore.inMemory(deviceId: 'SYNTHETIC-PROFILE');
  store.setSetting('updates_auto', 'false');
  final folders = List.generate(5, (i) => store.createFolder('Тестовая папка $i'));
  for (var i = 0; i < 500; i++) {
    final text = 'Строка $i с форматированием\n  Пробелы\tтабуляция\n'
        'Длинная заметка для проверки прокрутки и карточек.\n';
    store.createNote(title: 'Тестовая заметка $i', folderId: folders[i % folders.length].id,
      content: jsonEncode([{'insert': text, 'attributes': {'bold': i.isEven}}]), plainText: text);
  }
  final identity = await DeviceIdentity.fromSeed('SYNTHETIC-PROFILE', 'Profile', List.filled(32, 17));
  final sync = SyncService(store: store, identity: identity,
    peerKeys: PeerKeys(MemoryKeyStore()), enableDiscovery: false, kdf: CodeKdf.fast);
  final services = AppServices(store, sync, AttachmentStorage(await Directory.systemTemp.createTemp('nv-profile-')));
  final container = ProviderContainer(overrides: [servicesProvider.overrideWithValue(services)]);
  runApp(UncontrolledProviderScope(container: container, child: const NoteVibeApp()));
  unawaited(_measure(container));
}

Future<void> _measure(ProviderContainer container) async {
  final trace = _androidTraceMarker();
  await Future<void>.delayed(const Duration(seconds: 5));
  var phase = 0;
  for (final mode in [PerformanceMode.smooth, PerformanceMode.economy,
    PerformanceMode.economy, PerformanceMode.smooth]) {
    phase++;
    container.read(folderSelectionProvider.notifier).select(null);
    container.read(performanceModeProvider.notifier).set(mode);
    await Future<void>.delayed(const Duration(seconds: 3));
    var folderChanges = 0;
    final startUs = Timeline.now;
    final subscription = container.listen(folderSelectionProvider, (previous, next) {
      if (previous == next) return;
      folderChanges++;
      trace?.call('NVFolder:$phase:$folderChanges');
      // ignore: avoid_print
      print('NV_PROFILE_FOLDER ${jsonEncode({'phase': phase, 'elapsed_ms': (Timeline.now - startUs) ~/ 1000, 'folder': next})}');
    });
    final frames = <FrameTiming>[];
    void collect(List<FrameTiming> values) => frames.addAll(values);
    SchedulerBinding.instance.addTimingsCallback(collect);
    trace?.call('NVStart:$phase:${mode.name}');
    // ignore: avoid_print
    print('NV_PROFILE_START ${mode.name} phase=$phase');
    await Future<void>.delayed(const Duration(seconds: 25));
    final endUs = Timeline.now;
    trace?.call('NVEnd:$phase');
    subscription.close();
    // Profile-mode timings arrive in batches. Keep listening briefly, but
    // retain only frames whose vsync actually belongs to the measurement.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    SchedulerBinding.instance.removeTimingsCallback(collect);
    frames.removeWhere((frame) {
      final vsync = frame.timestampInMicroseconds(FramePhase.vsyncStart);
      return vsync < startUs || vsync >= endUs;
    });
    double percentile(List<int> values, double p) {
      if (values.isEmpty) return 0;
      values.sort();
      return values[((values.length - 1) * p).round()] / 1000;
    }
    final build = frames.map((f) => f.buildDuration.inMicroseconds).toList();
    final raster = frames.map((f) => f.rasterDuration.inMicroseconds).toList();
    final slow = frames.where((f) => f.buildDuration.inMicroseconds > 16667 ||
        f.rasterDuration.inMicroseconds > 16667).toList();
    for (final frame in slow) {
      // Print after sampling so log output does not affect these frames.
      // ignore: avoid_print
      print('NV_PROFILE_FRAME ${jsonEncode({
        'phase': phase,
        'vsync_us': frame.timestampInMicroseconds(FramePhase.vsyncStart) - startUs,
        'build_us': frame.buildDuration.inMicroseconds,
        'raster_start_us': frame.timestampInMicroseconds(FramePhase.rasterStart) - startUs,
        'raster_clock_us': frame.timestampInMicroseconds(FramePhase.rasterStart),
        'raster_us': frame.rasterDuration.inMicroseconds,
      })}');
    }
    // ignore: avoid_print
    print('NV_PROFILE_RESULT ${jsonEncode({'phase': phase, 'mode': mode.name, 'frames': frames.length,
      'folder_changes': folderChanges, 'window_ms': (endUs - startUs) ~/ 1000,
      'build_p50_ms': percentile(build, .5), 'build_p95_ms': percentile(build, .95),
      'raster_p50_ms': percentile(raster, .5), 'raster_p95_ms': percentile(raster, .95),
      'over_16_667ms': slow.length})}');
  }
  // ignore: avoid_print
  print('NV_PROFILE_DONE');
}
