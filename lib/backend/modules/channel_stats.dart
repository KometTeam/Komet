import '../api.dart';
import '../../core/config/config.dart';
import '../../core/config/komet_settings.dart';
import '../../core/storage/token_storage.dart';
import '../../core/protocol/opcode_map.dart';
import '../../core/protocol/packet.dart';
import '../../core/utils/logger.dart';

class ChannelStatsNotSentException implements Exception {
  const ChannelStatsNotSentException();
}

class ChannelStats {
  const ChannelStats._();

  static const int maxBatch = 100;

  static Future<Map<String, int>?> views(
    Api api,
    int chatId,
    List<String> messageIds, {
    required bool countView,
    required int accountId,
  }) async {
    final epoch = TokenStorage.accountEpoch;
    bool sameAccount() {
      final current = TokenStorage.knownActiveAccountId;
      return accountId > 0 &&
          TokenStorage.accountEpoch == epoch &&
          (current == null || current == accountId);
    }

    if (!sameAccount()) throw const ChannelStatsNotSentException();
    final payload = requestPayload(
      chatId,
      messageIds,
      countView:
          countView &&
          !KometSettings.readReceiptsStayLocalFor(accountId, chatId),
    );
    if ((payload['messageIds'] as List).isEmpty) return const {};
    var dispatched = false;
    try {
      if (api.state == SessionState.connecting) {
        final settled = await api.stateStream
            .firstWhere(
              (state) =>
                  state == SessionState.online ||
                  state == SessionState.disconnected,
            )
            .timeout(ServerConfig.requestTimeout);
        if (settled != SessionState.online || !sameAccount()) {
          throw const ChannelStatsNotSentException();
        }
      }
      final packet = await api.sendRequest(
        Opcode.msgGetStat,
        payload,
        silent: true,
        beforeSend: () {
          if (!sameAccount()) throw StateError('Account changed');
          if (KometSettings.readReceiptsStayLocalFor(accountId, chatId)) {
            payload['readOnly'] = true;
          }
          dispatched = true;
        },
      );
      return packet.isOk ? parseViews(packet.payload) : null;
    } on PacketError catch (e) {
      logger.w('ChannelStats.views refused: $e');
      return null;
    } catch (e) {
      logger.w('ChannelStats.views: $e');
      if (!dispatched) throw const ChannelStatsNotSentException();
      return const {};
    }
  }

  static Map<String, Object> requestPayload(
    int chatId,
    List<String> messageIds, {
    required bool countView,
  }) => {
    'chatId': chatId,
    'messageIds': [for (final id in messageIds) ?int.tryParse(id)]
        .take(maxBatch)
        .toList(),
    if (!countView) 'readOnly': true,
  };

  static Map<String, int> parseViews(Object? payload) {
    final stats = payload is Map ? payload['stats'] : null;
    if (stats is! Map) return const {};
    return {
      for (final MapEntry(:key, :value) in stats.entries)
        if (value is Map && value['views'] is int)
          key.toString(): value['views'] as int,
    };
  }
}
