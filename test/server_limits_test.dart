import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/config/server_limits.dart';

void main() {
  final limits = ServerLimits.fromServerConfig({
    'file-upload-enabled': true,
    'file-upload-max-size': 100,
    'file-upload-unsupported-types': ['exe', 'apk'],
    'image-size': 50,
    'max-audio-length': 60,
  });

  test('blocks listed extensions regardless of case and trailing dots', () {
    for (final name in ['a.exe', 'A.APK', 'a.b.exe', 'a.exe. ']) {
      expect(
        limits.checkFile(name, 1)?.kind,
        UploadViolationKind.blockedExtension,
      );
    }
    expect(limits.checkFile('exe', 1), isNull);
    expect(limits.checkFile('a.txt', 100), isNull);
  });

  test('rejects oversized files and images', () {
    expect(
      limits.checkFile('a.txt', 101)?.kind,
      UploadViolationKind.fileTooLarge,
    );
    expect(limits.checkImage(50), isNull);
    expect(limits.checkImage(51)?.kind, UploadViolationKind.imageTooLarge);
  });

  test('rejects every file when upload is disabled', () {
    final disabled = ServerLimits.fromServerConfig({
      'file-upload-enabled': false,
    });
    expect(
      disabled.checkFile('a.txt', 1)?.kind,
      UploadViolationKind.uploadDisabled,
    );
  });

  test('survives encoding', () {
    final restored = ServerLimits.fromServerConfig(
      jsonDecode(limits.encode()) as Map,
    );
    expect(restored.maxAudioSeconds, 60);
    expect(restored.blockedExtensions, {'exe', 'apk'});
  });

  test('allows everything without server values', () {
    const empty = ServerLimits();
    expect(empty.checkFile('a.exe', 1 << 40), isNull);
    expect(empty.checkImage(1 << 40), isNull);
  });

  test('photos of an encrypted chat follow the file limits', () {
    expect(
      limits.checkPhoto(51, encrypted: false)?.kind,
      UploadViolationKind.imageTooLarge,
    );
    expect(limits.checkPhoto(51, encrypted: true), isNull);
    expect(
      limits.checkPhoto(101, encrypted: true)?.kind,
      UploadViolationKind.fileTooLarge,
    );
    expect(
      ServerLimits.fromServerConfig({
        'file-upload-enabled': false,
      }).checkPhoto(1, encrypted: true)?.kind,
      UploadViolationKind.uploadDisabled,
    );
  });
}
