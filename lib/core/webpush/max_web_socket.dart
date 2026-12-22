import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../config/proxy_config.dart';
import '../utils/logger.dart';
import 'max_web_protocol.dart';

// #***! ошибка веб сессии с кодом
class MaxWebException implements Exception {
  final String message;
  final String? code;

  const MaxWebException(this.message, {this.code});

  @override
  String toString() => code == null ? message : '$code: $message';
}

Future<WebSocket> openMaxWebSocket({
  required String endpoint,
  required Map<String, Object> headers,
}) async {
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

// #***! данные браузера которым представляемся
class MaxWebDevice {
  final String deviceId;
  final String appVersion;
  final String osVersion;
  final String deviceName;
  final String screen;
  final String timezone;
  final String locale;
  final String userAgent;

  const MaxWebDevice({
    required this.deviceId,
    this.appVersion = '26.8.8',
    this.osVersion = 'iOS',
    this.deviceName = 'Safari',
    required this.screen,
    this.timezone = 'Europe/Moscow',
    this.locale = 'ru',
    required this.userAgent,
  });

  Map<String, Object?> toJson() => <String, Object?>{
    'deviceId': deviceId,
    'appVersion': appVersion,
    'osVersion': osVersion,
    'deviceName': deviceName,
    'screen': screen,
    'timezone': timezone,
    'locale': locale,
    'userAgent': userAgent,
  };

  factory MaxWebDevice.fromJson(Map<Object?, Object?> json) => MaxWebDevice(
    deviceId: json['deviceId'] as String? ?? '',
    appVersion: json['appVersion'] as String? ?? '26.8.8',
    osVersion: json['osVersion'] as String? ?? 'iOS',
    deviceName: json['deviceName'] as String? ?? 'Safari',
    screen: json['screen'] as String? ?? '',
    timezone: json['timezone'] as String? ?? 'Europe/Moscow',
    locale: json['locale'] as String? ?? 'ru',
    userAgent: json['userAgent'] as String? ?? '',
  );

  // #***! тот же юзерагент что и в веб версии
  Map<String, Object?> toHandshakeUserAgent() => <String, Object?>{
    'deviceType': 'WEB',
    'pushDeviceType': 'WEBPUSH',
    'locale': locale,
    'deviceLocale': locale,
    'osVersion': osVersion,
    'deviceName': deviceName,
    'headerUserAgent': userAgent,
    'isPwa': true,
    'appVersion': appVersion,
    'screen': screen,
    'timezone': timezone,
  };
}

// #***! отдельный вебсокет к веб API, нужен для привязки вебпушей
class MaxWebSocketSession {
  // #***! адрес и Origin как у настоящей веб версии, иначе сервер откажет
  static const String endpoint = 'wss://api.oneme.ru/websocket';
  static const String origin = 'https://web.max.ru';
  static const Duration requestTimeout = Duration(seconds: 30);
  static const Duration connectTimeout = Duration(seconds: 15);

  static const int _opcodePing = 1;
  static const int _opcodeSessionInit = 6;

  final MaxWebDevice device;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  // #***! ответы по seq как в основном протоколе
  final Map<int, Completer<Object?>> _pending = <int, Completer<Object?>>{};
  int _seq = 0;
  bool _closed = false;

  MaxWebSocketSession({required this.device});

  // #***! подключение и хэндшейк
  Future<Object?> connect() async {
    final pending = openMaxWebSocket(
      endpoint: endpoint,
      headers: <String, Object>{
        'Origin': origin,
        'User-Agent': device.userAgent,
      },
    );
    final WebSocket socket;
    try {
      socket = await pending.timeout(connectTimeout);
    } on TimeoutException {
      unawaited(pending.then((late) => late.close(), onError: (_) {}));
      throw const MaxWebException('сокет: сервер не ответил');
    }
    if (_closed) {
      unawaited(socket.close());
      throw const MaxWebException('сессия закрыта');
    }
    _socket = socket;
    _subscription = socket.listen(
      _onFrame,
      onError: (Object error) => _failAll(MaxWebException('сокет: $error')),
      onDone: () => _failAll(const MaxWebException('соединение закрыто сервером')),
      cancelOnError: true,
    );

    return request(_opcodeSessionInit, <String, Object?>{
      'userAgent': device.toHandshakeUserAgent(),
      'deviceId': device.deviceId,
    });
  }

  // #***! запрос с ожиданием ответа
  Future<Object?> request(int opcode, Object? payload) {
    final socket = _socket;
    if (socket == null || _closed) {
      return Future<Object?>.error(
        const MaxWebException('сессия не подключена'),
      );
    }

    _seq += 1;
    final seq = _seq;
    final completer = Completer<Object?>();
    _pending[seq] = completer;

    socket.add(
      MaxWebFraming.encode(
        cmd: MaxWebCmd.request,
        seq: seq,
        opcode: opcode,
        payload: payload,
      ),
    );

    return completer.future.timeout(
      requestTimeout,
      onTimeout: () {
        _pending.remove(seq);
        throw MaxWebException('опкод $opcode: сервер не ответил');
      },
    );
  }

  // #***! разбор кадра и раздача ожидающим
  void _onFrame(dynamic raw) {
    if (raw is! List<int>) return;

    final MaxWebFrame frame;
    try {
      frame = MaxWebFraming.decode(Uint8List.fromList(raw));
    } catch (e) {
      logger.w('WebPush: не разобрал кадр ($e)');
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
      }
      return;
    }

    final completer = _pending.remove(frame.seq);
    if (completer == null || completer.isCompleted) return;

    if (frame.isError) {
      completer.completeError(_errorFrom(frame));
      return;
    }
    completer.complete(frame.payload);
  }

  MaxWebException _errorFrom(MaxWebFrame frame) {
    final payload = frame.payload;
    if (payload is Map) {
      final message = payload['localizedMessage'] ?? payload['message'];
      final code = payload['error'];
      if (message is String && message.isNotEmpty) {
        return MaxWebException(message, code: code is String ? code : null);
      }
      if (code is String && code.isNotEmpty) {
        return MaxWebException(code, code: code);
      }
    }
    return MaxWebException('опкод ${frame.opcode}: ошибка сервера (cmd=${frame.cmd})');
  }

  // #***! при обрыве рубим все ожидающие
  void _failAll(MaxWebException error) {
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _failAll(const MaxWebException('сессия закрыта'));
    await _subscription?.cancel();
    _subscription = null;
    final socket = _socket;
    _socket = null;
    try {
      await socket?.close();
    } catch (_) {}
  }
}
