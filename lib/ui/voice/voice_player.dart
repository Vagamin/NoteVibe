import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../domain/attachment.dart';
import '../attachments/attachment_service.dart';
import '../providers.dart';
import '../../sync/sync_service.dart';
import '../../data/temporary_cache.dart';
import 'voice_service.dart';
import 'recording_envelope.dart';
import 'memory_audio.dart';
import '../../data/vault/encrypted_attachment_storage.dart';

/// Id of the recording that plays now. Starting one pauses the others.
class ActiveVoiceNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? id) => state = id;
}

final activeVoiceProvider = NotifierProvider<ActiveVoiceNotifier, String?>(ActiveVoiceNotifier.new);

/// One recording as a chat-style bubble: play button, waveform, duration.
/// [compact] is the smaller form used on note cards in the list.
class VoicePlayer extends ConsumerStatefulWidget {
  final Attachment attachment;
  final AttachmentService svc;
  final bool remoteHeld;
  final VoidCallback? onDownload;
  final bool compact;
  final double fontScale;

  const VoicePlayer({
    super.key,
    required this.attachment,
    required this.svc,
    required this.remoteHeld,
    this.onDownload,
    this.compact = false,
    this.fontScale = 1,
  });

  @override
  ConsumerState<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends ConsumerState<VoicePlayer> with SingleTickerProviderStateMixin {
  final _player = AudioPlayer();
  final _subs = <StreamSubscription<Object?>>[];
  late final AnimationController _wave = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600));
  bool _playing = false;
  Duration _pos = Duration.zero;
  Duration _len = Duration.zero;
  String? _path;
  MemoryAudio? _memoryAudio;
  String? _error;
  bool _loadingDuration = false;
  bool _cacheReleased = false;

  Future<String> _audioPath() async {
    if (widget.svc.files is EncryptedAttachmentStorage) {
      final bytes = await widget.svc.files.readVerified(widget.attachment.sha256, size: widget.attachment.size);
      _memoryAudio = await MemoryAudio.create(bytes, widget.attachment.mime);
      if (!mounted) await _memoryAudio?.close();
      return _memoryAudio!.url;
    }
    return widget.svc.playablePath(widget.attachment);
  }

  Future<void> _setSource() async {
    if (_memoryAudio != null) {
      await _player.setUrl(_path!);
    } else {
      await _player.setFilePath(_path!);
    }
  }

  void _releaseCache() {
    if (_path != null && !_cacheReleased) {
      _cacheReleased = true;
      TemporaryCache.release(_path!);
    }
  }

  Future<void> _pauseForLock() => _player.pause();

  @override
  void initState() {
    super.initState();
    ref.read(servicesProvider).lockHandlers.add(_pauseForLock);
    _subs.add(widget.svc.sync.transferEvents.listen((_) {
      if (!mounted) return;
      setState(() {});
      if (_path == null && !_loadingDuration && widget.svc.files.has(widget.attachment.sha256)) _loadDuration();
    }));
    _subs.add(_player.playerStateStream.listen((s) {
      if (!mounted) return;
      final done = s.processingState == ProcessingState.completed;
      setState(() {
        _playing = s.playing && !done;
        if (done) _pos = Duration.zero;
      });
      // Loading -> buffering -> ready can emit several playing states. Do not
      // restart the ticker on each event, or the waveform stutters at startup.
      final animate = _playing && s.processingState == ProcessingState.ready &&
          ref.read(performanceModeProvider) != PerformanceMode.economy;
      if (animate && !_wave.isAnimating) {
        _wave.repeat();
      } else if (!animate && _wave.isAnimating) {
        _wave.stop();
      }
    }));
    _subs.add(_player.positionStream.listen((p) {
      if (mounted) setState(() => _pos = p);
    }));
    _subs.add(_player.durationStream.listen((d) {
      if (mounted && d != null) setState(() => _len = d);
    }));
    _loadDuration();
  }

  /// Reads the length once so the time shows before the first play.
  Future<void> _loadDuration() async {
    if (!widget.svc.files.has(widget.attachment.sha256)) return;
    if (_loadingDuration) return;
    _loadingDuration = true;
    try {
      _path ??= await _audioPath();
      if (!mounted) { _releaseCache(); return; }
      await _setSource();
    } catch (_) {
      // Length stays unknown; playing the recording still reports the error.
    } finally {
      _loadingDuration = false;
    }
  }

  @override
  void dispose() {
    ref.read(servicesProvider).lockHandlers.remove(_pauseForLock);
    for (final s in _subs) {
      s.cancel();
    }
    _wave.dispose();
    _player.dispose().whenComplete(() async { _releaseCache(); await _memoryAudio?.close(); });
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_playing) {
      await _player.pause();
      return;
    }
    try {
      if (_loadingDuration) return;
      _path ??= await _audioPath();
      if (!mounted) { _releaseCache(); return; }
      ref.read(activeVoiceProvider.notifier).set(widget.attachment.id);
      if (_player.audioSource == null) {
        await _setSource();
      }
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero);
      }
      await _player.play();
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = 'Не удалось воспроизвести: $e');
    }
  }

  Future<void> _seek(double fraction) async {
    if (_len.inMilliseconds == 0) return;
    await _player.seek(Duration(milliseconds: (_len.inMilliseconds * fraction.clamp(0.0, 1.0)).round()));
  }


  static String _fmt(Duration d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.inMinutes)}:${two(d.inSeconds % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final economy = ref.watch(performanceModeProvider) == PerformanceMode.economy;
    if (economy && _wave.isAnimating) _wave.stop();
    ref.listen<String?>(activeVoiceProvider, (prev, next) {
      if (next != widget.attachment.id && _playing) _player.pause();
    });
    final scheme = Theme.of(context).colorScheme;
    final a = widget.attachment;
    final present = widget.svc.files.has(a.sha256);
    final transfer = widget.svc.sync.transfers[a.sha256];
    final downloading = transfer?.active ?? false;
    final syncing = (ref.watch(syncStatusProvider).value ?? widget.svc.sync.currentStatus).state == SyncState.syncing;
    final total = _len.inMilliseconds == 0 ? 1 : _len.inMilliseconds;
    final progress = (_pos.inMilliseconds / total).clamp(0.0, 1.0).toDouble();
    final compact = widget.compact;
    final scale = widget.fontScale;
    final buttonSize = math.max(44.0, (compact ? 32.0 : 40.0) * scale);
    final waveHeight = buttonSize;

    final button = Material(
      color: present ? scheme.primary : scheme.outlineVariant,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: downloading ? null : present ? _toggle : (widget.remoteHeld ? widget.onDownload : null),
        child: SizedBox(
          width: buttonSize,
          height: buttonSize,
          child: downloading ? Padding(
            padding: EdgeInsets.all(compact ? 8 : 10),
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: scheme.onSurfaceVariant,
              value: transfer!.status == 'Проверка файла' || a.size == 0 ? null : (transfer.received / a.size).clamp(0.0, 1.0),
            ),
          ) : Icon(
            !present
                ? (widget.remoteHeld ? Icons.download : Icons.error_outline)
                : (_playing ? Icons.pause : Icons.play_arrow),
            color: scheme.onPrimary,
            size: (compact ? 20 : 24) * scale,
          ),
        ),
      ),
    );

    final wave = LayoutBuilder(
      builder: (context, c) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: present ? (d) => _seek(d.localPosition.dx / c.maxWidth) : null,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: progress),
          duration: const Duration(milliseconds: 180),
          curve: Curves.linear,
          builder: (context, displayedProgress, _) => AnimatedBuilder(
          animation: _wave,
          builder: (context, _) => CustomPaint(
            size: Size(c.maxWidth, waveHeight),
            painter: _WavePainter(
              seed: a.sha256,
              phase: _wave.value,
              progress: displayedProgress,
              playing: _playing,
              active: scheme.primary,
              idle: scheme.outline.withValues(alpha: 0.4),
            ),
          ),
          ),
        ),
      ),
    );

    final caption = downloading
        ? (transfer!.status == 'Проверка файла' ? 'Проверка…' : 'Загрузка ${(transfer.received * 100 / (a.size == 0 ? 1 : a.size)).floor()}%')
        : !present
        ? (transfer?.status == 'Ошибка загрузки' ? 'Ошибка загрузки' : widget.remoteHeld ? 'Доступна загрузка' : syncing ? 'Синхронизация…' : 'Файл не загружен')
        : '${_fmt(_pos)} / ${_fmt(_len)}';

    final timeText = Text(
      _error ?? caption,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.right,
      style: TextStyle(
        color: _error != null || transfer?.status == 'Ошибка загрузки' ? scheme.error : scheme.onSurfaceVariant,
        fontSize: (compact ? 10.5 : 11) * scale,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    final timeBox = Align(alignment: Alignment.centerRight, child: timeText);

    final row = Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      button,
      SizedBox(width: compact ? 8 : 12),
      Expanded(child: wave),
      SizedBox(width: compact ? 8 : 12),
      Flexible(child: timeBox),
    ]);

    if (compact) return row;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(22),
      ),
      child: row,
    );
  }
}

/// Rounded bars shaped by the file hash. Bars move while playing, with a
/// different rhythm per bar. The played part is coloured.
class _WavePainter extends CustomPainter {
  final String seed;
  final double phase;
  final double progress;
  final bool playing;
  final Color active;
  final Color idle;

  _WavePainter({
    required this.seed,
    required this.phase,
    required this.progress,
    required this.playing,
    required this.active,
    required this.idle,
  });

  static const _barWidth = 3.0;
  static const _gap = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(1, (size.width / (_barWidth + _gap)).floor());
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = _barWidth;
    final s = seed.isEmpty ? '0' : seed;
    final mid = size.height / 2;
    final step = size.width / count;
    for (var i = 0; i < count; i++) {
      final code = s.codeUnitAt((i * 7) % s.length);
      final base = 0.25 + 0.75 * ((code % 13) / 12);
       // Integer frequencies make the repeat boundary seamless. Keep the
       // current phase on pause instead of snapping back to full-height bars.
       final angle = phase * 2 * math.pi;
       final wave = 0.82 +
           0.12 * math.sin(angle + i * 0.45) +
           0.06 * math.sin(2 * angle - i * 0.3);
      final h = math.max(3.0, size.height * base * wave);
      final x = step * i + step / 2;
       // Blend across each bar instead of abruptly switching its entire colour
       // when a position update crosses it (especially visible on bars 1–2).
       final coverage = (progress * count - i).clamp(0.0, 1.0);
       paint.color = Color.lerp(idle, active, coverage)!;
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) =>
      old.phase != phase ||
      old.progress != progress ||
      old.playing != playing ||
      old.seed != seed ||
      old.active != active ||
      old.idle != idle;
}

/// A softly moving waveform driven by fresh microphone RMS levels.
class RecordingWave extends StatefulWidget {
  final VoiceService service;
  final Color color;

  const RecordingWave({super.key, required this.service, required this.color});

  @override
  State<RecordingWave> createState() => _RecordingWaveState();
}

class _RecordingWaveState extends State<RecordingWave> with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  double _signal = 0;
  final _envelope = RecordingEnvelope();
  final _clock = Stopwatch();
  int _lastMicros = 0;

  @override
  void initState() {
    super.initState();
    _clock.start();
    _motion = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600))..addListener(_tick)..repeat();
  }

  void _tick() {
    final now = _clock.elapsedMicroseconds;
    final level = widget.service.inputLevel;
    final visualLevel = Platform.isWindows ? math.pow(level, 0.7).toDouble() : ((level - 0.18) / 0.82).clamp(0.0, 1.0);
    _signal = _envelope.advance(visualLevel, (now - _lastMicros) / 1000000);
    _lastMicros = now;
    setState(() {});
  }

  @override
  void dispose() {
    _motion.dispose();
    _clock.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: CustomPaint(painter: _LevelPainter(phase: _motion.value, signal: _signal, color: widget.color)),
  );
}

class _LevelPainter extends CustomPainter {
  final double phase;
  final double signal;
  final Color color;

  _LevelPainter({required this.phase, required this.signal, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final n = math.max(1, (size.width / 6).floor());
    final step = size.width / n;
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.min(3.0, step * 0.5)
      ..color = color;
    final mid = size.height / 2;
    for (var i = 0; i < n; i++) {
      final position = (i + 0.5) / n;
      final wave = (math.sin(position * math.pi * 6 - phase * math.pi * 2) + 1) / 2;
      final taper = math.sin(position * math.pi);
      final h = 3 + signal * (size.height - 10) * taper * (0.3 + 0.7 * wave);
      final x = step * i + step / 2;
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _LevelPainter old) => old.color != color || old.phase != phase || old.signal != signal;
}
