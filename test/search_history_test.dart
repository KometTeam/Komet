import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/backend/modules/contacts.dart';
import 'package:komet/core/storage/search_history_store.dart';
import 'package:komet/frontend/screens/chats/search/search_results.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _me = 640001;
const int _alice = 640101;
const int _helperBot = 640201;

int _peerOf(int chatId) => chatId ^ _me;
bool _isBot(int id) => id == _helperBot;

SearchHistoryEntry _entry(
  int id, {
  SearchHistoryKind kind = SearchHistoryKind.chat,
  String type = 'CHAT',
  String name = 'Синтетика',
}) => SearchHistoryEntry(kind: kind, id: id, name: name, chatType: type);

void main() {
  group('SearchHistoryStore', () {
    final store = SearchHistoryStore.instance;
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('the latest opened result comes first and is not repeated', () async {
      await store.remember(_me, _entry(1));
      await store.remember(_me, _entry(2));
      await store.remember(_me, _entry(1, name: 'Новое имя'));

      final history = await store.load(_me);
      expect(history.map((e) => e.id), [1, 2]);
      expect(history.first.name, 'Новое имя');
    });

    test('a chat and a person with the same number stay apart', () async {
      await store.remember(_me, _entry(7));
      await store.remember(_me, _entry(7, kind: SearchHistoryKind.contact));

      expect(await store.load(_me), hasLength(2));
    });

    test('keeps only the most recent entries', () async {
      for (var i = 0; i < SearchHistoryStore.limit + 5; i++) {
        await store.remember(_me, _entry(i));
      }
      final history = await store.load(_me);
      expect(history, hasLength(SearchHistoryStore.limit));
      expect(history.first.id, SearchHistoryStore.limit + 4);
    });

    test('forgets one entry or everything, per account', () async {
      await store.remember(_me, _entry(1));
      await store.remember(_me, _entry(2));
      await store.remember(_me + 1, _entry(3));

      await store.forget(_me, _entry(1));
      expect((await store.load(_me)).map((e) => e.id), [2]);

      await store.clear(_me);
      expect(await store.load(_me), isEmpty);
      expect((await store.load(_me + 1)).map((e) => e.id), [3]);
    });

    test('every change bumps the revision', () async {
      final before = store.revision.value;
      await store.remember(_me, _entry(1));
      await store.clear(_me);
      expect(store.revision.value, before + 2);
    });

    test('a damaged record does not break the list', () async {
      SharedPreferences.setMockInitialValues({
        'search_history/$_me':
            '[{"kind":"chat","id":5,"name":"Ок","type":"CHAT"},{"kind":"x"},7]',
      });
      expect((await store.load(_me)).map((e) => e.id), [5]);

      SharedPreferences.setMockInitialValues({'search_history/$_me': '{oops'});
      expect(await store.load(_me), isEmpty);
    });

    test('round-trips through json', () {
      const entry = SearchHistoryEntry(
        kind: SearchHistoryKind.contact,
        id: 9,
        name: 'Синтетика',
        chatType: 'DIALOG',
        avatarUrl: 'https://example.invalid/a.jpg',
      );
      expect(SearchHistoryEntry.fromJson(entry.toJson()), entry);
    });
  });

  group('SearchResults.only', () {
    final results = SearchResults(
      phone: const PhoneLookupResult(id: _alice, name: 'Алиса'),
      contacts: const [
        {'id': _alice, 'first_name': 'Алиса'},
        {'id': _helperBot, 'first_name': 'Помощник'},
      ],
      chats: const [
        {'id': _alice ^ _me, 'type': 'DIALOG', 'title': 'Алиса'},
        {'id': _helperBot ^ _me, 'type': 'DIALOG', 'title': 'Помощник'},
        {'id': 640301, 'type': 'CHAT', 'title': 'Группа'},
        {'id': 640302, 'type': 'CHANNEL', 'title': 'Канал'},
      ],
      messages: const [
        MessageSearchHit(
          chatId: 640301,
          text: 'Синтетика',
          time: 1,
          senderId: 1,
        ),
      ],
      public: const [
        ChatSearchHit(id: 640401, type: 'CHANNEL', title: 'Публичный канал'),
        ChatSearchHit(id: 640402, type: 'CHAT', title: 'Публичная группа'),
      ],
    );

    SearchResults only(SearchCategory category) =>
        results.only(category, isBot: _isBot, peerOf: _peerOf);

    test('all keeps everything', () {
      expect(only(SearchCategory.all), same(results));
    });

    test('chats leave out channels and bots', () {
      final chats = only(SearchCategory.chats);
      expect(chats.phone?.id, _alice);
      expect(chats.contacts.map((r) => r['id']), [_alice]);
      expect(chats.chats.map((r) => r['title']), ['Алиса', 'Группа']);
      expect(chats.public.map((h) => h.id), [640402]);
      expect(chats.messages, isEmpty);
    });

    test('channels keep only channels, ours and public', () {
      final channels = only(SearchCategory.channels);
      expect(channels.chats.map((r) => r['id']), [640302]);
      expect(channels.public.map((h) => h.id), [640401]);
      expect(channels.contacts, isEmpty);
      expect(channels.phone, isNull);
    });

    test('bots keep the bot as a contact and as a dialog', () {
      final bots = only(SearchCategory.bots);
      expect(bots.contacts.map((r) => r['id']), [_helperBot]);
      expect(bots.chats.map((r) => r['title']), ['Помощник']);
      expect(bots.public, isEmpty);
    });

    test('messages keep only messages', () {
      final messages = only(SearchCategory.messages);
      expect(messages.messages, hasLength(1));
      expect(messages.chats, isEmpty);
      expect(messages.public, isEmpty);
    });

    test('a bot found by phone is not shown among chats', () {
      final byPhone = const SearchResults(
        phone: PhoneLookupResult(id: _helperBot),
      ).only(SearchCategory.chats, isBot: _isBot, peerOf: _peerOf);
      expect(byPhone.isEmpty, isTrue);
    });

    test('people lists everyone a bot check is needed for', () {
      expect(results.people, [_alice, _alice, _helperBot]);
    });
  });

  group('historyFits', () {
    bool fits(SearchHistoryEntry entry, SearchCategory category) =>
        historyFits(entry, category, isBot: _isBot, peerOf: _peerOf);

    final channel = _entry(640302, type: 'CHANNEL');
    final group = _entry(640301);
    final botDialog = _entry(_helperBot ^ _me, type: 'DIALOG');
    final botPerson = _entry(
      _helperBot,
      kind: SearchHistoryKind.contact,
      type: 'DIALOG',
    );
    final person = _entry(
      _alice,
      kind: SearchHistoryKind.contact,
      type: 'DIALOG',
    );

    test('sorts recent results into their tabs', () {
      expect(fits(channel, SearchCategory.channels), isTrue);
      expect(fits(channel, SearchCategory.chats), isFalse);
      expect(fits(group, SearchCategory.chats), isTrue);
      expect(fits(person, SearchCategory.chats), isTrue);
      expect(fits(botDialog, SearchCategory.bots), isTrue);
      expect(fits(botPerson, SearchCategory.bots), isTrue);
      expect(fits(botPerson, SearchCategory.chats), isFalse);
      expect(fits(person, SearchCategory.bots), isFalse);
    });

    test('all shows every recent result and messages none', () {
      for (final entry in [channel, group, botDialog, person]) {
        expect(fits(entry, SearchCategory.all), isTrue);
        expect(fits(entry, SearchCategory.messages), isFalse);
      }
    });
  });
}
