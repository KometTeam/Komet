import '../../../../backend/modules/chats.dart'
    show ChatSearchHit, MessageSearchHit;
import '../../../../backend/modules/contacts.dart' show PhoneLookupResult;
import '../../../../core/storage/search_history_store.dart';

enum SearchCategory { all, chats, channels, bots, messages, files }

typedef SearchPeerTest = bool Function(int userId);

bool isChannelType(String? type) => type == 'CHANNEL';

class SearchResults {
  const SearchResults({
    this.phone,
    this.contacts = const [],
    this.chats = const [],
    this.messages = const [],
    this.public = const [],
  });

  static const SearchResults empty = SearchResults();

  final PhoneLookupResult? phone;
  final List<Map<String, dynamic>> contacts;
  final List<Map<String, dynamic>> chats;
  final List<MessageSearchHit> messages;
  final List<ChatSearchHit> public;

  bool get isEmpty =>
      phone == null &&
      contacts.isEmpty &&
      chats.isEmpty &&
      messages.isEmpty &&
      public.isEmpty;

  Iterable<int> get people sync* {
    final phone = this.phone;
    if (phone != null) yield phone.id;
    for (final row in contacts) {
      final id = row['id'];
      if (id is int) yield id;
    }
  }

  SearchResults only(
    SearchCategory category, {
    required SearchPeerTest isBot,
    required int Function(int chatId) peerOf,
  }) {
    bool botContact(Map<String, dynamic> row) {
      final id = row['id'];
      return id is int && isBot(id);
    }

    bool botChat(Map<String, dynamic> row) {
      final id = row['id'];
      if (id is! int || row['type'] != 'DIALOG') return false;
      final peer = peerOf(id);
      return peer > 0 && isBot(peer);
    }

    bool channel(Map<String, dynamic> row) => isChannelType(row['type']);

    return switch (category) {
      SearchCategory.all => this,
      SearchCategory.chats => SearchResults(
        phone: phone == null || isBot(phone!.id) ? null : phone,
        contacts: [
          for (final row in contacts)
            if (!botContact(row)) row,
        ],
        chats: [
          for (final row in chats)
            if (!channel(row) && !botChat(row)) row,
        ],
        public: [
          for (final hit in public)
            if (!isChannelType(hit.type)) hit,
        ],
      ),
      SearchCategory.channels => SearchResults(
        chats: [
          for (final row in chats)
            if (channel(row)) row,
        ],
        public: [
          for (final hit in public)
            if (isChannelType(hit.type)) hit,
        ],
      ),
      SearchCategory.bots => SearchResults(
        contacts: [
          for (final row in contacts)
            if (botContact(row)) row,
        ],
        chats: [
          for (final row in chats)
            if (botChat(row)) row,
        ],
      ),
      SearchCategory.messages => SearchResults(messages: messages),
      SearchCategory.files => SearchResults.empty,
    };
  }
}

bool historyFits(
  SearchHistoryEntry entry,
  SearchCategory category, {
  required SearchPeerTest isBot,
  required int Function(int chatId) peerOf,
}) {
  final bot = switch (entry.kind) {
    SearchHistoryKind.contact => isBot(entry.id),
    SearchHistoryKind.chat =>
      entry.chatType == 'DIALOG' &&
          peerOf(entry.id) > 0 &&
          isBot(peerOf(entry.id)),
  };
  return switch (category) {
    SearchCategory.all => true,
    SearchCategory.chats => !bot && !isChannelType(entry.chatType),
    SearchCategory.channels => isChannelType(entry.chatType),
    SearchCategory.bots => bot,
    SearchCategory.messages || SearchCategory.files => false,
  };
}
