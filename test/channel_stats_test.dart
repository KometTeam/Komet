import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/core/config/komet_settings.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:komet/backend/modules/channel_stats.dart';
import 'package:komet/backend/modules/channel_suggestions.dart';
import 'package:komet/core/utils/format.dart';

class _ViewsApi extends Api {
  final requests = <Map<dynamic, dynamic>>[];
  Future<void> Function()? beforeDispatch;

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    await beforeDispatch?.call();
    beforeSend?.call();
    requests.add(Map.of(payload));
    return Packet(cmd: CmdType.ok, payload: const {});
  }
}

class _ConnectingViewsApi extends _ViewsApi {
  final states = StreamController<SessionState>.broadcast();
  SessionState currentState = SessionState.connecting;

  @override
  SessionState get state => currentState;

  @override
  Stream<SessionState> get stateStream => states.stream;

  void settle(SessionState state) {
    currentState = state;
    states.add(state);
  }

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    if (currentState != SessionState.online) {
      throw StateError('No connected session');
    }
    return super.sendRequest(
      opcode,
      payload,
      silent: silent,
      beforeSend: beforeSend,
    );
  }
}

const int _channelId = -900601;

Map<String, Object?> _channel(int id, {String type = 'CHANNEL'}) => {
  'id': id,
  'type': type,
  'title': 'Синтетический канал $id',
  'baseIconUrl': 'https://example.test/icon/$id.png',
  'link': 'https://example.test/channel_$id',
  'participantsCount': 3663,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('views', () {
    test(
      'only an exempt channel counts new views while anti read is enabled',
      () async {
        SharedPreferences.setMockInitialValues({});
        await TokenStorage.setActiveAccount(1);
        await KometSettings.load();
        await KometSettings.setAntiRead(true);
        await KometSettings.setAntiReadException(1, _channelId, true);
        final api = _ViewsApi();

        await ChannelStats.views(
          api,
          _channelId,
          ['900701'],
          accountId: 1,
          countView: true,
        );
        await ChannelStats.views(
          api,
          _channelId + 1,
          ['900702'],
          accountId: 1,
          countView: true,
        );
        await TokenStorage.setActiveAccount(2);
        await ChannelStats.views(
          api,
          _channelId,
          ['900703'],
          accountId: 2,
          countView: true,
        );
        expect(api.requests[0].containsKey('readOnly'), isFalse);
        expect(api.requests[1]['readOnly'], isTrue);
        expect(api.requests[2]['readOnly'], isTrue);

        await TokenStorage.clearActiveAccount();
        await ChannelStats.views(
          api,
          _channelId,
          ['900705'],
          accountId: 1,
          countView: true,
        );
        expect(api.requests.last['readOnly'], isTrue);

        await TokenStorage.setActiveAccount(1);
        api.beforeDispatch = () async {
          await KometSettings.setAntiReadException(1, _channelId, false);
        };
        await ChannelStats.views(
          api,
          _channelId,
          ['900704'],
          accountId: 1,
          countView: true,
        );
        expect(api.requests.last['readOnly'], isTrue);
      },
    );

    test(
      'guarded view waits for login and keeps its countable request',
      () async {
        SharedPreferences.setMockInitialValues({});
        await TokenStorage.setActiveAccount(1);
        await KometSettings.load();
        await KometSettings.setAntiRead(true);
        await KometSettings.setAntiReadException(1, _channelId, true);
        final api = _ConnectingViewsApi();
        addTearDown(api.states.close);
        final result = ChannelStats.views(
          api,
          _channelId,
          ['900701'],
          accountId: 1,
          countView: true,
        );
        await Future<void>.delayed(Duration.zero);
        expect(api.requests, isEmpty);
        api.settle(SessionState.connected);
        await Future<void>.delayed(Duration.zero);
        expect(api.requests, isEmpty);
        api.settle(SessionState.online);
        await result;
        expect(api.requests.single.containsKey('readOnly'), isFalse);
      },
    );

    test('revocation while connecting makes the view read only', () async {
      SharedPreferences.setMockInitialValues({});
      await TokenStorage.setActiveAccount(1);
      await KometSettings.load();
      await KometSettings.setAntiRead(true);
      await KometSettings.setAntiReadException(1, _channelId, true);
      final api = _ConnectingViewsApi();
      addTearDown(api.states.close);
      final result = ChannelStats.views(
        api,
        _channelId,
        ['900701'],
        accountId: 1,
        countView: true,
      );
      await KometSettings.setAntiReadException(1, _channelId, false);
      api.settle(SessionState.online);
      await result;
      expect(api.requests.single['readOnly'], isTrue);
    });

    test('disconnected wait and account switch do not dispatch', () async {
      SharedPreferences.setMockInitialValues({});
      await TokenStorage.setActiveAccount(1);
      await KometSettings.load();
      final api = _ConnectingViewsApi();
      addTearDown(api.states.close);
      Future<Map<String, int>?> request() => ChannelStats.views(
        api,
        _channelId,
        ['900701'],
        accountId: 1,
        countView: true,
      );
      final disconnected = expectLater(
        request(),
        throwsA(isA<ChannelStatsNotSentException>()),
      );
      api.settle(SessionState.disconnected);
      await disconnected;
      api.settle(SessionState.connecting);
      final switched = expectLater(
        request(),
        throwsA(isA<ChannelStatsNotSentException>()),
      );
      await TokenStorage.setActiveAccount(2);
      api.settle(SessionState.online);
      await switched;
      expect(api.requests, isEmpty);
    });

    test('ask with numeric ids the way the server validates them', () {
      final payload = ChannelStats.requestPayload(_channelId, [
        '115000000000000001',
        'temp_1_1700000000000',
        '900701',
      ], countView: true);

      expect(payload, {
        'chatId': _channelId,
        'messageIds': [115000000000000001, 900701],
      });
    });

    test('only read the counters when the view must not count', () {
      final payload = ChannelStats.requestPayload(_channelId, [
        '900701',
      ], countView: false);

      expect(payload['readOnly'], isTrue);
    });

    test('never ask for more than the server accepts at once', () {
      final payload = ChannelStats.requestPayload(_channelId, [
        for (var i = 0; i < ChannelStats.maxBatch + 20; i++) '${900000 + i}',
      ], countView: true);

      expect(payload['messageIds'], hasLength(ChannelStats.maxBatch));
    });

    test('are read per message id from the stats map', () {
      expect(
        ChannelStats.parseViews({
          'stats': {
            '900701': {'views': 8948},
            '900702': {'views': 0},
            '900703': {'reactions': 4},
          },
        }),
        {'900701': 8948, '900702': 0},
      );
    });

    test('an unexpected answer gives no views', () {
      expect(ChannelStats.parseViews(null), isEmpty);
      expect(ChannelStats.parseViews({'stats': 'nope'}), isEmpty);
    });
  });

  group('recommendations', () {
    test('keep channels with a link and drop the current one', () {
      final channels = ChannelSuggestions.parse({
        'chats': [
          _channel(_channelId),
          _channel(-900602),
          _channel(-900603, type: 'CHAT'),
          {..._channel(-900604), 'link': null},
          _channel(-900605),
        ],
        'recomId': 'synthetic',
      }, exclude: _channelId);

      expect(channels.map((c) => c.id), [-900602, -900605]);
      expect(channels.first.title, 'Синтетический канал -900602');
      expect(channels.first.subscribers, 3663);
      expect(channels.first.iconUrl, 'https://example.test/icon/-900602.png');
    });

    test('an unexpected answer gives no channels', () {
      expect(ChannelSuggestions.parse(null, exclude: _channelId), isEmpty);
    });
  });

  test('counts are shortened the way MAX shows them', () {
    expect(formatCompactCount(623), '623');
    expect(formatCompactCount(1000), '1K');
    expect(formatCompactCount(3663), '3,7K');
    expect(formatCompactCount(8948), '8,9K');
    expect(formatCompactCount(129812), '129,8K');
    expect(formatCompactCount(175155), '175,2K');
    expect(formatCompactCount(999950), '1M');
    expect(formatCompactCount(2450000), '2,5M');
  });
}
