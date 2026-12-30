import 'dart:async';

import 'active_call.dart';
import 'call_bridge.dart';
import 'call_session.dart';

class CallProximity {
  CallProximity({Future<void> Function(bool enabled)? apply})
    : _apply = apply ?? CallBridge.instance.setProximity;

  static final CallProximity instance = CallProximity();

  final Future<void> Function(bool enabled) _apply;
  CallSession? _session;
  StreamSubscription<void>? _info;
  StreamSubscription<CallSessionState>? _state;
  bool _enabled = false;
  bool _started = false;

  static bool wanted({
    required CallSessionState state,
    required bool speaker,
    required bool localVideo,
    required bool localScreen,
    required bool peerVideo,
  }) =>
      state != CallSessionState.ended &&
      !speaker &&
      !localVideo &&
      !localScreen &&
      !peerVideo;

  void start() {
    if (_started) return;
    _started = true;
    ActiveCall.instance.current.addListener(_onCall);
    _onCall();
  }

  void _onCall() => follow(ActiveCall.instance.current.value?.session);

  void follow(CallSession? session) {
    if (identical(session, _session)) return;
    unawaited(_info?.cancel());
    unawaited(_state?.cancel());
    _session = session;
    _info = session?.infoUpdates.listen((_) => _sync());
    _state = session?.stateStream.listen((_) => _sync());
    _sync();
  }

  void _sync() {
    final session = _session;
    final next =
        session != null &&
        wanted(
          state: session.currentState,
          speaker: session.isSpeaker,
          localVideo: session.localVideo,
          localScreen: session.localScreen,
          peerVideo: session.peerVideo,
        );
    if (next == _enabled) return;
    _enabled = next;
    unawaited(_apply(next));
  }
}
