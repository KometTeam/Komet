import 'dart:convert';
import 'dart:typed_data';

import '../core/utils/parse.dart';
import 'attachment.dart';

// #***! чья история, человека группы или канала
enum StoryOwnerType { user, chat, channel }

// #***! на проводе число, у нас enum
int _ownerTypeToInt(StoryOwnerType type) {
  switch (type) {
    case StoryOwnerType.user:
      return 0;
    case StoryOwnerType.chat:
      return 1;
    case StoryOwnerType.channel:
      return 2;
  }
}

StoryOwnerType _ownerTypeFromInt(Object? raw) {
  switch (parseIntOrNull(raw)) {
    case 1:
      return StoryOwnerType.chat;
    case 2:
      return StoryOwnerType.channel;
    default:
      return StoryOwnerType.user;
  }
}

// #***! сервер отдаёт то Map<String, dynamic> то просто Map
Map<String, dynamic> _asStringMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return const {};
}

// #***! владелец истории, он же ключ группировки в ленте
class StoryOwner {
  final int ownerId;
  final StoryOwnerType type;

  const StoryOwner({required this.ownerId, this.type = StoryOwnerType.user});

  bool get isUser => type == StoryOwnerType.user;

  static StoryOwner? fromMap(Object? raw) {
    final map = _asStringMap(raw);
    final id = parseIntOrNull(map['ownerId']);
    if (id == null || id == 0) return null;
    return StoryOwner(ownerId: id, type: _ownerTypeFromInt(map['type']));
  }

  Map<String, dynamic> toMap() => {
    'ownerId': ownerId,
    'type': _ownerTypeToInt(type),
  };

  // #***! сравниваем по значению иначе будут дубли
  @override
  bool operator ==(Object other) =>
      other is StoryOwner &&
      other.ownerId == ownerId &&
      other.type == type;

  @override
  int get hashCode => Object.hash(ownerId, type);
}

// #***! наша реакция, эмодзи или стикер
class StoryReaction {
  final int reactionType; // 0 = emoji, 1 = sticker
  final String id;

  const StoryReaction({this.reactionType = 0, required this.id});

  bool get isSticker => reactionType == 1;

  static StoryReaction? fromMap(Object? raw) {
    final map = _asStringMap(raw);
    final id = map['id']?.toString();
    if (id == null || id.isEmpty) return null;
    return StoryReaction(
      reactionType: parseIntOrNull(map['reactionType']) ?? 0,
      id: id,
    );
  }

  Map<String, dynamic> toMap() => {'reactionType': reactionType, 'id': id};
}

enum StoryViewersFilter { all, reacted }

class StoryViewer {
  final int userId;
  final StoryReaction? reaction;

  const StoryViewer({required this.userId, this.reaction});

  static StoryViewer? fromMap(Object? raw) {
    final map = _asStringMap(raw);
    final userId = parseIntOrNull(map['userId']);
    if (userId == null || userId == 0) return null;
    return StoryViewer(
      userId: userId,
      reaction: StoryReaction.fromMap(map['reaction']),
    );
  }
}

class StoryViewersPage {
  final List<StoryViewer> viewers;
  final int nextMarker;

  const StoryViewersPage({this.viewers = const [], this.nextMarker = 0});

  factory StoryViewersPage.fromMap(Object? raw) {
    final map = _asStringMap(raw);
    final rawViewers = map['storyDetailedStats'];
    return StoryViewersPage(
      viewers: [
        if (rawViewers is List)
          for (final item in rawViewers) ?StoryViewer.fromMap(item),
      ],
      nextMarker: parseIntOrNull(map['marker']) ?? 0,
    );
  }
}

// #***! медиа истории, url у фото и видео по разному зовутся
class StoryMedia {
  final AttachmentType type;
  final String? url;
  final String? thumbnailUrl;
  final String? previewData;
  final Uint8List? thumbhash;
  final int? width;
  final int? height;
  final int? durationMs;

  const StoryMedia({
    required this.type,
    this.url,
    this.thumbnailUrl,
    this.previewData,
    this.thumbhash,
    this.width,
    this.height,
    this.durationMs,
  });

  static Uint8List? _thumbhashOf(Object? raw) {
    if (raw is Uint8List) return raw.isEmpty ? null : raw;
    if (raw is List) {
      final bytes = raw.whereType<int>().toList();
      return bytes.isEmpty ? null : Uint8List.fromList(bytes);
    }
    if (raw is String && raw.isNotEmpty) {
      try {
        return base64Decode(raw);
      } catch (_) {}
    }
    return null;
  }

  // #***! видео и фото рисуют разные виджеты
  bool get isVideo => type == AttachmentType.video;
  bool get isPhoto => type == AttachmentType.photo;

  // #***! 9:16 по умолчанию, размеры приходят не всегда
  double get aspectRatio {
    final w = width ?? 0;
    final h = height ?? 0;
    if (w <= 0 || h <= 0) return 9 / 16;
    return w / h;
  }

  // #***! разбор по _type, у фото и видео свои url
  static StoryMedia? fromMap(Object? raw) {
    final map = _asStringMap(raw);
    final typeStr = (map['_type'] as String? ?? '').toUpperCase();
    final previewData = decodeAttachPreview(map['previewData']);
    final thumbhash = _thumbhashOf(map['thumbhash']);
    final width = parseIntOrNull(map['width']);
    final height = parseIntOrNull(map['height']);
    switch (typeStr) {
      case 'PHOTO':
        final url =
            (map['photoUrl'] ?? map['baseUrl'] ?? map['url'])?.toString();
        return StoryMedia(
          type: AttachmentType.photo,
          url: url,
          previewData: previewData,
          thumbhash: thumbhash,
          width: width,
          height: height,
        );
      case 'VIDEO':
        final url =
            (map['MP4_1080'] ??
                    map['mp4Url'] ??
                    map['videoUrl'] ??
                    map['baseUrl'])
                ?.toString();
        return StoryMedia(
          type: AttachmentType.video,
          url: url,
          thumbnailUrl: map['thumbnail']?.toString(),
          previewData: previewData,
          thumbhash: thumbhash,
          width: width,
          height: height,
          durationMs: parseIntOrNull(map['duration']),
        );
      default:
        return StoryMedia(
          type: AttachmentType.unknown,
          previewData: previewData,
          thumbhash: thumbhash,
          width: width,
          height: height,
        );
    }
  }

  // #***! обратно для локального кэша
  String get _typeName {
    switch (type) {
      case AttachmentType.photo:
        return 'PHOTO';
      case AttachmentType.video:
        return 'VIDEO';
      default:
        return 'UNKNOWN';
    }
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      '_type': _typeName,
      if (previewData != null) 'previewData': previewData,
      if (thumbhash != null) 'thumbhash': base64Encode(thumbhash!),
      if (width != null) 'width': width,
      if (height != null) 'height': height,
    };
    if (isVideo) {
      if (url != null) map['mp4Url'] = url;
      if (thumbnailUrl != null) map['thumbnail'] = thumbnailUrl;
      if (durationMs != null) map['duration'] = durationMs;
    } else {
      if (url != null) map['photoUrl'] = url;
    }
    return map;
  }
}

// #***! одна история
class Story {
  final int id;
  final int cid;
  final StoryOwner owner;
  final int settings;
  final int time;
  final int updateTime;
  final int expiration;
  final StoryMedia? media;
  final StoryReaction? reaction;
  final int version;
  final int? viewsCount;
  final int? reactionsCount;

  const Story({
    required this.id,
    required this.owner,
    this.cid = 0,
    this.settings = 0,
    this.time = 0,
    this.updateTime = 0,
    this.expiration = 0,
    this.media,
    this.reaction,
    this.version = 0,
    this.viewsCount,
    this.reactionsCount,
  });

  static const int _reactionsOff = 4;
  static const int _repliesOff = 8;
  static const int _profileOff = 16;
  static const int _hideAuthorOff = 32;
  static const int _savingOff = 64;
  static const int _complaintsOff = 128;

  bool _allows(int bit) => settings & bit == 0;
  bool get allowsReactions => _allows(_reactionsOff);
  bool get allowsReplies => owner.isUser && _allows(_repliesOff);
  bool get allowsProfile => owner.isUser && _allows(_profileOff);
  bool get allowsHidingAuthor => owner.isUser && _allows(_hideAuthorOff);
  bool get allowsSaving => _allows(_savingOff);
  bool get allowsComplaints => _allows(_complaintsOff);

  bool get liked => reaction != null;

  bool expiredAt(int nowMs) {
    if (expiration <= 0 || time <= 0) return false;
    final timeMs = time < 1000000000000 ? time * 1000 : time;
    return nowMs >= timeMs + expiration;
  }

  // #***! локально меняется только реакция
  Story copyWith({StoryReaction? reaction, bool clearReaction = false}) {
    return Story(
      id: id,
      cid: cid,
      owner: owner,
      settings: settings,
      time: time,
      updateTime: updateTime,
      expiration: expiration,
      media: media,
      reaction: clearReaction ? null : (reaction ?? this.reaction),
      version: version,
      viewsCount: viewsCount,
      reactionsCount: reactionsCount,
    );
  }

  // #***! нет владельца, выкидываем
  static Story? fromMap(Object? raw) {
    final map = _asStringMap(raw);
    final owner = StoryOwner.fromMap(map['owner']);
    if (owner == null) return null;
    return Story(
      id: parseIntOrNull(map['id']) ?? 0,
      cid: parseIntOrNull(map['cid']) ?? 0,
      owner: owner,
      settings: parseIntOrNull(map['settings']) ?? 0,
      time: parseIntOrNull(map['time']) ?? 0,
      updateTime: parseIntOrNull(map['updateTime']) ?? 0,
      expiration: parseIntOrNull(map['expiration']) ?? 0,
      media: StoryMedia.fromMap(map['media']),
      reaction: StoryReaction.fromMap(map['reaction']),
      version: parseIntOrNull(map['version']) ?? 0,
      viewsCount: parseIntOrNull(map['viewsCount']),
      reactionsCount: parseIntOrNull(map['reactionsCount']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'cid': cid,
    'owner': owner.toMap(),
    'settings': settings,
    'time': time,
    'updateTime': updateTime,
    'expiration': expiration,
    if (media != null) 'media': media!.toJson(),
    if (reaction != null) 'reaction': reaction!.toMap(),
    if (version != 0) 'version': version,
    'viewsCount': ?viewsCount,
    'reactionsCount': ?reactionsCount,
  };
}

// #***! шапка ленты, сколько всего и сколько прочли
class StoryPreview {
  final StoryOwner owner;
  final int updateTime;
  final int totalCount;
  final int readCount;
  final int lastStoryExpirationTime;

  const StoryPreview({
    required this.owner,
    this.updateTime = 0,
    this.totalCount = 0,
    this.readCount = 0,
    this.lastStoryExpirationTime = 0,
  });

  // #***! по непрочитанным рисуется кольцо вокруг аватарки
  int get unreadCount {
    final diff = totalCount - readCount;
    return diff < 0 ? 0 : diff;
  }

  bool get hasUnread => unreadCount > 0;

  bool get isEmpty => totalCount <= 0;

  // #***! прочтение отмечаем сразу не дожидаясь сервера
  StoryPreview copyWith({int? readCount, int? totalCount}) => StoryPreview(
    owner: owner,
    updateTime: updateTime,
    totalCount: totalCount ?? this.totalCount,
    readCount: readCount ?? this.readCount,
    lastStoryExpirationTime: lastStoryExpirationTime,
  );

  static StoryPreview? fromMap(Object? raw) {
    final map = _asStringMap(raw);
    final owner = StoryOwner.fromMap(map['owner']);
    if (owner == null) return null;
    return StoryPreview(
      owner: owner,
      updateTime: parseIntOrNull(map['updateTime']) ?? 0,
      totalCount: parseIntOrNull(map['totalCount']) ?? 0,
      readCount: parseIntOrNull(map['readCount']) ?? 0,
      lastStoryExpirationTime:
          parseIntOrNull(map['lastStoryExpirationTime']) ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'owner': owner.toMap(),
    'updateTime': updateTime,
    'totalCount': totalCount,
    'readCount': readCount,
    'lastStoryExpirationTime': lastStoryExpirationTime,
  };
}

// #***! все истории владельца, листаются свайпом
class PeerStories {
  final StoryOwner owner;
  final List<Story> stories;

  const PeerStories({required this.owner, this.stories = const []});

  static PeerStories? fromMap(Object? raw) {
    final map = _asStringMap(raw);
    final owner = StoryOwner.fromMap(map['owner']);
    if (owner == null) return null;
    final rawStories = map['stories'];
    final stories = <Story>[];
    if (rawStories is List) {
      for (final s in rawStories) {
        final story = Story.fromMap(s);
        if (story != null) stories.add(story);
      }
    }
    return PeerStories(owner: owner, stories: stories);
  }
}
