import '../../../../backend/modules/messages.dart' show SendFlags;
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/calls/audio_devices.dart';
import '../../../../core/config/app_microphone.dart';
import '../../../../core/media/opus_ogg_encoder.dart';
import '../../../../core/media/voice_audio_controller.dart';
import '../../../../core/utils/haptics.dart';
import '../../../../core/utils/screen_wake.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../widgets/custom_notification.dart';
import 'view/voice_draft.dart';
import '../../../../core/config/server_limits.dart';
import '../../../../core/utils/format.dart';

@immutable
class VoiceTrim {
  const VoiceTrim(this.start, this.end);

  static const VoiceTrim full = VoiceTrim(0, 1);

  final double start;
  final double end;

  bool get isFull => start <= 0 && end >= 1;

  double get span => end - start;

  @override
  bool operator ==(Object other) =>
      other is VoiceTrim && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

class VoiceRecordController implements DraftRecorder {
  VoiceRecordController({
    required this.contextOf,
    required this.isMounted,
    required this.myId,
    required this.onRecorded,
    this.onRecordedWithOptions,
    AudioRecorder? recorder,
  }) : _recorder = recorder;

  final BuildContext Function() contextOf;
  final bool Function() isMounted;
  final int Function() myId;
  final Future<void> Function(
    File file,
    int durationMs,
    List<double> amps,
    SendFlags flags,
  )
  onRecorded;
  final Future<void> Function(
    File file,
    int durationMs,
    List<double> amps, {
    SendFlags flags,
    bool notify,
    int? scheduledTime,
  })?
  onRecordedWithOptions;

  static const int minMs = 800;
  static const double cancelThreshold = 110;
  static const double _lockThreshold = 90;

  AudioRecorder? _recorder;
  final ValueNotifier<bool> _isRecording = ValueNotifier(false);
  final ValueNotifier<int> _elapsedMs = ValueNotifier(0);
  final ValueNotifier<double> _cancelDrag = ValueNotifier(0);
  final ValueNotifier<double> _amplitude = ValueNotifier(0);
  final ValueNotifier<int> _waveRev = ValueNotifier(0);
  final ValueNotifier<bool> _locked = ValueNotifier(false);
  final ValueNotifier<double> _lockDrag = ValueNotifier(0);
  final ValueNotifier<bool> _paused = ValueNotifier(false);
  final ValueNotifier<VoiceAudioController?> _preview = ValueNotifier(null);
  final ValueNotifier<VoiceTrim> _trim = ValueNotifier(VoiceTrim.full);
  final Stopwatch _stopwatch = Stopwatch();
  final List<double> _amps = [];
  final List<String> _segments = [];
  @override
  final VoiceDraftStage stage = VoiceDraftStage();
  Timer? _timer;
  StreamSubscription<Amplitude>? _ampSub;
  RecordConfig? _config;
  String? _dir;
  String? _path;
  String _ext = 'wav';
  File? _previewFile;
  int? _draftSamples;
  int _baseMs = 0;
  int? _maxMs;
  Future<void> _lane = Future.value();
  bool _cancelled = false;
  bool _stopRequested = false;
  bool _transcode = false;
  bool _disposed = false;

  @override
  ValueListenable<bool> get isRecording => _isRecording;
  @override
  ValueListenable<int> get elapsedMs => _elapsedMs;
  ValueListenable<double> get cancelDrag => _cancelDrag;
  ValueListenable<double> get amplitude => _amplitude;
  ValueListenable<int> get waveRev => _waveRev;
  @override
  ValueListenable<bool> get locked => _locked;
  ValueListenable<double> get lockDrag => _lockDrag;
  @override
  ValueListenable<bool> get paused => _paused;
  @override
  ValueListenable<VoiceAudioController?> get preview => _preview;
  @override
  ValueListenable<VoiceTrim> get trim => _trim;
  @override
  List<double> get amps => _amps;
  @override
  bool get canPause => _transcode;
  @override
  bool get canTrim => _paused.value && _draftSamples != null;
  @override
  bool get supportsTrim => true;

  static Future<InputDevice?> _preferredInput(AudioRecorder rec) async {
    final id = AppMicrophone.deviceId;
    if (id == null) return null;
    try {
      final mics = await AudioDevices.microphones();
      final label = mics
          .where((m) => m.id == id)
          .map((m) => m.label.toLowerCase())
          .firstOrNull;
      final inputs = await rec.listInputDevices();
      return inputs.where((d) => d.id == id).firstOrNull ??
          (label == null || label.isEmpty
              ? null
              : inputs.where((d) {
                  final other = d.label.toLowerCase();
                  if (other.isEmpty) return false;
                  return other == label ||
                      other.contains(label) ||
                      label.contains(other);
                }).firstOrNull);
    } catch (_) {
      return null;
    }
  }

  Future<void> start() async {
    if (_isRecording.value || myId() == 0) return;
    _stopRequested = false;
    final rec = _recorder ??= AudioRecorder();
    try {
      final AudioEncoder encoder;
      final String ext;
      // Предпочитаем собственный кодер (libopus → Ogg/Opus): его формат сервер
      // гарантированно принимает. Нативный Opus от record (напр. на Android)
      // CDN не дообрабатывает — остаётся attachment.not.ready.
      if (await OpusOggEncoder.ensureAvailable() &&
          await rec.isEncoderSupported(AudioEncoder.wav)) {
        encoder = AudioEncoder.wav;
        ext = 'wav';
        _transcode = true;
      } else if (await rec.isEncoderSupported(AudioEncoder.opus)) {
        encoder = AudioEncoder.opus;
        ext = 'ogg';
        _transcode = false;
      } else {
        _notify((l10n) => l10n.voiceRecordUnsupported);
        return;
      }
      if (!await rec.hasPermission()) {
        _notify((l10n) => l10n.voiceRecordNoMicAccess);
        return;
      }
      final maxSeconds = (await ServerLimits.load(myId())).maxAudioSeconds;
      _maxMs = maxSeconds == null ? null : maxSeconds * 1000;
      _dir = (await getTemporaryDirectory()).path;
      _amps.clear();
      _discardSegments();
      _cancelled = false;
      _config = RecordConfig(
        encoder: encoder,
        numChannels: 1,
        sampleRate: 48000,
        device: await _preferredInput(rec),
      );
      _ext = ext;
      await _openSegment(rec);
      if (!isMounted()) {
        try {
          await rec.stop();
        } catch (_) {}
        _discardSegments();
        return;
      }
      _baseMs = 0;
      _draftSamples = null;
      _trim.value = VoiceTrim.full;
      _stopwatch
        ..reset()
        ..start();
      _elapsedMs.value = 0;
      _cancelDrag.value = 0;
      _locked.value = false;
      _lockDrag.value = 0;
      _paused.value = false;
      _isRecording.value = true;
      unawaited(ScreenWake.instance.acquire(this));
      FocusManager.instance.primaryFocus?.unfocus();
      Haptics.send();
      _startMeters(rec);
      if (_stopRequested) {
        _stopRequested = false;
        await stop(cancel: false);
      }
    } catch (_) {
      _isRecording.value = false;
      unawaited(ScreenWake.instance.release(this));
      _notify((l10n) => l10n.voiceRecordStartFailed);
    }
  }

  Future<void> _openSegment(AudioRecorder rec) async {
    final config = _config;
    final dir = _dir;
    if (config == null || dir == null) throw StateError('voice: no config');
    final path =
        '$dir/voice_${DateTime.now().microsecondsSinceEpoch}_${_segments.length}.$_ext';
    _path = path;
    await rec.start(config, path: path);
  }

  Future<void> _closeSegment(AudioRecorder rec) async {
    String? path;
    try {
      path = await rec.stop();
    } catch (_) {}
    path ??= _path;
    _path = null;
    if (path != null) _segments.add(path);
  }

  void _startMeters(AudioRecorder rec) {
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      _elapsedMs.value = _elapsed;
      if (_reachesLimit(_elapsed)) unawaited(_stopAtLimit());
    });
    _ampSub = rec.onAmplitudeChanged(const Duration(milliseconds: 70)).listen((
      amp,
    ) {
      final norm = ((amp.current + 45) / 45).clamp(0.0, 1.0);
      _amps.add(norm);
      _amplitude.value = norm;
      _waveRev.value++;
    });
  }

  bool _reachesLimit(int ms) {
    final max = _maxMs;
    return max != null && ms >= max;
  }

  Future<void> _stopAtLimit() async {
    _timer?.cancel();
    _notifyLimit();
    if (!canPause) {
      await stop(cancel: false);
      return;
    }
    _locked.value = true;
    _lockDrag.value = 0;
    _cancelDrag.value = 0;
    await pause();
  }

  void _notifyLimit() {
    final max = _maxMs;
    if (max == null) return;
    _notify(
      (l10n) => l10n.limitAudioLength(
        formatDurationClock(Duration(milliseconds: max)),
      ),
    );
  }

  Future<void> _stopMeters() async {
    _timer?.cancel();
    _timer = null;
    await _ampSub?.cancel();
    _ampSub = null;
    _stopwatch.stop();
    _elapsedMs.value = _elapsed;
    _amplitude.value = 0;
  }

  int get _elapsed => _baseMs + _stopwatch.elapsedMilliseconds;

  Future<void> _serial(Future<void> Function() task) {
    final next = _lane.then((_) => task());
    _lane = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  @override
  Future<void> pause() => _serial(() async {
    final rec = _recorder;
    if (rec == null ||
        !canPause ||
        !_isRecording.value ||
        !_locked.value ||
        _paused.value) {
      return;
    }
    _paused.value = true;
    Haptics.selection();
    await _stopMeters();
    _baseMs = _elapsed;
    _stopwatch.reset();
    await _closeSegment(rec);
    _trim.value = VoiceTrim.full;
    final encoded = await OpusOggEncoder.encodeWavFiles(List.of(_segments));
    final ogg = encoded == null ? null : await _writeOgg(encoded.ogg);
    if (encoded == null || ogg == null) {
      _notify((l10n) => l10n.voiceRecordEncodeFailed);
      return;
    }
    _draftSamples = encoded.samples;
    _baseMs = encoded.samples ~/ OpusOggEncoder.samplesPerMs;
    _elapsedMs.value = _baseMs;
    if (_disposed || !_isRecording.value || !_paused.value) {
      await _deleteQuietly(ogg.path);
      return;
    }
    _previewFile = ogg;
    final audio = VoiceAudioController.local(
      ogg,
      duration: Duration(milliseconds: _baseMs),
    );
    audio.position.addListener(_onPreviewTick);
    _preview.value = audio;
  });

  double get _previewSeconds {
    final audio = _preview.value;
    final total = audio?.duration.value ?? 0;
    return total > 0 ? total : _baseMs / 1000;
  }

  @override
  double get trimStartSeconds => _trim.value.start * _previewSeconds;

  @override
  double get trimEndSeconds => _trim.value.end * _previewSeconds;

  @override
  void setTrim(VoiceTrim trim) {
    if (!canTrim || trim == _trim.value) return;
    final audio = _preview.value;
    if (audio != null && audio.playing.value) audio.pause();
    _trim.value = trim;
  }

  @override
  Future<void> togglePreview() async {
    final audio = _preview.value;
    if (audio == null) return;
    if (audio.playing.value) {
      audio.pause();
      return;
    }
    final from = trimStartSeconds;
    final to = trimEndSeconds;
    final at = audio.position.value;
    if (at < from || at >= to - 0.05) await audio.seekTo(from);
    await audio.play();
  }

  @override
  double clampToTrim(double seconds) =>
      seconds.clamp(trimStartSeconds, trimEndSeconds).toDouble();

  void _onPreviewTick() {
    final audio = _preview.value;
    if (audio == null || !audio.playing.value || audio.scrubbing) return;
    if (_trim.value.end >= 1) return;
    if (audio.position.value < trimEndSeconds) return;
    audio.pause();
    unawaited(audio.seekTo(trimStartSeconds));
  }

  Future<({String path, int samples})?> _writeTrimmedDraft(
    VoiceTrim trim,
  ) async {
    final dir = _dir;
    if (dir == null) return null;
    final path = '$dir/voice_${DateTime.now().microsecondsSinceEpoch}_trim.wav';
    final samples = await OpusOggEncoder.writeTrimmedWav(
      List.of(_segments),
      path,
      start: trim.start,
      end: trim.end,
    );
    return samples == null ? null : (path: path, samples: samples);
  }

  void _adoptTrimmedDraft(({String path, int samples}) draft, VoiceTrim trim) {
    _discardSegments();
    _segments.add(draft.path);
    final kept = cutAmps(_amps, trim);
    _amps
      ..clear()
      ..addAll(kept);
    _waveRev.value++;
    _baseMs = draft.samples ~/ OpusOggEncoder.samplesPerMs;
    _elapsedMs.value = _baseMs;
    _trim.value = VoiceTrim.full;
  }

  static List<double> cutAmps(List<double> amps, VoiceTrim trim) {
    if (trim.isFull || amps.isEmpty) return List.of(amps);
    final from = (trim.start * amps.length).floor().clamp(0, amps.length);
    final to = (trim.end * amps.length).ceil().clamp(from, amps.length);
    return amps.sublist(from, to);
  }

  @override
  Future<void> resume() => _serial(() async {
    final rec = _recorder;
    if (rec == null || !_isRecording.value || !_paused.value) return;
    _preview.value?.stopAndReset();
    final trim = canTrim ? _trim.value : VoiceTrim.full;
    if (_reachesLimit((_baseMs * trim.span).round())) {
      _notifyLimit();
      return;
    }
    final trimmed = trim.isFull ? null : await _writeTrimmedDraft(trim);
    if (!trim.isFull && trimmed == null) {
      _notify((l10n) => l10n.voiceRecordStartFailed);
      return;
    }
    try {
      await _openSegment(rec);
    } catch (_) {
      if (trimmed != null) await _deleteQuietly(trimmed.path);
      _notify((l10n) => l10n.voiceRecordStartFailed);
      return;
    }
    if (_disposed) {
      if (trimmed != null) await _deleteQuietly(trimmed.path);
      return;
    }
    if (trimmed != null) _adoptTrimmedDraft(trimmed, trim);
    _dropPreview(deleteFile: true);
    _draftSamples = null;
    _paused.value = false;
    _stopwatch
      ..reset()
      ..start();
    _startMeters(rec);
    Haptics.send();
  });

  Future<void> suspend() async {
    if (!_isRecording.value) return;
    if (_paused.value) {
      _preview.value?.pause();
      return;
    }
    if (_locked.value && canPause) {
      await pause();
      return;
    }
    await stop(cancel: true);
  }

  void _dropPreview({required bool deleteFile}) {
    final preview = _preview.value;
    _preview.value = null;
    if (preview != null) {
      preview.position.removeListener(_onPreviewTick);
      preview.pause();
      SchedulerBinding.instance.endOfFrame.then((_) => preview.dispose());
    }
    final file = _previewFile;
    _previewFile = null;
    if (deleteFile && file != null) unawaited(_deleteQuietly(file.path));
  }

  @visibleForTesting
  void debugShowDraft({
    required int samples,
    required List<double> amps,
    List<String> segments = const [],
    String? directory,
    int? maxMs,
  }) {
    _segments.addAll(segments);
    _dir = directory;
    _maxMs = maxMs;
    _config = const RecordConfig(encoder: AudioEncoder.wav);
    _isRecording.value = true;
    _locked.value = true;
    _paused.value = true;
    _draftSamples = samples;
    _baseMs = samples ~/ OpusOggEncoder.samplesPerMs;
    _elapsedMs.value = _baseMs;
    _amps
      ..clear()
      ..addAll(amps);
  }

  void handleDrag(Offset offsetFromOrigin) {
    if (!_isRecording.value || _locked.value) return;

    final lock = (-offsetFromOrigin.dy / _lockThreshold).clamp(0.0, 1.0);
    _lockDrag.value = lock;
    if (lock >= 1.0) {
      _locked.value = true;
      _lockDrag.value = 0;
      _cancelDrag.value = 0;
      Haptics.send();
      return;
    }

    final drag = (-offsetFromOrigin.dx / cancelThreshold).clamp(0.0, 1.0);
    _cancelDrag.value = drag;
    if (drag >= 1.0 && !_cancelled) {
      _cancelled = true;
      Haptics.error();
      stop(cancel: true);
    }
  }

  void handleEnd() {
    if (_locked.value) return;
    stop(cancel: false);
  }

  @override
  Future<void> stop({
    required bool cancel,
    int? reportedMs,
    SendFlags flags = SendFlags.standard,
    bool notify = true,
    int? scheduledTime,
  }) async {
    if (!_isRecording.value) {
      _stopRequested = true;
      return;
    }
    await _serial(
      () => _finish(
        cancel: cancel,
        reportedMs: reportedMs,
        flags: flags,
        notify: notify,
        scheduledTime: scheduledTime,
      ),
    );
  }

  Future<void> _finish({
    required bool cancel,
    int? reportedMs,
    SendFlags flags = SendFlags.standard,
    bool notify = true,
    int? scheduledTime,
  }) async {
    if (!_isRecording.value) return;
    final rec = _recorder;
    if (rec == null) {
      _isRecording.value = false;
      unawaited(ScreenWake.instance.release(this));
      return;
    }

    final wasPaused = _paused.value;
    await _stopMeters();
    var elapsed = _elapsed;
    final draft = wasPaused ? _draftSamples : null;
    final trim = draft == null ? VoiceTrim.full : _trim.value;
    _draftSamples = null;
    _trim.value = VoiceTrim.full;
    _isRecording.value = false;
    unawaited(ScreenWake.instance.release(this));
    _cancelDrag.value = 0;
    _locked.value = false;
    _lockDrag.value = 0;
    _paused.value = false;
    final baked = wasPaused && trim.isFull ? _previewFile : null;
    _dropPreview(deleteFile: baked == null);

    if (!wasPaused) await _closeSegment(rec);
    final segments = List<String>.from(_segments);
    _segments.clear();
    final amps = cutAmps(_amps, trim);
    _amps.clear();
    if (draft != null) {
      final from = (trim.start * draft).round();
      final to = (trim.end * draft).round();
      elapsed = (to - from) ~/ OpusOggEncoder.samplesPerMs;
    }

    final shouldCancel = cancel || _cancelled || elapsed < minMs;
    if (shouldCancel || segments.isEmpty) {
      for (final path in segments) {
        await _deleteQuietly(path);
      }
      if (baked != null) await _deleteQuietly(baked.path);
      return;
    }

    final File file;
    if (!_transcode) {
      file = File(segments.last);
    } else if (baked != null) {
      file = baked;
      for (final path in segments) {
        await _deleteQuietly(path);
      }
    } else {
      final encoded = await OpusOggEncoder.encodeWavFiles(
        segments,
        start: trim.start,
        end: trim.end,
      );
      final ogg = encoded == null ? null : await _writeOgg(encoded.ogg);
      if (encoded != null && draft == null) {
        elapsed = encoded.samples ~/ OpusOggEncoder.samplesPerMs;
      }
      for (final path in segments) {
        await _deleteQuietly(path);
      }
      if (ogg == null) {
        _notify((l10n) => l10n.voiceRecordEncodeFailed);
        return;
      }
      file = ogg;
    }
    final withOptions = onRecordedWithOptions;
    if (withOptions != null && (!notify || scheduledTime != null)) {
      await withOptions(
        file,
        reportedMs ?? elapsed,
        amps,
        flags: flags,
        notify: notify,
        scheduledTime: scheduledTime,
      );
      return;
    }
    await onRecorded(file, reportedMs ?? elapsed, amps, flags);
  }

  void _notify(String Function(AppLocalizations l10n) message) {
    if (!isMounted()) return;
    final context = contextOf();
    showCustomNotification(context, message(AppLocalizations.of(context)!));
  }

  Future<File?> _writeOgg(Uint8List ogg) async {
    final dir = _dir;
    if (dir == null) return null;
    try {
      final out = File(
        '$dir/voice_${DateTime.now().microsecondsSinceEpoch}.ogg',
      );
      await out.writeAsBytes(ogg, flush: true);
      return out;
    } catch (_) {
      return null;
    }
  }

  void _discardSegments() {
    for (final path in _segments) {
      unawaited(_deleteQuietly(path));
    }
    _segments.clear();
  }

  static Future<void> _deleteQuietly(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    unawaited(ScreenWake.instance.release(this));
    _timer?.cancel();
    _ampSub?.cancel();
    _recorder?.dispose();
    final preview = _preview.value;
    _preview.value = null;
    preview?.dispose();
    final previewFile = _previewFile;
    _previewFile = null;
    if (previewFile != null) unawaited(_deleteQuietly(previewFile.path));
    final live = _path;
    if (live != null) unawaited(_deleteQuietly(live));
    _discardSegments();
    _paused.dispose();
    _preview.dispose();
    _trim.dispose();
    _isRecording.dispose();
    _elapsedMs.dispose();
    _cancelDrag.dispose();
    _amplitude.dispose();
    _waveRev.dispose();
    _locked.dispose();
    _lockDrag.dispose();
  }
}
