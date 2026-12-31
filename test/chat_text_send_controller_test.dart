import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale, TextRange;
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/backend/modules/comments.dart';
import 'package:komet/backend/modules/forward_sender.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/cache/message_session_cache.dart';
import 'package:komet/core/config/app_commands.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/storage/quick_reply_store.dart';
import 'package:komet/core/utils/haptics.dart';
import 'package:komet/core/utils/message_splitter.dart';
import 'package:komet/frontend/screens/chats/chat/chat_controller.dart';
import 'package:komet/frontend/screens/chats/chat/chat_text_send_controller.dart';
import 'package:komet/frontend/widgets/rich_message_controller.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPathProvider(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

class _DelayedApi extends Api {
  final started = Completer<void>();
  final response = Completer<Packet>();
  final requests = <Map<dynamic, dynamic>>[];
  int epoch = 1;
  Future<void> Function()? beforeDispatch;
  Future<Packet> Function(Map<dynamic, dynamic> message)? responder;
  SessionState currentState = SessionState.online;

  List<Object?> get sentTexts => [
    for (final request in requests) (request['message'] as Map)['text'],
  ];

  @override
  int get sessionEpoch => epoch;

  @override
  SessionState get state => currentState;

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
    if (!started.isCompleted) started.complete();
    return responder?.call(payload['message'] as Map) ?? response.future;
  }
}

class _Harness {
  _Harness({
    this.commentsMode = false,
    this.encrypt = true,
    this.limit = const MessagePartLimit(),
  });

  final MessagePartLimit limit;
  final confirmedParts = <int>[];
  bool confirms = true;

  final bool commentsMode;
  final bool encrypt;
  final api = _DelayedApi();
  late final comments = CommentsModule(api);
  final chat = ChatController()
    ..myId = 101
    ..chatId = 303;
  final composer = RichMessageController()..text = 'Synthetic plaintext';
  final hasText = ValueNotifier(true);
  final replyTo = ValueNotifier<CachedMessage?>(null);
  final forward = ValueNotifier<ForwardRequest?>(null);
  bool mounted = true;
  int bumps = 0;
  final notifications = <String>[];
  final executed = <String>[];
  final composed = Completer<void>();

  late final sender = ChatTextSendController(
    apiClient: api,
    messageSender: MessagesModule(api),
    commentSender: comments,
    chatController: chat,
    messageController: composer,
    hasText: hasText,
    replyTo: replyTo,
    pendingForward: forward,
    commentsMode: commentsMode,
    commentPostId: commentsMode ? 'synthetic-post' : null,
    bumpMessages: () => bumps++,
    scrollToBottom: () {},
    focusComposer: () {},
    setLastSentId: (_) {
      if (!composed.isCompleted) composed.complete();
    },
    notify: notifications.add,
    isMounted: () => mounted,
    l10nOf: () => lookupAppLocalizations(const Locale('ru')),
    chatOf: () => null,
    encryptOutgoing: (text, {notify = true}) async =>
        encrypt ? 'Synthetic ciphertext' : text,
    executeCommand: (command, _) async => executed.add(command.name),
    checkPrankTrigger: (_) {},
    confirmSend: ({int parts = 1}) async {
      confirmedParts.add(parts);
      return confirms;
    },
    partLimit: () => limit,
  );

  Future<void> dispose() async {
    comments.dispose();
    chat.dispose();
    composer.dispose();
    hasText.dispose();
    replyTo.dispose();
    forward.dispose();
    await api.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database database;

  setUpAll(AppDatabase.init);

  setUp(() async {
    SharedPreferences.setMockInitialValues({'active_account_id': '101'});
    MessageSessionCache.clearAll();
    Haptics.enabled = false;
    final directory = await Directory.systemTemp.createTemp('synthetic_send');
    final previousProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    await databaseFactory.setDatabasesPath(directory.path);
    await AppDatabase.saveProfile(ProfileData.stub(101));
    await AppDatabase.saveProfile(ProfileData.stub(202));
    await AppDatabase.saveChats([
      for (final accountId in [101, 202])
        for (final chatId in [303, 404])
          {
            'id': chatId,
            'account_id': accountId,
            'type': 'CHAT',
            'title': 'Synthetic chat',
            'cached_at': 0,
            'participants': '{}',
          },
    ]);
    database = await databaseFactory.openDatabase(
      '${directory.path}${Platform.pathSeparator}komet.db',
    );
    addTearDown(() async {
      await AppDatabase.close();
      MessageSessionCache.clearAll();
      Haptics.enabled = true;
      PathProviderPlatform.instance = previousProvider;
      await directory.delete(recursive: true);
    });
  });

  for (final scenario in [
    (
      name: 'closed chat',
      mounted: false,
      keepMessage: true,
      changeChat: false,
      error: TimeoutException('Synthetic timeout'),
      status: 'pending',
    ),
    (
      name: 'missing optimistic row',
      mounted: true,
      keepMessage: false,
      changeChat: false,
      error: TimeoutException('Synthetic timeout'),
      status: 'pending',
    ),
    (
      name: 'changed chat',
      mounted: true,
      keepMessage: true,
      changeChat: true,
      error: TimeoutException('Synthetic timeout'),
      status: 'pending',
    ),
    (
      name: 'permanent rejection in a closed chat',
      mounted: false,
      keepMessage: true,
      changeChat: false,
      error: const PacketError('Synthetic rejection'),
      status: 'error',
    ),
  ]) {
    test('a failed send persists after ${scenario.name}', () async {
      final harness = _Harness();
      addTearDown(harness.dispose);
      final sending = harness.sender.sendTextMessage();
      await harness.api.started.future;
      final composed = harness.chat.messages.single;
      harness.chat.persistSessionCache();
      harness.mounted = scenario.mounted;
      if (!scenario.keepMessage) harness.chat.messages = [];
      final bumps = harness.bumps;
      if (scenario.changeChat) {
        harness.chat
          ..myId = 202
          ..chatId = 404;
      }

      harness.api.response.completeError(scenario.error);
      await sending;

      final rows = await AppDatabase.loadMessages(101, 303);
      expect(rows, hasLength(1));
      expect(rows.single['status'], scenario.status);
      expect(rows.single['text'], 'Synthetic ciphertext');
      expect(rows.single['id'], composed.id);
      final pending = await AppDatabase.loadPendingMessages(101);
      expect(pending, hasLength(scenario.status == 'pending' ? 1 : 0));
      expect(await AppDatabase.loadPendingMessages(202), isEmpty);
      expect(
        MessageSessionCache.get(101, 303)!.messages.single.status,
        scenario.status,
      );
      expect(
        (await chats.getChat(101, 303)).single.lastMsgStatus,
        scenario.status,
      );
      expect((await chats.getChat(202, 404)).single.lastMsgStatus, isNull);
      expect(harness.bumps, bumps);
      expect(harness.notifications, isEmpty);
    });
  }

  test('an active chat displays and persists a failed send', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final sending = harness.sender.sendTextMessage();
    await harness.api.started.future;
    final bumps = harness.bumps;

    harness.api.response.completeError(TimeoutException('Synthetic timeout'));
    await sending;

    expect(harness.chat.messages.single.status, 'pending');
    expect(harness.chat.messages.single.text, 'Synthetic ciphertext');
    expect(harness.bumps, bumps + 1);
    expect(await AppDatabase.loadPendingMessages(101), hasLength(1));
    expect((await chats.getChat(101, 303)).single.lastMsgStatus, 'pending');
  });

  test('a rejected message goes back to the outbox on retry', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final sending = harness.sender.sendTextMessage();
    await harness.api.started.future;
    harness.api.response.completeError(
      const PacketError('Synthetic rejection'),
    );
    await sending;
    final failed = harness.chat.messages.single;
    harness.chat.persistSessionCache();
    expect(failed.status, 'error');
    expect(harness.sender.canRetry(failed), isTrue);
    expect(await AppDatabase.loadPendingMessages(101), isEmpty);

    await harness.sender.retry(failed);

    final queued = harness.chat.messages.single;
    expect(queued.status, 'pending');
    expect(queued.id, failed.id);
    expect(harness.sender.canRetry(queued), isFalse);
    expect(await AppDatabase.loadPendingMessages(101), hasLength(1));
    expect(
      MessageSessionCache.get(101, 303)!.messages.single.status,
      'pending',
    );
  });

  test('a failed comment stays outside the ordinary message outbox', () async {
    final harness = _Harness(commentsMode: true);
    addTearDown(harness.dispose);
    final sending = harness.sender.sendTextMessage();
    await harness.api.started.future;
    harness.mounted = false;
    final bumps = harness.bumps;

    harness.api.response.completeError(TimeoutException('Synthetic timeout'));
    await sending;

    expect(await AppDatabase.loadMessages(101, 303), isEmpty);
    expect(await AppDatabase.loadPendingMessages(101), isEmpty);
    expect(MessageSessionCache.get(101, 303), isNull);
    expect((await chats.getChat(101, 303)).single.lastMsgStatus, isNull);
    expect(harness.bumps, bumps);
  });

  test('a deleted in-flight message is not restored after failure', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final sending = harness.sender.sendTextMessage();
    await harness.api.started.future;
    final composed = harness.chat.messages.single;
    harness.chat.persistSessionCache();

    harness.chat.messages = [];
    MessageSessionCache.remove(101, 303);
    await AppDatabase.deleteMessage(101, 303, composed.id);
    await chats.reconcileLastMessage(101, 303);

    harness.api.response.completeError(TimeoutException('Synthetic timeout'));
    await sending;

    expect(await AppDatabase.loadMessages(101, 303), isEmpty);
    expect(await AppDatabase.loadPendingMessages(101), isEmpty);
    expect(harness.chat.messages, isEmpty);
    expect(MessageSessionCache.get(101, 303), isNull);
    expect((await chats.getChat(101, 303)).single.lastMsgStatus, isNull);
  });

  test('a fast network failure follows durable sending state', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final sending = harness.sender.sendTextMessage();
    await harness.api.started.future;

    expect(
      (await AppDatabase.loadMessages(101, 303)).single['status'],
      'sending',
    );
    expect((await chats.getChat(101, 303)).single.lastMsgStatus, 'sending');
    harness.api.response.completeError(TimeoutException('Synthetic timeout'));
    await sending;

    expect(
      (await AppDatabase.loadMessages(101, 303)).single['status'],
      'pending',
    );
    expect((await chats.getChat(101, 303)).single.lastMsgStatus, 'pending');
  });

  Future<CachedMessage> sendLinkAndAnswer(
    List<Map<String, dynamic>> acceptedElements,
  ) async {
    final harness = _Harness(encrypt: false);
    addTearDown(harness.dispose);
    harness.composer
      ..text = 'Synthetic link'
      ..setLink(const TextRange(start: 0, end: 9), 'synthetic');
    final sending = harness.sender.sendTextMessage();
    await harness.api.started.future;
    final request = harness.api.requests.single['message'] as Map;
    expect((request['elements'] as List).single['type'], 'LINK');
    expect(harness.chat.messages.single.payload?['elements'], isNotEmpty);

    harness.api.response.complete(
      Packet(
        cmd: CmdType.ok,
        payload: {
          'chatId': 303,
          'message': {
            'id': 'synthetic-sent',
            'time': 1000,
            'text': 'Synthetic link',
            'elements': acceptedElements,
          },
        },
      ),
    );
    await sending;

    final sent = harness.chat.messages.single;
    expect(sent.id, 'synthetic-sent');
    final row = (await AppDatabase.loadMessages(101, 303)).single;
    expect(
      CachedMessage.fromDbRow(row).payload?['elements'],
      sent.payload?['elements'],
    );
    await pumpEventQueue();
    return sent;
  }

  test('formatting the server dropped leaves the sent message', () async {
    final sent = await sendLinkAndAnswer(const []);
    expect(sent.payload?['elements'], isNull);
  });

  test('the sent message keeps the formatting the server accepted', () async {
    const accepted = [
      {
        'type': 'LINK',
        'length': 9,
        'attributes': {'checkResult': 2, 'url': 'https://example.com'},
      },
    ];
    final sent = await sendLinkAndAnswer(accepted);
    expect(sent.payload?['elements'], accepted);
  });

  test('a failed initial write prevents network dispatch', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    harness.chat.chatId = 505;

    await harness.sender.sendTextMessage();

    expect(harness.api.requests, isEmpty);
    expect(harness.chat.messages.single.status, 'error');
    expect(harness.notifications, hasLength(1));
    expect(await AppDatabase.loadPendingMessages(101), isEmpty);
  });

  test('a direct forward batch stops after its session changes', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final request = ForwardRequest(
      sourceChatId: 404,
      sourceChatName: 'Synthetic source',
      sourceChatIconUrl: '',
      sourceChatType: 'CHAT',
      messages: [
        for (final id in ['701', '702'])
          CachedMessage(
            id: id,
            accountId: 101,
            chatId: 404,
            senderId: 202,
            text: 'Synthetic forward $id',
            time: 1000,
          ),
      ],
    );
    harness.sender.setForwardRequest(request);
    final sending = harness.sender.sendForwardRequest();
    await harness.api.started.future;
    harness.api.epoch = 2;
    harness.api.response.complete(
      Packet(
        cmd: CmdType.ok,
        payload: {
          'message': {'id': 'synthetic-sent', 'time': 1000},
        },
      ),
    );

    expect(await sending, isFalse);
    expect(harness.api.requests, hasLength(1));
    expect(harness.forward.value!.messages.single.id, '702');
    final rows = await AppDatabase.loadMessages(101, 303);
    expect(rows.map((row) => row['id']), ['synthetic-sent']);
    expect(await AppDatabase.loadPendingMessages(101), isEmpty);
  });

  test('a session change during the initial write prevents dispatch', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    harness.api.response.complete(
      Packet(
        cmd: CmdType.ok,
        payload: {
          'message': {'id': 'synthetic-sent'},
        },
      ),
    );
    final locked = Completer<void>();
    final release = Completer<void>();
    final lock = database.transaction((_) async {
      locked.complete();
      await release.future;
    });
    await locked.future;
    final sending = harness.sender.sendTextMessage();
    await harness.composed.future;
    harness.api.epoch = 2;
    release.complete();
    await lock;
    await sending;

    expect(harness.api.requests, isEmpty);
    expect(await AppDatabase.loadPendingMessages(101), hasLength(1));
    expect((await chats.getChat(101, 303)).single.lastMsgStatus, 'pending');
  });

  test('deleting during the initial write prevents dispatch', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    harness.api.response.complete(
      Packet(
        cmd: CmdType.ok,
        payload: {
          'message': {'id': 'synthetic-sent'},
        },
      ),
    );
    final locked = Completer<void>();
    final release = Completer<void>();
    final lock = database.transaction((_) async {
      locked.complete();
      await release.future;
    });
    await locked.future;
    final sending = harness.sender.sendTextMessage();
    await harness.composed.future;
    final composed = harness.chat.messages.single;
    harness.chat.messages = [];
    MessageSessionCache.remove(101, 303);
    final deletion = AppDatabase.deleteMessage(
      101,
      303,
      composed.id,
    ).then((_) => chats.reconcileLastMessage(101, 303));
    await Future<void>.delayed(Duration.zero);
    release.complete();
    await lock;
    await deletion;
    await sending;

    expect(harness.api.requests, isEmpty);
    expect(await AppDatabase.loadMessages(101, 303), isEmpty);
    expect(MessageSessionCache.get(101, 303), isNull);
    expect((await chats.getChat(101, 303)).single.lastMsgStatus, isNull);
  });

  test('a session change at wire dispatch keeps the original queue', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final waiting = Completer<void>();
    final release = Completer<void>();
    harness.api.beforeDispatch = () async {
      waiting.complete();
      await release.future;
    };
    final sending = harness.sender.sendTextMessage();
    await waiting.future;
    harness.api.epoch = 2;
    release.complete();
    await sending;

    expect(harness.api.requests, isEmpty);
    expect(await AppDatabase.loadPendingMessages(101), hasLength(1));
  });

  test('a slash text without a local command is sent as a message', () async {
    AppCommands.current.value = true;
    final harness = _Harness(encrypt: false);
    addTearDown(harness.dispose);
    harness.composer.text = '/synthetic_unknown argument';

    final sending = harness.sender.sendTextMessage();
    await harness.api.started.future;
    harness.api.response.completeError(TimeoutException('Synthetic timeout'));
    await sending;

    final request = harness.api.requests.single['message'] as Map;
    expect(request['text'], '/synthetic_unknown argument');
    expect(harness.executed, isEmpty);
    expect(harness.notifications, isEmpty);
  });

  test('a local command runs without reaching the network', () async {
    AppCommands.current.value = true;
    final harness = _Harness(encrypt: false);
    addTearDown(harness.dispose);
    harness.composer.text = '/shrug';

    await harness.sender.sendTextMessage();

    expect(harness.executed, ['/shrug']);
    expect(harness.api.requests, isEmpty);
    expect(harness.composer.text, isEmpty);
  });

  test('a failed send keeps the client id the server already saw', () async {
    final harness = _Harness(encrypt: false);
    addTearDown(harness.dispose);
    final sending = harness.sender.sendTextMessage();
    await harness.api.started.future;
    harness.api.response.completeError(TimeoutException('Synthetic timeout'));
    await sending;

    final sentCid = (harness.api.requests.single['message'] as Map)['cid'];
    expect(sentCid, isA<int>());
    expect(sentCid as int, isNegative);
    final pending = CachedMessage.fromDbRow(
      (await AppDatabase.loadPendingMessages(101)).single,
    );
    expect(pending.clientId, sentCid);
    final waiting = await AppDatabase.unconfirmedByClientId(101, 303);
    expect(waiting.keys, [sentCid]);
    expect(waiting[sentCid]!['id'], pending.id);
    expect(await AppDatabase.unconfirmedByClientId(101, 404), isEmpty);
  });

  test('a confirmed message is no longer waiting for its echo', () async {
    final harness = _Harness(encrypt: false);
    addTearDown(harness.dispose);
    final sending = harness.sender.sendTextMessage();
    await harness.api.started.future;
    final sentCid =
        (harness.api.requests.single['message'] as Map)['cid'] as int;
    harness.api.response.complete(
      Packet(
        cmd: 1,
        opcode: 64,
        payload: {
          'message': {
            'id': 900777,
            'cid': sentCid,
            'text': 'Synthetic plaintext',
            'time': 1700000000000,
          },
        },
      ),
    );
    await sending;

    expect(await AppDatabase.unconfirmedByClientId(101, 303), isEmpty);
  });

  const ten = MessagePartLimit(maxLength: 10);
  const longText = 'aaaa bbbb cccc dddd eeee';
  const longParts = ['aaaa bbbb', 'cccc dddd', 'eeee'];

  Future<Packet> accept(Map<dynamic, dynamic> message, int id) => Future.value(
    Packet(
      cmd: CmdType.ok,
      payload: {
        'message': {'id': id, 'text': message['text']},
      },
    ),
  );

  _Harness splitHarness() {
    final harness = _Harness(encrypt: false, limit: ten);
    addTearDown(harness.dispose);
    harness.composer.text = longText;
    return harness;
  }

  CachedMessage question(int chatId) => CachedMessage(
    id: '900',
    accountId: 101,
    chatId: chatId,
    senderId: 202,
    text: 'Synthetic question',
    time: 500,
  );

  int idSentAt(int time) => time << 16;

  List<String?> texts(_Harness harness) => [
    for (final message in harness.chat.messages) message.text,
  ];

  Future<List<Object?>> storedColumn(String column) async => [
    for (final row in (await AppDatabase.loadMessages(101, 303)).reversed)
      row[column],
  ];

  test('a long text goes out as several messages in order', () async {
    final harness = splitHarness();
    harness.replyTo.value = question(303);
    var inFlight = 0;
    final base = DateTime.now().millisecondsSinceEpoch + 5000;
    harness.api.responder = (message) async {
      expect(++inFlight, 1);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      inFlight--;
      return accept(message, idSentAt(base + harness.api.requests.length));
    };

    await harness.sender.sendTextMessage();
    await pumpEventQueue();

    expect(harness.api.sentTexts, longParts);
    expect(harness.confirmedParts, [3]);
    expect(harness.composer.text, isEmpty);
    expect(texts(harness), longParts);
    expect(harness.chat.messages.map((message) => message.status), [
      'sent',
      'sent',
      'sent',
    ]);
    final requests = [
      for (final request in harness.api.requests) request['message'] as Map,
    ];
    expect(requests.map((message) => message['link'] != null), [
      true,
      false,
      false,
    ]);
    expect(requests.map((message) => message['cid']).toSet(), hasLength(3));
    expect(await storedColumn('text'), longParts);
    final chat = (await chats.getChat(101, 303)).single;
    expect(chat.lastMsgText, 'eeee');
    expect(chat.lastMsgStatus, 'sent');
  });

  test(
    'a template appended at the draft limit is split only on send',
    () async {
      final harness = _Harness(encrypt: false, limit: ten);
      addTearDown(harness.dispose);
      harness.composer.text = QuickReply.appendToDraft('0123456789', 'next');
      expect(harness.composer.text, '0123456789\nnext');
      expect(harness.api.requests, isEmpty);
      final base = DateTime.now().millisecondsSinceEpoch + 5000;
      harness.api.responder = (message) =>
          accept(message, idSentAt(base + harness.api.requests.length));

      await harness.sender.sendTextMessage();
      await pumpEventQueue();

      expect(harness.api.sentTexts, ['0123456789', 'next']);
      expect(harness.confirmedParts, [2]);
      expect(await storedColumn('text'), ['0123456789', 'next']);
    },
  );

  test('the unsent parts stay below the ones already sent', () async {
    final harness = splitHarness();
    final base = DateTime.now().millisecondsSinceEpoch + 60000;
    harness.api.responder = (message) => harness.api.requests.length == 1
        ? accept(message, idSentAt(base))
        : Future.error(TimeoutException('Synthetic timeout'));

    await harness.sender.sendTextMessage();

    expect(harness.api.sentTexts, longParts.take(2));
    expect(await storedColumn('text'), longParts);
    expect(await storedColumn('status'), ['sent', 'pending', 'pending']);
    expect(harness.chat.messages.map((message) => message.status), [
      'sent',
      'pending',
      'pending',
    ]);
    final times = [for (final m in harness.chat.messages) m.time];
    expect(times, [...times]..sort());
    expect(
      (await AppDatabase.loadPendingMessages(101)).map((row) => row['text']),
      longParts.skip(1),
    );
    final splits = {for (final m in harness.chat.messages) m.splitId};
    expect(splits, hasLength(1));
    expect(splits.single, isNotNull);
  });

  test('a rejected part stops the rest instead of leaving a gap', () async {
    final harness = splitHarness();
    harness.api.responder = (message) =>
        Future.error(const PacketError('Synthetic rejection'));

    await harness.sender.sendTextMessage();

    expect(harness.api.requests, hasLength(1));
    expect(await storedColumn('status'), ['error', 'error', 'error']);
    expect(texts(harness), longParts);
  });

  test('a rejected reply from another chat keeps a split text', () async {
    final harness = splitHarness();
    harness.replyTo.value = question(404);
    harness.sender.replySourceChatId = 404;
    harness.api.responder = (message) =>
        Future.error(const PacketError('Synthetic rejection'));

    await harness.sender.sendTextMessage();

    expect(texts(harness), longParts);
    expect(await storedColumn('status'), ['error', 'error', 'error']);
  });

  test('offline parts all wait in the outbox in order', () async {
    final harness = splitHarness();
    harness.api.currentState = SessionState.disconnected;

    await harness.sender.sendTextMessage();

    expect(harness.api.requests, isEmpty);
    expect(
      (await AppDatabase.loadPendingMessages(101)).map((row) => row['text']),
      longParts,
    );
  });

  test('a message typed after a split text waits for its parts', () async {
    final harness = splitHarness();
    harness.api.responder = (message) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return accept(message, 900000 + harness.api.requests.length);
    };

    final first = harness.sender.sendTextMessage();
    await harness.composed.future;
    await pumpEventQueue();
    harness.composer.text = 'after';
    await Future.wait([first, harness.sender.sendTextMessage()]);

    expect(harness.api.sentTexts, [...longParts, 'after']);
  });

  test('a part deleted while waiting is skipped', () async {
    final harness = splitHarness();
    harness.api.responder = (message) async {
      if (harness.api.requests.length == 1) {
        final second = harness.chat.messages[1];
        harness.chat.removeMessageAt(1);
        await AppDatabase.deleteMessage(101, 303, second.id);
      }
      return accept(message, 900000 + harness.api.requests.length);
    };

    await harness.sender.sendTextMessage();

    expect(harness.api.sentTexts, ['aaaa bbbb', 'eeee']);
    expect(texts(harness), ['aaaa bbbb', 'eeee']);
  });

  test('declining the confirmation keeps the text in the composer', () async {
    final harness = splitHarness()..confirms = false;

    await harness.sender.sendTextMessage();

    expect(harness.api.requests, isEmpty);
    expect(harness.chat.messages, isEmpty);
    expect(harness.composer.text, longText);
  });

  test('offline silent send persists notify false with the queued message', () async {
    final harness = _Harness()..api.currentState = SessionState.disconnected;

    await harness.sender.sendTextMessage(notify: false);

    expect(harness.api.requests, isEmpty);
    final pending = await AppDatabase.loadPendingMessages(101);
    expect(pending, hasLength(1));
    final message = CachedMessage.fromDbRow(pending.single);
    expect(message.notifyOnSend, isFalse);
  });
}
