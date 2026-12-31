import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/message_copy.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/crypto/e2ee_service.dart';
import 'package:komet/core/protocol/opcode_map.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/storage/chat_encryption_store.dart';
import 'package:komet/models/poll.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _account = 101;
const _chat = 404;

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPathProvider(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

class _CapturingApi extends Api {
  final calls = <({int opcode, Map<dynamic, dynamic> payload})>[];
  bool failNextMsgSend = false;
  int failMsgDeleteCount = 0;
  List<Map<String, dynamic>> delayedHistoryItems = const [];

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    beforeSend?.call();
    calls.add((opcode: opcode, payload: payload));
    if (opcode == Opcode.msgSend && failNextMsgSend) {
      failNextMsgSend = false;
      return Packet(cmd: CmdType.error, payload: const {'message': 'fail'});
    }
    if (opcode == Opcode.msgDelete && failMsgDeleteCount > 0) {
      failMsgDeleteCount--;
      return Packet(cmd: CmdType.error, payload: const {'message': 'fail'});
    }
    if (opcode == Opcode.chatHistory) {
      return Packet(
        cmd: CmdType.ok,
        payload: {'messages': delayedHistoryItems},
      );
    }
    return Packet(
      cmd: CmdType.ok,
      payload: {
        'message': {'id': 999, 'time': 1700000000000},
      },
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _CapturingApi api;
  late MessagesModule module;

  setUpAll(AppDatabase.init);

  setUp(() async {
    SharedPreferences.setMockInitialValues({'active_account_id': '$_account'});
    final directory = await Directory.systemTemp.createTemp(
      'synthetic_scheduled_backend',
    );
    final previousProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    await databaseFactory.setDatabasesPath(directory.path);
    await AppDatabase.saveProfile(ProfileData.stub(_account));
    E2eeService.instance.forgetAccount(_account);
    await ChatEncryptionStore.instance.setEnabled(_account, _chat, false);
    api = _CapturingApi();
    module = MessagesModule(api);
    addTearDown(() async {
      await api.dispose();
      await AppDatabase.close();
      PathProviderPlatform.instance = previousProvider;
      await directory.delete(recursive: true);
    });
  });

  test('delayedNotifySender reads flag and defaults to true', () {
    final silent = CachedMessage.fromPushPayload(_account, _chat, {
      'id': 1,
      'sender': _account,
      'time': 1000,
      'text': 'Lorem ipsum',
      'delayedAttributes': {'timeToFire': 2000, 'notifySender': false},
    });
    final defaultFlag = CachedMessage.fromPushPayload(_account, _chat, {
      'id': 2,
      'sender': _account,
      'time': 1000,
      'text': 'Lorem ipsum',
      'delayedAttributes': {'timeToFire': 2000},
    });

    expect(silent.delayedTimeToFire, 2000);
    expect(silent.delayedNotifySender, isFalse);
    expect(defaultFlag.delayedNotifySender, isTrue);
  });

  test('all message types propagate scheduledTime and notify flag', () async {
    const fireAt = 1800000000000;
    final copy = MessageCopy.of(
      CachedMessage(
        id: '10',
        accountId: _account,
        chatId: _chat,
        senderId: _account,
        text: 'Synthetic copy',
        time: 1000,
      ),
    )!;

    await module.sendMessage(
      _account,
      _chat,
      'Synthetic text',
      notify: false,
      scheduledTime: fireAt,
    );
    await module.forwardMessage(
      _chat,
      505,
      12,
      notify: false,
      scheduledTime: fireAt + 1,
    );
    await module.sendMessageCopy(
      _chat,
      copy,
      notify: false,
      scheduledTime: fireAt + 2,
      replyToMessageId: 42,
      replySourceChatId: _chat,
    );
    await module.sendVideoNoteMessage(
      _chat,
      'synthetic-token',
      duration: 1500,
      notify: false,
      scheduledTime: fireAt + 3,
    );
    await module.sendLocationMessage(
      _chat,
      55.0,
      37.0,
      notify: false,
      scheduledTime: fireAt + 4,
    );
    await module.sendContactMessage(
      _chat,
      777,
      notify: false,
      scheduledTime: fireAt + 5,
    );
    await module.sendPollMessage(
      _chat,
      'Synthetic poll',
      const ['Option A', 'Option B'],
      notify: false,
      scheduledTime: fireAt + 6,
    );
    await module.sendStickerMessage(
      _chat,
      888,
      notify: false,
      scheduledTime: fireAt + 7,
    );

    expect(api.calls.length, 8);
    for (var i = 0; i < api.calls.length; i++) {
      final payload = api.calls[i].payload;
      final message = payload['message'] as Map<dynamic, dynamic>;
      final delayed = message['delayedAttributes'] as Map<dynamic, dynamic>;
      expect(api.calls[i].opcode, Opcode.msgSend);
      expect(payload['notify'], isFalse);
      expect(delayed['timeToFire'], fireAt + i);
      expect(delayed['notifySender'], isFalse);
    }
    final copyMsg = api.calls[2].payload['message'] as Map<dynamic, dynamic>;
    expect((copyMsg['link'] as Map)['type'], 'REPLY');
    expect((copyMsg['link'] as Map)['messageId'], 42);
  });

  test('rescheduleMessage preserves text, elements, and notifySender', () async {
    final msg = CachedMessage(
      id: '55',
      accountId: _account,
      chatId: _chat,
      senderId: _account,
      text: 'Bold text',
      time: 1000,
      payload: {
        'elements': [
          {'type': 'STRONG', 'from': 0, 'length': 4},
        ],
        'delayedAttributes': {'timeToFire': 2000, 'notifySender': false},
      },
    );

    final ok = await module.rescheduleMessage(_chat, msg, timeToFire: 9000);
    expect(ok, isTrue);
    final call = api.calls.single;
    expect(call.opcode, Opcode.msgEdit);
    expect(call.payload['text'], 'Bold text');
    expect(call.payload['elements'], [
      {'type': 'STRONG', 'from': 0, 'length': 4},
    ]);
    expect(call.payload.containsKey('attachments'), isFalse);
    expect(call.payload['delayedAttributes'], {
      'timeToFire': 9000,
      'notifySender': false,
    });
  });

  test('sendScheduledMessageNow sends immediately then deletes delayed copy', () async {
    final msg = CachedMessage(
      id: '71',
      accountId: _account,
      chatId: _chat,
      senderId: _account,
      text: 'Send now text',
      time: 1000,
      payload: {
        'elements': [
          {'type': 'STRONG', 'from': 0, 'length': 4},
        ],
        'delayedAttributes': {'timeToFire': 9000, 'notifySender': false},
      },
    );

    expect(module.canSendScheduledNow(msg), isTrue);
    final ok = await module.sendScheduledMessageNow(
      _account,
      _chat,
      msg,
      notify: false,
    );

    expect(ok, isTrue);
    expect(api.calls.length, 2);
    expect(api.calls[0].opcode, Opcode.msgSend);
    final sentMsg = api.calls[0].payload['message'] as Map<dynamic, dynamic>;
    expect(sentMsg.containsKey('delayedAttributes'), isFalse);
    expect(api.calls[0].payload['notify'], isFalse);
    expect(api.calls[1].opcode, Opcode.msgDelete);
    expect(api.calls[1].payload['messageIds'], [71]);
    expect(api.calls[1].payload['itemType'], 'DELAYED');
  });

  test('sendScheduledMessageNow leaves delayed copy intact if send fails', () async {
    final msg = CachedMessage(
      id: '72',
      accountId: _account,
      chatId: _chat,
      senderId: _account,
      text: 'Will fail',
      time: 1000,
      payload: {
        'delayedAttributes': {'timeToFire': 9000, 'notifySender': true},
      },
    );
    api.failNextMsgSend = true;

    final ok = await module.sendScheduledMessageNow(_account, _chat, msg);

    expect(ok, isFalse);
    expect(api.calls.length, 1);
    expect(api.calls.single.opcode, Opcode.msgSend);
  });

  test('sendScheduledMessageNow supports polls and forwards', () async {
    final pollMsg = CachedMessage(
      id: '81',
      accountId: _account,
      chatId: _chat,
      senderId: _account,
      text: 'Poll description',
      time: 1000,
      payload: {
        'attaches': [
          {
            '_type': 'POLL',
            'title': 'Favorite color',
            'settings': PollSettings.multiple | PollSettings.anonymous,
            'answers': [
              {'text': 'Red'},
              {'text': 'Blue'},
            ],
          },
        ],
        'delayedAttributes': {'timeToFire': 9000, 'notifySender': true},
      },
    );

    final pollOk = await module.sendScheduledMessageNow(_account, _chat, pollMsg);
    expect(pollOk, isTrue);
    expect(api.calls[0].opcode, Opcode.msgSend);
    expect(api.calls[1].opcode, Opcode.msgDelete);

    final fwdMsg = CachedMessage(
      id: '82',
      accountId: _account,
      chatId: _chat,
      senderId: _account,
      time: 1000,
      payload: {
        'link': {'type': 'FORWARD', 'chatId': 505, 'messageId': 606},
        'delayedAttributes': {'timeToFire': 9000, 'notifySender': true},
      },
    );

    final fwdOk = await module.sendScheduledMessageNow(_account, _chat, fwdMsg);
    expect(fwdOk, isTrue);
    expect(api.calls[2].opcode, Opcode.msgSend);
    expect(api.calls[3].opcode, Opcode.msgDelete);
  });

  test('failed delete cleanup after sendNow returns false and retries only delete', () async {
    final msg = CachedMessage(
      id: '91',
      accountId: _account,
      chatId: _chat,
      senderId: _account,
      text: 'Cleanup retry',
      time: 1000,
      payload: {
        'delayedAttributes': {'timeToFire': 9000, 'notifySender': true},
      },
    );
    api.failMsgDeleteCount = 2;

    final firstOk = await module.sendScheduledMessageNow(_account, _chat, msg);
    expect(firstOk, isFalse);
    expect(api.calls.map((c) => c.opcode), [
      Opcode.msgSend,
      Opcode.msgDelete,
      Opcode.msgDelete,
    ]);

    api.calls.clear();
    final retryOk = await module.sendScheduledMessageNow(_account, _chat, msg);
    expect(retryOk, isTrue);
    expect(api.calls.map((c) => c.opcode), [Opcode.msgDelete]);

    api.calls.clear();
    api.failMsgDeleteCount = 2;
    expect(await module.sendScheduledMessageNow(_account, _chat, msg), isFalse);
    api.calls.clear();
    api.delayedHistoryItems = const [];
    await module.fetchDelayedMessages(_account, _chat);
    expect(api.calls.map((c) => c.opcode), [
      Opcode.msgDelete,
      Opcode.chatHistory,
    ]);
  });

  test('fetchDelayedMessages recognizes encrypted text for sendNow and reschedule', () async {
    await ChatEncryptionStore.instance.setEnabled(_account, _chat, true);
    const cipherText = 'SYNTHETIC_CIPHERTEXT';
    final cryptoModule = MessagesModule(
      api,
      isEncryptedText: (text) => text == cipherText,
    );
    api.delayedHistoryItems = [
      {
        'id': 95,
        'sender': _account,
        'time': 1000,
        'text': cipherText,
        'delayedAttributes': {'timeToFire': 9000, 'notifySender': false},
      },
    ];

    final items = await cryptoModule.fetchDelayedMessages(_account, _chat);
    expect(items, hasLength(1));
    expect(items.single.e2ee, CachedMessage.e2eeText);
    expect(cryptoModule.canSendScheduledNow(items.single), isTrue);

    api.calls.clear();
    final rescheduled = await cryptoModule.rescheduleMessage(
      _chat,
      items.single,
      timeToFire: 12000,
    );
    expect(rescheduled, isTrue);
    expect(api.calls.single.opcode, Opcode.msgEdit);

    api.calls.clear();
    final sentNow = await cryptoModule.sendScheduledMessageNow(
      _account,
      _chat,
      items.single,
      notify: false,
    );
    expect(sentNow, isTrue);
    expect(api.calls.map((c) => c.opcode), [Opcode.msgSend, Opcode.msgDelete]);
    expect(api.calls.first.payload['notify'], isFalse);
  });
}
