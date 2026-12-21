import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/config/komet_settings.dart';
import '../../core/protocol/opcode_map.dart';
import '../../core/protocol/packet.dart';
import '../../core/storage/app_database.dart';
import '../../core/storage/token_storage.dart';
import '../../core/utils/logger.dart';
import '../../models/story.dart';
import '../api.dart';

// #***! истории, лента колец и публикация
/// Работа с «Историями»: лента-кольца, полные истории владельца, отметка
/// просмотра и реакции. Кэшируется в SQLite (превью, полные истории и позиция
/// просмотра) — переживает перезапуск; истёкшие кольца отсеиваются при загрузке.
class StoriesModule {
  StoriesModule(this._api);

  static const _previewsKey = 'stories_previews';
  static const _peersKey = 'stories_peers';
  static const _progressKey = 'stories_progress';
  static const _hiddenAuthorsKey = 'stories_hidden_authors';
  static const _quietViewsKey = 'stories_quiet_views';
  static const Duration _quietViewFallbackTtl = Duration(hours: 48);

  final Api _api;

  // #***! две карты, превью для колец и сами истории
  final Map<int, StoryPreview> _previews = {};
  final Map<int, List<Story>> _peerStories = {};

  /// ownerId → storyId, на котором пользователь остановил просмотр.
  final Map<int, int> _lastViewed = {};

  final Set<int> _hiddenAuthors = {};

  final Map<int, Map<int, int>> _quietViews = {};

  bool isAuthorHidden(int ownerId) => _hiddenAuthors.contains(ownerId);

  int? _accountId;

  StreamSubscription<Packet>? _pushSub;

  // #***! бампается на любое изменение, лента подписана
  /// Бампается при любом изменении лент/историй — UI слушает и перечитывает.
  final ValueNotifier<int> storiesChanged = ValueNotifier<int>(0);

  void _bump() => storiesChanged.value++;

  Future<int?> _acc() async {
    _accountId ??= await TokenStorage.getActiveAccountId();
    return _accountId;
  }

  int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  // #***! время то в секундах то в мс, приводим
  int _normMs(int t) => t <= 0
      ? 0
      : (t < 1000000000000 ? t * 1000 : t);

  // ── Кэш (SQLite) ───────────────────────────────────────────────────────

  // #***! кэш из базы рисуется сразу, истёкшие кольца выкидываем
  /// Загружает кэш из БД (превью/истории/позиции) и показывает мгновенно,
  /// до сетевого ответа. Истёкшие кольца отбрасываются.
  Future<void> loadCache() async {
    final acc = await _acc();
    if (acc == null) return;
    try {
      final rawPreviews = await AppDatabase.getSyncValue(acc, _previewsKey);
      if (rawPreviews != null && rawPreviews.isNotEmpty) {
        final list = jsonDecode(rawPreviews);
        final now = _nowMs();
        if (list is List) {
          for (final raw in list) {
            final preview = StoryPreview.fromMap(raw);
            if (preview == null || preview.isEmpty) continue;
            final exp = _normMs(preview.lastStoryExpirationTime);
            if (exp != 0 && exp < now) continue;
            // #***! putIfAbsent а не присвоение, сеть могла ответить раньше и там свежее
            // Не затираем уже загруженные из сети (более свежие) кольца.
            _previews.putIfAbsent(preview.owner.ownerId, () => preview);
          }
        }
      }

      final rawPeers = await AppDatabase.getSyncValue(acc, _peersKey);
      if (rawPeers != null && rawPeers.isNotEmpty) {
        final map = jsonDecode(rawPeers);
        if (map is Map) {
          map.forEach((key, value) {
            final ownerId = int.tryParse(key.toString());
            if (ownerId == null || value is! List) return;
            if (!_previews.containsKey(ownerId)) return;
            if (_peerStories.containsKey(ownerId)) return;
            final stories = <Story>[];
            for (final s in value) {
              final story = Story.fromMap(s);
              if (story != null) stories.add(story);
            }
            if (stories.isNotEmpty) _peerStories[ownerId] = stories;
          });
        }
      }

      final rawProgress = await AppDatabase.getSyncValue(acc, _progressKey);
      if (rawProgress != null && rawProgress.isNotEmpty) {
        final map = jsonDecode(rawProgress);
        if (map is Map) {
          map.forEach((key, value) {
            final ownerId = int.tryParse(key.toString());
            final storyId = value is int ? value : int.tryParse('$value');
            if (ownerId != null && storyId != null) {
              _lastViewed.putIfAbsent(ownerId, () => storyId);
            }
          });
        }
      }

      final rawHidden = await AppDatabase.getSyncValue(acc, _hiddenAuthorsKey);
      if (rawHidden != null && rawHidden.isNotEmpty) {
        final list = jsonDecode(rawHidden);
        if (list is List) _hiddenAuthors.addAll(list.whereType<int>());
      }

      final rawQuiet = await AppDatabase.getSyncValue(acc, _quietViewsKey);
      if (rawQuiet != null && rawQuiet.isNotEmpty) {
        _restoreQuietViews(jsonDecode(rawQuiet));
      }
      _bump();
    } catch (e) {
      logger.w('StoriesModule.loadCache: $e');
    }
  }

  Future<void> _persistHiddenAuthors() async {
    final acc = await _acc();
    if (acc == null) return;
    await AppDatabase.setSyncValue(
      acc,
      _hiddenAuthorsKey,
      jsonEncode(_hiddenAuthors.toList()),
    );
  }

  // #***! три ключа в sync_state, кольца истории и позиции
  Future<void> _persistPreviews() async {
    final acc = await _acc();
    if (acc == null) return;
    final list = _previews.values.map((p) => p.toJson()).toList();
    await AppDatabase.setSyncValue(acc, _previewsKey, jsonEncode(list));
  }

  Future<void> _persistPeers() async {
    final acc = await _acc();
    if (acc == null) return;
    final map = <String, dynamic>{};
    _peerStories.forEach((ownerId, stories) {
      if (!_previews.containsKey(ownerId)) return;
      map['$ownerId'] = stories.map((s) => s.toJson()).toList();
    });
    await AppDatabase.setSyncValue(acc, _peersKey, jsonEncode(map));
  }

  void _restoreQuietViews(Object? decoded) {
    if (decoded is! Map) return;
    final now = _nowMs();
    decoded.forEach((ownerKey, stories) {
      final ownerId = int.tryParse('$ownerKey');
      if (ownerId == null || stories is! Map) return;
      final views = _quietViews[ownerId] ??= {};
      stories.forEach((storyKey, expiresAt) {
        final storyId = int.tryParse('$storyKey');
        final until = expiresAt is int ? expiresAt : int.tryParse('$expiresAt');
        if (storyId == null || until == null || until < now) return;
        views.putIfAbsent(storyId, () => until);
      });
      if (views.isEmpty) _quietViews.remove(ownerId);
    });
  }

  Future<void> _persistQuietViews() async {
    final acc = await _acc();
    if (acc == null) return;
    final now = _nowMs();
    final map = <String, Map<String, int>>{};
    _quietViews.forEach((ownerId, views) {
      views.removeWhere((_, until) => until < now);
      if (views.isEmpty) return;
      map['$ownerId'] = {
        for (final entry in views.entries) '${entry.key}': entry.value,
      };
    });
    _quietViews.removeWhere((_, views) => views.isEmpty);
    await AppDatabase.setSyncValue(acc, _quietViewsKey, jsonEncode(map));
  }

  Future<void> _persistProgress() async {
    final acc = await _acc();
    if (acc == null) return;
    final map = <String, int>{};
    _lastViewed.forEach((ownerId, storyId) => map['$ownerId'] = storyId);
    await AppDatabase.setSyncValue(acc, _progressKey, jsonEncode(map));
  }

  // ── Позиция просмотра ──────────────────────────────────────────────────

  // #***! позиция просмотра, с какой истории продолжить
  /// Запоминает, что у [ownerId] пользователь остановился на [storyId].
  void setLastViewed(int ownerId, int storyId) {
    if (storyId == 0 || _lastViewed[ownerId] == storyId) return;
    _lastViewed[ownerId] = storyId;
    unawaited(_persistProgress());
  }

  int? lastViewedStoryId(int ownerId) => _lastViewed[ownerId];

  void clearLastViewed(int ownerId) {
    if (_lastViewed.remove(ownerId) == null) return;
    unawaited(_persistProgress());
  }

  // #***! порядок колец, сначала непрочитанные потом по свежести
  /// Кольца-превью, отсортированные: сначала непрочитанные, затем по времени.
  List<StoryPreview> get previews {
    final list = _previews.values
        .where((p) => !p.isEmpty)
        .map(_withQuietViews)
        .toList();
    list.sort((a, b) {
      if (a.hasUnread != b.hasUnread) return a.hasUnread ? -1 : 1;
      return b.updateTime.compareTo(a.updateTime);
    });
    return list;
  }

  bool get hasAny => previews.isNotEmpty;

  StoryPreview? previewFor(int ownerId) {
    final preview = _previews[ownerId];
    return preview == null ? null : _withQuietViews(preview);
  }

  StoryPreview _withQuietViews(StoryPreview preview) {
    final views = _quietViews[preview.owner.ownerId];
    if (views == null || views.isEmpty) return preview;
    final stories = _peerStories[preview.owner.ownerId];
    final int read;
    if (stories == null) {
      final now = _nowMs();
      read =
          preview.readCount +
          views.values.where((until) => until >= now).length;
    } else {
      var prefix = math.min(preview.readCount, stories.length);
      while (prefix < stories.length && views.containsKey(stories[prefix].id)) {
        prefix++;
      }
      read = prefix;
    }
    final capped = math.min(read, preview.totalCount);
    if (capped <= preview.readCount) return preview;
    return preview.copyWith(readCount: capped);
  }

  // #***! превью чужих владельцев, отдельно от ленты
  final Map<int, StoryPreview> _peerPreviews = {};
  // #***! _requestedOwners чтоб не спрашивать про одного дважды
  final Set<int> _requestedOwners = {};

  static const int _ownersChunk = 20;

  StoryPreview? previewOf(int ownerId) {
    final feed = _previews[ownerId];
    if (feed != null) return feed.isEmpty ? null : _withQuietViews(feed);
    final peer = _peerPreviews[ownerId];
    return (peer == null || peer.isEmpty) ? null : _withQuietViews(peer);
  }

  // #***! пачками по 20, silent потому что фон
  Future<void> loadOwnersPreviews(List<int> ownerIds) async {
    if (_api.state != SessionState.online) return;
    final missing = ownerIds
        .where((id) => id > 0 && !_requestedOwners.contains(id))
        .toSet()
        .toList();
    if (missing.isEmpty) return;
    _requestedOwners.addAll(missing);

    var changed = false;
    for (var i = 0; i < missing.length; i += _ownersChunk) {
      final end = i + _ownersChunk > missing.length
          ? missing.length
          : i + _ownersChunk;
      final chunk = missing.sublist(i, end);
      try {
        final packet = await _api.sendRequest(Opcode.storiesGetByOwner, {
          'owners': [
            for (final id in chunk) StoryOwner(ownerId: id).toMap(),
          ],
        }, silent: true);
        if (packet.isError) continue;
        if (_applyOwnerPayload(packet.payload, chunk)) changed = true;
      } catch (e) {
        logger.w('StoriesModule.loadOwnersPreviews: $e');
      }
    }
    if (changed) _bump();
  }

  // #***! сервер не вернул владельца, считаем что историй нет
  bool _applyOwnerPayload(Object? data, List<int> requested) {
    if (data is! Map) return false;
    var changed = false;
    final seen = <int>{};
    final rawPreviews = data['storiesPreviews'];
    if (rawPreviews is List) {
      for (final raw in rawPreviews) {
        final preview = StoryPreview.fromMap(raw);
        if (preview == null) continue;
        final id = preview.owner.ownerId;
        seen.add(id);
        if (preview.isEmpty) {
          _peerPreviews.remove(id);
        } else {
          _peerPreviews[id] = preview;
        }
        _refreshPreview(preview);
        changed = true;
      }
    }
    for (final id in requested) {
      if (!seen.contains(id) && _peerPreviews.remove(id) != null) changed = true;
    }
    final rawPeers = data['peerStories'];
    if (rawPeers is List) {
      for (final raw in rawPeers) {
        final peer = PeerStories.fromMap(raw);
        if (peer == null) continue;
        _setPeerStories(peer.owner.ownerId, peer.stories);
        changed = true;
      }
    }
    return changed;
  }

  List<Story>? cachedStories(int ownerId) => _peerStories[ownerId];

  void _setPeerStories(int ownerId, List<Story> stories) {
    _peerStories[ownerId] = stories;
    final views = _quietViews[ownerId];
    if (views == null) return;
    final alive = {for (final story in stories) story.id};
    final before = views.length;
    views.removeWhere((storyId, _) => !alive.contains(storyId));
    if (views.isEmpty) _quietViews.remove(ownerId);
    if (views.length != before) unawaited(_persistQuietViews());
  }

  // #***! пуш об изменении колец
  /// Подписка на серверные пуши обновления колец (NOTIF_STORIES_UPDATE).
  void attach() {
    _pushSub ??= _api.pushStream
        .where((p) => p.opcode == Opcode.notifStoriesUpdate)
        .listen(_onPush);
  }

  void _onPush(Packet packet) {
    final payload = packet.payload;
    if (payload is! Map) return;
    final preview = StoryPreview.fromMap(payload['storiesPreview']);
    if (preview == null) return;
    _applyPreview(preview);
    _bump();
    unawaited(_persistPreviews());
  }

  // #***! обновляем кольцо только если оно в ленте, иначе лента разрастётся
  void _refreshPreview(StoryPreview preview) {
    if (!_previews.containsKey(preview.owner.ownerId)) return;
    _applyPreview(preview);
  }

  // #***! пустое кольцо значит истории кончились
  void _applyPreview(StoryPreview preview) {
    if (preview.isEmpty || _hiddenAuthors.contains(preview.owner.ownerId)) {
      _previews.remove(preview.owner.ownerId);
      _peerStories.remove(preview.owner.ownerId);
    } else {
      _previews[preview.owner.ownerId] = preview;
    }
  }

  // #***! первая страница, список колец заменяем целиком
  /// Первая страница ленты историй. Возвращает false при ошибке/оффлайне.
  Future<bool> loadFeed({int count = 20}) async {
    if (_api.state != SessionState.online) return false;
    try {
      final packet = await _api.sendRequest(Opcode.storiesList, {
        'cursor': '',
        'count': count,
      });
      throwIfPacketError(packet);
      final data = packet.payload;
      if (data is! Map) return false;
      final rawPreviews = data['storiesPreviews'];
      if (rawPreviews is List) {
        _previews.clear();
        for (final raw in rawPreviews) {
          final preview = StoryPreview.fromMap(raw);
          if (preview != null) _applyPreview(preview);
        }
      }
      _bump();
      unawaited(_persistPreviews());
      return true;
    } catch (e) {
      logger.w('StoriesModule.loadFeed: $e');
      return false;
    }
  }

  // #***! полные истории владельца, зовётся при открытии кольца
  /// Полные истории владельца. Обновляет кэш и кольцо, возвращает список.
  Future<List<Story>> getByOwner(StoryOwner owner) async {
    if (_api.state != SessionState.online) {
      return _peerStories[owner.ownerId] ?? const [];
    }
    try {
      final packet = await _api.sendRequest(Opcode.storiesGetByOwner, {
        'owners': [owner.toMap()],
      });
      throwIfPacketError(packet);
      final data = packet.payload;
      if (data is! Map) return _peerStories[owner.ownerId] ?? const [];

      final rawPreviews = data['storiesPreviews'];
      if (rawPreviews is List) {
        for (final raw in rawPreviews) {
          final preview = StoryPreview.fromMap(raw);
          if (preview != null) _refreshPreview(preview);
        }
      }

      final rawPeers = data['peerStories'];
      List<Story> result = const [];
      if (rawPeers is List) {
        for (final raw in rawPeers) {
          final peer = PeerStories.fromMap(raw);
          if (peer == null) continue;
          _setPeerStories(peer.owner.ownerId, peer.stories);
          if (peer.owner.ownerId == owner.ownerId) result = peer.stories;
        }
      }
      _bump();
      unawaited(_persistPreviews());
      unawaited(_persistPeers());
      return result;
    } catch (e) {
      logger.w('StoriesModule.getByOwner: $e');
      return _peerStories[owner.ownerId] ?? const [];
    }
  }

  // #***! превью владельца для профиля
  Future<StoryPreview?> loadOwnerPreview(StoryOwner owner) async {
    final cached = _previews[owner.ownerId];
    if (_api.state != SessionState.online) return cached;
    try {
      final packet = await _api.sendRequest(Opcode.storiesGetByOwner, {
        'owners': [owner.toMap()],
      });
      throwIfPacketError(packet);
      final data = packet.payload;
      if (data is! Map) return cached;

      _applyOwnerPayload(data, [owner.ownerId]);
      _requestedOwners.add(owner.ownerId);
      final own = previewOf(owner.ownerId);

      _bump();
      unawaited(_persistPreviews());
      unawaited(_persistPeers());
      return own;
    } catch (e) {
      logger.w('StoriesModule.loadOwnerPreview: $e');
      return cached;
    }
  }

  // #***! отметка просмотра, счётчик поднимаем сразу чтоб кольцо гасло без задержки
  /// Отметить историю просмотренной. Оптимистично поднимает readCount кольца.
  Future<bool> mark(StoryOwner owner, int storyId) async {
    if (KometSettings.antiStoryView.value) {
      _markQuietly(owner.ownerId, storyId);
      return true;
    }
    if (_api.state != SessionState.online) return false;
    try {
      final ok = await _api.sendRequestOk(Opcode.storiesMark, {
        'owner': owner.toMap(),
        'storyId': storyId,
      });
      if (ok) {
        _forgetQuietView(owner.ownerId, storyId);
        _markReadLocally(owner.ownerId);
      }
      return ok;
    } catch (e) {
      logger.w('StoriesModule.mark: $e');
      return false;
    }
  }

  bool _viewedQuietly(int ownerId, int storyId) =>
      _quietViews[ownerId]?.containsKey(storyId) ?? false;

  void _markQuietly(int ownerId, int storyId) {
    if (storyId == 0 || _viewedQuietly(ownerId, storyId)) return;
    final stories = _peerStories[ownerId] ?? const <Story>[];
    final index = stories.indexWhere((s) => s.id == storyId);
    final serverRead =
        (_previews[ownerId] ?? _peerPreviews[ownerId])?.readCount;
    if (index >= 0 && serverRead != null && index < serverRead) return;
    final story = index < 0 ? null : stories[index];
    final expiresAt = story != null && story.time > 0 && story.expiration > 0
        ? _normMs(story.time) + story.expiration
        : _nowMs() + _quietViewFallbackTtl.inMilliseconds;
    (_quietViews[ownerId] ??= {})[storyId] = expiresAt;
    _bump();
    unawaited(_persistQuietViews());
  }

  void _forgetQuietView(int ownerId, int storyId) {
    final views = _quietViews[ownerId];
    if (views == null || views.remove(storyId) == null) return;
    if (views.isEmpty) _quietViews.remove(ownerId);
    unawaited(_persistQuietViews());
  }

  void _markReadLocally(int ownerId) {
    final preview = _previews[ownerId];
    if (preview == null) return;
    if (preview.readCount >= preview.totalCount) return;
    _previews[ownerId] = preview.copyWith(readCount: preview.readCount + 1);
    _bump();
    unawaited(_persistPreviews());
  }

  static const StoryReaction like = StoryReaction(id: '❤️');

  Future<bool> react(Story story, StoryReaction? reaction) async {
    if (_api.state != SessionState.online) return false;
    try {
      final ok = await _api.sendRequestOk(Opcode.storiesReact, {
        'owner': story.owner.toMap(),
        'storyId': story.id,
        if (reaction != null) 'reaction': reaction.toMap(),
      });
      if (ok) {
        _replaceStory(
          reaction == null
              ? story.copyWith(clearReaction: true)
              : story.copyWith(reaction: reaction),
        );
      }
      return ok;
    } catch (e) {
      logger.w('StoriesModule.react: $e');
      return false;
    }
  }

  void _replaceStory(Story updated) {
    final ownerId = updated.owner.ownerId;
    final list = _peerStories[ownerId];
    if (list == null) return;
    final index = list.indexWhere((s) => s.id == updated.id);
    if (index < 0) return;
    _peerStories[ownerId] = [...list]..[index] = updated;
    unawaited(_persistPeers());
  }

  Future<Story?> storyById(StoryOwner owner, int storyId) async {
    try {
      final packet = await _api
          .sendRequest(Opcode.storiesGetByStoryId, {
            'owner': owner.toMap(),
            'storyIds': [storyId],
          }, silent: true)
          .timeout(const Duration(seconds: 3));
      final data = packet.payload;
      final raw = data is Map ? data['stories'] : null;
      if (raw is! List) return null;
      for (final item in raw) {
        final story = Story.fromMap(item);
        if (story != null && story.id == storyId) return story;
      }
    } catch (e) {
      logger.w('StoriesModule.storyById: $e');
    }
    return null;
  }

  Future<StoryViewersPage> loadViewers(
    int storyId, {
    StoryViewersFilter filter = StoryViewersFilter.all,
    int marker = 0,
  }) async {
    if (_api.state != SessionState.online) {
      throw const PacketError('Нет соединения с сервером');
    }
    final packet = await _api.sendRequest(Opcode.storiesGetDetailedStats, {
      'storyId': storyId,
      'marker': marker,
      'filter': filter.index,
    });
    throwIfPacketError(packet);
    return StoryViewersPage.fromMap(packet.payload);
  }

  Future<bool> setAuthorHidden(int ownerId, bool hidden) async {
    try {
      final packet = await _api.sendRequest(Opcode.contactUpdate, {
        'contactId': ownerId,
        'action': hidden ? 'HIDE_STORIES' : 'SHOW_STORIES',
      });
      if (!packet.isOk) return false;
    } catch (e) {
      logger.w('StoriesModule.setAuthorHidden: $e');
      return false;
    }
    if (hidden) {
      _hiddenAuthors.add(ownerId);
      if (_previews.remove(ownerId) != null) unawaited(_persistPreviews());
    } else {
      _hiddenAuthors.remove(ownerId);
      unawaited(loadFeed());
    }
    _bump();
    unawaited(_persistHiddenAuthors());
    return true;
  }

  // #***! публикация, settings 1 всем 2 только контактам
  /// Публикация фото-истории. [photoToken] — токен уже загруженного фото.
  /// [settings]: 1 = видно всем, 2 = только контактам. [expiration] — TTL, мс.
  /// Бросает [PacketError]/[TimeoutException] при ошибке сервера — чтобы UI
  /// показал реальную причину, а не общее «не удалось».
  Future<void> publishPhoto({
    required String photoToken,
    int settings = 1,
    int expiration = 86400000,
  }) {
    return _publishMedia(
      media: {'_type': 'PHOTO', 'photoToken': photoToken},
      settings: settings,
      expiration: expiration,
    );
  }

  // #***! у видео истории videoType 2 и своя длительность
  /// Публикация видео-истории. [videoToken] — токен уже загруженного видео
  /// (`VideoUploadInfo.token`), [durationMs] — длительность ролика в мс.
  Future<void> publishVideo({
    required String videoToken,
    int? durationMs,
    int settings = 1,
    int expiration = 86400000,
  }) {
    return _publishMedia(
      media: {
        '_type': 'VIDEO',
        'videoType': 2,
        'token': videoToken,
        'duration': ?durationMs,
      },
      settings: settings,
      expiration: expiration,
    );
  }

  // #***! общая отправка, ошибку пробрасываем чтоб юишка показала причину
  Future<void> _publishMedia({
    required Map<String, dynamic> media,
    required int settings,
    required int expiration,
  }) async {
    if (_api.state != SessionState.online) {
      throw const PacketError('Нет соединения с сервером');
    }
    final cid = DateTime.now().millisecondsSinceEpoch;
    final packet = await _api.sendRequest(Opcode.storiesSend, {
      'stories': [
        {
          'cid': cid,
          'settings': settings,
          'media': media,
          'expiration': expiration,
        },
      ],
    });
    throwIfPacketError(packet);
    final data = packet.payload;
    if (data is Map) {
      final preview = StoryPreview.fromMap(data['storiesPreview']);
      if (preview != null) _applyPreview(preview);
      final rawStories = data['stories'];
      if (rawStories is List) {
        for (final raw in rawStories) {
          final story = Story.fromMap(raw);
          if (story == null) continue;
          final list = _peerStories.putIfAbsent(
            story.owner.ownerId,
            () => <Story>[],
          );
          list.add(story);
        }
      }
      _bump();
      unawaited(_persistPreviews());
      unawaited(_persistPeers());
    }
  }

  // #***! удаление своих историй: storyIds списком, как шлёт веб
  static Map<String, dynamic> deletePayload(List<int> storyIds) => {
    'storyIds': storyIds,
  };

  /// Deletes the user's own stories and drops them from the cache.
  /// Throws [PacketError]/[TimeoutException] so the UI can show the reason.
  Future<void> deleteStories(StoryOwner owner, List<int> storyIds) async {
    if (storyIds.isEmpty) return;
    if (_api.state != SessionState.online) {
      throw const PacketError('Нет соединения с сервером');
    }
    final packet = await _api.sendRequest(
      Opcode.storiesDelete,
      deletePayload(storyIds),
    );
    throwIfPacketError(packet);
    removeStoriesLocally(owner.ownerId, storyIds);
  }

  // #***! убираем истории из кэша, кольцо пересчитываем, пустое выкидываем
  void removeStoriesLocally(int ownerId, List<int> storyIds) {
    final ids = storyIds.toSet();
    final stories = _peerStories[ownerId];
    var removed = ids.length;
    if (stories != null) {
      final before = stories.length;
      final left = stories.where((s) => !ids.contains(s.id)).toList();
      removed = before - left.length;
      if (left.isEmpty) {
        _peerStories.remove(ownerId);
      } else {
        _peerStories[ownerId] = left;
      }
    }
    StoryPreview? shrink(StoryPreview? preview) {
      if (preview == null) return null;
      final total = math.max(0, preview.totalCount - removed);
      return preview.copyWith(
        totalCount: total,
        readCount: math.min(preview.readCount, total),
      );
    }

    final feed = shrink(_previews[ownerId]);
    if (feed != null) _applyPreview(feed);
    final peer = shrink(_peerPreviews[ownerId]);
    if (peer != null) {
      if (peer.isEmpty) {
        _peerPreviews.remove(ownerId);
      } else {
        _peerPreviews[ownerId] = peer;
      }
    }
    final lastViewed = _lastViewed[ownerId];
    if (lastViewed != null && ids.contains(lastViewed)) {
      clearLastViewed(ownerId);
    }
    _bump();
    unawaited(_persistPreviews());
    unawaited(_persistPeers());
  }

  // #***! сброс при смене аккаунта
  void clear() {
    _hiddenAuthors.clear();
    _previews.clear();
    _peerStories.clear();
    _lastViewed.clear();
    _quietViews.clear();
    _accountId = null;
    _bump();
  }

  void dispose() {
    _pushSub?.cancel();
    _pushSub = null;
    storiesChanged.dispose();
  }
}
