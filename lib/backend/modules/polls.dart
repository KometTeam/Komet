import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api.dart';
import 'chats.dart' show chats;
import 'messages.dart' show CachedMessage, MessagesModule;
import '../../core/protocol/opcode_map.dart';
import '../../core/protocol/packet.dart' show PacketError;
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
    try {
      final response = await _api.sendRequest(Opcode.getPollUpdates, {
        'chatId': chatId,
        'polls': [
          {'messageId': int.tryParse(messageId) ?? 0, 'pollId': pollId},
        ],
      });
      if (!response.isOk) {
        logger.w('PollsModule.fetch: pollId=$pollId ${response.payload}');
        return;
      }

      final data = response.payload;
      if (data is! Map || _refetch.contains(pollId)) return;

      final polls = data['polls'];
      if (polls is! List) return;

      var changed = false;
      for (final p in polls) {
        if (p is Map) {
          final poll = Poll.fromServerMap(p);
          if (poll.pollId != 0) {
            _cache[poll.pollId] = poll;
            _fetched.add(poll.pollId);
            changed = true;
          }
        }
      }
      if (changed) notifyListeners();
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
