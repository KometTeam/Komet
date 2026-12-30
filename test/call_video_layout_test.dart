import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:komet/core/calls/call_session.dart';
import 'package:komet/core/calls/sfu_data_channel.dart';
import 'package:komet/core/calls/ws2_signaling.dart';

const _selfId = 1001;

CallSession _session() => CallSession(
  ws2Config: Ws2Config(
    uri: Uri.parse('wss://calls.invalid/ws'),
    userId: _selfId,
  ),
  role: CallRole.joiner,
  isGroup: true,
);

Future<void> _join(
  CallSession session,
  int id, {
  bool video = false,
  bool screen = false,
}) => session.debugHandleNotification({
  'notification': 'participant-joined',
  'participant': {
    'id': id,
    'externalId': {'id': '${id + 500}'},
    'mediaSettings': {
      'isAudioEnabled': true,
      'isVideoEnabled': video,
      'isScreenSharingEnabled': screen,
    },
    'roles': const <String>[],
  },
});

List<int> _str(String value) {
  final bytes = utf8.encode(value);
  return [0xA0 | bytes.length, ...bytes];
}

SfuSlotSource _slot(int slot, String? key, [int sequence = 1]) =>
    SfuSlotSource(slot: slot, trackKey: key, sequenceNumber: sequence);

void main() {
  test('без запроса от экрана просит все камеры и трансляции', () async {
    final session = _session();
    await _join(session, _selfId, video: true);
    await _join(session, 2, video: true);
    await _join(session, 3);
    await _join(session, 4, screen: true);

    final layout = session.debugDisplayLayout();

    expect(layout.layouts, {
      'u2:sCAMERA': 'sz=640x360:fit=cv',
      'u4:sSCREEN': 'sz=640x360:fit=cv',
    });
    expect(layout.cameras, [2]);
  });

  test('просит только видимые видео под размер плитки', () async {
    final session = _session();
    await _join(session, _selfId, video: true);
    await _join(session, 2, video: true);
    await _join(session, 3, video: true);
    await _join(session, 4);

    session.setVideoRequests({
      (_selfId, CallVideoSource.camera): (
        size: const Size(900, 700),
        cover: true,
      ),
      (2, CallVideoSource.camera): (size: const Size(500, 380), cover: true),
      (4, CallVideoSource.camera): (size: const Size(500, 380), cover: true),
    });
    final layout = session.debugDisplayLayout();

    expect(layout.layouts, {'u2:sCAMERA': 'sz=480x360:fit=cv'});
    expect(layout.cameras, [2]);
  });

  test('на сцене трансляция идёт в 1280x720 целиком', () async {
    final session = _session();
    await _join(session, _selfId);
    await _join(session, 2, video: true, screen: true);

    session.setVideoRequests({
      (2, CallVideoSource.screen): CallSession.stageVideoRequest,
      (2, CallVideoSource.camera): (size: const Size(320, 240), cover: true),
    });

    expect(session.debugDisplayLayout().layouts, {
      'u2:sSCREEN': 'sz=1280x720:fit=cn',
      'u2:sCAMERA': 'sz=320x240:fit=cv',
    });
  });

  test('камер в раскладке не больше десяти', () async {
    final session = _session();
    await _join(session, _selfId);
    for (var id = 2; id <= 14; id++) {
      await _join(session, id, video: true);
    }

    session.setVideoRequests({
      for (var id = 2; id <= 14; id++)
        (id, CallVideoSource.camera): (size: const Size(320, 240), cover: true),
    });
    final layout = session.debugDisplayLayout();

    expect(layout.cameras, [for (var id = 2; id <= 11; id++) id]);
    expect(layout.layouts, hasLength(10));
  });

  test('уведомление AudioActivity даёт список говорящих', () async {
    final channel = SfuNotificationChannel();
    final received = <Set<String>>[];
    final sub = channel.audioActivity.listen(received.add);

    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(
        Uint8List.fromList([
          0x01,
          0x82,
          0xA2,
          0x75,
          0x37,
          0x01,
          0xA2,
          0x75,
          0x39,
          0x02,
        ]),
      ),
    );
    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(
        Uint8List.fromList([0x02, 0x92, 0x01, 0x02]),
      ),
    );
    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(Uint8List.fromList([0x02, 0x90])),
    );
    await Future<void>.delayed(Duration.zero);

    expect(received, [
      {'u7', 'u9'},
      <String>{},
    ]);
    await sub.cancel();
    await channel.dispose();
  });

  test('сеть и зависшее видео приходят по служебному каналу SFU', () async {
    final channel = SfuNotificationChannel();
    final stalled = <Set<String>>[];
    final network = <Map<String, double>>[];
    final subs = [
      channel.stalledVideo.listen(stalled.add),
      channel.networkStatus.listen(network.add),
    ];

    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(
        Uint8List.fromList([0x01, 0x81, 0xA2, 0x75, 0x37, 0x05]),
      ),
    );
    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(Uint8List.fromList([0x04, 0x91, 0x05])),
    );
    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(
        Uint8List.fromList([0x06, 0x81, 0x05, 0x19]),
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(stalled, [
      {'u7'},
    ]);
    expect(network, [
      {'u7': 0.25},
    ]);
    for (final sub in subs) {
      await sub.cancel();
    }
    await channel.dispose();
  });

  test('раздача видеослотов приходит по служебному каналу SFU', () async {
    final channel = SfuNotificationChannel();
    final received = <List<SfuSlotSource>>[];
    final sub = channel.slotSources.listen(received.add);

    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(
        Uint8List.fromList([
          0x01,
          0x82,
          ..._str('u7:sCAMERA'),
          0x05,
          ..._str('u9:sCAMERA'),
          0x06,
        ]),
      ),
    );
    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(
        Uint8List.fromList([
          0x07,
          0x84,
          0x00,
          0x95,
          0x06,
          0xC0,
          0x03,
          0xC2,
          0xC0,
          0x01,
          0x95,
          0x05,
          0xCE,
          0x80,
          0x00,
          0x30,
          0x39,
          0x03,
          0xC2,
          0xC3,
          0x02,
          0x95,
          0xC0,
          0xC0,
          0x04,
          0xC2,
          0xC0,
          0x03,
          0x95,
          0x2A,
          0xC0,
          0x04,
          0xC2,
          0xC0,
        ]),
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(received, hasLength(1));
    final sources = {for (final s in received.single) s.slot: s};
    expect(sources.keys, unorderedEquals([0, 1, 2]));
    expect(sources[0]!.trackKey, 'u9:sCAMERA');
    expect(sources[0]!.sequenceNumber, 3);
    expect(sources[0]!.suspend, isNull);
    expect(sources[1]!.trackKey, 'u7:sCAMERA');
    expect(sources[1]!.suspend, isTrue);
    expect(sources[2]!.trackKey, isNull);
    await sub.cancel();
    await channel.dispose();
  });

  test('видеослот привязан к тому участнику, которого назвал сервер', () async {
    final session = _session();
    await _join(session, _selfId, video: true);
    await _join(session, 2, video: true);
    await _join(session, 3, video: true);

    await session.debugSfuSlotSources([
      _slot(0, 'u3:sCAMERA'),
      _slot(1, 'u2:sCAMERA'),
    ]);
    expect(session.debugSlotParticipants, {0: 3, 1: 2});

    await session.debugSfuSlotSources([
      _slot(0, 'u2:sCAMERA', 2),
      _slot(1, 'u3:sCAMERA', 2),
    ]);
    expect(session.debugSlotParticipants, {0: 2, 1: 3});

    await session.debugSfuSlotSources([_slot(4, 'u3:d1:sCAMERA', 3)]);
    expect(session.debugSlotParticipants, {0: 2, 4: 3});

    await session.debugSfuSlotSources([
      _slot(0, null, 4),
      _slot(5, 'u2:sSCREEN', 4),
    ]);
    expect(session.debugSlotParticipants, {4: 3});
  });

  test('устаревшая раздача отбрасывается и для второго устройства', () async {
    final session = _session();
    await _join(session, _selfId, video: true);
    await _join(session, 2, video: true);
    await _join(session, 3, video: true);
    await session.debugSfuSlotSources([_slot(2, 'u2:sCAMERA', 5)]);
    session.debugLayoutStopped('u3:sCAMERA', 10);

    await session.debugSfuSlotSources([_slot(2, 'u3:d1:sCAMERA', 9)]);
    expect(session.debugSlotParticipants, {2: 2});

    await session.debugSfuSlotSources([_slot(2, 'u3:d1:sCAMERA', 11)]);
    expect(session.debugSlotParticipants, {2: 3});
  });

  test('пачка раздач применяется по очереди, побеждает последняя', () async {
    final session = _session();
    await _join(session, _selfId, video: true);
    await _join(session, 2, video: true);
    await _join(session, 3, video: true);

    await Future.wait([
      session.debugSfuSlotSources([_slot(0, 'u2:sCAMERA', 1)]),
      session.debugSfuSlotSources([_slot(0, 'u3:sCAMERA', 2)]),
      session.debugSfuSlotSources([_slot(1, 'u2:sCAMERA', 3)]),
    ]);
    expect(session.debugSlotParticipants, {0: 3, 1: 2});
  });

  test('раздача слотов сервером без команды (-1) привязывает камеры', () async {
    final channel = SfuNotificationChannel();
    final session = _session();
    await _join(session, _selfId);
    await _join(session, 2, video: true);
    await _join(session, 3, video: true);
    await _join(session, 4, video: true);
    final sub = channel.slotSources.listen(session.debugSfuSlotSources);

    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(
        Uint8List.fromList([
          0x01,
          0x83,
          ..._str('u3:sCAMERA'),
          0x00,
          ..._str('u4:sCAMERA'),
          0x01,
          ..._str('u2:sCAMERA'),
          0x02,
        ]),
      ),
    );
    channel.debugHandle(
      RTCDataChannelMessage.fromBinary(
        Uint8List.fromList([
          0x07,
          0x83,
          0x00,
          0x95,
          0x01,
          0xC0,
          0xFF,
          0x00,
          0xC0,
          0x01,
          0x95,
          0x00,
          0xC0,
          0xFF,
          0x00,
          0xC0,
          0x02,
          0x95,
          0x02,
          0xC0,
          0xFF,
          0x00,
          0xC0,
        ]),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(session.debugSlotParticipants, {0: 4, 1: 3, 2: 2});
    await sub.cancel();
    await channel.dispose();
  });

  test('сессия раскладывает сеть и зависание по участникам', () async {
    final session = _session();
    await _join(session, _selfId);
    await _join(session, 2, video: true);
    await _join(session, 3, video: true);

    session.debugSfuNetwork({'u2': 0.2, 'u3:d1': 0.9});
    session.debugSfuStalled({'u3'});
    final byId = {for (final p in session.participants) p.id: p};

    expect(byId[2]!.badNetwork, isTrue);
    expect(byId[3]!.badNetwork, isFalse);
    expect(byId[3]!.networkRating, 0.9);
    expect(byId[3]!.videoStalled, isTrue);
    expect(byId[2]!.videoStalled, isFalse);

    session.debugSfuStalled(const {});
    expect(byId[3]!.videoStalled, isFalse);
  });

  test(
    'из participant-joined и registered-peer берутся технические данные',
    () async {
      final session = _session();
      await _join(session, _selfId);
      await session.debugHandleNotification({
        'notification': 'participant-joined',
        'stamp': 1700000000000000000,
        'participant': {
          'id': 5,
          'externalId': {'id': '505', 'type': 'ONE_ME'},
          'state': 'ACCEPTED',
          'mediaSettings': {'isAudioEnabled': true},
          'peerId': {'id': 77},
          'sessionState': {'connected': false},
          'markers': {
            'GRID': {'rank': 1, 'ts': 1700000001000},
          },
        },
      });
      await session.debugHandleNotification({
        'notification': 'registered-peer',
        'participantId': 5,
        'participantType': 'USER',
        'clientType': 'ONE_ME',
        'platform': 'WEB',
        'peerId': {'id': 77, 'type': 'WEB_TRANSPORT'},
      });
      await session.debugHandleNotification({
        'notification': 'session-state',
        'participantId': 5,
        'connected': true,
      });

      final p = session.participants.firstWhere((p) => p.id == 5);
      expect(p.externalId, 505);
      expect(p.externalType, 'ONE_ME');
      expect(p.platform, 'WEB');
      expect(p.clientType, 'ONE_ME');
      expect(p.transport, 'WEB_TRANSPORT');
      expect(p.joinedAt, 1700000001000);
      expect(p.mediaConnected, isTrue);
    },
  );
}
