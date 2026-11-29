import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';

class IosIpaCache {
  static const _maxBytes = 2 * 1024 * 1024 * 1024;

  Directory? _directory;

  Future<Directory> _dir() async {
    final cached = _directory;
    if (cached != null) return cached;
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/ios_installer/ipa');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return _directory = dir;
  }

  Future<File> reservationPath(String version) async {
    final dir = await _dir();
    final safe = version.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return File('${dir.path}/komet-$safe.part');
  }

  Future<File> finalPath(String version, String sha256) async {
    final dir = await _dir();
    final safe = version.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final digest = sha256.isEmpty ? 'unknown' : sha256.substring(0, 16);
    return File('${dir.path}/komet-$safe-$digest.ipa');
  }

  Future<File?> lookup(String version) async {
    final dir = await _dir();
    final safe = version.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      if (!entity.path.endsWith('.ipa')) continue;
      if (!entity.uri.pathSegments.last.startsWith('komet-$safe-')) {
        continue;
      }
      return entity;
    }
    return null;
  }

  Future<File> commit({
    required String version,
    required String sha256,
    int expectedSize = 0,
  }) async {
    final part = await reservationPath(version);
    if (!await part.exists()) {
      throw const IosInstallerException(
        'IPA_MISSING',
        'The downloaded IPA is missing',
        kind: IosSignerErrorKind.critical,
      );
    }
    final size = await part.length();
    if (expectedSize > 0 && size != expectedSize) {
      await part.delete();
      throw const IosInstallerException(
        'IPA_CORRUPT',
        'The IPA size does not match the release manifest',
        kind: IosSignerErrorKind.critical,
      );
    }
    if (size <= 0 || size > _maxBytes) {
      await part.delete();
      throw const IosInstallerException(
        'IPA_CORRUPT',
        'The IPA has an unexpected size',
        kind: IosSignerErrorKind.critical,
      );
    }
    if (sha256.isNotEmpty) {
      final actual = await digestOf(part);
      if (actual != sha256.toLowerCase()) {
        await part.delete();
        throw const IosInstallerException(
          'IPA_CORRUPT',
          'The IPA checksum does not match the release manifest',
          kind: IosSignerErrorKind.critical,
        );
      }
    }
    final target = await finalPath(version, sha256);
    if (await target.exists()) {
      await target.delete();
    }
    return part.rename(target.path);
  }

  Future<void> purgeCorrupt() async {
    final dir = await _dir();
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.endsWith('.part')) {
        await entity.delete();
        continue;
      }
      if (!name.endsWith('.ipa')) continue;
      if (await entity.length() <= 0) {
        await entity.delete();
      }
    }
  }

  Future<void> clear() async {
    final dir = await _dir();
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        if (entity is File) await entity.delete();
      }
    }
  }

  static Future<String> digestOf(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}
