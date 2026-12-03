import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/cache/message_session_cache.dart';

CachedMessage _message(int index) => CachedMessage(
  id: 'm$index',
  accountId: 1,
  chatId: 2,
  senderId: 3,
  time: 1000 + index,
  status: 'sent',
);

void main() {
  setUp(MessageSessionCache.clearAll);

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    MessageSessionCache.clearAll();
  });

  test('native Windows keeps only the newest chat-session window', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    MessageSessionCache.save(
      1,
      2,
      [for (var i = 0; i < 500; i++) _message(i)],
      reachedStart: true,
    );

    final cached = MessageSessionCache.get(1, 2)!;
    expect(cached.messages, hasLength(150));
    expect(cached.messages.first.id, 'm350');
    expect(cached.messages.last.id, 'm499');
    expect(cached.reachedStart, isFalse);
  });

  test('non-Windows session cache remains unchanged', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    MessageSessionCache.save(
      1,
      2,
      [for (var i = 0; i < 500; i++) _message(i)],
      reachedStart: true,
    );

    final cached = MessageSessionCache.get(1, 2)!;
    expect(cached.messages, hasLength(500));
    expect(cached.messages.first.id, 'm0');
    expect(cached.reachedStart, isTrue);
  });
}
