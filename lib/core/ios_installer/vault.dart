import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';
import 'signing_state_store.dart';
import 'signer_crypto.dart';

class IosSigningVault {
  IosSigningVault({FlutterSecureStorage storage = const FlutterSecureStorage()})
    : _storage = storage;

  static const _keyName = 'vault-key';
  static const _magic = [0x4b, 0x49, 0x4f, 0x53];
  static const _version = 1;
  static final _aad = utf8.encode('komet-ios-vault-v1');
  static final _aead = Chacha20.poly1305Aead();
  static const _maxBytes = 4 * 1024 * 1024;

  final FlutterSecureStorage _storage;
  File? _file;

  Future<File> _vaultFile() async {
    final cached = _file;
    if (cached != null) return cached;
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/ios_installer');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return _file = File('${dir.path}/vault.bin');
  }

  Future<SecretKey?> _key() async {
    String? encoded;
    try {
      encoded = await _storage.read(key: _keyName, iOptions: _iosOptions);
    } catch (_) {
      throw const IosInstallerException(
        'VAULT_LOCKED',
        'The system key store is unavailable',
        kind: IosSignerErrorKind.userAction,
      );
    }
    if (encoded == null || encoded.isEmpty) return null;
    try {
      final bytes = base64Decode(encoded);
      if (bytes.length != 32) return null;
      return SecretKey(bytes);
    } on FormatException {
      return null;
    }
  }

  Future<SecretKey> _keyOrCreate() async {
    final existing = await _key();
    if (existing != null) return existing;
    final key = SecretKey(randomBytes(32));
    try {
      await _storage.write(
        key: _keyName,
        value: base64Encode(await key.extractBytes()),
        iOptions: _iosOptions,
      );
    } catch (_) {
      throw const IosInstallerException(
        'VAULT_LOCKED',
        'The system key store refused to store the vault key',
        kind: IosSignerErrorKind.userAction,
      );
    }
    return key;
  }

  Future<Map<String, Object?>> _readPayload() async {
    final file = await _vaultFile();
    if (!await file.exists()) return const {};
    final raw = await file.readAsBytes();
    if (raw.length > _maxBytes) {
      throw const IosInstallerException(
        'VAULT_CORRUPT',
        'The signing vault is larger than expected',
        kind: IosSignerErrorKind.critical,
      );
    }
    if (raw.length < 4 + 1 + 12 + 16 || !_hasMagic(raw)) {
      throw const IosInstallerException(
        'VAULT_CORRUPT',
        'The signing vault is damaged',
        kind: IosSignerErrorKind.critical,
      );
    }
    if (raw[4] != _version) {
      throw const IosInstallerException(
        'VAULT_CORRUPT',
        'The signing vault has an unsupported version',
        kind: IosSignerErrorKind.critical,
      );
    }
    final key = await _key();
    if (key == null) {
      throw const IosInstallerException(
        'VAULT_LOCKED',
        'The signing vault key is missing',
        kind: IosSignerErrorKind.userAction,
      );
    }
    final nonce = raw.sublist(5, 17);
    final cipherText = raw.sublist(17, raw.length - 16);
    final mac = raw.sublist(raw.length - 16);
    try {
      final plain = await _aead.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
        aad: _aad,
      );
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is! Map) throw const FormatException('payload missing');
      return decoded.map((key, value) => MapEntry('$key', value));
    } catch (_) {
      throw const IosInstallerException(
        'VAULT_CORRUPT',
        'The signing vault could not be opened',
        kind: IosSignerErrorKind.critical,
      );
    }
  }

  Future<SigningStateStore> loadStore() async {
    final payload = await _readPayload();
    if (payload.isEmpty) return SigningStateStore.empty;
    return SigningStateStore.fromJson(payload);
  }

  Future<void> _writePayload(Map<String, Object?> payload) async {
    final key = await _keyOrCreate();
    final nonce = randomBytes(12);
    final bytes = utf8.encode(
      jsonEncode({
        'version': _version,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        ...payload,
      }),
    );
    final box = await _aead.encrypt(
      bytes,
      secretKey: key,
      nonce: nonce,
      aad: _aad,
    );
    final file = await _vaultFile();
    final data = Uint8List.fromList([
      ..._magic,
      _version,
      ...nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ]);
    final temp = File('${file.path}.part');
    await temp.writeAsBytes(data, flush: true);
    await temp.rename(file.path);
  }

  Future<void> saveStore(SigningStateStore store) async {
    if (store.defaultState.isEmpty && store.devices.isEmpty) {
      await clear();
      return;
    }
    await _writePayload({
      'default': store.defaultState.toJson(),
      'devices': {
        for (final entry in store.devices.entries)
          entry.key: entry.value.toJson(),
      },
    });
  }

  Future<void> clear() async {
    final file = await _vaultFile();
    if (await file.exists()) {
      await file.delete();
    }
    final part = File('${file.path}.part');
    if (await part.exists()) {
      await part.delete();
    }
  }

  bool _hasMagic(List<int> raw) {
    for (var i = 0; i < _magic.length; i++) {
      if (raw[i] != _magic[i]) return false;
    }
    return true;
  }

  static const _iosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );
}
