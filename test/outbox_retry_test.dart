import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/backend/modules/outbox.dart';

void main() {
  test('retries back off and settle at the longest delay', () {
    expect(OutboxService.retryDelay(0), const Duration(seconds: 3));
    expect(OutboxService.retryDelay(1), const Duration(seconds: 10));
    expect(OutboxService.retryDelay(2), const Duration(seconds: 30));
    expect(OutboxService.retryDelay(3), const Duration(minutes: 1));
    expect(OutboxService.retryDelay(40), const Duration(minutes: 1));
  });

  test('client ids are negative and never repeat', () {
    final ids = [for (var i = 0; i < 50; i++) MessagesModule.newClientId()];
    expect(ids.every((id) => id < 0), isTrue);
    expect(ids.toSet(), hasLength(ids.length));
  });

  test('a stored message reads back its client id', () {
    const message = CachedMessage(
      id: 'temp_1',
      accountId: 101,
      chatId: 303,
      senderId: 101,
      text: 'Synthetic',
      time: 1,
      payload: {'cid': -1700000000000},
    );
    expect(message.clientId, -1700000000000);
    expect(message.copyWith(status: 'pending').clientId, -1700000000000);
  });
}
