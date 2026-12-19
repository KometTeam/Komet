import 'dart:convert';

import '../../l10n/app_localizations.dart';
import '../storage/app_database.dart';
import '../storage/token_storage.dart';
import '../utils/format.dart';
import '../utils/parse.dart';

enum UploadViolationKind {
  uploadDisabled,
  blockedExtension,
  fileTooLarge,
  imageTooLarge,
}

class UploadViolation {
  const UploadViolation(this.kind, [this.limit = 0]);

  final UploadViolationKind kind;
  final int limit;

  String message(AppLocalizations l10n) => switch (kind) {
    UploadViolationKind.uploadDisabled => l10n.limitUploadDisabled,
    UploadViolationKind.blockedExtension => l10n.limitBlockedExtension,
    UploadViolationKind.fileTooLarge => l10n.limitFileTooLarge(
      formatBytes(l10n, limit),
    ),
    UploadViolationKind.imageTooLarge => l10n.limitImageTooLarge(
      formatBytes(l10n, limit),
    ),
  };
}

class ServerLimits {
  const ServerLimits({
    this.uploadEnabled = true,
    this.maxFileBytes,
    this.blockedExtensions = const {},
    this.maxImageBytes,
    this.maxAudioSeconds,
  });

  factory ServerLimits.fromServerConfig(Map<dynamic, dynamic> server) {
    int? positive(String key) {
      final value = parseIntOrNull(server[key]);
      return value == null || value <= 0 ? null : value;
    }

    final blocked = server['file-upload-unsupported-types'];
    return ServerLimits(
      uploadEnabled: server['file-upload-enabled'] != false,
      maxFileBytes: positive('file-upload-max-size'),
      blockedExtensions: {
        if (blocked is List)
          for (final type in blocked) type.toString().toLowerCase(),
      },
      maxImageBytes: positive('image-size'),
      maxAudioSeconds: positive('max-audio-length'),
    );
  }

  final bool uploadEnabled;
  final int? maxFileBytes;
  final Set<String> blockedExtensions;
  final int? maxImageBytes;
  final int? maxAudioSeconds;

  static final RegExp _ignoredTail = RegExp(r'[\s.]+$');

  UploadViolation? checkFile(String filename, int size) {
    if (!uploadEnabled) {
      return const UploadViolation(UploadViolationKind.uploadDisabled);
    }
    final name = filename.replaceFirst(_ignoredTail, '').toLowerCase();
    final dot = name.lastIndexOf('.');
    if (dot >= 0 && blockedExtensions.contains(name.substring(dot + 1))) {
      return const UploadViolation(UploadViolationKind.blockedExtension);
    }
    final max = maxFileBytes;
    if (max != null && size > max) {
      return UploadViolation(UploadViolationKind.fileTooLarge, max);
    }
    return null;
  }

  UploadViolation? checkPhoto(int size, {required bool encrypted}) =>
      encrypted ? checkFile('', size) : checkImage(size);

  UploadViolation? checkImage(int size) {
    final max = maxImageBytes;
    if (max == null || size <= max) return null;
    return UploadViolation(UploadViolationKind.imageTooLarge, max);
  }

  String encode() => jsonEncode({
    'file-upload-enabled': uploadEnabled,
    'file-upload-max-size': maxFileBytes,
    'file-upload-unsupported-types': blockedExtensions.toList(),
    'image-size': maxImageBytes,
    'max-audio-length': maxAudioSeconds,
  });

  static Future<void> save(int accountId, Map<dynamic, dynamic> server) =>
      AppDatabase.setSyncValue(
        accountId,
        SyncKey.serverLimits,
        ServerLimits.fromServerConfig(server).encode(),
      );

  static Future<ServerLimits> loadActive() async {
    final accountId = await TokenStorage.getActiveAccountId();
    return accountId == null ? const ServerLimits() : load(accountId);
  }

  static Future<ServerLimits> load(int accountId) async {
    final raw = await AppDatabase.getSyncValue(accountId, SyncKey.serverLimits);
    if (raw == null) return const ServerLimits();
    return ServerLimits.fromServerConfig(jsonDecode(raw) as Map);
  }
}
