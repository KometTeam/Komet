import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../core/config/app_language.dart';
import '../core/config/proxy_config.dart';
import '../core/protocol/packet.dart';
import '../core/utils/logger.dart';
import '../core/webpush/max_web_protocol.dart';
import '../core/webpush/max_web_socket.dart' show MaxWebDevice, MaxWebException;

class WebHandshakeInfo {
  final String? deviceName;
  final int? callsSeed;
  final Map<String, dynamic> payload;

  const WebHandshakeInfo({this.deviceName, this.callsSeed, required this.payload});
}

class WebTransport {
  static const String endpoint = 'wss://api.oneme.ru/websocket';
  static const String origin = 'https://web.max.ru';
  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration handshakeTimeout = Duration(seconds: 20);
  static const Duration requestTimeout = Duration(seconds: 30);

  static const int _opcodePing = 1;
  static const int _opcodeSessionInit = 6;
  static const int _maxSeq = 0x7FFF;

  final MaxWebDevice device;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  final Map<int, Completer<MaxWebFrame>> _pending = <int, Completer<MaxWebFrame>>{};
  int _seq = 0;
  bool _closed = false;

  final StreamController<(int, Map<String, dynamic>)> _pushes =
      StreamController<(int, Map<String, dynamic>)>.broadcast();
  final Completer<void> _closedSignal = Completer<void>();

  WebTransport({required this.device});

  Stream<(int, Map<String, dynamic>)> get pushes => _pushes.stream;
  Future<void> get onClosed => _closedSignal.future;
  bool get isClosed => _closed;

  Future<WebHandshakeInfo> connect() async {
    final pending = _openSocket();
    final WebSocket socket;
    try {
      socket = await pending.timeout(connectTimeout);
    } on TimeoutException {
      unawaited(pending.then((late) => late.close(), onError: (_) {}));
      throw const MaxWebException('web-сокет: сервер не ответил');
    }
    if (_closed) {
      unawaited(socket.close());
      throw const MaxWebException('web-сессия закрыта');
    }
    _socket = socket;
    _subscription = socket.listen(
      _onFrame,
      onError: (Object error) => _drop(MaxWebException('web-сокет: $error')),
      onDone: () => _drop(const MaxWebException('web-соединение закрыто')),
      cancelOnError: true,
    );

    final userAgent = device.toHandshakeUserAgent();
    final serverLanguage = AppLanguage.serverLanguageCode;
    if (serverLanguage != null && serverLanguage.isNotEmpty) {
      userAgent['locale'] = serverLanguage;
    }
    final frame = await _request(_opcodeSessionInit, <String, Object?>{
      'userAgent': userAgent,
      'deviceId': device.deviceId,
    }, timeout: handshakeTimeout);

    final payload = _normalizeMap(frame.payload);
    final seed = payload['callsSeed'] ?? payload['calls_seed'];
    return WebHandshakeInfo(
      deviceName: device.deviceName,
      callsSeed: seed is int ? seed : null,
      payload: payload,
    );
  }

  Future<WebSocket> _openSocket() async {
    final headers = <String, Object>{
      'Origin': origin,
      'User-Agent': device.userAgent,
    };
    final proxy = await ProxyConfig.load();
    if (!proxy.isEnabled) {
      return WebSocket.connect(endpoint, headers: headers);
    }
    if (proxy.type == ProxyType.httpConnect) {
      final client = HttpClient()
        ..findProxy = (_) => 'PROXY ${proxy.host}:${proxy.port}';
      if (proxy.hasCredentials) {
        client.addProxyCredentials(
          proxy.host,
          proxy.port,
          '',
          HttpClientBasicCredentials(proxy.username!, proxy.password!),
        );
      }
      return WebSocket.connect(endpoint, headers: headers, customClient: client);
    }
    throw const MaxWebException(
      'web-вход через SOCKS5-прокси пока не поддержан',
    );
  }

  Future<Packet> request(int opcode, Map<dynamic, dynamic> payload) async {
    final frame = await _request(opcode, payload);
    return Packet(
      cmd: frame.cmd,
      seq: frame.seq,
      opcode: frame.opcode,
      payload: _normalize(frame.payload),
    );
  }

  String? errorKeyOf(Packet packet) {
    final p = packet.payload;
    if (p is Map) {
      final code = p['error'];
      if (code is String && code.isNotEmpty) return code;
    }
    return null;
  }

  int _nextSeq() {
    for (var i = 0; i < _maxSeq; i++) {
      _seq = _seq >= _maxSeq ? 1 : _seq + 1;
      if (!_pending.containsKey(_seq)) return _seq;
    }
    throw const MaxWebException('web-сессия: исчерпан диапазон seq');
  }

  Future<MaxWebFrame> _request(int opcode, Object? payload, {Duration? timeout}) {
    final socket = _socket;
    if (socket == null || _closed) {
      return Future<MaxWebFrame>.error(
        const MaxWebException('web-сессия не подключена'),
      );
    }
    final seq = _nextSeq();
    final completer = Completer<MaxWebFrame>();
    _pending[seq] = completer;
    try {
      socket.add(
        MaxWebFraming.encode(
          cmd: MaxWebCmd.request,
          seq: seq,
          opcode: opcode,
          payload: payload,
        ),
      );
    } catch (e) {
      _pending.remove(seq);
      return Future<MaxWebFrame>.error(MaxWebException('web-отправка: $e'));
    }
    return completer.future.timeout(
      timeout ?? requestTimeout,
      onTimeout: () {
        _pending.remove(seq);
        throw MaxWebException('опкод $opcode: сервер не ответил');
      },
    );
  }

  void _onFrame(dynamic raw) {
    if (raw is! List<int>) return;
    final MaxWebFrame frame;
    try {
      frame = MaxWebFraming.decode(Uint8List.fromList(raw));
    } catch (e) {
      logger.w('web-транспорт: не разобрал кадр ($e)');
      return;
    }

    if (frame.cmd == MaxWebCmd.request) {
      if (frame.opcode == _opcodePing) {
        _socket?.add(
          MaxWebFraming.encode(
            cmd: MaxWebCmd.ok,
            seq: frame.seq,
            opcode: _opcodePing,
          ),
        );
        return;
      }
      if (!_pushes.isClosed) {
        _pushes.add((frame.opcode, _normalizeMap(frame.payload)));
      }
      return;
    }

    final completer = _pending.remove(frame.seq);
    if (completer == null || completer.isCompleted) return;
    completer.complete(frame);
  }

  void _drop(MaxWebException error) {
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
    if (!_closedSignal.isCompleted) _closedSignal.complete();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _drop(const MaxWebException('web-сессия закрыта'));
    await _subscription?.cancel();
    _subscription = null;
    final socket = _socket;
    _socket = null;
    try {
      await socket?.close();
    } catch (_) {}
    if (!_pushes.isClosed) await _pushes.close();
  }

  static Map<String, dynamic> _normalizeMap(Object? value) {
    final v = _normalize(value);
    return v is Map<String, dynamic> ? v : <String, dynamic>{};
  }

  static dynamic _normalize(Object? value) {
    if (value is Map) {
      final out = <String, dynamic>{};
      value.forEach((k, v) => out[k.toString()] = _normalize(v));
      return out;
    }
    if (value is List) {
      return value.map(_normalize).toList();
    }
    return value;
  }
}
