import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:komet_crypto/komet_crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../../core/config/komet_settings.dart';
import '../../core/contacts/device_contacts_service.dart';
import '../../core/protocol/opcode_map.dart';
import '../../core/protocol/packet.dart';
import '../../core/crypto/chat_crypto_service.dart';
import '../../core/crypto/message_decryption_cache.dart';
import '../../core/crypto/e2ee_service.dart';
import '../../core/crypto/outgoing_message_policy.dart';
import '../../core/storage/app_database.dart';
import '../../core/storage/message_ranges.dart';
import '../../core/storage/token_storage.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/parse.dart';
import '../../core/utils/text_format.dart';
import '../../models/attachment.dart';
import '../../models/poll.dart';
import 'chats.dart' show chats;
import 'history_reconcile.dart';
import 'message_copy.dart';
import 'sent_message.dart';

// #***! быстрый кэш id -> имя аватарка телефон, из него подписи в пузырях
class ContactCache {
  static final ValueNotifier<int> officialRevision = ValueNotifier(0);

  static final Map<int, String> _nameCache = {};
  static final Map<int, String> _avatarCache = {};
  static final Map<int, Set<String>> _optionsCache = {};
  static final Map<int, int> _phoneCache = {};

  static const _prefsKey = 'contact_cache_v1';
  static Timer? _saveTimer;
  static bool _loaded = false;

  // #***! поднимается из prefs на старте чтоб имена были сразу
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      decoded.forEach((key, value) {
        final id = int.tryParse(key.toString());
        if (id == null || value is! Map) return;
        final name = value['n'];
        final avatar = value['a'];
        final opts = value['o'];
        if (name is String) _nameCache[id] = name;
        if (avatar is String) _avatarCache[id] = avatar;
        if (opts is List) _optionsCache[id] = opts.whereType<String>().toSet();
      });
    } catch (_) {}
  }

  // #***! запись с отложенным сохранением
  static void put(int id, String name) {
    _nameCache[id] = name;
    _scheduleSave();
  }

  static void putAvatar(int id, String? baseUrl) {
    if (baseUrl != null) {
      _avatarCache[id] = baseUrl;
      _scheduleSave();
    }
  }

  static void putOptions(int id, Set<String> opts, {bool notify = true}) {
    final before = _optionsCache[id];
    _optionsCache[id] = opts;
    final changed =
        before == null ||
        before.contains('OFFICIAL') != opts.contains('OFFICIAL');
    if (notify && changed) officialRevision.value++;
    _scheduleSave();
  }

  static void putPhone(int id, int phone) {
    if (phone > 0) _phoneCache[id] = phone;
  }

  // #***! номер есть в телефонной книге, имя оттуда важнее
  static String? get(int id) {
    final phone = _phoneCache[id];
    if (phone != null) {
      final book = DeviceContactsService.nameForPhone(phone);
      if (book != null && book.isNotEmpty) return book;
    }
    return _nameCache[id];
  }

  static String? getAvatar(int id) => _avatarCache[id];
  static Set<String>? getOptions(int id) => _optionsCache[id];
  static bool isOfficial(int id) =>
      _optionsCache[id]?.contains('OFFICIAL') ?? false;

  static void remove(int id) {
    _nameCache.remove(id);
    _avatarCache.remove(id);
    _optionsCache.remove(id);
    _phoneCache.remove(id);
    _scheduleSave();
  }

  static void clear() {
    _nameCache.clear();
    _avatarCache.clear();
    _optionsCache.clear();
    _phoneCache.clear();
    _saveTimer?.cancel();
    _saveTimer = null;
    unawaited(_wipePersisted());
  }

  // #***! сохранение откладываем, при синхре сюда пишут сотни раз
  static void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 3), () => unawaited(_save()));
  }

  static Future<void> _save() async {
    final ids = <int>{
      ..._nameCache.keys,
      ..._avatarCache.keys,
      ..._optionsCache.keys,
    };
    final map = <String, dynamic>{};
    for (final id in ids) {
      final entry = <String, dynamic>{};
      final name = _nameCache[id];
      final avatar = _avatarCache[id];
      final opts = _optionsCache[id];
      if (name != null) entry['n'] = name;
      if (avatar != null) entry['a'] = avatar;
      if (opts != null && opts.isNotEmpty) entry['o'] = opts.toList();
      if (entry.isNotEmpty) map['$id'] = entry;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(map));
  }

  static Future<void> _wipePersisted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsKey);
  }
}

// #***! результат расшифровки голосового
class TranscriptionResult {
  final int status;
  final String? text;
  final String? messageId;
  final int? chatId;
  final int? mediaId;

  TranscriptionResult({
    required this.status,
    this.text,
    this.messageId,
    this.chatId,
    this.mediaId,
  });
}

// #***! расшифровки в памяти плюс подписчики
class TranscriptionCache {
  static final Map<String, TranscriptionResult> _cache = {};
  static final Map<String, Set<VoidCallback>> _listeners = {};
  static final Set<String> _expanded = {};

  static void put(
    String messageId,
    TranscriptionResult result, {
    bool expanded = false,
  }) {
    _cache[messageId] = result;
    if (expanded) _expanded.add(messageId);
    final listeners = _listeners[messageId];
    if (listeners == null) return;
    for (final listener in listeners.toList()) {
      listener();
    }
  }

  static TranscriptionResult? get(String messageId) => _cache[messageId];

  static bool has(String messageId) => _cache.containsKey(messageId);

  // #***! развёрнут ли текст под пузырём
  static bool isExpanded(String messageId) => _expanded.contains(messageId);

  static void setExpanded(String messageId, bool value) {
    if (value) {
      _expanded.add(messageId);
    } else {
      _expanded.remove(messageId);
    }
  }

  // #***! пузырь подписывается на свою расшифровку
  static void listen(String messageId, VoidCallback listener) {
    _listeners.putIfAbsent(messageId, () => <VoidCallback>{}).add(listener);
  }

  static void unlisten(String messageId, VoidCallback listener) {
    final listeners = _listeners[messageId];
    if (listeners == null) return;
    listeners.remove(listener);
    if (listeners.isEmpty) _listeners.remove(messageId);
  }

  static void clear() {
    _cache.clear();
    _expanded.clear();
  }
}

// #***! расшифровка пушем, иногда сильно позже
class TranscriptionPushHandler {
  static StreamSubscription<Packet>? _sub;

  static void attach(Api api) {
    _sub?.cancel();
    _sub = api.pushStream
        .where((p) => p.opcode == Opcode.transcriptionResult)
        .listen(_onPush);
  }

  static void _onPush(Packet packet) {
    final payload = packet.payload;
    if (payload is! Map) return;
    final source = payload['message'] is Map
        ? payload['message'] as Map
        : payload;

    final messageId = (source['messageId'] ?? source['msgId'])?.toString();
    if (messageId == null || messageId.isEmpty) return;

    final status = source['transcriptionStatus'] as int? ?? 1;
    final rawText = source['transcription'] as String?;
    if (status != 1) return;

    TranscriptionCache.put(
      messageId,
      TranscriptionResult(
        status: 1,
        text: rawText ?? '',
        messageId: messageId,
        chatId: source['chatId'] as int?,
        mediaId: source['mediaId'] as int?,
      ),
      expanded: true,
    );
  }
}

// #***! отправленный файл в истории облака
class FileHistoryEntry {
  final int fileId;
  final String? url;
  final String? token;
  final String? filename;
  final int? size;
  final DateTime sentAt;

  FileHistoryEntry({
    required this.fileId,
    this.url,
    this.token,
    this.filename,
    this.size,
    required this.sentAt,
  });

  Map<String, dynamic> toJson() => {
    'fileId': fileId,
    if (url != null) 'url': url,
    if (token != null) 'token': token,
    if (filename != null) 'filename': filename,
    if (size != null) 'size': size,
    'sentAt': sentAt.millisecondsSinceEpoch,
  };

  static FileHistoryEntry? fromJson(Map<String, dynamic> j) {
    final id = j['fileId'];
    final ts = j['sentAt'];
    if (id is! int || ts is! int) return null;
    return FileHistoryEntry(
      fileId: id,
      url: j['url'] as String?,
      token: j['token'] as String?,
      filename: j['filename'] as String?,
      size: j['size'] as int?,
      sentAt: DateTime.fromMillisecondsSinceEpoch(ts),
    );
  }
}

// #***! последние 50 файлов, notifier для экрана истории
class FileHistoryCache {
  static const _prefKey = 'file_history_v1';
  static const _maxEntries = 50;

  static final ValueNotifier<List<FileHistoryEntry>> notifier = ValueNotifier(
    const [],
  );

  static List<FileHistoryEntry> get history => notifier.value;
  static bool get isEmpty => notifier.value.isEmpty;

  static SharedPreferences? _prefs;

  static Future<void> load(SharedPreferences prefs) async {
    _prefs = prefs;
    final raw = prefs.getString(_prefKey);
    if (raw == null) return;
    try {
      final list = jsonDecode(raw);
      if (list is! List) return;
      final entries = <FileHistoryEntry>[];
      for (final e in list) {
        if (e is Map) {
          final entry = FileHistoryEntry.fromJson(Map<String, dynamic>.from(e));
          if (entry != null) entries.add(entry);
        }
      }
      notifier.value = entries;
    } catch (_) {}
  }

  static void add(FileHistoryEntry entry) {
    final next = [
      entry,
      ...notifier.value.where((e) => e.fileId != entry.fileId),
    ];
    if (next.length > _maxEntries) next.removeRange(_maxEntries, next.length);
    notifier.value = next;
    _persist();
  }

  static void remove(int fileId) {
    final next = notifier.value.where((e) => e.fileId != fileId).toList();
    if (next.length == notifier.value.length) return;
    notifier.value = next;
    _persist();
  }

  static void _persist() {
    final prefs = _prefs;
    if (prefs == null) return;
    final encoded = jsonEncode(notifier.value.map((e) => e.toJson()).toList());
    prefs.setString(_prefKey, encoded);
  }
}

// #***! адрес и токен для заливки
class FileUploadInfo {
  final String url;
  final int fileId;
  final String token;

  FileUploadInfo({
    required this.url,
    required this.fileId,
    required this.token,
  });
}

// #***! то же для видео
class VideoUploadInfo {
  final String url;
  final int videoId;
  final String token;

  VideoUploadInfo({
    required this.url,
    required this.videoId,
    required this.token,
  });
}

// #***! цитата для шапки пузыря
class ReplyInfo {
  final String? messageId;
  final int senderId;
  final String? text;
  final int? time;
  final List<MessageAttachment>? attachments;

  const ReplyInfo({
    this.messageId,
    required this.senderId,
    this.text,
    this.time,
    this.attachments,
  });

  // #***! нет текста и вложений значит сообщение удалили
  bool get missing => previewText().isEmpty;

  // #***! цитата спрятана в link
  static ReplyInfo? fromPayload(Map<String, dynamic>? payload) {
    if (payload == null) return null;
    final link = payload['link'];
    if (link is! Map) return null;
    if ((link['type'] as String?)?.toUpperCase() != 'REPLY') return null;

    final msg = link['message'];
    if (msg is! Map) {
      final mid = link['messageId'];
      if (mid == null) return null;
      return ReplyInfo(messageId: mid.toString(), senderId: 0);
    }

    final (parsed, _) = CachedMessage.parseAttachments(
      Map<String, dynamic>.from(msg),
    );
    final forwarded = parsed
        ?.whereType<ForwardedMessageAttachment>()
        .firstOrNull;
    final ownText = msg['text']?.toString();
    final forwardedAttaches = forwarded?.originalAttachments;

    final sender = msg['sender'];
    return ReplyInfo(
      messageId: msg['id']?.toString(),
      senderId: sender is int
          ? sender
          : int.tryParse(sender?.toString() ?? '') ?? 0,
      text: ownText != null && ownText.trim().isNotEmpty
          ? ownText
          : forwarded?.originalText,
      time: msg['time'] is int ? msg['time'] as int : null,
      attachments: forwardedAttaches != null && forwardedAttaches.isNotEmpty
          ? forwardedAttaches
          : (parsed == null || parsed.isEmpty ? null : parsed),
    );
  }

  // #***! короткий текст цитаты
  String previewText() {
    final t = text;
    if (t != null && t.trim().isNotEmpty) return t;
    final a = attachments;
    if (a != null && a.isNotEmpty) {
      switch (a.first.type) {
        case AttachmentType.photo:
          return 'Фото';
        case AttachmentType.video:
          return 'Видео';
        case AttachmentType.audio:
          return 'Голосовое сообщение';
        case AttachmentType.file:
          final att = a.first;
          final name = att is FileAttachment ? att.name?.trim() : null;
          return name == null || name.isEmpty ? 'Файл' : name;
        case AttachmentType.sticker:
          return 'Стикер';
        case AttachmentType.contact:
          return 'Контакт';
        case AttachmentType.location:
          return 'Геолокация';
        case AttachmentType.poll:
          return 'Опрос';
        case AttachmentType.call:
          return 'Звонок';
        case AttachmentType.share:
          return 'Ссылка';
        case AttachmentType.control:
          return '';
        case AttachmentType.inlineKeyboard:
          return '';
        case AttachmentType.forward:
          return 'Переслано';
        case AttachmentType.storyReply:
          return 'История';
        case AttachmentType.unknown:
          return 'Вложение';
      }
    }
    return '';
  }
}

// #***! то же для голосового
class AudioUploadInfo {
  final String url;
  final int audioId;
  final String token;

  AudioUploadInfo({
    required this.url,
    required this.audioId,
    required this.token,
  });
}

final Expando<List<FormatRange>> _formatRangesCache =
    Expando<List<FormatRange>>('formatRanges');

// #***! сообщение как оно в базе, плоские поля плюс сырой payload
class CachedMessage {
  final String id;
  final int accountId;
  final int chatId;
  final int senderId;
  final String? text;
  final int time;
  final String? status;
  final Map<String, dynamic>? payload;
  final List<MessageAttachment>? attachments;
  final bool isControl;
  final bool deleted;
  final List<Map<String, dynamic>>? editHistory;
  // #***! открытый текст лежит запечатанным локальным ключом
  final Uint8List? sealedText;
  final int e2ee;
  final int? typingMs;

  static const int e2eeNone = 0;
  static const int e2eeText = 1;
  static const int e2eeFailed = 2;
  static const int e2eeFile = 3;

  // #***! дальше удобства для юишки
  const CachedMessage({
    required this.id,
    required this.accountId,
    required this.chatId,
    required this.senderId,
    this.text,
    required this.time,
    this.status,
    this.payload,
    this.attachments,
    this.isControl = false,
    this.deleted = false,
    this.editHistory,
    this.sealedText,
    this.e2ee = e2eeNone,
    this.typingMs,
  });

  ControlAttachment? get controlAttachment =>
      attachments?.whereType<ControlAttachment>().firstOrNull;

  ForwardedMessageAttachment? get forwardedAttachment =>
      attachments?.whereType<ForwardedMessageAttachment>().firstOrNull;

  StickerAttachment? get stickerAttachment =>
      (forwardedAttachment?.originalAttachments ?? attachments)
          ?.whereType<StickerAttachment>()
          .firstOrNull;

  AudioAttachment? get audioAttachment =>
      (forwardedAttachment?.originalAttachments ?? attachments)
          ?.whereType<AudioAttachment>()
          .firstOrNull;

  VideoAttachment? get videoNoteAttachment =>
      (forwardedAttachment?.originalAttachments ?? attachments)
          ?.whereType<VideoAttachment>()
          .where((video) => video.isNote)
          .firstOrNull;

  FileAttachment? get fileAttachment =>
      (forwardedAttachment?.originalAttachments ?? attachments)
          ?.whereType<FileAttachment>()
          .firstOrNull;

  PollAttachment? get pollAttachment =>
      (forwardedAttachment?.originalAttachments ?? attachments)
          ?.whereType<PollAttachment>()
          .firstOrNull;

  bool get hasSelectableContent =>
      selectableText != null || pollAttachment != null;

  String? get selectableText {
    final own = text;
    if (own != null && own.isNotEmpty) return own;
    final forwarded = forwardedAttachment?.originalText;
    if (forwarded != null && forwarded.isNotEmpty) return forwarded;
    return null;
  }

  String? get botStartPayload {
    final control = controlAttachment;
    if (control == null || !control.isBotStart) return null;
    final payload = (control.startPayload ?? text)?.trim();
    return (payload == null || payload.isEmpty) ? null : payload;
  }

  // #***! нажали начать у бота без параметра, такое не показываем
  bool get isSilentBotStart =>
      (controlAttachment?.isBotStart ?? false) && botStartPayload == null;

  // #***! copyWith для точечных правок
  CachedMessage copyWith({
    int? time,
    String? status,
    bool? deleted,
    List<MessageAttachment>? attachments,
    List<Map<String, dynamic>>? editHistory,
    Map<String, dynamic>? payload,
    Uint8List? sealedText,
    int? e2ee,
    int? typingMs,
  }) => CachedMessage(
    id: id,
    accountId: accountId,
    chatId: chatId,
    senderId: senderId,
    text: text,
    time: time ?? this.time,
    status: status ?? this.status,
    payload: payload ?? this.payload,
    attachments: attachments ?? this.attachments,
    isControl: isControl,
    deleted: deleted ?? this.deleted,
    editHistory: editHistory ?? this.editHistory,
    sealedText: sealedText ?? this.sealedText,
    e2ee: e2ee ?? this.e2ee,
    typingMs: typingMs ?? this.typingMs,
  );

  static const int pinnedForAll = 8;
  static const int pinnedForMe = 16;
  static const int _pinMask = pinnedForAll | pinnedForMe;

  int get _options => parseIntOrNull(payload?['options']) ?? 0;

  int get pinOptions => _options & _pinMask;

  bool get isPinned => pinOptions != 0;

  bool get isPinnedForMe => pinOptions & pinnedForMe != 0;

  CachedMessage withPinOptions(int options) => options == pinOptions
      ? this
      : copyWith(
          payload: {
            ...previewPayload,
            'options': (_options & ~_pinMask) | (options & _pinMask),
          },
        );

  int? get clientId {
    final cid = payload?['cid'];
    return cid is int ? cid : null;
  }

  static const String splitKey = 'splitOf';
  static const String notifyKey = 'notify';

  int? get splitId => parseIntOrNull(payload?[splitKey]);

  bool get notifyOnSend =>
      payload?[notifyKey] is bool ? payload![notifyKey] as bool : true;

  CachedMessage withSendFailure(Object error) =>
      copyWith(status: isPermanentSendFailure(error) ? 'error' : 'pending');

  // #***! история правок это список прошлых версий текста
  static List<Map<String, dynamic>>? parseEditHistory(dynamic raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final list = decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        return list.isEmpty ? null : list;
      }
    } catch (_) {}
    return null;
  }

  static List<Map<String, dynamic>> appendEditHistory(
    List<Map<String, dynamic>>? current,
    String? oldText,
    int time,
  ) {
    final list = current != null
        ? List<Map<String, dynamic>>.from(current)
        : <Map<String, dynamic>>[];
    if (list.isNotEmpty && (list.last['text'] as String?) == oldText) {
      return list;
    }
    list.add({'text': oldText, 'time': time});
    return list;
  }

  // #***! пересланное это одно вложение обёртка
  static (List<MessageAttachment>?, bool) parseAttachments(
    Map<String, dynamic> map,
  ) {
    List<MessageAttachment>? attachments;
    final link = map['link'];
    final linkType = link is Map ? link['type'] as String? : null;
    if (linkType == 'FORWARD') {
      attachments = [ForwardedMessageAttachment.fromMap(map)];
    } else {
      final attaches = map['attaches'] as List?;
      if (attaches != null) {
        attachments = attaches
            .whereType<Map>()
            .map((a) => MessageAttachment.fromMap(Map<String, dynamic>.from(a)))
            .toList();
      }
    }
    final isControl =
        attachments?.any((a) => a.type == AttachmentType.control) ?? false;
    return (attachments, isControl);
  }

  factory CachedMessage.fromDbRow(Map<String, dynamic> row) {
    Map<String, dynamic>? payload;
    final payloadRaw = row['payload'];
    if (payloadRaw is String && payloadRaw.isNotEmpty) {
      try {
        payload = jsonDecode(payloadRaw) as Map<String, dynamic>;
      } catch (_) {}
    }

    List<MessageAttachment>? attachments;
    bool isControl = false;
    if (payload != null) {
      final parsed = parseAttachments(payload);
      attachments = parsed.$1;
      isControl = parsed.$2;
    }

    return CachedMessage(
      id: row['id']?.toString() ?? '',
      accountId: row['account_id'] is int
          ? row['account_id'] as int
          : int.tryParse(row['account_id']?.toString() ?? '') ?? 0,
      chatId: row['chat_id'] is int
          ? row['chat_id'] as int
          : int.tryParse(row['chat_id']?.toString() ?? '') ?? 0,
      senderId: row['sender_id'] is int
          ? row['sender_id'] as int
          : int.tryParse(row['sender_id']?.toString() ?? '') ?? 0,
      text: row['text']?.toString(),
      time: row['time'] is int
          ? row['time'] as int
          : int.tryParse(row['time']?.toString() ?? '') ?? 0,
      status: row['status']?.toString(),
      payload: payload,
      attachments: attachments,
      isControl: isControl,
      deleted: row['deleted'] is int
          ? row['deleted'] == 1
          : row['deleted']?.toString() == '1',
      editHistory: parseEditHistory(row['edit_history']),
      sealedText: row['text_sealed'] is Uint8List
          ? row['text_sealed'] as Uint8List
          : null,
      e2ee: row['e2ee'] is int ? row['e2ee'] as int : 0,
      typingMs: row['typing_ms'] is int ? row['typing_ms'] as int : null,
    );
  }

  int? get delayedTimeToFire {
    final attrs = payload?['delayedAttributes'];
    if (attrs is Map) {
      final t = attrs['timeToFire'];
      if (t is int) return t;
      if (t is String) return int.tryParse(t);
    }
    return null;
  }

  bool get delayedNotifySender {
    final attrs = payload?['delayedAttributes'];
    if (attrs is Map) {
      final value = attrs['notifySender'];
      if (value is bool) return value;
    }
    return true;
  }

  bool get isDelayed => delayedTimeToFire != null;

  ReplyInfo? get replyInfo => ReplyInfo.fromPayload(payload);

  // #***! геттер зовётся на каждую перестройку пузыря, а разбор payload
  // каждый раз рождал новый список объектов
  List<FormatRange> get formatRanges =>
      _formatRangesCache[this] ??= parseFormatElements(payload?['elements']);

  // #***! у своего сообщения до ответа сервера payload'а нет, собираем его
  // из вложений чтобы превью считал тот же код что и для входящих
  Map<String, dynamic> get previewPayload =>
      payload ??
      {
        'text': text,
        'attaches': [
          for (final attachment in attachments ?? const <MessageAttachment>[])
            attachment.toMap(),
        ],
      };

  // #***! 20+ строк разбираем в изоляте иначе анимация проседает
  static List<CachedMessage> _decodeRows(List<Map<String, dynamic>> rows) =>
      rows.map(CachedMessage.fromDbRow).toList();

  static Future<List<CachedMessage>> fromDbRowsAsync(
    List<Map<String, dynamic>> rows,
  ) {
    if (rows.length < 20) {
      return Future.value(_decodeRows(rows));
    }
    return compute(_decodeRows, rows);
  }

  // #***! обратно в строку таблицы
  Map<String, dynamic> toDbRow() => {
    'id': id,
    'account_id': accountId,
    'chat_id': chatId,
    'sender_id': senderId,
    'text': text,
    'time': time,
    'status': status,
    'payload': payload != null ? jsonEncode(payload) : null,
    'deleted': deleted ? 1 : 0,
    'edit_history': editHistory != null ? jsonEncode(editHistory) : null,
    'text_sealed': sealedText,
    'e2ee': e2ee,
    'typing_ms': typingMs,
  };

  // #***! сообщение из пуша, разбор тот же
  static CachedMessage fromPushPayload(int accountId, int chatId, Map msg) {
    final full = Map<String, dynamic>.from(msg);
    final parsed = parseAttachments(full);
    return CachedMessage(
      id: msg['id']?.toString() ?? '',
      accountId: accountId,
      chatId: chatId,
      senderId: msg['sender'] as int? ?? 0,
      text: msg['text'] as String?,
      time: (msg['time'] as int?) ?? DateTime.now().millisecondsSinceEpoch,
      status: (msg['status'] as String?) ?? 'sent',
      payload: full,
      attachments: parsed.$1,
      isControl: parsed.$2,
    );
  }
}

// #***! все операции с сообщениями
class MessagesModule {
  int get sessionEpoch => _api.sessionEpoch;
  final Api _api;
  final bool Function(String text) _isEncryptedText;
  final Set<String> _pendingScheduledDeletes = {};

  MessagesModule(this._api, {bool Function(String text)? isEncryptedText})
    : _isEncryptedText = isEncryptedText ?? looksEncryptedPayload;

  static bool looksEncryptedPayload(String text) {
    if (text.isEmpty) return false;
    if (E2eeService.instance.available) {
      try {
        final textClass = KometCrypto.classifyText(text);
        if (textClass == TextClass.session || textClass == TextClass.legacy) {
          return true;
        }
      } catch (_) {}
    }
    return ChatCryptoService.instance.looksEncrypted(text);
  }

  bool _isEncryptedScheduledText(CachedMessage message) {
    final text = message.text;
    if (text == null || text.isEmpty) return false;
    return message.e2ee != CachedMessage.e2eeNone ||
        message.sealedText != null ||
        _isEncryptedText(text);
  }

  String _scheduledCleanupKey(int accountId, int chatId, String messageId) =>
      '$accountId:$chatId:$messageId';

  static int _lastCid = 0;

  static int _nextCid() {
    final now = DateTime.now().millisecondsSinceEpoch;
    _lastCid = now > _lastCid ? now : _lastCid + 1;
    return _lastCid;
  }

  static int newClientId() => -_nextCid();

  Future<({List<CachedMessage> messages, Map<String, CachedMessage> echoes})>
  _confirmEchoes(int accountId, int chatId, List<CachedMessage> list) async {
    final none = (messages: list, echoes: const <String, CachedMessage>{});
    if (!list.any((m) => m.senderId == accountId && m.clientId != null)) {
      return none;
    }
    final waiting = await AppDatabase.unconfirmedByClientId(accountId, chatId);
    if (waiting.isEmpty) return none;
    final echoes = <String, CachedMessage>{};
    final messages = <CachedMessage>[];
    for (final message in list) {
      final row = message.senderId == accountId
          ? waiting[message.clientId]
          : null;
      final local = row == null ? null : CachedMessage.fromDbRow(row);
      if (local == null || local.id == message.id) {
        messages.add(message);
        continue;
      }
      final confirmed = confirmEcho(local, message);
      echoes[local.id] = confirmed;
      messages.add(confirmed);
    }
    return (messages: messages, echoes: echoes);
  }

  // #***! история с сервера
  Future<List<CachedMessage>> fetchHistory(
    int accountId,
    int chatId, {
    int? fromTime,
    int count = 50,
    int forward = 0,
    int? backward,
  }) async {
    final payload = {
      'chatId': chatId,
      'from': fromTime ?? (DateTime.now().millisecondsSinceEpoch + 86400000),
      'forward': forward,
      'backward': backward ?? count,
      'getMessages': true,
    };

    final reachesNow = fromTime == null && forward <= 0;
    final settledBefore = DateTime.now()
        .subtract(historySettleWindow)
        .millisecondsSinceEpoch;
    final latestBefore = reachesNow
        ? await _latestLocalRows(accountId, chatId, backward ?? count)
        : const <Map<String, dynamic>>[];

    final response = await _api.sendRequest(Opcode.chatHistory, payload);

    if (!response.isOk) return [];

    final data = response.payload;
    if (data is! Map) return [];

    final messagesData = data['messages'];
    if (messagesData is! List) return [];

    final List<CachedMessage> results = [];

    for (var i = 0; i < messagesData.length; i++) {
      final m = messagesData[i];
      if (m is! Map) continue;

      final msg = _parseMessage(m.cast<dynamic, dynamic>(), accountId, chatId);
      if (msg != null) {
        results.add(msg);
      }

      if (i > 0 && i % 20 == 0) {
        await Future.delayed(Duration.zero);
      }
    }

    final merged = results.isNotEmpty
        ? await _mergeLocalFields(accountId, chatId, results)
        : results;
    final inspected = await E2eeService.instance.inspectHistory(
      accountId,
      chatId,
      merged,
    );
    final (messages: toSave, :echoes) = await _confirmEchoes(
      accountId,
      chatId,
      inspected,
    );

    if (toSave.isNotEmpty) {
      try {
        await AppDatabase.saveMessages(toSave.map((m) => m.toDbRow()).toList());
      } catch (e) {
        logger.e('saveMessages error: $e');
        return toSave;
      }
    }
    for (final MapEntry(key: localId, value: confirmed) in echoes.entries) {
      await AppDatabase.deleteMessage(accountId, chatId, localId);
      chats.emitMessageSent(chatId, localId, confirmed);
    }

    await _recordCoverage(
      accountId,
      chatId,
      fromTime: fromTime,
      forward: forward,
      backward: backward ?? count,
      messagesData: messagesData,
    );
    await _dropDeletedOnServer(
      accountId,
      chatId,
      messagesData,
      latestBefore: latestBefore,
      reachesNow: reachesNow,
      settledBefore: settledBefore,
    );
    return toSave;
  }

  Future<List<Map<String, dynamic>>> _latestLocalRows(
    int accountId,
    int chatId,
    int limit,
  ) async {
    try {
      return await AppDatabase.loadMessages(accountId, chatId, limit: limit);
    } catch (e) {
      logger.w('Сверка истории $chatId: база не прочиталась: $e');
      return const [];
    }
  }

  Future<void> _dropDeletedOnServer(
    int accountId,
    int chatId,
    List<dynamic> messagesData, {
    required List<Map<String, dynamic>> latestBefore,
    required bool reachesNow,
    required int settledBefore,
  }) async {
    final page = HistoryPage.of(messagesData);
    if (page == null) return;
    try {
      final span = await AppDatabase.loadMessagesBetween(
        accountId,
        chatId,
        afterTime: page.oldest - 1,
        beforeTime: page.newest + 1,
        limit: messagesData.length * 2 + 100,
      );
      final missing = page.missingFrom(
        [...span, ...latestBefore],
        reachesNow: reachesNow,
        settledBefore: settledBefore,
      );
      if (missing.isEmpty) return;
      logger.i('Чат $chatId: ${missing.length} сообщ. удалены на сервере');
      await chats.dropDeletedOnServer(accountId, chatId, missing);
    } catch (e) {
      logger.w('Сверка истории $chatId не удалась: $e');
    }
  }

  Future<void> _recordCoverage(
    int accountId,
    int chatId, {
    required int? fromTime,
    required int forward,
    required int backward,
    required List<dynamic> messagesData,
  }) async {
    final range = MessageRanges.coverageOfFetch(
      fromTime: fromTime,
      forward: forward,
      backward: backward,
      times: [
        for (final m in messagesData)
          if (m is Map && m['time'] is int) m['time'] as int,
      ],
    );
    if (range == null) return;
    try {
      await AppDatabase.addMessageRange(accountId, chatId, range);
    } catch (e) {
      logger.w('addMessageRange error: $e');
    }
  }

  // #***! поиск по сообщениям чата
  Future<List<Map<String, dynamic>>> searchMessages(
    int chatId,
    String query, {
    int count = 30,
  }) async {
    final response = await _api.sendRequest(Opcode.msgSearch, {
      'chatId': chatId,
      'query': query,
      'count': count,
    });

    if (!response.isOk) return const [];

    final data = response.payload;
    if (data is! Map) return const [];

    final result = data['result'];
    if (result is! List) return const [];

    return result
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e.cast()))
        .toList();
  }

  // #***! подмешиваем свою историю правок, сервер её не отдаёт
  Future<List<CachedMessage>> _mergeLocalFields(
    int accountId,
    int chatId,
    List<CachedMessage> serverMessages,
  ) async {
    final cachedRows = await AppDatabase.loadMessagesByIds(
      accountId,
      chatId,
      serverMessages.map((m) => m.id).toList(),
    );
    final byId = <String, Map<String, dynamic>>{};
    for (final row in cachedRows) {
      final id = row['id']?.toString();
      if (id != null) byId[id] = row;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final out = <CachedMessage>[];
    for (final msg in serverMessages) {
      final existing = byId[msg.id];
      if (existing == null) {
        out.add(msg);
        continue;
      }
      var history = CachedMessage.parseEditHistory(existing['edit_history']);
      final oldText = existing['text']?.toString();
      if (KometSettings.viewRedacted.value &&
          (oldText ?? '') != (msg.text ?? '') &&
          oldText != null &&
          oldText.isNotEmpty) {
        history = CachedMessage.appendEditHistory(history, oldText, now);
      }
      final typingMs = existing['typing_ms'];
      out.add(
        msg.copyWith(
          editHistory: history,
          typingMs: typingMs is int ? typingMs : null,
        ),
      );
    }
    return out;
  }

  // #***! история из базы, рисуется мгновенно до ответа сервера
  Future<List<CachedMessage>> getLocalHistory(
    int accountId,
    int chatId, {
    int limit = 50,
    int offset = 0,
  }) async {
    final rows = await AppDatabase.loadMessages(
      accountId,
      chatId,
      limit: limit,
      offset: offset,
    );
    return CachedMessage.fromDbRowsAsync(rows);
  }

  Future<List<CachedMessage>> readServerMessages(
    int accountId,
    int chatId,
    Iterable<Map> raw,
  ) async {
    final parsed = [
      for (final item in raw)
        ?_parseMessage(item.cast<dynamic, dynamic>(), accountId, chatId),
    ];
    if (parsed.isEmpty) return parsed;
    return E2eeService.instance.inspectHistory(
      accountId,
      chatId,
      await _mergeLocalFields(accountId, chatId, parsed),
    );
  }

  CachedMessage? _parseMessage(
    Map<dynamic, dynamic> m,
    int accountId,
    int chatId,
  ) {
    final id = m['id']?.toString();
    if (id == null) return null;

    final full = Map<String, dynamic>.from(m.cast());
    final parsed = CachedMessage.parseAttachments(full);

    return CachedMessage(
      id: id,
      accountId: accountId,
      chatId: chatId,
      senderId: _parseIntField(m['sender']),
      text: m['text']?.toString(),
      time: _parseIntField(m['time']),
      status: m['status']?.toString(),
      payload: full,
      attachments: parsed.$1,
      isControl: parsed.$2,
    );
  }

  int _parseIntField(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    if (value is String) return int.tryParse(value) ?? 0;
    return int.tryParse(value.toString()) ?? 0;
  }

  // #***! отправка текста, cid спасает от дублей
  Future<Packet> _sendUserMessage(
    Map<dynamic, dynamic> payload, {
    int opcode = Opcode.msgSend,
    int? accountId,
    bool encryptedPayload = false,
    bool encryptionControl = false,
    void Function()? beforeSend,
  }) async {
    final session = _api.session;
    final epoch = _api.sessionEpoch;
    final accountEpoch = TokenStorage.accountEpoch;
    beforeSend?.call();
    final chatId = payload['chatId'];
    if (chatId is! int) {
      throw ArgumentError.value(chatId, 'chatId', 'Message without chat');
    }
    if (encryptionControl &&
        !OutgoingMessagePolicy.isEncryptionControl(_outgoingText(payload))) {
      throw ArgumentError('Only E2EE handshake messages skip encryption');
    }
    final owner = accountId ?? await TokenStorage.getActiveAccountId();
    if (owner == null) {
      throw StateError('No active account for message dispatch');
    }
    await OutgoingMessagePolicy.load(owner);
    if (await TokenStorage.getActiveAccountId() != owner) {
      throw StateError('Account changed before message dispatch');
    }
    final response = await _api.sendRequest(
      opcode,
      payload,
      beforeSend: () {
        beforeSend?.call();
        if (!identical(_api.session, session) ||
            _api.sessionEpoch != epoch ||
            TokenStorage.accountEpoch != accountEpoch) {
          throw StateError('Account changed before message dispatch');
        }
        if (!encryptionControl) {
          OutgoingMessagePolicy.requireSupported(
            owner,
            chatId,
            encryptedPayload: encryptedPayload,
          );
        }
      },
    );
    if (response.isOk) {
      unawaited(
        chats.revealLocalReadAfterAction(_api, chatId, accountId: owner),
      );
    }
    return response;
  }

  static String _outgoingText(Map<dynamic, dynamic> payload) {
    final message = payload['message'];
    final text = message is Map ? message['text'] : payload['text'];
    return text is String ? text : '';
  }

  Future<SentMessage> sendMessage(
    int accountId,
    int chatId,
    String text, {
    bool notify = true,
    bool encryptedPayload = false,
    bool encryptionControl = false,
    int? scheduledTime,
    int? replyToMessageId,
    int? replySourceChatId,
    List<Map<String, dynamic>> elements = const [],
    List<Map<String, dynamic>> attaches = const [],
    void Function()? beforeSend,
    int? clientId,
  }) async {
    final message = <String, dynamic>{
      'text': text,
      'cid': clientId ?? newClientId(),
      'elements': elements,
      'attaches': [...attaches],
    };
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    return _sendAndExtract(
      payload,
      'Ошибка отправки',
      beforeSend: beforeSend,
      accountId: accountId,
      encryptedPayload: encryptedPayload,
      encryptionControl: encryptionControl,
    );
  }

  static void _applyDelayedAttributes(
    Map<String, dynamic> message, {
    int? scheduledTime,
    bool notifySender = true,
  }) {
    if (scheduledTime == null) return;
    message['delayedAttributes'] = {
      'timeToFire': scheduledTime,
      'notifySender': notifySender,
    };
  }

  static void _linkReply(
    Map<String, dynamic> message,
    int chatId,
    int? replyToMessageId,
    int? replySourceChatId,
  ) {
    if (replyToMessageId == null) return;
    message['link'] = {
      'type': 'REPLY',
      'chatId': replySourceChatId ?? chatId,
      'messageId': replyToMessageId,
    };
  }

  // #***! системное сообщение
  Future<Packet> sendControlMessage(
    int chatId,
    Map<String, dynamic> control, {
    bool notify = true,
  }) {
    final payload = {
      'chatId': chatId,
      'message': {
        'cid': -_nextCid(),
        'text': '',
        'attaches': [control],
      },
      'notify': notify,
    };
    return _api.sendRequest(Opcode.msgSend, payload);
  }

  Future<Map<String, dynamic>?> sendBotStart(
    int chatId, [
    String? startPayload,
  ]) async {
    final response = await _api.sendRequest(Opcode.msgSend, {
      'chatId': chatId,
      'message': {
        'cid': -_nextCid(),
        'attaches': [
          {
            '_type': 'CONTROL',
            'event': ControlAttachment.botStartedEvent,
            'startPayload': ?startPayload,
          },
        ],
      },
    });
    return _sentMessageMap(response);
  }

  // #***! разбор ответа отправки, достаём id от сервера
  Future<SentMessage> _sendAndExtract(
    Map<String, dynamic> payload,
    String defaultError, {
    void Function()? beforeSend,
    int? accountId,
    bool encryptedPayload = false,
    bool encryptionControl = false,
  }) async {
    final response = await _sendUserMessage(
      payload,
      accountId: accountId,
      encryptedPayload: encryptedPayload,
      encryptionControl: encryptionControl,
      beforeSend: beforeSend,
    );
    if (!response.isOk) {
      _throwSendError(response.payload, defaultError);
    }
    return SentMessage.fromResponse(response.payload);
  }

  Never _throwSendError(dynamic payload, String fallback) {
    final msg = (payload is Map)
        ? (payload['localizedMessage'] ?? payload['message'] ?? fallback)
        : fallback;
    throw Exception(msg.toString());
  }

  Map<String, dynamic>? _sentMessageMap(Packet response) {
    if (!response.isOk) return null;
    final data = response.payload;
    if (data is Map) {
      final msg = data['message'];
      if (msg is Map) return Map<String, dynamic>.from(msg);
    }
    return null;
  }

  // #***! not.ready значит сервер ещё готовит чат, повторяем
  Future<T> _sendWithNotReadyRetry<T>({
    required Map<String, dynamic> payload,
    required int maxAttempts,
    required Duration retryDelay,
    required T Function(Packet response) onResult,
    required T onExhausted,
    void Function()? beforeSend,
    bool encryptedPayload = false,
  }) async {
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final response = await _sendUserMessage(
          payload,
          encryptedPayload: encryptedPayload,
          beforeSend: beforeSend,
        );
        return onResult(response);
      } on PacketError catch (e) {
        if (!(e.errorKey?.contains('not.ready') ?? false)) {
          logger.w('msgSend rejected: key=${e.errorKey} msg=${e.message}');
          rethrow;
        }
        if (attempt == maxAttempts - 1) return onExhausted;
        await Future.delayed(retryDelay);
      }
    }
    return onExhausted;
  }

  Future<String> forwardMessage(
    int targetChatId,
    int sourceChatId,
    int messageId, {
    bool notify = true,
    int? scheduledTime,
    void Function()? beforeSend,
  }) async {
    final message = <String, dynamic>{
      'isLive': false,
      'detectShare': false,
      'elements': [],
      'attaches': [],
      'cid': -_nextCid(),
      'link': {
        'type': 'FORWARD',
        'chatId': sourceChatId,
        'messageId': messageId,
      },
    };
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {
      'chatId': targetChatId,
      'message': message,
      'notify': notify,
    };

    final sent = await _sendAndExtract(
      payload,
      'Ошибка пересылки',
      beforeSend: beforeSend,
    );
    return sent.id;
  }

  Future<Map<String, dynamic>> sendMessageCopy(
    int chatId,
    MessageCopy copy, {
    bool notify = true,
    int? scheduledTime,
    int? replyToMessageId,
    int? replySourceChatId,
    void Function()? beforeSend,
  }) async {
    final message = <String, dynamic>{
      'cid': -_nextCid(),
      if (copy.text.isNotEmpty) 'text': copy.text,
      'elements': copy.elements,
      'attaches': copy.wireAttaches,
    };
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final response = await _sendUserMessage({
      'chatId': chatId,
      'message': message,
      'notify': notify,
    }, beforeSend: beforeSend);
    final sent = _sentMessageMap(response);
    if (sent == null) _throwSendError(response.payload, 'Ошибка пересылки');
    return sent;
  }

  // #***! локальная копия чтоб пересланное появилось сразу
  static CachedMessage buildForwardMessage({
    required int myId,
    required int targetChatId,
    required int sourceChatId,
    required CachedMessage source,
    required String tempId,
    required int time,
    required String status,
    String? sourceChatName,
    String? sourceChatIconUrl,
    String? sourceChatType,
  }) {
    final srcPayload = source.payload;
    final srcLink = srcPayload?['link'];
    final isForwardedSource =
        srcLink is Map &&
        srcLink['type']?.toString().toUpperCase() == 'FORWARD' &&
        srcLink['message'] is Map;
    Map<String, dynamic> originalMsg;
    if (isForwardedSource) {
      originalMsg = Map<String, dynamic>.from(srcLink['message'] as Map);
    } else {
      final originalType = srcPayload?['type']?.toString() ?? sourceChatType;
      originalMsg = {
        'id': int.tryParse(source.id) ?? source.id,
        'type': ?originalType,
        'sender': source.senderId,
        'time': source.time,
        'text': source.text,
        'attaches': (srcPayload?['attaches'] as List?) ?? const [],
        'elements': (srcPayload?['elements'] as List?) ?? const [],
      };
    }
    final isChannelSource =
        originalMsg['type']?.toString().toUpperCase() == 'CHANNEL';
    final rawChannelName = isForwardedSource
        ? srcLink['chatName']
        : sourceChatName;
    final rawChannelIconUrl = isForwardedSource
        ? srcLink['chatIconUrl']
        : sourceChatIconUrl;
    final channelName = rawChannelName?.toString().trim();
    final channelIconUrl = rawChannelIconUrl?.toString().trim();
    final payload = <String, dynamic>{
      'elements': const [],
      'attaches': const [],
      'link': {
        'type': 'FORWARD',
        'chatId': sourceChatId,
        'messageId': int.tryParse(source.id) ?? source.id,
        'message': originalMsg,
        if (isChannelSource && channelName != null && channelName.isNotEmpty)
          'chatName': channelName,
        if (isChannelSource &&
            channelIconUrl != null &&
            channelIconUrl.isNotEmpty)
          'chatIconUrl': channelIconUrl,
      },
    };
    return CachedMessage(
      id: tempId,
      accountId: myId,
      chatId: targetChatId,
      senderId: myId,
      text: null,
      time: time,
      status: status,
      payload: payload,
      attachments: [ForwardedMessageAttachment.fromMap(payload)],
    );
  }

  // #***! меняем временный id на настоящий
  static CachedMessage reidentifyMessage(
    CachedMessage message,
    String newId, {
    String? status,
  }) => CachedMessage(
    id: newId,
    accountId: message.accountId,
    chatId: message.chatId,
    senderId: message.senderId,
    text: message.text,
    time: message.time,
    status: status ?? message.status,
    payload: message.payload,
    attachments: message.attachments,
    isControl: message.isControl,
    deleted: message.deleted,
    editHistory: message.editHistory,
    typingMs: message.typingMs,
  );

  static String forwardPreviewText(CachedMessage message) {
    final link = message.payload?['link'];
    if (link is Map && link['message'] is Map) {
      final original = link['message'] as Map;
      final text = original['text'];
      if (text is String && text.trim().isNotEmpty) return text;
    }
    return 'Пересланное сообщение';
  }

  // #***! ссылку шлём отдельно ради превью
  Future<bool> sendLinkMessage(int chatId, String url) async {
    final message = <String, dynamic>{
      'text': url,
      'cid': -_nextCid(),
      'elements': [
        {
          'type': 'LINK',
          'from': 0,
          'length': url.length,
          'attributes': {'url': url},
        },
      ],
      'attaches': [],
    };
    return _api.sendRequestOk(Opcode.msgSend, {
      'chatId': chatId,
      'message': message,
      'notify': true,
    });
  }

  static const Duration _delayedHorizon = Duration(days: 3650);

  // #***! отложенные сообщения
  Future<List<CachedMessage>> fetchDelayedMessages(
    int accountId,
    int chatId,
  ) async {
    await retryPendingScheduledDeletes(accountId, chatId);
    final payload = {
      'chatId': chatId,
      'forward': 0,
      'backwardTime': 0,
      'getChat': false,
      'from': DateTime.now().add(_delayedHorizon).millisecondsSinceEpoch,
      'itemType': 'DELAYED',
      'getMessages': true,
      'forwardTime': 0,
      'interactive': true,
      'backward': 150,
    };

    final response = await _api.sendRequest(Opcode.chatHistory, payload);
    if (!response.isOk) return [];

    final data = response.payload;
    if (data is! Map) return [];

    final messagesData = data['messages'];
    if (messagesData is! List) return [];

    final results = <CachedMessage>[];
    final seenIds = <String>{};
    for (final m in messagesData) {
      if (m is! Map) continue;
      final parsed = _parseMessage(
        m.cast<dynamic, dynamic>(),
        accountId,
        chatId,
      );
      if (parsed == null) continue;
      seenIds.add(parsed.id);
      final msg =
          parsed.e2ee == CachedMessage.e2eeNone &&
              _isEncryptedScheduledText(parsed)
          ? parsed.copyWith(e2ee: CachedMessage.e2eeText)
          : parsed;
      results.add(msg);
    }

    final prefix = '$accountId:$chatId:';
    _pendingScheduledDeletes.removeWhere(
      (key) =>
          key.startsWith(prefix) && !seenIds.contains(key.substring(prefix.length)),
    );

    results.sort(
      (a, b) => (a.delayedTimeToFire ?? a.time).compareTo(
        b.delayedTimeToFire ?? b.time,
      ),
    );

    return results;
  }

  Future<void> retryPendingScheduledDeletes(int accountId, int chatId) async {
    final prefix = '$accountId:$chatId:';
    final ids = [
      for (final key in _pendingScheduledDeletes)
        if (key.startsWith(prefix)) key.substring(prefix.length),
    ];
    if (ids.isEmpty) return;
    await deleteScheduledMessages(chatId, ids);
  }

  // #***! редактирование
  Future<SentMessage?> editMessage(
    int chatId,
    String messageId, {
    required String text,
    bool encryptedPayload = false,
    bool encryptionControl = false,
    List<Map<String, dynamic>> elements = const [],
    List<Map<String, dynamic>>? attachments,
  }) async {
    final id = int.tryParse(messageId);
    if (id == null) return null;

    final payload = <String, dynamic>{
      'messageId': id,
      'chatId': chatId,
      'elements': elements,
      'text': text,
      'attachments': ?attachments,
    };

    final response = await _sendUserMessage(
      payload,
      opcode: Opcode.msgEdit,
      encryptedPayload: encryptedPayload,
      encryptionControl: encryptionControl,
    );
    return response.isOk ? SentMessage.fromResponse(response.payload) : null;
  }

  Future<SentMessage?> editAttachments(
    int chatId,
    String messageId, {
    required List<Map<String, dynamic>> attachments,
  }) async {
    final id = int.tryParse(messageId);
    if (id == null) return null;
    final response = await _sendUserMessage({
      'chatId': chatId,
      'messageId': id,
      'attachments': attachments,
    }, opcode: Opcode.msgEdit);
    if (!response.isOk) {
      logger.w('editAttachments: ${response.payload}');
      return null;
    }
    return SentMessage.fromResponse(response.payload);
  }

  Future<bool> editScheduledMessage(
    int chatId,
    String messageId, {
    required String text,
    List<Map<String, dynamic>> elements = const [],
    List<Map<String, dynamic>>? attachments,
    bool encryptedPayload = false,
    bool encryptionControl = false,
    required int timeToFire,
    bool notifySender = true,
  }) async {
    final id = int.tryParse(messageId);
    if (id == null) return false;

    final payload = <String, dynamic>{
      'messageId': id,
      'chatId': chatId,
      'elements': elements,
      'text': text,
      'attachments': ?attachments,
      'delayedAttributes': {
        'timeToFire': timeToFire,
        'notifySender': notifySender,
      },
    };

    final response = await _sendUserMessage(
      payload,
      opcode: Opcode.msgEdit,
      encryptedPayload: encryptedPayload,
      encryptionControl: encryptionControl,
    );
    return response.isOk;
  }

  Future<bool> rescheduleMessage(
    int chatId,
    CachedMessage message, {
    required int timeToFire,
    bool? notifySender,
  }) {
    final rawElements = message.payload?['elements'];
    final elements = rawElements is List
        ? [
            for (final item in rawElements.whereType<Map>())
              Map<String, dynamic>.from(item),
          ]
        : const <Map<String, dynamic>>[];
    return editScheduledMessage(
      chatId,
      message.id,
      text: message.text ?? '',
      elements: elements,
      encryptedPayload: _isEncryptedScheduledText(message),
      timeToFire: timeToFire,
      notifySender: notifySender ?? message.delayedNotifySender,
    );
  }

  Future<bool> deleteScheduledMessages(
    int chatId,
    List<String> messageIds,
  ) async {
    final deleted = await deleteMessages(
      chatId,
      messageIds,
      forEveryone: true,
      itemType: 'DELAYED',
    );
    if (deleted) {
      final idSet = messageIds.toSet();
      _pendingScheduledDeletes.removeWhere((key) {
        final parts = key.split(':');
        return parts.length == 3 &&
            parts[1] == '$chatId' &&
            idSet.contains(parts[2]);
      });
    }
    return deleted;
  }

  bool canSendScheduledNow(CachedMessage message) {
    final link = message.payload?['link'];
    if (link is Map && link['type']?.toString().toUpperCase() == 'FORWARD') {
      final srcChatId = parseIntOrNull(link['chatId']);
      final srcMsgId = parseIntOrNull(link['messageId']);
      if (srcChatId != null && srcMsgId != null) return true;
    }
    if (_pollDraftFromMessage(message) != null) return true;
    if (_isEncryptedScheduledText(message)) return true;
    return MessageCopy.of(message) != null;
  }

  Future<bool> sendScheduledMessageNow(
    int accountId,
    int chatId,
    CachedMessage message, {
    bool notify = true,
  }) async {
    if (!canSendScheduledNow(message)) return false;
    final cleanupKey = _scheduledCleanupKey(accountId, chatId, message.id);
    if (!_pendingScheduledDeletes.contains(cleanupKey)) {
      final link = message.payload?['link'];
      final isReplyLink =
          link is Map && link['type']?.toString().toUpperCase() == 'REPLY';
      final replyId = isReplyLink ? parseIntOrNull(link['messageId']) : null;
      final replyChatId = isReplyLink ? parseIntOrNull(link['chatId']) : null;
      var sentOk = false;
      try {
        if (link is Map && link['type']?.toString().toUpperCase() == 'FORWARD') {
          final srcChatId = parseIntOrNull(link['chatId']);
          final srcMsgId = parseIntOrNull(link['messageId']);
          if (srcChatId == null || srcMsgId == null) return false;
          final forwardedId = await forwardMessage(
            chatId,
            srcChatId,
            srcMsgId,
            notify: notify,
          );
          sentOk = forwardedId.isNotEmpty;
        } else if (_pollDraftFromMessage(message) case final poll?) {
          final sent = await sendPollMessage(
            chatId,
            poll.title,
            poll.answers,
            multiple: poll.multiple,
            anonymous: poll.anonymous,
            canChangeAnswer: poll.canChangeAnswer,
            description: message.text,
            coverToken: poll.coverToken,
            notify: notify,
            replyToMessageId: replyId,
            replySourceChatId: replyChatId,
          );
          sentOk = sent != null;
        } else if (_isEncryptedScheduledText(message)) {
          final sent = await sendMessage(
            accountId,
            chatId,
            message.text ?? '',
            notify: notify,
            encryptedPayload: true,
            replyToMessageId: replyId,
            replySourceChatId: replyChatId,
          );
          sentOk = sent.id.isNotEmpty;
        } else {
          final copy = MessageCopy.of(message);
          if (copy == null) return false;
          final sent = await sendMessageCopy(
            chatId,
            copy,
            notify: notify,
            replyToMessageId: replyId,
            replySourceChatId: replyChatId,
          );
          sentOk = sent.isNotEmpty;
        }
      } catch (_) {
        return false;
      }
      if (!sentOk) return false;
      _pendingScheduledDeletes.add(cleanupKey);
    }
    var deleted = await deleteScheduledMessages(chatId, [message.id]);
    if (!deleted) {
      deleted = await deleteScheduledMessages(chatId, [message.id]);
    }
    if (!deleted) {
      _pendingScheduledDeletes.add(cleanupKey);
      return false;
    }
    _pendingScheduledDeletes.remove(cleanupKey);
    return true;
  }

  static ({
    String title,
    List<String> answers,
    bool multiple,
    bool anonymous,
    bool canChangeAnswer,
    String? coverToken,
  })? _pollDraftFromMessage(CachedMessage message) {
    final attaches = message.payload?['attaches'];
    if (attaches is! List) return null;
    Map<dynamic, dynamic>? pollMap;
    String? coverToken;
    for (final raw in attaches) {
      if (raw is! Map) continue;
      final type = raw['_type']?.toString().toUpperCase();
      if (type == 'POLL') pollMap = raw;
      if (type == 'PHOTO' && coverToken == null) {
        coverToken = raw['photoToken']?.toString();
      }
    }
    if (pollMap == null) return null;
    final title = pollMap['title']?.toString().trim() ?? '';
    final rawAnswers = pollMap['answers'];
    if (title.isEmpty || rawAnswers is! List) return null;
    final answers = <String>[];
    for (final item in rawAnswers) {
      if (item is Map) {
        final text = item['text']?.toString().trim() ?? '';
        if (text.isNotEmpty) answers.add(text);
      } else if (item is String && item.trim().isNotEmpty) {
        answers.add(item.trim());
      }
    }
    if (answers.isEmpty) return null;
    final settings = parseIntOrNull(pollMap['settings']) ?? 0;
    return (
      title: title,
      answers: answers,
      multiple: (settings & PollSettings.multiple) != 0,
      anonymous: (settings & PollSettings.anonymous) != 0,
      canChangeAnswer: (settings & PollSettings.canChangeAnswer) != 0,
      coverToken: coverToken,
    );
  }

  // #***! удаление, deleteForAll значит у всех
  Future<bool> deleteMessages(
    int chatId,
    List<String> messageIds, {
    bool forEveryone = false,
    String itemType = 'REGULAR',
  }) async {
    final ids = messageIds
        .map((id) => int.tryParse(id))
        .whereType<int>()
        .toList();
    if (ids.isEmpty) return false;

    final payload = {
      'messageIds': ids,
      'chatId': chatId,
      'forMe': !forEveryone,
      'itemType': itemType,
    };

    return _api.sendRequestOk(Opcode.msgDelete, payload);
  }

  // #***! поставить реакцию
  Future<({bool ok, Map<String, dynamic>? info})> setReaction(
    int chatId,
    String messageId,
    String emoji,
  ) async {
    final id = int.tryParse(messageId);
    if (id == null) return (ok: false, info: null);
    final response = await _api.sendRequest(Opcode.msgReaction, {
      'chatId': chatId,
      'messageId': id,
      'reaction': {'reactionType': 'EMOJI', 'id': emoji},
    });
    return _applyReactionResponse(chatId, messageId, response);
  }

  // #***! снять реакцию
  Future<({bool ok, Map<String, dynamic>? info})> cancelReaction(
    int chatId,
    String messageId,
  ) async {
    final id = int.tryParse(messageId);
    if (id == null) return (ok: false, info: null);
    final response = await _api.sendRequest(Opcode.msgCancelReaction, {
      'chatId': chatId,
      'messageId': id,
    });
    return _applyReactionResponse(chatId, messageId, response);
  }

  // #***! кто какую реакцию поставил
  Future<Map<int, String>> getDetailedReactions(
    int chatId,
    String messageId, {
    int count = 100,
  }) async {
    final id = int.tryParse(messageId);
    if (id == null) return const {};
    if (_api.state != SessionState.online) return const {};
    try {
      final response = await _api.sendRequest(Opcode.msgGetDetailedReactions, {
        'chatId': chatId,
        'messageId': id,
        'count': count,
      });
      if (!response.isOk) return const {};
      final payload = response.payload;
      if (payload is! Map) return const {};
      return _parseDetailedReactions(payload['reactions']);
    } catch (e) {
      logger.e('getDetailedReactions error: $e');
      return const {};
    }
  }

  static Map<int, String> _parseDetailedReactions(dynamic raw) {
    if (raw is! List) return const {};
    final result = <int, String>{};
    for (final entry in raw.whereType<Map>()) {
      final userId = entry['userId'];
      final reaction = entry['reaction'];
      if (userId is! int || reaction is! String || reaction.isEmpty) continue;
      result[userId] = reaction;
    }
    return result;
  }

  // #***! общий разбор ответа по реакциям
  Future<({bool ok, Map<String, dynamic>? info})> _applyReactionResponse(
    int chatId,
    String messageId,
    Packet response,
  ) async {
    if (!response.isOk) return (ok: false, info: null);
    final payload = response.payload;
    final info = payload is Map
        ? _normalizeReactionInfo(payload['reactionInfo'])
        : null;
    try {
      await _persistReaction(chatId, messageId, info);
    } catch (e) {
      logger.w('Реакция на $messageId не сохранилась: $e');
    }
    unawaited(chats.revealLocalReadAfterAction(_api, chatId));
    return (ok: true, info: info);
  }

  static Map<String, dynamic>? _normalizeReactionInfo(dynamic raw) {
    if (raw is! Map) return null;
    final rawCounters = raw['counters'];
    if (rawCounters is! List) return null;
    final counters = <Map<String, dynamic>>[];
    for (final c in rawCounters) {
      if (c is! Map) continue;
      final reaction = c['reaction']?.toString();
      if (reaction == null || reaction.isEmpty) continue;
      final count = c['count'];
      counters.add({'reaction': reaction, 'count': count is int ? count : 0});
    }
    if (counters.isEmpty) return null;
    final your = raw['yourReaction']?.toString();
    final total = raw['totalCount'];
    return {
      'counters': counters,
      if (your != null && your.isNotEmpty) 'yourReaction': your,
      'totalCount': total is int
          ? total
          : counters.fold<int>(0, (a, b) => a + (b['count'] as int)),
    };
  }

  // #***! новые реакции сохраняем в payload в базе
  Future<void> _persistReaction(
    int chatId,
    String messageId,
    Map<String, dynamic>? info,
  ) async {
    final accountId = await TokenStorage.getActiveAccountId();
    if (accountId == null) return;
    final existing = await AppDatabase.loadMessage(
      accountId,
      chatId,
      messageId,
    );
    if (existing == null) return;

    Map<String, dynamic> payloadMap;
    final raw = existing['payload'];
    if (raw is String && raw.isNotEmpty) {
      try {
        payloadMap = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {
        payloadMap = <String, dynamic>{};
      }
    } else {
      payloadMap = <String, dynamic>{};
    }

    if (info == null) {
      payloadMap.remove('reactionInfo');
    } else {
      payloadMap['reactionInfo'] = info;
    }

    final newRow = Map<String, dynamic>.from(existing);
    newRow['payload'] = jsonEncode(payloadMap);
    await AppDatabase.saveMessages([newRow]);
  }

  // #***! нажали кнопку инлайн клавиатуры
  Future<Map<String, dynamic>?> sendButtonCallback({
    required int chatId,
    required String messageId,
    required String callbackId,
    String? payload,
  }) async {
    final mid = int.tryParse(messageId);
    if (mid == null) return null;

    final request = {
      'chatId': chatId,
      'messageId': mid,
      'callbackId': callbackId,
      'payload': ?payload,
    };

    final response = await _api.sendRequest(Opcode.msgSendCallback, request);
    if (!response.isOk) return null;
    unawaited(chats.revealLocalReadAfterAction(_api, chatId));
    final data = response.payload;
    return data is Map ? Map<String, dynamic>.from(data) : null;
  }

  // #***! запрос расшифровки, результат придёт пушем
  Future<TranscriptionResult> requestTranscription(
    int chatId,
    int messageId,
    int mediaId,
  ) async {
    final payload = {
      'chatId': chatId,
      'messageId': messageId,
      'mediaId': mediaId,
    };

    final response = await _api.sendRequest(Opcode.audioTranscription, payload);
    if (!response.isOk) return TranscriptionResult(status: -1);

    final data = response.payload;
    if (data is! Map) return TranscriptionResult(status: -1);

    final transcriptionStatus = data['transcriptionStatus'] as int? ?? -1;
    if (transcriptionStatus == 1) {
      return TranscriptionResult(
        status: 1,
        text: data['transcription'] as String? ?? '',
      );
    }

    return TranscriptionResult(status: transcriptionStatus);
  }

  // #***! дальше пары запросить адрес и отправить, на каждый тип медиа
  Future<FileUploadInfo?> requestUploadUrl({
    int count = 1,
    void Function()? beforeSend,
  }) async {
    final payload = {'count': count};
    final response = await _api.sendRequest(
      Opcode.fileUpload,
      payload,
      beforeSend: beforeSend,
    );
    if (!response.isOk) return null;

    final data = response.payload;
    if (data is! Map) return null;

    final infoList = data['info'] as List?;
    if (infoList == null || infoList.isEmpty) return null;

    final info = infoList.first;
    if (info is! Map) return null;

    return FileUploadInfo(
      url: info['url'] as String? ?? '',
      fileId: info['fileId'] as int? ?? 0,
      token: info['token'] as String? ?? '',
    );
  }

  /// Returns the server-assigned message id, or null on failure. The id is
  /// required to later resolve a download URL — a message still carrying its
  /// local temp id resolves to messageId 0 and the server rejects it.
  Future<String?> sendFileMessage(
    int chatId,
    int fileId, {
    String? token,
    String? text,
    bool notify = true,
    int? scheduledTime,
    int maxAttempts = 20,
    Duration retryDelay = const Duration(seconds: 1),
    void Function()? beforeSend,
    bool encryptedPayload = false,
    int? replyToMessageId,
    int? replySourceChatId,
  }) async {
    final message = <String, dynamic>{
      'isLive': false,
      'detectShare': false,
      'elements': <dynamic>[],
      'cid': _nextCid(),
      'attaches': [
        if (token != null)
          {'_type': 'FILE', 'token': token}
        else
          {'_type': 'FILE', 'fileId': fileId},
      ],
    };
    if (text != null && text.isNotEmpty) message['text'] = text;
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    return _sendWithNotReadyRetry<String?>(
      payload: payload,
      maxAttempts: maxAttempts,
      retryDelay: retryDelay,
      onResult: (response) => _sentMessageMap(response)?['id']?.toString(),
      onExhausted: null,
      beforeSend: beforeSend,
      encryptedPayload: encryptedPayload,
    );
  }

  Future<String?> requestPhotoUploadUrl({
    int? type,
    void Function()? beforeSend,
  }) async {
    final response = await _api.sendRequest(Opcode.photoUpload, {
      'type': ?type,
      'count': 1,
    }, beforeSend: beforeSend);
    if (!response.isOk) return null;
    final data = response.payload;
    if (data is! Map) return null;
    return data['url'] as String?;
  }

  Future<Map<String, dynamic>?> sendPhotoMessage(
    int chatId,
    List<String> photoTokens, {
    String? caption,
    bool notify = true,
    int? scheduledTime,
    int maxAttempts = 20,
    Duration retryDelay = const Duration(seconds: 1),
    void Function()? beforeSend,
    int? replyToMessageId,
    int? replySourceChatId,
  }) async {
    final message = <String, dynamic>{
      'cid': -_nextCid(),
      'attaches': [
        for (final token in photoTokens)
          {'_type': 'PHOTO', 'photoToken': token},
      ],
    };
    if (caption != null && caption.isNotEmpty) message['text'] = caption;
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    return _sendWithNotReadyRetry<Map<String, dynamic>?>(
      payload: payload,
      maxAttempts: maxAttempts,
      retryDelay: retryDelay,
      onResult: _sentMessageMap,
      onExhausted: null,
      beforeSend: beforeSend,
    );
  }

  Future<VideoUploadInfo?> requestVideoUploadUrl({
    int type = 0,
    void Function()? beforeSend,
  }) async {
    final response = await _api.sendRequest(Opcode.videoUpload, {
      'uploaderType': 0,
      'type': type,
      'count': 1,
    }, beforeSend: beforeSend);
    if (!response.isOk) return null;

    final data = response.payload;
    if (data is! Map) return null;

    final infoList = data['info'] as List?;
    if (infoList == null || infoList.isEmpty) return null;

    final info = infoList.first;
    if (info is! Map) return null;

    return VideoUploadInfo(
      url: info['url'] as String? ?? '',
      videoId: info['videoId'] as int? ?? 0,
      token: info['token'] as String? ?? '',
    );
  }

  Future<Map<String, dynamic>?> sendVideoMessage(
    int chatId,
    String token, {
    String? caption,
    bool notify = true,
    int? scheduledTime,
    int maxAttempts = 30,
    Duration retryDelay = const Duration(seconds: 1),
    void Function()? beforeSend,
    int? replyToMessageId,
    int? replySourceChatId,
  }) async {
    final message = <String, dynamic>{
      'isLive': false,
      'detectShare': false,
      'elements': <dynamic>[],
      'cid': -_nextCid(),
      'attaches': [
        {'videoType': 0, '_type': 'VIDEO', 'token': token},
      ],
    };
    if (caption != null && caption.isNotEmpty) message['text'] = caption;
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    return _sendWithNotReadyRetry<Map<String, dynamic>?>(
      payload: payload,
      maxAttempts: maxAttempts,
      retryDelay: retryDelay,
      onResult: _sentMessageMap,
      onExhausted: null,
      beforeSend: beforeSend,
    );
  }

  Future<AudioUploadInfo?> requestAudioUploadUrl({
    void Function()? beforeSend,
  }) async {
    final response = await _api.sendRequest(Opcode.videoUpload, {
      'uploaderType': 1,
      'type': 2,
      'count': 1,
    }, beforeSend: beforeSend);
    if (!response.isOk) return null;

    final data = response.payload;
    if (data is! Map) return null;

    final infoList = data['info'] as List?;
    if (infoList == null || infoList.isEmpty) return null;

    final info = infoList.first;
    if (info is! Map) return null;

    return AudioUploadInfo(
      url: info['url'] as String? ?? '',
      audioId: info['videoId'] as int? ?? 0,
      token: info['token'] as String? ?? '',
    );
  }

  Future<Map<String, dynamic>?> sendAudioMessage(
    int chatId,
    String token, {
    required int duration,
    Uint8List? wave,
    SendFlags flags = SendFlags.standard,
    bool notify = true,
    int? scheduledTime,
    int maxAttempts = 30,
    Duration retryDelay = const Duration(seconds: 1),
    void Function()? beforeSend,
    int? replyToMessageId,
    int? replySourceChatId,
  }) async {
    final message = <String, dynamic>{
      'isLive': flags.isLive,
      'detectShare': flags.detectShare,
      'elements': <dynamic>[],
      'cid': -_nextCid(),
      'attaches': [
        {
          'duration': duration,
          '_type': 'AUDIO',
          'wave': (wave != null && wave.isNotEmpty) ? wave : Uint8List(80),
          'token': token,
        },
      ],
    };
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    return _sendWithNotReadyRetry<Map<String, dynamic>?>(
      payload: payload,
      maxAttempts: maxAttempts,
      retryDelay: retryDelay,
      onResult: _sentMessageMap,
      onExhausted: null,
      beforeSend: beforeSend,
    );
  }

  Future<VideoUploadInfo?> requestVideoNoteUploadUrl({
    void Function()? beforeSend,
  }) async {
    final response = await _api.sendRequest(Opcode.videoUpload, {
      'uploaderType': 1,
      'type': 1,
      'count': 1,
    }, beforeSend: beforeSend);
    if (!response.isOk) return null;

    final data = response.payload;
    if (data is! Map) return null;

    final infoList = data['info'] as List?;
    if (infoList == null || infoList.isEmpty) return null;

    final info = infoList.first;
    if (info is! Map) return null;

    return VideoUploadInfo(
      url: info['url'] as String? ?? '',
      videoId: info['videoId'] as int? ?? 0,
      token: info['token'] as String? ?? '',
    );
  }

  Future<Map<String, dynamic>?> sendVideoNoteMessage(
    int chatId,
    String token, {
    required int duration,
    Uint8List? wave,
    String? thumbhash,
    SendFlags flags = SendFlags.standard,
    bool notify = true,
    int? scheduledTime,
    int maxAttempts = 30,
    Duration retryDelay = const Duration(seconds: 1),
    void Function()? beforeSend,
    int? replyToMessageId,
    int? replySourceChatId,
  }) async {
    final message = <String, dynamic>{
      'isLive': flags.isLive,
      'detectShare': flags.detectShare,
      'elements': <dynamic>[],
      'cid': -_nextCid(),
      'attaches': [
        {
          'duration': duration,
          'videoType': 1,
          '_type': 'VIDEO',
          'wave': (wave != null && wave.isNotEmpty) ? wave : Uint8List(80),
          'token': token,
          if (thumbhash != null && thumbhash.isNotEmpty) 'thumbhash': thumbhash,
        },
      ],
    };
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    return _sendWithNotReadyRetry<Map<String, dynamic>?>(
      payload: payload,
      maxAttempts: maxAttempts,
      retryDelay: retryDelay,
      onResult: _sentMessageMap,
      onExhausted: null,
      beforeSend: beforeSend,
    );
  }

  Future<Map<String, dynamic>?> sendLocationMessage(
    int chatId,
    double latitude,
    double longitude, {
    double zoom = 15,
    bool notify = true,
    int? scheduledTime,
    void Function()? beforeSend,
    int? replyToMessageId,
    int? replySourceChatId,
  }) async {
    final message = <String, dynamic>{
      'cid': -_nextCid(),
      'attaches': [
        {
          '_type': 'LOCATION',
          'latitude': latitude,
          'longitude': longitude,
          'zoom': zoom,
        },
      ],
    };
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    final response = await _sendUserMessage(payload, beforeSend: beforeSend);
    return _sentMessageMap(response);
  }

  Future<Map<String, dynamic>?> sendContactMessage(
    int chatId,
    int contactId, {
    bool notify = true,
    int? scheduledTime,
    void Function()? beforeSend,
    int? replyToMessageId,
    int? replySourceChatId,
  }) async {
    final message = <String, dynamic>{
      'cid': -_nextCid(),
      'attaches': [
        {'_type': 'CONTACT', 'contactId': contactId},
      ],
    };
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    final response = await _sendUserMessage(payload, beforeSend: beforeSend);
    return _sentMessageMap(response);
  }

  Future<Map<String, dynamic>?> sendPollMessage(
    int chatId,
    String title,
    List<String> answers, {
    bool multiple = false,
    bool anonymous = false,
    bool canChangeAnswer = true,
    String? description,
    String? coverToken,
    bool notify = true,
    int? scheduledTime,
    void Function()? beforeSend,
    int? replyToMessageId,
    int? replySourceChatId,
  }) async {
    final settings =
        (anonymous ? PollSettings.anonymous : 0) |
        (multiple ? PollSettings.multiple : 0) |
        (canChangeAnswer ? PollSettings.canChangeAnswer : 0);
    final text = description?.trim() ?? '';
    final message = <String, dynamic>{
      if (text.isNotEmpty) 'text': text,
      'cid': -_nextCid(),
      'elements': const <dynamic>[],
      'attaches': [
        if (coverToken != null) {'_type': 'PHOTO', 'photoToken': coverToken},
        {
          '_type': 'POLL',
          'title': title,
          'answers': [
            for (final a in answers) {'text': a},
          ],
          'settings': settings,
        },
      ],
    };
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    final response = await _sendUserMessage(payload, beforeSend: beforeSend);
    return _sentMessageMap(response);
  }

  void sendTyping(int chatId, String type) {
    unawaited(() async {
      try {
        await _api.sendRequest(Opcode.msgTyping, {
          'chatId': chatId,
          'type': type,
        });
      } catch (_) {}
    }());
  }

  Future<Map<String, dynamic>?> sendStickerMessage(
    int chatId,
    int stickerId, {
    bool notify = true,
    int? scheduledTime,
    void Function()? beforeSend,
    int? replyToMessageId,
    int? replySourceChatId,
  }) async {
    final message = <String, dynamic>{
      'cid': -_nextCid(),
      'attaches': [
        {'_type': 'STICKER', 'stickerId': stickerId},
      ],
    };
    _linkReply(message, chatId, replyToMessageId, replySourceChatId);
    _applyDelayedAttributes(
      message,
      scheduledTime: scheduledTime,
      notifySender: notify,
    );
    final payload = {'chatId': chatId, 'message': message, 'notify': notify};

    final response = await _sendUserMessage(payload, beforeSend: beforeSend);
    return _sentMessageMap(response);
  }

  // #***! дальше ссылки и скачивание медиа по токенам
  Future<Uint8List?> downloadPhoto(String baseUrl, String photoToken) async {
    try {
      final response = await _api.sendRequest(Opcode.fileDownload, {
        'url': baseUrl,
        'token': photoToken,
      });

      if (!response.isOk) return null;
      final data = response.payload;
      if (data is! Map) return null;

      final content = data['content'];
      if (content is Uint8List) return content;
      if (content is List<int>) return Uint8List.fromList(content);
      return null;
    } catch (e) {
      return null;
    }
  }

  Future<String?> getPhotoUrl(String baseUrl, String photoToken) async {
    try {
      final response = await _api.sendRequest(Opcode.fileDownload, {
        'url': baseUrl,
        'token': photoToken,
      });

      if (!response.isOk) return null;
      final data = response.payload;
      if (data is! Map) return null;

      return data['content'] as String?;
    } catch (e) {
      return null;
    }
  }

  // #***! у видео несколько качеств, отдаём картой
  Future<Map<String, String>> getVideoSources({
    required String messageId,
    required int chatId,
    required String token,
    required int videoId,
  }) async {
    try {
      final response = await _api.sendRequest(Opcode.videoPlay, {
        'messageId': int.tryParse(messageId) ?? 0,
        'chatId': chatId,
        'token': token,
        'videoId': videoId,
      });
      if (!response.isOk) {
        logger.w('getVideoSources $videoId: ${response.payload}');
        return const {};
      }
      final data = response.payload;
      if (data is! Map) return const {};

      const mp4Keys = {
        'MP4_1080': '1080p',
        'MP4_720': '720p',
        'MP4_480': '480p',
        'MP4_360': '360p',
        'MP4_240': '240p',
        'MP4_144': '144p',
      };
      final sources = <String, String>{};
      for (final entry in mp4Keys.entries) {
        final url = data[entry.key];
        if (url is String && url.isNotEmpty) sources[entry.value] = url;
      }
      if (sources.isEmpty) {
        final hls = data['HLS'];
        if (hls is String && hls.isNotEmpty) sources['Авто'] = hls;
        final external = data['EXTERNAL'];
        if (external is String && external.isNotEmpty) {
          sources['Источник'] = external;
        }
      }
      if (sources.isEmpty) {
        logger.w('getVideoSources $videoId: сервер не отдал ссылок: $data');
      }
      return sources;
    } catch (e) {
      logger.w('getVideoSources $videoId: $e');
      return const {};
    }
  }

  Future<String?> getVideoUrl({
    required String messageId,
    required int chatId,
    required String token,
    required int videoId,
  }) async {
    final sources = await getVideoSources(
      messageId: messageId,
      chatId: chatId,
      token: token,
      videoId: videoId,
    );
    return sources.values.isEmpty ? null : sources.values.first;
  }

  static const List<String> _previewQualities = [
    '480p',
    '360p',
    '720p',
    '240p',
    '144p',
    '1080p',
  ];

  Future<String?> getVideoPreviewUrl({
    required String messageId,
    required int chatId,
    required String token,
    required int videoId,
  }) async {
    final sources = await getVideoSources(
      messageId: messageId,
      chatId: chatId,
      token: token,
      videoId: videoId,
    );
    for (final quality in _previewQualities) {
      final url = sources[quality];
      if (url != null) return url;
    }
    return null;
  }

  Future<Uint8List?> downloadVideo(String baseUrl, String videoToken) async {
    try {
      final response = await _api.sendRequest(Opcode.fileDownload, {
        'url': baseUrl,
        'token': videoToken,
      });

      if (!response.isOk) return null;
      final data = response.payload;
      if (data is! Map) return null;

      final content = data['content'];
      if (content is Uint8List) return content;
      if (content is List<int>) return Uint8List.fromList(content);
      return null;
    } catch (e) {
      return null;
    }
  }

  Future<Uint8List?> downloadFile(String baseUrl, String fileToken) async {
    try {
      final response = await _api.sendRequest(Opcode.fileDownload, {
        'url': baseUrl,
        'token': fileToken,
      });

      if (!response.isOk) return null;
      final data = response.payload;
      if (data is! Map) return null;

      final content = data['content'];
      if (content is Uint8List) return content;
      if (content is List<int>) return Uint8List.fromList(content);
      return null;
    } catch (e) {
      return null;
    }
  }

  Future<String?> getFileUrl({
    required String messageId,
    required int chatId,
    required int fileId,
  }) async {
    try {
      final response = await _api.sendRequest(Opcode.fileDownload, {
        'fileId': fileId,
        'chatId': chatId,
        'messageId': int.tryParse(messageId) ?? 0,
        'itemType': 'REGULAR',
      });

      if (!response.isOk) return null;
      final data = response.payload;
      if (data is! Map) return null;

      return data['url'] as String?;
    } catch (e) {
      return null;
    }
  }

  // #***! поиск контакта по id когда его нигде нет
  Future<String?> searchContactById(int contactId) async {
    final cached = ContactCache.get(contactId);
    if (cached != null) return cached;

    if (_api.state != SessionState.online) return null;

    try {
      final response = await _api.sendRequest(Opcode.contactInfo, {
        'contactIds': [contactId],
      });

      if (!response.isOk) return null;
      final data = response.payload;
      if (data is! Map) return null;

      final contacts = data['contacts'] as List?;
      if (contacts != null && contacts.isNotEmpty) {
        final contact = contacts.first;
        if (contact is Map) {
          final names = contact['names'] as List?;
          if (names != null && names.isNotEmpty) {
            final name = names.first;
            if (name is Map) {
              final firstName = name['firstName'] as String? ?? '';
              final lastName = name['lastName'] as String?;
              final fullName = lastName != null
                  ? '$firstName $lastName'
                  : firstName;
              ContactCache.put(contactId, fullName);

              final baseUrl = contact['baseUrl'] as String?;
              ContactCache.putAvatar(contactId, baseUrl);

              final rawOpts = contact['options'];
              if (rawOpts is List) {
                ContactCache.putOptions(
                  contactId,
                  rawOpts.whereType<String>().toSet(),
                );
              }

              chats.applyContactUpdate(contactId);
              return fullName;
            }
          }
        }
      }
    } catch (e) {
      logger.e('searchContactById error: $e');
    }
    return null;
  }

  // #***! догружаем недостающие имена перед отрисовкой
  Future<bool> ensureContactNames(Iterable<int> ids) async {
    final missing = ids
        .where((id) => id != 0 && ContactCache.get(id) == null)
        .toSet();
    if (missing.isEmpty) return false;
    if (_api.state != SessionState.online) return false;

    try {
      final response = await _api.sendRequest(Opcode.contactInfo, {
        'contactIds': missing.toList(),
      });

      if (!response.isOk) return false;
      final data = response.payload;
      if (data is! Map) return false;

      final contacts = data['contacts'];
      if (contacts is! List) return false;

      var resolvedAny = false;
      for (final raw in contacts.whereType<Map>()) {
        final id = raw['id'];
        if (id is! int) continue;

        final names = raw['names'];
        if (names is List && names.isNotEmpty) {
          final nameRaw = names.firstWhere(
            (n) => n is Map && n['type'] == 'ONEME',
            orElse: () => names.firstWhere((n) => n is Map, orElse: () => null),
          );
          if (nameRaw is Map) {
            final firstName = (nameRaw['firstName'] as String?) ?? '';
            final lastName = nameRaw['lastName'] as String?;
            final fullName = (lastName != null && lastName.isNotEmpty)
                ? '$firstName $lastName'
                : firstName;
            if (fullName.isNotEmpty) ContactCache.put(id, fullName);
          }
        }

        final baseUrl = raw['baseUrl'] as String?;
        if (baseUrl != null && baseUrl.isNotEmpty) {
          ContactCache.putAvatar(id, baseUrl);
        }

        final rawOpts = raw['options'];
        if (rawOpts is List) {
          ContactCache.putOptions(id, rawOpts.whereType<String>().toSet());
        }

        chats.applyContactUpdate(id);
        resolvedAny = true;
      }

      return resolvedAny;
    } catch (e) {
      logger.e('ensureContactNames error: $e');
      return false;
    }
  }
}

CachedMessage confirmEcho(CachedMessage local, CachedMessage confirmed) {
  final sealed = local.sealedText;
  if (sealed == null && local.e2ee == CachedMessage.e2eeNone) return confirmed;
  MessageDecryptionCache.instance.adopt(
    local.id,
    confirmed.id,
    accountId: confirmed.accountId,
    chatId: confirmed.chatId,
  );
  return confirmed.copyWith(sealedText: sealed, e2ee: local.e2ee);
}

@immutable
class SendFlags {
  const SendFlags({this.isLive = false, this.detectShare = false});

  factory SendFlags.fromPayload(Map<String, dynamic>? payload) => SendFlags(
    isLive: payload?['isLive'] == true,
    detectShare: payload?['detectShare'] == true,
  );

  static const SendFlags standard = SendFlags();

  final bool isLive;
  final bool detectShare;

  Map<String, dynamic> toPayload() => {
    'isLive': isLive,
    'detectShare': detectShare,
  };

  @override
  bool operator ==(Object other) =>
      other is SendFlags &&
      other.isLive == isLive &&
      other.detectShare == detectShare;

  @override
  int get hashCode => Object.hash(isLive, detectShare);
}
