import 'dart:convert';
import 'dart:math';

import 'token_storage.dart';

class ChatPersonalNoteSnapshot {
  const ChatPersonalNoteSnapshot._(this.owner, this.chat, this._raw, this.text);
  final int owner;
  final int chat;
  final String? _raw;
  final String? text;
}

class ChatPersonalNoteStore {
  const ChatPersonalNoteStore(this.owner, this.chat, this.stillCurrent);
  final int owner;
  final int chat;
  final bool Function() stillCurrent;
  static const maxTextBytes = 16 * 1024;
  static const _maxStoredBytes = 128 * 1024;
  static Future<void> _tail = Future.value();

  static String _prefix(int owner) => 'personal_chat_note_v1_${owner}_';
  String get _key => '${_prefix(owner)}$chat';

  static bool validText(String text) =>
      text.trim().isNotEmpty && utf8.encode(text).length <= maxTextBytes;

  static Future<T> _serialized<T>(Future<T> Function() action) {
    final pending = _tail.then((_) => action());
    _tail = pending.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return pending;
  }

  void _requireScope() {
    if (owner <= 0 || !stillCurrent()) {
      throw StateError('Inactive chat');
    }
  }

  Future<ChatPersonalNoteSnapshot> _load() async {
    _requireScope();
    final raw = await TokenStorage.readSecure(_key);
    _requireScope();
    if (raw == null) return ChatPersonalNoteSnapshot._(owner, chat, null, null);
    if (utf8.encode(raw).length > _maxStoredBytes) {
      throw const FormatException('Personal note');
    }
    final data = jsonDecode(raw);
    if (data is! Map ||
        data['owner'] != owner ||
        data['chat'] != chat ||
        data['revision'] is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{22}==$')
            .hasMatch(data['revision'] as String)) {
      throw const FormatException('Personal note');
    }
    final revision = data['revision'] as String;
    if (base64UrlEncode(base64Url.decode(revision)) != revision) {
      throw const FormatException('Personal note');
    }
    final text = data['text'];
    if (data.length != 5 ||
        !(data['version'] == 1 && text is String && validText(text) ||
            data['version'] == 2 && text == null && data.containsKey('text'))) {
      throw const FormatException('Personal note');
    }
    return ChatPersonalNoteSnapshot._(owner, chat, raw, text as String?);
  }

  Future<ChatPersonalNoteSnapshot> load() => _serialized(_load);

  Future<ChatPersonalNoteSnapshot> save(
    String text,
    ChatPersonalNoteSnapshot expected,
  ) {
    if (!validText(text)) {
      return Future.error(const FormatException('Personal note'));
    }
    return _serialized(() => _commit(text, expected));
  }

  Future<ChatPersonalNoteSnapshot> delete(
    ChatPersonalNoteSnapshot expected, {
    required bool confirmed,
  }) {
    if (!confirmed || expected.text == null) {
      return Future.error(StateError('Unconfirmed deletion'));
    }
    return _serialized(() => _commit(null, expected));
  }

  Future<ChatPersonalNoteSnapshot> _commit(
    String? text,
    ChatPersonalNoteSnapshot expected,
  ) async {
    _requireScope();
    final fresh = await _load();
    if (expected.owner != owner ||
        expected.chat != chat ||
        expected._raw != fresh._raw) {
      throw StateError('Personal note changed');
    }
    if (text == fresh.text) return fresh;
    final random = Random.secure();
    final revision = base64UrlEncode(
      List.generate(16, (_) => random.nextInt(256)),
    );
    final raw = jsonEncode({
      'version': text == null ? 2 : 1,
      'owner': owner,
      'chat': chat,
      'revision': revision,
      'text': text,
    });
    if (utf8.encode(raw).length > _maxStoredBytes) {
      throw const FormatException('Personal note');
    }
    _requireScope();
    await TokenStorage.writeSecure(_key, raw);
    _requireScope();
    final confirmed = await _load();
    if (confirmed._raw != raw) throw StateError('Personal note not confirmed');
    return confirmed;
  }

  static Future<void> eraseAccount(int owner) => _serialized(() async {
    if (owner <= 0) return;
    for (final key in await TokenStorage.secureKeysWithPrefix(_prefix(owner))) {
      await TokenStorage.deleteSecure(key);
    }
  });
}
