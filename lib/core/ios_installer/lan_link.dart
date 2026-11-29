import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import 'models.dart';
import 'signer_crypto.dart';

class IosSignerLink {
  IosSignerLink({
    required this.desktopName,
    required Future<void> Function(IosSignerLinkPeer peer) onPeer,
    required void Function() onPeersChanged,
  }) : _onPeer = onPeer,
       _onPeersChanged = onPeersChanged;

  static const int discoveryPort = 47655;
  static const int protocolVersion = 1;
  static const int _maxLine = 1024 * 1024;

  final String desktopName;
  final Future<void> Function(IosSignerLinkPeer peer) _onPeer;
  final void Function() _onPeersChanged;

  RawDatagramSocket? _udp;
  ServerSocket? _tcp;
  Timer? _beacon;
  final List<IosSignerLinkPeer> _peers = [];
  final List<Socket> _sockets = [];
  final Map<String, int> _failedHandshakes = {};
  final Map<String, DateTime> _blockedUntil = {};
  late String _pairingCode = newPairingCode();
  late SimpleKeyPair _keyPair;
  final List<int> _desktopPublicKey = [];

  String get pairingCode => _pairingCode;
  List<IosSignerLinkPeer> get peers => List.unmodifiable(_peers);
  bool get running => _tcp != null;
  int get port => _tcp?.port ?? 0;

  void regeneratePairingCode() {
    _pairingCode = newPairingCode();
  }

  Future<void> start({bool discovery = true}) async {
    if (_tcp != null) return;
    _keyPair = await newDesktopKeyPair();
    final publicKey = (await _keyPair.extract()).publicKey;
    _desktopPublicKey
      ..clear()
      ..addAll(publicKey.bytes);
    _tcp = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    _tcp!.listen(_onSocket, onError: (_) {});
    if (discovery) {
      try {
        _udp = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          discoveryPort,
          reuseAddress: true,
          reusePort: false,
        );
        _udp!
          ..broadcastEnabled = true
          ..listen(_onDatagram);
      } on SocketException {
        _udp = null;
      }
    }
    _beacon = Timer.periodic(const Duration(seconds: 2), (_) => _sendBeacon());
    _sendBeacon();
  }

  Future<void> stop() async {
    _beacon?.cancel();
    _beacon = null;
    _udp?.close();
    _udp = null;
    for (final socket in List<Socket>.of(_sockets)) {
      socket.destroy();
    }
    _sockets.clear();
    for (final peer in List<IosSignerLinkPeer>.of(_peers)) {
      await peer.close();
    }
    await _tcp?.close();
    _tcp = null;
    _onPeersChanged();
  }

  void _sendBeacon() {
    final udp = _udp;
    if (udp == null) return;
    final beacon = utf8.encode(
      jsonEncode({
        'service': 'komet-signer',
        'v': protocolVersion,
        'port': port,
        'name': desktopName,
        'code': false,
      }),
    );
    try {
      udp.send(beacon, InternetAddress('255.255.255.255'), discoveryPort);
    } on SocketException {
      return;
    }
  }

  void _onDatagram(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final datagram = _udp?.receive();
    if (datagram == null) return;
    try {
      final decoded = jsonDecode(utf8.decode(datagram.data));
      if (decoded is Map && decoded['probe'] == 'komet-signer') {
        _udp?.send(
          utf8.encode(
            jsonEncode({
              'service': 'komet-signer',
              'v': protocolVersion,
              'port': port,
              'name': desktopName,
              'code': false,
            }),
          ),
          datagram.address,
          datagram.port,
        );
      }
    } on FormatException {
      return;
    }
  }

  Future<void> _onSocket(Socket socket) async {
    socket.setOption(SocketOption.tcpNoDelay, true);
    final remote = socket.remoteAddress.address;
    final blocked = _blockedUntil[remote];
    if (blocked != null && blocked.isAfter(DateTime.now())) {
      socket.destroy();
      return;
    }
    _sockets.add(socket);
    final lines = socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    final first = await _firstLine(lines);
    if (first == null) {
      _sockets.remove(socket);
      socket.destroy();
      return;
    }
    late IosSignerLinkPeer peer;
    late Map<String, Object?> reply;
    try {
      (peer, reply) = await _handshake(socket, first);
    } on Object {
      final failures = (_failedHandshakes[remote] ?? 0) + 1;
      _failedHandshakes[remote] = failures;
      if (failures >= 5) {
        _blockedUntil[remote] = DateTime.now().add(const Duration(minutes: 5));
        _failedHandshakes[remote] = 0;
      }
      await _writeError(socket, 'PAIRING_FAILED');
      _sockets.remove(socket);
      socket.destroy();
      return;
    }
    _failedHandshakes.remove(remote);
    _blockedUntil.remove(remote);
    _peers.add(peer);
    _onPeersChanged();
    final subscription = lines.listen(
      peer._deliver,
      onError: (_) => peer.close(),
      onDone: peer.close,
      cancelOnError: true,
    );
    peer._onClosed = () async {
      await subscription.cancel();
      _peers.remove(peer);
      _sockets.remove(socket);
      socket.destroy();
      _onPeersChanged();
    };
    await _onPeer(peer);
    await peer.send(reply);
  }

  Future<(IosSignerLinkPeer, Map<String, Object?>)> _handshake(
    Socket socket,
    String line,
  ) async {
    final hello = decodeJsonObject(line);
    if (hello['type'] != 'sign.hello') {
      throw const IosInstallerException('BAD_PROTOCOL', 'sign.hello expected');
    }
    final publicKey = hello['pub'];
    final proof = hello['proof'];
    if (publicKey is! String || proof is! String) {
      throw const IosInstallerException('BAD_PROTOCOL', 'sign.hello fields');
    }
    final phoneKey = base64Decode(publicKey);
    final sentProof = base64Decode(proof);
    final expectedProof = await pairingProof(_pairingCode, phoneKey);
    if (!constantTimeEquals(sentProof, expectedProof)) {
      throw const IosInstallerException(
        'PAIRING_FAILED',
        'The pairing code does not match',
        kind: IosSignerErrorKind.userAction,
      );
    }
    final replyPublicKey = await pairingProof(_pairingCode, _desktopPublicKey);
    final keys = await PhoneLinkKeys.derive(
      desktopKeyPair: _keyPair,
      phonePublicKey: phoneKey,
    );
    final peer = IosSignerLinkPeer._(socket, keys);
    return (
      peer,
      <String, Object?>{
        'v': protocolVersion,
        'type': 'sign.hello',
        'id': hello['id'] ?? '',
        'ok': true,
        'pub': base64Encode(_desktopPublicKey),
        'proof': base64Encode(replyPublicKey),
        'desktopName': desktopName,
      },
    );
  }

  Future<String?> _firstLine(Stream<String> lines) async {
    try {
      return await lines
          .firstWhere((line) => line.isNotEmpty)
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      return null;
    } on StateError {
      return null;
    }
  }

  Future<void> _writeError(Socket socket, String code) async {
    try {
      socket.write(
        '${jsonEncode({'v': protocolVersion, 'type': 'sign.hello', 'ok': false, 'error': code})}\n',
      );
      await socket.flush();
    } on Object {
      return;
    }
  }

  static int get maxLineLength => _maxLine;
}

class IosSignerLinkPeer {
  IosSignerLinkPeer._(this._socket, this._keys)
    : remoteHost = _socket.remoteAddress.address {
    _socket.done.catchError((_) {});
  }

  final Socket _socket;
  final PhoneLinkKeys _keys;
  final String remoteHost;
  final StreamController<Map<String, Object?>> _messages =
      StreamController<Map<String, Object?>>.broadcast();
  Future<void> Function()? _onClosed;
  Future<void> Function()? relayCleanup;
  Future<void> Function()? onClosed;
  bool _closed = false;

  Stream<Map<String, Object?>> get messages => _messages.stream;
  bool get closed => _closed;

  Future<void> send(Map<String, Object?> message) async {
    if (_closed) return;
    final encoded = utf8.encode('${jsonEncode(message)}\n');
    try {
      _socket.add(encoded);
      await _socket.flush();
    } on SocketException {
      await close();
    }
  }

  Future<void> sendSealed(Map<String, Object?> message) async {
    final box = await _keys.sealToPhone(message);
    await send({
      'v': IosSignerLink.protocolVersion,
      'type': 'sign.keep',
      'id': message['id'] ?? '',
      'box': box,
    });
  }

  Future<Map<String, Object?>> openSealed(String box) =>
      _keys.openFromPhone(box);

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await onClosed?.call();
    await _messages.close();
    await _onClosed?.call();
  }

  void _deliver(String line) {
    if (line.isEmpty) return;
    if (line.length > IosSignerLink.maxLineLength) {
      _messages.add({
        'type': 'sign.ev',
        'event': {
          'ev': 'error',
          'kind': 'protocol',
          'message': 'The message is too large',
        },
      });
      unawaited(close());
      return;
    }
    try {
      _messages.add(decodeJsonObject(line));
    } on FormatException {
      _messages.add({
        'type': 'sign.ev',
        'event': {
          'ev': 'error',
          'kind': 'protocol',
          'message': 'Malformed JSON',
        },
      });
    }
  }
}
