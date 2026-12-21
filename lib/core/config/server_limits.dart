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
    this.maxTextLength,
    this.editWindow,
    this.chatPollRefresh = const Duration(seconds: 5),
    this.bigChatPollRefresh = const Duration(seconds: 15),
    this.channelPollRefresh = const Duration(seconds: 25),
    this.savedMessagesAliases = const [],
    this.multipinDialog = false,
    this.multipinChat = false,
    this.multipinChannel = false,
    this.maxPinsForMe = defaultMaxPins,
    this.maxPinsForAll = defaultMaxPins,
  });

  static const int defaultMaxPins = 100;

  factory ServerLimits.fromServerConfig(Map<dynamic, dynamic> server) {
    int? positive(String key) {
      final value = parseIntOrNull(server[key]);
      return value == null || value <= 0 ? null : value;
    }

    final editSeconds = positive('edit-timeout');
    final pollTtl = server['poll-ttl'];
    Duration pollRefresh(String key, Duration fallback) {
      final ms = pollTtl is Map ? parseIntOrNull(pollTtl[key]) : null;
      if (ms == null || ms <= 0) return fallback;
      final refresh = Duration(milliseconds: ms);
      return refresh < _minPollRefresh ? _minPollRefresh : refresh;
    }

    const defaults = ServerLimits();
    final aliases = server['saved-messages-aliases'];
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
      maxTextLength: positive('max-msg-length'),
      editWindow: editSeconds == null ? null : Duration(seconds: editSeconds),
      chatPollRefresh: pollRefresh('chat', defaults.chatPollRefresh),
      bigChatPollRefresh: pollRefresh('bigchat', defaults.bigChatPollRefresh),
      channelPollRefresh: pollRefresh('channel', defaults.channelPollRefresh),
      savedMessagesAliases: [
        if (aliases is List)
          for (final alias in aliases)
            if (alias.toString().trim().isNotEmpty) alias.toString().trim(),
      ],
      multipinDialog: server['multipin-dialog'] == true,
      multipinChat: server['multipin-chat'] == true,
      multipinChannel: server['multipin-channel'] == true,
      maxPinsForMe: positive('multipin-forme-limit') ?? defaultMaxPins,
      maxPinsForAll: positive('multipin-forall-limit') ?? defaultMaxPins,
    );
  }

  final bool uploadEnabled;
  final int? maxFileBytes;
  final Set<String> blockedExtensions;
  final int? maxImageBytes;
  final int? maxAudioSeconds;
  final int? maxTextLength;
  final Duration? editWindow;
  final Duration chatPollRefresh;
  final Duration bigChatPollRefresh;
  final Duration channelPollRefresh;
  final List<String> savedMessagesAliases;
  final bool multipinDialog;
  final bool multipinChat;
  final bool multipinChannel;
  final int maxPinsForMe;
  final int maxPinsForAll;

  static const Duration _minPollRefresh = Duration(seconds: 2);
  static const int _bigChatParticipants = 100;

  static final Map<int, ServerLimits> _known = {};

  static ServerLimits of(int? accountId) =>
      _known[accountId] ?? const ServerLimits();

  static ServerLimits get active => of(TokenStorage.knownActiveAccountId);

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

  bool canEditSentAt(int sentAtMs, {DateTime? now}) {
    final window = editWindow;
    if (window == null) return true;
    final age = (now ?? DateTime.now()).millisecondsSinceEpoch - sentAtMs;
    return age < window.inMilliseconds;
  }

  bool fitsText(String text) {
    final max = maxTextLength;
    return max == null || text.length <= max;
  }

  bool multipinIn(String chatType) => switch (chatType) {
    'DIALOG' => multipinDialog,
    'CHANNEL' => multipinChannel,
    _ => multipinChat,
  };

  int maxPins({required bool forMe}) => forMe ? maxPinsForMe : maxPinsForAll;

  Duration pollRefresh({required bool channel, required int participants}) {
    if (channel) return channelPollRefresh;
    return participants > _bigChatParticipants
        ? bigChatPollRefresh
        : chatPollRefresh;
  }

  bool matchesSavedMessages(String query, {String title = ''}) {
    final term = _foldAlias(query);
    if (term.isEmpty) return false;
    return _foldAlias(title).contains(term) ||
        savedMessagesAliases.any((alias) => _foldAlias(alias).startsWith(term));
  }

  static String _foldAlias(String value) =>
      value.trim().toLowerCase().replaceAll('ё', 'е');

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
    'max-msg-length': maxTextLength,
    'edit-timeout': editWindow?.inSeconds,
    'poll-ttl': {
      'chat': chatPollRefresh.inMilliseconds,
      'bigchat': bigChatPollRefresh.inMilliseconds,
      'channel': channelPollRefresh.inMilliseconds,
    },
    'saved-messages-aliases': savedMessagesAliases,
    'multipin-dialog': multipinDialog,
    'multipin-chat': multipinChat,
    'multipin-channel': multipinChannel,
    'multipin-forme-limit': maxPinsForMe,
    'multipin-forall-limit': maxPinsForAll,
  });

  static Future<void> save(int accountId, Map<dynamic, dynamic> server) {
    final limits = ServerLimits.fromServerConfig(server);
    _known[accountId] = limits;
    return AppDatabase.setSyncValue(
      accountId,
      SyncKey.serverLimits,
      limits.encode(),
    );
  }

  static Future<ServerLimits> loadActive() async {
    final accountId = await TokenStorage.getActiveAccountId();
    return accountId == null ? const ServerLimits() : load(accountId);
  }

  static Future<ServerLimits> load(int accountId) async {
    final known = _known[accountId];
    if (known != null) return known;
    final raw = await AppDatabase.getSyncValue(accountId, SyncKey.serverLimits);
    if (raw == null) return of(accountId);
    return _known[accountId] ??= ServerLimits.fromServerConfig(
      jsonDecode(raw) as Map,
    );
  }
}
