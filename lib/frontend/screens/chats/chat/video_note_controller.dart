import '../../../../backend/modules/messages.dart' show SendFlags;
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show PlatformException, rootBundle;
import 'package:lottie/lottie.dart' show AssetLottie;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../widgets/glossy_pill.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../core/config/app_camera.dart';
import '../../../../core/config/app_video_note_quality.dart';
import '../../../../core/media/native_video_note_recorder.dart';
import '../../../../core/utils/haptics.dart';
import '../../../../core/utils/logger.dart';
import '../../../../core/utils/screen_wake.dart';
import '../../../widgets/custom_notification.dart';
import '../../../widgets/lottie_slash_icon.dart';
import 'video_draft_player.dart';
import 'view/voice_draft.dart';
import 'voice_record_controller.dart';
import '../../../../core/config/app_frost.dart';

const String _flashIcon = 'assets/lottie/ic_flash_on_to_off.json';

class VideoNoteController implements DraftRecorder {
  VideoNoteController({
    required this.contextOf,
    required this.isMounted,
    required this.onRecorded,
    required this.formatElapsed,
    required this.bottomInset,
    this.onRecordedWithOptions,
    NativeVideoNoteRecorder? recorder,
  }) : _rec = recorder ?? NativeVideoNoteRecorder();

  final BuildContext Function() contextOf;
  final bool Function() isMounted;
  final Future<void> Function(File file, int durationMs, SendFlags flags)
  onRecorded;
  final Future<void> Function(
    File file,
    int durationMs, {
    SendFlags flags,
    bool notify,
    int? scheduledTime,
  })?
  onRecordedWithOptions;
  final String Function(int ms) formatElapsed;
  final double Function() bottomInset;

  final NativeVideoNoteRecorder _rec;
  final ValueNotifier<bool> _videoNoteMode = ValueNotifier(false);
  final ValueNotifier<int?> _textureId = ValueNotifier(null);
  final ValueNotifier<bool> _camReady = ValueNotifier(false);
  final ValueNotifier<bool> _isRecording = ValueNotifier(false);
  final ValueNotifier<int> _elapsedMs = ValueNotifier(0);
  final ValueNotifier<double> _cancelDrag = ValueNotifier(0);
  final ValueNotifier<bool> _locked = ValueNotifier(false);
  final ValueNotifier<double> _lockDrag = ValueNotifier(0);
  final ValueNotifier<bool> _flashOn = ValueNotifier(false);
  final ValueNotifier<bool> _paused = ValueNotifier(false);
  final ValueNotifier<VideoDraftPlayer?> _preview = ValueNotifier(null);
  final ValueNotifier<VoiceTrim> _trim = ValueNotifier(VoiceTrim.full);
  final Stopwatch _stopwatch = Stopwatch();
  final List<String> _segments = [];
  final List<double> _amps = [];
  @override
  final VoiceDraftStage stage = VoiceDraftStage();
  Timer? _timer;
  Timer? _ampTimer;
  bool _ampBusy = false;
  String? _draftPath;
  int _baseMs = 0;
  Future<void> _lane = Future.value();
  bool _disposed = false;
  bool _cancelled = false;
  bool _stopRequested = false;
  bool? _frontOverride;
  bool _switchingCamera = false;

  bool get _front => _frontOverride ?? !AppVideoNoteRearCamera.current.value;

  static const int maxMs = 60000;
  static const double _lockThreshold = 90;

  ValueListenable<bool> get videoNoteMode => _videoNoteMode;
  ValueListenable<bool> get camReady => _camReady;
  @override
  ValueListenable<bool> get isRecording => _isRecording;
  @override
  ValueListenable<int> get elapsedMs => _elapsedMs;
  ValueListenable<double> get cancelDrag => _cancelDrag;
  @override
  ValueListenable<bool> get locked => _locked;
  @override
  ValueListenable<bool> get paused => _paused;
  @override
  ValueListenable<VideoDraftPlayer?> get preview => _preview;
  @override
  ValueListenable<VoiceTrim> get trim => _trim;
  @override
  List<double> get amps => _amps;
  @override
  bool get canPause => !_stub;
  @override
  bool get supportsTrim => false;
  @override
  bool get canTrim => false;
  @override
  double get trimStartSeconds => 0;
  @override
  double get trimEndSeconds => _preview.value?.duration.value ?? _baseMs / 1000;
  @override
  double clampToTrim(double seconds) =>
      seconds.clamp(0.0, trimEndSeconds).toDouble();
  @override
  void setTrim(VoiceTrim trim) {}
  @override
  Future<void> togglePreview() async => _preview.value?.toggle();
  ValueListenable<double> get lockDrag => _lockDrag;
  ValueListenable<bool> get flashOn => _flashOn;
  ValueListenable<int?> get textureId => _textureId;

  bool get flashAvailable => _rec.hasFlash || _stub;

  bool get cameraControlsAvailable => true;

  Future<void> toggleFlash() async {
    final next = !_flashOn.value;
    _flashOn.value = _stub ? next : await _rec.setTorch(next);
    Haptics.tap();
  }

  Future<void> toggleMode() async {
    final toVideo = !_videoNoteMode.value;
    _videoNoteMode.value = toVideo;
    Haptics.tap();
    if (toVideo) {
      await _initCamera();
    } else {
      await _disposeCamera();
    }
  }

  bool get _stub => !_rec.isAvailable;

  Future<void> _initCamera() async {
    unawaited(AssetLottie(_flashIcon).load());
    if (_stub) {
      _camReady.value = true;
      unawaited(ScreenWake.instance.acquire(this));
      _textureId.value = null;
      return;
    }
    if (_rec.textureId != null) return;
    final access = await _rec.requestAccess();
    if (!access.granted) {
      _videoNoteMode.value = false;
      _notify((l10n) => _accessMessage(l10n, access));
      return;
    }
    try {
      final ok = await _rec.init(
        front: _front,
        cameraId: _frontOverride == null
            ? AppVideoNoteCamera.customCameraId
            : null,
        size: AppVideoNoteResolution.current.value,
        fps: AppVideoNoteFps.current.value,
      );
      if (!ok) {
        _videoNoteMode.value = false;
        _notify((l10n) => l10n.videoNoteCameraUnavailable);
        return;
      }
      if (!isMounted() || !_videoNoteMode.value) {
        await _disposeCamera();
        return;
      }
      _textureId.value = _rec.textureId;
      _camReady.value = true;
      unawaited(ScreenWake.instance.acquire(this));
    } catch (e) {
      logger.w('initNoteCamera: $e');
      await _disposeCamera();
      _videoNoteMode.value = false;
      _notify(
        (l10n) => _failureMessage(l10n, e, l10n.videoNoteCameraUnavailable),
      );
    }
  }

  void _notify(String Function(AppLocalizations l10n) message) {
    if (!isMounted()) return;
    final context = contextOf();
    showCustomNotification(context, message(AppLocalizations.of(context)!));
  }

  String _accessMessage(AppLocalizations l10n, VideoNoteAccess access) {
    if (!access.camera && !access.microphone) {
      return l10n.videoNoteNeedCameraAndMic;
    }
    return access.camera
        ? l10n.videoNoteNoMicAccess
        : l10n.videoNoteNoCameraAccess;
  }

  String _failureMessage(AppLocalizations l10n, Object error, String fallback) {
    if (error is! PlatformException) return fallback;
    return switch (error.code) {
      'NO_CAMERA_PERMISSION' => l10n.videoNoteNoCameraAccess,
      'NO_MIC_PERMISSION' => l10n.videoNoteNoMicAccess,
      'NO_CAMERA' => l10n.videoNoteCameraUnavailable,
      'NOT_READY' => l10n.videoNoteCameraNotReady,
      _ => fallback,
    };
  }

  Future<void> _disposeCamera() async {
    _camReady.value = false;
    unawaited(ScreenWake.instance.release(this));
    _textureId.value = null;
    if (!_stub) await _rec.dispose();
  }

  Future<void> start() async {
    if (_isRecording.value) return;
    _stopRequested = false;
    if (!_stub && _rec.textureId == null) {
      await _initCamera();
      if (_rec.textureId == null) return;
    }
    try {
      if (!_stub) await _rec.start();
      if (!isMounted()) {
        if (!_stub) await _rec.stop();
        return;
      }
      _discardSegments();
      _amps.clear();
      _baseMs = 0;
      _paused.value = false;
      _stopwatch
        ..reset()
        ..start();
      _elapsedMs.value = 0;
      _cancelDrag.value = 0;
      _lockDrag.value = 0;
      _locked.value = false;
      _cancelled = false;
      _isRecording.value = true;
      FocusManager.instance.primaryFocus?.unfocus();
      Haptics.send();
      _startMeters();
      if (_stopRequested) {
        _stopRequested = false;
        await stop(cancel: false);
      }
    } catch (e) {
      logger.w('startNoteRecording: $e');
      _isRecording.value = false;
      _notify((l10n) => _failureMessage(l10n, e, l10n.videoNoteStartFailed));
    }
  }

  int get _elapsed => _baseMs + _stopwatch.elapsedMilliseconds;

  void _startMeters() {
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      final ms = _elapsed;
      _elapsedMs.value = ms >= maxMs ? maxMs : ms;
      if (ms >= maxMs) unawaited(stop(cancel: false));
    });
    if (_stub) return;
    _ampTimer = Timer.periodic(const Duration(milliseconds: 70), (_) async {
      if (_ampBusy) return;
      _ampBusy = true;
      try {
        final level = await _rec.amplitude();
        if (_isRecording.value && !_paused.value) _amps.add(level);
      } finally {
        _ampBusy = false;
      }
    });
  }

  void _stopMeters() {
    _timer?.cancel();
    _timer = null;
    _ampTimer?.cancel();
    _ampTimer = null;
    _stopwatch.stop();
    _elapsedMs.value = math.min(_elapsed, maxMs);
  }

  Future<void> _serial(Future<void> Function() task) {
    final next = _lane.then((_) => task());
    _lane = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  @override
  Future<void> pause() => _serial(() async {
    if (!canPause || !_isRecording.value || !_locked.value || _paused.value) {
      return;
    }
    _paused.value = true;
    Haptics.selection();
    _stopMeters();
    _baseMs = _elapsed;
    _stopwatch.reset();
    await _closeSegment();
    if (_segments.isEmpty) {
      _notify((l10n) => l10n.videoNoteSaveFailed);
      await _finish(cancel: true);
      return;
    }
    final draft = await _mergedDraft();
    if (draft == null) {
      _notify((l10n) => l10n.videoNoteSaveFailed);
      return;
    }
    final player = await VideoDraftPlayer.open(File(draft));
    if (player == null) return;
    if (_disposed || !_isRecording.value || !_paused.value) {
      unawaited(player.dispose());
      return;
    }
    if (player.durationMs > 0) {
      _baseMs = player.durationMs;
      _elapsedMs.value = math.min(_baseMs, maxMs);
    }
    _preview.value = player;
  });

  @override
  Future<void> resume() => _serial(() async {
    if (!_isRecording.value || !_paused.value) return;
    if (_baseMs >= maxMs) return;
    await _preview.value?.pause();
    try {
      await _restartCamera();
    } catch (e) {
      logger.w('resumeNoteRecording: $e');
      _notify((l10n) => _failureMessage(l10n, e, l10n.videoNoteStartFailed));
      return;
    }
    if (_disposed) return;
    _dropPreview();
    _paused.value = false;
    _stopwatch
      ..reset()
      ..start();
    _startMeters();
    Haptics.send();
  });

  Future<void> suspend() async {
    if (!_isRecording.value) return;
    if (_paused.value) {
      await _preview.value?.pause();
      return;
    }
    if (_locked.value && canPause) {
      await pause();
      return;
    }
    await stop(cancel: true);
  }

  Future<void> _restartCamera() async {
    if (_rec.textureId == null) await _initCamera();
    try {
      await _rec.start();
    } on PlatformException catch (e) {
      if (e.code != 'NOT_READY' && e.code != 'START_FAILED') rethrow;
      await _disposeCamera();
      await _initCamera();
      await _rec.start();
    }
  }

  Future<void> _closeSegment() async {
    String? path;
    try {
      path = _stub ? await _stubClip() : await _rec.stop();
    } catch (e) {
      logger.w('stopNoteRecording: $e');
    }
    if (path != null) _segments.add(path);
  }

  Future<String?> _mergedDraft() async {
    if (_segments.length == 1) return _segments.single;
    final merged = await _merge(_segments);
    _draftPath = merged;
    return merged;
  }

  Future<String?> _merge(List<String> segments) async {
    try {
      final dir = await getTemporaryDirectory();
      final out =
          '${dir.path}/note_${DateTime.now().microsecondsSinceEpoch}.mp4';
      return await _rec.merge(List.of(segments), out);
    } catch (e) {
      logger.w('mergeNoteSegments: $e');
      return null;
    }
  }

  void _dropPreview() {
    final player = _preview.value;
    _preview.value = null;
    if (player != null) {
      unawaited(player.pause());
      SchedulerBinding.instance.endOfFrame.then((_) => player.dispose());
    }
    final draft = _draftPath;
    _draftPath = null;
    if (draft != null) unawaited(_deleteQuietly(draft));
  }

  void _restoreDraft(List<String> segments, List<double> amps, int elapsed) {
    _segments.addAll(segments);
    _amps.addAll(amps);
    _baseMs = elapsed;
    _stopwatch.reset();
    _elapsedMs.value = elapsed;
    _locked.value = true;
    _paused.value = true;
    _isRecording.value = true;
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

  Future<String?> _stubClip() async {
    try {
      final data = await rootBundle.load('assets/debug/fake_video_note.mp4');
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/note_stub_${DateTime.now().millisecondsSinceEpoch}.mp4',
      );
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      return file.path;
    } catch (e) {
      logger.w('VideoNoteController._stubClip: $e');
      return null;
    }
  }

  Future<void> flipCamera() async {
    if (_stub) {
      Haptics.tap();
      return;
    }
    if (!_camReady.value || _switchingCamera) return;
    _switchingCamera = true;
    try {
      final ok = await _rec.switchCamera();
      if (ok) {
        _frontOverride = !_front;
        Haptics.tap();
      }
    } finally {
      _switchingCamera = false;
    }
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

    final drag = (-offsetFromOrigin.dx / VoiceRecordController.cancelThreshold)
        .clamp(0.0, 1.0);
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
    final wasPaused = _paused.value;
    _stopMeters();
    final elapsed = math.min(wasPaused ? _baseMs : _elapsed, maxMs);
    _isRecording.value = false;
    _paused.value = false;
    _cancelDrag.value = 0;
    _lockDrag.value = 0;
    _locked.value = false;
    if (_flashOn.value) {
      _flashOn.value = false;
      unawaited(_rec.setTorch(false));
    }
    final baked = wasPaused ? _draftPath : null;
    _draftPath = null;
    _dropPreview();

    final shouldCancel =
        cancel || _cancelled || elapsed < VoiceRecordController.minMs;

    if (!wasPaused) await _closeSegment();
    final segments = List<String>.from(_segments);
    _segments.clear();
    final amps = List<double>.from(_amps);
    _amps.clear();
    _baseMs = 0;

    if (shouldCancel || segments.isEmpty) {
      for (final path in segments) {
        await _deleteQuietly(path);
      }
      if (baked != null) await _deleteQuietly(baked);
      if (!shouldCancel) _notify((l10n) => l10n.videoNoteSaveFailed);
      return;
    }

    final path = segments.length == 1
        ? segments.single
        : baked ?? await _merge(segments);
    if (path == null && !_disposed && !_isRecording.value) {
      _restoreDraft(segments, amps, elapsed);
      _notify((l10n) => l10n.videoNoteSaveFailed);
      return;
    }
    if (segments.length > 1) {
      for (final segment in segments) {
        await _deleteQuietly(segment);
      }
    }
    if (path == null) {
      _notify((l10n) => l10n.videoNoteSaveFailed);
      return;
    }

    final withOptions = onRecordedWithOptions;
    if (withOptions != null && (!notify || scheduledTime != null)) {
      await withOptions(
        File(path),
        reportedMs ?? elapsed,
        flags: flags,
        notify: notify,
        scheduledTime: scheduledTime,
      );
      return;
    }
    await onRecorded(File(path), reportedMs ?? elapsed, flags);
  }

  void dispose() {
    _disposed = true;
    unawaited(ScreenWake.instance.release(this));
    _timer?.cancel();
    _ampTimer?.cancel();
    final player = _preview.value;
    _preview.value = null;
    if (player != null) unawaited(player.dispose());
    final draft = _draftPath;
    _draftPath = null;
    if (draft != null) unawaited(_deleteQuietly(draft));
    _discardSegments();
    _paused.dispose();
    _preview.dispose();
    _trim.dispose();
    _rec.dispose();
    _textureId.dispose();
    _videoNoteMode.dispose();
    _camReady.dispose();
    _isRecording.dispose();
    _elapsedMs.dispose();
    _cancelDrag.dispose();
    _locked.dispose();
    _lockDrag.dispose();
    _flashOn.dispose();
  }
}

class VideoNoteRecordingLayer extends StatefulWidget {
  const VideoNoteRecordingLayer({super.key, required this.controller});

  final VideoNoteController controller;

  @override
  State<VideoNoteRecordingLayer> createState() =>
      _VideoNoteRecordingLayerState();
}

class _VideoNoteRecordingLayerState extends State<VideoNoteRecordingLayer>
    with SingleTickerProviderStateMixin {
  static const double _circle = 260;
  static const double _maxBlur = AppFrost.overlaySigma;

  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  @override
  void initState() {
    super.initState();
    widget.controller.isRecording.addListener(_onRecordingChanged);
  }

  void _onRecordingChanged() {
    if (widget.controller.isRecording.value) {
      _reveal.forward();
    } else {
      _reveal.reverse();
    }
  }

  @override
  void dispose() {
    widget.controller.isRecording.removeListener(_onRecordingChanged);
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final controller = widget.controller;
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: _reveal,
        builder: (context, child) {
          final t = Curves.easeOut.transform(_reveal.value);
          if (t <= 0.001) return const SizedBox.shrink();
          return Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(
                        sigmaX: _maxBlur * t,
                        sigmaY: _maxBlur * t,
                      ),
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.35 * t),
                      ),
                    ),
                  ),
                ),
              ),
              const Positioned.fill(
                child: AbsorbPointer(child: SizedBox.expand()),
              ),
              Opacity(opacity: t, child: child),
            ],
          );
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: Center(
                child: _DraftTapTarget(
                  controller: controller,
                  child: ValueListenableBuilder<int>(
                    valueListenable: controller.elapsedMs,
                    builder: (context, ms, child) => CustomPaint(
                      foregroundPainter: _NoteProgressPainter(
                        progress: (ms / VideoNoteController.maxMs).clamp(
                          0.0,
                          1.0,
                        ),
                        color: Colors.white,
                      ),
                      child: child,
                    ),
                    child: SizedBox(
                      width: _circle,
                      height: _circle,
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: ClipOval(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ValueListenableBuilder<int?>(
                                valueListenable: controller.textureId,
                                builder: (context, texId, _) => texId == null
                                    ? _StubPreview(controller: controller)
                                    : Texture(textureId: texId),
                              ),
                              _DraftVideo(controller: controller),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom:
                  MediaQuery.paddingOf(context).bottom +
                  widget.controller.bottomInset() +
                  12,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _CameraControls(controller: controller, cs: cs),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DraftTapTarget extends StatelessWidget {
  const _DraftTapTarget({required this.controller, required this.child});

  final VideoNoteController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoDraftPlayer?>(
      valueListenable: controller.preview,
      builder: (context, player, child) => IgnorePointer(
        ignoring: player == null,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: controller.togglePreview,
          child: child,
        ),
      ),
      child: child,
    );
  }
}

class _DraftVideo extends StatelessWidget {
  const _DraftVideo({required this.controller});

  final VideoNoteController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoDraftPlayer?>(
      valueListenable: controller.preview,
      builder: (context, player, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: player == null || player.controller.value.size.isEmpty
            ? const SizedBox.expand(key: ValueKey('draft-video-none'))
            : FittedBox(
                key: ValueKey(player),
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: player.controller.value.size.width,
                  height: player.controller.value.size.height,
                  child: VideoPlayer(player.controller),
                ),
              ),
      ),
    );
  }
}

class _StubPreview extends StatelessWidget {
  const _StubPreview({required this.controller});

  final VideoNoteController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: controller.elapsedMs,
      builder: (context, ms, _) {
        final hue = (ms / 40) % 360;
        return ColoredBox(
          color: HSVColor.fromAHSV(1, hue, 0.45, 0.35).toColor(),
          child: const Center(
            child: Icon(Symbols.videocam, size: 64, color: Colors.white54),
          ),
        );
      },
    );
  }
}

class _CameraControls extends StatelessWidget {
  const _CameraControls({required this.controller, required this.cs});

  final VideoNoteController controller;
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    return GlossyPill(
      color: cs.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(26),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      depth: 10,
      elevated: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (controller.cameraControlsAvailable)
            _ControlButton(
              onTap: controller.flipCamera,
              child: Icon(
                Symbols.flip_camera_ios,
                size: 24,
                color: cs.onSurface,
                fill: 1,
              ),
            ),
          if (controller.flashAvailable)
            ValueListenableBuilder<bool>(
              valueListenable: controller.flashOn,
              builder: (context, on, _) => _ControlButton(
                onTap: controller.toggleFlash,
                child: LottieSlashIcon(
                  asset: _flashIcon,
                  slashed: !on,
                  color: on ? cs.primary : cs.onSurface,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 26,
      child: Padding(padding: const EdgeInsets.all(8), child: child),
    );
  }
}

class _NoteProgressPainter extends CustomPainter {
  const _NoteProgressPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  static const double _stroke = 4;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final circle = (Offset.zero & size).deflate(_stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(circle, -math.pi / 2, math.pi * 2 * progress, false, paint);
  }

  @override
  bool shouldRepaint(_NoteProgressPainter old) => old.progress != progress;
}
