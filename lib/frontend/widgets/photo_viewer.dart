import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:video_player/video_player.dart';

import '../../backend/modules/messages.dart';
import '../../backend/modules/shared_content.dart';
import '../../core/cache/info_cache.dart';
import '../../core/config/app_frost.dart';
import '../../core/config/app_motion.dart';
import '../../core/media/preview_image.dart';
import '../../core/utils/download_history.dart';
import '../../core/utils/format.dart';
import '../../core/utils/image_format.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/media_cache.dart';
import '../../core/utils/media_cache_names.dart';
import '../../core/utils/media_saver.dart';
import '../../core/utils/save_file_as.dart';
import '../../core/media/video_request_headers.dart';
import '../../l10n/app_localizations.dart';
import '../../core/config/app_colors.dart';
import '../../main.dart';
import '../../models/attachment.dart';
import '../screens/profile/avatar_carousel.dart';
import 'attachment/photo_hero.dart';
import 'animated_slash_icon.dart';
import 'avatar_gallery.dart';
import 'avatar_photo_actions.dart';
import 'chat_menu_overlay.dart';
import 'custom_notification.dart';
import 'liquid_glass.dart';
import 'small_spinner.dart';
import '../../core/media/video_audio.dart';

Future<void> openAvatarViewer(
  BuildContext context,
  AvatarGallery gallery, {
  required PhotoHeroOrigin origin,
  required ImageProvider image,
  BorderRadius radius = BorderRadius.zero,
}) async {
  if (gallery.currentUrl.isEmpty) return;
  final hero = PhotoHeroController(
    origin: origin,
    image: image,
    radius: radius,
  );
  await Navigator.of(context).push(
    PhotoHeroRoute<void>(
      hero: hero,
      builder: (_) =>
          PhotoViewerScreen.avatars(avatars: AvatarFeed(gallery), hero: hero),
    ),
  );
}

class PhotoViewerActions {
  final void Function(String messageId, int time)? goToMessage;
  final void Function(String messageId)? forward;
  final void Function(String messageId, int senderId)? delete;
  final VoidCallback? viewAllMedia;

  const PhotoViewerActions({
    this.goToMessage,
    this.forward,
    this.delete,
    this.viewAllMedia,
  });

  bool get isEmpty =>
      goToMessage == null &&
      forward == null &&
      delete == null &&
      viewAllMedia == null;
}

class PhotoViewerRoute<T> extends PageRouteBuilder<T> {
  PhotoViewerRoute({required WidgetBuilder builder})
    : super(
        opaque: false,
        allowSnapshotting: false,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (context, animation, secondaryAnimation) =>
            builder(context),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      );
}

class _ViewerMedia {
  final String id;
  final MessageAttachment attachment;
  final String messageId;
  final int senderId;
  final int time;
  final String? caption;
  final int? avatarId;

  const _ViewerMedia({
    required this.id,
    required this.attachment,
    required this.messageId,
    required this.senderId,
    required this.time,
    this.caption,
    this.avatarId,
  });

  factory _ViewerMedia.fromFeed(SharedMediaItem item) => _ViewerMedia(
    id: item.dedupKey,
    attachment: item.attachment,
    messageId: item.messageId,
    senderId: item.senderId,
    time: item.time,
    caption: item.text,
  );

  PhotoAttachment? get photo =>
      attachment is PhotoAttachment ? attachment as PhotoAttachment : null;

  VideoAttachment? get video =>
      attachment is VideoAttachment ? attachment as VideoAttachment : null;

  bool get isVideo => attachment is VideoAttachment;
}

class PhotoViewerScreen extends StatefulWidget {
  final List<PhotoAttachment> photos;
  final VideoAttachment? video;
  final Map<String, String> initialVideoSources;
  final String? initialVideoQuality;
  final int initialIndex;
  final int? chatId;
  final CachedMessage? message;
  final PhotoViewerActions? actions;
  final PhotoHeroController? hero;
  final bool isFile;
  final String? sourceName;
  final String? Function()? videoUserAgentProvider;
  final AvatarFeed? avatars;

  const PhotoViewerScreen({
    super.key,
    required this.photos,
    this.initialIndex = 0,
    this.chatId,
    this.message,
    this.actions,
    this.hero,
    this.isFile = false,
    this.sourceName,
    this.videoUserAgentProvider,
  }) : video = null,
       initialVideoSources = const {},
       initialVideoQuality = null,
       avatars = null;

  const PhotoViewerScreen.video({
    super.key,
    required VideoAttachment attachment,
    required this.initialVideoSources,
    this.initialVideoQuality,
    this.chatId,
    this.message,
    this.actions,
    this.sourceName,
    this.videoUserAgentProvider,
  }) : photos = const [],
       video = attachment,
       initialIndex = 0,
       hero = null,
       isFile = false,
       avatars = null;

  const PhotoViewerScreen.avatars({
    super.key,
    required AvatarFeed this.avatars,
    this.hero,
  }) : photos = const [],
       video = null,
       initialVideoSources = const {},
       initialVideoQuality = null,
       initialIndex = 0,
       chatId = null,
       message = null,
       actions = null,
       isFile = false,
       sourceName = null,
       videoUserAgentProvider = null;

  PhotoViewerScreen.single(String baseUrl, {super.key})
    : photos = [PhotoAttachment(baseUrl: baseUrl)],
      video = null,
      initialVideoSources = const {},
      initialVideoQuality = null,
      initialIndex = 0,
      chatId = null,
      message = null,
      actions = null,
      hero = null,
      isFile = false,
      sourceName = null,
      videoUserAgentProvider = null,
      avatars = null;

  @override
  State<PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends State<PhotoViewerScreen>
    with SingleTickerProviderStateMixin {
  static const int _prefetchThreshold = 3;
  static const int _maxCachedVideoPlayers = 5;
  static const double _compactHeight = 480;

  late PageController _controller;
  late List<_ViewerMedia> _items;
  late final List<_ViewerMedia> _ownMedia;
  late int _index;
  late final String _heroId;
  late final String _initialMediaId;
  int _pager = 0;
  final Map<String, int> _quarterTurns = {};
  final LinkedHashMap<String, _VideoPlaybackSession> _videoSessions =
      LinkedHashMap();
  final Map<String, Map<String, String>> _videoSourceCache = {};
  final Map<String, Future<Map<String, String>>> _videoSourceLoads = {};
  final TransformationController _heroTransform = TransformationController();
  final Map<String, TransformationController> _pageTransforms = {};
  bool _zoomed = false;
  bool _swipeEnabled = true;
  final Set<int> _pointers = {};
  late final AnimationController _dismissReturn;
  final ValueNotifier<Offset> _dismissOffset = ValueNotifier(Offset.zero);
  Offset _returnFrom = Offset.zero;
  Offset? _pointerOrigin;
  VelocityTracker? _velocityTracker;
  bool _dismissAllowed = false;
  bool _draggingToDismiss = false;
  bool _closing = false;
  bool _feedLoaded = false;
  bool _feedFailed = false;
  bool _loadingMore = false;
  bool _reachedEnd = false;
  bool _chromeVisible = true;
  int _total = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _dismissReturn = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(_animateDismissReturn);
    _heroTransform.addListener(_syncHero);
    _heroTransform.addListener(_syncZoom);
    _items = _localItems();
    _ownMedia = _items;
    _index = switch (_avatarFeed) {
      final avatars? => avatars.initialIndex.clamp(0, _items.length - 1),
      null when widget.video == null =>
        (_items.length - 1 - widget.initialIndex).clamp(0, _items.length - 1),
      null => 0,
    };
    _heroId = _items[_index].id;
    _initialMediaId = _heroId;
    _controller = PageController(initialPage: _index);
    unawaited(_loadFeed());
  }

  void _syncHero() {
    final hero = widget.hero;
    if (hero == null) return;
    hero.enabled =
        _current.id == _heroId &&
        !_current.isVideo &&
        (_quarterTurns[_heroId] ?? 0) == 0 &&
        _heroTransform.value.getMaxScaleOnAxis() <= 1.01;
  }

  TransformationController _transformFor(String id) {
    if (id == _heroId) return _heroTransform;
    return _pageTransforms.putIfAbsent(id, () {
      final transform = TransformationController();
      transform.addListener(_syncZoom);
      return transform;
    });
  }

  void _syncZoom() {
    final zoomed = _transformFor(_current.id).value.getMaxScaleOnAxis() > 1.01;
    if (zoomed == _zoomed) return;
    _zoomed = zoomed;
    _syncSwipe();
  }

  void _syncSwipe() {
    final enabled = _pointers.length < 2 && !_zoomed;
    if (enabled == _swipeEnabled) return;
    setState(() => _swipeEnabled = enabled);
  }

  @override
  void dispose() {
    _controller.dispose();
    _dismissReturn.dispose();
    _dismissOffset.dispose();
    _heroTransform.dispose();
    for (final transform in _pageTransforms.values) {
      transform.dispose();
    }
    for (final session in _videoSessions.values) {
      session.dispose();
    }
    super.dispose();
  }

  bool get _canDismiss {
    final route = ModalRoute.of(context);
    return !_closing &&
        !_dismissReturn.isAnimating &&
        route?.isCurrent == true &&
        route?.popDisposition != RoutePopDisposition.doNotPop &&
        Navigator.of(context).canPop() &&
        (!_controller.hasClients ||
            !_controller.position.isScrollingNotifier.value) &&
        (_current.isVideo ||
            _transformFor(_current.id).value.getMaxScaleOnAxis() <= 1.01);
  }

  void _onMediaPointerDown(PointerDownEvent event) {
    _pointers.add(event.pointer);
    _syncSwipe();
    if (_pointers.length != 1) {
      _dismissAllowed = false;
      _restoreDismiss();
      return;
    }
    _dismissAllowed = event.kind != PointerDeviceKind.mouse && _canDismiss;
    _pointerOrigin = event.position;
    _velocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _onMediaPointerMove(PointerMoveEvent event) {
    if (!_dismissAllowed || _pointers.length != 1) return;
    _velocityTracker?.addPosition(event.timeStamp, event.position);
    final delta = event.position - _pointerOrigin!;
    if (!_draggingToDismiss) {
      if (delta.distance < kTouchSlop) return;
      if (delta.dx.abs() >= delta.dy.abs()) {
        _dismissAllowed = false;
        return;
      }
      if (!_current.isVideo &&
          _transformFor(_current.id).value.getMaxScaleOnAxis() > 1.01) {
        _dismissAllowed = false;
        return;
      }
      _draggingToDismiss = true;
    }
    _dismissOffset.value = Offset(delta.dx * 0.35, delta.dy);
  }

  void _onMediaPointerUp(PointerUpEvent event) {
    _pointers.remove(event.pointer);
    _syncSwipe();
    if (!_draggingToDismiss || !_dismissAllowed) return;
    _dismissAllowed = false;
    _draggingToDismiss = false;
    _velocityTracker?.addPosition(event.timeStamp, event.position);
    final velocity = _velocityTracker?.getVelocity().pixelsPerSecond.dy ?? 0;
    final distance = _dismissOffset.value.dy;
    final threshold = (MediaQuery.sizeOf(context).height * 0.18).clamp(96, 180);
    final fling =
        distance.abs() >= 32 &&
        velocity.abs() >= 900 &&
        velocity.sign == distance.sign;
    final route = ModalRoute.of(context);
    if ((distance.abs() >= threshold || fling) &&
        route?.isCurrent == true &&
        route?.popDisposition != RoutePopDisposition.doNotPop) {
      _closing = true;
      Navigator.of(context).pop();
    } else {
      _restoreDismiss();
    }
  }

  void _onMediaPointerCancel(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
    _syncSwipe();
    _dismissAllowed = false;
    _restoreDismiss();
  }

  void _restoreDismiss() {
    _draggingToDismiss = false;
    if (_closing || _dismissOffset.value == Offset.zero) return;
    _returnFrom = _dismissOffset.value;
    _dismissReturn.forward(from: 0);
  }

  void _animateDismissReturn() {
    final value = Curves.easeOutCubic.transform(_dismissReturn.value);
    _dismissOffset.value = Offset.lerp(_returnFrom, Offset.zero, value)!;
  }

  AvatarFeed? get _avatarFeed => widget.avatars;

  bool get _isAvatars => _avatarFeed != null;

  int get _leftStep => _isAvatars ? -1 : 1;

  bool _canStep(int delta) {
    final next = _index + delta;
    return next >= 0 && next < _items.length;
  }

  List<_ViewerMedia> _avatarItems(List<AvatarPhoto> photos) => [
    for (final photo in photos)
      _ViewerMedia(
        id: 'avatar:${photo.id ?? photo.url}',
        attachment: PhotoAttachment(baseUrl: photo.fullUrl),
        messageId: '',
        senderId: widget.avatars!.gallery.contactId,
        time: 0,
        avatarId: photo.id,
      ),
  ];

  List<_ViewerMedia> _localItems() {
    final avatars = _avatarFeed;
    if (avatars != null) return _avatarItems(avatars.photos);
    final message = widget.message;
    final video = widget.video;
    if (video != null) {
      return [
        _ViewerMedia(
          id: _localId(video, message, 0),
          attachment: video,
          messageId: message?.id ?? '',
          senderId: message?.senderId ?? 0,
          time: message?.time ?? 0,
          caption: message?.text,
        ),
      ];
    }
    return [
      for (var i = widget.photos.length - 1; i >= 0; i--)
        _ViewerMedia(
          id: _localId(widget.photos[i], message, i),
          attachment: widget.photos[i],
          messageId: message?.id ?? '',
          senderId: message?.senderId ?? 0,
          time: message?.time ?? 0,
          caption: message?.text,
        ),
    ];
  }

  List<_ViewerMedia> _feedItems(List<SharedMediaItem> items) {
    final out = <_ViewerMedia>[];
    var start = 0;
    while (start < items.length) {
      var end = start;
      while (end + 1 < items.length &&
          items[end + 1].messageId == items[start].messageId) {
        end++;
      }
      for (var i = end; i >= start; i--) {
        out.add(_ViewerMedia.fromFeed(items[i]));
      }
      start = end + 1;
    }
    return out;
  }

  String _localId(
    MessageAttachment attachment,
    CachedMessage? message,
    int at,
  ) {
    return _feedKey(attachment, message) ?? 'local:${message?.id ?? ''}:$at';
  }

  String? _feedKey(MessageAttachment attachment, CachedMessage? message) {
    if (message == null || widget.chatId == null) return null;
    if (attachment is PhotoAttachment &&
        attachment.photoId == null &&
        (attachment.baseUrl ?? '').isEmpty) {
      return null;
    }
    if (attachment is VideoAttachment &&
        attachment.videoId == null &&
        (attachment.baseUrl ?? '').isEmpty) {
      return null;
    }
    return mediaDedupKey(message.id, attachment);
  }

  _ViewerMedia get _current => _items[_index];

  bool get _feedPending {
    if (_feedLoaded || _feedFailed) return false;
    final avatars = _avatarFeed;
    if (avatars != null) return avatars.gallery.hasHistory;
    return widget.chatId != null &&
        _feedKey(_items[_index].attachment, widget.message) != null;
  }

  Future<void> _loadFeed() async {
    final avatars = _avatarFeed;
    if (avatars != null) {
      if (avatars.gallery.hasHistory) await _syncAvatars(avatars.load);
      return;
    }
    final chatId = widget.chatId;
    final key = _feedKey(_items[_index].attachment, widget.message);
    if (chatId == null || key == null) return;

    final feed = await sharedContentModule.mediaFeedFor(
      chatId: chatId,
      mediaKey: key,
      mediaTime: widget.message?.time,
      resolveAnchor: () => _resolveAnchor(chatId),
    );
    if (!mounted) return;
    if (feed == null) {
      setState(() => _feedFailed = true);
      return;
    }

    final (:items, :total) = _withOwnMedia(feed);
    final at = items.indexWhere((i) => i.id == key);
    if (at == -1) {
      setState(() => _feedFailed = true);
      return;
    }

    _adoptFeed(items, at, total: total, reachedEnd: feed.reachedEnd);
  }

  ({List<_ViewerMedia> items, int total}) _withOwnMedia(ChatMediaFeed feed) {
    final items = _feedItems(feed.items);
    final own = _ownMedia;
    if (own.isEmpty || items.any((i) => i.id == own.first.id)) {
      return (items: items, total: feed.total);
    }
    final time = own.first.time;
    final older = items.indexWhere((i) => i.time < time);
    if (older == -1 && !feed.reachedEnd) {
      return (items: items, total: feed.total);
    }
    final at = older == -1 ? items.length : older;
    return (
      items: [...items.sublist(0, at), ...own, ...items.sublist(at)],
      total: feed.total + own.length,
    );
  }

  Future<void> _syncAvatars(Future<void> Function() fetch) async {
    final avatars = _avatarFeed!;
    try {
      await fetch();
    } catch (e) {
      logger.w('avatar history ${avatars.gallery.contactId}: $e');
      if (mounted && !_feedLoaded) setState(() => _feedFailed = true);
      return;
    }
    if (!mounted) return;
    final items = _avatarItems(avatars.photos);
    if (items.isEmpty) return;
    final currentUrl = _current.photo?.baseUrl;
    var at = _current.id == _initialMediaId ? avatars.initialIndex : -1;
    if (at < 0) at = items.indexWhere((i) => i.id == _current.id);
    if (at < 0) at = items.indexWhere((i) => i.photo?.baseUrl == currentUrl);
    _adoptFeed(
      items,
      at < 0 ? _index.clamp(0, items.length - 1) : at,
      total: avatars.total,
      reachedEnd: avatars.reachedEnd,
    );
  }

  void _adoptFeed(
    List<_ViewerMedia> items,
    int at, {
    required int total,
    required bool reachedEnd,
  }) {
    final movesPage = at != _index;
    final previous = _controller;

    setState(() {
      _items = items;
      _index = at;
      _total = total;
      _reachedEnd = reachedEnd;
      _feedLoaded = true;
      if (movesPage) {
        _pager++;
        _controller = PageController(initialPage: at);
      }
    });

    _syncHero();
    if (movesPage) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _reachedEnd || !_feedLoaded) return;
    final avatars = _avatarFeed;
    if (avatars != null) {
      _loadingMore = true;
      try {
        await _syncAvatars(avatars.loadMore);
      } finally {
        _loadingMore = false;
      }
      return;
    }
    final chatId = widget.chatId;
    if (chatId == null) return;
    _loadingMore = true;
    try {
      final feed = await sharedContentModule.loadMoreMedia(
        chatId: chatId,
        resolveAnchor: () => _resolveAnchor(chatId),
      );
      if (!mounted) return;

      final (:items, :total) = _withOwnMedia(feed);
      final at = items.indexWhere((i) => i.id == _current.id);
      if (at == -1) {
        setState(() {
          _total = total;
          _reachedEnd = feed.reachedEnd;
        });
        return;
      }
      _adoptFeed(items, at, total: total, reachedEnd: feed.reachedEnd);
    } finally {
      _loadingMore = false;
    }
  }

  Future<String?> _resolveAnchor(int chatId) async {
    final info = await ChatInfoFetch.get(chatId);
    final lastMessage = info?.raw['lastMessage'];
    if (lastMessage is Map) {
      final id = lastMessage['id']?.toString();
      if (id != null && id.isNotEmpty) return id;
    }
    return widget.message?.id;
  }

  Future<Map<String, String>> _loadVideoSources(_ViewerMedia item) async {
    final cached = _videoSourceCache[item.id];
    if (cached != null) return cached;
    final pending = _videoSourceLoads[item.id];
    if (pending != null) return pending;
    if (item.id == _initialMediaId && widget.initialVideoSources.isNotEmpty) {
      _videoSourceCache[item.id] = widget.initialVideoSources;
      return widget.initialVideoSources;
    }
    final video = item.video;
    final videoId = video?.videoId;
    final token = video?.videoToken;
    final chatId = widget.chatId;
    if (videoId == null || token == null || chatId == null) return const {};
    final load = messagesModule.getVideoSources(
      messageId: item.messageId,
      chatId: chatId,
      token: token,
      videoId: videoId,
    );
    _videoSourceLoads[item.id] = load;
    try {
      final sources = await load;
      if (sources.isNotEmpty) _videoSourceCache[item.id] = sources;
      return sources;
    } finally {
      if (identical(_videoSourceLoads[item.id], load)) {
        _videoSourceLoads.remove(item.id);
      }
    }
  }

  void _onPageChanged(int index) {
    setState(() => _index = index);
    _activateVideoSessions();
    _syncHero();
    _syncZoom();
    if (index >= _items.length - _prefetchThreshold) unawaited(_loadMore());
  }

  void _step(int delta) {
    if (!_canStep(delta)) return;
    _controller.animateToPage(
      _index + delta,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _rotate() {
    setState(() {
      _quarterTurns[_current.id] = ((_quarterTurns[_current.id] ?? 0) + 3) % 4;
    });
    _syncHero();
  }

  void _toggleChrome() => setState(() => _chromeVisible = !_chromeVisible);

  _VideoPlaybackSession _videoSessionFor(_ViewerMedia item) {
    final cached = _videoSessions.remove(item.id);
    if (cached != null) {
      _videoSessions[item.id] = cached;
      return cached;
    }
    final session = _VideoPlaybackSession(
      attachment: item.video!,
      initialQuality: item.id == _initialMediaId
          ? widget.initialVideoQuality
          : null,
      loadSources: () => _loadVideoSources(item),
      userAgentProvider: widget.videoUserAgentProvider,
      active: item.id == _current.id,
    );
    _videoSessions[item.id] = session;
    _trimVideoSessions();
    return session;
  }

  void _activateVideoSessions() {
    for (final entry in _videoSessions.entries) {
      entry.value.setActive(entry.key == _current.id);
    }
  }

  void _trimVideoSessions() {
    while (_videoSessions.length > _maxCachedVideoPlayers) {
      final candidate = _videoSessions.entries.firstWhere(
        (entry) => !entry.value.active,
        orElse: () => _videoSessions.entries.first,
      );
      _videoSessions.remove(candidate.key)?.dispose();
    }
  }

  String _cacheNameFor(PhotoAttachment photo, String url) =>
      photoCacheName(photo, url);

  String _downloadSource(_ViewerMedia item) {
    final sourceName = (widget.avatars?.gallery.name ?? widget.sourceName)
        ?.trim();
    if (sourceName != null && sourceName.isNotEmpty) return sourceName;
    return ContactCache.get(item.senderId) ?? '';
  }

  DownloadMetadata _photoDownload(
    _ViewerMedia item,
    PhotoAttachment photo,
    String cacheName,
  ) => DownloadMetadata(
    cacheName: cacheName,
    kind: DownloadKind.photo,
    sourceName: _downloadSource(item),
    thumbnailUrl: photo.baseUrl ?? photo.previewData,
    expectedSize: photo.size ?? 0,
    chatId: widget.chatId,
    messageId: item.messageId.isEmpty ? null : item.messageId,
    messageTime: item.time,
  );

  String _videoCacheName(_ViewerMedia item, VideoAttachment video) =>
      videoCacheName(video, item.messageId);

  DownloadMetadata _videoDownload(
    _ViewerMedia item,
    VideoAttachment video,
    String cacheName,
  ) => DownloadMetadata(
    cacheName: cacheName,
    kind: DownloadKind.video,
    sourceName: _downloadSource(item),
    thumbnailUrl: video.thumbnail ?? video.baseUrl ?? video.previewData,
    expectedSize: video.size ?? 0,
    chatId: widget.chatId,
    messageId: item.messageId.isEmpty ? null : item.messageId,
    messageTime: item.time,
  );

  Future<File?> _fileFor(PhotoAttachment photo) async {
    final localPath = photo.localPath;
    if (localPath != null) {
      final file = File(localPath);
      return await file.exists() ? file : null;
    }
    final url = photo.baseUrl ?? '';
    if (url.isEmpty) return null;
    return MediaCache.getOrDownload(_cacheNameFor(photo, url), url);
  }

  Future<String?> _videoUrlFor(_ViewerMedia item) async {
    final sources = await _loadVideoSources(item);
    if (sources.isEmpty) return null;
    final sessionQuality = _videoSessions[item.id]?.quality;
    return sessionQuality != null
        ? sources[sessionQuality] ?? sources.values.first
        : sources.values.first;
  }

  Future<File?> _videoFileFor(_ViewerMedia item) async {
    final video = item.video;
    if (video == null) return null;
    final url = await _videoUrlFor(item);
    if (url == null) return null;
    return MediaCache.getOrDownload(_videoCacheName(item, video), url);
  }

  Future<void> _saveToDevice() async {
    if (_saving) return;
    setState(() => _saving = true);
    final MediaSaveResult result;
    try {
      result = await _persistToDevice(_current);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    if (result.ok) {
      showCustomNotification(
        context,
        result.toGallery
            ? l10n.photoViewerSavedToGallery
            : l10n.photoViewerFileSaved,
      );
    } else {
      showCustomNotification(
        context,
        l10n.notificationsSaveFailed(result.errorText(l10n)),
      );
    }
  }

  Future<MediaSaveResult> _persistToDevice(_ViewerMedia item) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final photo = item.photo;
    if (photo != null) {
      final localPath = photo.localPath;
      if (localPath != null) {
        return saveLocalMedia(
          File(localPath),
          saveName: 'IMG_$now.jpg',
          kind: SaveMediaKind.image,
        );
      }
      final url = photo.baseUrl ?? '';
      if (url.isEmpty) {
        return const MediaSaveResult(
          ok: false,
          failure: MediaSaveFailure.noLink,
        );
      }
      final cacheName = _cacheNameFor(photo, url);
      return saveMediaFile(
        cacheName: cacheName,
        resolveUrl: () async => url,
        saveName: 'IMG_$now.jpg',
        kind: SaveMediaKind.image,
        download: _photoDownload(item, photo, cacheName),
      );
    }
    final video = item.video;
    if (video == null) {
      return MediaSaveResult(
        ok: false,
        error: AppLocalizations.of(context)!.photoViewerErrorNoMedia,
      );
    }
    final cacheName = _videoCacheName(item, video);
    return saveMediaFile(
      cacheName: cacheName,
      resolveUrl: () => _videoUrlFor(item),
      saveName: 'VID_$now.mp4',
      kind: SaveMediaKind.video,
      download: _videoDownload(item, video, cacheName),
    );
  }

  Future<void> _saveAs() async {
    if (_saving) return;
    setState(() => _saving = true);
    SaveReadyImage? image;
    try {
      final item = _current;
      final now = DateTime.now().millisecondsSinceEpoch;
      File? file;
      DownloadMetadata? download;
      String saveName;

      final photo = item.photo;
      final video = item.video;
      if (photo != null) {
        file = await _fileFor(photo);
        final url = photo.baseUrl ?? '';
        final cacheName = _cacheNameFor(photo, url);
        if (url.isNotEmpty) download = _photoDownload(item, photo, cacheName);
        saveName = 'IMG_$now.jpg';
        if (file != null) {
          image = await prepareImageForSave(file);
          if (image != null) {
            saveName = withImageExtension(saveName, image.extension);
          }
        }
      } else if (video != null) {
        file = await _videoFileFor(item);
        final cacheName = _videoCacheName(item, video);
        download = _videoDownload(item, video, cacheName);
        saveName = 'VID_$now.mp4';
      } else {
        file = null;
        saveName = 'media_$now';
      }

      if (!mounted) return;
      if (file == null) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.photoViewerMediaLoadFailed,
        );
        return;
      }
      final result = await saveFileAs(
        source: image?.file ?? file,
        fileName: saveName,
        dialogTitle: AppLocalizations.of(context)!.photoViewerSaveAs,
      );
      if (!mounted || result.cancelled) return;
      if (!result.saved) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.photoViewerSaveFileFailed,
        );
        return;
      }
      if (download != null) {
        try {
          await DownloadHistory.record(download, file);
        } catch (_) {}
      }
      if (mounted) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.photoViewerFileSaved,
        );
      }
    } catch (_) {
      if (mounted) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.photoViewerSaveFileFailed,
        );
      }
    } finally {
      await image?.discard();
      if (mounted) setState(() => _saving = false);
    }
  }

  void _openMenu(BuildContext anchorContext) {
    final actions = widget.actions;
    if (actions == null && !_current.isVideo && !_isAvatars) return;
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final l10n = AppLocalizations.of(context)!;
    final item = _current;

    showChatMenu(
      context: context,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      items: [
        if (actions?.goToMessage != null)
          ChatMenuItem(
            icon: Symbols.visibility,
            label: l10n.sharedGoToMessage,
            onTap: () => _popThen(
              () => actions!.goToMessage!(item.messageId, item.time),
            ),
          ),
        if (actions?.forward != null)
          ChatMenuItem(
            icon: Symbols.forward,
            label: l10n.msgActionsForward,
            onTap: () => _popThen(() => actions!.forward!(item.messageId)),
          ),
        if (actions?.delete != null)
          ChatMenuItem(
            icon: Symbols.delete,
            label: l10n.msgActionsDelete,
            destructive: true,
            dividerAfter: true,
            onTap: () =>
                _popThen(() => actions!.delete!(item.messageId, item.senderId)),
          ),
        if (_canDeleteAvatar(item))
          ChatMenuItem(
            icon: Symbols.delete,
            label: l10n.msgActionsDelete,
            destructive: true,
            dividerAfter: true,
            onTap: () => _deleteAvatar(item),
          ),
        if (savesToGallery)
          ChatMenuItem(
            icon: Symbols.photo_library,
            label: l10n.photoViewerSaveToGallery,
            onTap: _saveToDevice,
          ),
        ChatMenuItem(
          icon: Symbols.download,
          label: l10n.photoViewerSaveAs,
          onTap: _saveAs,
        ),
        if (actions?.viewAllMedia != null)
          ChatMenuItem(
            icon: Symbols.grid_view,
            label: l10n.mediaViewerViewAll,
            onTap: () => _popThen(actions!.viewAllMedia!),
          ),
      ],
    );
  }

  void _popThen(VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  bool _canDeleteAvatar(_ViewerMedia item) =>
      item.avatarId != null && widget.avatars?.gallery.onDelete != null;

  Future<void> _deleteAvatar(_ViewerMedia item) async {
    final id = item.avatarId;
    final onDelete = widget.avatars?.gallery.onDelete;
    if (id == null || onDelete == null) return;
    if (!await confirmAvatarDeletion(context) || !mounted) return;
    _popThen(() => onDelete(id));
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final padding = media.padding;
    final compact = media.size.height < _compactHeight;
    double dismissProgress(Offset offset) =>
        (offset.dy.abs() / (media.size.height * 0.55)).clamp(0.0, 1.0);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _step(_leftStep),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _step(-_leftStep),
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).maybePop(),
        },
        child: Focus(
          autofocus: true,
          child: Stack(
            children: [
              Positioned.fill(
                child: ValueListenableBuilder<Offset>(
                  valueListenable: _dismissOffset,
                  builder: (context, offset, _) => ColoredBox(
                    key: const ValueKey('media-dismiss-backdrop'),
                    color: Colors.black.withValues(
                      alpha: 1 - dismissProgress(offset),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: _onMediaPointerDown,
                  onPointerMove: _onMediaPointerMove,
                  onPointerUp: _onMediaPointerUp,
                  onPointerCancel: _onMediaPointerCancel,
                  child: ValueListenableBuilder<Offset>(
                    valueListenable: _dismissOffset,
                    child: _buildPager(),
                    builder: (context, offset, pager) => Transform.translate(
                      key: const ValueKey('media-dismiss-transform'),
                      offset: offset,
                      child: Transform.scale(
                        scale: 1 - 0.12 * dismissProgress(offset),
                        child: pager,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: ValueListenableBuilder<Offset>(
                  valueListenable: _dismissOffset,
                  builder: (context, offset, chrome) => IgnorePointer(
                    ignoring: !_chromeVisible || offset != Offset.zero,
                    child: AnimatedOpacity(
                      opacity: _chromeVisible ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                      child: Opacity(
                        opacity: 1 - dismissProgress(offset),
                        child: chrome,
                      ),
                    ),
                  ),
                  child: Stack(
                    children: [
                      if (_canStep(_leftStep))
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: EdgeInsets.only(left: padding.left),
                            child: _arrow(
                              Symbols.chevron_left,
                              () => _step(_leftStep),
                            ),
                          ),
                        ),
                      if (_canStep(-_leftStep))
                        Align(
                          alignment: Alignment.centerRight,
                          child: Padding(
                            padding: EdgeInsets.only(right: padding.right),
                            child: _arrow(
                              Symbols.chevron_right,
                              () => _step(-_leftStep),
                            ),
                          ),
                        ),
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: _buildTopBar(padding, compact: compact),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: _buildBottomBar(padding, compact: compact),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPager() {
    final media = MediaQuery.of(context);
    final deviceSlop = media.gestureSettings.touchSlop ?? kTouchSlop;
    final swipeSlop = deviceSlop > kPanSlop ? deviceSlop : kPanSlop;
    final swipeMedia = media.copyWith(
      gestureSettings: DeviceGestureSettings(touchSlop: swipeSlop),
    );

    return MediaQuery(
      data: swipeMedia,
      child: PageView.builder(
        key: ValueKey(_pager),
        controller: _controller,
        reverse: !_isAvatars,
        physics: _swipeEnabled ? null : const NeverScrollableScrollPhysics(),
        itemCount: _items.length,
        onPageChanged: _onPageChanged,
        itemBuilder: (_, i) => MediaQuery(
          data: _zoomed ? media : swipeMedia,
          child: _buildPage(i),
        ),
      ),
    );
  }

  Widget _buildPage(int i) {
    final item = _items[i];
    final video = item.video;
    if (video != null) {
      return _VideoSurface(
        key: ValueKey('video:${item.id}'),
        session: _videoSessionFor(item),
        quarterTurns: _quarterTurns[item.id] ?? 0,
        onSurfaceTap: _toggleChrome,
      );
    }

    final isHero = widget.hero != null && item.id == _heroId;
    final page = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleChrome,
      child: InteractiveViewer(
        minScale: 1,
        maxScale: 5,
        transformationController: _transformFor(item.id),
        child: Center(
          child: RotatedBox(
            quarterTurns: _quarterTurns[item.id] ?? 0,
            child: _ViewerPhoto(
              photo: item.photo!,
              preview: isHero ? widget.hero?.image.value : null,
            ),
          ),
        ),
      ),
    );
    return isHero ? PhotoHeroTarget(child: page) : page;
  }

  Widget _arrow(IconData icon, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Material(
        color: Colors.black.withValues(alpha: 0.35),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(icon, color: Colors.white, size: 28),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(EdgeInsets padding, {required bool compact}) {
    final l10n = AppLocalizations.of(context)!;
    final hasMenu =
        _isAvatars || _current.isVideo || !(widget.actions?.isEmpty ?? true);

    return Container(
      padding: EdgeInsets.fromLTRB(
        padding.left + 8,
        padding.top + 8,
        padding.right + 8,
        compact ? 12 : 0,
      ),
      decoration: compact
          ? const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Color(0x00000000), Color(0xB3000000)],
              ),
            )
          : null,
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Symbols.close, color: Colors.white),
            onPressed: () => Navigator.of(context).pop(),
          ),
          if (compact) ...[
            const SizedBox(width: 4),
            Expanded(child: _buildInfo(l10n)),
          ] else
            const Spacer(),
          if (_saving && _current.isVideo)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: SmallSpinner(size: 20, color: Colors.white),
            ),
          if (compact) ..._buildMediaActions(l10n),
          if (hasMenu)
            Builder(
              builder: (btnContext) => IconButton(
                icon: const Icon(Symbols.more_vert, color: Colors.white),
                onPressed: () => _openMenu(btnContext),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(EdgeInsets padding, {required bool compact}) {
    final l10n = AppLocalizations.of(context)!;
    final caption = _current.caption;
    final hasCaption = caption != null && caption.isNotEmpty;
    final videoSession = _current.isVideo ? _videoSessionFor(_current) : null;
    if (compact && videoSession == null && !hasCaption) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: EdgeInsets.fromLTRB(
        padding.left + 12,
        compact ? 8 : 12,
        padding.right + 12,
        padding.bottom + (compact ? 8 : 10),
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xB3000000)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (videoSession != null)
            _buildVideoAttachment(videoSession, caption, compact: compact)
          else if (hasCaption)
            _buildCaption(caption, compact: compact),
          if (!compact) ...[
            if (videoSession != null || hasCaption) const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: _buildInfo(l10n)),
                ..._buildMediaActions(l10n),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildMediaActions(AppLocalizations l10n) => [
    if (!_current.isVideo)
      IconButton(
        icon: _saving
            ? const SmallSpinner(size: 20, color: Colors.white)
            : const Icon(Symbols.download, color: Colors.white),
        onPressed: _saving ? null : _saveToDevice,
        tooltip: l10n.sharedDownload,
      ),
    IconButton(
      icon: const Icon(Symbols.rotate_90_degrees_ccw, color: Colors.white),
      onPressed: _rotate,
      tooltip: l10n.photoViewerRotate,
    ),
  ];

  Widget _buildCaption(String caption, {required bool compact}) {
    return _ViewerGlassSurface(
      child: _buildCaptionContent(caption, compact: compact),
    );
  }

  Widget _buildVideoAttachment(
    _VideoPlaybackSession session,
    String? caption, {
    required bool compact,
  }) {
    return AnimatedBuilder(
      animation: session,
      builder: (context, _) => _ViewerGlassSurface(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _VideoControlPanel(
              compact: compact,
              value: session.value,
              fallbackDuration: Duration(
                milliseconds: session.attachment.duration ?? 0,
              ),
              dragValue: session.dragValue,
              volume: session.volume,
              speed: session.speed,
              quality: session.quality,
              qualities: session.qualities,
              onTogglePlay: session.togglePlay,
              onVolumeChanged: session.setVolume,
              onSpeedChanged: session.setSpeed,
              onQualityChanged: session.switchQuality,
              onSeekChanged: session.setDragValue,
              onSeekEnd: session.seekTo,
            ),
            if (caption != null && caption.isNotEmpty) ...[
              Divider(
                height: 1,
                thickness: 0.5,
                color: Colors.white.withValues(alpha: 0.12),
              ),
              _buildCaptionContent(caption, compact: compact),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCaptionContent(String caption, {required bool compact}) {
    return Container(
      constraints: BoxConstraints(maxHeight: compact ? 56 : 120),
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: compact ? 8 : 10),
      child: SingleChildScrollView(
        child: Text(
          caption,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            height: 1.3,
          ),
        ),
      ),
    );
  }

  Widget _buildInfo(AppLocalizations l10n) {
    final avatars = _avatarFeed;
    if (avatars != null) return _buildAvatarInfo(l10n, avatars);
    final item = _current;
    if (item.messageId.isEmpty) return const SizedBox.shrink();
    final total = _feedLoaded ? _total : _items.length;
    final position = _feedLoaded ? _total - _index : _items.length - _index;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_feedPending)
          const _CounterShimmer()
        else
          Text(
            widget.isFile
                ? l10n.photoViewerCounterFile(total)
                : l10n.mediaViewerCounter(position, total),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        const SizedBox(height: 2),
        Text(
          _sentLine(l10n, item),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
      ],
    );
  }

  Widget _buildAvatarInfo(AppLocalizations l10n, AvatarFeed avatars) {
    final total = _feedLoaded ? _total : avatars.total;
    final counted = _feedPending || total > 1;
    final name = avatars.gallery.name;
    const titleStyle = TextStyle(
      color: Colors.white,
      fontSize: 16,
      fontWeight: FontWeight.w600,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_feedPending)
          const _CounterShimmer()
        else if (counted)
          Text(l10n.mediaViewerCounter(_index + 1, total), style: titleStyle),
        if (name.isNotEmpty) ...[
          if (counted) const SizedBox(height: 2),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: counted
                ? const TextStyle(color: Colors.white70, fontSize: 13)
                : titleStyle,
          ),
        ],
      ],
    );
  }

  String _sentLine(AppLocalizations l10n, _ViewerMedia item) {
    final sourceName = widget.sourceName?.trim();
    final sender = sourceName != null && sourceName.isNotEmpty
        ? sourceName
        : ContactCache.get(item.senderId) ?? '';
    final sentAt = DateTime.fromMillisecondsSinceEpoch(item.time);
    final now = DateTime.now();
    final time = formatClock(sentAt);
    final isToday =
        sentAt.year == now.year &&
        sentAt.month == now.month &&
        sentAt.day == now.day;
    return isToday
        ? l10n.photoViewerSentToday(sender, time)
        : l10n.photoViewerSentOn(sender, formatDateWords(l10n, sentAt), time);
  }

}

class _ViewerPhoto extends StatelessWidget {
  const _ViewerPhoto({required this.photo, this.preview, this.local = true});

  final PhotoAttachment photo;
  final ImageProvider? preview;
  final bool local;

  @override
  Widget build(BuildContext context) {
    final placeholder = preview ?? dataUriImage(photo, photo.previewData);
    final localPath = local ? photo.localPath : null;
    if (localPath != null) {
      return _ProgressivePhoto(
        image: FileImage(File(localPath)),
        placeholder: placeholder,
        fallback: _ViewerPhoto(photo: photo, preview: preview, local: false),
      );
    }
    final url = photo.baseUrl ?? '';
    if (url.isEmpty) return const _BrokenPhoto();
    return _ProgressivePhoto(
      image: CachedNetworkImageProvider(url),
      placeholder: placeholder,
      fallback: const _BrokenPhoto(),
    );
  }
}

class _ProgressivePhoto extends StatefulWidget {
  const _ProgressivePhoto({
    required this.image,
    required this.placeholder,
    required this.fallback,
  });

  final ImageProvider image;
  final ImageProvider? placeholder;
  final Widget fallback;

  @override
  State<_ProgressivePhoto> createState() => _ProgressivePhotoState();
}

class _ProgressivePhotoState extends State<_ProgressivePhoto> {
  static const Duration _reveal = Duration(milliseconds: 160);

  bool _revealed = false;

  @override
  void didUpdateWidget(_ProgressivePhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) _revealed = false;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: Image(
        image: widget.image,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => widget.fallback,
        frameBuilder: (context, child, frame, synchronous) {
          if (synchronous || _revealed) return child;
          final loaded = frame != null;
          final placeholder = widget.placeholder;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (placeholder != null)
                Image(
                  image: placeholder,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              AnimatedOpacity(
                opacity: loaded ? 1 : 0,
                duration: AppMotion.of(_reveal),
                curve: Curves.easeOut,
                onEnd: () {
                  if (loaded && mounted) setState(() => _revealed = true);
                },
                child: child,
              ),
              if (!loaded) const _PendingSpinner(),
            ],
          );
        },
      ),
    );
  }
}

class _PendingSpinner extends StatefulWidget {
  const _PendingSpinner();

  @override
  State<_PendingSpinner> createState() => _PendingSpinnerState();
}

class _PendingSpinnerState extends State<_PendingSpinner> {
  static const Duration _delay = Duration(milliseconds: 500);

  late final Timer _timer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_delay, () => setState(() => _visible = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: AnimatedOpacity(
        opacity: _visible ? 1 : 0,
        duration: AppMotion.of(const Duration(milliseconds: 200)),
        child: const SmallSpinner(size: 36, color: Colors.white),
      ),
    );
  }
}

class _BrokenPhoto extends StatelessWidget {
  const _BrokenPhoto();

  @override
  Widget build(BuildContext context) => const Center(
    child: Icon(Symbols.broken_image, color: Colors.white54, size: 64),
  );
}

class _VideoPlaybackSession extends ChangeNotifier {
  final VideoAttachment attachment;
  final String? initialQuality;
  final Future<Map<String, String>> Function() loadSources;
  final String? Function()? userAgentProvider;

  VideoPlayerController? _controller;
  Map<String, String> _sources = const {};
  String? _quality;
  bool _error = false;
  bool _loading = true;
  double? _dragValue;
  double _volume = 1;
  double _speed = 1;
  int _loadGeneration = 0;
  bool _active;
  late bool _hasBeenActive = _active;
  late bool _playWhenActive = _active;
  bool _wasCompleted = false;
  bool _disposed = false;

  _VideoPlaybackSession({
    required this.attachment,
    required this.initialQuality,
    required this.loadSources,
    required this.userAgentProvider,
    required bool active,
  }) : _active = active {
    unawaited(_prepare());
  }

  VideoPlayerValue? get value {
    final controller = _controller;
    return controller != null && controller.value.isInitialized
        ? controller.value
        : null;
  }

  bool get loading => _loading;
  bool get error => _error;
  bool get completed => value?.isCompleted ?? false;
  bool get buffering => (value?.isBuffering ?? false) && !completed;
  bool get active => _active;
  double? get dragValue => _dragValue;
  double get volume => _volume;
  double get speed => _speed;
  String? get quality => _quality;
  List<String> get qualities => _sources.keys.toList(growable: false);

  Future<void> _prepare() async {
    final sources = await loadSources();
    if (_disposed) return;
    if (sources.isEmpty) {
      _error = true;
      _loading = false;
      _notify();
      return;
    }
    _sources = sources;
    final initial = initialQuality;
    final quality = initial != null && sources.containsKey(initial)
        ? initial
        : sources.keys.first;
    await _load(quality, wasPlaying: _active);
  }

  Future<void> _load(
    String quality, {
    Duration? position,
    bool wasPlaying = true,
  }) async {
    final url = _sources[quality];
    if (url == null) return;
    final generation = ++_loadGeneration;
    final old = _controller;
    final previousQuality = _quality;
    final uri = Uri.parse(url);
    final headers = videoRequestHeaders(
      uri,
      sessionUserAgent: userAgentProvider?.call(),
    );
    logger.d(
      'PhotoViewer video open: host=${uri.host}, '
      'srcAg=${uri.queryParameters['srcAg'] ?? 'none'}, '
      'ua=${headers['User-Agent'] ?? 'player default'}',
    );
    final controller = VideoPlayerController.networkUrl(
      uri,
      httpHeaders: headers,
      videoPlayerOptions: VideoAudio.audible,
    );
    var installed = false;
    _quality = quality;
    _error = false;
    _loading = true;
    _notify();

    try {
      await controller.initialize();
      if (_disposed) {
        await controller.dispose();
        return;
      }
      if (generation != _loadGeneration) {
        await controller.dispose();
        return;
      }
      await controller.setVolume(_volume);
      await controller.setPlaybackSpeed(_speed);
      if (position != null) await controller.seekTo(position);
      if (generation != _loadGeneration) {
        await controller.dispose();
        return;
      }
      controller.addListener(_onTick);
      _controller = controller;
      _wasCompleted = controller.value.isCompleted;
      installed = true;
      old?.removeListener(_onTick);
      try {
        await old?.dispose();
      } catch (_) {}
      _playWhenActive = wasPlaying || _playWhenActive;
      if (_playWhenActive && _active) await controller.play();
      _loading = false;
      _notify();
    } catch (error) {
      final sourceAgent = uri.queryParameters['srcAg'] ?? 'unknown';
      logger.w(
        'PhotoViewer video init failed: host=${uri.host}, '
        'srcAg=$sourceAgent, ua=${headers['User-Agent'] ?? 'player default'}, '
        'error=$error',
      );
      if (!installed) unawaited(controller.dispose().catchError((_) {}));
      if (generation == _loadGeneration && !_disposed) {
        if (!installed) {
          _quality = previousQuality;
          _error = old == null || !old.value.isInitialized;
        }
        _loading = false;
        _notify();
      }
    }
  }

  void _onTick() {
    final isCompleted = completed;
    if (isCompleted && !_wasCompleted) _playWhenActive = false;
    _wasCompleted = isCompleted;
    _notify();
  }

  Future<void> retry() async {
    if (_loading) return;
    final quality = _quality ?? (_sources.isEmpty ? null : _sources.keys.first);
    if (quality != null) {
      await _load(quality, wasPlaying: _active);
      return;
    }
    _error = false;
    _loading = true;
    _notify();
    await _prepare();
  }

  Future<void> switchQuality(String quality) async {
    if (quality == _quality) return;
    final controller = _controller;
    await _load(
      quality,
      position: controller?.value.position,
      wasPlaying: controller?.value.isPlaying ?? _active,
    );
  }

  Future<void> setSpeed(double speed) async {
    _speed = speed;
    _notify();
    await _controller?.setPlaybackSpeed(speed);
  }

  Future<void> setVolume(double volume) async {
    _volume = volume;
    _notify();
    await _controller?.setVolume(volume);
  }

  void togglePlay() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      _playWhenActive = false;
      controller.pause();
    } else {
      _playWhenActive = true;
      controller.play();
    }
  }

  void setDragValue(double value) {
    _dragValue = value;
    _notify();
  }

  void seekTo(double value) {
    _controller?.seekTo(Duration(milliseconds: value.round()));
    _dragValue = null;
    _notify();
  }

  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    final controller = _controller;
    if (!active) {
      if (controller != null && controller.value.isInitialized) {
        _playWhenActive = controller.value.isPlaying;
        controller.pause();
      }
      return;
    }
    if (!_hasBeenActive) {
      _hasBeenActive = true;
      _playWhenActive = true;
    }
    if (_playWhenActive &&
        controller != null &&
        controller.value.isInitialized) {
      controller.play();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _loadGeneration++;
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }
}

class _VideoSurface extends StatelessWidget {
  final _VideoPlaybackSession session;
  final int quarterTurns;
  final VoidCallback onSurfaceTap;

  const _VideoSurface({
    super.key,
    required this.session,
    required this.quarterTurns,
    required this.onSurfaceTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: session,
      builder: (context, _) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onSurfaceTap,
        child: Stack(
          children: [
            Center(
              child: RotatedBox(
                key: const ValueKey('video-rotation'),
                quarterTurns: quarterTurns,
                child: session.error
                    ? _VideoErrorView(onRetry: session.retry)
                    : session.value != null
                    ? AspectRatio(
                        aspectRatio: session.value!.aspectRatio,
                        child: VideoPlayer(session._controller!),
                      )
                    : _buildVideoPreview(session.attachment),
              ),
            ),
            if (session.loading || session.buffering)
              const Center(child: SmallSpinner(size: 36, color: Colors.white)),
          ],
        ),
      ),
    );
  }

  Widget _buildVideoPreview(VideoAttachment attachment) {
    final url =
        attachment.thumbnail ??
        attachment.baseUrl ??
        attachment.previewData ??
        '';
    if (url.isEmpty) {
      return const Icon(Symbols.videocam, color: Colors.white38, size: 64);
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.contain,
      errorWidget: (_, _, _) =>
          const Icon(Symbols.videocam, color: Colors.white38, size: 64),
    );
  }
}

class _VideoErrorView extends StatelessWidget {
  final VoidCallback onRetry;

  const _VideoErrorView({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final buttonStyle = TextButton.styleFrom(foregroundColor: Colors.white);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Symbols.error, color: Colors.white54, size: 64),
          const SizedBox(height: 12),
          Text(
            l10n.videoViewerFailed,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 15),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                style: buttonStyle,
                onPressed: onRetry,
                child: Text(l10n.videoViewerRetry),
              ),
              const SizedBox(width: 8),
              TextButton(
                style: buttonStyle,
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(l10n.videoViewerClose),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ViewerGlassSurface extends StatelessWidget {
  final Widget child;

  const _ViewerGlassSurface({required this.child});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SizedBox(
          width: double.infinity,
          child: GlassSurface(
            borderRadius: BorderRadius.circular(12),
            frostTint: Colors.black.withValues(alpha: 0.28),
            frostSigma: AppFrost.panelSigma,
            liquidTint: Colors.black.withValues(alpha: 0.28),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.12),
              width: 0.5,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _VideoControlPanel extends StatelessWidget {
  final bool compact;
  final VideoPlayerValue? value;
  final Duration fallbackDuration;
  final double? dragValue;
  final double volume;
  final double speed;
  final String? quality;
  final List<String> qualities;
  final VoidCallback onTogglePlay;
  final ValueChanged<double> onVolumeChanged;
  final ValueChanged<double> onSpeedChanged;
  final ValueChanged<String> onQualityChanged;
  final ValueChanged<double> onSeekChanged;
  final ValueChanged<double> onSeekEnd;

  const _VideoControlPanel({
    required this.compact,
    required this.value,
    required this.fallbackDuration,
    required this.dragValue,
    required this.volume,
    required this.speed,
    required this.quality,
    required this.qualities,
    required this.onTogglePlay,
    required this.onVolumeChanged,
    required this.onSpeedChanged,
    required this.onQualityChanged,
    required this.onSeekChanged,
    required this.onSeekEnd,
  });

  @override
  Widget build(BuildContext context) {
    final duration = value?.duration ?? fallbackDuration;
    final position = value?.position ?? Duration.zero;
    final maxMs = duration.inMilliseconds.toDouble();
    final positionMs = position.inMilliseconds.toDouble().clamp(0, maxMs);
    final sliderValue = dragValue ?? positionMs.toDouble();
    final isPlaying = value?.isPlaying ?? false;

    final volumeControl = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSlashIcon(
          icon: Symbols.volume_up,
          slashedIcon: Symbols.volume_off,
          slashed: volume == 0,
          color: Colors.white,
          size: 20,
        ),
        SizedBox(
          width: 112,
          child: _ViewerSlider(
            value: volume,
            max: 1,
            onChanged: onVolumeChanged,
          ),
        ),
      ],
    );
    final playToggle = IconButton(
      key: const ValueKey('video-play-toggle'),
      icon: Icon(
        isPlaying ? Symbols.pause : Symbols.play_arrow,
        color: Colors.white,
        fill: 1,
      ),
      onPressed: onTogglePlay,
    );
    final settings = _VideoSettingsButton(
      speed: speed,
      quality: quality,
      qualities: qualities,
      onSpeedChanged: onSpeedChanged,
      onQualityChanged: onQualityChanged,
    );
    final elapsed = SizedBox(
      width: 42,
      child: Text(
        _formatViewerDuration(position),
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    );
    final seekBar = Expanded(
      child: _ViewerSlider(
        value: maxMs <= 0 ? 0 : sliderValue.clamp(0, maxMs).toDouble(),
        max: maxMs <= 0 ? 1 : maxMs,
        onChanged: maxMs <= 0 ? null : onSeekChanged,
        onChangeEnd: maxMs <= 0 ? null : onSeekEnd,
      ),
    );
    final total = SizedBox(
      width: 42,
      child: Text(
        _formatViewerDuration(duration),
        textAlign: TextAlign.end,
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              playToggle,
              elapsed,
              seekBar,
              total,
              const SizedBox(width: 8),
              volumeControl,
              settings,
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 48,
            child: Stack(
              children: [
                Align(alignment: Alignment.centerLeft, child: volumeControl),
                Center(child: playToggle),
                Align(alignment: Alignment.centerRight, child: settings),
              ],
            ),
          ),
          Row(children: [elapsed, seekBar, total]),
        ],
      ),
    );
  }
}

class _ViewerSlider extends StatelessWidget {
  final double value;
  final double max;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  const _ViewerSlider({
    required this.value,
    required this.max,
    required this.onChanged,
    this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 2,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
        activeTrackColor: Colors.white,
        inactiveTrackColor: Colors.white30,
        thumbColor: Colors.white,
      ),
      child: Slider(
        min: 0,
        max: max,
        value: value.clamp(0, max).toDouble(),
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    );
  }
}

String _formatViewerDuration(Duration duration) {
  final seconds = duration.inSeconds;
  final minutes = seconds ~/ 60;
  if (minutes >= 60) {
    return '${minutes ~/ 60}:${pad2(minutes % 60)}:${pad2(seconds % 60)}';
  }
  return '${pad2(minutes)}:${pad2(seconds % 60)}';
}

class _VideoSettingsButton extends StatelessWidget {
  static const speeds = [0.5, 1.0, 1.2, 1.5, 1.7, 2.0];

  final double speed;
  final String? quality;
  final List<String> qualities;
  final ValueChanged<double> onSpeedChanged;
  final ValueChanged<String> onQualityChanged;

  const _VideoSettingsButton({
    required this.speed,
    required this.quality,
    required this.qualities,
    required this.onSpeedChanged,
    required this.onQualityChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopupMenuButton<String>(
      key: const ValueKey('video-settings'),
      color: MediaAccent.schemeOf(context).surfaceContainerHigh,
      tooltip: l10n.videoViewerSettings,
      icon: const Icon(Symbols.settings, color: Colors.white),
      onSelected: (value) {
        if (value.startsWith('speed:')) {
          onSpeedChanged(double.parse(value.substring(6)));
        } else if (value.startsWith('quality:')) {
          onQualityChanged(value.substring(8));
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          enabled: false,
          height: 38,
          child: Text(
            l10n.videoViewerSpeed,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
        for (final value in speeds)
          PopupMenuItem<String>(
            value: 'speed:$value',
            height: 38,
            child: _SettingChoice(
              label: value == 1
                  ? '1.0x'
                  : '${value.toStringAsFixed(value % 1 == 0 ? 0 : 1)}x',
              selected: value == speed,
            ),
          ),
        if (qualities.length > 1) const PopupMenuDivider(),
        if (qualities.length > 1)
          PopupMenuItem<String>(
            enabled: false,
            height: 38,
            child: Text(
              l10n.videoViewerQuality,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
        if (qualities.length > 1)
          for (final value in qualities)
            PopupMenuItem<String>(
              value: 'quality:$value',
              height: 38,
              child: _SettingChoice(label: value, selected: value == quality),
            ),
      ],
    );
  }
}

class _SettingChoice extends StatelessWidget {
  final String label;
  final bool selected;

  const _SettingChoice({required this.label, required this.selected});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: Colors.white)),
        ),
        if (selected)
          Icon(Symbols.check, color: MediaAccent.of(context), size: 18),
      ],
    );
  }
}

class _CounterShimmer extends StatefulWidget {
  const _CounterShimmer();

  @override
  State<_CounterShimmer> createState() => _CounterShimmerState();
}

class _CounterShimmerState extends State<_CounterShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => Opacity(
        opacity: 0.25 + 0.35 * _controller.value,
        child: Container(
          width: 112,
          height: 17,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(5),
          ),
        ),
      ),
    );
  }
}
