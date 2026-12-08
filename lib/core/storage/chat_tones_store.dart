import 'package:flutter/foundation.dart';

import 'per_chat_json_store.dart';

@immutable
class ChatTones {
  const ChatTones({this.message, this.call});

  static const ChatTones none = ChatTones();

  final String? message;
  final String? call;

  bool get isEmpty => message == null && call == null;

  ChatTones withMessage(String? uri) => ChatTones(message: uri, call: call);

  ChatTones withCall(String? uri) => ChatTones(message: message, call: uri);

  Map<String, String> toJson() => {'m': ?message, 'c': ?call};

  static ChatTones? fromJson(Object? raw) {
    if (raw is! Map) return null;
    String? uri(Object? value) =>
        value is String && value.isNotEmpty ? value : null;
    final tones = ChatTones(message: uri(raw['m']), call: uri(raw['c']));
    return tones.isEmpty ? null : tones;
  }

  @override
  bool operator ==(Object other) =>
      other is ChatTones && other.message == message && other.call == call;

  @override
  int get hashCode => Object.hash(message, call);
}

class ChatTonesStore extends PerChatJsonStore<ChatTones> {
  ChatTonesStore._()
    : super(
        prefsKey: 'chat_tones',
        fromJson: ChatTones.fromJson,
        toJson: (value) => value.toJson(),
      );

  static final ChatTonesStore instance = ChatTonesStore._();

  static int dialogWith(int accountId, int userId) => accountId ^ userId;

  ChatTones tonesOf(int accountId, int chatId) =>
      read(accountId, chatId) ?? ChatTones.none;

  String? callToneFrom(int accountId, int callerId) =>
      tonesOf(accountId, dialogWith(accountId, callerId)).call;

  Future<void> setMessageTone(int accountId, int chatId, String? uri) =>
      _update(accountId, chatId, tonesOf(accountId, chatId).withMessage(uri));

  Future<void> setCallTone(int accountId, int chatId, String? uri) =>
      _update(accountId, chatId, tonesOf(accountId, chatId).withCall(uri));

  Future<void> eraseAccount(int accountId) async {
    await load();
    final chats = [
      for (final entry in allEntries)
        if (entry.key.startsWith('$accountId/'))
          int.parse(entry.key.split('/').last),
    ];
    for (final chatId in chats) {
      await write(accountId, chatId, null);
    }
    await flush();
  }

  Future<void> _update(int accountId, int chatId, ChatTones next) async {
    await write(accountId, chatId, next.isEmpty ? null : next);
    await flush();
  }
}
