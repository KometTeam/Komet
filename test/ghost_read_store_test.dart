import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/storage/ghost_read_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _account = 900001;
const int _chat = 900201;

GhostRead _read() => GhostReadStore.instance.of(_account, _chat)!;

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GhostReadStore.instance.clearAll();
    await GhostReadStore.instance.load();
  });

  test(
    'a chat read locally stays read while the server still counts it',
    () async {
      await GhostReadStore.instance.noteLocalRead(
        _account,
        _chat,
        mark: 1000,
        left: 0,
        serverUnread: 5,
        serverOwnMark: 400,
      );
      expect(_read().unreadFor(5, lastMessageTime: 1000), 0);
      expect(_read().unreadFor(5), 0);
    },
  );

  test('messages arriving after the local read are counted', () async {
    await GhostReadStore.instance.noteLocalRead(
      _account,
      _chat,
      mark: 1000,
      left: 0,
      serverUnread: 5,
      serverOwnMark: 400,
    );
    await GhostReadStore.instance.noteServer(_account, _chat, unread: 8);
    expect(_read().unreadFor(8, lastMessageTime: 1300), 3);
  });

  test('reading again rebases on the latest server count', () async {
    await GhostReadStore.instance.noteLocalRead(
      _account,
      _chat,
      mark: 1000,
      left: 0,
      serverUnread: 5,
      serverOwnMark: 400,
    );
    await GhostReadStore.instance.noteServer(_account, _chat, unread: 8);
    await GhostReadStore.instance.noteLocalRead(
      _account,
      _chat,
      mark: 1300,
      left: 0,
      serverUnread: 0,
      serverOwnMark: 0,
    );
    expect(_read().mark, 1300);
    expect(_read().serverOwnMark, 400);
    expect(_read().unreadFor(8, lastMessageTime: 1300), 0);
    expect(_read().unreadFor(9, lastMessageTime: 1400), 1);
  });

  test('stores the message id for revealing a read after an action', () async {
    await GhostReadStore.instance.noteLocalRead(
      _account,
      _chat,
      messageId: '70001',
      mark: 1000,
      left: 0,
      serverUnread: 5,
      serverOwnMark: 400,
    );
    await GhostReadStore.instance.noteLocalRead(
      _account,
      _chat,
      messageId: '70002',
      mark: 1300,
      left: 0,
      serverUnread: 5,
      serverOwnMark: 400,
    );

    expect(_read().messageId, '70002');
    expect(_read().needsReveal, isTrue);
    await GhostReadStore.instance.markRevealed(_account, _chat, 1300);
    expect(_read().needsReveal, isFalse);
  });

  test('a partial read keeps what is left below', () async {
    await GhostReadStore.instance.noteLocalRead(
      _account,
      _chat,
      mark: 1000,
      left: 2,
      serverUnread: 5,
      serverOwnMark: 400,
    );
    expect(_read().unreadFor(5, lastMessageTime: 1200), 2);
  });

  test('the count never goes below zero or above the server count', () async {
    await GhostReadStore.instance.noteLocalRead(
      _account,
      _chat,
      mark: 1000,
      left: 4,
      serverUnread: 5,
      serverOwnMark: 400,
    );
    expect(_read().unreadFor(2, lastMessageTime: 1200), 1);
    expect(_read().unreadFor(0, lastMessageTime: 1200), 0);
  });

  group('who wins against the server', () {
    Future<void> readAt(int mark) => GhostReadStore.instance.noteLocalRead(
      _account,
      _chat,
      messageId: '70003',
      mark: mark,
      left: 0,
      serverUnread: 5,
      serverOwnMark: 400,
    );

    test('a held read outranks an older server mark', () async {
      await readAt(1000);
      expect(_read().outranks(400, held: true), isTrue);
    });

    test('the server wins once it has caught up', () async {
      await readAt(1000);
      expect(_read().outranks(1000, held: true), isFalse);
      expect(_read().outranks(1200, held: true), isFalse);
    });

    test('an unsent read stays after the modes are switched off', () async {
      await readAt(1000);
      expect(_read().keptBy(held: false), isTrue);
      expect(_read().outranks(400, held: false), isTrue);
    });

    test('a sent read gives way to the server once nothing holds it', () async {
      await readAt(1000);
      await GhostReadStore.instance.markRevealed(_account, _chat, 1000);
      expect(_read().keptBy(held: false), isFalse);
      expect(_read().outranks(400, held: false), isFalse);
      expect(_read().outranks(400, held: true), isTrue);
    });
  });
}
