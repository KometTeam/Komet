import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/calls/call_proximity.dart';
import 'package:komet/core/calls/call_session.dart';
import 'package:komet/core/calls/ws2_signaling.dart';

CallSession _session() => CallSession(
  ws2Config: Ws2Config(uri: Uri.parse('wss://calls.invalid/ws'), userId: 1001),
  role: CallRole.caller,
);

bool _wanted({
  CallSessionState state = CallSessionState.active,
  bool speaker = false,
  bool localVideo = false,
  bool localScreen = false,
  bool peerVideo = false,
}) => CallProximity.wanted(
  state: state,
  speaker: speaker,
  localVideo: localVideo,
  localScreen: localScreen,
  peerVideo: peerVideo,
);

void main() {
  test('a voice call through the earpiece blanks the screen at the ear', () {
    expect(_wanted(), isTrue);
    expect(_wanted(state: CallSessionState.connecting), isTrue);
    expect(_wanted(state: CallSessionState.ringing), isTrue);
  });

  test('the screen stays on whenever it is being looked at', () {
    expect(_wanted(speaker: true), isFalse);
    expect(_wanted(localVideo: true), isFalse);
    expect(_wanted(localScreen: true), isFalse);
    expect(_wanted(peerVideo: true), isFalse);
    expect(_wanted(state: CallSessionState.ended), isFalse);
  });

  test('the sensor follows the call and lets go when it is gone', () async {
    final applied = <bool>[];
    final proximity = CallProximity(
      apply: (enabled) async => applied.add(enabled),
    );

    proximity.follow(_session());
    proximity.follow(null);

    expect(applied, [true, false]);
  });

  test('the platform is told only about changes', () async {
    final applied = <bool>[];
    final proximity = CallProximity(
      apply: (enabled) async => applied.add(enabled),
    );
    final session = _session();

    proximity.follow(session);
    proximity.follow(session);

    expect(applied, [true]);
  });
}
