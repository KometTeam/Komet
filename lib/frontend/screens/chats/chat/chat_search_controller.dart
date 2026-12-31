import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../../backend/modules/messages.dart';
import '../../../../core/storage/app_database.dart';
import '../../../../core/storage/token_storage.dart';
import '../../../../core/utils/logger.dart';
import '../../../../main.dart';
import 'message_search_result.dart';

class ChatSearchController {
  ChatSearchController({
    required this.chatId,
    required this.accountId,
    required this.isMounted,
    MessagesModule? messageClient,
  }) : _messages = messageClient ?? messagesModule {
    searchController.addListener(_onTextChanged);
  }

  final int chatId;
  final int Function() accountId;
  final bool Function() isMounted;
  final MessagesModule _messages;

  final TextEditingController searchController = TextEditingController();
  final ValueNotifier<bool> searchMode = ValueNotifier(false);
  final ValueNotifier<List<MessageSearchResult>> results = ValueNotifier(
    const [],
  );
  final ValueNotifier<DateTime?> date = ValueNotifier(null);
  final ValueNotifier<bool> loading = ValueNotifier(false);
  final ValueNotifier<bool> performed = ValueNotifier(false);
  Timer? _debounce;
  int _seq = 0;
  String _query = '';

  void _onTextChanged() {
    final query = searchController.text.trim();
    if (query == _query) return;
    _query = query;
    _queueSearch(query);
  }

  void _queueSearch(String query, {bool modeChanged = false}) {
    _debounce?.cancel();
    _seq++;
    if (query.isEmpty && date.value == null) {
      results.value = const [];
      loading.value = false;
      performed.value = false;
      return;
    }
    if (modeChanged || date.value != null) {
      results.value = const [];
      loading.value = true;
      performed.value = false;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () {
      runSearch(query);
    });
  }

  void submit(String query) {
    _debounce?.cancel();
    runSearch(query);
  }

  void setDate(DateTime? day) {
    if (day == date.value) return;
    date.value = day;
    _queueSearch(searchController.text.trim(), modeChanged: true);
    if (day != null) submit(searchController.text);
  }

  Future<void> runSearch(String query) async {
    final trimmed = query.trim();
    final day = date.value;
    if (trimmed.isEmpty && day == null) return;
    final seq = ++_seq;
    loading.value = true;
    if (day != null) {
      await _runCachedDateSearch(seq, day, trimmed);
      return;
    }
    List<Map<String, dynamic>> raw;
    try {
      raw = await _messages.searchMessages(chatId, trimmed);
    } catch (e) {
      logger.e('Search error: $e');
      raw = const [];
    }
    if (!isMounted() || seq != _seq) return;
    final mapped = raw
        .map(MessageSearchResult.fromRaw)
        .whereType<MessageSearchResult>()
        .toList();
    results.value = mapped;
    loading.value = false;
    performed.value = true;
    unawaited(_resolveSenders(seq, mapped));
  }

  Future<void> _runCachedDateSearch(int seq, DateTime day, String query) async {
    final owner = accountId();
    final epoch = TokenStorage.accountEpoch;
    bool current() => isMounted() && seq == _seq;
    bool sameAccount() =>
        current() &&
        owner > 0 &&
        accountId() == owner &&
        TokenStorage.knownActiveAccountId == owner &&
        TokenStorage.accountEpoch == epoch;
    List<MessageSearchResult> found = const [];
    if (sameAccount()) {
      try {
        final rows = await AppDatabase.loadCachedTextOnDay(
          owner,
          chatId,
          day: day,
          query: query,
          stillCurrent: sameAccount,
        );
        if (sameAccount()) {
          found = [
            for (final row in rows)
              MessageSearchResult(
                id: row['id'] as String,
                time: row['time'] as int,
                senderId: row['sender_id'] as int,
                text: row['text'] as String,
                highlights: query.isEmpty ? const [] : [query],
              ),
          ];
        }
      } catch (_) {
        logger.w('Cached date search failed');
      }
    }
    if (!current()) return;
    results.value = sameAccount() ? found : const [];
    loading.value = false;
    performed.value = true;
    if (sameAccount()) {
      unawaited(_resolveSenders(seq, found, stillCurrent: sameAccount));
    }
  }

  Future<void> _resolveSenders(
    int seq,
    List<MessageSearchResult> found, {
    bool Function()? stillCurrent,
  }) async {
    if (stillCurrent?.call() == false) return;
    final resolved = await _messages.ensureContactNames(
      found.map((r) => r.senderId),
    );
    if (!resolved ||
        !isMounted() ||
        seq != _seq ||
        stillCurrent?.call() == false) {
      return;
    }
    results.value = List.of(found);
  }

  void reset() {
    _debounce?.cancel();
    _seq++;
    searchMode.value = false;
    date.value = null;
    searchController.clear();
    results.value = const [];
    loading.value = false;
    performed.value = false;
  }

  void dispose() {
    _debounce?.cancel();
    _seq++;
    searchController.removeListener(_onTextChanged);
    searchController.dispose();
    searchMode.dispose();
    results.dispose();
    date.dispose();
    loading.dispose();
    performed.dispose();
  }
}
