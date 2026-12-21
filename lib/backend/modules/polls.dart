import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api.dart';
import 'chats.dart' show chats;
import 'messages.dart' show CachedMessage, MessagesModule;
import 'poll_refresher.dart';
import '../../core/config/server_limits.dart';
import '../../core/protocol/opcode_map.dart';
import '../../core/protocol/packet.dart' show Packet, PacketError;
import '../../core/storage/chat_members_store.dart';
import '../../core/storage/token_storage.dart';
import '../../core/utils/logger.dart';
import '../../models/attachment.dart';
import '../../models/poll.dart';

// #***! опросы, кэш и голосование
class PollsModule extends ChangeNotifier {
  final Api _api;

  PollsModule(this._api, this._messages);

  final MessagesModule _messages;

  // #***! _inFlight не даёт послать второй запрос по тому же опросу
  final Map<int, Poll> _cache = {};
  final Set<int> _inFlight = {};
  final Set<int> _fetched = {};
  final Set<int> _refetch = {};
  final Map<int, DateTime> _refreshedAt = {};
  final Map<int, int> _revisions = {};

  late final PollRefresher _refresher = PollRefresher(
    refresh: _refresh,
    intervalOf: _refreshInterval,
    isOpen: (pollId) => _cache[pollId]?.isClosed != true,
  );

  Poll? get(int pollId) => _cache[pollId];

  void prime(Poll poll) {
    if (poll.pollId == 0 || _cache.containsKey(poll.pollId)) return;
    _cache[poll.pollId] = poll;
  }

  @visibleForTesting
  void putForTesting(Poll poll) {
    _cache[poll.pollId] = poll;
    _fetched.add(poll.pollId);
    notifyListeners();
  }

  VoidCallback watch(int chatId, String messageId, int pollId) {
    final id = int.tryParse(messageId);
    if (pollId == 0 || id == null) return () {};
    final refreshedAt = _refreshedAt[pollId];
    return _refresher.watch(
      chatId,
      (messageId: id, pollId: pollId),
      stale:
          refreshedAt != null &&
          DateTime.now().difference(refreshedAt) >= _refreshInterval(chatId),
    );
  }

  Duration _refreshInterval(int chatId) {
    final accountId = TokenStorage.knownActiveAccountId;
    final chat = accountId == null
        ? null
        : chats.cachedChat(accountId, chatId)?.chat;
    return ServerLimits.of(accountId).pollRefresh(
      channel: chat == null || chat.type == 'CHANNEL',
      participants:
          ChatMembersStore.instance.count(chatId) ??
          chat?.participants.length ??
          0,
    );
  }

  Future<bool> _refresh(int chatId, List<PollRef> polls) async {
    if (_api.state != SessionState.online) return true;
    final accepts = _unchangedSince(polls);
    try {
      final response = await _request(chatId, polls);
      if (!response.isOk) {
        logger.w('PollsModule.refresh: chatId=$chatId ${response.payload}');
        return false;
      }
      _apply(polls, response.payload, accepts);
      return true;
    } catch (e) {
      logger.w('PollsModule.refresh: chatId=$chatId $e');
      return false;
    }
  }

  Future<Packet> _request(int chatId, List<PollRef> polls) =>
      _api.sendRequest(Opcode.getPollUpdates, {
        'chatId': chatId,
        'polls': [
          for (final poll in polls)
            {'messageId': poll.messageId, 'pollId': poll.pollId},
        ],
      });

  bool Function(int pollId) _unchangedSince(List<PollRef> polls) {
    final before = {
      for (final poll in polls) poll.pollId: _revisions[poll.pollId],
    };
    return (pollId) => _revisions[pollId] == before[pollId];
  }

  void _markChanged(int pollId) =>
      _revisions.update(pollId, (value) => value + 1, ifAbsent: () => 1);

  void _apply(
    List<PollRef> requested,
    Object? payload,
    bool Function(int pollId) accepts,
  ) {
    final received = payload is Map ? payload['polls'] : null;
    if (received is! List) return;
    final now = DateTime.now();
    for (final poll in requested) {
      _refreshedAt[poll.pollId] = now;
    }
    var changed = false;
    for (final raw in received) {
      if (raw is! Map) continue;
      final poll = Poll.fromServerMap(raw);
      if (poll.pollId == 0 || !accepts(poll.pollId)) continue;
      _fetched.add(poll.pollId);
      if (_cache[poll.pollId] == poll) continue;
      _cache[poll.pollId] = poll;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  // #***! содержимое опроса грузится отдельно от сообщения
  Future<void> fetch(
    int chatId,
    String messageId,
    int pollId, {
    bool force = false,
  }) async {
    if (pollId == 0) return;
    if (_inFlight.contains(pollId)) {
      if (force) _refetch.add(pollId);
      return;
    }
    if (!force && _fetched.contains(pollId)) return;
    _inFlight.add(pollId);
    final polls = [(messageId: int.tryParse(messageId) ?? 0, pollId: pollId)];
    final accepts = _unchangedSince(polls);
    try {
      final response = await _request(chatId, polls);
      if (!response.isOk) {
        logger.w('PollsModule.fetch: pollId=$pollId ${response.payload}');
        return;
      }

      if (_refetch.contains(pollId)) return;
      _apply(polls, response.payload, accepts);
    } catch (e) {
      logger.w('PollsModule.fetch: pollId=$pollId chatId=$chatId $e');
    } finally {
      _inFlight.remove(pollId);
      if (_refetch.remove(pollId)) {
        unawaited(fetch(chatId, messageId, pollId, force: true));
      }
    }
  }

  // #***! сервер обычно сразу даёт новое состояние, перезапрос не нужен
  Future<bool> vote(
    int chatId,
    String messageId,
    int pollId,
    List<int> answersIds,
  ) async {
    try {
      final response = await _api.sendRequest(Opcode.sendVote, {
        'chatId': chatId,
        'messageId': int.tryParse(messageId) ?? 0,
        'pollId': pollId,
        'answersIds': answersIds,
      });
      if (!response.isOk) return false;
      _markChanged(pollId);
      unawaited(chats.revealLocalReadAfterAction(_api, chatId));

      final data = response.payload;
      final state = data is Map ? data['state'] : null;
      final cached = _cache[pollId];
      if (state is Map && cached != null) {
        _cache[pollId] = cached.withStateMap(state);
        notifyListeners();
      } else {
        await fetch(chatId, messageId, pollId, force: true);
      }
      return true;
    } catch (e) {
      logger.w('PollsModule.vote: pollId=$pollId chatId=$chatId $e');
      return false;
    }
  }

  static bool canEnd(int settings, {required bool hasCover}) =>
      !hasCover &&
      settings & (PollSettings.anonymous | PollSettings.closed) == 0;

  Future<bool> endPoll(CachedMessage message, PollAttachment attachment) async {
    final poll = _cache[attachment.pollId];
    final hasCover = (message.attachments ?? const []).any(
      (a) => a is PhotoAttachment,
    );
    if (poll == null ||
        !canEnd(poll.settings | attachment.settings, hasCover: hasCover)) {
      return false;
    }
    final settings =
        (poll.settings | attachment.settings) | PollSettings.closed;
    final attachments = [
      {
        '_type': 'POLL',
        'pollId': poll.pollId,
        'title': poll.title,
        'answers': [
          for (final answer in poll.answers) {'text': answer.text},
        ],
        'settings': settings,
      },
    ];
    try {
      final sent = await _messages.editAttachments(
        message.chatId,
        message.id,
        attachments: attachments,
      );
      if (sent == null) return false;
      _markChanged(poll.pollId);
      _cache[poll.pollId] = (_cache[poll.pollId] ?? poll).withSettings(
        settings,
      );
      notifyListeners();
      return true;
    } catch (e) {
      final detail = e is PacketError
          ? ' key=${e.errorKey} server=${e.serverText}'
          : '';
      logger.w('PollsModule.endPoll: pollId=${poll.pollId} $e$detail');
      return false;
    }
  }
}
