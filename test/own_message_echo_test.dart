import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/crypto/message_decryption_cache.dart';
import 'package:komet/core/protocol/opcode_map.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/storage/token_storage.dart';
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

class _PushOnlyApi extends Api {
  final pushes = StreamController<Packet>.broadcast();
  final states = StreamController<SessionState>.broadcast();

  @override
  Stream<Packet> get pushStream => pushes.stream;

  @override
  Stream<SessionState> get stateStream => states.stream;
}

const int _me = 1;
const int _chatId = 900402;
const int _alice = 900502;
const int _cid = -1700000000123;
const String _localId = 'temp_1_synthetic';

Packet _push(String id, {required int sender, int? cid}) => Packet(
  cmd: CmdType.push,
  opcode: Opcode.notifMessage,
  payload: {
    'chatId': _chatId,
    'message': {
      'id': id,
      'cid': ?cid,
      'time': 2000,
      'type': 'USER',
      'sender': sender,
      'text': 'Синтетическое сообщение',
      'attaches': const [],
    },
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _PushOnlyApi();

  setUpAll(() => chats.attachGlobalPushHandlers(api));

  tearDownAll(() async {
    await api.pushes.close();
    await api.states.close();
    await api.dispose();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final directory = Directory.systemTemp.createTempSync(
      'synthetic_own_echo_test',
    );
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    addTearDown(() async {
      await AppDatabase.close();
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    await AppDatabase.init();
    await AppDatabase.saveProfile(ProfileData.stub(_me));
    await TokenStorage.setActiveAccount(_me);
    await chats.cacheServerChat({
      'id': _chatId,
      'type': 'DIALOG',
      'status': 'ACTIVE',
      'participants': {'$_me': 0, '$_alice': 0},
    }, _me);
    await AppDatabase.saveMessages([
      const CachedMessage(
        id: _localId,
        accountId: _me,
        chatId: _chatId,
        senderId: _me,
        text: 'Синтетическое сообщение',
        time: 1990,
        status: 'pending',
        payload: {'cid': _cid},
      ).toDbRow(),
    ]);
  });

  Future<MessageEvent> deliver(Packet packet) async {
    final event = chats.messageEvents.first;
    api.pushes.add(packet);
    return event;
  }

  test('our own message from the server replaces the one still waiting', () async {
    final event = await deliver(_push('7301', sender: _me, cid: _cid));

    expect(event, isA<MessageSentEvent>());
    event as MessageSentEvent;
    expect(event.tempId, _localId);
    expect(event.message.id, '7301');
    expect(await AppDatabase.loadMessage(_me, _chatId, _localId), isNull);
    expect(await AppDatabase.loadMessage(_me, _chatId, '7301'), isNotNull);
    expect(await AppDatabase.loadPendingMessages(_me), isEmpty);
  });

  test('a different client id leaves the waiting message alone', () async {
    final event = await deliver(_push('7302', sender: _me, cid: _cid - 1));

    expect(event, isA<MessageAddedEvent>());
    expect(await AppDatabase.loadPendingMessages(_me), hasLength(1));
  });

  test('someone else reusing the number is not taken for our message', () async {
    final event = await deliver(_push('7303', sender: _alice, cid: _cid));

    expect(event, isA<MessageAddedEvent>());
    expect(await AppDatabase.loadPendingMessages(_me), hasLength(1));
  });

  test('an encrypted message keeps its sealed text after the echo', () async {
    final sealed = Uint8List.fromList([7, 7, 7]);
    await AppDatabase.saveMessages([
      CachedMessage(
        id: 'temp_2_synthetic',
        accountId: _me,
        chatId: _chatId,
        senderId: _me,
        text: 'синтетический шифротекст',
        time: 1995,
        status: 'pending',
        payload: const {'cid': _cid - 7},
        sealedText: sealed,
        e2ee: CachedMessage.e2eeText,
      ).toDbRow(),
    ]);
    MessageDecryptionCache.instance.seed(
      'temp_2_synthetic',
      'Синтетический открытый текст',
      accountId: _me,
      chatId: _chatId,
    );

    final event = await deliver(_push('7304', sender: _me, cid: _cid - 7));

    expect(event, isA<MessageSentEvent>());
    final confirmed = (event as MessageSentEvent).message;
    expect(confirmed.sealedText, sealed);
    expect(confirmed.e2ee, CachedMessage.e2eeText);
    final row = await AppDatabase.loadMessage(_me, _chatId, '7304');
    expect(CachedMessage.fromDbRow(row!).sealedText, sealed);
    expect(
      MessageDecryptionCache.instance
          .listenableFor('7304', accountId: _me, chatId: _chatId)
          .value
          ?.plaintext,
      'Синтетический открытый текст',
    );
  });

  test('a plain echo is taken as the server sent it', () {
    const local = CachedMessage(
      id: 'temp_3',
      accountId: _me,
      chatId: _chatId,
      senderId: _me,
      text: 'Синтетика',
      time: 1,
    );
    const confirmed = CachedMessage(
      id: '7305',
      accountId: _me,
      chatId: _chatId,
      senderId: _me,
      text: 'Синтетика',
      time: 2,
    );
    expect(confirmEcho(local, confirmed), same(confirmed));
  });
}
