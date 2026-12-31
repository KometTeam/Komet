import 'dart:convert';

import 'app_database.dart';

class QuickReply {
  const QuickReply(this.title, this.text);

  final String title;
  final String text;

  static bool validTitle(String title) {
    final name = title.trim();
    return name.isNotEmpty &&
        !name.contains(RegExp(r'[\r\n]')) &&
        utf8.encode(name).length <= 120;
  }

  static bool validText(String text) =>
      text.trim().isNotEmpty && utf8.encode(text).length <= 2048;

  static QuickReply? validated(String title, String text) {
    if (!validTitle(title) || !validText(text)) return null;
    return QuickReply(title.trim(), text);
  }

  static String appendToDraft(String draft, String text) =>
      draft.isEmpty ? text : '$draft${draft.endsWith('\n') ? '' : '\n'}$text';
}

class QuickReplySnapshot {
  QuickReplySnapshot._(this.owner, this._raw, List<QuickReply> items)
    : items = List.unmodifiable(items);
  final int owner;
  final String? _raw;
  final List<QuickReply> items;
}

class QuickReplyStore {
  const QuickReplyStore(this.owner, this.stillCurrent);
  final int owner;
  final bool Function() stillCurrent;
  static const key = 'quick_replies_v1';
  static const maxItems = 24;

  void _requireScope() {
    if (owner <= 0 || !stillCurrent()) throw StateError('Inactive account');
  }

  Future<QuickReplySnapshot> load() async {
    _requireScope();
    final raw = await AppDatabase.getSyncValue(owner, key);
    _requireScope();
    if (raw == null) return QuickReplySnapshot._(owner, raw, []);
    if (utf8.encode(raw).length > 128 * 1024) {
      throw const FormatException('Quick replies');
    }
    final data = jsonDecode(raw);
    if (data is! Map ||
        data['version'] != 1 ||
        data['owner'] != owner ||
        data['items'] is! List ||
        (data['items'] as List).length > maxItems) {
      throw const FormatException('Quick replies');
    }
    final items = <QuickReply>[];
    for (final item in data['items'] as List) {
      if (item is! Map || item['title'] is! String || item['text'] is! String) {
        throw const FormatException('Quick replies');
      }
      final reply = QuickReply.validated(
        item['title'] as String,
        item['text'] as String,
      );
      if (reply == null || reply.title != item['title']) {
        throw const FormatException('Quick replies');
      }
      items.add(reply);
    }
    return QuickReplySnapshot._(owner, raw, items);
  }

  Future<QuickReplySnapshot> save(
    QuickReplySnapshot expected,
    List<QuickReply> items,
  ) async {
    _requireScope();
    if (expected.owner != owner ||
        items.length > maxItems ||
        items.any(
          (item) =>
              QuickReply.validated(item.title, item.text)?.title != item.title,
        )) {
      throw const FormatException('Quick replies');
    }
    final raw = jsonEncode({
      'version': 1,
      'owner': owner,
      'items': [
        for (final reply in items) {'title': reply.title, 'text': reply.text},
      ],
    });
    if (utf8.encode(raw).length > 128 * 1024) {
      throw const FormatException('Quick replies');
    }
    final saved = await AppDatabase.replaceSyncValueIfUnchanged(
      owner,
      key,
      expected._raw,
      raw,
      stillCurrent: stillCurrent,
    );
    _requireScope();
    if (!saved) throw StateError('Quick replies changed');
    return QuickReplySnapshot._(owner, raw, items);
  }

  Future<String> select(QuickReplySnapshot expected, int index) async {
    final fresh = await load();
    if (expected.owner != owner ||
        expected._raw != fresh._raw ||
        index < 0 ||
        index >= fresh.items.length) {
      throw StateError('Quick replies changed');
    }
    return fresh.items[index].text;
  }
}
