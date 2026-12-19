import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String directory;

  _SyntheticPathProvider(this.directory);

  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

class _MarkApi extends Api {
  final requests = <Map<dynamic, dynamic>>[];

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    requests.add(payload);
    return Packet(cmd: CmdType.ok, payload: const {});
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
  setUp(() async {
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
}
