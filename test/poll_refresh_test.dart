import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/backend/modules/poll_refresher.dart';
import 'package:komet/backend/modules/polls.dart';
import 'package:komet/core/protocol/opcode_map.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/models/poll.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _chat = 700001;
const PollRef _first = (messageId: 11, pollId: 1);
const PollRef _second = (messageId: 12, pollId: 2);
const Duration _interval = Duration(seconds: 5);

Map<String, dynamic> _poll(int id, {int total = 0, int settings = 4}) => {
  'pollId': id,
  'title': 'Synthetic question',
  'settings': settings,
  'version': 1,
  'answers': [
    {'answerId': 1, 'text': 'Synthetic answer'},
  ],
  'state': {
    'total': total,
    'result': [
      {'answerId': 1, 'voteCount': total, 'rate': 0, 'options': 0},
    ],
  },
};

class _PollApi extends Api {
  final requests = <(int, Map<dynamic, dynamic>)>[];
  Future<Object?> Function(int opcode)? answer;

  @override
  SessionState get state => SessionState.online;

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    requests.add((opcode, payload));
    return Packet(
      cmd: CmdType.ok,
      opcode: opcode,
      payload: await answer!(opcode),
    );
  }
}

void main() {
  late List<List<PollRef>> calls;
  late Set<int> closed;
  late bool ok;
  late _PollApi api;
  late PollsModule polls;

  PollRefresher refresher() => PollRefresher(
    refresh: (_, polls) async {
      calls.add(polls);
      return ok;
    },
    intervalOf: (_) => _interval,
    isOpen: (id) => !closed.contains(id),
  );

  setUp(() {
    calls = [];
    closed = {};
    ok = true;
    SharedPreferences.setMockInitialValues({});
    api = _PollApi();
    polls = PollsModule(api, MessagesModule(api));
  });

  tearDown(() async {
    polls.dispose();
    await api.dispose();
  });

  testWidgets('visible polls of a chat are refreshed in one request', (
    tester,
  ) async {
    final target = refresher();
    final stopFirst = target.watch(_chat, _first);
    final stopSecond = target.watch(_chat, _second);

    await tester.pump(_interval);
    expect(calls, [
      [_first, _second],
    ]);

    stopFirst();
    await tester.pump(_interval);
    expect(calls.last, [_second]);

    stopSecond();
    await tester.pump(_interval * 3);
    expect(calls, hasLength(2));
  });

  testWidgets('a closed poll is left alone', (tester) async {
    final stop = refresher().watch(_chat, _first);
    closed.add(_first.pollId);
    await tester.pump(_interval * 3);
    expect(calls, isEmpty);
    stop();
  });

  testWidgets('a stale poll is refreshed at once', (tester) async {
    final stop = refresher().watch(_chat, _first, stale: true);
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, hasLength(1));
    stop();
  });

  testWidgets('failures slow the refresh down', (tester) async {
    ok = false;
    final stop = refresher().watch(_chat, _first);
    await tester.pump(_interval);
    expect(calls, hasLength(1));
    await tester.pump(_interval);
    expect(calls, hasLength(1));
    await tester.pump(_interval);
    expect(calls, hasLength(2));
    stop();
  });

  testWidgets('nothing is requested while the app is hidden', (tester) async {
    final binding = tester.binding;
    void enter(List<AppLifecycleState> states) =>
        states.forEach(binding.handleAppLifecycleStateChanged);

    enter([AppLifecycleState.resumed]);
    final stop = refresher().watch(_chat, _first);
    enter([AppLifecycleState.inactive, AppLifecycleState.hidden]);
    await tester.pump(_interval * 3);
    expect(calls, isEmpty);

    enter([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, hasLength(1));
    stop();
  });

  testWidgets('new votes reach the poll, equal answers stay silent', (
    tester,
  ) async {
    var total = 1;
    api.answer = (_) async => {
      'polls': [_poll(1, total: total)],
    };
    var changes = 0;
    polls.addListener(() => changes++);

    await polls.fetch(_chat, '11', 1);
    expect(polls.get(1)!.total, 1);
    expect(changes, 1);

    final stop = polls.watch(_chat, '11', 1);
    await tester.pump(const Duration(seconds: 25));
    expect(api.requests, hasLength(2));
    expect(changes, 1);

    total = 7;
    await tester.pump(const Duration(seconds: 25));
    expect(polls.get(1)!.total, 7);
    expect(changes, 2);

    stop();
  });

  testWidgets('an answer older than our vote does not undo it', (tester) async {
    final late = Completer<Object?>();
    api.answer = (opcode) async => opcode == Opcode.sendVote
        ? {'state': _poll(1, total: 5)['state']}
        : late.future;
    polls.putForTesting(Poll.fromServerMap(_poll(1, total: 4)));

    final stop = polls.watch(_chat, '11', 1);
    await tester.pump(const Duration(seconds: 25));
    expect(await polls.vote(_chat, '11', 1, [1]), isTrue);
    expect(polls.get(1)!.total, 5);

    late.complete({
      'polls': [_poll(1, total: 4)],
    });
    await tester.pump();
    expect(polls.get(1)!.total, 5);

    stop();
  });
}
