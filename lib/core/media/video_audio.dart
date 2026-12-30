import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../calls/active_call.dart';
import '../utils/logger.dart';
import 'voice_playback_session.dart';

abstract final class VideoAudio {
  static VideoPlayerOptions get silent =>
      VideoPlayerOptions(mixWithOthers: true);

  static VideoPlayerOptions get audible =>
      VideoPlayerOptions(mixWithOthers: false);
}

class VideoNoteAudioFocus {
  VideoNoteAudioFocus({
    Future<bool> Function(VoidCallback onLoss)? request,
    Future<void> Function()? abandon,
  }) : _request = request ?? _requestPlatform,
       _abandon = abandon ?? _abandonPlatform;

  static final VideoNoteAudioFocus instance = VideoNoteAudioFocus();

  final Future<bool> Function(VoidCallback onLoss) _request;
  final Future<void> Function() _abandon;
  VideoPlayerController? _source;
  bool _held = false;
  bool _requesting = false;

  bool get held => _held;

  void follow(VideoPlayerController? controller) {
    if (identical(controller, _source)) return;
    _source?.removeListener(_sync);
    _source = controller;
    controller?.addListener(_sync);
    _sync();
  }

  static bool audible(VideoPlayerValue value) =>
      value.isPlaying && value.volume > 0;

  void _sync() {
    final source = _source;
    if (source != null && audible(source.value)) {
      unawaited(_claim());
    } else {
      unawaited(_release());
    }
  }

  Future<void> _claim() async {
    if (_held || _requesting) return;
    _requesting = true;
    try {
      _held = await _request(_onLoss);
    } catch (e) {
      logger.w('VideoNoteAudioFocus: $e');
    } finally {
      _requesting = false;
    }
    if (_held && !_audibleNow) unawaited(_release());
  }

  bool get _audibleNow {
    final source = _source;
    return source != null && audible(source.value);
  }

  Future<void> _release() async {
    if (!_held) return;
    _held = false;
    try {
      await _abandon();
    } catch (e) {
      logger.w('VideoNoteAudioFocus: $e');
    }
  }

  void _onLoss() {
    _held = false;
    _source?.pause();
  }

  static StreamSubscription<AudioInterruptionEvent>? _interruptions;

  static Future<bool> _requestPlatform(VoidCallback onLoss) async {
    if (ActiveCall.instance.current.value != null) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => _requestAndroid(onLoss),
      TargetPlatform.iOS => _requestIos(onLoss),
      _ => false,
    };
  }

  static Future<void> _abandonPlatform() => switch (defaultTargetPlatform) {
    TargetPlatform.android => AndroidAudioManager().abandonAudioFocus(),
    TargetPlatform.iOS => _abandonIos(),
    _ => Future.value(),
  };

  static Future<bool> _requestAndroid(VoidCallback onLoss) =>
      AndroidAudioManager().requestAudioFocus(
        AndroidAudioFocusRequest(
          gainType: AndroidAudioFocusGainType.gainTransient,
          audioAttributes: const AndroidAudioAttributes(
            contentType: AndroidAudioContentType.speech,
            usage: AndroidAudioUsage.media,
          ),
          onAudioFocusChanged: (focus) {
            if (focus == AndroidAudioFocus.loss ||
                focus == AndroidAudioFocus.lossTransient) {
              onLoss();
            }
          },
        ),
      );

  static Future<bool> _requestIos(VoidCallback onLoss) async {
    final session = await AudioSession.instance;
    await session.configure(VoicePlaybackSession.configuration);
    final active = await session.setActive(true);
    if (!active) return false;
    await _interruptions?.cancel();
    _interruptions = session.interruptionEventStream.listen((event) {
      if (event.begin) onLoss();
    });
    return true;
  }

  static Future<void> _abandonIos() async {
    await _interruptions?.cancel();
    _interruptions = null;
    final session = await AudioSession.instance;
    await session.setActive(
      false,
      avAudioSessionSetActiveOptions:
          AVAudioSessionSetActiveOptions.notifyOthersOnDeactivation,
    );
  }
}
