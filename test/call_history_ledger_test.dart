import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/calls.dart';

Map<String, Object> _item(int historyId, int time) => {
  'historyId': historyId,
  'callId': 'call-$historyId',
  'callType': 'AUDIO',
  'time': time,
};

void main() {
  test('полный ответ заменяет журнал и запоминает отметку', () {
    final ledger = CallHistoryLedger()..reset(7);
    ledger.apply({
      'callHistoryItems': [_item(1, 100), _item(2, 300)],
      'callHistorySync': 1000,
      'reset': true,
    });
    expect(ledger.marker, 1000);
    expect(ledger.items.map((i) => i['historyId']), [2, 1]);

    ledger.apply({
      'callHistoryItems': [_item(3, 200)],
      'callHistorySync': 2000,
      'reset': true,
    });
    expect(ledger.items.map((i) => i['historyId']), [3]);
  });

  test('изменения досливаются по historyId', () {
    final ledger = CallHistoryLedger()..reset(7);
    ledger.apply({
      'callHistoryItems': [_item(1, 100), _item(2, 300)],
      'callHistorySync': 1000,
      'reset': true,
    });
    ledger.apply({
      'callHistoryItems': [_item(4, 500), _item(2, 300)],
      'callHistorySync': 1500,
    });
    expect(ledger.marker, 1500);
    expect(ledger.items.map((i) => i['historyId']), [4, 2, 1]);
  });

  test('удалённые записи пропадают, смена аккаунта всё сбрасывает', () {
    final ledger = CallHistoryLedger()..reset(7);
    ledger.apply({
      'callHistoryItems': [_item(1, 100), _item(2, 300)],
      'callHistorySync': 1000,
      'reset': true,
    });
    ledger.remove([2]);
    expect(ledger.items.map((i) => i['historyId']), [1]);

    ledger.reset(8);
    expect(ledger.accountId, 8);
    expect(ledger.marker, 0);
    expect(ledger.items, isEmpty);
  });

  test('старая отметка не откатывает новую', () {
    final ledger = CallHistoryLedger()..reset(7);
    ledger.apply({'callHistorySync': 2000});
    ledger.apply({'callHistorySync': 1000});
    expect(ledger.marker, 2000);
  });
}
