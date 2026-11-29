import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import 'models.dart';

const _helperFromDesktopInfo = 'Komet iOS signing 1: phone to helper';
const _helperToDesktopInfo = 'Komet iOS signing 1: helper to phone';
const _phoneToDesktopInfo = 'Komet iOS signing 1: phone to desktop';
const _desktopToPhoneInfo = 'Komet iOS signing 1: desktop to phone';
const _pairingSalt = 'komet-signer-pair';
const _pairingRounds = 20000;

final _x25519 = X25519();
final _aead = Chacha20.poly1305Aead();

Uint8List randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

List<int> _nonce(int counter) {
  final nonce = Uint8List(12);
  final data = ByteData.sublistView(nonce);
  data.setUint32(4, counter >> 32);
  data.setUint32(8, counter & 0xffffffff);
  return nonce;
}

int _counterValue(int counter) => counter & 0xffffffffffff;

Future<SecretKey> _derive(SecretKey shared, List<int> salt, String info) {
  return Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  ).deriveKey(secretKey: shared, nonce: salt, info: utf8.encode(info));
}

class SealedCodec {
  SealedCodec({
    required SecretKey sendKey,
    required SecretKey receiveKey,
    required this.publicKey,
  }) : _sendKey = sendKey,
       _receiveKey = receiveKey;

  final SecretKey _sendKey;
  final SecretKey _receiveKey;
  final SimplePublicKey publicKey;
  int _sent = 0;
  int _received = 0;

  String get publicKeyBase64 => base64Encode(publicKey.bytes);

  Future<String> seal(Map<String, Object?> message) async {
    final plain = utf8.encode(jsonEncode(message));
    final box = await _aead.encrypt(
      plain,
      secretKey: _sendKey,
      nonce: _nonce(_sent),
    );
    _sent = _counterValue(_sent + 1);
    return base64Encode([...box.cipherText, ...box.mac.bytes]);
  }

  Future<Map<String, Object?>> open(String wire) async {
    final raw = base64Decode(wire);
    if (raw.length < 16) {
      throw const IosInstallerException(
        'BAD_PROTOCOL',
        'Sealed message is too short',
        kind: IosSignerErrorKind.critical,
      );
    }
    final cipherText = raw.sublist(0, raw.length - 16);
    final mac = raw.sublist(raw.length - 16);
    try {
      final plain = await _aead.decrypt(
        SecretBox(cipherText, nonce: _nonce(_received), mac: Mac(mac)),
        secretKey: _receiveKey,
      );
      _received = _counterValue(_received + 1);
      return decodeJsonObject(utf8.decode(plain));
    } on Object {
      throw const IosInstallerException(
        'BAD_PROTOCOL',
        'The sealed message did not open',
        kind: IosSignerErrorKind.critical,
      );
    }
  }
}

class HelperSeal {
  HelperSeal._(this._codec);

  final SealedCodec _codec;

  String get publicKeyBase64 => _codec.publicKeyBase64;

  static Future<HelperSeal> create(String helperPublicKey) async {
    final helperKey = base64Decode(helperPublicKey);
    if (helperKey.length != 32) {
      throw const IosInstallerException(
        'BAD_PROTOCOL',
        'The signing helper sent an invalid key',
        kind: IosSignerErrorKind.critical,
      );
    }
    final SimpleKeyPair mine = await _x25519.newKeyPair();
    final SimplePublicKey myPublic = (await mine.extract()).publicKey;
    final shared = await _x25519.sharedSecretKey(
      keyPair: mine,
      remotePublicKey: SimplePublicKey(helperKey, type: KeyPairType.x25519),
    );
    final salt = [...helperKey, ...myPublic.bytes];
    return HelperSeal._(
      SealedCodec(
        sendKey: await _derive(shared, salt, _helperFromDesktopInfo),
        receiveKey: await _derive(shared, salt, _helperToDesktopInfo),
        publicKey: myPublic,
      ),
    );
  }

  Future<String> sealRequest(Map<String, Object?> request) =>
      _codec.seal(request);

  Future<String> sealAnswer(Map<String, Object?> answer) => _codec.seal(answer);

  Future<Map<String, Object?>> openState(String box) => _codec.open(box);
}

class PhoneLinkKeys {
  PhoneLinkKeys._({
    required this.phonePublicKey,
    required SecretKey fromPhone,
    required SecretKey toPhone,
  }) : _fromPhone = fromPhone,
       _toPhone = toPhone;

  final SimplePublicKey phonePublicKey;
  final SecretKey _fromPhone;
  final SecretKey _toPhone;
  int _sent = 0;
  int _received = 0;

  static Future<PhoneLinkKeys> derive({
    required SimpleKeyPair desktopKeyPair,
    required List<int> phonePublicKey,
  }) async {
    if (phonePublicKey.length != 32) {
      throw const IosInstallerException(
        'BAD_PROTOCOL',
        'The phone sent an invalid key',
        kind: IosSignerErrorKind.critical,
      );
    }
    final desktopPublic = (await desktopKeyPair.extract()).publicKey;
    final shared = await _x25519.sharedSecretKey(
      keyPair: desktopKeyPair,
      remotePublicKey: SimplePublicKey(
        phonePublicKey,
        type: KeyPairType.x25519,
      ),
    );
    final salt = [...desktopPublic.bytes, ...phonePublicKey];
    return PhoneLinkKeys._(
      phonePublicKey: SimplePublicKey(phonePublicKey, type: KeyPairType.x25519),
      fromPhone: await _derive(shared, salt, _phoneToDesktopInfo),
      toPhone: await _derive(shared, salt, _desktopToPhoneInfo),
    );
  }

  Future<String> sealToPhone(Map<String, Object?> message) async {
    final plain = utf8.encode(jsonEncode(message));
    final box = await _aead.encrypt(
      plain,
      secretKey: _toPhone,
      nonce: _nonce(_sent),
    );
    _sent = _counterValue(_sent + 1);
    return base64Encode([...box.cipherText, ...box.mac.bytes]);
  }

  Future<Map<String, Object?>> openFromPhone(String wire) async {
    final raw = base64Decode(wire);
    if (raw.length < 16) {
      throw const IosInstallerException(
        'BAD_PROTOCOL',
        'Sealed message is too short',
        kind: IosSignerErrorKind.critical,
      );
    }
    try {
      final plain = await _aead.decrypt(
        SecretBox(
          raw.sublist(0, raw.length - 16),
          nonce: _nonce(_received),
          mac: Mac(raw.sublist(raw.length - 16)),
        ),
        secretKey: _fromPhone,
      );
      _received = _counterValue(_received + 1);
      return decodeJsonObject(utf8.decode(plain));
    } on Object {
      throw const IosInstallerException(
        'BAD_PROTOCOL',
        'The sealed message did not open',
        kind: IosSignerErrorKind.critical,
      );
    }
  }
}

Future<SimpleKeyPair> newDesktopKeyPair() => _x25519.newKeyPair();

Future<List<int>> pairingProof(String code, List<int> publicKey) async {
  var value = crypto.sha256.convert([
    ...utf8.encode(code),
    ...publicKey,
    ...utf8.encode(_pairingSalt),
  ]).bytes;
  for (var round = 0; round < _pairingRounds; round++) {
    final counter = ByteData(4)..setUint32(0, round);
    value = crypto.sha256.convert([
      ...value,
      ...publicKey,
      ...counter.buffer.asUint8List(),
    ]).bytes;
  }
  return value;
}

bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

String newPairingCode() {
  final random = Random.secure();
  final value = random.nextInt(100000000);
  return value.toString().padLeft(8, '0');
}
