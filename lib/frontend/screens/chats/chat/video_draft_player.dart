import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/media/seekable_playback.dart';
import '../../../../core/utils/logger.dart';

class VideoDraftPlayer implements SeekablePlayback {
  VideoDraftPlayer._(this.controller);

  static const double _endEpsilon = 0.05;

  static Future<VideoDraftPlayer?> open(File file) async {
    final controller = VideoPlayerController.file(file);
    try {
      await controller.initialize();
      await controller.setLooping(false);
    } catch (e) {
      logger.w('VideoDraftPlayer.open: $e');
      unawaited(controller.dispose().catchError((Object _) {}));
      return null;
    }
    final player = VideoDraftPlayer._(controller);
    controller.addListener(player._sync);
    player._sync();
    return player;
  }

  final VideoPlayerController controller;
  final ValueNotifier<bool> _playing = ValueNotifier(false);
  final ValueNotifier<double> _position = ValueNotifier(0);
  final ValueNotifier<double> _duration = ValueNotifier(0);
  Timer? _ticker;
  bool _scrubbing = false;
  bool _resumeAfterScrub = false;
  bool _disposed = false;

  @override
  ValueListenable<bool> get playing => _playing;

  @override
  ValueListenable<double> get position => _position;

  @override
  ValueListenable<double> get duration => _duration;

  @override
  bool get scrubbing => _scrubbing;

  int get durationMs => controller.value.duration.inMilliseconds;

  static double _seconds(Duration d) =>
      d.inMicroseconds / Duration.microsecondsPerSecond;

  void _sync() {
    if (_disposed) return;
    final value = controller.value;
    _duration.value = _seconds(value.duration);
    if (!_scrubbing) _position.value = _seconds(value.position);
    final playing = value.isPlaying && !value.isCompleted;
    if (_playing.value != playing) {
      _playing.value = playing;
      playing ? _startTicker() : _stopTicker();
    }
  }

  void _startTicker() {
    _ticker ??= Timer.periodic(const Duration(milliseconds: 50), (_) async {
      final at = await controller.position;
      if (_disposed || _scrubbing || at == null) return;
      _position.value = _seconds(at);
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  Future<void> toggle() async {
    if (_disposed) return;
    if (controller.value.isPlaying) {
      await controller.pause();
      return;
    }
    if (_position.value >= _duration.value - _endEpsilon) {
      await seekTo(0);
    }
    await controller.play();
  }

  Future<void> pause() async {
    if (_disposed) return;
    await controller.pause();
  }

  @override
  Future<void> seekTo(double seconds) async {
    if (_disposed) return;
    final total = _duration.value;
    final target = total > 0 ? seconds.clamp(0.0, total) : 0.0;
    _position.value = target;
    await controller.seekTo(
      Duration(microseconds: (target * Duration.microsecondsPerSecond).round()),
    );
  }

  @override
  void scrubStart() {
    if (_scrubbing || _disposed) return;
    _scrubbing = true;
    _resumeAfterScrub = controller.value.isPlaying;
    if (_resumeAfterScrub) unawaited(controller.pause());
  }

  @override
  void scrubTo(double seconds) {
    final total = _duration.value;
    _position.value = total > 0 ? seconds.clamp(0.0, total) : 0;
  }

  @override
  Future<void> scrubEnd() async {
    if (!_scrubbing) return;
    _scrubbing = false;
    final resume = _resumeAfterScrub;
    _resumeAfterScrub = false;
    await seekTo(_position.value);
    if (resume && !_disposed) await controller.play();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _stopTicker();
    controller.removeListener(_sync);
    await controller.dispose();
    _playing.dispose();
    _position.dispose();
    _duration.dispose();
  }
}
