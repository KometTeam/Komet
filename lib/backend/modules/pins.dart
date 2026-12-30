import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/config/server_limits.dart';
import '../../core/protocol/opcode_map.dart';
import '../../core/protocol/packet.dart';
import '../../core/storage/app_database.dart';
import '../../core/storage/token_storage.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/parse.dart';
import '../../l10n/app_localizations.dart';
import '../../models/chat_pins.dart';
import '../api.dart';
import 'chats.dart';
import 'messages.dart';

typedef PinnedChatRef = ({int accountId, int chatId, String chatType});

enum PinFailureKind { limit, denied, invalid, other }

class PinFailure {
  const PinFailure(this.kind, {this.forMe = false, this.limit = 0});

  factory PinFailure.from(
    Object error, {
    required int accountId,
    required bool forMe,
  }) => switch (error is PacketError ? error.errorKey : null) {
    'pinned.limit' => PinFailure(
      PinFailureKind.limit,
      forMe: forMe,
      limit: ServerLimits.of(accountId).maxPins(forMe: forMe),
    ),
    'pinned.denied' => const PinFailure(PinFailureKind.denied),
    'pinned.invalid.operation' => const PinFailure(PinFailureKind.invalid),
    _ => const PinFailure(PinFailureKind.other),
  };

  final PinFailureKind kind;
  final bool forMe;
  final int limit;

  String message(AppLocalizations l10n) => switch (kind) {
    PinFailureKind.limit =>
      forMe ? l10n.pinLimitForMe(limit) : l10n.pinLimitForAll(limit),
    PinFailureKind.denied => l10n.pinDenied,
    PinFailureKind.invalid => l10n.pinInvalidOperation,
    PinFailureKind.other => l10n.pinFailed,
  };
}

enum _PinAction { pin, unpin, unpinAll }

class _PinnedChat {
  _PinnedChat(this.ref);

  final PinnedChatRef ref;
  final ValueNotifier<ChatPins?> pins = ValueNotifier(null);
  final Set<String> concealed = {};
  final Map<String, int> changed = {};

  List<CachedMessage> messages = const [];
  bool loaded = false;
  bool hasOlder = false;
  int? total;
  int? updateTime;

  Future<void> queue = Future.value();
  Future<void>? refreshing;
  Future<void>? loadingOlder;

  Map<String, int> get typedId => {
    'type': switch (ref.chatType) {
      'DIALOG' => 0,
      'CHANNEL' => 2,
      _ => 1,
    },
    'primaryId': ref.chatId,
  };

  void merge(List<CachedMessage> added) {
    final byId = {for (final message in messages) message.id: message};
    for (final message in added) {
      byId[message.id] = message;
      changed.remove(message.id);
    }
    messages = byId.values.toList()..sort(ChatPins.compare);
  }

  void remove(Iterable<String> ids) {
    final gone = ids.toSet();
    for (final id in gone) {
      changed[id] = 0;
    }
    messages = [
      for (final message in messages)
        if (!gone.contains(message.id)) message,
    ];
  }

  ChatPins snapshot() {
    final visible = [
      for (final message in messages)
        if (!concealed.contains(message.id)) message,
    ];
    final total = this.total;
    return ChatPins(
      messages: visible,
      total: total == null ? null : total - messages.length + visible.length,
      hasOlder: hasOlder,
      changed: {...changed, for (final id in concealed) id: 0},
    );
  }
}

class PinsModule {
  PinsModule(this._api, this._messages) {
    _pushSub = _api.pushStream
        .where((packet) => packet.opcode == Opcode.notifPinnedMessages)
        .listen(_onPush);
    _eventSub = chats.messageEvents.listen(_onMessageEvent);
  }

  static const int pageSize = 30;
  static const String _unknownOpcode = 'proto.opcode';

  final Api _api;
  final MessagesModule _messages;
  final Map<(int, int), _PinnedChat> _chats = {};
  late final StreamSubscription<Packet> _pushSub;
  late final StreamSubscription<MessageEvent> _eventSub;
  final Set<int> _refusedAccounts = {};

  ValueListenable<ChatPins?> watch(PinnedChatRef ref) => _chat(ref).pins;

  _PinnedChat _chat(PinnedChatRef ref) =>
      _chats[(ref.accountId, ref.chatId)] ??= _PinnedChat(ref);

  bool supports(PinnedChatRef ref) =>
      !_refusedAccounts.contains(ref.accountId) &&
      ServerLimits.of(ref.accountId).multipinIn(ref.chatType);

  Future<void> refresh(PinnedChatRef ref) {
    if (!supports(ref)) return Future.value();
    final chat = _chat(ref);
    return chat.refreshing ??= _serial(
      chat,
      () => _refresh(chat),
    ).whenComplete(() => chat.refreshing = null);
  }

  Future<void> loadOlder(PinnedChatRef ref) {
    final chat = _chat(ref);
    if (!chat.hasOlder) return Future.value();
    return chat.loadingOlder ??= _serial(
      chat,
      () => _loadOlder(chat),
    ).whenComplete(() => chat.loadingOlder = null);
  }

  Future<PinFailure?> pin(
    PinnedChatRef ref,
    CachedMessage message, {
    required bool forMe,
    required bool notify,
  }) => _update(
    ref,
    _PinAction.pin,
    forMe: forMe,
    notify: notify,
    messages: [message],
  );

  Future<PinFailure?> unpin(PinnedChatRef ref, CachedMessage message) =>
      _update(ref, _PinAction.unpin, messages: [message]);

  Future<PinFailure?> unpinAll(PinnedChatRef ref) =>
      _update(ref, _PinAction.unpinAll);

  void conceal(PinnedChatRef ref, String messageId) {
    final chat = _chat(ref);
    if (chat.concealed.add(messageId)) _publish(chat);
  }

  void reveal(PinnedChatRef ref, String messageId) {
    final chat = _chat(ref);
    if (chat.concealed.remove(messageId)) _publish(chat);
  }

  void forget(int accountId, int chatId, Iterable<String> messageIds) {
    final chat = _chats[(accountId, chatId)];
    if (chat == null || !chat.loaded) return;
    final before = chat.messages.length;
    chat.remove(messageIds);
    final gone = before - chat.messages.length;
    if (gone == 0) return;
    final total = chat.total;
    if (total != null) chat.total = total - gone;
    _publish(chat);
  }

  Future<void> _serial(_PinnedChat chat, Future<void> Function() task) =>
      chat.queue = chat.queue.then((_) => task()).catchError((Object error) {
        logger.w('Закрепы чата ${chat.ref.chatId}: $error');
      });

  Future<void> _refresh(_PinnedChat chat) async {
    final answer = await _request(chat, Opcode.pinnedMessagesStates, {
      'chatIds': [chat.typedId],
    });
    final states = answer['pinnedMessagesStates'];
    final state = states is List ? states.whereType<Map>().firstOrNull : null;
    final updateTime = parseIntOrNull(state?['lastPinnedUpdateTime']);
    final total = parseIntOrNull(state?['totalPinnedMessagesCount']);
    if (chat.loaded && chat.updateTime == updateTime && chat.total == total) {
      return;
    }
    await _reload(chat, updateTime: updateTime, total: total);
  }

  Future<void> _reload(
    _PinnedChat chat, {
    required int? updateTime,
    required int? total,
  }) async {
    final empty = (updateTime ?? 0) == 0 || total == 0;
    final page = empty
        ? (messages: const <CachedMessage>[], hasOlder: false)
        : await _fetchPage(chat, from: _latestTime(chat.ref));
    chat
      ..messages = const []
      ..changed.clear()
      ..merge(page.messages)
      ..hasOlder = page.hasOlder
      ..updateTime = updateTime
      ..total = total
      ..loaded = true;
    _publish(chat);
  }

  int _latestTime(PinnedChatRef ref) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = chats.cachedChat(ref.accountId, ref.chatId)?.chat.lastMsgTime;
    return last != null && last > now ? last : now;
  }

  Future<void> _loadOlder(_PinnedChat chat) async {
    final oldest = chat.messages.firstOrNull;
    if (oldest == null || !chat.hasOlder) return;
    final known = chat.messages.length;
    final page = await _fetchPage(chat, from: oldest.time);
    chat
      ..merge(page.messages)
      ..hasOlder = page.hasOlder && chat.messages.length > known;
    _publish(chat);
  }

  Future<({List<CachedMessage> messages, bool hasOlder})> _fetchPage(
    _PinnedChat chat, {
    required int from,
  }) async {
    final answer = await _request(chat, Opcode.pinnedMessagesGet, {
      'chatId': chat.typedId,
      'from': from,
      'backward': pageSize,
    });
    final raw = answer['pinnedMessages'];
    final messages = await _messages.readServerMessages(
      chat.ref.accountId,
      chat.ref.chatId,
      raw is List ? raw.whereType<Map>() : const [],
    );
    return (
      messages: [
        for (final message in messages)
          message.isPinned
              ? message
              : message.withPinOptions(CachedMessage.pinnedForAll),
      ],
      hasOlder: messages.where((m) => m.time <= from).length >= pageSize,
    );
  }

  Future<Map> _request(
    _PinnedChat chat,
    int opcode,
    Map<String, dynamic> payload,
  ) async {
    final Packet packet;
    try {
      packet = await _api.sendRequest(opcode, payload, silent: true);
    } on PacketError catch (error) {
      if (error.errorKey == _unknownOpcode) {
        _refusedAccounts.add(chat.ref.accountId);
      }
      rethrow;
    }
    if (!packet.isOk) {
      throw PacketError(messageFromErrorPayload(packet.payload));
    }
    final answer = packet.payload;
    return answer is Map ? answer : const {};
  }

  Future<PinFailure?> _update(
    PinnedChatRef ref,
    _PinAction action, {
    bool? forMe,
    bool notify = false,
    List<CachedMessage> messages = const [],
  }) async {
    final chat = _chat(ref);
    final Map answer;
    try {
      answer = await _request(chat, Opcode.pinnedMessagesUpdate, {
        'chatId': chat.typedId,
        'action': action.index,
        'forMe': ?forMe,
        'notify': notify,
        if (messages.isNotEmpty)
          'messageIds': [for (final message in messages) int.parse(message.id)],
      });
    } catch (error) {
      logger.w('Закрепы чата ${ref.chatId}, ${action.name}: $error');
      return PinFailure.from(
        error,
        accountId: ref.accountId,
        forMe: forMe ?? false,
      );
    }
    final state = answer['pinnedMessagesState'];
    if (chat.loaded && state is Map) {
      await _serial(chat, () => _apply(chat, state, known: messages));
    } else {
      await refresh(ref);
    }
    return null;
  }

  Future<void> _onPush(Packet packet) async {
    final payload = packet.payload;
    final state = payload is Map ? payload['pinnedMessagesState'] : null;
    if (state is! Map) return;
    final typedId = state['chatId'];
    final chatId = typedId is Map ? parseIntOrNull(typedId['primaryId']) : null;
    if (typedId is! Map || typedId['secondaryId'] != null || chatId == null) {
      return;
    }
    final accountId = await TokenStorage.getActiveAccountId();
    final chat = _chats[(accountId, chatId)];
    if (chat == null || !chat.loaded) return;
    await _serial(chat, () => _apply(chat, state));
  }

  Future<void> _apply(
    _PinnedChat chat,
    Map state, {
    List<CachedMessage> known = const [],
  }) async {
    final previous = parseIntOrNull(state['prevPinnedUpdateTime']);
    final updateTime =
        parseIntOrNull(state['lastPinnedUpdateTime']) ?? chat.updateTime;
    final total = parseIntOrNull(state['totalPinnedMessagesCount']);
    final missedUpdate =
        chat.updateTime != null &&
        previous != null &&
        previous != chat.updateTime &&
        updateTime != chat.updateTime;
    final applied =
        !missedUpdate && await _applyChange(chat, state, known: known);
    final incomplete =
        !chat.hasOlder && total != null && total != chat.messages.length;
    if (!applied || incomplete) {
      await _reload(chat, updateTime: updateTime, total: total);
      return;
    }
    chat
      ..updateTime = updateTime
      ..total = total ?? (chat.hasOlder ? chat.total : chat.messages.length);
    _publish(chat);
  }

  Future<bool> _applyChange(
    _PinnedChat chat,
    Map state, {
    required List<CachedMessage> known,
  }) async {
    final ids = [
      for (final id in parseIntList(state['changedPinnedMessageIds'])) '$id',
    ];
    final action = parseIntOrNull(state['lastAction']);
    if (action == _PinAction.pin.index) {
      final pinned = await _findMessages(chat, ids, known);
      if (pinned.length != ids.length) return false;
      final type = parseIntOrNull(state['changedPinnedMessageType']) ?? 0;
      final options = type & _typeForAll != 0
          ? CachedMessage.pinnedForAll
          : CachedMessage.pinnedForMe;
      _insert(chat, [
        for (final message in pinned)
          message.withPinOptions(message.pinOptions | options),
      ]);
    } else if (action == _PinAction.unpin.index ||
        action == _PinAction.unpinAll.index) {
      chat.remove(ids.isEmpty ? [for (final m in chat.messages) m.id] : ids);
      if (ids.isEmpty) chat.hasOlder = false;
    }
    return true;
  }

  static const int _typeForAll = 1;

  void _insert(_PinnedChat chat, List<CachedMessage> pinned) {
    final oldest = chat.hasOlder ? chat.messages.firstOrNull : null;
    final fits = <CachedMessage>[];
    for (final message in pinned) {
      if (oldest != null && message.time < oldest.time) {
        chat.changed[message.id] = message.pinOptions;
      } else {
        fits.add(message);
      }
    }
    chat.merge(fits);
  }

  Future<List<CachedMessage>> _findMessages(
    _PinnedChat chat,
    List<String> ids,
    List<CachedMessage> known,
  ) async {
    final found = {
      for (final message in [...chat.messages, ...known]) message.id: message,
    };
    final missing = [
      for (final id in ids)
        if (!found.containsKey(id)) id,
    ];
    final rows = await AppDatabase.loadMessagesByIds(
      chat.ref.accountId,
      chat.ref.chatId,
      missing,
    );
    for (final message in rows.map(CachedMessage.fromDbRow)) {
      found[message.id] = message.withPinOptions(0);
    }
    return [for (final id in ids) ?found[id]];
  }

  void _onMessageEvent(MessageEvent event) {
    for (final chat in _chats.values.toList()) {
      if (chat.ref.chatId != event.chatId || !chat.loaded) continue;
      switch (event) {
        case MessageRemovedEvent(:final messageId) ||
            MessageMarkedDeletedEvent(:final messageId):
          forget(chat.ref.accountId, chat.ref.chatId, [messageId]);
        case MessageEditedEvent(:final message)
            when message.accountId == chat.ref.accountId:
          _replace(chat, message);
        default:
          break;
      }
    }
  }

  void _replace(_PinnedChat chat, CachedMessage message) {
    final index = chat.messages.indexWhere((m) => m.id == message.id);
    if (index == -1) return;
    chat.messages = [...chat.messages]
      ..[index] = message.withPinOptions(chat.messages[index].pinOptions);
    _publish(chat);
  }

  void _publish(_PinnedChat chat) {
    if (!chat.loaded) return;
    chat.pins.value = chat.snapshot();
    unawaited(
      chats
          .rememberPinnedMessage(
            chat.ref.accountId,
            chat.ref.chatId,
            chat.messages.lastOrNull,
          )
          .then<void>((_) {}, onError: (Object error) {
            logger.w('Закреп чата ${chat.ref.chatId} не сохранён: $error');
          }),
    );
  }

  void dispose() {
    _pushSub.cancel();
    _eventSub.cancel();
    for (final chat in _chats.values) {
      chat.pins.dispose();
    }
    _chats.clear();
  }
}
