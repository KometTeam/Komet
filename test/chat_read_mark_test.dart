import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/core/config/komet_settings.dart';
import 'package:komet/core/storage/ghost_read_store.dart';
import 'package:komet/core/storage/token_storage.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String directory;

  _SyntheticPathProvider(this.directory);

  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

class _MarkApi extends Api {
  final requests = <Map<dynamic, dynamic>>[];
  Future<void> Function()? beforeDispatch;

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    await beforeDispatch?.call();
    beforeSend?.call();
    requests.add(payload);
    return Packet(cmd: CmdType.ok, payload: const {});
  }
}

class _ConnectingMarkApi extends _MarkApi {
  final states = StreamController<SessionState>.broadcast();
  SessionState currentState = SessionState.connecting;

  @override
  SessionState get state => currentState;

  @override
  Stream<SessionState> get stateStream => states.stream;

  void connected() {
    currentState = SessionState.online;
    states.add(currentState);
  }
}

const _accountId = 1;
const _memberCount = 2000;
const _firstMember = 100;
const _memberMark = 1700000000000;

Map<String, dynamic> _bigGroup(int id, {required int unread}) => {
  'id': id,
  'type': 'CHAT',
  'status': 'ACTIVE',
  'title': 'Synthetic crowd',
  'newMessages': unread,
  'participants': {
    '$_accountId': 0,
    for (var i = 0; i < _memberCount; i++) '${_firstMember + i}': _memberMark,
  },
};

Future<CachedChat> _stored(int chatId) async =>
    (await chats.getChat(_accountId, chatId)).single;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await TokenStorage.clearActiveAccount();
    await KometSettings.load();
    await GhostReadStore.instance.clearAll();
    await GhostReadStore.instance.load();
    addTearDown(GhostReadStore.instance.clearAll);
    final directory = Directory.systemTemp.createTempSync(
      'synthetic_read_mark_test',
    );
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    addTearDown(() async {
      await AppDatabase.close();
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    await AppDatabase.init();
    await AppDatabase.saveProfile(
      ProfileData(
        id: _accountId,
        firstName: 'Synthetic owner',
        phone: 100000,
        country: 'ZZ',
        accountStatus: 0,
        updateTime: 1,
      ),
    );
    await chats.ensureLoaded(_accountId);
  });

  test('a read mark in a big group keeps every other member', () async {
    const chatId = -700;
    await chats.cacheServerChat(_bigGroup(chatId, unread: 40), _accountId);
    final api = _MarkApi();

    await chats.markReadUpTo(
      api,
      _accountId,
      chatId,
      '5000',
      _memberMark + 10,
      remaining: 12,
    );

    final stored = await _stored(chatId);
    expect(stored.unreadCount, 12);
    expect(stored.participants[_accountId], _memberMark + 10);
    expect(stored.participants.length, _memberCount + 1);
    expect(stored.participants[_firstMember + _memberCount - 1], _memberMark);
    expect(api.requests.single['mark'], _memberMark + 10);

    final cached = chats.cachedChat(_accountId, chatId)!.chat;
    expect(cached.unreadCount, 12);
    expect(cached.participants[_accountId], _memberMark + 10);
  });

  test('listeners see the new mark when they are told about it', () async {
    const chatId = -701;
    await chats.cacheServerChat(_bigGroup(chatId, unread: 40), _accountId);
    int? seenUnread;
    void listener() {
      seenUnread = chats.cachedChat(_accountId, chatId)?.chat.unreadCount;
    }

    chats.chatsChanged.addListener(listener);
    addTearDown(() => chats.chatsChanged.removeListener(listener));

    await chats.markReadUpTo(
      _MarkApi(),
      _accountId,
      chatId,
      '5000',
      _memberMark + 10,
      remaining: 7,
    );

    expect(seenUnread, 7);
  });

  test('a mark that changes nothing writes and announces nothing', () async {
    const chatId = -702;
    await chats.cacheServerChat(_bigGroup(chatId, unread: 40), _accountId);
    await chats.markReadUpTo(
      _MarkApi(),
      _accountId,
      chatId,
      '5000',
      _memberMark + 10,
      remaining: 3,
    );
    final revision = chats.chatsChanged.value;

    await chats.markReadUpTo(
      _MarkApi(),
      _accountId,
      chatId,
      '4000',
      _memberMark + 5,
      remaining: 3,
    );

    expect(chats.chatsChanged.value, revision);
    expect((await _stored(chatId)).participants[_accountId], _memberMark + 10);
  });

  test('a read mark of another account leaves the open one alone', () async {
    const chatId = -703;
    const otherId = 2;
    await AppDatabase.saveProfile(ProfileData.stub(otherId));
    await chats.cacheServerChat({
      ..._bigGroup(chatId, unread: 25),
      'participants': {'$_accountId': 0, '$otherId': 0},
    }, otherId);
    await chats.cacheServerChat({
      ..._bigGroup(chatId, unread: 40),
      'participants': {'$_accountId': 0, '$otherId': 0},
    }, _accountId);

    await chats.markReadUpTo(
      _MarkApi(),
      otherId,
      chatId,
      '5000',
      _memberMark + 10,
      remaining: 3,
    );

    final open = chats.cachedChat(_accountId, chatId)!.chat;
    expect(open.unreadCount, 40);
    expect(open.participants[otherId], 0);
    final row = await AppDatabase.loadChat(otherId, chatId);
    expect(CachedChat.fromDbRow(row.single).unreadCount, 3);
  });

  test('anti read only sends marks for the exempt chat and account', () async {
    await TokenStorage.setActiveAccount(_accountId);
    const allowed = -710;
    const held = -711;
    const otherId = 2;
    await KometSettings.setAntiRead(true);
    expect(
      await KometSettings.setAntiReadException(_accountId, allowed, true),
      isTrue,
    );
    await AppDatabase.saveProfile(ProfileData.stub(otherId));
    await chats.cacheServerChat(_bigGroup(allowed, unread: 40), _accountId);
    await chats.cacheServerChat(_bigGroup(held, unread: 40), _accountId);
    await chats.cacheServerChat({
      ..._bigGroup(allowed, unread: 40),
      'participants': {'$otherId': 0},
    }, otherId);

    final api = _MarkApi();
    await chats.markRead(api, _accountId, allowed, '5000', _memberMark + 10);
    await chats.markReadUpTo(
      api,
      _accountId,
      held,
      '6000',
      _memberMark + 20,
      remaining: 5,
    );
    await chats.markReadUpTo(
      api,
      otherId,
      allowed,
      '7000',
      _memberMark + 30,
      remaining: 6,
    );

    expect(api.requests.single['chatId'], allowed);
    expect(api.requests.single['type'], 'READ_MESSAGE');
    expect((await _stored(allowed)).unreadCount, 0);
    expect((await _stored(held)).unreadCount, 5);
    expect(GhostReadStore.instance.of(_accountId, allowed), isNull);
    expect(
      GhostReadStore.instance.of(_accountId, held)?.mark,
      _memberMark + 20,
    );
    expect(
      GhostReadStore.instance.of(otherId, allowed)?.mark,
      _memberMark + 30,
    );
  });

  test(
    'exception sends partial reads and still preserves ghost mode',
    () async {
      await TokenStorage.setActiveAccount(_accountId);
      const allowed = -712;
      await KometSettings.setAntiRead(true);
      await KometSettings.setGhostMode(true);
      await KometSettings.setAntiReadException(_accountId, allowed, true);
      await chats.cacheServerChat(_bigGroup(allowed, unread: 40), _accountId);
      final api = _MarkApi();

      await chats.markReadUpTo(
        api,
        _accountId,
        allowed,
        '5000',
        _memberMark + 10,
        remaining: 9,
      );

      expect(api.requests.single['chatId'], allowed);
      expect((await _stored(allowed)).unreadCount, 9);
      expect(KometSettings.ghostMode.value, isTrue);
      expect(
        GhostReadStore.instance.of(_accountId, allowed)?.mark,
        _memberMark + 10,
      );
    },
  );

  test('revoking an exception before dispatch keeps the read local', () async {
    await TokenStorage.setActiveAccount(_accountId);
    const chatId = -713;
    await KometSettings.setAntiRead(true);
    await KometSettings.setAntiReadException(_accountId, chatId, true);
    await chats.cacheServerChat(_bigGroup(chatId, unread: 40), _accountId);
    final api = _MarkApi()
      ..beforeDispatch = () async {
        await KometSettings.setAntiReadException(_accountId, chatId, false);
      };

    await chats.markRead(api, _accountId, chatId, '5000', _memberMark + 10);

    expect(api.requests, isEmpty);
    expect((await _stored(chatId)).unreadCount, 0);
    expect(
      GhostReadStore.instance.of(_accountId, chatId)?.mark,
      _memberMark + 10,
    );
  });

  test(
    'adding an exception does not reveal prior reads on reconnect',
    () async {
      await TokenStorage.setActiveAccount(_accountId);
      const chatId = -714;
      await KometSettings.setAntiRead(true);
      await chats.cacheServerChat(_bigGroup(chatId, unread: 40), _accountId);
      final api = _MarkApi();
      await chats.markRead(api, _accountId, chatId, '5000', _memberMark + 10);
      expect(api.requests, isEmpty);

      await KometSettings.setAntiReadException(_accountId, chatId, true);
      await chats.revealAllLocalReads(api, accountId: _accountId);
      expect(api.requests, isEmpty);
      expect(
        GhostReadStore.instance.of(_accountId, chatId)!.needsReveal,
        isTrue,
      );

      await KometSettings.setAntiRead(false);
      await chats.revealAllLocalReads(api, accountId: _accountId);
      expect(api.requests.single['messageId'], 5000);
      expect(
        GhostReadStore.instance.of(_accountId, chatId)!.needsReveal,
        isFalse,
      );
    },
  );

  test(
    'an account switch prevents an exempt read from reaching the wire',
    () async {
      const chatId = -715;
      await TokenStorage.setActiveAccount(_accountId);
      await KometSettings.setAntiRead(true);
      await KometSettings.setAntiReadException(_accountId, chatId, true);
      await chats.cacheServerChat(_bigGroup(chatId, unread: 40), _accountId);

      final api = _MarkApi()
        ..beforeDispatch = () => TokenStorage.setActiveAccount(_accountId + 1);
      await chats.markRead(api, _accountId, chatId, '5000', _memberMark + 10);
      expect(api.requests, isEmpty);

      await chats.markReadUpTo(
        api,
        _accountId,
        chatId,
        '6000',
        _memberMark + 20,
        remaining: 1,
      );
      expect(api.requests, isEmpty);
    },
  );

  test('a normal read waits for a connecting session and then sends', () async {
    const chatId = -716;
    await chats.cacheServerChat(_bigGroup(chatId, unread: 40), _accountId);
    final api = _ConnectingMarkApi();
    addTearDown(api.states.close);
    final mark = chats.markReadUpTo(
      api,
      _accountId,
      chatId,
      '5000',
      _memberMark + 10,
      remaining: 3,
    );
    expect(api.requests, isEmpty);
    api.connected();
    await mark;
    expect(api.requests.single['chatId'], chatId);
  });

  test('existing explicit disclosure after an action is unchanged', () async {
    const chatId = -717;
    await KometSettings.setAntiRead(true);
    await KometSettings.setGhostMode(true);
    await chats.cacheServerChat(_bigGroup(chatId, unread: 40), _accountId);
    final api = _MarkApi();
    await chats.markRead(api, _accountId, chatId, '5000', _memberMark + 10);
    await chats.revealLocalReadAfterAction(api, chatId, accountId: _accountId);
    expect(api.requests, isEmpty);

    await KometSettings.setGhostMode(false);
    await chats.revealLocalReadAfterAction(api, chatId, accountId: _accountId);
    expect(api.requests.single['messageId'], 5000);
    expect(KometSettings.antiRead.value, isTrue);
  });

  test('an unknown active account cannot send an exempt read', () async {
    const chatId = -718;
    await TokenStorage.clearActiveAccount();
    await KometSettings.setAntiRead(true);
    await KometSettings.setAntiReadException(_accountId, chatId, true);
    await chats.cacheServerChat(_bigGroup(chatId, unread: 40), _accountId);
    final api = _MarkApi();
    await chats.markRead(api, _accountId, chatId, '5000', _memberMark + 10);
    expect(api.requests, isEmpty);
    expect(
      GhostReadStore.instance.of(_accountId, chatId)?.mark,
      _memberMark + 10,
    );

    await TokenStorage.setActiveAccount(_accountId);
    await chats.markReadUpTo(
      api,
      _accountId,
      chatId,
      '6000',
      _memberMark + 20,
      remaining: 0,
    );
    expect(api.requests.single['chatId'], chatId);
  });
}
