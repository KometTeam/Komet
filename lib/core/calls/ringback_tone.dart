import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../media/desktop_audio_backend.dart';
import '../utils/logger.dart';
import 'active_call.dart';
import 'call_bridge.dart';
import 'call_session.dart';
import 'ringback_wav.dart';

abstract class RingbackOutput {
  Future<void> start();

  Future<void> stop();

  static RingbackOutput platform() {
    if (!kIsWeb && Platform.isAndroid) return const _NativeRingback();
    return _SynthRingback();
  }
}

class _NativeRingback implements RingbackOutput {
  const _NativeRingback();

  @override
  Future<void> start() => CallBridge.instance.setRingback(true);

  @override
  Future<void> stop() => CallBridge.instance.setRingback(false);
}

class _SynthRingback implements RingbackOutput {
  AudioPlayer? _player;

  @override
  Future<void> start() async {
    try {
      if (!kIsWeb && (Platform.isLinux || Platform.isWindows)) {
        DesktopAudioBackend.ensureRegistered();
      }
      final player = _player ??= AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
      );
      await player.setAudioSource(AudioSource.file(await _file()));
      await player.setLoopMode(LoopMode.one);
      unawaited(player.play());
    } catch (e) {
      logger.w('[call] ringback failed: $e');
    }
  }

  @override
  Future<void> stop() async {
    final player = _player;
    _player = null;
    if (player == null) return;
    try {
      await player.stop();
    } finally {
      await player.dispose();
    }
  }

  static Future<String>? _path;

  static Future<String> _file() => _path ??= () async {
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, 'komet_ringback.wav'));
    await file.writeAsBytes(ringbackWav(), flush: true);
    return file.path;
  }();
}

class RingbackTone {
  RingbackTone({RingbackOutput? output})
    : _output = output ?? RingbackOutput.platform();

  static final RingbackTone instance = RingbackTone();

  final RingbackOutput _output;
  CallSession? _session;
  StreamSubscription<CallSessionState>? _state;
  bool _playing = false;
  bool _started = false;

  bool get playing => _playing;

  static bool wanted({
    required CallRole role,
    required CallSessionState state,
  }) => role == CallRole.caller && state == CallSessionState.ringing;

  void start() {
    if (_started) return;
    _started = true;
    ActiveCall.instance.current.addListener(_onCall);
    _onCall();
  }

  void _onCall() => follow(ActiveCall.instance.current.value?.session);

  void follow(CallSession? session) {
    if (identical(session, _session)) return;
    unawaited(_state?.cancel());
    _session = session;
    _state = session?.stateStream.listen((_) => _sync());
    _sync();
  }

  void _sync() {
    final session = _session;
    final next =
        session != null &&
        wanted(role: session.role, state: session.currentState);
    if (next == _playing) return;
    _playing = next;
    unawaited(next ? _output.start() : _output.stop());
  }
}
