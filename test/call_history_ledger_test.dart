import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/calls.dart';

Map<String, Object> _item(int historyId, int time) => {
  'historyId': historyId,
  'callId': 'call-$historyId',
  'callType': 'AUDIO',
  'time': time,
};

void main() {
  late DateTime now;
  CallHistoryLedger ledger() => CallHistoryLedger(clock: () => now)..reset(7);

  bool sync(CallHistoryLedger target, Map<String, Object> payload) =>
      target.apply(
        payload,
        requested: target.requestMarker,
        revision: target.revision,
      );

  setUp(() => now = DateTime(2026, 1, 1, 12));

  test('полный ответ заменяет журнал и запоминает отметку', () {
    final history = ledger();
    expect(history.requestMarker, 0);
    sync(history, {
      'callHistoryItems': [_item(1, 100), _item(2, 300)],
      'callHistorySync': 1000,
    });
    expect(history.marker, 1000);
    expect(history.requestMarker, 1000);
    expect(history.items.map((i) => i['historyId']), [2, 1]);

    sync(history, {
      'callHistoryItems': [_item(3, 200)],
      'callHistorySync': 2000,
      'reset': true,
    });
    expect(history.items.map((i) => i['historyId']), [3]);
  });

  test('изменения досливаются по historyId', () {
    final history = ledger();
    sync(history, {
      'callHistoryItems': [_item(1, 100), _item(2, 300)],
      'callHistorySync': 1000,
    });
    sync(history, {
      'callHistoryItems': [_item(4, 500), _item(2, 300)],
      'callHistorySync': 1500,
    });
    expect(history.marker, 1500);
    expect(history.items.map((i) => i['historyId']), [4, 2, 1]);
  });

  test('после удаления следующий запрос снова полный', () {
    final history = ledger();
    sync(history, {
      'callHistoryItems': [_item(1, 100), _item(2, 300)],
      'callHistorySync': 1000,
    });
    history.remove([2]);
    expect(history.items.map((i) => i['historyId']), [1]);
    expect(history.requestMarker, 0);
  });

  test('ответ, ушедший до удаления, не возвращает удалённое', () {
    final history = ledger();
    sync(history, {
      'callHistoryItems': [_item(1, 100), _item(2, 300)],
      'callHistorySync': 1000,
    });
    final requested = history.requestMarker;
    final revision = history.revision;
    history.remove([2]);

    final applied = history.apply(
      {
        'callHistoryItems': [_item(2, 300)],
        'callHistorySync': 1200,
      },
      requested: requested,
      revision: revision,
    );
    expect(applied, isFalse);
    expect(history.items.map((i) => i['historyId']), [1]);
    expect(history.marker, 1000);
  });

  test('раз в интервал журнал перезапрашивается целиком', () {
    final history = ledger();
    sync(history, {
      'callHistoryItems': [_item(1, 100), _item(2, 300)],
      'callHistorySync': 1000,
    });
    now = now.add(CallHistoryLedger.fullSyncInterval);
    expect(history.requestMarker, 0);
    sync(history, {
      'callHistoryItems': [_item(1, 100)],
      'callHistorySync': 3000,
    });
    expect(history.items.map((i) => i['historyId']), [1]);
  });

  test('смена аккаунта всё сбрасывает', () {
    final history = ledger();
    sync(history, {
      'callHistoryItems': [_item(1, 100)],
      'callHistorySync': 1000,
    });
    history.reset(8);
    expect(history.accountId, 8);
    expect(history.marker, 0);
    expect(history.requestMarker, 0);
    expect(history.items, isEmpty);
  });

  test('старая отметка не откатывает новую', () {
    final history = ledger();
    sync(history, {'callHistorySync': 2000});
    sync(history, {'callHistorySync': 1000});
    expect(history.marker, 2000);
  });
}
