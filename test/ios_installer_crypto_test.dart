import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/ios_installer/ipa_cache.dart';
import 'package:komet/core/ios_installer/models.dart';
import 'package:komet/core/ios_installer/ipa_source.dart';
import 'package:komet/core/ios_installer/retry_policy.dart';
import 'package:komet/core/ios_installer/signer_crypto.dart';

void main() {
  group('helper seal', () {
    test('opens the desktop request and seals state back', () async {
      final helperKeys = await X25519().newKeyPair();
      final seal = await HelperSeal.create(
        base64Encode((await helperKeys.extract()).publicKey.bytes),
      );

      final request = await seal.sealRequest({
        'email': 'user@example.invalid',
        'password': 'synthetic',
        'state': {'xcode_token': 'synthetic'},
      });
      final first = {'pub': seal.publicKeyBase64, 'box': request};

      final helper = await _HelperSide.create(
        helperKeys,
        base64Decode(first['pub']!),
      );
      final opened = await helper.open(first['box']!);
      expect(opened['email'], 'user@example.invalid');
      expect(opened['password'], 'synthetic');

      final sealedState = await helper.seal({
        'state': {'email': 'user@example.invalid', 'xcode_token': 'token'},
      });
      final state = await seal.openState(sealedState);
      expect(state['state'], isA<Map>());
    });

    test('rejects a corrupted box', () async {
      final helperKeys = await X25519().newKeyPair();
      final seal = await HelperSeal.create(
        base64Encode((await helperKeys.extract()).publicKey.bytes),
      );
      final box = await seal.sealRequest({'a': 1});
      final bytes = base64Decode(box);
      bytes[0] ^= 0xff;
      await expectLater(
        seal.openState(base64Encode(bytes)),
        throwsA(isA<IosInstallerException>()),
      );
    });
  });

  group('phone link keys', () {
    test('desktop and phone derive the same directional keys', () async {
      final desktop = await newDesktopKeyPair();
      final phone = await X25519().newKeyPair();
      final desktopPublic = (await desktop.extract()).publicKey;
      final phonePublic = (await phone.extract()).publicKey;
      final link = await PhoneLinkKeys.derive(
        desktopKeyPair: desktop,
        phonePublicKey: phonePublic.bytes,
      );

      final shared = await X25519().sharedSecretKey(
        keyPair: phone,
        remotePublicKey: SimplePublicKey(
          desktopPublic.bytes,
          type: KeyPairType.x25519,
        ),
      );
      final salt = [...desktopPublic.bytes, ...phonePublic.bytes];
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

      final fromPhone = await _seal(phoneToDesktop, 0, {'state': 'synthetic'});
      final opened = await link.openFromPhone(fromPhone);
      expect(opened['state'], 'synthetic');

      final toPhoneBox = await link.sealToPhone({'hasState': true});
      final raw = base64Decode(toPhoneBox);
      final plain = await Chacha20.poly1305Aead().decrypt(
        SecretBox(
          raw.sublist(0, raw.length - 16),
          nonce: _nonce(0),
          mac: Mac(raw.sublist(raw.length - 16)),
        ),
        secretKey: desktopToPhone,
      );
      expect(jsonDecode(utf8.decode(plain))['hasState'], true);
    });
  });

  group('retry policy', () {
    test('follows the TwinDesk backoff sequence', () {
      expect(IosRetryPolicy.delayFor(1), const Duration(hours: 1));
      expect(IosRetryPolicy.delayFor(2), const Duration(hours: 3));
      expect(IosRetryPolicy.delayFor(3), const Duration(hours: 6));
      expect(IosRetryPolicy.delayFor(4), const Duration(hours: 12));
      expect(IosRetryPolicy.delayFor(5), const Duration(hours: 24));
      expect(IosRetryPolicy.delayFor(9), const Duration(hours: 24));
    });

    test('resets after success and only retries transient errors', () {
      const transient = IosInstallerException('DEVICE_NOT_FOUND', 'offline');
      const critical = IosInstallerException(
        'IPA_CORRUPT',
        'bad',
        kind: IosSignerErrorKind.critical,
      );
      expect(IosRetryPolicy.retryable(transient), isTrue);
      expect(IosRetryPolicy.retryable(critical), isFalse);
      final failed = IosRetryState.reset.recordFailure(transient);
      expect(failed.attempt, 1);
      expect(failed.lastCode, 'DEVICE_NOT_FOUND');
    });
  });

  group('release versions', () {
    test('compares versions numerically', () {
      final service = IosIpaSource(cache: IosIpaCache());
      expect(service.isNewer('0.5.24', '0.5.23'), isTrue);
      expect(service.isNewer('0.5.23', '0.5.23'), isFalse);
      expect(service.isNewer('0.5.9', '0.5.10'), isFalse);
      expect(service.isNewer('1.0', '0.9.9'), isTrue);
    });
  });

  group('models', () {
    test('parses devices and states', () {
      final device = IosDevice.tryParse({
        'udid': 'TEST-UDID-0001',
        'name': 'Synthetic iPhone',
        'usb': true,
        'ip': '192.0.2.10',
      });
      expect(device, isNotNull);
      expect(device!.link, IosDeviceLink.usb);
      expect(device.displayName, 'Synthetic iPhone');

      final state = SigningState.fromJson({
        'email': 'user@example.invalid',
        'xcode_token': 'token',
        'xcode_token_expiry':
            '${DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch}',
      });
      expect(state.hasDeveloperSession, isTrue);
      expect(state.withoutSession().hasDeveloperSession, isFalse);
      expect(state.withoutSession().email, 'user@example.invalid');
    });
  });
}

class _HelperSide {
  _HelperSide._(this._openKey, this._sealKey);

  final SecretKey _openKey;
  final SecretKey _sealKey;
  int _opened = 0;
  int _sealed = 0;

  static Future<_HelperSide> create(
    SimpleKeyPair helper,
    List<int> phonePublic,
  ) async {
    final helperPublic = (await helper.extract()).publicKey;
    final shared = await X25519().sharedSecretKey(
      keyPair: helper,
      remotePublicKey: SimplePublicKey(phonePublic, type: KeyPairType.x25519),
    );
    final salt = [...helperPublic.bytes, ...phonePublic];
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    return _HelperSide._(
      await hkdf.deriveKey(
        secretKey: shared,
        nonce: salt,
        info: utf8.encode('Komet iOS signing 1: phone to helper'),
      ),
      await hkdf.deriveKey(
        secretKey: shared,
        nonce: salt,
        info: utf8.encode('Komet iOS signing 1: helper to phone'),
      ),
    );
  }

  Future<Map<String, Object?>> open(String wire) async {
    final raw = base64Decode(wire);
    final plain = await Chacha20.poly1305Aead().decrypt(
      SecretBox(
        raw.sublist(0, raw.length - 16),
        nonce: _nonce(_opened),
        mac: Mac(raw.sublist(raw.length - 16)),
      ),
      secretKey: _openKey,
    );
    _opened++;
    return decodeJsonObject(utf8.decode(plain));
  }

  Future<String> seal(Map<String, Object?> message) async {
    final box = await Chacha20.poly1305Aead().encrypt(
      utf8.encode(jsonEncode(message)),
      secretKey: _sealKey,
      nonce: _nonce(_sealed),
    );
    _sealed++;
    return base64Encode([...box.cipherText, ...box.mac.bytes]);
  }
}

List<int> _nonce(int counter) {
  final nonce = Uint8List(12);
  ByteData.sublistView(nonce).setUint64(4, counter);
  return nonce;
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
