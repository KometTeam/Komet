import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/backend/modules/pins.dart';
import 'package:komet/core/config/server_limits.dart';
import 'package:komet/core/protocol/opcode_map.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/models/chat_pins.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _account = 101;
const _chat = 909;
const _peer = 202;
const _base = 1700000000000;
const PinnedChatRef _ref = (
  accountId: _account,
  chatId: _chat,
  chatType: 'DIALOG',
);

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPathProvider(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

class _PinsApi extends Api {
  final pushes = StreamController<Packet>.broadcast();
  final requests = <(int, Map<dynamic, dynamic>)>[];
  final pinned = <int, int>{};
  final Set<int> stuck = {};
  int updateTime = 0;
  Object? failure;

  @override
  SessionState get state => SessionState.online;

  @override
  Stream<Packet> get pushStream => pushes.stream;

  List<Map<dynamic, dynamic>> sent(int opcode) => [
    for (final (code, payload) in requests)
      if (code == opcode) payload,
  ];

  void seed(Iterable<int> ids, {int options = CachedMessage.pinnedForAll}) {
    for (final id in ids) {
      pinned[id] = options;
    }
    updateTime++;
  }

  Map<String, dynamic> change(
    int action,
    List<int> ids, {
    int options = CachedMessage.pinnedForAll,
  }) {
    final previous = updateTime++;
    final changed = switch (action) {
      0 || 1 => ids,
      _ => pinned.keys.where((id) => !stuck.contains(id)).toList(),
    };
    for (final id in changed) {
      action == 0 ? pinned[id] = options : pinned.remove(id);
    }
    return {
      'pinnedMessagesState': {
        'chatId': {'type': 0, 'primaryId': _chat},
        'lastPinnedUpdateTime': updateTime,
        'prevPinnedUpdateTime': previous,
        'totalPinnedMessagesCount': pinned.length,
        'changedPinnedMessageIds': changed,
        'changedPinnedMessageType': options == CachedMessage.pinnedForMe
            ? 2
            : 1,
        'lastAction': action,
      },
    };
  }

  void push(Map<String, dynamic> payload) {
    pushes.add(
      Packet(
        cmd: CmdType.ok,
        opcode: Opcode.notifPinnedMessages,
        payload: payload,
      ),
    );
  }

  Map<String, dynamic> _message(int id) => {
    'id': id,
    'time': _base + id * 1000,
    'sender': _peer,
    'text': 'Synthetic pin $id',
    'options': pinned[id],
  };

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    requests.add((opcode, payload));
    if (failure case final failure?) throw failure;
    final Map<String, dynamic> answer;
    switch (opcode) {
      case Opcode.pinnedMessagesStates:
        answer = {
          'pinnedMessagesStates': [
            {
              'chatId': (payload['chatIds'] as List).single,
              if (updateTime > 0) 'lastPinnedUpdateTime': updateTime,
              'totalPinnedMessagesCount': pinned.length,
            },
          ],
        };
      case Opcode.pinnedMessagesGet:
        final from = payload['from'] as int;
        final ids =
            pinned.keys.where((id) => _base + id * 1000 <= from).toList()
              ..sort((a, b) => b.compareTo(a));
        answer = {
          'pinnedMessages': [
            for (final id in ids.take(payload['backward'] as int)) _message(id),
          ],
        };
      case Opcode.pinnedMessagesUpdate:
        answer = change(
          payload['action'] as int,
          (payload['messageIds'] as List? ?? const []).cast<int>(),
          options: payload['forMe'] == true
              ? CachedMessage.pinnedForMe
              : CachedMessage.pinnedForAll,
        );
      default:
        answer = const {};
    }
    return Packet(cmd: CmdType.ok, opcode: opcode, payload: answer);
  }
}

Future<void> _eventually(
  FutureOr<Object?> Function() actual,
  Object? matcher,
) async {
  final expected = wrapMatcher(matcher);
  final waited = Stopwatch()..start();
  var value = await actual();
  while (!expected.matches(value, {}) && waited.elapsed.inSeconds < 10) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    value = await actual();
  }
  expect(value, expected);
}

CachedMessage _message(int id) => CachedMessage(
  id: '$id',
  accountId: _account,
  chatId: _chat,
  senderId: _peer,
  text: 'Synthetic pin $id',
  time: _base + id * 1000,
  status: 'sent',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _PinsApi api;
  late PinsModule pins;

  ChatPins current() => pins.watch(_ref).value!;
  List<String> ids() => [for (final m in current().messages) m.id];

  setUpAll(AppDatabase.init);

  setUp(() async {
    SharedPreferences.setMockInitialValues({'active_account_id': '$_account'});
    final directory = await Directory.systemTemp.createTemp('synthetic_pins');
    final previousProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    await databaseFactory.setDatabasesPath(directory.path);
    await AppDatabase.saveProfile(ProfileData.stub(_account));
    await AppDatabase.saveChats([
      {
        'id': _chat,
        'account_id': _account,
        'type': 'DIALOG',
        'title': 'Synthetic dialog',
        'cached_at': 0,
        'participants': '{}',
      },
    ]);
    await ServerLimits.save(_account, const {'multipin-dialog': true});
    api = _PinsApi();
    pins = PinsModule(api, MessagesModule(api));
    addTearDown(() async {
      await pumpEventQueue(times: 60);
      pins.dispose();
      await api.pushes.close();
      await api.dispose();
      await AppDatabase.close();
      PathProviderPlatform.instance = previousProvider;
      await directory.delete(recursive: true);
    });
  });

  test('a chat without pins asks only for its state', () async {
    await pins.refresh(_ref);
    expect(current().isEmpty, isTrue);
    expect(api.sent(Opcode.pinnedMessagesGet), isEmpty);
    expect(api.sent(Opcode.pinnedMessagesStates).single['chatIds'], [
      {'type': 0, 'primaryId': _chat},
    ]);
  });

  test('nothing is requested without the server flag', () async {
    await ServerLimits.save(_account, const {});
    await pins.refresh(_ref);
    expect(pins.supports(_ref), isFalse);
    expect(pins.watch(_ref).value, isNull);
    expect(api.requests, isEmpty);
  });

  test('an unknown opcode is never sent twice', () async {
    api.failure = const PacketError(
      'Synthetic error',
      errorKey: 'proto.opcode',
    );
    for (var i = 0; i < 5; i++) {
      await pins.refresh(_ref);
    }
    expect(api.requests, hasLength(1));
    expect(pins.supports(_ref), isFalse);
  });

  test('pins load oldest first and reload only after a change', () async {
    api.seed([3, 1, 2]);
    await pins.refresh(_ref);
    expect(ids(), ['1', '2', '3']);
    await pins.refresh(_ref);
    expect(api.sent(Opcode.pinnedMessagesGet), hasLength(1));

    api.seed([4]);
    await pins.refresh(_ref);
    expect(ids(), ['1', '2', '3', '4']);

    await _eventually(() async {
      final row = (await AppDatabase.loadChat(_account, _chat)).single;
      return [row['pinned_msg_id'], row['pinned_msg_text']];
    }, [4, 'Synthetic pin 4']);
  });

  test('older pins come page by page', () async {
    api.seed([for (var id = 1; id <= PinsModule.pageSize + 5; id++) id]);
    await pins.refresh(_ref);
    expect(ids().first, '6');
    expect(current().numberAt(0), 6);
    expect(current().hasOlder, isTrue);

    await pins.loadOlder(_ref);
    expect(ids(), hasLength(PinsModule.pageSize + 5));
    expect(current().hasOlder, isFalse);
    expect(current().numberAt(0), 1);
  });

  test('a personal pin is sent and marked as personal', () async {
    api.seed([1]);
    await pins.refresh(_ref);
    expect(
      await pins.pin(_ref, _message(2), forMe: true, notify: false),
      isNull,
    );
    expect(api.sent(Opcode.pinnedMessagesUpdate).single, {
      'chatId': {'type': 0, 'primaryId': _chat},
      'action': 0,
      'forMe': true,
      'notify': false,
      'messageIds': [2],
    });
    expect(ids(), ['1', '2']);
    expect(current().messages.last.isPinnedForMe, isTrue);
    expect(current().messages.first.isPinnedForMe, isFalse);
  });

  test('unpinning sends no visibility and clears the mark', () async {
    api.seed([1, 2]);
    await pins.refresh(_ref);
    await pins.unpin(_ref, current().messages.last);
    expect(api.sent(Opcode.pinnedMessagesUpdate).single.keys, [
      'chatId',
      'action',
      'notify',
      'messageIds',
    ]);
    expect(ids(), ['1']);
    final stale = _message(2).withPinOptions(CachedMessage.pinnedForAll);
    expect(current().pinOptionsOf(stale), 0);
  });

  test('pushes from the other side are applied in place', () async {
    api.seed([1, 2]);
    await pins.refresh(_ref);
    await AppDatabase.saveMessages([_message(3).toDbRow()]);

    api.push(api.change(0, [3]));
    await _eventually(ids, ['1', '2', '3']);
    api.push(api.change(1, [1]));
    await _eventually(ids, ['2', '3']);
    expect(api.sent(Opcode.pinnedMessagesGet), hasLength(1));
  });

  test('an unknown pinned message reloads the list', () async {
    api.seed([1]);
    await pins.refresh(_ref);
    api.push(api.change(0, [7]));
    await _eventually(ids, ['1', '7']);
    expect(api.sent(Opcode.pinnedMessagesGet), hasLength(2));
  });

  test('a push after a missed one reloads the list', () async {
    api.seed([1, 2, 3]);
    await pins.refresh(_ref);
    api.change(1, [1]);
    api.push(api.change(1, [2]));
    await _eventually(ids, ['3']);
  });

  test('unpin all keeps what the server kept', () async {
    api.seed([1, 2, 3]);
    api.stuck.add(2);
    await pins.refresh(_ref);
    expect(await pins.unpinAll(_ref), isNull);
    expect(
      api.sent(Opcode.pinnedMessagesUpdate).single.containsKey('messageIds'),
      isFalse,
    );
    expect(ids(), ['2']);

    api.stuck.clear();
    await pins.unpinAll(_ref);
    expect(current().isEmpty, isTrue);
  });

  test('a refused pin explains why and changes nothing', () async {
    api.seed([1]);
    await pins.refresh(_ref);
    for (final (key, kind) in [
      ('pinned.limit', PinFailureKind.limit),
      ('pinned.denied', PinFailureKind.denied),
      ('pinned.invalid.operation', PinFailureKind.invalid),
      ('synthetic.error', PinFailureKind.other),
    ]) {
      api.failure = PacketError('Synthetic error', errorKey: key);
      final failure = await pins.pin(
        _ref,
        _message(2),
        forMe: false,
        notify: true,
      );
      expect(failure?.kind, kind);
    }
    expect(ids(), ['1']);
  });

  test('a concealed pin returns when the unpin is undone', () async {
    api.seed([1, 2]);
    await pins.refresh(_ref);
    pins.conceal(_ref, '2');
    expect(ids(), ['1']);
    expect(current().total, 1);
    pins.reveal(_ref, '2');
    expect(ids(), ['1', '2']);
  });

  test('a deleted message leaves the pins', () async {
    api.seed([1, 2]);
    await pins.refresh(_ref);
    pins.forget(_account, _chat, ['2', '8']);
    expect(ids(), ['1']);
    expect(current().total, 1);
  });
}
