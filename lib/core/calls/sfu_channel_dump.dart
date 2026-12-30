import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../config/launch_flags.dart';
import '../utils/logger.dart';
import 'sfu_data_channel.dart' show MsgpackReader;

typedef DataChannelHandler = void Function(RTCDataChannelMessage message);

// #***! под --calldebug пишем в лог всё, что сервер шлёт по data channel звонка;
// одинаковые подряд уведомления одного типа не повторяем, а считаем
class SfuChannelDump {
  SfuChannelDump._(this._label, {required bool screen}) : _screen = screen;

  static const int _hexLimit = 512;
  static const int _payloadHeadBytes = 24;
  static const int _screenHeaderLength = 11;
  static const int _screenVersion = 1;
  static const List<String> _screenFlagNames = ['first', 'last', 'key', 'end'];

  final String _label;
  final bool _screen;
  final Map<int, Uint8List> _lastByType = {};
  final Map<int, int> _repeatsByType = {};

  static DataChannelHandler? tap(
    String label,
    DataChannelHandler? handler, {
    bool screen = false,
  }) {
    if (!LaunchFlags.callDebug) return handler;
    final dump = SfuChannelDump._(label, screen: screen);
    return (message) {
      dump._record(message);
      handler?.call(message);
    };
  }

  static void attach(RTCDataChannel channel) {
    final handler = tap(channel.label ?? '?', null);
    if (handler != null) channel.onMessage = handler;
  }

  void _record(RTCDataChannelMessage message) {
    if (!message.isBinary) {
      logger.t('[call][dc] $_label << text ${message.text}');
      return;
    }
    final bytes = message.binary;
    if (_screen) {
      logger.t('[call][dc] $_label << ${describeScreenPacket(bytes)}');
      return;
    }
    final type = bytes.isEmpty ? -1 : bytes[0];
    if (listEquals(_lastByType[type], bytes)) {
      _repeatsByType[type] = (_repeatsByType[type] ?? 0) + 1;
      return;
    }
    _lastByType[type] = Uint8List.fromList(bytes);
    final repeats = _repeatsByType.remove(type);
    final note = repeats == null ? '' : ' (прошлое повторилось ещё ×$repeats)';
    logger.t('[call][dc] $_label << ${describeBinary(bytes)}$note');
  }

  @visibleForTesting
  static String describeBinary(Uint8List bytes) {
    final out = StringBuffer('len=${bytes.length}');
    final typed = bytes.isEmpty
        ? null
        : _decodeWhole(Uint8List.sublistView(bytes, 1));
    if (typed != null) {
      out.write(' type=${bytes[0]} ${_show(typed.value)}');
    } else {
      final whole = _decodeWhole(bytes);
      if (whole != null) out.write(' msgpack ${_show(whole.value)}');
    }
    out.write(' hex=${_hex(bytes, _hexLimit)}');
    return out.toString();
  }

  @visibleForTesting
  static String describeScreenPacket(Uint8List bytes) {
    if (bytes.length < _screenHeaderLength || bytes[0] != _screenVersion) {
      return 'unknown len=${bytes.length} hex=${_hex(bytes, _hexLimit)}';
    }
    final header = ByteData.sublistView(bytes, 0, _screenHeaderLength);
    final codec = bytes[7];
    final flags = bytes[10];
    final payload = Uint8List.sublistView(bytes, _screenHeaderLength);
    final out = StringBuffer(
      'v${bytes[0]} seq=${header.getUint16(1)} ts=${header.getUint32(3)} '
      'codec=${_codecName(codec)} src=${header.getUint16(8)} '
      'flags=${_flagNames(flags)} payload=${payload.length} B',
    );
    final size = flags & 1 != 0 && codec == 0
        ? _vp8KeyFrameSize(payload)
        : null;
    if (size != null) out.write(' vp8 key ${size.$1}x${size.$2}');
    if (payload.isNotEmpty) {
      out.write(' head=${_hex(payload, _payloadHeadBytes)}');
    }
    return out.toString();
  }

  static String _codecName(int codec) => switch (codec) {
    0 => 'vp8',
    1 => 'vp9',
    _ => '?$codec',
  };

  static String _flagNames(int flags) {
    final names = [
      for (var i = 0; i < _screenFlagNames.length; i++)
        if (flags & (1 << i) != 0) _screenFlagNames[i],
    ];
    final unknown = flags & ~((1 << _screenFlagNames.length) - 1);
    if (unknown != 0) names.add('0x${unknown.toRadixString(16)}');
    return names.isEmpty ? '-' : names.join('|');
  }

  static (int, int)? _vp8KeyFrameSize(Uint8List payload) {
    if (payload.length < 10 || payload[0] & 1 != 0) return null;
    if (payload[3] != 0x9d || payload[4] != 0x01 || payload[5] != 0x2a) {
      return null;
    }
    final data = ByteData.sublistView(payload);
    return (
      data.getUint16(6, Endian.little) & 0x3fff,
      data.getUint16(8, Endian.little) & 0x3fff,
    );
  }

  static ({Object? value})? _decodeWhole(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    final reader = MsgpackReader(bytes);
    try {
      final value = reader.readValue();
      return reader.exhausted ? (value: value) : null;
    } on Object {
      return null;
    }
  }

  static String _show(Object? value) => switch (value) {
    final Uint8List bytes => 'bin[${bytes.length}](${_hex(bytes, 64)})',
    final Map<Object?, Object?> map =>
      '{${map.entries.map((e) => '${_show(e.key)}: ${_show(e.value)}').join(', ')}}',
    final List<Object?> list => '[${list.map(_show).join(', ')}]',
    final String text => '"$text"',
    _ => '$value',
  };

  static String _hex(Uint8List bytes, int limit) {
    final shown = bytes.length > limit
        ? Uint8List.sublistView(bytes, 0, limit)
        : bytes;
    final hex = shown.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');
    return bytes.length > limit ? '$hex … +${bytes.length - limit} B' : hex;
  }
}
