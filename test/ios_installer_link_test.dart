import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/ios_installer/lan_link.dart';
import 'package:komet/core/ios_installer/signer_crypto.dart';

void main() {
  test('pairs a phone and exchanges sealed state', () async {
    final peerReady = Completer<IosSignerLinkPeer>();
    final received = <Map<String, Object?>>[];
    final link = IosSignerLink(
      desktopName: 'Synthetic Desktop',
      onPeer: (peer) async {
        peerReady.complete(peer);
        peer.messages.listen(received.add);
      },
      onPeersChanged: () {},
    );
    await link.start(discovery: false);
    addTearDown(link.stop);

    final phoneKeys = await X25519().newKeyPair();
    final phonePublic = (await phoneKeys.extract()).publicKey;
    final proof = await pairingProof(link.pairingCode, phonePublic.bytes);

    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      link.port,
    );
    addTearDown(socket.destroy);
    final lines = StreamIterator(
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter()),
    );

    socket.write(
      '${jsonEncode({
        'v': 1,
        'type': 'sign.hello',
        'id': 'test-1',
        'pub': base64Encode(phonePublic.bytes),
        'proof': base64Encode(proof),
        'device': {'name': 'Synthetic iPhone', 'model': 'iPhone', 'ios': '17'},
      })}\n',
    );
    await socket.flush();

    expect(await lines.moveNext(), isTrue);
    final hello = jsonDecode(lines.current) as Map<String, Object?>;
    expect(hello['ok'], isTrue);
    final desktopPublic = base64Decode(hello['pub']! as String);
    final replyProof = base64Decode(hello['proof']! as String);
    final expected = await pairingProof(link.pairingCode, desktopPublic);
    expect(constantTimeEquals(replyProof, expected), isTrue);

    final peer = await peerReady.future;
    final shared = await X25519().sharedSecretKey(
      keyPair: phoneKeys,
      remotePublicKey: SimplePublicKey(desktopPublic, type: KeyPairType.x25519),
    );
    final salt = [...desktopPublic, ...phonePublic.bytes];
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    final phoneToDesktop = await hkdf.deriveKey(
      secretKey: shared,
      nonce: salt,
      info: utf8.encode('Komet iOS signing 1: phone to desktop'),
    );
    final desktopToPhone = await hkdf.deriveKey(
      secretKey: shared,
      nonce: salt,
      info: utf8.encode('Komet iOS signing 1: desktop to phone'),
    );

    await peer.sendSealed({
      'type': 'sign.keep',
      'id': 'test-2',
      'hasState': true,
      'state': {'email': 'user@example.invalid'},
    });
    expect(await lines.moveNext(), isTrue);
    final keep = jsonDecode(lines.current) as Map<String, Object?>;
    expect(keep['type'], 'sign.keep');
    final opened = await _open(desktopToPhone, 0, keep['box']! as String);
    expect(opened['hasState'], true);
    expect((opened['state'] as Map)['email'], 'user@example.invalid');

    final fromPhone = await _seal(phoneToDesktop, 0, {
      'type': 'sign.want',
      'id': 'test-3',
      'what': 'state',
    });
    socket.write(
      '${jsonEncode({'v': 1, 'type': 'sign.want', 'id': 'test-3', 'box': fromPhone})}\n',
    );
    await socket.flush();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(received.any((message) => message['type'] == 'sign.want'), isTrue);
  });

  test('rejects a wrong pairing code', () async {
    final link = IosSignerLink(
      desktopName: 'Synthetic Desktop',
      onPeer: (_) async {},
      onPeersChanged: () {},
    );
    await link.start(discovery: false);
    addTearDown(link.stop);

    final phoneKeys = await X25519().newKeyPair();
    final phonePublic = (await phoneKeys.extract()).publicKey;
    final wrong = await pairingProof('not-the-code', phonePublic.bytes);
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      link.port,
    );
    addTearDown(socket.destroy);
    socket.write(
      '${jsonEncode({'v': 1, 'type': 'sign.hello', 'id': 'bad', 'pub': base64Encode(phonePublic.bytes), 'proof': base64Encode(wrong)})}\n',
    );
    await socket.flush();
    final reply = await utf8.decoder
        .bind(socket)
        .transform(const LineSplitter())
        .first;
    final decoded = jsonDecode(reply) as Map<String, Object?>;
    expect(decoded['ok'], isFalse);
    expect(decoded['error'], 'PAIRING_FAILED');
  });
}

Future<String> _seal(
  SecretKey key,
  int counter,
  Map<String, Object?> message,
) async {
  final box = await Chacha20.poly1305Aead().encrypt(
    utf8.encode(jsonEncode(message)),
    secretKey: key,
    nonce: _nonce(counter),
  );
  return base64Encode([...box.cipherText, ...box.mac.bytes]);
}

Future<Map<String, Object?>> _open(
  SecretKey key,
  int counter,
  String wire,
) async {
  final raw = base64Decode(wire);
  final plain = await Chacha20.poly1305Aead().decrypt(
    SecretBox(
      raw.sublist(0, raw.length - 16),
      nonce: _nonce(counter),
      mac: Mac(raw.sublist(raw.length - 16)),
    ),
    secretKey: key,
  );
  final decoded = jsonDecode(utf8.decode(plain));
  return (decoded as Map).map((key, value) => MapEntry('$key', value));
}

List<int> _nonce(int counter) {
  final nonce = Uint8List(12);
  ByteData.sublistView(nonce).setUint64(4, counter);
  return nonce;
}
