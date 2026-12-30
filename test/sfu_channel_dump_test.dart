import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:komet/core/calls/sfu_channel_dump.dart';
import 'package:komet/core/config/launch_flags.dart';

Uint8List _bytes(List<int> values) => Uint8List.fromList(values);

void main() {
  tearDown(LaunchFlags.reset);

  test('бинарное уведомление разбирается как тип плюс msgpack', () {
    expect(
      SfuChannelDump.describeBinary(_bytes([2, 0x92, 1, 2])),
      'len=4 type=2 [1, 2] hex=02 92 01 02',
    );
    expect(
      SfuChannelDump.describeBinary(_bytes([1, 0x81, 0xa1, 0x61, 5])),
      'len=5 type=1 {"a": 5} hex=01 81 a1 61 05',
    );
  });

  test('неразборное сообщение остаётся сырыми байтами', () {
    expect(SfuChannelDump.describeBinary(_bytes([9, 0xc1])), 'len=2 hex=09 c1');
  });

  test('пакет трансляции показывает заголовок и размер ключевого кадра', () {
    final packet = _bytes([
      1, 0, 7, 0, 0, 3, 0xe8, 0, 0, 3, 0x17, //
      0x50, 0x2a, 0x00, 0x9d, 0x01, 0x2a, 0x80, 0x02, 0x68, 0x01,
    ]);
    expect(
      SfuChannelDump.describeScreenPacket(packet),
      'v1 seq=7 ts=1000 codec=vp8 src=3 flags=first|last|key|0x10 '
      'payload=10 B vp8 key 640x360 '
      'head=50 2a 00 9d 01 2a 80 02 68 01',
    );
  });

  test('пакет трансляции неизвестной версии показан целиком', () {
    expect(
      SfuChannelDump.describeScreenPacket(_bytes([2, 0xab])),
      'unknown len=2 hex=02 ab',
    );
  });

  test('без --calldebug обработчик канала не оборачивается', () {
    LaunchFlags.callDebug = false;
    void handler(RTCDataChannelMessage _) {}
    expect(SfuChannelDump.tap('producerNotification', handler), handler);
    expect(SfuChannelDump.tap('producerCommand', null), isNull);
  });

  test('с --calldebug сообщения доходят до обработчика', () {
    LaunchFlags.callDebug = true;
    final seen = <int>[];
    final tapped = SfuChannelDump.tap(
      'producerNotification',
      (message) => seen.add(message.binary.length),
    )!;
    final message = RTCDataChannelMessage.fromBinary(_bytes([2, 0x90]));
    tapped(message);
    tapped(message);
    expect(seen, [2, 2]);
  });
}
