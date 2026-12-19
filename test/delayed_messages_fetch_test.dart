import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/protocol/opcode_map.dart';
import 'package:komet/core/protocol/packet.dart';

class _HistoryApi extends Api {
  _HistoryApi(this.stored);

  final List<Map<String, Object>> stored;
  final requests = <Map<dynamic, dynamic>>[];

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    expect(opcode, Opcode.chatHistory);
    requests.add(payload);
    final from = payload['from'] as int;
    final backward = payload['backward'] as int;
    final before = stored.where((m) => (m['time']! as int) < from).toList();
    return Packet(
      cmd: CmdType.ok,
      payload: {
        'messages': before.reversed.take(backward).toList().reversed.toList(),
      },
    );
  }
}

Map<String, Object> _delayed(int id, {required int time, required int fire}) =>
    {
      'id': id,
      'sender': 11,
      'time': time,
      'type': 'USER',
      'text': 'synthetic scheduled $id',
      'delayedAttributes': {'notifySender': true, 'timeToFire': fire},
    };

void main() {
  test('scheduled messages are found and ordered by their send time', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final api = _HistoryApi([
      _delayed(1, time: now - 5000, fire: now + 86400000 * 12),
      _delayed(2, time: now - 1000, fire: now + 3600000),
    ]);
    addTearDown(api.dispose);

    final messages = await MessagesModule(api).fetchDelayedMessages(1, 22);

    expect(api.requests.single['itemType'], 'DELAYED');
    expect(api.requests.single['from'], greaterThan(now + 86400000 * 12));
    expect(messages.map((m) => m.id), ['2', '1']);
    expect(messages.every((m) => m.isDelayed), isTrue);
  });
}
