import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

// #***! отпечаток родной сборки, хэши подписи dex и so
class ChatCacheFingerprint {
  static const String defaultArch = 'arm64-v8a';

  static final Uint8List _signatureDigest = _hex(
    '1684414033eb263e2c615f8b7df5ed8793850a07656304997fbf07e9e21e1e93',
  );
  static final Uint8List _dexDigest = _hex(
    '675258d5a39dd159bd84fa08bbbb826638717515328afe611df6215218bca7f2',
  );
  // #***! отпечаток прошлой версии (26.23.2) — уходит в pre-login запросах без
  // токена, когда в хэндшейке мы представляемся preLoginAppVersion. Тогда была
  // одна so на все архитектуры, поэтому arch тут не учитываем.
  static final Uint8List _preLoginDexDigest = _hex(
    '38cff46f392dc1734c308be011c2f0d8da152a390b41063dbb2c913e3032f4b3',
  );
  static final Uint8List _preLoginSoDigest = _hex(
    '634ecc42b246784d975f180b4fecf903df235cdf0476da47163a85630eb1a6a8',
  );
  // #***! so своя на каждую архитектуру, берём ту что уехала в хэндшейк
  static final Map<String, Uint8List> _soDigests = {
    'arm64-v8a': _hex(
      'c786c1cc1da182d8770663d784915432847821ef8101cf3bc4cd9f0eeffd5789',
    ),
    'armeabi-v7a': _hex(
      '9412ac2bfc2b0cdf0581c9ded0dce806d6764c9e9053392372e813dab0c03f58',
    ),
    'x86': _hex(
      'bb6b355c05b83b4e07d831909424e4ac6184c10a9620432fc57a68b2810050f5',
    ),
    'x86_64': _hex(
      '38e8e86bb5a6d4797a0f150d5dbb088b99f0e8c098b34b57e1eda9b28fb6fd28',
    ),
  };

  // #***! три sha256 подряд, 96 байт серверу
  static Uint8List compute(
    int callsSeed,
    String deviceId, {
    String arch = defaultArch,
    bool preLogin = false,
  }) {
    final seed = _int64BigEndian(callsSeed);
    final device = Uint8List.fromList(utf8.encode(deviceId));
    final digests = _digests(arch, preLogin);
    final result = BytesBuilder();
    result.add(_sha256(_signatureDigest, seed, device));
    result.add(_sha256(digests.dex, seed, device));
    result.add(_sha256(digests.so, seed, device));
    return result.toBytes();
  }

  static Map<String, String> exportDigests({
    String arch = defaultArch,
    bool preLogin = false,
  }) {
    final digests = _digests(arch, preLogin);
    return {
      'signature': _encodeHex(_signatureDigest),
      'dex': _encodeHex(digests.dex),
      'so': _encodeHex(digests.so),
    };
  }

  static ({Uint8List dex, Uint8List so}) _digests(String arch, bool preLogin) =>
      (
        dex: preLogin ? _preLoginDexDigest : _dexDigest,
        so: preLogin
            ? _preLoginSoDigest
            : (_soDigests[arch] ?? _soDigests[defaultArch]!),
      );

  static String _encodeHex(Uint8List bytes) =>
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

  static List<int> _sha256(Uint8List a, Uint8List b, Uint8List c) {
    final builder = BytesBuilder()
      ..add(a)
      ..add(b)
      ..add(c);
    return sha256.convert(builder.toBytes()).bytes;
  }

  // #***! seed звонков 8 байт big-endian
  static Uint8List _int64BigEndian(int value) {
    final data = ByteData(8)..setInt64(0, value, Endian.big);
    return data.buffer.asUint8List();
  }

  // #***! хэши строкой, разворачиваем в байты
  static Uint8List _hex(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}
