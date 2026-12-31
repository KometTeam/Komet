import 'dart:convert';

import '../../backend/modules/messages.dart';
import '../utils/logger.dart';
import 'app_database.dart';

class ChatBookmark {
  const ChatBookmark(this.chat, this.messageId, this.time);
  final int chat;
  final String messageId;
  final int time;

  bool get valid =>
      (int.tryParse(messageId) ?? 0) > 0 &&
      int.tryParse(messageId).toString() == messageId &&
      time > 0 &&
      time <= 253402300799999;

  static ChatBookmark? ofMessage(CachedMessage message) {
    final ref = ChatBookmark(message.chatId, message.id, message.time);
    return ref.valid &&
            !message.deleted &&
            !message.isControl &&
            !const ['pending', 'sending', 'error'].contains(message.status)
        ? ref
        : null;
  }

  @override
  bool operator ==(Object other) =>
      other is ChatBookmark &&
      chat == other.chat &&
      messageId == other.messageId &&
      time == other.time;
  @override
  int get hashCode => Object.hash(chat, messageId, time);
}

class ChatBookmarkStore {
  const ChatBookmarkStore(this.owner, this.chat, this.stillCurrent);
  final int owner;
  final int chat;
  final bool Function() stillCurrent;
  static const key = 'local_message_bookmarks_v1';
  static const limit = 512;
  static const _byteLimit = 64 * 1024;
  static Future<void>? _tail;

  static Future<T> _serialized<T>(Future<T> Function() action) {
    final pending = (_tail ?? Future<void>.value()).then((_) => action());
    late final Future<void> barrier;
    void release() {
      if (identical(_tail, barrier)) _tail = null;
    }

    barrier = pending.then<void>(
      (_) => release(),
      onError: (Object _, StackTrace _) => release(),
    );
    _tail = barrier;
    return pending;
  }

  void _requireScope() {
    if (owner <= 0 || !stillCurrent()) {
      throw StateError('Inactive chat');
    }
  }

  Future<List<ChatBookmark>> _all() async {
    _requireScope();
    final raw = await AppDatabase.getSyncValue(owner, key);
    _requireScope();
    if (raw == null) return [];
    if (utf8.encode(raw).length > _byteLimit) {
      throw const FormatException('Bookmarks');
    }
    final data = jsonDecode(raw);
    if (data is! Map ||
        data.length != 3 ||
        data['version'] != 1 ||
        data['owner'] != owner ||
        data['refs'] is! List ||
        (data['refs'] as List).length > limit) {
      throw const FormatException('Bookmarks');
    }
    final refs = <ChatBookmark>[];
    for (final item in data['refs'] as List) {
      if (item is! Map ||
          item.length != 3 ||
          item['chat'] is! int ||
          item['id'] is! String ||
          item['time'] is! int) {
        throw const FormatException('Bookmarks');
      }
      final ref = ChatBookmark(
        item['chat'] as int,
        item['id'] as String,
        item['time'] as int,
      );
      if (!ref.valid || refs.contains(ref)) {
        throw const FormatException('Bookmarks');
      }
      refs.add(ref);
    }
    return refs;
  }

  Future<List<ChatBookmark>> list() => _serialized(
    () async => [
      for (final ref in await _all())
        if (ref.chat == chat) ref,
    ],
  );

  Future<void> setSaved(ChatBookmark ref, bool saved) => _serialized(() async {
    _requireScope();
    if (!ref.valid || ref.chat != chat) throw StateError('Invalid bookmark');
    final refs = await _all();
    if (saved) {
      final live = await available(ref);
      if (live == null) throw StateError('Message is not available');
      if (refs.contains(ref)) return;
      if (refs.length >= limit) throw StateError('Bookmark limit');
      refs.insert(0, ref);
    } else {
      if (!refs.remove(ref)) return;
    }
    await _write(refs);
  });

  static Future<void> deleteDepartedChat(int owner, int chat) =>
      _serialized(() async {
        await AppDatabase.deleteChat(chat, owner);
        final store = ChatBookmarkStore(owner, chat, () => true);
        try {
          final refs = await store._all();
          final before = refs.length;
          refs.removeWhere((ref) => ref.chat == chat);
          if (refs.length != before) await store._write(refs);
        } catch (error) {
          logger.w('Failed to remove departed chat bookmarks: $error');
        }
      });

  Future<void> _write(List<ChatBookmark> refs) async {
    final raw = jsonEncode({
      'version': 1,
      'owner': owner,
      'refs': [
        for (final entry in refs)
          {'chat': entry.chat, 'id': entry.messageId, 'time': entry.time},
      ],
    });
    if (utf8.encode(raw).length > _byteLimit) {
      throw StateError('Bookmark limit');
    }
    _requireScope();
    await AppDatabase.setSyncValue(owner, key, raw);
    _requireScope();
  }

  Future<CachedMessage?> available(ChatBookmark ref) async {
    _requireScope();
    if (ref.chat != chat || !ref.valid) return null;
    final row = await AppDatabase.loadMessage(owner, chat, ref.messageId);
    _requireScope();
    if (row == null) return null;
    final message = CachedMessage.fromDbRow(row);
    return message.accountId == owner && ChatBookmark.ofMessage(message) == ref
        ? message
        : null;
  }

  Future<Map<ChatBookmark, CachedMessage>> availableAll(
    List<ChatBookmark> refs,
  ) async {
    _requireScope();
    final scoped = refs.where((ref) => ref.chat == chat && ref.valid).toSet();
    final rows = await AppDatabase.loadMessagesByIds(
      owner,
      chat,
      scoped.map((ref) => ref.messageId).toSet().toList(),
    );
    _requireScope();
    final result = <ChatBookmark, CachedMessage>{};
    for (final row in rows) {
      final message = CachedMessage.fromDbRow(row);
      final ref = ChatBookmark.ofMessage(message);
      if (ref != null && message.accountId == owner && scoped.contains(ref)) {
        result[ref] = message;
      }
    }
    return result;
  }
}
