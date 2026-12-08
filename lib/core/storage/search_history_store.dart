import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SearchHistoryKind { chat, contact }

@immutable
class SearchHistoryEntry {
  const SearchHistoryEntry({
    required this.kind,
    required this.id,
    required this.name,
    required this.chatType,
    this.avatarUrl,
  });

  final SearchHistoryKind kind;
  final int id;
  final String name;
  final String chatType;
  final String? avatarUrl;

  bool sameTarget(SearchHistoryEntry other) =>
      other.kind == kind && other.id == id;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'id': id,
    'name': name,
    'type': chatType,
    if (avatarUrl != null) 'avatar': avatarUrl,
  };

  static SearchHistoryEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = SearchHistoryKind.values.asNameMap()[raw['kind']];
    final id = raw['id'];
    final name = raw['name'];
    final type = raw['type'];
    if (kind == null || id is! int || name is! String || type is! String) {
      return null;
    }
    final avatar = raw['avatar'];
    return SearchHistoryEntry(
      kind: kind,
      id: id,
      name: name,
      chatType: type,
      avatarUrl: avatar is String && avatar.isNotEmpty ? avatar : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SearchHistoryEntry &&
      sameTarget(other) &&
      other.name == name &&
      other.chatType == chatType &&
      other.avatarUrl == avatarUrl;

  @override
  int get hashCode => Object.hash(kind, id, name, chatType, avatarUrl);
}

class SearchHistoryStore {
  SearchHistoryStore._();

  static final SearchHistoryStore instance = SearchHistoryStore._();

  static const int limit = 20;

  final ValueNotifier<int> revision = ValueNotifier(0);

  String _key(int accountId) => 'search_history/$accountId';

  Future<List<SearchHistoryEntry>> load(int accountId) async {
    if (accountId == 0) return const [];
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(accountId));
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [
        for (final item in list) ?SearchHistoryEntry.fromJson(item),
      ].take(limit).toList();
    } on FormatException {
      return const [];
    }
  }

  Future<void> remember(int accountId, SearchHistoryEntry entry) async {
    if (accountId == 0) return;
    final current = await load(accountId);
    await _save(accountId, [
      entry,
      ...current.where((other) => !other.sameTarget(entry)),
    ]);
  }

  Future<void> forget(int accountId, SearchHistoryEntry entry) async {
    if (accountId == 0) return;
    final current = await load(accountId);
    await _save(accountId, [
      for (final other in current)
        if (!other.sameTarget(entry)) other,
    ]);
  }

  Future<void> clear(int accountId) async {
    if (accountId == 0) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(accountId));
    revision.value++;
  }

  Future<void> _save(int accountId, List<SearchHistoryEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key(accountId),
      jsonEncode([for (final e in entries.take(limit)) e.toJson()]),
    );
    revision.value++;
  }
}
