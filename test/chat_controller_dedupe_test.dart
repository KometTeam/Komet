import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/frontend/screens/chats/chat/chat_controller.dart';

CachedMessage _msg(String id, {int? cid, int time = 1000}) => CachedMessage(
  id: id,
  accountId: 10,
  chatId: 404,
  senderId: 10,
  text: 'Synthetic $id',
  time: time,
  payload: cid == null ? null : {'cid': cid},
);

void main() {
  test('addMessage ignores duplicate ids and keeps index map consistent', () {
    final controller = ChatController()
      ..chatId = 404
      ..myId = 10;

    controller.addMessage(_msg('100', time: 1));
    controller.addMessage(_msg('100', time: 2));
    controller.addMessage(_msg('101', time: 3));

    expect(controller.messages.map((m) => m.id).toList(), ['100', '101']);
    expect(controller.indexOfId('100'), 0);
    expect(controller.indexOfId('101'), 1);
    controller.dispose();
  });

  test('indexOfTempByClientId matches only temp messages with same cid', () {
    final controller = ChatController()
      ..chatId = 404
      ..myId = 10;

    controller.addMessage(_msg('500', cid: -42));
    controller.addMessage(_msg('temp_1', cid: -42));
    controller.addMessage(_msg('temp_2', cid: -43));

    expect(controller.indexOfTempByClientId(-42), 1);
    expect(controller.indexOfTempByClientId(-43), 2);
    expect(controller.indexOfTempByClientId(-99), -1);
    controller.dispose();
  });

  test('setMessageAt deduplicates when real id already sits after temp', () {
    final controller = ChatController()
      ..chatId = 404
      ..myId = 10;

    controller.addMessage(_msg('100', time: 1));
    controller.addMessage(_msg('temp_1', cid: -55, time: 2));
    controller.addMessage(_msg('200', cid: -55, time: 3));

    controller.setMessageAt(1, _msg('200', cid: -55, time: 3));

    expect(controller.messages.map((m) => m.id).toList(), ['100', '200']);
    expect(controller.indexOfId('100'), 0);
    expect(controller.indexOfId('200'), 1);
    expect(controller.indexOfId('temp_1'), -1);
    controller.dispose();
  });

  test('setMessageAt deduplicates when real id already sits before temp', () {
    final controller = ChatController()
      ..chatId = 404
      ..myId = 10;

    controller.addMessage(_msg('200', cid: -55, time: 1));
    controller.addMessage(_msg('100', time: 2));
    controller.addMessage(_msg('temp_1', cid: -55, time: 3));

    controller.setMessageAt(2, _msg('200', cid: -55, time: 1));

    expect(controller.messages.map((m) => m.id).toList(), ['100', '200']);
    expect(controller.indexOfId('100'), 0);
    expect(controller.indexOfId('200'), 1);
    expect(controller.indexOfId('temp_1'), -1);
    controller.dispose();
  });
}
