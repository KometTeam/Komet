import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:komet/backend/modules/channel_stats.dart';
import 'package:komet/backend/modules/channel_suggestions.dart';
import 'package:komet/backend/modules/chat_preview.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/backend/modules/pins.dart';
import 'package:komet/backend/modules/comments.dart';
import 'package:komet/backend/modules/upload_service.dart';
import 'package:komet/backend/modules/webapp.dart';
import 'package:komet/frontend/screens/webapp/open_mini_app.dart';
import 'package:komet/frontend/screens/webapp/web_app_bridge.dart'
    show WebAppEntryPoint;
import 'package:komet/core/media/clipboard/clipboard_media.dart';
import 'package:komet/core/media/clipboard/pasted_attachment.dart';
import 'package:komet/core/media/gallery_source.dart';
import 'package:komet/core/utils/format.dart';
import 'package:komet/frontend/screens/chats/chat_info_screen.dart';
import 'package:komet/frontend/screens/contacts/open_contact_profile.dart';
import 'package:komet/frontend/screens/chats/chat_list_screen.dart';
import 'package:komet/frontend/screens/chats/poll_create_screen.dart';
import 'package:komet/frontend/widgets/custom_notification.dart';
import 'package:komet/frontend/widgets/quick_replies_dialog.dart';
import 'package:komet/core/storage/quick_reply_store.dart';
import 'package:komet/frontend/widgets/keyboard_cover.dart';
import 'package:komet/frontend/widgets/hint_bubble.dart';
import 'package:komet/frontend/widgets/undo_notification.dart';
import 'package:komet/backend/modules/pending_message_deletions.dart';
import 'package:komet/frontend/screens/chats/chat_removal_undo.dart';
import 'package:komet/frontend/widgets/chat_menu_overlay.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../../../main.dart';
import '../../../l10n/app_localizations.dart';
import '../lock/archive_gate.dart';
import '../../../backend/api.dart';
import '../../../backend/modules/messages.dart';
import '../../../backend/modules/contacts.dart';
import '../../../models/animoji.dart';
import '../../../backend/modules/complaints.dart';
import '../../../core/config/server_limits.dart';
import '../../../core/calls/call_controller.dart';
import '../../../core/media/tlottie/tlottie.dart';
import '../../../core/protocol/opcode_map.dart';
import '../../../core/protocol/packet.dart';
import '../../../core/push/notification_bridge.dart';
import '../../../core/push/push_service.dart';
import '../../../core/storage/app_database.dart';
import '../../../core/storage/chat_activity_store.dart';
import '../../../core/storage/chat_members_store.dart';
import '../../../core/crypto/chat_crypto_service.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/crypto/message_decryption_cache.dart';
import '../../../core/crypto/outgoing_message_policy.dart';
import '../../../core/storage/chat_encryption_store.dart';
import '../../../core/storage/chat_wallpaper_store.dart';
import '../../../core/storage/token_storage.dart';
import '../../../core/storage/draft_store.dart';
import '../../../core/utils/desktop_platform.dart';
import '../../../core/storage/archived_chats_store.dart';
import '../../../core/cache/chat_scroll_memory.dart';
import '../../../core/cache/info_cache.dart';
import '../../../core/links/message_link_token.dart';
import '../../../core/cache/message_session_cache.dart';
import '../../../core/utils/haptics.dart';
import '../../../core/utils/emoji_keyword_index.dart';
import '../../../models/admin_rights.dart';
import '../../../models/chat_pins.dart';
import '../../../models/chat_reaction_settings.dart';
import '../../../core/utils/logger.dart';
import '../../../core/utils/message_splitter.dart';
import '../../../core/utils/route_settle.dart';
import '../../../core/config/app_cache_extent.dart';
import '../../../core/config/app_swipe_back_desktop.dart';
import 'chat/chat_prank_controller.dart';
import 'chat/chat_controller.dart';
import 'chat/pinned_bar_controller.dart';
import 'chat/message_flight.dart';
import 'chat/read_marker_gate.dart';
import 'chat/chat_scroll_navigator.dart';
import 'chat/view/anchored_message_list.dart';
import 'chat/view/pinned_message_bar.dart';
import 'chat/voice_record_controller.dart';
import 'chat/video_note_controller.dart';
import 'chat/command_panel_controller.dart';
import 'chat/sticker_panel_controller.dart';
import 'chat/composer_height.dart';
import 'chat/channel_recommendations.dart';
import 'chat/channel_views.dart';
import 'chat/view/channel_recommendations_view.dart';
import '../../widgets/theme_wallpaper.dart';
import 'chat/chat_search_controller.dart';
import 'chat/message_search_result.dart';
import 'chat/typing_label.dart';
import 'chat/view/chat_intro_cards.dart';
import 'chat/upload_status.dart';
import 'chat/message_media_draft.dart';
import 'chat/mention_panel_controller.dart';
import 'chat/chat_media_send_controller.dart';
import 'chat/chat_text_send_controller.dart';
import '../../../backend/modules/forward_sender.dart';
import '../../../backend/modules/outgoing_reply.dart';
import 'chat/view/greeting_sticker_card.dart';
import 'chat/view/message_list_decorations.dart';
import 'chat/view/message_enter.dart';
import 'chat/view/message_row_widgets.dart';
import 'chat/view/scroll_down_button.dart';
import 'chat/view/throttled_message_scrollbar.dart';
import 'chat/view/chat_app_bar.dart';
import 'chat/view/composer_area.dart';
import 'chat/view/composer_input.dart' show BotStartPrompt;
import 'chat/view/chat_body_layout.dart';
import 'chat/view/chat_drop_zone.dart';
import 'chat/view/recording_options_sheet.dart';
import 'chat/view/shimmer_loading.dart';
import 'chat/view/voice_draft.dart';
import '../../../core/config/app_visual_style.dart';
import '../../../core/config/app_chat_chrome.dart';
import 'package:komet/core/config/app_composer_background.dart';
import 'package:komet/core/config/app_composer_style.dart';
import '../../../core/config/komet_settings.dart';
import '../../../models/attachment.dart';
import '../../../models/contact_info.dart';
import '../../../models/sticker.dart';
import '../../commands/commands.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/split_send_confirm.dart';
import '../../widgets/rich_message_controller.dart';
import '../../../core/utils/text_format.dart';
import '../../widgets/call_link_handler.dart';
import '../../widgets/direct_call.dart';
import '../../widgets/connection_status.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/selectable_message_text.dart';
import '../../widgets/sheet_helpers.dart';
import '../../widgets/photo_viewer.dart';
import '../../widgets/message_actions_overlay.dart';
import '../../widgets/lottie_image.dart';
import '../../widgets/no_chat_access_card.dart';
import '../../widgets/attachment/attachment_sheet.dart';
import '../../widgets/attachment/paste_preview_sheet.dart';
import '../../widgets/sticker_pack_sheet.dart';
import '../../widgets/swipe_to_pop.dart';
import '../../widgets/swipe_route.dart';
import '../../widgets/route_probe.dart';
import '../../widgets/swipe_to_reply.dart';
import '../../widgets/scroll_keyboard_dismiss.dart';
import '../../widgets/reload_on_reconnect.dart';
import '../../widgets/schedule_time_picker.dart';
import '../../widgets/send_options_menu.dart';
import '../../widgets/chat_wallpaper_sheet.dart';
import '../../widgets/chat_wallpaper_view.dart' show WallpaperImages;
import 'pinned_messages_screen.dart';
import 'scheduled_messages_screen.dart';
import 'chat_encryption_screen.dart';
import 'e2ee_screen.dart';
import 'chat_wallpaper_preview_screen.dart';
import 'profile_action_sheets.dart';
import '../../../core/media/media_playback.dart';
import '../../../core/media/voice_audio_controller.dart';
import '../../../core/utils/download_history.dart';
import '../../../core/utils/download_progress.dart';
import '../../../core/utils/file_download.dart';
import '../../../core/utils/media_cache.dart';
import '../../../core/utils/media_cache_names.dart';
import '../../../core/utils/media_saver.dart';
import '../../../core/utils/save_file_as.dart';
import '../../widgets/attachment/bubbles/file_bubble.dart';
import '../../../core/config/app_shape.dart';
import '../../../core/config/ios_release.dart';
import '../../../core/security/app_lock.dart';
import '../../widgets/first_frame_clock.dart';

class _DateSeparatorItem {
  final DateTime date;
  final GlobalKey key;
  _DateSeparatorItem(this.date, this.key);
}

class _MessageItem {
  final CachedMessage message;
  final int index;
  const _MessageItem(this.message, this.index);
}

class _UnreadSeparatorItem {
  const _UnreadSeparatorItem();
}

class ReplyRequest {
  final int sourceChatId;
  final CachedMessage message;

  const ReplyRequest({required this.sourceChatId, required this.message});
}

class ChatScreen extends StatefulWidget {
  final int chatId;
  final String name;
  final String imageUrl;
  final String chatType;
  final bool? channelSubscribed;
  final bool embedded;
  final bool preview;
  final VoidCallback? onClose;
  final ForwardRequest? forwardRequest;
  final ReplyRequest? replyRequest;
  final String? initialMessageId;
  final int? initialMessageTime;
  final String? commentPostId;
  final CachedMessage? postMessage;
  final String? botStartPayload;
  final String? initialText;

  const ChatScreen({
    super.key,
    required this.chatId,
    required this.name,
    required this.imageUrl,
    required this.chatType,
    this.channelSubscribed,
    this.embedded = false,
    this.preview = false,
    this.onClose,
    this.forwardRequest,
    this.replyRequest,
    this.initialMessageId,
    this.initialMessageTime,
    this.commentPostId,
    this.postMessage,
    this.botStartPayload,
    this.initialText,
  });

  static final List<_ChatScreenState> _open = [];

  static bool revealOpenChat(int chatId) {
    for (final screen in _open.reversed) {
      if (screen._screen.chatId != chatId || !screen.mounted) continue;
      final route = ModalRoute.of(screen.context);
      if (route == null) return false;
      Navigator.of(screen.context).popUntil((r) => r == route);
      return true;
    }
    return false;
  }

  static bool startBotInVisibleChat(int chatId, String startPayload) {
    for (final screen in _open.reversed) {
      if (screen._screen.chatId != chatId) continue;
      if (!screen.mounted || !screen._isRouteCurrent) continue;
      unawaited(screen._sendBotStart(startPayload));
      return true;
    }
    return false;
  }

  @override
  State<ChatScreen> createState() => _ChatScreenGateState();
}

class _ChatScreenGateState extends State<ChatScreen> {
  void _back() {
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) => ArchivedChatGate(
    chatId: widget.chatId,
    onBack: _back,
    builder: (_) => _ChatScreenBody(screen: widget),
  );
}

class _ChatScreenBody extends StatefulWidget {
  const _ChatScreenBody({required this.screen});

  final ChatScreen screen;

  @override
  State<_ChatScreenBody> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<_ChatScreenBody>
    with TickerProviderStateMixin, WidgetsBindingObserver, ReloadOnReconnect {
  ChatScreen get _screen => widget.screen;
  final RichMessageController _messageController = RichMessageController();
  final FocusNode _messageFocusNode = FocusNode();
  double _keyboardReserve = 0;
  bool _keyboardWasOpen = false;
  Timer? _keyboardClosedCheck;
  static const Duration _keyboardClosedConfirm = Duration(milliseconds: 250);
  static const Duration _scheduledPartGap = Duration(seconds: 1);
  bool _coversKeyboard = false;
  final ChatScrollController _scrollController = ChatScrollController();
  bool _userDidScroll = false;
  int? _unreadAnchorTime;
  ChatScrollPoint? _restorePoint;
  bool _scrollCaptureScheduled = false;
  bool _awaitingPosition = false;
  bool _initialPositionDone = false;
  bool _positioningInFlight = false;
  int _historyAutoloadSuppressCount = 0;
  bool get _historyAutoloadSuppressed => _historyAutoloadSuppressCount > 0;
  int _readMarkTime = 0;
  int _unreadAfterMark = 0;
  late final ReadMarkerGate _readMarker = ReadMarkerGate(
    onFlush: _updateReadMarker,
  );
  final GlobalKey _listKey = GlobalKey();
  final GlobalKey _unreadSeparatorKey = GlobalKey();
  final Object _profileHeroTag = UniqueKey();
  final ValueNotifier<bool> _hasText = ValueNotifier(false);
  SlashCommand? _selectedCommand;
  bool _commandExecuting = false;
  Map<String, TextEditingController> _commandArgumentControllers = {};
  Map<String, FocusNode> _commandArgumentFocusNodes = {};
  bool _isLoading = true;
  bool _encryptionEnabled = false;
  final ValueNotifier<bool> _showAttachmentPanel = ValueNotifier(false);
  bool _pastePending = false;
  late final StickerPanelController _stickers;
  final ValueNotifier<UploadStatus> _uploadStatus = ValueNotifier(
    const UploadStatus(),
  );
  late final ChatMediaSendController _mediaSend;
  StreamSubscription<Packet>? _pushSub;
  StreamSubscription<Object>? _reactionUpdatesSub;
  StreamSubscription<List<CachedMessage>>? _forwardedSub;
  StreamSubscription<MessageEvent>? _messageEventSub;
  StreamSubscription<Map<String, CommentsInfo>>? _commentsInfoSub;
  StreamSubscription<CommentAddedEvent>? _commentSub;
  final Map<String, int> _commentCounts = {};
  final Set<String> _commentCountsRequested = {};
  bool get _commentsMode => _screen.commentPostId != null;
  bool _commentsLoadingMore = false;
  bool _commentsHasMore = true;
  StreamSubscription<SessionState>? _connSub;
  final Map<String, ValueNotifier<Map<String, dynamic>?>> _reactionNotifiers =
      {};
  final ValueNotifier<ReactionAnimationEvent?> _reactionAnimation =
      ValueNotifier(null);
  int _reactionAnimationToken = 0;
  final ValueNotifier<int> _scheduledCount = ValueNotifier(0);

  late final VoiceRecordController _voiceRec = VoiceRecordController(
    contextOf: () => context,
    isMounted: () => mounted,
    myId: () => _myId,
    onRecorded: _mediaSend.sendVoice,
    onRecordedWithOptions: _mediaSend.sendVoiceWithOptions,
  );

  late final VideoNoteController _note = VideoNoteController(
    contextOf: () => context,
    isMounted: () => mounted,
    onRecorded: _mediaSend.sendVideoNote,
    onRecordedWithOptions: _mediaSend.sendVideoNoteWithOptions,
    formatElapsed: formatVoiceElapsed,
    bottomInset: () => _composerHeight.value,
  );

  StreamSubscription<UploadJobEvent>? _uploadEventSub;

  ValueListenable<List<UploadBytes>>? _photoProgressFor(CachedMessage m) =>
      UploadService.instance.progressFor(m.id);

  VoidCallback? _cancelUploadFor(CachedMessage m) =>
      UploadService.instance.progressFor(m.id) == null
      ? null
      : () => UploadService.instance.cancel(m.id);

  void Function(int index)? _cancelUploadItemFor(CachedMessage m) =>
      UploadService.instance.progressFor(m.id) == null
      ? null
      : (index) => UploadService.instance.cancelItem(m.id, index);

  ValueNotifier<Map<String, dynamic>?> _reactionNotifierFor(CachedMessage m) {
    final existing = _reactionNotifiers[m.id];
    if (existing != null) return existing;
    final info = m.payload?['reactionInfo'];
    final notifier = ValueNotifier<Map<String, dynamic>?>(
      info is Map ? Map<String, dynamic>.from(info) : null,
    );
    _reactionNotifiers[m.id] = notifier;
    return notifier;
  }

  final ValueNotifier<ChatReactionSettings?> _reactionSettings = ValueNotifier(
    null,
  );

  Future<void> _loadReactionSettings() async {
    final type = _screen.chatType;
    if (_commentsMode) return;
    if (type != 'CHAT' && type != 'GROUP' && type != 'CHANNEL') return;
    _reactionUpdatesSub = chatAdminModule.reactionUpdates
        .where((update) => update.chatId == _screen.chatId)
        .listen((update) => _reactionSettings.value = update.settings);
    try {
      final settings = await chatAdminModule.reactionSettingsFor(_screen.chatId);
      if (mounted) _reactionSettings.value = settings;
    } catch (_) {}
  }

  void _onForwardedHere(List<CachedMessage> messages) {
    if (!mounted) return;
    var added = false;
    for (final message in messages) {
      if (message.chatId != _screen.chatId) continue;
      if (_chatController.containsId(message.id)) continue;
      _chatController.addMessage(message);
      added = true;
    }
    if (added) _bumpMessages();
  }

  bool _reactionAllowed(Map<String, dynamic>? current, String emoji) {
    final settings = _reactionSettings.value;
    if (settings == null) return true;
    final yours = current?['yourReaction']?.toString();
    if (yours != null &&
        EmojiKeywordIndex.normalize(yours) ==
            EmojiKeywordIndex.normalize(emoji)) {
      return true;
    }
    return settings.allowsOn(
      emoji,
      ChatReactionSettings.presentWithoutMine(current),
    );
  }

  void _reactToMessage(
    CachedMessage message,
    String emoji, {
    bool emphasize = false,
  }) {
    if (message.isControl || message.id.startsWith('temp_')) return;
    final notifier = _reactionNotifierFor(message);
    final previous = notifier.value;
    if (!_reactionAllowed(previous, emoji)) {
      Haptics.error();
      showHintBubble(
        _messageKeys[message.id]?.currentContext ?? context,
        AppLocalizations.of(context)!.reactionUnavailable,
      );
      return;
    }
    final applied = _applyLocalReaction(previous, emoji);
    notifier.value = applied;
    final isToggleOff = applied == null || applied['yourReaction'] == null;
    unawaited(
      _sendReaction(
        message,
        emoji,
        isToggleOff,
        previous,
        emphasize: emphasize,
      ),
    );
  }

  Future<void> _sendReaction(
    CachedMessage message,
    String emoji,
    bool isToggleOff,
    Map<String, dynamic>? previous, {
    required bool emphasize,
  }) async {
    ({bool ok, Map<String, dynamic>? info}) result;
    try {
      result = isToggleOff
          ? await messagesModule.cancelReaction(_screen.chatId, message.id)
          : await messagesModule.setReaction(_screen.chatId, message.id, emoji);
    } catch (_) {
      result = (ok: false, info: null);
    }
    if (!mounted) return;
    final notifier = _reactionNotifiers[message.id];
    if (notifier == null) return;
    if (!result.ok) {
      notifier.value = previous;
      Haptics.error();
      showHintBubble(
        _messageKeys[message.id]?.currentContext ?? context,
        AppLocalizations.of(context)!.chatScreenReactionUpdateFailed,
      );
      return;
    }
    notifier.value = result.info;
    _applyReactionInfoToMessage(message.id, result.info);
    final appliedReaction = result.info?['yourReaction']?.toString();
    if (!isToggleOff &&
        appliedReaction != null &&
        EmojiKeywordIndex.normalize(appliedReaction) ==
            EmojiKeywordIndex.normalize(emoji)) {
      final event = ReactionAnimationEvent(
        messageId: message.id,
        emoji: appliedReaction,
        token: ++_reactionAnimationToken,
        emphasized: emphasize,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reactionAnimation.value = event;
      });
    }
  }

  void _applyReactionInfoToMessage(
    String messageId,
    Map<String, dynamic>? info,
  ) {
    final idx = _chatController.indexOfId(messageId);
    if (idx == -1) return;
    final payload = <String, dynamic>{...?_messages[idx].payload};
    if (info == null) {
      payload.remove('reactionInfo');
    } else {
      payload['reactionInfo'] = info;
    }
    _chatController.setMessageAt(idx, _messages[idx].copyWith(payload: payload));
  }

  Map<String, dynamic>? _applyLocalReaction(
    Map<String, dynamic>? current,
    String emoji,
  ) {
    final counters = <String, int>{};
    final order = <String>[];
    final rawCounters = current?['counters'];
    if (rawCounters is List) {
      for (final c in rawCounters) {
        if (c is! Map) continue;
        final r = c['reaction']?.toString();
        if (r == null || r.isEmpty) continue;
        final n = c['count'];
        counters[r] = n is int ? n : 0;
        order.add(r);
      }
    }

    void decrement(String key) {
      final next = (counters[key] ?? 1) - 1;
      if (next <= 0) {
        counters.remove(key);
        order.remove(key);
      } else {
        counters[key] = next;
      }
    }

    final prev = current?['yourReaction']?.toString();
    String? your;
    if (prev != null &&
        EmojiKeywordIndex.normalize(prev) ==
            EmojiKeywordIndex.normalize(emoji)) {
      decrement(prev);
      your = null;
    } else {
      if (prev != null && prev.isNotEmpty) decrement(prev);
      if (!counters.containsKey(emoji)) order.add(emoji);
      counters[emoji] = (counters[emoji] ?? 0) + 1;
      your = emoji;
    }

    if (counters.isEmpty) return null;
    final total = counters.values.fold<int>(0, (a, b) => a + b);
    return {
      'counters': [
        for (final key in order) {'reaction': key, 'count': counters[key]},
      ],
      'yourReaction': ?your,
      'totalCount': total,
    };
  }

  void _pruneReactionNotifiers() {
    final liveIds = _messages.map((m) => m.id).toSet();
    final dead = _reactionNotifiers.keys
        .where((id) => !liveIds.contains(id))
        .toList();
    for (final id in dead) {
      _reactionNotifiers.remove(id)?.dispose();
    }
    _messageKeys.removeWhere((id, _) => !liveIds.contains(id));
  }

  int _otherStatus = 0;
  int? _otherSeenTime;

  final ValueNotifier<CachedMessage?> _replyTo = ValueNotifier(null);
  final ValueNotifier<ForwardRequest?> _pendingForward = ValueNotifier(null);
  static const bool _crossChatReplySupported = false;
  late final ChatTextSendController _textSend;

  late final RouteSettle _routeSettle = RouteSettle(isMounted: () => mounted);
  final ValueNotifier<bool> _routeSettled = ValueNotifier(false);
  ModalRoute<Object?>? _route;

  late final ChatSearchController _search;
  late final AnimationController _searchAnim;
  final FocusNode _searchFocusNode = FocusNode();

  late final ChatPrankController _prank = ChatPrankController(
    vsync: this,
    contextOf: () => context,
    isMounted: () => mounted,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );
  final ValueNotifier<String> _headerStatusNotifier = ValueNotifier('');
  final ValueNotifier<int> _otherReadTime = ValueNotifier(0);
  late final AnimationController _attachAnim;
  late final CommandPanelController _commandPanel;
  late final MentionPanelController _mentionPanel;

  late AnimationController _shimmerController;
  Timer? _shimmerStartTimer;
  bool _previewChat = false;
  bool _subscribing = false;
  String? _channelLink;
  final ChatController _chatController = ChatController();
  late final ChatScrollNavigator _scrollNav;

  List<CachedMessage> get _messages => _chatController.messages;
  set _messages(List<CachedMessage> v) => _chatController.messages = v;
  ValueNotifier<int> get _messagesRev => _chatController.messagesRev;
  bool get _historyKickedOff => _chatController.historyKickedOff;
  set _historyKickedOff(bool v) => _chatController.historyKickedOff = v;

  final GlobalKey _messageListKey = GlobalKey();
  _ChatMessageList? _messageListWidget;
  final Set<String> _deletingIds = {};
  PendingUndo? _pendingUnpin;
  String? _pendingUnpinId;

  late final PinnedBarController _pinnedBar = PinnedBarController(
    onNeedOlder: _loadOlderPins,
  );
  ValueListenable<ChatPins?>? _pins;
  final Map<String, ({CachedMessage source, CachedMessage marked})> _pinMarked =
      {};
  bool _pinnedBarSyncScheduled = false;
  bool _pinnedBarReleased = false;

  static const double _avgMessageHeight = 72.0;
  static const double _historyPrefetchExtent = _avgMessageHeight * 8;
  static const double _glossyHeaderHeight = 76.0;
  static const double _pinnedBannerLift = 6.0;
  static const double _unreadSeparatorHeight = 30.0;
  static const double _unreadSeparatorInset = 72.0;
  static const double _unreadAnchorFallbackAlignment = 0.3;

  final BackdropKey _barBackdrop = BackdropKey();
  final BackdropKey _pillBackdrop = BackdropKey();
  bool get _isLoadingMore => _chatController.isLoadingMore;
  set _isLoadingMore(bool v) => _chatController.isLoadingMore = v;
  bool get _hasMoreHistory => _chatController.hasMoreHistory;
  set _hasMoreHistory(bool v) => _chatController.hasMoreHistory = v;
  List<Object>? _combinedItemsCache;
  int? _combinedItemsKey;
  bool _floatingDateScheduled = false;
  int get _myId => _chatController.myId;
  set _myId(int v) => _chatController.myId = v;
  CachedChat? chat;
  bool _peerIsBot = false;
  bool _peerOfficial = false;
  bool _peerKindKnown = false;
  bool _greetingMounted = false;
  bool _botStartRequested = false;
  bool _botStartPressed = false;
  ChatWallpaper? _wallpaper;

  bool get _composerFrosted =>
      AppComposerBackground.current.value != ComposerBackground.standard;

  bool get _composerUnderlap =>
      AppChatChrome.current.value != ChatChromeStyle.color || _composerFrosted;

  bool get _materialComposer =>
      !ComposerChrome.isGlossy(AppComposerStyle.current.value);

  bool get _composerPaintsSurface {
    if (!_commentsMode &&
        _screen.chatType == 'CHANNEL' &&
        _pendingForward.value == null) {
      return false;
    }
    return _materialComposer && !_composerFrosted;
  }

  bool get _liquidChrome =>
      AppVisualStyle.current.value.glossyChrome &&
      ChatChromeMaterial.isLiquid(AppChatChrome.current.value);

  ChatChromeStyle get _effectiveChrome {
    final chrome = AppChatChrome.current.value;
    if (chrome == ChatChromeStyle.liquidGlass) {
      return ChatChromeStyle.transparent;
    }
    return chrome;
  }

  bool get _chromeVignette =>
      _effectiveChrome == ChatChromeStyle.none && _wallpaper == null;

  late final ComposerHeight _composerHeight;
  ChannelRecommendations? _recommendations;
  ChannelViews? _channelViewsStore;
  final ValueNotifier<double> _pinnedBannerHeight = ValueNotifier(0);

  final ValueNotifier<DateTime?> _floatingDate = ValueNotifier(null);
  Timer? _floatingDateTimer;
  late final AnimationController _floatingDateAnimController;
  late final CurvedAnimation _floatingDateCurved;
  late final AnimationController _scrollDownAnimController;
  late final CurvedAnimation _scrollDownCurved;
  final Set<String> _deferredIds = <String>{};
  final Map<int, GlobalKey> _separatorKeys = {};
  final ValueNotifier<MessageFlight?> _flight = ValueNotifier(null);
  final Set<String> _enteringIds = {};
  final ValueNotifier<int> _otherUnread = ValueNotifier(0);
  final ValueNotifier<bool> _animojiHold = ValueNotifier(true);

  final ValueNotifier<Set<String>> _selectedIds = ValueNotifier(const {});
  final ValueNotifier<Offset?> _textSelectionDrag = ValueNotifier(null);
  final ValueNotifier<
    ({
      String id,
      Offset pos,
      MessageTextSelectionGranularity granularity,
      bool showHandles,
      bool suppressed,
    })?
  >
  _textSelection = ValueNotifier(null);
  final MessageTextSelectionController _textSelectionController =
      MessageTextSelectionController();
  String? _textRangeAnchorId;
  bool _draggingMessageRange = false;
  bool _textSelectionFromTouch = false;
  bool _selectionPointerRoute = false;
  Timer? _selectScrollTimer;
  Offset? _selectScrollPosition;
  Offset? _lastSelectionDragPosition;
  late final AnimationController _selectionAnim;

  bool get _selectionMode => _selectedIds.value.isNotEmpty;

  void _prewarmQuickReactions() {
    if (!mounted || !TlottieEngine.instance.available) return;
    final dpr = (MediaQuery.maybeOf(context)?.devicePixelRatio ?? 2.0).clamp(
      1.0,
      2.0,
    );
    final px = ((44.0 * dpr).clamp(96.0, 512.0) / 32).ceil() * 32;
    for (final a in animojiModule.quickAnimojis) {
      for (final url in [a.lottieUrl, a.lottiePlayUrl]) {
        if (url != null && url.isNotEmpty) {
          unawaited(TlottieEngine.instance.prewarm(url, px));
        }
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _previewChat = _screen.channelSubscribed == false;
    _chatController.chatId = _screen.chatId;
    _chatController.isMounted = () => mounted;
    _mediaSend = ChatMediaSendController(
      chatController: _chatController,
      showAttachmentPanel: _showAttachmentPanel,
      uploadStatus: _uploadStatus,
      bumpMessages: _bumpMessages,
      scrollToBottom: () => _scrollNav.scrollToBottom(),
      setLastSentId: (id) => _noteSent(id, fly: false),
      notify: (msg) {
        if (mounted) showCustomNotification(context, msg);
      },
      isMounted: () => mounted,
      encryptionEnabled: () => _encryptionEnabled,
      encryptOutgoing: _encryptOutgoing,
      markHasScheduled: _markHasScheduled,
      confirmSend: _confirmSend,
      takeReply: () => _commentsMode ? null : _textSend.takeReply(),
    );
    if (!_commentsMode && !_screen.preview) ChatScreen._open.add(this);
    if (!_screen.preview) {
      unawaited(PushService.clearChatNotification(_screen.chatId));
    }
    if (!_commentsMode && !_screen.preview) {
      unawaited(NotificationBridge.instance.pushActiveChat(_screen.chatId));
    }
    unawaited(
      animojiModule
          .ensureLoaded()
          .then((_) {
            _prewarmQuickReactions();
            if (mounted) _bumpMessages();
          })
          .catchError((_) {}),
    );
    stickersModule.ensureFavoritesLoaded().ignore();
    WidgetsBinding.instance.addObserver(this);
    _messageFocusNode.addListener(_onComposerFocusChanged);
    KeyboardCover.instance.active.addListener(_onKeyboardCoverChanged);
    _uploadEventSub = UploadService.instance.events.listen(
      _mediaSend.onUploadEvent,
    );
    _mediaSend.syncUploadStatus();
    chats.chatsChanged.addListener(_onChatsBump);
    _messageController.addListener(_onTextChanged);
    _scrollController.addListener(_onScrollForDate);
    _scrollController.addListener(_maybeLoadMoreHistory);
    _scrollController.addListener(_recordScrollPixels);
    _scrollController.addListener(_scheduleReadMarker);
    _scrollController.addListener(_followPinnedBar);
    if (!_screen.preview) MediaPlayback.instance.enterChat(_screen.chatId);
    AppVisualStyle.current.addListener(_onVisualStyleChanged);
    AppChatChrome.current.addListener(_onVisualStyleChanged);
    AppComposerStyle.current.addListener(_onVisualStyleChanged);
    AppComposerBackground.current.addListener(_onVisualStyleChanged);
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    _attachAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      reverseDuration: const Duration(milliseconds: 240),
    );
    _stickers = StickerPanelController(
      vsync: this,
      onSendTyping: () => messagesModule.sendTyping(_screen.chatId, 'STICKER'),
      softKeyboard: !isDesktopPlatform,
    );
    _composerHeight = ComposerHeight(_stickers);
    if (_channelFeed) {
      _recommendations = ChannelRecommendations(
        chatId: _screen.chatId,
        fetch: () => ChannelSuggestions.forChannel(
          api,
          _screen.chatId,
          accountId: _myId,
          ownChannelIds: chats
              .chatsSnapshot()
              .where((chat) => chat.type == 'CHANNEL')
              .map((chat) => chat.id),
        ),
        join: (channel) => chats.joinChannel(api, channel.link, _myId),
      );
    }
    _showAttachmentPanel.addListener(_onAttachPanelToggle);
    _commandPanel = CommandPanelController(
      vsync: this,
      textOf: () => _messageController.text,
      onSelected: _onCommandSelected,
    );
    _mentionPanel = MentionPanelController(
      vsync: this,
      chatId: _screen.chatId,
      enabled: _mentionsAvailable,
      selfId: () => _myId,
      valueOf: () => _messageController.value,
      onSelected: _onMentionSelected,
      loadSelf: _ownMentionCandidate,
    );
    _selectionAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 200),
    );
    _searchAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _search = ChatSearchController(
      chatId: _screen.chatId,
      isMounted: () => mounted,
    );
    _textSend = ChatTextSendController(
      chatController: _chatController,
      messageController: _messageController,
      hasText: _hasText,
      replyTo: _replyTo,
      pendingForward: _pendingForward,
      commentsMode: _commentsMode,
      commentPostId: _screen.commentPostId,
      bumpMessages: _bumpMessages,
      scrollToBottom: () => _scrollNav.scrollToBottom(),
      focusComposer: _messageFocusNode.requestFocus,
      setLastSentId: (id) => _noteSent(id, fly: true),
      notify: (msg) {
        if (mounted) showCustomNotification(context, msg);
      },
      isMounted: () => mounted,
      l10nOf: () => AppLocalizations.of(context)!,
      chatOf: () => chat,
      encryptOutgoing: _encryptOutgoing,
      executeCommand: _executeCommand,
      checkPrankTrigger: _prank.checkTrigger,
      confirmSend: _confirmSend,
      partLimit: _partLimit,
    );
    final incomingReply = _screen.replyRequest;
    if (incomingReply != null) {
      _replyTo.value = incomingReply.message;
      _textSend.replySourceChatId =
          incomingReply.sourceChatId == _screen.chatId
          ? null
          : incomingReply.sourceChatId;
    }
    _pendingForward.value = _screen.forwardRequest;
    _pushSub = api.pushStream
        .where(
          (p) =>
              p.opcode == Opcode.notifMark ||
              p.opcode == Opcode.notifTyping ||
              p.opcode == Opcode.notifMsgDelayed,
        )
        .listen(_onIncomingPush);
    _messageEventSub = chats.messageEvents
        .where((e) => e.chatId == _screen.chatId)
        .listen(_onMessageEvent);
    if (_commentsMode) {
      _commentSub = commentsModule.commentStream
          .where(
            (e) =>
                e.chatId == _screen.chatId && e.postId == _screen.commentPostId,
          )
          .listen(_onLiveComment);
    } else {
      // #***! тип из маршрута бывает запасным (CHAT/DIALOG), а канал
      // #***! узнаём позже из chat; счётчики слушаем в любом чате
      _commentsInfoSub = commentsModule.infoStream.listen(_onCommentsInfo);
    }
    ChatActivityStore.instance
        .listenable(_screen.chatId)
        .addListener(_recomputeHeaderStatus);
    ChatMembersStore.instance
        .listenable(_screen.chatId)
        .addListener(_recomputeHeaderStatus);
    _connSub = api.stateStream.listen((state) {
      if (!mounted) return;
      _recomputeHeaderStatus();
      if (state == SessionState.online) _requestCommentCounts();
    });
    debugForceOffline.addListener(_recomputeHeaderStatus);
    PresenceFetch.revision.addListener(_onPresenceChanged);
    ContactsModule.revision.addListener(_onContactsChanged);
    _floatingDateAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 380),
    );
    _floatingDateCurved = CurvedAnimation(
      parent: _floatingDateAnimController,
      curve: Curves.easeOut,
      reverseCurve: Curves.easeIn,
    );
    _scrollDownAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 180),
    );
    _scrollDownCurved = CurvedAnimation(
      parent: _scrollDownAnimController,
      curve: Curves.easeOut,
      reverseCurve: Curves.easeIn,
    );
    _scrollNav = ChatScrollNavigator(
      scrollController: _scrollController,
      chatController: _chatController,
      shimmerController: _shimmerController,
      scrollDownAnimController: _scrollDownAnimController,
      readMarker: _readMarker,
      listKey: _listKey,
      existingKeyFor: (id) => _messageKeys[id],
      loadMessageWindow: _loadMessageWindow,
      resetToLatest: _resetToLatest,
      flushDeferredMessages: _flushDeferredMessages,
      isDeferred: (id) => _deferredIds.contains(id),
      hasDeferredMessages: () => _deferredIds.isNotEmpty,
      bumpMessages: _bumpMessages,
      isMounted: () => mounted,
      notifyState: setState,
      showNotification: (message) => showCustomNotification(context, message),
      localizations: () => AppLocalizations.of(context)!,
      initialMessageIdOf: () => _screen.initialMessageId,
      initialMessageTimeOf: () => _screen.initialMessageTime,
      onNavigated: _maybeLoadMoreHistory,
      onJump: _pinnedBar.release,
    );
    _scrollController.addListener(_scrollNav.updateScrollDownVisible);

    _wallpaper = _knownWallpaper();
    _primeFromMemory();
    unawaited(_fastPreloadCache());
    unawaited(_loadParticipantsCount());
    WidgetsBinding.instance.addPostFrameCallback(_onFirstFrameRendered);
  }

  @override
  void reloadAfterReconnect() {
    if (!_historyKickedOff) return;
    unawaited(_loadHistory());
    unawaited(_loadPins());
    unawaited(_loadParticipantsCount());
  }

  Future<void> _loadParticipantsCount() async {
    if (_commentsMode) return;
    if (_screen.chatType != 'CHAT' && _screen.chatType != 'CHANNEL') return;
    final info = await chats.getChatInfo(api, _screen.chatId);
    if (!mounted) return;
    if (_screen.chatType == 'CHANNEL') {
      final link = info?['link'];
      if (link is String && link.isNotEmpty) _channelLink = link;
    }
  }

  Future<void> _loadPeerKind() async {
    if (_screen.chatType != 'DIALOG' || _myId == 0) return;
    final peerId = _screen.chatId ^ _myId;
    if (peerId <= 0) return;
    final cached = ContactInfoFetch.peek(peerId);
    if (cached != null) _applyPeerInfo(peerId, cached);
    final info = await ContactInfoFetch.get(peerId);
    if (info != null) _applyPeerInfo(peerId, info);
    if ((info ?? cached)?.isBot ?? false) {
      unawaited(BotInfoFetch.get(peerId));
    }
  }

  void _applyPeerInfo(int peerId, ContactInfo info) {
    if (!mounted) return;
    if (_takePeerInfo(peerId, info)) setState(() {});
  }

  bool _takePeerInfo(int peerId, ContactInfo info) {
    final avatar = info.avatarUrl;
    final avatarIsNew =
        avatar != null &&
        avatar.isNotEmpty &&
        ContactCache.getAvatar(peerId) != avatar;
    if (avatarIsNew) ContactCache.putAvatar(peerId, avatar);
    ContactCache.putOptions(peerId, info.options.toSet());
    final official = info.isOfficial;
    if (_peerKindKnown &&
        _peerIsBot == info.isBot &&
        _peerOfficial == official &&
        !avatarIsNew) {
      return false;
    }
    _peerKindKnown = true;
    _peerIsBot = info.isBot;
    _peerOfficial = official;
    return true;
  }

  bool _primedChat = false;
  bool _primedMessages = false;

  void _primeFromMemory() {
    if (_commentsMode) return;
    final accountId = TokenStorage.knownActiveAccountId;
    if (accountId == null || accountId == 0) return;
    final cached = chats.cachedChat(accountId, _screen.chatId);
    if (cached == null) return;
    _primedChat = true;
    _myId = accountId;
    chat = cached.chat;
    if (!_screen.preview) _watchPins();
    if (_screen.chatType == 'CHANNEL') _previewChat = !cached.inList;
    if (_screen.chatType == 'DIALOG') {
      final peerId = _screen.chatId ^ accountId;
      final peer = peerId > 0 ? ContactInfoFetch.peek(peerId) : null;
      if (peer != null) _takePeerInfo(peerId, peer);
    }
    _syncOtherPresence();
    _syncOtherReadTime();
    _resolveUnreadAnchor();

    final session = MessageSessionCache.get(accountId, _screen.chatId);
    if (session == null || session.messages.isEmpty) return;
    _primedMessages = true;
    _messages = List<CachedMessage>.of(session.messages);
    _hasMoreHistory = !session.reachedStart;
    _mediaSend.mergePendingMedia();
    _syncReactionNotifiersFromMessages();
    _requestCommentCounts();
    if (_awaitingPosition && !_canPositionNow()) return;
    _isLoading = false;
    _onLoadingFinished();
  }

  Future<void> _fastPreloadCache() async {
    final p = await AppDatabase.loadActiveProfile();
    if (!mounted) return;
    _myId = p?.id ?? 0;
    if (p != null && p.id != 0) {
      final myName = [
        p.firstName,
        p.lastName,
      ].whereType<String>().where((s) => s.isNotEmpty).join(' ');
      if (myName.isNotEmpty) ContactCache.put(p.id, myName);
      ContactCache.putAvatar(p.id, p.baseUrl);
    }
    if (_myId != 0) {
      unawaited(ServerLimits.load(_myId));
      unawaited(_loadPins());
    }
    if (_commentsMode) return;
    _restoreDraft();
    unawaited(_loadPeerKind());
    unawaited(_loadMoneyBot());
    unawaited(_loadWallpaper());
    unawaited(_loadReactionSettings());
    _forwardedSub = ForwardSender.delivered.listen(_onForwardedHere);
    unawaited(_loadEncryption());
    unawaited(_refreshBadge());

    if (_primedChat) {
      unawaited(_loadMyRights());
      _recomputeHeaderStatus();
    } else {
      try {
        final chatRows = await chats.getChat(_myId, _screen.chatId);
        if (!mounted) return;
        final inList = await AppDatabase.isChatInList(_myId, _screen.chatId);
        if (!mounted) return;
        if (_screen.chatType == 'CHANNEL') {
          final preview = !inList;
          if (preview != _previewChat) setState(() => _previewChat = preview);
        }
        if (chatRows.isNotEmpty) {
          setState(() {
            chat = chatRows.first;
          });
          unawaited(_loadMyRights());
          _bumpMessages();
          _syncOtherPresence();
          _recomputeHeaderStatus();
          _syncOtherReadTime();
        }
      } catch (_) {}

      _resolveUnreadAnchor();
    }

    if (_primedMessages) return;

    final cached = MessageSessionCache.get(_myId, _screen.chatId);
    if (cached != null && cached.messages.isNotEmpty) {
      setState(() {
        _messages = List<CachedMessage>.of(cached.messages);
        _deferredIds.clear();
        _hasMoreHistory = !cached.reachedStart;
        _messagesRev.value++;
      });
      _mediaSend.mergePendingMedia();
      _syncReactionNotifiersFromMessages();
      _requestCommentCounts();
      _revealOrHoldInitial();
      return;
    }

    try {
      await _readLocalHistory();
    } catch (_) {
      return;
    }
    if (!mounted || _messages.isEmpty) return;
    _mediaSend.mergePendingMedia();
    _revealOrHoldInitial();
  }

  // #***! явная цель важнее всего, потом первое непрочитанное, потом место,
  // где остановились в прошлый раз
  void _resolveUnreadAnchor() {
    final c = chat;
    _readMarkTime = c?.participants[_myId] ?? 0;
    _unreadAfterMark = c?.unreadCount ?? 0;
    final unread = c != null && c.unreadCount > 0;
    if (!unread) {
      _unreadAnchorTime = null;
    } else {
      final myMark = c.participants[_myId] ?? 0;
      _unreadAnchorTime = myMark > 0 ? myMark : null;
    }
    final settled = _screen.initialMessageId != null || _initialPositionDone;
    _restorePoint = unread || settled || _commentsMode || _myId == 0
        ? null
        : ChatScrollMemory.of(_myId, _screen.chatId);
    _awaitingPosition = !settled && (unread || _restorePoint != null);
  }

  void _resolveCountBasedAnchor() {
    final c = chat;
    if (c == null || c.unreadCount <= 0 || _messages.isEmpty) return;
    final unread = c.unreadCount;
    if (_messages.length > unread) {
      _unreadAnchorTime = _messages[_messages.length - unread - 1].time;
    } else if (!_hasMoreHistory) {
      _unreadAnchorTime = _messages.first.time - 1;
    }
  }

  void _revealOrHoldInitial() {
    if (_awaitingPosition && !_canPositionNow()) return;
    setState(() {
      _isLoading = false;
      _onLoadingFinished();
    });
  }

  bool _canPositionNow() {
    if (_restorePoint != null) return _messages.isNotEmpty;
    if (_unreadAnchorTime == null) _resolveCountBasedAnchor();
    final ua = _unreadAnchorTime;
    if (ua == null) return false;
    final firstUnread = _messages.indexWhere((m) => m.time > ua);
    if (firstUnread == -1) return _newestMessageLoaded();
    return firstUnread > 0 || !_hasMoreHistory;
  }

  bool _newestMessageLoaded() {
    if (_messages.isEmpty) return false;
    final serverLast = chat?.lastMsgTime ?? 0;
    return _messages.last.time >= serverLast;
  }

  void _onFirstFrameRendered(Duration _) {
    if (!mounted) return;
    if (!_commentsMode) unawaited(_loadLocalHistoryFast());
    if (_screen.embedded) {
      _routeSettle.settleNow();
    } else {
      _routeSettle.bind(_route);
    }
    _routeSettle.run(_kickoffHistory);
    _routeSettle.run(() => _routeSettled.value = true);
    _routeSettle.run(() => unawaited(_recommendations?.load()));
  }

  Future<List<CachedMessage>>? _localHistoryLoad;

  Future<List<CachedMessage>> _readLocalHistory() =>
      _localHistoryLoad ??= _loadLocalHistoryOnce();

  Future<List<CachedMessage>> _loadLocalHistoryOnce() async {
    try {
      return await _chatController.loadLocalHistory(
        onApplyMerged: _applyMergedMessages,
      );
    } catch (_) {
      _localHistoryLoad = null;
      rethrow;
    }
  }

  bool _fastLocalStarted = false;

  // #***! читаем сообщения из локальной БД сразу, не дожидаясь конца
  // анимации перехода (её ждёт только сетевая часть в _loadHistory)
  Future<void> _loadLocalHistoryFast() async {
    if (_fastLocalStarted) return;
    _fastLocalStarted = true;
    if (_myId == 0) {
      final activeProfile = await AppDatabase.loadActiveProfile();
      if (!mounted) return;
      _myId = activeProfile?.id ?? 0;
    }
    if (!mounted) return;
    try {
      await _readLocalHistory();
    } catch (error) {
      logger.w('Local history preload failed: $error');
    }
  }

  void _kickoffHistory() {
    _animojiHold.value = false;
    if (_historyKickedOff) return;
    _historyKickedOff = true;
    _shimmerStartTimer = Timer(const Duration(milliseconds: 150), () {
      if (!mounted || !_isLoading) return;
      _shimmerController.repeat();
    });
    unawaited(_loadHistory().then((_) => _sendPendingBotStart()));
    unawaited(_loadPins());
  }

  bool get _isRouteCurrent {
    if (!mounted) return false;
    final route = _route;
    return route == null || route.isCurrent;
  }

  Future<void> _sendPendingBotStart() async {
    final payload = _screen.botStartPayload;
    if (payload == null || _botStartRequested || !mounted) return;
    _botStartRequested = true;
    await _sendBotStart(payload);
  }

  Future<bool> _sendBotStart([String? startPayload]) async {
    if (_myId == 0) {
      final profile = await AppDatabase.loadActiveProfile();
      if (!mounted) return false;
      _myId = profile?.id ?? 0;
    }
    try {
      final sent = await messagesModule.sendBotStart(
        _screen.chatId,
        startPayload,
      );
      if (!mounted) return false;
      if (sent == null) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.chatScreenBotStartFailed,
        );
        return false;
      }
      await _chatController.persistOutgoing(
        CachedMessage.fromPushPayload(_myId, _screen.chatId, sent),
      );
      return true;
    } catch (_) {
      if (mounted) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.chatScreenBotStartFailed,
        );
      }
      return false;
    }
  }

  bool get _botStartDue =>
      _peerIsBot &&
      _isPersonDialog &&
      !_isLoading &&
      !_botStartPressed &&
      _messages.isEmpty;

  Future<void> _startBot() async {
    if (_botStartPressed) return;
    _botStartPressed = true;
    _bumpMessages();
    if (await _sendBotStart() || !mounted) return;
    _botStartPressed = false;
    _bumpMessages();
  }

  void _onLoadingFinished() {
    _shimmerStartTimer?.cancel();
    _shimmerStartTimer = null;
    _applyInitialPositioning();
  }

  void _recordScrollPixels() {
    if (!_scrollController.hasClients) return;
    if (_initialPositionDone &&
        _scrollController.position.userScrollDirection !=
            ScrollDirection.idle) {
      _userDidScroll = true;
    }
  }

  double _unreadAnchorAlignment() {
    final listBox = _listKey.currentContext?.findRenderObject();
    if (listBox is! RenderBox || listBox.size.height <= 0) {
      return _unreadAnchorFallbackAlignment;
    }
    final separator =
        _unreadSeparatorKey.currentContext?.size?.height ??
        _unreadSeparatorHeight;
    final glossy = AppVisualStyle.current.value.glossyChrome;
    final chromeBottom = _effectiveChrome == ChatChromeStyle.color
        ? 0.0
        : MediaQuery.paddingOf(context).top +
              (glossy ? _glossyHeaderHeight : kToolbarHeight) +
              _pinnedBannerHeight.value;
    final desiredTop = chromeBottom + separator + _unreadSeparatorInset;
    return (desiredTop / listBox.size.height).clamp(0.0, 0.5);
  }

  void _positionToMessage(String messageId) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _scrollNav.positionAt(messageId, _unreadAnchorAlignment());
      if (!mounted) return;
      setState(_markPositioned);
      _afterInitialPositioned();
    });
  }

  void _applyInitialPositioning() {
    if (_initialPositionDone) {
      if (_shimmerController.isAnimating) _shimmerController.stop();
      _scheduleReadMarker();
      return;
    }
    if (_positioningInFlight) return;
    if (_commentsMode) {
      _initialPositionDone = true;
      _markPositioned();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      });
      return;
    }
    if (_messages.isEmpty) {
      if (!_hasMoreHistory) _markPositioned();
      return;
    }
    if (_screen.initialMessageId != null) {
      _markPositioned();
      return;
    }

    final point = _restorePoint;
    if (point != null) {
      _restorePoint = null;
      _restoreScroll(point);
      return;
    }

    final c = chat;
    if (c != null && c.unreadCount > 0) {
      if (_unreadAnchorTime == null) _resolveCountBasedAnchor();
      final ua = _unreadAnchorTime;
      if (ua == null) {
        if (_hasMoreHistory) {
          _positioningInFlight = true;
          unawaited(_loadUntilUnreadReady());
        } else {
          _markPositioned();
        }
        return;
      }
      final firstUnread = _messages.indexWhere((m) => m.time > ua);
      if (firstUnread == -1) {
        _markPositioned();
        return;
      }
      if (firstUnread > 0 || !_hasMoreHistory) {
        _initialPositionDone = true;
        _positionToMessage(_messages[firstUnread].id);
      } else {
        _positioningInFlight = true;
        unawaited(_loadUntilUnreadReady());
      }
      return;
    }

    _markPositioned();
  }

  void _markPositioned() {
    _positioningInFlight = false;
    _initialPositionDone = true;
    _awaitingPosition = false;
    _isLoading = false;
    if (_shimmerController.isAnimating) _shimmerController.stop();
    _scheduleReadMarker();
    _scrollNav.maybeRunInitialTarget();
  }

  // #***! сообщение в памяти — якорь до первой раскладки, без шиммера;
  // иначе окно вокруг него под шиммером, не нашлось — откроемся внизу
  void _restoreScroll(ChatScrollPoint point) {
    if (_scrollNav.anchorBeforeLayout(point)) {
      _markPositioned();
      _afterInitialPositioned();
      return;
    }
    _initialPositionDone = true;
    _positioningInFlight = true;
    unawaited(_restoreScrollAsync(point));
  }

  Future<void> _restoreScrollAsync(ChatScrollPoint point) async {
    final restored = await _scrollNav.restore(point);
    if (!mounted) return;
    if (!restored) ChatScrollMemory.forget(_myId, _screen.chatId);
    setState(_markPositioned);
    _afterInitialPositioned();
  }

  void _afterInitialPositioned() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollNav.clampIntoRange();
      _scrollNav.updateScrollDownVisible();
      _maybeLoadMoreHistory();
    });
  }

  void _scheduleScrollCapture() {
    if (_scrollCaptureScheduled) return;
    _scrollCaptureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollCaptureScheduled = false;
      _captureScrollPoint();
    });
  }

  // #***! пока идёт позиционирование или прыжок, раскладка промежуточная;
  // у самого низа позицию забываем, чат откроется как обычно
  void _captureScrollPoint() {
    if (!mounted || _commentsMode || _screen.preview || _myId == 0) return;
    if (!_initialPositionDone || _awaitingPosition || _scrollNav.busy) return;
    if (_messages.isEmpty || !_scrollController.hasClients) return;
    if (_scrollNav.isNearBottom()) {
      ChatScrollMemory.remember(_myId, _screen.chatId, null);
      return;
    }
    final point = _scrollNav.captureScrollPoint();
    if (point != null) ChatScrollMemory.remember(_myId, _screen.chatId, point);
  }

  void _openChatInfo({ChatInfoTab? initialTab}) {
    final navigator = Navigator.of(context);
    final chatRoute = _route;
    navigator.push(
      FirstFramePageRoute(
        builder: (_) => ChatInfoScreen(
          chatId: _screen.chatId,
          name: _headerName(),
          imageUrl: _headerAvatarUrl(),
          chatType: _screen.chatType,
          heroTag: _profileHeroTag,
          initialOfficial: _screen.chatType == 'DIALOG' && _peerOfficial,
          initialTab: initialTab,
          openedFromChat: true,
          onJumpToMessage: (chatRoute == null || _screen.embedded)
              ? null
              : (messageId, time) {
                  navigator.popUntil((r) => r == chatRoute);
                  _requestGoToMessage(messageId, time);
                },
        ),
      ),
    );
  }

  late final PhotoViewerActions _photoActions = PhotoViewerActions(
    goToMessage: _requestGoToMessage,
    forward: _forwardMessageById,
    delete: (messageId, senderId) =>
        _confirmDeleteMessage(messageId, senderId == _myId),
    viewAllMedia: () => _openChatInfo(initialTab: ChatInfoTab.media),
  );

  void _forwardMessageById(String messageId) {
    final message = _chatController.byId(messageId);
    if (message == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenMessageNotLoaded,
      );
      return;
    }
    unawaited(_forwardMessages([message]));
  }

  void _requestGoToMessage(String id, int time) {
    _scrollNav.requestGoToMessage(id, time);
  }

  Future<void> _loadUntilUnreadReady() async {
    await _walkHistoryBack(
      reached: () {
        if (_unreadAnchorTime == null) _resolveCountBasedAnchor();
        final ua = _unreadAnchorTime;
        return ua != null && _messages.indexWhere((m) => m.time > ua) > 0;
      },
      maxPages: 15,
    );
    if (!mounted) return;
    if (_unreadAnchorTime == null) _resolveCountBasedAnchor();
    final ua = _unreadAnchorTime;
    final idx = ua == null ? -1 : _messages.indexWhere((m) => m.time > ua);
    _positioningInFlight = false;
    _initialPositionDone = true;
    if (idx >= 0) {
      _positionToMessage(_messages[idx].id);
    } else {
      setState(_markPositioned);
    }
  }

  void _scheduleReadMarker() => _readMarker.schedule();

  void _holdReadMarker() => _readMarker.hold();

  void _releaseReadMarker() => _readMarker.release();

  void _updateReadMarker() {
    if (_commentsMode || _screen.preview) return;
    if (!mounted || _myId == 0 || _messages.isEmpty) return;
    if (_awaitingPosition || !_initialPositionDone) return;
    if (_readMarker.held) return;
    if (!_scrollController.hasClients) return;
    final listBox = _listKey.currentContext?.findRenderObject();
    if (listBox is! RenderBox) return;
    final viewportBottom = listBox.size.height;
    if (viewportBottom <= 0) return;

    CachedMessage? candidate;
    int topIndex = -1;
    for (int i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      final ctx = _messageKeys[m.id]?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: listBox).dy;
      final bottom = top + box.size.height;
      if (bottom <= 0 || top >= viewportBottom) continue;
      candidate ??= m;
      topIndex = i;
    }
    if (candidate == null) return;

    final atBottom = candidate.id == _messages.last.id;

    if (_unreadAnchorTime != null &&
        _userDidScroll &&
        _unreadSeparatorScrolledPast(
          atBottom,
          topIndex,
          listBox,
          viewportBottom,
        )) {
      _unreadAnchorTime = null;
      _bumpMessages();
    }

    final previousMark = _readMarkTime;
    final advanced = candidate.time > previousMark;
    if (advanced) _readMarkTime = candidate.time;
    _unreadAfterMark = _countUnreadAfterMark(previousMark);
    if (_tracksUnreadBelow) _scrollNav.showUnreadBelow(_unreadAfterMark);
    if (!advanced) return;
    unawaited(
      chats.markReadUpTo(
        api,
        _myId,
        _screen.chatId,
        candidate.id,
        candidate.time,
        remaining: _unreadAfterMark,
      ),
    );
  }

  bool get _tracksUnreadBelow =>
      !_commentsMode && !_screen.preview && _screen.chatId != 0;

  int _incomingCount({required int after, int? upTo}) {
    var count = 0;
    for (var i = _messages.length - 1; i >= 0; i--) {
      final message = _messages[i];
      if (message.senderId == _myId) continue;
      if (message.time <= after) break;
      if (upTo == null || message.time <= upTo) count++;
    }
    return count;
  }

  int _countUnreadAfterMark(int previousMark) {
    final loaded = _incomingCount(after: _readMarkTime);
    if (!_chatController.hasNewer) return loaded;
    final justRead = _incomingCount(after: previousMark, upTo: _readMarkTime);
    return math.max(loaded, _unreadAfterMark - justRead);
  }

  void _noteOffscreenArrival(CachedMessage message) {
    if (!_tracksUnreadBelow) {
      _scrollNav.noteMissedMessage();
      return;
    }
    if (message.senderId == _myId || message.time <= _readMarkTime) {
      _scrollNav.updateScrollDownVisible();
      return;
    }
    _unreadAfterMark++;
    _scrollNav.showUnreadBelow(_unreadAfterMark);
  }

  bool _unreadSeparatorScrolledPast(
    bool atBottom,
    int topIndex,
    RenderBox listBox,
    double viewportBottom,
  ) {
    if (atBottom) return true;
    final ua = _unreadAnchorTime;
    if (ua == null) return false;
    final firstUnread = _messages.indexWhere((m) => m.time > ua);
    if (firstUnread == -1) return true;
    if (topIndex >= 0 && topIndex > firstUnread) return true;
    final box = _messageKeys[_messages[firstUnread].id]?.currentContext
        ?.findRenderObject();
    if (box is RenderBox && box.attached) {
      final top = box.localToGlobal(Offset.zero, ancestor: listBox).dy;
      if (top <= 0) return true;
    }
    return false;
  }

  bool _canRetrySend(CachedMessage message) =>
      _textSend.canRetry(message) || _mediaSend.canRetry(message);

  void _retrySend(CachedMessage message) {
    if (_textSend.canRetry(message)) {
      Haptics.send();
      unawaited(_textSend.retry(message));
    } else {
      unawaited(_mediaSend.retry(message));
    }
  }

  Future<void> _markMessageUnread(CachedMessage message) async {
    final unread = await chats.markUnread(
      api,
      _myId,
      _screen.chatId,
      message.time,
    );
    if (!mounted) return;
    if (unread == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenMarkUnreadFailed,
      );
      return;
    }
    _leaveChat();
  }

  void _leaveChat() {
    if (_screen.embedded) {
      _screen.onClose?.call();
      return;
    }
    final route = _route;
    if (route == null || !route.isActive) return;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  bool _canShowReadBy(CachedMessage message) {
    if (message.isControl || message.deleted) return false;
    if (int.tryParse(message.id) == null) return false;
    final type = chat?.type ?? _screen.chatType;
    return type == 'CHAT' || type == 'GROUP';
  }

  Future<List<MessageReader>> _loadReadBy(CachedMessage message) async {
    final marks = await chats.getReadMarks(api, _myId, _screen.chatId);
    final reactions = await messagesModule.getDetailedReactions(
      _screen.chatId,
      message.id,
    );

    final readerIds = <int>{
      ...marks.entries.where((e) => e.value >= message.time).map((e) => e.key),
      ...reactions.keys,
    }..removeAll({_myId, message.senderId});
    if (readerIds.isEmpty || !mounted) return const [];

    await messagesModule.ensureContactNames(readerIds);
    await animojiModule.ensureLoaded();
    if (!mounted) return const [];

    final animojiByEmoji = {
      for (final animoji in animojiModule.animojis)
        EmojiKeywordIndex.normalize(animoji.emoji): animoji,
    };
    final unknownName = AppLocalizations.of(
      context,
    )!.msgActionsReadByUnknownUser;

    final readers = readerIds.map((id) {
      final emoji = reactions[id];
      final animoji = emoji == null
          ? null
          : animojiByEmoji[EmojiKeywordIndex.normalize(emoji)];
      final name = ContactCache.get(id);
      return MessageReader(
        id: id,
        name: name == null || name.isEmpty ? unknownName : name,
        avatarUrl: ContactCache.getAvatar(id),
        reaction: emoji == null
            ? null
            : ReactionEmoji(
                emoji: emoji,
                animationUrl: animoji?.lottieUrl,
                staticUrl: animoji?.iconUrl,
              ),
      );
    }).toList();

    readers.sort((a, b) {
      final aReacted = a.reaction != null;
      final bReacted = b.reaction != null;
      if (aReacted != bReacted) return aReacted ? -1 : 1;
      return (marks[b.id] ?? 0).compareTo(marks[a.id] ?? 0);
    });
    return readers;
  }

  bool _canLinkMessage(CachedMessage message) {
    if (_commentsMode || message.isControl) return false;
    final type = chat?.type ?? _screen.chatType;
    if (type != 'CHAT' && type != 'GROUP' && type != 'CHANNEL') return false;
    return MessageLinkToken.encode(message.id) != null;
  }

  Future<void> _copyMessageLink(CachedMessage message) async {
    final url = MessageLinkToken.messageUrl(
      chatId: _screen.chatId,
      messageId: message.id,
      publicLink: chat?.publicLink,
    );
    if (url == null) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.sharedLinkCopied,
    );
  }

  String? _voiceUrl(AudioAttachment? audio) {
    final url = audio?.fileUrl ?? audio?.baseUrl;
    return url == null || url.isEmpty ? null : url;
  }

  bool _canSaveVoice(CachedMessage message) =>
      _voiceUrl(message.audioAttachment) != null;

  Future<void> _saveVoice(CachedMessage message) async {
    final audio = message.audioAttachment;
    final url = _voiceUrl(audio);
    if (audio == null || url == null) return;
    final cacheName = VoiceAudioController.cacheNameFor(
      audioId: audio.audioId,
      messageId: message.forwardedAttachment?.originalMessageId ?? message.id,
    );
    final result = await saveVoiceMessage(
      cacheName: cacheName,
      url: url,
      messageTime: message.time,
      download: DownloadMetadata(
        cacheName: cacheName,
        kind: DownloadKind.audio,
        sourceName: _chatName,
        expectedSize: audio.size ?? 0,
        chatId: message.chatId,
        messageId: message.id,
        messageTime: message.time,
      ),
    );
    if (!mounted) return;
    showCustomNotification(
      context,
      voiceSaveNotice(AppLocalizations.of(context)!, result),
    );
  }

  bool _canSaveVideoNote(CachedMessage message) {
    final note = message.videoNoteAttachment;
    if (note == null) return false;
    final local = note.localPath;
    if (local != null && local.isNotEmpty) return true;
    return note.videoId != null && note.videoToken != null;
  }

  Future<void> _saveVideoNote(CachedMessage message) async {
    final note = message.videoNoteAttachment;
    if (note == null) return;
    final forwarded = message.forwardedAttachment;
    final videoId = note.videoId;
    final token = note.videoToken;
    final result = await saveVideoNote(
      note: note,
      messageTime: message.time,
      resolveUrl: () async => videoId == null || token == null
          ? null
          : messagesModule.getVideoUrl(
              messageId: forwarded?.originalMessageId ?? message.id,
              chatId: forwarded?.originalChatId ?? message.chatId,
              token: token,
              videoId: videoId,
            ),
      download: videoId == null
          ? null
          : DownloadMetadata(
              cacheName: videoNoteCacheName(videoId),
              kind: DownloadKind.video,
              sourceName: _chatName,
              chatId: message.chatId,
              messageId: message.id,
              messageTime: message.time,
            ),
    );
    if (!mounted) return;
    showCustomNotification(
      context,
      mediaSaveNotice(AppLocalizations.of(context)!, result),
    );
  }

  // #***! сохранить как прямо из чата, без захода в недавние загрузки
  FileAttachment? _savableFile(CachedMessage message) {
    final file = message.fileAttachment;
    if (file?.fileId == null) return null;
    final name = file!.name ?? '';
    if (FileBubble.holdsEncryptedImage(message, name)) return null;
    return file;
  }

  CachedMessage? _singleSavable(Set<String> ids) {
    if (ids.length != 1) return null;
    final list = _selectedMessages(ids);
    if (list.isEmpty) return null;
    return _savableFile(list.first) == null ? null : list.first;
  }

  void _saveSelected(CachedMessage message) {
    _clearSelection();
    unawaited(_saveFileAs(message));
  }

  Future<void> _saveFileAs(CachedMessage message) async {
    final file = _savableFile(message);
    final fileId = file?.fileId;
    if (file == null || fileId == null) return;
    final l10n = AppLocalizations.of(context)!;
    final name = file.name ?? l10n.attachmentFileFallback;
    final cacheName = '${fileId}_$name';
    final report = MediaDownloadProgress.reporter(cacheName);
    if (!MediaCache.presence(cacheName).value) report(0);
    final downloaded = await ensureCachedFile(
      cacheName,
      () => messagesModule.getFileUrl(
        messageId: message.id,
        chatId: message.chatId,
        fileId: fileId,
      ),
      onProgress: report,
      onReady: () => report(null),
      download: DownloadMetadata(
        cacheName: cacheName,
        name: name,
        kind: downloadKindForName(name),
        sourceName: _chatName,
        thumbnailUrl: file.preview?.baseUrl ?? file.previewData,
        expectedSize: file.size ?? 0,
        chatId: message.chatId,
        messageId: message.id,
        messageTime: message.time,
      ),
    ).whenComplete(() => report(null));
    if (!mounted || downloaded.cancelled) return;
    final path = downloaded.path;
    if (!downloaded.ok || path == null) {
      showCustomNotification(context, l10n.fileBubbleDownloadFailed);
      return;
    }
    final saved = await saveFileAs(
      source: File(path),
      fileName: name,
      dialogTitle: l10n.photoViewerSaveAs,
    );
    if (!mounted || saved.cancelled) return;
    showCustomNotification(
      context,
      saved.saved ? l10n.photoViewerFileSaved : l10n.photoViewerSaveFileFailed,
    );
  }

  bool _canPinMessage(CachedMessage message) {
    if (message.isControl) return false;
    if (int.tryParse(message.id) == null) return false;
    return _canPin;
  }

  AdminRights? _myRights;

  Future<bool> _confirmSend({int parts = 1}) async {
    if (needsSplitConfirm(parts)) return confirmSplitSend(context, parts);
    if (!(chat?.confirmBeforeSend ?? false)) return true;
    final l10n = AppLocalizations.of(context)!;
    return showConfirmDialog(
      context,
      message: l10n.chatSendConfirmMessage,
      confirmLabel: l10n.chatSendConfirmAction,
    );
  }

  Future<void> _loadMyRights() async {
    final current = chat;
    if (current == null ||
        current.owner == _myId ||
        !current.admins.contains(_myId)) {
      _myRights = null;
      return;
    }
    final info = await ChatInfoFetch.get(_screen.chatId);
    if (!mounted || info == null) return;
    setState(() => _myRights = info.rightsOf(_myId));
  }

  bool _hasRight(AdminRight right) {
    final current = chat;
    if (current == null) return false;
    if (current.owner == _myId) return true;
    if (!current.admins.contains(_myId)) return false;
    return _myRights?.has(right) ?? true;
  }

  bool get _isChannel => (chat?.type ?? _screen.chatType) == 'CHANNEL';

  bool get _channelFeed => _isChannel && !_commentsMode && !_screen.preview;

  ChannelViews get _channelViews => _channelViewsStore ??= ChannelViews(
    (ids, {required count}) async => ChannelStats.views(
      api,
      _screen.chatId,
      ids,
      accountId: _myId,
      countView: count && await _countsChannelViews(),
    ),
  );

  Future<bool>? _serverCountsViews;

  Future<bool> _countsChannelViews() async {
    if (_myId == 0 ||
        KometSettings.readReceiptsStayLocalFor(_myId, _screen.chatId)) {
      return false;
    }
    final enabled = await (_serverCountsViews ??= AppDatabase.getSyncValue(
      _myId,
      SyncKey.viewsCountEnabled,
    ).then((value) => value == '1'));
    return enabled &&
        !KometSettings.readReceiptsStayLocalFor(_myId, _screen.chatId);
  }

  bool get _canPostToChannel => _hasRight(AdminRight.createPosts);

  bool get _canDeleteOthers => _hasRight(
    _isChannel ? AdminRight.deletePosts : AdminRight.deleteMessages,
  );

  bool get _everyoneCanPin =>
      !_isChannel && (chat?.options.contains('ALL_CAN_PIN_MESSAGE') ?? false);

  bool get _canPin => _screen.chatType == 'DIALOG'
      ? _multipin && !_peerIsBot
      : _everyoneCanPin || _hasRight(AdminRight.pinMessages);

  String get _pinnedChatType => chat?.type ?? _screen.chatType;

  bool get _multipin => !_commentsMode && pinsModule.supports(_pinnedChat);

  PinnedChatRef get _pinnedChat =>
      (accountId: _myId, chatId: _screen.chatId, chatType: _pinnedChatType);

  void _watchPins() {
    if (_pins != null || _myId == 0 || !_multipin) return;
    final pins = pinsModule.watch(_pinnedChat)..addListener(_onPinsChanged);
    _pins = pins;
    _pinnedBar.pins = pins.value;
    _schedulePinnedBarSync();
  }

  Future<void> _loadPins() async {
    if (_commentsMode || _screen.preview || _myId == 0) return;
    await ServerLimits.load(_myId);
    if (!mounted) return;
    _watchPins();
    if (_pins == null || !_historyKickedOff) return;
    await pinsModule.refresh(_pinnedChat);
  }

  void _loadOlderPins() => unawaited(pinsModule.loadOlder(_pinnedChat));

  void _onPinsChanged() {
    if (!mounted) return;
    _pinnedBar.pins = _pins?.value;
    _bumpMessages();
    _schedulePinnedBarSync();
  }

  void _followPinnedBar() {
    if (!_pinnedBar.followsScroll || !_scrollController.hasClients) return;
    if (_scrollController.position.userScrollDirection !=
        ScrollDirection.idle) {
      _pinnedBarReleased = true;
    }
    _schedulePinnedBarSync();
  }

  void _schedulePinnedBarSync() {
    if (_pinnedBarSyncScheduled || !_pinnedBar.followsScroll) return;
    _pinnedBarSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pinnedBarSyncScheduled = false;
      final byUser = _pinnedBarReleased;
      _pinnedBarReleased = false;
      if (!mounted) return;
      final point = _scrollNav.captureScrollPoint();
      if (point != null) _pinnedBar.follow(point.time, byUser: byUser);
    });
  }

  CachedMessage _withPinMark(CachedMessage message) {
    final pins = _pins?.value;
    if (pins == null) return message;
    final options = pins.pinOptionsOf(message);
    if (options == message.pinOptions) return message;
    final known = _pinMarked[message.id];
    if (known != null &&
        identical(known.source, message) &&
        known.marked.pinOptions == options) {
      return known.marked;
    }
    final marked = message.withPinOptions(options);
    _pinMarked[message.id] = (source: message, marked: marked);
    return marked;
  }

  bool _isPinned(CachedMessage message) => _multipin
      ? message.isPinned
      : chat?.pinnedMsgId == int.tryParse(message.id);

  List<MessageActionItem> _pinChoices(CachedMessage message) {
    if (!_multipin || _screen.chatId == 0) return const [];
    final l10n = AppLocalizations.of(context)!;
    MessageActionItem choice(
      IconData icon,
      String label, {
      required bool forMe,
      required bool notify,
    }) => MessageActionItem(
      icon,
      label,
      () => unawaited(_pinMessage(message, forMe: forMe, notify: notify)),
    );
    if (_isPersonDialog) {
      return [
        choice(Symbols.person, l10n.pinForMe, forMe: true, notify: false),
        choice(Symbols.group, l10n.pinForAllNotify, forMe: false, notify: true),
      ];
    }
    return [
      choice(
        Symbols.notifications,
        l10n.pinWithNotification,
        forMe: false,
        notify: true,
      ),
      choice(
        Symbols.notifications_off,
        l10n.pinWithoutNotification,
        forMe: false,
        notify: false,
      ),
    ];
  }

  Future<void> _pinMessage(
    CachedMessage message, {
    required bool forMe,
    required bool notify,
  }) async {
    if (_pendingUnpinId == message.id) _pendingUnpin?.undo();
    final failure = await pinsModule.pin(
      _pinnedChat,
      message,
      forMe: forMe,
      notify: notify,
    );
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    showCustomNotification(
      context,
      failure?.message(l10n) ?? l10n.chatScreenMessagePinned,
    );
  }

  void _unpinMessage(CachedMessage message) {
    final ref = _pinnedChat;
    final overlay = Overlay.of(context, rootOverlay: true);
    final l10n = AppLocalizations.of(context)!;
    late final PendingUndo pending;
    void settle() {
      pinsModule.reveal(ref, message.id);
      if (!identical(_pendingUnpin, pending)) return;
      _pendingUnpin = null;
      _pendingUnpinId = null;
    }

    pinsModule.conceal(ref, message.id);
    pending = showUndoNotification(
      context,
      l10n.undoMessageUnpinned,
      onUndo: settle,
      onCommit: () async {
        final failure = await pinsModule.unpin(ref, message);
        settle();
        if (failure != null && overlay.mounted) {
          showCustomNotificationOnOverlay(overlay, failure.message(l10n));
        }
      },
    );
    _pendingUnpin = pending;
    _pendingUnpinId = message.id;
  }

  Future<bool> _unpinAllMessages() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      message: l10n.pinUnpinAllConfirmTitle,
      confirmLabel: l10n.pinnedBarUnpinAll,
      cancelLabel: l10n.pinUnpinAllKeep,
      destructive: true,
    );
    if (!confirmed || !mounted) return false;
    if (_pendingUnpinId != null) _pendingUnpin?.undo();
    final failure = await pinsModule.unpinAll(_pinnedChat);
    if (!mounted) return false;
    final left = _pins?.value?.isEmpty == false;
    showCustomNotification(
      context,
      failure?.message(l10n) ??
          (left ? l10n.pinUnpinnedSome : l10n.pinUnpinnedAll),
    );
    return failure == null && !left;
  }

  Future<void> _openPinnedMessages() async {
    final pins = _pins;
    if (pins == null) return;
    final target = await pushSwipeable<CachedMessage>(
      context,
      (_) => PinnedMessagesScreen(
        pins: pins,
        myId: _myId,
        chatType: _pinnedChatType,
        chatId: _screen.chatId,
        chatName: _chatName,
        chatImageUrl: _chatImageUrl,
        wallpaper: _wallpaper,
        canUnpin: _canPin,
        allowCopy: !(chat?.copyDisabled ?? false),
        onNeedOlder: _loadOlderPins,
        onUnpin: _unpinMessage,
        onUnpinAll: _unpinAllMessages,
        onForward: (chat?.forwardDisabled ?? false)
            ? null
            : (message) => unawaited(_forwardMessages([message])),
        onCopyLink: _isChannel || _isGroupChat
            ? (message) => unawaited(_copyMessageLink(message))
            : null,
      ),
    );
    if (target == null || !mounted) return;
    unawaited(_scrollNav.goTo(target.id, time: target.time));
  }

  late final PinnedBarActions _pinnedBarActions = PinnedBarActions(
    onTap: (entry) {
      unawaited(_scrollNav.goTo(entry.id, time: entry.time));
      _pinnedBar.stepBackFrom(entry.id);
    },
    canUnpin: (entry) => _canPin && (entry.message != null || !_multipin),
    onUnpin: (entry) {
      final message = entry.message;
      message == null ? _unpinCurrentMessage() : _unpinMessage(message);
    },
    onUnpinAll: () => unawaited(_unpinAllMessages()),
    onOpenList: () => unawaited(_openPinnedMessages()),
  );

  bool get _commentsEnabled => chat?.commentsEnabled ?? false;

  Future<void> _togglePinMessage(CachedMessage message) async {
    final messageId = int.tryParse(message.id);
    if (messageId == null) return;
    if (_multipin) {
      if (message.isPinned) {
        _unpinMessage(message);
      } else {
        await _pinMessage(message, forMe: false, notify: false);
      }
      return;
    }
    if (chat?.pinnedMsgId == messageId) {
      _unpinCurrentMessage();
      return;
    }
    _pendingUnpin?.discard();
    _pendingUnpin = null;
    final previousChat = chat;
    final preview = _pinnedPreviewFor(message);
    _applyPinnedMessageLocally(
      messageId: messageId,
      text: preview.text,
      time: message.time,
      isPreview: preview.isPreview,
    );
    final error = await chats.setPinnedMessage(
      api,
      chatId: _screen.chatId,
      messageId: messageId,
    );
    if (!mounted) return;
    if (error != null) {
      if (previousChat != null) setState(() => chat = previousChat);
      showCustomNotification(context, error);
      return;
    }
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.chatScreenMessagePinned,
    );
  }

  void _unpinCurrentMessage() {
    if (chat?.pinnedMsgId == null) return;
    final chatId = _screen.chatId;
    _applyPinnedMessageLocally();
    late final PendingUndo pending;
    pending = showUndoNotification(
      context,
      AppLocalizations.of(context)!.undoMessageUnpinned,
      onUndo: () => _settlePendingUnpin(pending),
      onCommit: () async {
        final error = await chats.setPinnedMessage(
          api,
          chatId: chatId,
          messageId: null,
          notify: false,
        );
        _settlePendingUnpin(pending);
        if (error != null && mounted) showCustomNotification(context, error);
      },
    );
    _pendingUnpin = pending;
  }

  void _settlePendingUnpin(PendingUndo pending) {
    if (!identical(_pendingUnpin, pending)) return;
    _pendingUnpin = null;
    if (mounted) unawaited(_reloadChatMeta());
  }

  CachedChat _withPendingUnpin(CachedChat fresh) {
    if (_pendingUnpin == null || fresh.pinnedMsgId == null) return fresh;
    return fresh.copyWith(
      pinnedMsgId: null,
      pinnedMsgText: null,
      pinnedMsgTime: null,
      pinnedMsgIsPreview: false,
    );
  }

  ({String? text, bool isPreview}) _pinnedPreviewFor(CachedMessage message) =>
      pinnedMessagePreview(message.previewPayload);

  void _applyPinnedMessageLocally({
    int? messageId,
    String? text,
    int? time,
    bool isPreview = false,
  }) {
    final current = chat;
    if (current == null) return;
    setState(() {
      chat = current.copyWith(
        pinnedMsgId: messageId,
        pinnedMsgText: text,
        pinnedMsgTime: time,
        pinnedMsgIsPreview: isPreview,
      );
    });
  }

  bool _badgeRefreshing = false;
  bool _badgeRefreshQueued = false;

  void _onChatsBump() {
    unawaited(_reloadChatMeta());
    if (_badgeRefreshing) {
      _badgeRefreshQueued = true;
      return;
    }
    unawaited(_runBadgeRefresh());
  }

  bool _mergeReadMarks(CachedChat into, CachedChat from) {
    var changed = false;
    from.participants.forEach((userId, mark) {
      if (mark > (into.participants[userId] ?? 0)) {
        into.participants[userId] = mark;
        changed = true;
      }
    });
    return changed;
  }

  Future<void> _reloadChatMeta() async {
    if (_myId == 0) return;
    final known = chats.cachedChat(_myId, _screen.chatId)?.chat;
    final stored = known == null
        ? await chats.getChat(_myId, _screen.chatId)
        : const <CachedChat>[];
    final latest = known ?? (stored.isEmpty ? null : stored.first);
    if (!mounted || latest == null) return;
    final fresh = _withPendingUnpin(latest);
    final current = chat;
    if (current != null && _mergeReadMarks(current, fresh)) {
      _syncOtherReadTime();
    }
    if (current != null &&
        current.pinnedMsgId == fresh.pinnedMsgId &&
        current.pinnedMsgText == fresh.pinnedMsgText &&
        current.pinnedMsgTime == fresh.pinnedMsgTime &&
        current.pinnedMsgIsPreview == fresh.pinnedMsgIsPreview &&
        current.owner == fresh.owner &&
        current.options.length == fresh.options.length &&
        current.options.containsAll(fresh.options) &&
        current.admins.length == fresh.admins.length &&
        current.admins.containsAll(fresh.admins) &&
        current.activeCallData == fresh.activeCallData &&
        current.publicLink == fresh.publicLink &&
        current.title == fresh.title &&
        current.iconUrl == fresh.iconUrl) {
      return;
    }
    if (current != null) _mergeReadMarks(fresh, current);
    setState(() => chat = fresh);
    unawaited(_loadMyRights());
    _requestCommentCounts();
    _syncOtherReadTime();
  }

  void _notePeerReadThrough(CachedMessage message) {
    if (_screen.chatType != 'DIALOG' || message.senderId == _myId) return;
    final c = chat;
    if (c == null) return;
    if ((c.participants[message.senderId] ?? 0) >= message.time) return;
    c.participants[message.senderId] = message.time;
    _syncOtherReadTime();
  }

  bool get _showsCallBanner => !_commentsMode && chat?.activeCall != null;

  Future<void> _joinChatCall() async {
    final call = chat?.activeCall;
    if (call == null) return;
    await joinGroupCall(
      context,
      token: call.joinLink,
      name: _headerName(),
      isVideo: call.isVideo,
    );
  }

  Future<void> _runBadgeRefresh() async {
    _badgeRefreshing = true;
    try {
      await _refreshBadge();
    } finally {
      _badgeRefreshing = false;
      if (_badgeRefreshQueued && mounted) {
        _badgeRefreshQueued = false;
        unawaited(_runBadgeRefresh());
      }
    }
  }

  Future<void> _refreshBadge() async {
    if (_myId == 0) return;
    final total = await AppDatabase.sumUnread(
      _myId,
      excludeChatId: _screen.chatId,
      excludeChatIds: ArchivedChatsStore.instance.archivedChatIds(_myId),
    );
    if (mounted) _otherUnread.value = total;
  }

  Future<void> _loadHistory() async {
    if (_myId == 0) {
      final activeProfile = await AppDatabase.loadActiveProfile();
      if (!mounted) return;
      _myId = activeProfile?.id ?? 0;
    }
    if (_commentsMode) {
      await _loadCommentsHistory();
      return;
    }
    if (_screen.chatType == 'DIALOG') {
      unawaited(_loadOtherPresence());
    }
    unawaited(_refreshScheduledCount());
    final localDecoded = await _readLocalHistory();
    if (!mounted) return;
    await _chatController.loadRemainingHistory(
      localDecoded: localDecoded,
      onApplyMerged: _applyMergedMessages,
      onLoadingFinished: () {
        setState(() {
          _isLoading = false;
          _onLoadingFinished();
        });
      },
      onPreview: () => _previewChat = true,
      onSenderNames: () {
        _loadForwardedSenderNames();
        _loadGroupSenderNames();
      },
    );
  }

  void _maybeLoadMoreHistory() {
    if (!_scrollController.hasClients) return;
    if (_historyAutoloadSuppressed || _scrollNav.busy) return;
    if (_isLoading) return;
    if (_commentsMode) {
      if (_commentsLoadingMore || !_commentsHasMore || _messages.isEmpty) {
        return;
      }
      if (_scrollNav.distanceFromBottom() <= _historyPrefetchExtent) {
        unawaited(_loadMoreComments());
      }
      return;
    }
    _maybeLoadNewerHistory();
    if (_isLoadingMore || !_hasMoreHistory) return;
    if (_messages.isEmpty) return;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    final oldestOnScreen = pos.maxScrollExtent <= 0;
    if (oldestOnScreen ||
        pos.maxScrollExtent - pos.pixels <= _historyPrefetchExtent) {
      unawaited(_loadMoreHistory());
    }
  }

  void _maybeLoadNewerHistory() {
    final controller = _chatController;
    if (!controller.hasNewer || controller.isLoadingNewer) return;
    if (_scrollNav.distanceFromBottom() > _historyPrefetchExtent) return;
    unawaited(_loadNewerHistory());
  }

  Future<void> _loadNewerHistory() async {
    _bumpMessages();
    final added = await _chatController.loadNewerHistory(
      newestKnownTime: chat?.lastMsgTime,
    );
    if (!mounted) return;
    if (added > 0) _syncReactionNotifiersFromMessages();
    _bumpMessages();
    _scrollNav.updateScrollDownVisible();
    if (added == 0) return;
    _loadForwardedSenderNames();
    _loadGroupSenderNames();
  }

  Future<void> _resetToLatest() async {
    await _chatController.resetToLatest();
    if (!mounted) return;
    _deferredIds.clear();
    _syncReactionNotifiersFromMessages();
    _bumpMessages();
    _loadForwardedSenderNames();
    _loadGroupSenderNames();
  }

  int get _visibleMessageCount {
    if (_deferredIds.isEmpty) return _messages.length;
    var visible = _messages.length;
    while (visible > 0 && _deferredIds.contains(_messages[visible - 1].id)) {
      visible--;
    }
    return visible;
  }

  void _flushDeferredMessages() {
    if (_deferredIds.isEmpty) return;
    _deferredIds.clear();
    _bumpMessages();
  }

  String? _viewportAnchorId() {
    final listBox = _listKey.currentContext?.findRenderObject();
    if (listBox is! RenderBox || !listBox.attached) return null;
    final height = listBox.size.height;
    String? newest;
    for (final message in _messages) {
      final box = _messageKeys[message.id]?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final dy = box.localToGlobal(Offset.zero, ancestor: listBox).dy;
      if (dy >= 0 && dy <= height) newest = message.id;
    }
    return newest;
  }

  double? _messageOffsetInList(String messageId) {
    final listBox = _listKey.currentContext?.findRenderObject();
    final box = _messageKeys[messageId]?.currentContext?.findRenderObject();
    if (listBox is! RenderBox || box is! RenderBox || !box.attached) {
      return null;
    }
    return box.localToGlobal(Offset.zero, ancestor: listBox).dy;
  }

  double? _messageContentOffset(String messageId) {
    if (!_scrollController.hasClients) return null;
    final dy = _messageOffsetInList(messageId);
    if (dy == null) return null;
    return dy - _scrollController.position.pixels;
  }

  double? _messageAlignmentInList(String messageId) {
    final listBox = _listKey.currentContext?.findRenderObject();
    if (listBox is! RenderBox || listBox.size.height <= 0) return null;
    final dy = _messageOffsetInList(messageId);
    if (dy == null) return null;
    return (dy / listBox.size.height).clamp(0.0, 1.0);
  }

  bool _restoreContentOffset(String messageId, double before) {
    if (!_scrollController.hasClients) return false;
    final after = _messageContentOffset(messageId);
    if (after == null) return false;
    final delta = before - after;
    if (delta.abs() <= 0.5) return true;
    final pos = _scrollController.position;
    final target = (pos.pixels + delta).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((target - pos.pixels).abs() <= 0.5) return true;
    _scrollController.jumpTo(target);
    return true;
  }

  Future<void> _loadMessageWindow(
    String messageId,
    int targetTime,
    bool Function() stillWanted,
  ) async {
    if (targetTime <= 0) {
      await _walkHistoryBack(
        reached: () =>
            _chatController.containsId(messageId) || !stillWanted(),
        maxPages: 10,
      );
      return;
    }

    _historyAutoloadSuppressCount++;
    final WindowLoad result;
    try {
      result = await _chatController.loadMessageWindow(
        targetId: messageId,
        targetTime: targetTime,
        newestKnownTime: chat?.lastMsgTime,
        stillWanted: stillWanted,
      );
    } finally {
      _historyAutoloadSuppressCount--;
    }
    if (!mounted) return;
    if (result == WindowLoad.replaced) _deferredIds.clear();
    _syncReactionNotifiersFromMessages();
    _bumpMessages();
    _loadForwardedSenderNames();
    _loadGroupSenderNames();
  }

  Future<void> _walkHistoryBack({
    required bool Function() reached,
    required int maxPages,
    int targetTime = 0,
  }) async {
    if (reached()) return;
    _historyAutoloadSuppressCount++;
    try {
      var page = 0;
      while (mounted &&
          page < maxPages &&
          _hasMoreHistory &&
          !reached() &&
          (_messages.isEmpty || _messages.first.time > targetTime)) {
        page++;
        final before = _messages.isEmpty ? 0 : _messages.first.time;
        await _loadMoreHistory(
          resolveSenderNames: false,
          pageSize: ChatController.historyWalkPageSize,
          persist: false,
        );
        if (!mounted) return;
        final after = _messages.isEmpty ? 0 : _messages.first.time;
        if (after == before) break;
      }
    } finally {
      _historyAutoloadSuppressCount--;
    }
    if (!mounted) return;
    _chatController.persistSessionCache();
    _loadForwardedSenderNames();
    _loadGroupSenderNames();
  }

  Future<void> _loadMoreHistory({
    bool resolveSenderNames = true,
    int? pageSize,
    bool persist = true,
  }) async {
    await _chatController.loadMoreHistory(
      pageSize: pageSize,
      persist: persist,
      onLoadingStarted: _bumpMessages,
      onLoaded: (added) {
        if (added > 0) _syncReactionNotifiersFromMessages();
        _bumpMessages();
        if (resolveSenderNames) {
          _loadForwardedSenderNames();
          _loadGroupSenderNames();
        }
      },
      onError: (_) {
        if (mounted) {
          _isLoadingMore = false;
          _bumpMessages();
        }
      },
    );
  }

  void _applyMergedMessages(
    List<CachedMessage> decodedDesc, {
    bool markLoaded = false,
  }) {
    final anchor = _captureViewportAnchor();
    final changed = _chatController.mergeMessages(decodedDesc);
    _requestCommentCounts();

    if (!changed && !markLoaded) return;

    setState(() {
      if (markLoaded) {
        _isLoading = false;
        _onLoadingFinished();
      }
    });
    if (changed) {
      _syncReactionNotifiersFromMessages();
      _pruneReactionNotifiers();
      _chatController.persistSessionCache();
      _restoreViewportAfterMerge(anchor);
    }
  }

  ({String id, double at, double alignment})? _captureViewportAnchor() {
    if (!_scrollController.hasClients || _scrollNav.isNearBottom()) return null;
    final id = _viewportAnchorId();
    if (id == null) return null;
    final at = _messageContentOffset(id);
    final alignment = _messageAlignmentInList(id);
    if (at == null || alignment == null) return null;
    return (id: id, at: at, alignment: alignment);
  }

  void _restoreViewportAfterMerge(
    ({String id, double at, double alignment})? anchor,
  ) {
    _holdReadMarker();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || anchor == null) {
        _releaseReadMarker();
        return;
      }
      if (_restoreContentOffset(anchor.id, anchor.at)) {
        _releaseReadMarker();
        return;
      }
      _historyAutoloadSuppressCount++;
      unawaited(
        _scrollNav.keepInPlace(anchor.id, anchor.alignment).whenComplete(() {
          _historyAutoloadSuppressCount--;
          _releaseReadMarker();
        }),
      );
    });
  }

  void _requestCommentCounts() {
    if (_commentsMode || !_commentsEnabled) return;
    if ((chat?.type ?? _screen.chatType) != 'CHANNEL') return;
    final pending = <String>[];
    for (final m in _messages) {
      if (m.isControl) continue;
      if (_commentCountsRequested.contains(m.id)) continue;
      _commentCountsRequested.add(m.id);
      pending.add(m.id);
    }
    if (pending.isEmpty) return;
    unawaited(_fetchCommentCounts(pending));
  }

  // #***! запрос не дошёл (нет сети, таймаут, реконнект) — снимаем отметку,
  // #***! иначе посты так и останутся без счётчика до переоткрытия чата
  Future<void> _fetchCommentCounts(List<String> postIds) async {
    final info = await commentsModule.fetchInfo(
      accountId: _myId,
      chatId: _screen.chatId,
      postIds: postIds,
    );
    if (!mounted) return;
    if (info == null) {
      _commentCountsRequested.removeAll(postIds);
      return;
    }
    _onCommentsInfo(commentsModule.infoSnapshot);
  }

  void _onCommentsInfo(Map<String, CommentsInfo> info) {
    if (!mounted) return;
    if (_commentsMode) return;
    var changed = false;
    for (final m in _messages) {
      final count = info[m.id]?.totalCount;
      if (count == null) continue;
      if (_commentCounts[m.id] != count) {
        _commentCounts[m.id] = count;
        changed = true;
      }
    }
    if (changed) setState(() {});
  }

  String _commentsLabelFor(String postId) {
    final l10n = AppLocalizations.of(context)!;
    final count = _commentCounts[postId];
    if (count == null || count == 0) return l10n.commentsWrite;
    return l10n.commentsCount(count);
  }

  void _openComments(CachedMessage post) {
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => ChatScreen(
              chatId: _screen.chatId,
              name: _chatName,
              imageUrl: _chatImageUrl,
              chatType: 'CHANNEL',
              commentPostId: post.id,
              postMessage: _stripInlineKeyboard(post),
            ),
          ),
        )
        .then((_) => _refreshCommentCount(post.id));
  }

  void _refreshCommentCount(String postId) {
    if (!mounted) return;
    _commentCountsRequested.remove(postId);
    _requestCommentCounts();
  }

  CachedMessage _stripInlineKeyboard(CachedMessage post) {
    final attaches = post.attachments;
    if (attaches == null || attaches.isEmpty) return post;
    final filtered = attaches
        .where((a) => a.type != AttachmentType.inlineKeyboard)
        .toList();
    if (filtered.length == attaches.length) return post;
    return post.copyWith(attachments: filtered);
  }

  Future<void> _loadCommentsHistory() async {
    final post = _screen.postMessage;
    final loaded = await commentsModule.fetchHistory(
      _myId,
      _screen.chatId,
      _screen.commentPostId!,
      fromTime: post?.time ?? DateTime.now().millisecondsSinceEpoch,
      forward: 30,
      backward: 0,
    );
    if (!mounted) return;
    final comments = [...loaded]..sort((a, b) => a.time.compareTo(b.time));
    _messages = post != null ? [post, ...comments] : comments;
    _deferredIds.clear();
    _commentsHasMore = comments.isNotEmpty;
    _syncReactionNotifiersFromMessages();
    unawaited(_resolveCommentNames(comments));
    _bumpMessages();
    setState(() {
      _isLoading = false;
      _onLoadingFinished();
    });
  }

  Future<void> _loadMoreComments() async {
    if (_commentsLoadingMore || !_commentsHasMore || _messages.isEmpty) return;
    _commentsLoadingMore = true;
    final newest = _messages.last;
    try {
      final more = await commentsModule.fetchHistory(
        _myId,
        _screen.chatId,
        _screen.commentPostId!,
        fromTime: newest.time,
        forward: 30,
        backward: 0,
      );
      if (!mounted) return;
      final existing = _messages.map((m) => m.id).toSet();
      final fresh = more.where((c) => !existing.contains(c.id)).toList();
      if (fresh.isEmpty) {
        _commentsHasMore = false;
      } else {
        _messages = [..._messages, ...fresh]
          ..sort((a, b) => a.time.compareTo(b.time));
        _syncReactionNotifiersFromMessages();
        unawaited(_resolveCommentNames(fresh));
        _bumpMessages();
      }
    } finally {
      _commentsLoadingMore = false;
    }
  }

  void _onLiveComment(CommentAddedEvent event) {
    if (!mounted) return;
    final comment = event.comment;
    if (comment.senderId == _myId) return;
    if (_chatController.containsId(comment.id)) return;
    final nearBottom = _isNearListBottom();
    if (!nearBottom) _deferredIds.add(comment.id);
    _chatController.addMessage(comment);
    _syncReactionNotifiersFromMessages();
    _bumpMessages();
    unawaited(_resolveCommentNames([comment]));
    if (nearBottom) {
      _scrollNav.scrollToBottom();
    } else {
      _scrollNav.noteMissedMessage();
    }
  }

  bool _isNearListBottom() =>
      _scrollNav.distanceFromBottom() <= _historyPrefetchExtent;

  Future<void> _resolveCommentNames(List<CachedMessage> list) async {
    final ids = list
        .map((m) => m.senderId)
        .where((id) => id != 0 && ContactCache.get(id) == null)
        .toSet();
    if (ids.isEmpty) return;
    final resolved = await messagesModule.ensureContactNames(ids);
    if (resolved && mounted) _bumpMessages();
  }

  void _syncReactionNotifiersFromMessages() {
    for (final m in _messages) {
      if (_reactionNotifiers.containsKey(m.id)) continue;
      final info = m.payload?['reactionInfo'];
      _reactionNotifiers[m.id] = ValueNotifier(
        info is Map ? Map<String, dynamic>.from(info) : null,
      );
    }
  }

  @override
  void deactivate() {
    _saveDraft();
    super.deactivate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_voiceRec.suspend());
      unawaited(_note.suspend());
    }
    if (state != AppLifecycleState.resumed) {
      _saveDraft();
      _captureScrollPoint();
      if (_myId != 0) unawaited(ChatScrollMemory.persist(_myId, _screen.chatId));
    }
    super.didChangeAppLifecycleState(state);
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    final view = View.of(context);
    final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
    final keyboardOpen = keyboard > 100;
    _stickers.keyboardChanged(
      keyboard,
      landscape: view.physicalSize.width > view.physicalSize.height,
    );
    if (keyboardOpen) {
      _keyboardClosedCheck?.cancel();
      _keyboardClosedCheck = null;
    } else if (_keyboardWasOpen && _messageFocusNode.hasFocus) {
      _keyboardClosedCheck?.cancel();
      _keyboardClosedCheck = Timer(
        _keyboardClosedConfirm,
        _releaseComposerIfKeyboardClosed,
      );
    }
    _keyboardWasOpen = keyboardOpen;
  }

  // #***! клавиатуру закрыли жестом назад — отпускаем поле. Ждём чуть-чуть:
  // один кадр с нулевой клавиатурой от прошивки не должен ронять ввод
  void _releaseComposerIfKeyboardClosed() {
    _keyboardClosedCheck = null;
    if (!mounted) return;
    final view = View.of(context);
    if (view.viewInsets.bottom / view.devicePixelRatio > 100) return;
    if (_messageFocusNode.hasFocus) _messageFocusNode.unfocus();
  }

  @override
  void dispose() {
    _keyboardClosedCheck?.cancel();
    _flight.value?.dispose();
    _flight.dispose();
    ChatScreen._open.remove(this);
    if (!_commentsMode && !_screen.preview) {
      unawaited(NotificationBridge.instance.popActiveChat(_screen.chatId));
    }
    _chatController.persistSessionCache();
    if (_myId != 0) unawaited(ChatScrollMemory.persist(_myId, _screen.chatId));
    if (_previewChat) {
      unawaited(chats.subscribeChat(api, _screen.chatId, subscribe: false));
    }
    WidgetsBinding.instance.removeObserver(this);
    _uploadEventSub?.cancel();
    chats.chatsChanged.removeListener(_onChatsBump);
    _otherUnread.dispose();
    _animojiHold.dispose();
    _saveDraft();
    _messageController.removeListener(_onTextChanged);
    _scrollController.removeListener(_onScrollForDate);
    _scrollController.removeListener(_maybeLoadMoreHistory);
    _scrollController.removeListener(_recordScrollPixels);
    _scrollController.removeListener(_scheduleReadMarker);
    _scrollController.removeListener(_followPinnedBar);
    _pins?.removeListener(_onPinsChanged);
    _pinnedBar.dispose();
    _scrollController.removeListener(_scrollNav.updateScrollDownVisible);
    _readMarker.dispose();
    AppVisualStyle.current.removeListener(_onVisualStyleChanged);
    if (!_screen.preview) MediaPlayback.instance.leaveChat(_screen.chatId);
    AppChatChrome.current.removeListener(_onVisualStyleChanged);
    AppComposerStyle.current.removeListener(_onVisualStyleChanged);
    AppComposerBackground.current.removeListener(_onVisualStyleChanged);
    _composerHeight.dispose();
    _pinnedBannerHeight.dispose();
    _floatingDateTimer?.cancel();
    _floatingDateCurved.dispose();
    _floatingDateAnimController.dispose();
    _floatingDate.dispose();
    _scrollDownCurved.dispose();
    _scrollDownAnimController.dispose();
    _hasText.dispose();
    _scheduledCount.dispose();
    _showAttachmentPanel.removeListener(_onAttachPanelToggle);
    _showAttachmentPanel.dispose();
    _mediaSend.dispose();
    _pushSub?.cancel();
    _reactionUpdatesSub?.cancel();
    _forwardedSub?.cancel();
    _messageEventSub?.cancel();
    _commentsInfoSub?.cancel();
    _commentSub?.cancel();
    _connSub?.cancel();
    _voiceRec.dispose();
    _note.dispose();
    debugForceOffline.removeListener(_recomputeHeaderStatus);
    for (final n in _reactionNotifiers.values) {
      n.dispose();
    }
    _reactionNotifiers.clear();
    _reactionAnimation.dispose();
    ChatActivityStore.instance
        .listenable(_screen.chatId)
        .removeListener(_recomputeHeaderStatus);
    ChatMembersStore.instance
        .listenable(_screen.chatId)
        .removeListener(_recomputeHeaderStatus);
    PresenceFetch.revision.removeListener(_onPresenceChanged);
    ContactsModule.revision.removeListener(_onContactsChanged);
    if (_wallpaperListening) {
      ChatWallpaperStore.instance.revision.removeListener(
        _applyEffectiveWallpaper,
      );
    }
    if (_encryptionListening) {
      ChatEncryptionStore.instance.revision.removeListener(_applyEncryption);
      E2eeService.instance.revision.removeListener(_applyEncryption);
    }
    _headerStatusNotifier.dispose();
    _otherReadTime.dispose();
    _chatController.dispose();
    _prank.dispose();
    _uploadStatus.dispose();
    _attachAnim.dispose();
    _commandPanel.dispose();
    _mentionPanel.dispose();
    _selectionAnim.dispose();
    _searchAnim.dispose();
    _searchFocusNode.dispose();
    _search.dispose();
    _selectedIds.dispose();
    _selectScrollTimer?.cancel();
    _detachSelectionPointerRoute();
    _textSelection.dispose();
    _textSelectionDrag.dispose();
    _disposeCommandArguments();
    _messageController.dispose();
    _messageFocusNode.removeListener(_onComposerFocusChanged);
    _messageFocusNode.dispose();
    KeyboardCover.instance.active.removeListener(_onKeyboardCoverChanged);
    if (_coversKeyboard) unawaited(KeyboardCover.instance.release());
    _stickers.dispose();
    _recommendations?.dispose();
    _channelViewsStore?.dispose();
    _scrollController.dispose();
    _shimmerStartTimer?.cancel();
    _shimmerController.dispose();
    _replyTo.dispose();
    _pendingForward.dispose();
    _reactionSettings.dispose();
    _scrollNav.dispose();
    _routeSettle.dispose();
    _routeSettled.dispose();
    _messageKeys.clear();
    super.dispose();
  }

  void _onTextChanged() {
    final newHasText = _messageController.text.trim().isNotEmpty;
    if (newHasText != _hasText.value) {
      _hasText.value = newHasText;
    }
    _commandPanel.update();
    _mentionPanel.update();
  }

  bool _mentionsAvailable() =>
      !_commentsMode && (chat?.type ?? _screen.chatType) == 'CHAT';

  // #***! отвечать можно только там, где вообще есть поле ввода: в канале без
  // прав и в непросмотренной подписке композер заменён плашкой, и «Ответить»
  // раньше открывало ответ в никуда
  bool get _canReply {
    if (_commentsMode) return true;
    final type = chat?.type ?? _screen.chatType;
    if (type == 'CHANNEL' || type == 'CHAT' || type == 'GROUP') {
      if (_previewChat) return false;
    }
    if (type != 'CHANNEL') return true;
    return _canPostToChannel;
  }

  Future<MentionCandidate?> _ownMentionCandidate() async {
    final me = _myId;
    if (me == 0) return null;
    final profile = await AppDatabase.loadProfile(me);
    if (profile == null) return null;
    final name = [
      profile.firstName,
      profile.lastName ?? '',
    ].where((part) => part.trim().isNotEmpty).join(' ');
    if (name.isEmpty) return null;
    return MentionCandidate(id: me, name: name, avatarUrl: profile.baseUrl);
  }

  void _onMentionSelected(MentionCandidate candidate, MentionQuery query) {
    _messageController.insertMention(
      userId: candidate.id,
      name: candidate.name,
      start: query.start,
      end: query.end,
    );
    _mentionPanel.update();
    _messageFocusNode.requestFocus();
  }

  void _onCommandSelected(SlashCommand c) {
    final oldControllers = _commandArgumentControllers;
    final oldFocusNodes = _commandArgumentFocusNodes;
    _commandArgumentControllers = {};
    _commandArgumentFocusNodes = {};
    for (final argument in c.arguments) {
      _commandArgumentControllers[argument.name] = TextEditingController();
      _commandArgumentFocusNodes[argument.name] = FocusNode();
    }
    _messageController.clear();
    _hasText.value = false;
    setState(() => _selectedCommand = c);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _disposeCommandArgumentMaps(oldControllers, oldFocusNodes);
      if (!mounted) return;
      if (c.arguments.isEmpty) {
        _messageFocusNode.unfocus();
      } else {
        _commandArgumentFocusNodes[c.arguments.first.name]?.requestFocus();
      }
    });
  }

  void _cancelSelectedCommand() {
    if (_selectedCommand == null) return;
    _closeSelectedCommand(focusMessage: true);
  }

  void _disposeCommandArguments() {
    _disposeCommandArgumentMaps(
      _commandArgumentControllers,
      _commandArgumentFocusNodes,
    );
    _commandArgumentControllers = {};
    _commandArgumentFocusNodes = {};
  }

  void _closeSelectedCommand({bool focusMessage = false}) {
    final controllers = _commandArgumentControllers;
    final focusNodes = _commandArgumentFocusNodes;
    _commandArgumentControllers = {};
    _commandArgumentFocusNodes = {};
    setState(() => _selectedCommand = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _disposeCommandArgumentMaps(controllers, focusNodes);
      if (focusMessage && mounted) _messageFocusNode.requestFocus();
    });
  }

  void _disposeCommandArgumentMaps(
    Map<String, TextEditingController> controllers,
    Map<String, FocusNode> focusNodes,
  ) {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    for (final node in focusNodes.values) {
      node.dispose();
    }
  }

  Map<String, dynamic> _selectedCommandArguments() => Map.unmodifiable({
    for (final entry in _commandArgumentControllers.entries)
      entry.key: entry.value.text.trim(),
  });

  void _restoreDraft() {
    if (_myId == 0 || _commentsMode || _messageController.text.isNotEmpty) {
      return;
    }
    final shared = _screen.initialText?.trim();
    final draft = (shared != null && shared.isNotEmpty)
        ? shared
        : DraftStore.instance.get(_myId, _screen.chatId);
    if (draft == null || draft.isEmpty) return;
    _messageController.text = draft;
    _messageController.selection = TextSelection.collapsed(
      offset: draft.length,
    );
  }

  void _saveDraft() {
    if (_myId == 0 || _commentsMode || _screen.preview) return;
    // #***! черновик зашифрованного чата осел бы на диске открытым текстом
    if (_encryptionEnabled) {
      if (DraftStore.instance.get(_myId, _screen.chatId) != null) {
        unawaited(DraftStore.instance.clear(_myId, _screen.chatId));
      }
      return;
    }
    unawaited(
      DraftStore.instance.set(
        _myId,
        _screen.chatId,
        _messageController.buildContent().text,
      ),
    );
  }

  void _onAttachPanelToggle() {
    if (_showAttachmentPanel.value) {
      _attachAnim.forward();
    } else {
      _attachAnim.reverse();
    }
  }

  int _computeOtherReadTime() {
    final c = chat;
    if (c == null) return 0;
    int otherReadTime = 0;
    for (final entry in c.participants.entries) {
      if (entry.key != _myId && entry.value > otherReadTime) {
        otherReadTime = entry.value;
      }
    }
    return otherReadTime;
  }

  void _syncOtherReadTime() {
    final t = _computeOtherReadTime();
    if (_otherReadTime.value != t) _otherReadTime.value = t;
  }

  String? _effectiveStatus(CachedMessage msg) {
    if (msg.senderId != _myId) return null;
    if (msg.status == 'sending' ||
        msg.status == 'pending' ||
        msg.status == 'error') {
      return msg.status;
    }
    return 'sent';
  }

  void _onIncomingPush(Packet packet) {
    if (!mounted) return;
    switch (packet.opcode) {
      case Opcode.notifMark:
        _onMessageRead(packet);
      case Opcode.notifTyping:
        _onTyping(packet);
      case Opcode.notifMsgDelayed:
        final p = packet.payload;
        if (p is Map && p['chatId'] == _screen.chatId) {
          // lastDelayedUpdateTime — авторитетный признак от сервера:
          // 0 — отложенных в чате не осталось, иначе они есть. Реагируем
          // мгновенно по пушу, не дожидаясь повторного запроса.
          final t = p['lastDelayedUpdateTime'];
          if (t is int && t == 0) {
            _scheduledCount.value = 0;
          } else {
            if (_scheduledCount.value == 0) _scheduledCount.value = 1;
            _refreshScheduledCount();
          }
        }
    }
  }

  void _markHasScheduled() {
    if (_scheduledCount.value == 0) _scheduledCount.value = 1;
  }

  Future<void> _refreshScheduledCount() async {
    if (_myId == 0) return;
    try {
      final list = await messagesModule.fetchDelayedMessages(
        _myId,
        _screen.chatId,
      );
      if (mounted) _scheduledCount.value = list.length;
    } catch (_) {}
  }

  void _bumpMessages() {
    _combinedItemsCache = null;
    _messagesRev.value++;
  }

  MessageFlight? _flightFor(String messageId) {
    final flight = _flight.value;
    return flight != null && flight.messageId == messageId ? flight : null;
  }

  void _markEntering(String messageId) {
    final cleanupPending = _enteringIds.isNotEmpty;
    _enteringIds.add(messageId);
    if (cleanupPending) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _enteringIds.clear());
  }

  void _noteSent(String? messageId, {required bool fly}) {
    if (messageId == null) return;
    final from = fly && _scrollNav.isNearBottom()
        ? ComposerSnapshot.capture(
            _messageFocusNode,
            fieldColor: _composerFieldColor(),
          )
        : null;
    _flight.value?.complete();
    final flight = MessageFlight(messageId: messageId, from: from, vsync: this);
    flight.addListener(() => _onFlightChanged(flight));
    _flight.value = flight;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_flight.value, flight)) flight.start();
    });
  }

  Color _composerFieldColor() {
    final cs = Theme.of(context).colorScheme;
    return Color.alphaBlend(
      cs.surfaceContainerHighest.withValues(alpha: 0.92),
      cs.surface,
    );
  }

  void _onFlightChanged(MessageFlight flight) {
    if (!flight.done) {
      if (!flight.carriesBubble) _bumpMessages();
      return;
    }
    if (identical(_flight.value, flight)) _flight.value = null;
    _bumpMessages();
    WidgetsBinding.instance.addPostFrameCallback((_) => flight.dispose());
  }

  void _enterSelection(CachedMessage message) {
    if (message.isControl) return;
    Haptics.medium();
    if (_selectedIds.value.contains(message.id)) return;
    _selectedIds.value = {..._selectedIds.value, message.id};
    _syncSelectionAnim();
  }

  void _toggleSelection(CachedMessage message) {
    if (message.isControl) return;
    final next = Set<String>.from(_selectedIds.value);
    if (!next.remove(message.id)) next.add(message.id);
    Haptics.selection();
    _selectedIds.value = next;
    if (!next.contains(message.id)) _exitTextSelection(message.id);
    _syncSelectionAnim();
  }

  void _clearSelection() {
    _exitTextSelection();
    if (_selectedIds.value.isEmpty) return;
    _selectedIds.value = const {};
    _syncSelectionAnim();
  }

  void _attachSelectionPointerRoute() {
    if (_selectionPointerRoute) return;
    _selectionPointerRoute = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(
      _onSelectionPointerEvent,
    );
  }

  void _detachSelectionPointerRoute() {
    if (!_selectionPointerRoute) return;
    _selectionPointerRoute = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(
      _onSelectionPointerEvent,
    );
  }

  void _onSelectionPointerEvent(PointerEvent event) {
    if (_textSelection.value == null) {
      _detachSelectionPointerRoute();
      return;
    }
    if (event.kind != PointerDeviceKind.mouse &&
        event.kind != PointerDeviceKind.trackpad) {
      return;
    }
    if (event is PointerMoveEvent) {
      if (event.buttons & kPrimaryMouseButton == 0) return;
      _onTextSelectionDrag(event.position);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _onTextSelectionDrag(null);
      _detachSelectionPointerRoute();
    }
  }

  void _startTextSelection(
    CachedMessage message,
    Offset globalPosition,
    MessageTextSelectionGranularity granularity,
    bool showHandles,
  ) {
    if (message.isControl || !message.hasSelectableContent) return;
    _textRangeAnchorId = message.id;
    _draggingMessageRange = false;
    _lastSelectionDragPosition = null;
    _textSelectionFromTouch = showHandles;
    if (!showHandles) _attachSelectionPointerRoute();
    _textSelectionDrag.value = null;
    _textSelection.value = (
      id: message.id,
      pos: globalPosition,
      granularity: granularity,
      showHandles: showHandles,
      suppressed: false,
    );
  }

  bool _isPointInsideChatPane(Offset globalPosition) {
    final object = context.findRenderObject();
    if (object is! RenderBox || !object.attached || !object.hasSize) {
      return true;
    }
    return (Offset.zero & object.size).contains(
      object.globalToLocal(globalPosition),
    );
  }

  String? _messageIdAt(Offset globalPosition) {
    final view = View.maybeOf(context);
    if (view == null) return null;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      globalPosition,
      view.viewId,
    );
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMessageRowHitArea) return target.messageId;
    }
    return null;
  }

  void _onTextSelectionDrag(Offset? globalPosition) {
    if (globalPosition == null) {
      _selectScrollTimer?.cancel();
      _selectScrollTimer = null;
      _selectScrollPosition = null;
      _textSelectionDrag.value = null;
      if (_draggingMessageRange) _textSelection.value = null;
      _draggingMessageRange = false;
      _textRangeAnchorId = null;
      return;
    }
    if (globalPosition == _lastSelectionDragPosition) return;
    _lastSelectionDragPosition = globalPosition;
    _selectScrollPosition = globalPosition;
    if (!_textSelectionFromTouch) _updateSelectionAutoScroll();
    _updateSelectionAt(globalPosition);
  }

  void _updateSelectionAutoScroll() {
    final position = _selectScrollPosition;
    final box = _listKey.currentContext?.findRenderObject();
    if (position == null || box is! RenderBox || !box.hasSize) {
      _selectScrollTimer?.cancel();
      _selectScrollTimer = null;
      return;
    }
    final local = box.globalToLocal(position);
    const edge = 56.0;
    final inZone =
        local.dy < edge || local.dy > box.size.height - edge;
    if (!inZone) {
      _selectScrollTimer?.cancel();
      _selectScrollTimer = null;
      return;
    }
    _selectScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _scrollSelectionStep(),
    );
  }

  void _scrollSelectionStep() {
    final globalPosition = _selectScrollPosition;
    final box = _listKey.currentContext?.findRenderObject();
    if (globalPosition == null ||
        box is! RenderBox ||
        !box.hasSize ||
        !_scrollController.hasClients) {
      _selectScrollTimer?.cancel();
      _selectScrollTimer = null;
      return;
    }
    final local = box.globalToLocal(globalPosition);
    final scrollPosition = _scrollController.position;
    const edge = 56.0;
    var step = 0.0;
    if (local.dy < edge) {
      step = (edge - local.dy) * 0.35;
    } else if (local.dy > box.size.height - edge) {
      step = -(local.dy - (box.size.height - edge)) * 0.35;
    }
    if (step == 0) {
      _selectScrollTimer?.cancel();
      _selectScrollTimer = null;
      return;
    }
    final sign = scrollPosition.axisDirection == AxisDirection.up ? 1.0 : -1.0;
    final target = (scrollPosition.pixels + step * sign)
        .clamp(
          scrollPosition.minScrollExtent,
          scrollPosition.maxScrollExtent,
        )
        .toDouble();
    if (target == scrollPosition.pixels) {
      _selectScrollTimer?.cancel();
      _selectScrollTimer = null;
      return;
    }
    _scrollController.jumpTo(target);
    _updateSelectionAt(globalPosition);
  }

  void _updateSelectionAt(Offset globalPosition) {
    final anchorId = _textRangeAnchorId;
    final current = _textSelection.value;
    if (anchorId == null || current == null || _textSelectionFromTouch) {
      _textSelectionDrag.value = globalPosition;
      return;
    }
    final hoverId = _messageIdAt(globalPosition);
    if (hoverId == null) {
      if (!_draggingMessageRange) _textSelectionDrag.value = globalPosition;
      return;
    }
    if (hoverId == anchorId) {
      if (_draggingMessageRange) {
        _draggingMessageRange = false;
        _selectedIds.value = const {};
        _syncSelectionAnim();
        _textSelection.value = (
          id: current.id,
          pos: current.pos,
          granularity: current.granularity,
          showHandles: current.showHandles,
          suppressed: false,
        );
      }
      _textSelectionDrag.value = globalPosition;
      return;
    }
    if (!_draggingMessageRange) {
      _draggingMessageRange = true;
      _textSelection.value = (
        id: current.id,
        pos: current.pos,
        granularity: current.granularity,
        showHandles: current.showHandles,
        suppressed: true,
      );
      _textSelectionDrag.value = null;
    }
    _selectMessageRange(anchorId, hoverId);
  }

  void _selectMessageRange(String firstId, String secondId) {
    final firstIndex = _messages.indexWhere((m) => m.id == firstId);
    final secondIndex = _messages.indexWhere((m) => m.id == secondId);
    if (firstIndex < 0 || secondIndex < 0) return;
    final from = math.min(firstIndex, secondIndex);
    final to = math.max(firstIndex, secondIndex);
    final ids = <String>{
      for (var i = from; i <= to; i++)
        if (!_messages[i].isControl) _messages[i].id,
    };
    if (setEquals(ids, _selectedIds.value)) return;
    _selectedIds.value = ids;
    _syncSelectionAnim();
  }

  void _exitTextSelection([String? onlyId]) {
    final current = _textSelection.value;
    if (current == null) return;
    if (onlyId != null && current.id != onlyId) return;
    _detachSelectionPointerRoute();
    _textSelection.value = null;
  }

  void _syncSelectionAnim() {
    if (_selectedIds.value.isEmpty) {
      _selectionAnim.reverse();
    } else if (_selectionAnim.status != AnimationStatus.forward &&
        _selectionAnim.value < 1) {
      _selectionAnim.forward();
    }
  }

  List<CachedMessage> _selectedMessages(Set<String> ids) =>
      _messages.where((m) => ids.contains(m.id)).toList();

  List<CachedMessage> _copyableSelection(Set<String> ids) => [
    for (final m in _messages)
      if (ids.contains(m.id) &&
          (MessageDecryptionCache.instance.readableText(m) ?? '').isNotEmpty)
        m,
  ];

  CachedMessage? _singleEditable(Set<String> ids) {
    if (ids.length != 1) return null;
    final list = _selectedMessages(ids);
    if (list.isEmpty) return null;
    return _canEditMessage(list.first) ? list.first : null;
  }

  void _copySelected(List<CachedMessage> messages) {
    if (messages.isEmpty) return;
    final text = messages
        .map((m) => MessageDecryptionCache.instance.readableText(m) ?? '')
        .where((t) => t.isNotEmpty)
        .join('\n\n');
    Clipboard.setData(ClipboardData(text: text));
    Haptics.tap();
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.msgActionsCopied,
    );
    _clearSelection();
  }

  void _editSelected(CachedMessage message) {
    _clearSelection();
    _startEditMessage(message);
  }

  Future<void> _deleteSelected() async {
    final msgs = _selectedMessages(_selectedIds.value);
    if (msgs.isEmpty) return;

    final serverMsgs = msgs.where((m) => !m.id.startsWith('temp_')).toList();
    if (serverMsgs.isEmpty) {
      for (final m in msgs) {
        _startDeleteAnimation(m.id);
      }
      _clearSelection();
      return;
    }

    final canForEveryone = serverMsgs.every((m) => m.senderId == _myId);
    final forEveryone = await _showDeleteMessageDialog(canForEveryone);
    if (forEveryone == null || !mounted) return;

    for (final m in msgs) {
      if (m.id.startsWith('temp_')) _startDeleteAnimation(m.id);
    }
    _deleteWithUndo(serverMsgs, forEveryone: forEveryone);
    _clearSelection();
  }

  void _replySelected() {
    final msgs = _selectedMessages(_selectedIds.value);
    if (msgs.isEmpty) return;
    final message = msgs.first;
    _clearSelection();
    _textSend.startReply(message);
  }

  void _forwardSelected() {
    final msgs = _selectedMessages(_selectedIds.value);
    _clearSelection();
    unawaited(_forwardMessages(msgs));
  }

  // #***! пересылка это серверная копия, текст подставляет сервер а не мы
  Future<void> _forwardMessages(List<CachedMessage> msgs) async {
    final forwardable = msgs
        .where((message) => int.tryParse(message.id) != null)
        .toList();
    if (forwardable.isEmpty) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenNothingToForward,
      );
      return;
    }
    if (_encryptionEnabled) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.e2eeForwardBlocked,
      );
      return;
    }

    final ordered = [...forwardable]..sort((a, b) => a.time.compareTo(b.time));
    final request = ForwardRequest(
      sourceChatId: _screen.chatId,
      sourceChatName: _chatName,
      sourceChatIconUrl: _chatImageUrl,
      sourceChatType: _screen.chatType,
      messages: ordered,
    );
    final target = await openForwardScreen(
      context: context,
      messageCount: forwardable.length,
      batch: request,
    );
    if (target == null || !mounted) return;

    if (target.chatId == _screen.chatId) {
      _textSend.setForwardRequest(request);
      return;
    }

    pushSwipeable(
      context,
      (_) => ChatScreen(
        chatId: target.chatId,
        name: target.name,
        imageUrl: target.imageUrl,
        chatType: target.chatType,
        forwardRequest: request,
      ),
    );
  }

  PreferredSizeWidget _previewSafeBar(PreferredSizeWidget bar) =>
      _screen.preview
      ? PreferredSize(
          preferredSize: bar.preferredSize,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: bar,
          ),
        )
      : bar;

  Widget _composerAreaWidget() {
    return ComposerArea(
      selectionAnim: _selectionAnim,
      searchAnim: _searchAnim,
      attachAnim: _attachAnim,
      trayAnim: _mentionPanel.anim,
      stickers: _stickers,
      selectedCommand: _selectedCommand,
      commandArgumentControllers: _commandArgumentControllers,
      commandArgumentFocusNodes: _commandArgumentFocusNodes,
      onCancelSelectedCommand: _cancelSelectedCommand,
      onSendMessage: _sendMessage,
      showAttachmentPanel: _showAttachmentPanel,
      onPickFile: _pickAndUploadFile,
      onSendFileById: _mediaSend.sendFileById,
      commentsMode: _commentsMode,
      chatType: _screen.chatType,
      chatId: _screen.chatId,
      peerName: _screen.name,
      onOpenEncryption: _openEncryptionSettings,
      chrome: _effectiveChrome,
      chromeVignette: _chromeVignette,
      pillBackdrop: _pillBackdrop,
      barBackdrop: _barBackdrop,
      replyTo: _replyTo,
      forward: _pendingForward,
      myId: _myId,
      hasText: _hasText,
      uploadStatus: _uploadStatus,
      messageController: _messageController,
      messageFocusNode: _messageFocusNode,
      voiceRec: _voiceRec,
      note: _note,
      onToggleStickerPanel: _toggleStickerPanel,
      onOpenMiniApp: _hasMiniApp ? () => unawaited(_openMiniApp()) : null,
      onScheduleMessage: _scheduleMessage,
      onSendOptions: _openSendOptions,
      onRecordingSendOptions: _openRecordingSendOptions,
      scheduledCount: _commentsMode ? null : _scheduledCount,
      onOpenScheduled: _commentsMode ? null : _openScheduledMessages,
      onOpenAttach: _openAttachmentSheet,
      onOpenAttachScheduled: _openAttachmentSheetScheduled,
      onSendHistory: _mediaSend.sendHistoryFile,
      onCancelReply: _textSend.cancelReply,
      onCancelForward: _textSend.cancelForward,
      onToggleForwardSender: _textSend.toggleForwardSender,
      crossChatReplySupported: _crossChatReplySupported,
      onPickReplyChat: _pickReplyChat,
      formatElapsed: formatVoiceElapsed,
      onPasteMedia: ClipboardMedia.supported ? _handlePasteMedia : null,
      onInsertContent: _insertKeyboardContent,
      isMuted: chat?.isMuted ?? false,
      onToggleMute: _toggleChatMute,
      channelSubscribed: !_previewChat,
      canPostToChannel: _canPostToChannel,
      channelSubscribing: _subscribing,
      onSubscribe: _subscribeChannel,
      onStickerTap: _mediaSend.sendSticker,
      onStickerSendSilent: (sticker) =>
          unawaited(_mediaSend.sendSticker(sticker, notify: false)),
      onStickerSchedule: (sticker) => unawaited(_scheduleSticker(sticker)),
      sendTarget: _sendTargetKind,
      onEmojiTap: _insertAnimoji,
      selectedIds: _selectedIds,
      onReplySelected: _replySelected,
      onForwardSelected: _forwardSelected,
      forwardDisabled: chat?.forwardDisabled ?? false,
      replyDisabled: !_canReply,
      composerFrosted: _composerFrosted,
      botStart: _peerIsBot && _isPersonDialog
          ? BotStartPrompt(
              revision: _messagesRev,
              due: () => _botStartDue,
              onStart: _startBot,
            )
          : null,
    );
  }

  bool _canEditMessage(CachedMessage message) {
    if (message.senderId != _myId) return false;
    if (message.id.startsWith('temp_')) return false;
    if (message.isControl) return false;
    if (message.forwardedAttachment != null) return false;
    final status = message.status;
    if (status == 'sending' || status == 'error') return false;
    return ServerLimits.of(_myId).canEditSentAt(message.time);
  }

  bool _refuseTooLong(String text) {
    if (ServerLimits.of(_myId).fitsText(text)) return false;
    Haptics.error();
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.chatScreenMessageTooLong,
    );
    return true;
  }

  Future<String?> _editableText(CachedMessage message) async {
    final text = message.text ?? '';
    final decryption = await MessageDecryptionCache.instance.resolve(
      accountId: message.accountId,
      chatId: message.chatId,
      messageId: message.id,
      cipherText: text,
    );
    if (decryption == null) return text;
    return decryption.isDecrypted ? decryption.plaintext : null;
  }

  Future<void> _startEditMessage(CachedMessage message) async {
    final original = await _editableText(message);
    if (!mounted) return;
    if (original == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.e2eeEditUnavailable,
      );
      return;
    }
    final decrypted = original != (message.text ?? '');
    final formatRanges = decrypted
        ? const <FormatRange>[]
        : message.formatRanges;
    final cs = Theme.of(context).colorScheme;
    final photos = _encryptionEnabled
        ? null
        : MessageMediaDraft.editablePhotos(message);

    final content = await showAppBottomSheet<EditedMessage>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cs.surfaceContainerHigh,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => EditMessageSheet(
        text: original,
        formatRanges: formatRanges,
        photos: photos,
      ),
    );

    if (content == null || !mounted) return;

    final rawText = content.text;
    final newText = rawText.trim();
    final elements = trimmedElements(content.elements, rawText, newText);
    final attachments = content.attachments;

    final oldElements = serializeFormatElements(
      formatRanges.where((r) => composerFormats.contains(r.format)),
    );
    if (attachments == null &&
        newText == original &&
        _sameElements(elements, oldElements)) {
      return;
    }

    if (_refuseTooLong(newText)) return;
    final wireText = await _encryptOutgoing(newText);
    if (wireText == null || !mounted) return;
    final editEncrypted = wireText != newText;
    final accepted = await messagesModule.editMessage(
      _screen.chatId,
      message.id,
      text: wireText,
      elements: editEncrypted ? const [] : elements,
      encryptedPayload: editEncrypted,
      attachments: attachments,
    );
    if (!mounted) return;
    if (accepted == null) {
      Haptics.error();
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.scheduledEditFailed,
      );
      return;
    }

    final editedText = editEncrypted
        ? wireText
        : (accepted.text ?? wireText);
    final attaches = attachments == null ? null : accepted.attaches;
    final idx = _chatController.indexOfId(message.id);
    if (idx != -1) {
      final old = _messages[idx];
      final newHistory = KometSettings.viewRedacted.value
          ? CachedMessage.appendEditHistory(
              old.editHistory,
              old.text,
              DateTime.now().millisecondsSinceEpoch,
            )
          : old.editHistory;
      final editSealed = editEncrypted && _e2eeActive
          ? await E2eeService.instance.sealText(_myId, _screen.chatId, newText)
          : null;
      final edited = CachedMessage(
        id: old.id,
        accountId: old.accountId,
        chatId: old.chatId,
        senderId: old.senderId,
        text: editedText.isEmpty ? null : editedText,
        time: old.time,
        status: 'EDITED',
        payload: {
          ...?old.payload,
          'elements': editEncrypted
              ? const <Map<String, dynamic>>[]
              : (accepted.elements ?? elements),
          'attaches': ?attaches,
        },
        attachments: attaches == null
            ? old.attachments
            : [
                for (final attach in attaches)
                  MessageAttachment.fromMap(attach),
              ],
        isControl: old.isControl,
        editHistory: newHistory,
        sealedText: editSealed,
        e2ee: editSealed == null
            ? CachedMessage.e2eeNone
            : CachedMessage.e2eeText,
      );
      if (editEncrypted) {
        MessageDecryptionCache.instance.seed(
          message.id,
          newText,
          accountId: _myId,
          chatId: _screen.chatId,
          cipherText: wireText,
        );
      }
      _chatController.setMessageAt(idx, edited);
      _bumpMessages();
      unawaited(_chatController.persistOutgoing(edited));
    }
    Haptics.send();
  }

  Future<void> _confirmDeleteMessage(String messageId, bool isMe) async {
    final isLocalOnly = messageId.startsWith('temp_');
    final canForEveryone = (isMe || _canDeleteOthers) && !isLocalOnly;

    if (isLocalOnly) {
      _startDeleteAnimation(messageId);
      return;
    }

    final message = _chatController.byId(messageId);
    if (message == null) return;
    final forEveryone = await _showDeleteMessageDialog(canForEveryone);
    if (forEveryone == null || !mounted) return;
    _deleteWithUndo([message], forEveryone: forEveryone);
  }

  void _deleteWithUndo(
    List<CachedMessage> messages, {
    required bool forEveryone,
  }) {
    final chatId = _screen.chatId;
    final accountId = _myId;
    final ids = messages.map((m) => m.id).toList();
    final overlay = Overlay.of(context, rootOverlay: true);
    final deleteFailedText = AppLocalizations.of(
      context,
    )!.chatScreenDeleteMessagesFailed;
    final pending = PendingMessageDeletions.instance..hold(chatId, messages);
    ids.forEach(_startDeleteAnimation);
    void restore() {
      if (mounted) {
        _deletingIds.removeAll(ids);
        _bumpMessages();
      }
      pending.restore(chatId, ids);
    }

    showUndoNotification(
      context,
      AppLocalizations.of(context)!.undoMessagesDeleted(ids.length),
      onUndo: restore,
      onCommit: () async {
        final ok = await messagesModule.deleteMessages(
          chatId,
          ids,
          forEveryone: forEveryone,
        );
        if (!ok) {
          restore();
          Haptics.error();
          if (overlay.mounted) {
            showCustomNotificationOnOverlay(overlay, deleteFailedText);
          }
          return;
        }
        pending.drop(chatId, ids);
        pinsModule.forget(accountId, chatId, ids);
        try {
          for (final id in ids) {
            await AppDatabase.deleteMessage(accountId, chatId, id);
          }
          await chats.reconcileLastMessage(accountId, chatId);
        } catch (_) {}
      },
    );
  }

  void _startDeleteAnimation(String messageId) {
    if (!_deletingIds.add(messageId)) return;
    Haptics.tap();
    _bumpMessages();
  }

  Future<void> _finalizeDelete(String messageId) async {
    if (!mounted || !_deletingIds.remove(messageId)) return;
    final idx = _chatController.indexOfId(messageId);
    if (idx != -1) {
      _chatController.removeMessageAt(idx);
      _reactionNotifiers.remove(messageId)?.dispose();
    }
    _bumpMessages();
    if (PendingMessageDeletions.instance.isPending(_screen.chatId, messageId)) {
      return;
    }
    try {
      await AppDatabase.deleteMessage(_myId, _screen.chatId, messageId);
      await chats.reconcileLastMessage(_myId, _screen.chatId);
    } catch (_) {}
  }

  Future<bool?> _showDeleteMessageDialog(bool canForEveryone) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    var alsoForEveryone = canForEveryone;
    return showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocalState) {
            return AlertDialog(
              backgroundColor: cs.surfaceContainerHigh,
              shape: AppShape.dialogBorder,
              title: Text(l10n.chatScreenDeleteMessageTitle),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.chatScreenDeleteMessageConfirm,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 15),
                  ),
                  if (canForEveryone) ...[
                    const SizedBox(height: 16),
                    InkWell(
                      onTap: () => setLocalState(
                        () => alsoForEveryone = !alsoForEveryone,
                      ),
                      borderRadius: BorderRadius.circular(8),
                      child: Row(
                        children: [
                          Checkbox(
                            value: alsoForEveryone,
                            onChanged: (v) => setLocalState(
                              () => alsoForEveryone = v ?? false,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              l10n.chatScreenDeleteAlsoFor(_screen.name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: cs.onSurface,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(l10n.chatInfoActionCancel),
                ),
                TextButton(
                  onPressed: () =>
                      Navigator.pop(ctx, canForEveryone && alsoForEveryone),
                  child: Text(
                    l10n.msgActionsDelete,
                    style: TextStyle(color: cs.error),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _onMessageEvent(MessageEvent event) {
    if (!mounted) return;
    if (_commentsMode) return;
    switch (event) {
      case MessageAddedEvent(:final message):
        if (_chatController.containsId(message.id)) return;
        final isOwn = message.senderId == _myId;
        if (isOwn && message.clientId != null) {
          final tempIdx = _chatController.indexOfTempByClientId(
            message.clientId!,
          );
          if (tempIdx != -1) {
            _flight.value?.retarget(_messages[tempIdx].id, message.id);
            _chatController.setMessageAt(
              tempIdx,
              confirmEcho(_messages[tempIdx], message),
            );
            _bumpMessages();
            return;
          }
        }
        if (!isOwn) {
          _notePeerReadThrough(message);
          _clearTyping(message.senderId);
          Haptics.tap();
        }
        if (_chatController.hasNewer) {
          if (!isOwn) _noteOffscreenArrival(message);
          _prank.checkTrigger(message);
          return;
        }
        final nearBottom = _scrollNav.isNearBottom();
        if (nearBottom) {
          _markEntering(message.id);
        } else {
          _deferredIds.add(message.id);
        }
        _chatController.addMessage(message);
        _bumpMessages();
        if (nearBottom) {
          _scrollNav.scrollToBottom();
          if (!isOwn) _scheduleReadMarker();
        } else if (!isOwn) {
          _noteOffscreenArrival(message);
        }
        _prank.checkTrigger(message);
      case MessageEditedEvent(:final message):
        final idx = _chatController.indexOfId(message.id);
        if (idx == -1) return;
        _chatController.setMessageAt(idx, message);
        _bumpMessages();
      case MessageSentEvent(:final tempId, :final message):
        final idx = _chatController.indexOfId(tempId);
        if (idx == -1) return;
        _flight.value?.retarget(tempId, message.id);
        _chatController.setMessageAt(idx, message);
        _bumpMessages();
      case MessageRemovedEvent(:final messageId):
        final idx = _chatController.indexOfId(messageId);
        if (idx == -1) return;
        _chatController.removeMessageAt(idx);
        _bumpMessages();
        _reactionNotifiers.remove(messageId)?.dispose();
      case MessageMarkedDeletedEvent(:final messageId):
        final idx = _chatController.indexOfId(messageId);
        if (idx == -1) return;
        if (_messages[idx].deleted) return;
        _chatController.setMessageAt(idx, _messages[idx].copyWith(deleted: true));
        _bumpMessages();
      case MessageReactionsChangedEvent(:final messageId, :final reactionInfo):
        _reactionNotifiers[messageId]?.value = reactionInfo;
    }
  }

  Future<void> _loadOtherPresence() async {
    final otherId = _resolveOtherId();
    if (otherId == null) return;
    if (_syncOtherPresence()) {
      _recomputeHeaderStatus();
      return;
    }
    try {
      final entry = await PresenceFetch.get(otherId);
      if (!mounted || entry == null) return;
      PresenceFetch.apply(otherId, entry);
    } catch (_) {}
  }

  bool _syncOtherPresence() {
    final otherId = _resolveOtherId();
    if (otherId == null) return false;
    final p = PresenceFetch.live(otherId);
    if (p == null) return false;
    _otherStatus = (p['status'] as int?) ?? 0;
    _otherSeenTime = p['seen'] as int?;
    return true;
  }

  void _onPresenceChanged() {
    if (!mounted) return;
    if (_syncOtherPresence()) _recomputeHeaderStatus();
  }

  void _onVisualStyleChanged() {
    if (mounted) {
      setState(() {});
      _bumpMessages();
    }
  }

  void _onContactsChanged() {
    if (mounted) setState(() {});
  }

  String _headerAvatarUrl() {
    if (!_commentsMode && _screen.chatType == 'DIALOG') {
      final otherId = _resolveOtherId();
      if (otherId != null) {
        final cached = ContactCache.getAvatar(otherId);
        if (cached != null && cached.isNotEmpty) return cached;
      }
    }
    return _chatImageUrl;
  }

  String get _chatName {
    final title = chat?.title;
    if (_screen.chatType == 'DIALOG' || title == null || title.isEmpty) {
      return _screen.name;
    }
    return title;
  }

  String get _chatImageUrl {
    final icon = chat?.iconUrl;
    if (_screen.chatType == 'DIALOG' || icon == null || icon.isEmpty) {
      return _screen.imageUrl;
    }
    return icon;
  }

  String _headerName() {
    if (_commentsMode) return AppLocalizations.of(context)!.commentsTitle;
    if (_screen.chatType == 'DIALOG') {
      final otherId = _resolveOtherId();
      if (otherId != null) {
        final cached = ContactCache.get(otherId);
        if (cached != null && cached.isNotEmpty) return cached;
      }
    }
    return _chatName;
  }

  bool get _hasMiniApp {
    if (_screen.chatType != 'DIALOG' || _commentsMode) return false;
    final peerId = _resolveOtherId();
    if (peerId == null) return false;
    if (hasMiniAppOption(ContactCache.getOptions(peerId))) return true;
    return hasMiniAppOption(chat?.options);
  }

  int _moneyBotId = 0;

  Future<void> _loadMoneyBot() async {
    final botId = await webAppModule.moneyTransferBotId();
    if (mounted) _moneyBotId = botId;
  }

  // #***! как в MAX: диалог с человеком, не ботом и не собой, и чат уже есть
  // на сервере — мини аппа узнаёт получателя по chatId из подписанных данных
  bool get _canSendMoney {
    if (_moneyBotId == 0 || !_isPersonDialog || _peerIsBot) return false;
    final peerId = _resolveOtherId();
    return chat != null && peerId != null && peerId != _myId;
  }

  Future<void> _sendMoney() => openMiniApp(
    context,
    botId: _moneyBotId,
    chatId: _screen.chatId,
    title: AppLocalizations.of(context)!.moneyTransferAppTitle,
    entryPoint: WebAppEntryPoint.moneyButtonMore,
  );

  Future<void> _openMiniApp() async {
    final peerId = _resolveOtherId();
    if (peerId == null) return;
    await openMiniApp(
      context,
      botId: peerId,
      chatId: _screen.chatId,
      title: _headerName(),
    );
  }

  bool get _canUseQuickReplies => _canReply && !_screen.preview &&
      !_commentsMode && !_selectionMode && _selectedCommand == null &&
      _myId > 0 && TokenStorage.knownActiveAccountId == _myId;

  Future<void> _openQuickReplies() async {
    if (!_canUseQuickReplies) return;
    final owner = _myId;
    final epoch = TokenStorage.accountEpoch;
    bool allowed() => mounted && _canUseQuickReplies && _myId == owner &&
        TokenStorage.accountEpoch == epoch;
    final text = await showQuickRepliesDialog(context, QuickReplyStore(owner, allowed));
    if (text == null || !allowed()) return;
    final draft = QuickReply.appendToDraft(_messageController.text, text);
    _messageController.value = TextEditingValue(text: draft,
      selection: TextSelection.collapsed(offset: draft.length));
    _messageFocusNode.requestFocus();
  }

  void _openChatMenu(BuildContext btnContext) {
    final box = btnContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final anchorRect = box.localToGlobal(Offset.zero) & box.size;
    final l10n = AppLocalizations.of(context)!;
    showChatMenu(
      context: context,
      anchorRect: anchorRect,
      items: [
        ChatMenuItem(
          icon: (chat?.isMuted ?? false)
              ? Symbols.volume_off
              : Symbols.volume_up,
          label: (chat?.isMuted ?? false)
              ? l10n.notificationsFkmEnableLabel
              : l10n.chatScreenMenuMute,
          dividerAfter: true,
          onTap: _toggleChatMute,
        ),
        ChatMenuItem(
          icon: Symbols.search,
          label: l10n.chatInfoMembersSearchHint,
          onTap: _openSearch,
        ),
        if (!_commentsMode && (!_isChannel || _canPostToChannel))
          ChatMenuItem(
            icon: Symbols.schedule,
            label: l10n.chatScreenMenuScheduled,
            onTap: _openScheduledMessages,
          ),
        if (_canUseQuickReplies)
          ChatMenuItem(
            icon: Symbols.quickreply,
            label: l10n.quickRepliesTitle,
            onTap: () => unawaited(_openQuickReplies()),
          ),
        if (_canSendMoney)
          ChatMenuItem(
            icon: Symbols.currency_ruble,
            label: l10n.chatScreenMenuSendMoney,
            onTap: () => unawaited(_sendMoney()),
          ),
        ChatMenuItem(
          icon: Symbols.wallpaper,
          label: l10n.chatScreenMenuChangeWallpaper,
          onTap: _openWallpaperSheet,
        ),
        ChatMenuItem(
          icon: Symbols.mop,
          label: l10n.chatInfoMenuClearHistory,
          onTap: _clearHistory,
        ),
        ChatMenuItem(
          icon: _encryptionEnabled ? Symbols.lock : Symbols.lock_open,
          label: l10n.chatScreenMenuEncryption,
          onTap: _openEncryptionSettings,
        ),
        ChatMenuItem(
          icon: Symbols.delete,
          label: l10n.chatInfoMenuDeleteChat,
          onTap: _deleteChat,
        ),
      ],
    );
  }

  Future<void> _subscribeChannel() async {
    if (_subscribing) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _subscribing = true);
    try {
      var link = _channelLink;
      if (link == null || link.isEmpty) {
        final info = await chats.getChatInfo(api, _screen.chatId);
        link = info?['link'] as String?;
      }
      if (link == null || link.isEmpty) {
        throw PacketError(l10n.chatScreenChatLinkUnavailable);
      }
      final result = await chats.joinChannel(api, link, _myId);
      if (!mounted) return;
      setState(() {
        _previewChat = false;
        _subscribing = false;
        chat = result.chat;
      });
      ChatMembersStore.instance.setCount(
        _screen.chatId,
        result.subscribersCount,
      );
      _recomputeHeaderStatus();
      showCustomNotification(
        context,
        _screen.chatType == 'CHANNEL'
            ? l10n.chatInfoSubscribed
            : l10n.chatInfoJoinedGroup,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _subscribing = false);
      showCustomNotification(
        context,
        e is PacketError
            ? e.message
            : (_screen.chatType == 'CHANNEL'
                  ? l10n.chatScreenSubscribeFailed
                  : l10n.chatScreenJoinFailed),
      );
    }
  }

  Future<void> _toggleChatMute() async {
    final current = chat;
    if (current == null) return;
    final muted = current.isMuted;
    final target = muted ? ChatsModule.muteOff : ChatsModule.muteForever;
    final error = await chats.setChatMute(
      api,
      chatId: _screen.chatId,
      dontDisturbUntil: target,
    );
    if (!mounted) return;
    if (error != null) {
      showCustomNotification(context, error);
      return;
    }
    setState(() => chat = current.copyWith(dontDisturbUntil: target));
    showCustomNotification(
      context,
      muted
          ? AppLocalizations.of(context)!.chatInfoNotificationsOn
          : AppLocalizations.of(context)!.chatInfoNotificationsOff,
    );
  }

  bool _encryptionListening = false;

  Future<void> _loadEncryption() async {
    await ChatEncryptionStore.instance.load();
    await E2eeService.instance.ensureLoaded(_myId);
    if (!mounted) return;
    if (!_encryptionListening) {
      _encryptionListening = true;
      ChatEncryptionStore.instance.revision.addListener(_applyEncryption);
      E2eeService.instance.revision.addListener(_applyEncryption);
    }
    _applyEncryption();
  }

  bool get _e2eeActive =>
      _screen.chatType == 'DIALOG' &&
      E2eeService.instance.isActive(_myId, _screen.chatId);

  bool get _e2eeVerified =>
      _e2eeActive &&
      (E2eeService.instance.info(_myId, _screen.chatId)?.verified ?? false);

  void _applyEncryption() {
    if (!mounted) return;
    final e2ee = _e2eeActive;
    final enabled = OutgoingMessagePolicy.requiresEncryption(
      _myId,
      _screen.chatId,
    );
    if (enabled != _encryptionEnabled) {
      setState(() => _encryptionEnabled = enabled);
    }
    if (enabled && !e2ee && _myId != 0) {
      unawaited(ChatCryptoService.instance.warmKey(_myId, _screen.chatId));
    }
  }

  Future<void> _openEncryptionSettings() async {
    if (_myId == 0) return;
    await pushSwipeable(
      context,
      (context) => _screen.chatType == 'DIALOG'
          ? E2eeScreen(
              accountId: _myId,
              chatId: _screen.chatId,
              peerId: _resolveOtherId() ?? 0,
              peerName: _screen.name,
            )
          : ChatEncryptionScreen(accountId: _myId, chatId: _screen.chatId),
    );
    if (!mounted) return;
    _applyEncryption();
  }

  bool _wallpaperListening = false;

  Future<void> _loadWallpaper() async {
    await ChatWallpaperStore.instance.load();
    if (!mounted) return;
    if (!_wallpaperListening) {
      _wallpaperListening = true;
      ChatWallpaperStore.instance.revision.addListener(
        _applyEffectiveWallpaper,
      );
    }
    _applyEffectiveWallpaper();
  }

  ChatWallpaper? _knownWallpaper() {
    if (_commentsMode || !ChatWallpaperStore.instance.isLoaded) return null;
    final accountId = TokenStorage.knownActiveAccountId;
    if (accountId == null) return null;
    return _effectiveWallpaper(accountId);
  }

  ChatWallpaper? _effectiveWallpaper(int accountId) {
    final wallpaper = ChatWallpaperStore.instance.effective(
      accountId,
      _screen.chatId,
    );
    precacheWallpaperPattern(wallpaper);
    final path = wallpaper?.imagePath;
    if (path != null) WallpaperImages.holdRecent(path);
    return wallpaper;
  }

  void _applyEffectiveWallpaper() {
    if (!mounted) return;
    final wp = _effectiveWallpaper(_myId);
    if (!identical(wp, _wallpaper)) setState(() => _wallpaper = wp);
  }

  Future<void> _openWallpaperSheet() async {
    if (_myId == 0) return;
    final store = ChatWallpaperStore.instance;
    final pick = await showChatWallpaperSheet(
      context,
      current: store.get(_myId, _screen.chatId),
      inherited: store.effective(_myId, kGlobalWallpaperChatId),
      perChat: true,
    );
    if (pick == null || !mounted) return;
    switch (pick.type) {
      case WallpaperPickType.inherit:
        await store.clear(_myId, _screen.chatId);
        _applyEffectiveWallpaper();
        break;
      case WallpaperPickType.none:
        await store.setNone(_myId, _screen.chatId);
        _applyEffectiveWallpaper();
        break;
      case WallpaperPickType.theme:
        final theme = pick.theme;
        if (theme == null) break;
        await store.setTheme(_myId, _screen.chatId, theme.id);
        _applyEffectiveWallpaper();
        break;
      case WallpaperPickType.gallery:
        await _pickWallpaperFromGallery();
        break;
      case WallpaperPickType.gradient:
        final colors = pick.gradientColors;
        if (colors == null || colors.isEmpty) break;
        await store.setGradient(
          _myId,
          _screen.chatId,
          colors,
          animated: pick.gradientAnimated,
          rotation: pick.gradientRotation,
        );
        _applyEffectiveWallpaper();
        break;
    }
  }

  Future<void> _pickWallpaperFromGallery() async {
    final bytes = await pickWallpaperBytes(context);
    if (bytes == null || !mounted) return;
    final settings = await Navigator.of(context).push<WallpaperImageSettings>(
      MaterialPageRoute(
        builder: (_) => ChatWallpaperPreviewScreen(imageBytes: bytes),
      ),
    );
    if (settings == null || !mounted) return;
    final wp = await ChatWallpaperStore.instance.setImage(
      _myId,
      _screen.chatId,
      bytes,
      settings: settings,
    );
    if (!mounted) return;
    if (wp == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenWallpaperSaveFailed,
      );
      return;
    }
    _applyEffectiveWallpaper();
  }

  bool get _canActForAll {
    final type = chat?.type ?? _screen.chatType;
    if (type == 'DIALOG') return _screen.chatId != 0;
    return (type == 'CHAT' || type == 'CHANNEL') && _canDeleteOthers;
  }

  Future<void> _clearHistory() async {
    final current = chat;
    final canClearForAll = _canActForAll;
    final l10n = AppLocalizations.of(context)!;
    final choice = await showBlurredConfirm(
      context,
      title: l10n.chatInfoClearHistoryTitle,
      message: l10n.chatInfoClearHistoryMessage,
      confirmLabel: l10n.chatInfoClearHistoryConfirm,
      cancelLabel: l10n.chatInfoActionCancel,
      destructive: true,
      checkboxLabel: canClearForAll ? l10n.chatInfoClearHistoryForAll : null,
    );
    if (!mounted || !choice.confirmed) return;
    final err = await chats.clearHistory(
      api,
      chatId: _screen.chatId,
      lastEventTime: current?.lastEventTime ?? 0,
      forAll: canClearForAll && choice.checked,
    );
    if (!mounted) return;
    if (err != null) {
      showCustomNotification(context, err);
      return;
    }
    setState(() {
      _messages = [];
      _deferredIds.clear();
      _hasMoreHistory = false;
      _combinedItemsCache = null;
    });
    _messagesRev.value++;
  }

  Future<void> _deleteChat() async {
    final canDeleteForAll = _canActForAll;
    final l10n = AppLocalizations.of(context)!;
    final choice = await showBlurredConfirm(
      context,
      title: l10n.chatInfoDeleteChatTitle,
      message: l10n.chatInfoDeleteChatMessage,
      confirmLabel: l10n.chatInfoDeleteChatConfirm,
      cancelLabel: l10n.chatInfoActionCancel,
      destructive: true,
      checkboxLabel: canDeleteForAll ? l10n.chatInfoClearHistoryForAll : null,
    );
    if (!mounted || !choice.confirmed) return;
    final lastEventTime = chat?.lastEventTime ?? 0;
    final forAll = canDeleteForAll && choice.checked;
    removeChatsWithUndo(
      context,
      message: AppLocalizations.of(context)!.undoChatsDeleted(1),
      chatIds: [_screen.chatId],
      remove: (chatId) => chats.deleteChat(
        api,
        chatId: chatId,
        lastEventTime: lastEventTime,
        forAll: forAll,
      ),
    );
    _leaveChat();
  }

  Future<void> _startCall() async {
    if (_screen.chatType != 'DIALOG') {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenCallsDialogsOnly,
      );
      return;
    }
    final shown = await startDirectCall(
      context,
      peerId: _screen.chatId ^ _myId,
      name: _screen.name,
      avatarUrl: _screen.imageUrl.isNotEmpty ? _screen.imageUrl : null,
    );
    if (shown) _onCallScreenClosed();
  }

  void _onCallScreenClosed() {
    if (!mounted) return;
    if (CallController.instance.activeSession != null) return;
    unawaited(_refreshAfterCall());
  }

  Future<void> _refreshAfterCall() async {
    await Future.delayed(const Duration(milliseconds: 700));
    if (!mounted || _myId == 0) return;
    try {
      await messagesModule.fetchHistory(_myId, _screen.chatId);
      final rows = await AppDatabase.loadMessages(
        _myId,
        _screen.chatId,
        limit: 100,
        onlyVisible: !KometSettings.viewDeleted.value,
      );
      final decoded = await CachedMessage.fromDbRowsAsync(rows);
      if (mounted) _applyMergedMessages(decoded);
    } catch (e) {
      logger.w('Обновление после звонка не удалось: $e');
    }
  }

  void _recomputeHeaderStatus() {
    if (_commentsMode) {
      _headerStatusNotifier.value = '';
      return;
    }
    _headerStatusNotifier.value = _headerStatus();
  }

  int get _memberCount =>
      ChatMembersStore.instance.count(_screen.chatId) ??
      chat?.participants.length ??
      0;

  bool get _isGroupChat =>
      _screen.chatType == 'CHAT' || _screen.chatType == 'CHANNEL';

  String _headerStatus() {
    final l10n = AppLocalizations.of(context)!;
    final conn = connectionStatusLabel(l10n, api.state);
    if (conn != null) return conn;
    final activity = ChatActivityStore.instance.snapshot(_screen.chatId);
    if (activity != null) {
      return chatActivityLabel(l10n, activity, withNames: _isGroupChat);
    }
    if (_screen.chatType == 'CHAT') {
      return l10n.chatScreenMembersCount(_memberCount);
    }
    if (_screen.chatType == 'CHANNEL') {
      return l10n.chatScreenSubscribersCount(_memberCount);
    }
    if (_otherStatus == 1) return l10n.contactProfileOnline;
    if (_otherStatus == 2 || _otherStatus == 3) {
      return l10n.contactProfileRecentlyActive;
    }
    final s = _otherSeenTime;
    if (s != null && s > 0) return formatLastSeen(l10n, s);
    return '';
  }

  void _onTyping(Packet packet) {
    final payload = packet.payload;
    if (payload is! Map) return;
    if (payload['chatId'] != _screen.chatId) return;
    final userId = payload['userId'];
    if (userId is! int || userId == _myId) return;
    ChatActivityStore.instance.mark(
      _screen.chatId,
      userId,
      chatActivityFromType(payload['type']),
    );
    unawaited(_ensureTypingName(userId));
  }

  Future<void> _ensureTypingName(int userId) async {
    if (!_isGroupChat) return;
    if (ContactCache.get(userId) != null) return;
    final resolved = await messagesModule.ensureContactNames({userId});
    if (resolved && mounted) _recomputeHeaderStatus();
  }

  void _clearTyping(int userId) {
    ChatActivityStore.instance.clearUser(_screen.chatId, userId);
  }

  void _onMessageRead(Packet packet) {
    final payload = packet.payload;
    if (payload is! Map) return;
    if (payload['chatId'] != _screen.chatId) return;
    final userId = payload['userId'];
    if (userId is! int || userId == _myId) return;
    final mark = payload['mark'];
    if (mark is! int) return;
    if (payload['setAsUnread'] == true) return;
    final c = chat;
    if (c == null) return;
    if (c.participants[userId] == mark) return;
    c.participants[userId] = mark;
    _syncOtherReadTime();
  }

  static bool _sameElements(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b,
  ) {
    if (a.length != b.length) return false;
    String canon(List<Map<String, dynamic>> els) {
      final copy = [...els]
        ..sort((x, y) {
          final t = (x['type'] as String).compareTo(y['type'] as String);
          return t != 0 ? t : (x['from'] as int).compareTo(y['from'] as int);
        });
      return copy
          .map(
            (e) =>
                '${e['type']}:${e['from']}:${e['length']}:'
                '${(e['attributes'] as Map?)?['url'] ?? ''}',
          )
          .join(',');
    }

    return canon(a) == canon(b);
  }

  int? _resolveOtherId() {
    if (_screen.chatType != 'DIALOG' || _myId == 0) return null;
    if (_screen.chatId == 0) return null;
    final id = _screen.chatId ^ _myId;
    return id > 0 ? id : null;
  }

  int _complaintTypeId(String type) {
    switch (type) {
      case 'CHANNEL':
        return 5;
      case 'CHAT':
        return 4;
      default:
        return 3;
    }
  }

  Future<List<({int id, String title})>> _loadReportReasons(int typeId) async {
    final reasons = await ComplaintsModule.reasonsFor(api, typeId);
    return reasons.map((r) => (id: r.reasonId, title: r.reasonTitle)).toList();
  }

  Future<bool> _reportMessage(
    CachedMessage message,
    int typeId,
    int reasonId,
  ) async {
    final messageIdNum = int.tryParse(message.id);
    if (messageIdNum == null) {
      if (mounted) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.chatInfoComplaintFailed,
        );
      }
      return false;
    }
    final ok = await ComplaintsModule.sendComplaint(
      api,
      reasonId: reasonId,
      typeId: typeId,
      ids: [messageIdNum],
      parentId: _screen.chatId,
    );
    if (!mounted) return ok;
    showCustomNotification(
      context,
      ok
          ? AppLocalizations.of(context)!.chatInfoComplaintSent
          : AppLocalizations.of(context)!.chatInfoComplaintFailed,
    );
    return ok;
  }

  MessagePartLimit _partLimit() {
    if (!_encryptionEnabled || _myId == 0) {
      return MessagePartLimit(maxLength: ServerLimits.of(_myId).maxTextLength);
    }
    return MessagePartLimit(
      maxBytes: _e2eeActive
          ? E2eeService.maxPlaintextBytes
          : kMaxEncryptedPlaintextBytes,
    );
  }

  Future<String?> _encryptOutgoing(String text, {bool notify = true}) async {
    if (!_encryptionEnabled || _myId == 0) return text;
    if (_e2eeActive) {
      final l10n = AppLocalizations.of(context)!;
      if (!E2eeService.instance.fitsTransport(utf8.encode(text).length)) {
        if (mounted && notify) showCustomNotification(context, l10n.e2eeTooLong);
        return null;
      }
      final String? wire;
      try {
        wire = await E2eeService.instance.encryptText(
          _myId,
          _screen.chatId,
          text,
        );
      } on E2eeAwaitingPeer {
        if (mounted && notify) {
          showCustomNotification(context, l10n.e2eeAwaitingPeer);
        }
        return null;
      }
      if (wire == null && mounted && notify) {
        showCustomNotification(context, l10n.e2eeEncryptFailed);
      }
      return wire;
    }
    final result = await ChatCryptoService.instance.encrypt(
      _myId,
      _screen.chatId,
      text,
    );
    if (result.isOk) {
      if (result.text!.length > kMaxEncryptedMessageLength) {
        if (mounted && notify) {
          showCustomNotification(
            context,
            AppLocalizations.of(context)!.chatScreenMessageTooLong,
          );
        }
        return null;
      }
      return result.text;
    }
    if (mounted && notify) {
      showCustomNotification(
        context,
        result.failure == CryptoFailure.noKey
            ? AppLocalizations.of(context)!.chatScreenEncryptionKeyMissing
            : AppLocalizations.of(context)!.e2eeEncryptFailed,
      );
    }
    return null;
  }

  Future<void> _sendMessage() async {
    final selectedCommand = _selectedCommand;
    if (selectedCommand != null) {
      await _executeSelectedCommand(selectedCommand);
      return;
    }
    await _textSend.sendMessage();
  }

  PluginCommandContext _commandContext(
    SlashCommand command,
    String args, {
    Map<String, dynamic>? arguments,
  }) {
    final accountId = _myId;
    final sessionEpoch = api.sessionEpoch;
    return PluginCommandContext(
    accountId: accountId,
    args: args,
    arguments: arguments ?? parseCommandArguments(args, command.arguments),
    replyMessage: _pluginReplyMessage(),
    onlineCheck: () => api.state == SessionState.online,
    activeCheck: () =>
        mounted && _myId == accountId && api.sessionEpoch == sessionEpoch,
    sendTextCallback: _textSend.postCommandMessage,
    editTextCallback: _textSend.updateCommandMessage,
    sendPhotoCallback: _sendPluginPhoto,
    sendFileCallback: _sendPluginFile,
    notifyCallback: (message) async {
      if (mounted) showCustomNotification(context, message);
    },
    getPeerCallback: _pluginPeer,
  );
  }

  Map<String, dynamic>? _pluginReplyMessage() {
    final message = _replyTo.value;
    if (message == null) return null;
    return {
      'id': message.id,
      'senderId': message.senderId,
      'text': message.text,
      'time': message.time,
      'attachments': [
        for (final attachment in message.attachments ?? const [])
          {'type': attachment.type.name},
      ],
    };
  }

  Future<void> _sendPluginPhoto(
    Uint8List bytes,
    String filename,
    String caption,
  ) async {
    final file = await _pluginTempFile(bytes, filename);
    try {
      final photos = [PickedPhoto(item: GalleryItem.fromFile(file))];
      _refusePluginUpload(await _mediaSend.photoViolation(photos));
      await _mediaSend.sendPhotos(photos, caption, waitForUpload: true);
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> _sendPluginFile(Uint8List bytes, String filename) async {
    if (_encryptionEnabled) {
      throw StateError(
        AppLocalizations.of(context)!.chatScreenPluginFilesEncryptUnsupported,
      );
    }
    _refusePluginUpload(await _mediaSend.fileViolation(filename, bytes.length));
    final file = await _pluginTempFile(bytes, filename);
    try {
      await _mediaSend.uploadAsFile(
        source: file,
        filename: filename,
        size: bytes.length,
      );
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  void _refusePluginUpload(UploadViolation? violation) {
    if (violation == null || !mounted) return;
    throw StateError(violation.message(AppLocalizations.of(context)!));
  }

  Future<File> _pluginTempFile(Uint8List bytes, String filename) async {
    final directory = await getTemporaryDirectory();
    final extension = p.extension(filename);
    final file = File(
      p.join(
        directory.path,
        'komet_plugin_${DateTime.now().microsecondsSinceEpoch}$extension',
      ),
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<void> _executeCommand(SlashCommand command, String args) async {
    try {
      final commandContext = _commandContext(command, args);
      final missing = command.missingArgument(commandContext.arguments);
      if (missing != null) {
        showCustomNotification(
          context,
          AppLocalizations.of(
            context,
          )!.chatScreenCommandMissingArgument(missing.name, command.usage),
        );
        return;
      }
      await command.execute(commandContext);
      if (!mounted) return;
      _replyTo.value = null;
      _textSend.replySourceChatId = null;
    } catch (error) {
      if (!mounted) return;
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenPluginError('$error'),
      );
    }
  }

  Future<void> _executeSelectedCommand(SlashCommand command) async {
    if (_commandExecuting) return;
    final arguments = _selectedCommandArguments();
    final missing = command.missingArgument(arguments);
    if (missing != null) {
      final field = _commandArgumentFocusNodes[missing.name];
      showHintBubble(
        field?.context ?? context,
        AppLocalizations.of(context)!.chatScreenCommandFillField(missing.name),
      );
      field?.requestFocus();
      return;
    }
    final args = serializeCommandArguments(command.arguments, arguments);
    setState(() => _commandExecuting = true);
    try {
      await command.execute(
        _commandContext(command, args, arguments: arguments),
      );
      if (!mounted) return;
      _replyTo.value = null;
      _textSend.replySourceChatId = null;
      _closeSelectedCommand();
    } catch (error) {
      if (!mounted) return;
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenPluginError('$error'),
      );
    } finally {
      if (mounted) setState(() => _commandExecuting = false);
    }
  }

  Future<Map<String, dynamic>?> _pluginPeer() async {
    final id = _resolveOtherId();
    if (id == null) return null;
    final contact = await ContactInfoFetch.get(id, forceRefresh: true);
    if (contact == null) return null;
    return {
      'id': contact.id ?? id,
      'displayName': contact.displayName,
      'country': contact.raw['country']?.toString(),
      'registrationTime': contact.raw['registrationTime'],
      'updateTime': contact.raw['updateTime'],
      'options': contact.options,
    };
  }

  SendTargetKind get _sendTargetKind {
    final chatType = chat?.type ?? _screen.chatType;
    final peerId = chatType == 'DIALOG' && _screen.chatId != 0 && _myId != 0
        ? _screen.chatId ^ _myId
        : null;
    return sendTargetKindOf(
      chatType: chatType,
      chatId: _screen.chatId,
      myId: _myId,
      peerId: peerId,
    );
  }

  void _openSendOptions(Rect anchorRect) {
    showSendOptionsMenu(
      context: context,
      anchorRect: anchorRect,
      target: _sendTargetKind,
      onSchedule: () => unawaited(_scheduleMessage()),
      onSendSilent: () => unawaited(_textSend.sendMessage(notify: false)),
    );
  }

  void _openRecordingSendOptions(Rect anchorRect, DraftRecorder recorder) {
    final l10n = AppLocalizations.of(context)!;
    showSendOptionsMenu(
      context: context,
      anchorRect: anchorRect,
      target: _sendTargetKind,
      onSchedule: () => unawaited(_scheduleRecording(recorder)),
      onSendSilent: () =>
          unawaited(recorder.stop(cancel: false, notify: false)),
      extraItems: [
        ChatMenuItem(
          icon: Symbols.tune,
          label: l10n.recordingDurationTitle,
          onTap: () => unawaited(sendRecordingWithOptions(context, recorder)),
        ),
      ],
    );
  }

  Future<void> _scheduleRecording(DraftRecorder recorder) async {
    if (!recorder.isRecording.value) return;
    if (recorder.canPause && !recorder.paused.value) await recorder.pause();
    if (!mounted || !recorder.isRecording.value) return;
    final picked = await showScheduleOptionsPicker(
      context,
      target: _sendTargetKind,
    );
    if (picked == null || !mounted || !recorder.isRecording.value) return;
    await recorder.stop(
      cancel: false,
      notify: picked.notify,
      scheduledTime: picked.time.millisecondsSinceEpoch,
    );
  }

  Future<void> _scheduleSticker(StickerItem sticker) async {
    final picked = await showScheduleOptionsPicker(
      context,
      target: _sendTargetKind,
    );
    if (picked == null || !mounted) return;
    await _mediaSend.sendSticker(
      sticker,
      notify: picked.notify,
      scheduledTime: picked.time.millisecondsSinceEpoch,
    );
  }

  Future<void> _scheduleMessage() async {
    final accountId = _myId;
    final chatId = _screen.chatId;
    final forward = _pendingForward.value;
    final parts = _textSend.composerParts();
    if ((parts.isEmpty && forward == null) || accountId == 0) return;

    final picked = await showScheduleOptionsPicker(
      context,
      target: _sendTargetKind,
    );
    if (picked == null || !mounted) return;
    if (!await _confirmSend(parts: parts.length) || !mounted) return;

    final when = picked.time;
    final notify = picked.notify;
    final epoch = messagesModule.sessionEpoch;
    final wires = <String>[];
    for (final part in parts) {
      final wire = await _encryptOutgoing(part.text);
      if (wire == null || !mounted) return;
      wires.add(wire);
    }

    var scheduledEnd = 0;
    var step = 0;
    final reply = forward == null
        ? OutgoingReply.of(
            _replyTo.value,
            sourceChatId: _textSend.replySourceChatId,
          )
        : null;
    try {
      if (forward != null) {
        if (_encryptionEnabled) {
          _textSend.cancelForward();
          showCustomNotification(
            context,
            AppLocalizations.of(context)!.e2eeForwardBlocked,
          );
          return;
        }
        ForwardRequest? remainingForward = forward;
        while (remainingForward != null &&
            remainingForward.messages.isNotEmpty) {
          if (!identical(_pendingForward.value, remainingForward)) return;
          final source = remainingForward.messages.first;
          final fireAt = when
              .add(_scheduledPartGap * step)
              .millisecondsSinceEpoch;
          if (remainingForward.hideSender) {
            await ForwardSender.sendCopy(
              accountId,
              chatId,
              source,
              expectedSessionEpoch: epoch,
              notify: notify,
              scheduledTime: fireAt,
            );
          } else {
            await ForwardSender.sendForward(
              accountId,
              chatId,
              remainingForward,
              source,
              expectedSessionEpoch: epoch,
              notify: notify,
              scheduledTime: fireAt,
            );
          }
          step++;
          if (mounted) _markHasScheduled();
          if (!identical(_pendingForward.value, remainingForward)) return;
          final rest = remainingForward.messages
              .skip(1)
              .toList(growable: false);
          if (rest.isEmpty) {
            _textSend.cancelForward();
            remainingForward = null;
          } else {
            remainingForward = remainingForward.withMessages(rest);
            _pendingForward.value = remainingForward;
          }
        }
      }
      for (final (index, part) in parts.indexed) {
        final encrypted = wires[index] != part.text;
        await messagesModule.sendMessage(
          accountId,
          chatId,
          wires[index],
          notify: notify,
          elements: encrypted ? const [] : part.elements,
          encryptedPayload: encrypted,
          replyToMessageId: index == 0 ? reply?.messageId : null,
          replySourceChatId: index == 0 ? reply?.sourceChatId : null,
          scheduledTime: when
              .add(_scheduledPartGap * step)
              .millisecondsSinceEpoch,
          beforeSend: () {
            if (messagesModule.sessionEpoch != epoch) {
              throw StateError('Session changed before send');
            }
          },
        );
        if (index == 0 && reply != null) {
          _textSend.cancelReply();
        }
        step++;
        scheduledEnd = part.end;
        if (mounted) _markHasScheduled();
      }
      if (!mounted) {
        await DraftStore.instance.clear(accountId, chatId);
        return;
      }
      _hasText.value = false;
      _messageController.clear();
      Haptics.send();
      final l10n = AppLocalizations.of(context)!;
      showCustomNotification(
        context,
        l10n.chatScreenScheduledFor(formatDateTimeWords(l10n, when)),
      );
    } catch (_) {
      if (!mounted) return;
      _messageController.removeLeading(scheduledEnd);
      Haptics.error();
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenScheduleFailed,
      );
    }
  }

  void _openScheduledMessages() {
    final chatType = chat?.type ?? _screen.chatType;
    final peerId = chatType == 'DIALOG' && _screen.chatId != 0 && _myId != 0
        ? _screen.chatId ^ _myId
        : null;
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => ScheduledMessagesScreen(
              chatId: _screen.chatId,
              accountId: _myId,
              chatName: _chatName,
              chatType: chatType,
              peerId: peerId,
              canCompose: !_isChannel || _canPostToChannel,
              encryptionEnabled: _encryptionEnabled,
              encryptOutgoing: _encryptOutgoing,
              partLimit: _partLimit,
              wallpaper: _wallpaper,
            ),
          ),
        )
        .then((_) {
          if (mounted) _refreshScheduledCount();
        });
  }

  Future<void> _loadGroupSenderNames() async {
    if (_screen.chatType != 'CHAT' && _screen.chatType != 'CHANNEL') return;

    final unknownIds = <int>{};
    for (final msg in _messages) {
      if (msg.isControl) continue;
      final id = msg.senderId;
      if (id == 0 || id == _myId) continue;
      if (ContactCache.get(id) == null) unknownIds.add(id);
    }
    if (unknownIds.isEmpty) return;

    final resolved = await messagesModule.ensureContactNames(unknownIds);
    if (resolved && mounted) _bumpMessages();
  }

  Future<void> _loadForwardedSenderNames() async {
    final forwardIds = <int>{};
    for (final msg in _messages) {
      if (msg.attachments != null) {
        for (final a in msg.attachments!) {
          if (a is ForwardedMessageAttachment) {
            if (a.originalSenderId != 0 &&
                a.originalSenderName == null &&
                ContactCache.get(a.originalSenderId) == null) {
              forwardIds.add(a.originalSenderId);
            }
          }
        }
      }
    }
    if (forwardIds.isEmpty) return;

    final resolved = <int, ({String name, String? avatar})>{};
    for (final id in forwardIds) {
      final name = await messagesModule.searchContactById(id);
      if (name != null) {
        resolved[id] = (name: name, avatar: ContactCache.getAvatar(id));
      }
    }
    if (resolved.isEmpty || !mounted) return;

    var anyChanged = false;
    for (var i = 0; i < _messages.length; i++) {
      final msg = _messages[i];
      final attaches = msg.attachments;
      if (attaches == null) continue;

      var msgChanged = false;
      final newAttaches = attaches.map((a) {
        if (a is ForwardedMessageAttachment &&
            a.originalSenderName == null &&
            resolved.containsKey(a.originalSenderId)) {
          final r = resolved[a.originalSenderId]!;
          msgChanged = true;
          return ForwardedMessageAttachment(
            originalSenderId: a.originalSenderId,
            originalSenderName: r.name,
            originalSenderAvatar: r.avatar,
            originalType: a.originalType,
            originalMessageId: a.originalMessageId,
            originalTime: a.originalTime,
            originalText: a.originalText,
            originalChatId: a.originalChatId,
            originalChatAccess: a.originalChatAccess,
            originalFormatRanges: a.originalFormatRanges,
            originalAttachments: a.originalAttachments,
            originalContact: a.originalContact,
          );
        }
        return a;
      }).toList();

      if (!msgChanged) continue;
      anyChanged = true;
      _chatController.setMessageAt(i, msg.copyWith(attachments: newAttaches));
    }

    if (anyChanged) {
      _bumpMessages();
    }
  }


  Future<void> _pickReplyChat() async {
    final reply = _replyTo.value;
    if (reply == null) return;
    if (reply.id.startsWith('temp_')) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenMessageNotSentYet,
      );
      return;
    }

    final sourceChatId = _textSend.replySourceChatId ?? _screen.chatId;
    final target = await openForwardScreen(context: context);
    if (target == null || !mounted) return;

    if (target.chatId == _screen.chatId) {
      _textSend.replySourceChatId = sourceChatId == _screen.chatId ? null : sourceChatId;
      _messageFocusNode.requestFocus();
      return;
    }

    await chats.ensureChatCached(api, _myId, target.chatId);
    if (!mounted) return;
    pushSwipeable(
      context,
      (_) => ChatScreen(
        chatId: target.chatId,
        name: target.name,
        imageUrl: target.imageUrl,
        chatType: target.chatType,
        replyRequest: ReplyRequest(sourceChatId: sourceChatId, message: reply),
      ),
    );
  }

  void _openSenderProfile(int senderId) {
    if (senderId == 0 || senderId == _myId) return;
    unawaited(
      openContactDialogProfile(
        context,
        contactId: senderId,
        name: ContactCache.get(senderId),
        avatarUrl: ContactCache.getAvatar(senderId),
      ),
    );
  }

  void _openForwardedSource(ForwardedMessageAttachment forwarded) {
    if (forwarded.isChannel) {
      unawaited(_openForwardedChannel(forwarded));
      return;
    }
    final senderId = forwarded.originalSenderId;
    if (senderId == 0 || senderId == _myId) return;
    unawaited(
      openContactDialogProfile(
        context,
        contactId: senderId,
        name: forwarded.originalSenderName ?? ContactCache.get(senderId),
        avatarUrl:
            forwarded.originalSenderAvatar ?? ContactCache.getAvatar(senderId),
      ),
    );
  }

  Future<void> _openForwardedChannel(
    ForwardedMessageAttachment forwarded,
  ) async {
    final sourceChatId = forwarded.originalChatId;
    if (sourceChatId == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatScreenChannelUnavailable,
      );
      return;
    }
    final sourceMessageId = forwarded.originalMessageId;
    if (sourceChatId == _screen.chatId) {
      if (sourceMessageId == null) return;
      await _scrollNav.goTo(
        sourceMessageId,
        time: forwarded.originalTime ?? 0,
      );
      return;
    }

    if (!await chats.canOpenForwardSource(api, _myId, forwarded)) {
      if (!mounted) return;
      await showNoChatAccessCard(context);
      return;
    }
    if (!mounted) return;

    await chats.ensureChatCached(api, _myId, sourceChatId);
    if (!mounted) return;
    final cached = await chats.getChat(_myId, sourceChatId);
    if (!mounted) return;
    final channel = cached.isEmpty ? null : cached.first;
    final fallbackName = AppLocalizations.of(
      context,
    )!.chatScreenChannelFallback;
    pushSwipeable(
      context,
      (_) => ChatScreen(
        chatId: sourceChatId,
        name: channel?.title ?? forwarded.originalSenderName ?? fallbackName,
        imageUrl: channel?.iconUrl ?? forwarded.originalSenderAvatar ?? '',
        chatType: channel?.type ?? 'CHANNEL',
        initialMessageId: sourceMessageId,
        initialMessageTime: forwarded.originalTime,
      ),
    );
  }

  void _openStickerPack(StickerAttachment sticker) {
    final stickerId = int.tryParse(sticker.stickerId ?? '');
    if (stickerId == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.stickerPackSheetUnavailable,
      );
      return;
    }
    showStickerPackSheet(
      context,
      stickerId: stickerId,
      knownSetId: int.tryParse(sticker.stickerPackId ?? ''),
    );
  }

  final Map<String, GlobalKey> _messageKeys = {};

  GlobalKey _keyForMessage(String messageId) =>
      _messageKeys.putIfAbsent(messageId, () => GlobalKey());

  String? _messageIdOfItem(Object item) =>
      item is _MessageItem ? item.message.id : null;

  void _openSearch() {
    if (_search.searchMode.value || _selectionMode) return;
    // #***! запрос уходит на сервер, а сервер видит только шифртекст
    if (_encryptionEnabled) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.e2eeSearchBlocked,
      );
      return;
    }
    _search.searchMode.value = true;
    _searchAnim.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _search.searchMode.value) _searchFocusNode.requestFocus();
    });
  }

  void _closeSearch() {
    if (!_search.searchMode.value) return;
    _searchFocusNode.unfocus();
    _searchAnim.reverse();
    _search.reset();
  }

  Future<void> _openSearchResult(MessageSearchResult result) async {
    _closeSearch();
    await _scrollNav.goTo(result.id, time: result.time);
  }


  String _searchSenderName(int senderId) {
    final l10n = AppLocalizations.of(context)!;
    if (senderId == _myId) return l10n.playbackPillYou;
    final cached = ContactCache.get(senderId);
    if (cached != null && cached.isNotEmpty) return cached;
    if (_screen.chatType == 'DIALOG') return _screen.name;
    return l10n.msgActionsReadByUnknownUser;
  }

  String? _searchSenderAvatar(int senderId) {
    final cached = ContactCache.getAvatar(senderId);
    if (cached != null && cached.isNotEmpty) return cached;
    if (senderId != _myId &&
        _screen.chatType == 'DIALOG' &&
        _screen.imageUrl.isNotEmpty) {
      return _screen.imageUrl;
    }
    return null;
  }

  int _firstUnreadIndex() {
    final anchor = _unreadAnchorTime;
    if (anchor == null) return -1;
    return _messages.indexWhere((m) => m.time > anchor);
  }

  List<Object> _buildCombinedItems() {
    final visible = _visibleMessageCount;
    final key = Object.hash(
      _messagesRev.value,
      _messages.length,
      visible,
      _unreadAnchorTime,
    );
    final cached = _combinedItemsCache;
    if (cached != null && _combinedItemsKey == key) return cached;

    final unreadIndex = _firstUnreadIndex();

    final List<Object> items = [];
    final Set<int> usedDates = {};
    DateTime? prevDate;

    for (int i = 0; i < visible; i++) {
      final msg = _messages[i];
      final msgDate = DateTime.fromMillisecondsSinceEpoch(msg.time);
      final needSeparator =
          prevDate == null ||
          msgDate.day != prevDate.day ||
          msgDate.month != prevDate.month ||
          msgDate.year != prevDate.year;
      prevDate = msgDate;

      if (needSeparator) {
        final day = DateTime(msgDate.year, msgDate.month, msgDate.day);
        final dayMillis = day.millisecondsSinceEpoch;
        _separatorKeys.putIfAbsent(dayMillis, () => GlobalKey());
        usedDates.add(dayMillis);
        items.add(_DateSeparatorItem(day, _separatorKeys[dayMillis]!));
      }

      if (i == unreadIndex) {
        items.add(const _UnreadSeparatorItem());
      }

      items.add(_MessageItem(msg, i));
    }

    _separatorKeys.removeWhere((k, _) => !usedDates.contains(k));
    _combinedItemsCache = items;
    _combinedItemsKey = key;
    return items;
  }

  void _onScrollForDate() {
    if (!_scrollController.hasClients) return;

    _floatingDateTimer?.cancel();
    _floatingDateTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) _floatingDateAnimController.reverse();
    });

    if (_floatingDateScheduled) return;
    _floatingDateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _floatingDateScheduled = false;
      _updateFloatingDate();
    });
  }

  void _updateFloatingDate() {
    if (!mounted || _separatorKeys.isEmpty) return;
    DateTime? result;

    final listRenderBox = _listKey.currentContext?.findRenderObject();
    if (listRenderBox is! RenderBox) return;

    _separatorKeys.forEach((dayMillis, gkey) {
      final ctx = gkey.currentContext;
      if (ctx == null) return;
      final box = ctx.findRenderObject();
      if (box is! RenderBox) return;
      final pos = box.localToGlobal(Offset.zero, ancestor: listRenderBox);
      if (pos.dy + box.size.height < 4) {
        final date = DateTime.fromMillisecondsSinceEpoch(dayMillis);
        if (result == null || date.isAfter(result!)) {
          result = date;
        }
      }
    });

    if (result == null) return;

    final bool dateChanged = result != _floatingDate.value;
    _floatingDate.value = result;

    if (dateChanged) {
      _floatingDateAnimController.forward(from: 0);
    } else {
      _floatingDateAnimController.forward();
    }
  }

  @override
  Widget build(BuildContext context) {
    return RouteProbe(
      onRoute: (route) => _route = route,
      child: KeyboardCoverHole(
        height: _coversKeyboard ? _keyboardReserve : 0,
        child: _buildScreen(context),
      ),
    );
  }

  Widget _buildScreen(BuildContext context) {
    final theme = _prank.active
        ? _prank.pinkTheme(Theme.of(context))
        : Theme.of(context);
    final cs = theme.colorScheme;
    final underlap = _effectiveChrome != ChatChromeStyle.color;

    // TODO: Локализация
    // TODO: Cклонения
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final keyboard = _keyboardReserve > 0
        ? math.max(viewInsets.bottom, _keyboardReserve)
        : viewInsets.bottom;
    final heldKeyboard = keyboard > viewInsets.bottom;
    return ListenableBuilder(
      listenable: Listenable.merge([
        _selectedIds,
        _search.searchMode,
        _textSelection,
        _stickers.showPanel,
      ]),
      builder: (context, child) => PopScope(
        canPop:
            _selectedIds.value.isEmpty &&
            !_search.searchMode.value &&
            _textSelection.value == null &&
            !_stickerPanelHoldsBack,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            _captureScrollPoint();
            return;
          }
          if (_stickerPanelHoldsBack) {
            if (_stickers.searching.value) {
              _stickers.searching.value = false;
            } else {
              _stickers.hide();
            }
          } else if (_search.searchMode.value) {
            _closeSearch();
          } else if (_textSelection.value != null) {
            _exitTextSelection();
          } else {
            _clearSelection();
          }
        },
        child: child!,
      ),
      child: AnimatedBuilder(
        animation: _stickers.layout,
        builder: (context, child) {
          final media = context.getInheritedWidgetOfExactType<MediaQuery>()!;
          final data = media.data;
          return MediaQuery(
            data: data.copyWith(
              viewInsets: viewInsets.copyWith(
                bottom: math.max(0, keyboard - _stickers.visibleHeight),
              ),
              padding: heldKeyboard
                  ? data.padding.copyWith(
                      bottom: math.max(0, viewPadding.bottom - keyboard),
                    )
                  : data.padding,
            ),
            child: child!,
          );
        },
        child: Theme(
          data: theme,
          child: RepaintBoundary(
            key: _prank.captureKey,
            child: ValueListenableBuilder<bool>(
              valueListenable: AppSwipeBackDesktop.current,
              builder: (context, desktopSwipe, child) => SwipeToPop(
                enabled: _screen.embedded && desktopSwipe,
                allowMouse: desktopSwipe,
                onPop: _screen.onClose,
                child: child!,
              ),
              child: AnimatedBuilder(
                animation: _searchAnim,
                child: HeroMode(
                  enabled: false,
                  child: LottieHoldScope(
                    isHeld: _animojiHold,
                    child: MessageFlightLayer(
                      flight: _flight,
                      child: ChatBodyLayout(
                        underlap: underlap,
                        cs: cs,
                        chat: chat,
                        effectiveChrome: _effectiveChrome,
                        liquidChrome: _liquidChrome,
                        pillBackdrop: _pillBackdrop,
                        pinnedBar: _pinnedBar,
                        pinnedActions: _pinnedBarActions,
                        onJoinCall: _commentsMode ? null : _joinChatCall,
                        composerFrosted: _composerFrosted,
                        composerHeight: _composerHeight,
                        onComposerMeasured: _composerHeight.measured,
                        pinnedBannerHeight: _pinnedBannerHeight,
                        composerAreaBuilder: (context) => _screen.preview
                            ? const SizedBox.shrink()
                            : _composerAreaWidget(),
                        messagesArea: _buildMessagesArea(),
                        mentionPanel: _mentionPanel,
                        commandPanel: _commandPanel,
                        note: _note,
                        searchAnim: _searchAnim,
                        search: _search,
                        onOpenSearchResult: _openSearchResult,
                        searchSenderName: _searchSenderName,
                        searchSenderAvatar: _searchSenderAvatar,
                        chromeVignette: _chromeVignette,
                        composerPaintsSurface: _composerPaintsSurface,
                        pinnedBannerTop: _pinnedBannerTop(),
                        defaultEdgeVignetteHeight: _defaultEdgeVignetteHeight(),
                        wallpaper: _wallpaper,
                      ),
                    ),
                  ),
                ),
                builder: (context, body) => ChatDropZone(
                  enabled: !_screen.preview && _canReply && _myId != 0,
                  onDrop: (paths) => unawaited(_dropFiles(paths)),
                  child: Scaffold(
                    backgroundColor: cs.surface,
                    extendBodyBehindAppBar: underlap,
                    appBar: _previewSafeBar(
                      ChatAppBar(
                        cs: cs,
                        searchAnim: _searchAnim,
                        selectionAnim: _selectionAnim,
                        chrome: _effectiveChrome,
                        chromeVignette: _chromeVignette,
                        liquidChrome: _liquidChrome,
                        barBackdrop: _barBackdrop,
                        pillBackdrop: _pillBackdrop,
                        glossyChrome: AppVisualStyle.current.value.glossyChrome,
                        embedded: _screen.embedded,
                        chatId: _screen.chatId,
                        heroTag: _profileHeroTag,
                        name: _headerName(),
                        imageUrl: _headerAvatarUrl(),
                        chatType: _screen.chatType,
                        isOfficial: _screen.chatType == 'DIALOG'
                            ? _peerOfficial
                            : (chat?.isOfficial ?? false),
                        encrypted: _encryptionEnabled,
                        verified: _e2eeVerified,
                        myId: _myId,
                        headerStatus: _headerStatusNotifier,
                        scheduledCount: _scheduledCount,
                        otherUnread: _otherUnread,
                        showCall:
                            !_commentsMode &&
                            _screen.chatType == 'DIALOG' &&
                            _screen.chatId != 0 &&
                            !_peerIsBot,
                        onClose: _screen.onClose,
                        onOpenInfo: _commentsMode ? () {} : _openChatInfo,
                        onOpenScheduled: _openScheduledMessages,
                        onCall: _startCall,
                        onMenu: _commentsMode ? (_) {} : _openChatMenu,
                        selectedIds: _selectedIds,
                        copyableSelection: _copyableSelection,
                        singleEditable: _singleEditable,
                        singleSavable: _singleSavable,
                        onClearSelection: _clearSelection,
                        onCopySelected: _copySelected,
                        onEditSelected: _editSelected,
                        onSaveSelected: _saveSelected,
                        onDeleteSelected: _deleteSelected,
                        search: _search,
                        searchFocusNode: _searchFocusNode,
                        onCloseSearch: _closeSearch,
                      ),
                    ),
                    body: body,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  double _pinnedBannerTop() {
    final glossy = AppVisualStyle.current.value.glossyChrome;
    return MediaQuery.paddingOf(context).top +
        (glossy ? _glossyHeaderHeight : kToolbarHeight) -
        _pinnedBannerLift;
  }

  double _defaultEdgeVignetteHeight() {
    final glossy = AppVisualStyle.current.value.glossyChrome;
    return MediaQuery.paddingOf(context).top +
        (glossy ? _glossyHeaderHeight : kToolbarHeight);
  }

  Widget _buildMessagesArea() {
    final showShimmer = _messages.isEmpty
        ? _isLoading
        : (_awaitingPosition || _scrollNav.navigatingToTarget);
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(
          opacity: showShimmer ? 0.0 : 1.0,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollStartNotification &&
                  notification.dragDetails != null) {
                _scrollNav.bumpGestureEpoch();
              } else if (notification is ScrollEndNotification) {
                _readMarker.flush();
                if (notification.depth == 0) _scheduleScrollCapture();
              }
              return false;
            },
            child: ScrollKeyboardDismiss(
              onDismiss: _messageFocusNode.unfocus,
              child: _buildMessagesList(),
            ),
          ),
        ),
        if (showShimmer)
          Positioned.fill(child: ShimmerLoading(shimmer: _shimmerController)),
        Positioned.fill(
          child: ValueListenableBuilder<int>(
            valueListenable: _messagesRev,
            builder: (context, _, _) => _buildEmptyState(),
          ),
        ),
      ],
    );
  }

  bool get _isPersonDialog =>
      !_commentsMode && _screen.chatType == 'DIALOG' && _screen.chatId != 0;

  Widget _buildEmptyState() {
    final empty = _messages.isEmpty && !_isLoading;
    final greetingDue =
        empty && _isPersonDialog && _peerKindKnown && !_peerIsBot;
    if (greetingDue) _greetingMounted = true;
    if (_greetingMounted) {
      return GreetingStickerCard(
        accountId: _myId,
        visible: greetingDue,
        onSend: _mediaSend.sendSticker,
      );
    }
    if (_isLoading) return const SizedBox.shrink();
    if (empty && _isPersonDialog && _peerIsBot) {
      return Center(
        child: BotIntroCard(
          botId: _screen.chatId ^ _myId,
          name: _screen.name,
          avatarUrl: _screen.imageUrl,
        ),
      );
    }
    if (!_commentsMode && _isGroupChat && _messages.every((m) => m.isControl)) {
      return IgnorePointer(
        child: Align(
          alignment: const Alignment(0, -0.3),
          child: ChatReadyCard(
            name: _chatName,
            avatarUrl: _chatImageUrl,
            isChannel: _isChannel,
          ),
        ),
      );
    }
    if (!empty) return const SizedBox.shrink();
    return IgnorePointer(
      child: Center(
        child: Text(
          AppLocalizations.of(context)!.chatEmptyTitle,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _buildMessagesList() =>
      _messageListWidget ??= _ChatMessageList(this, key: _messageListKey);

  EdgeInsets _messagesListPadding(BuildContext context) {
    if (AppChatChrome.current.value == ChatChromeStyle.color) {
      return const EdgeInsets.symmetric(vertical: 8);
    }
    final topInset = MediaQuery.paddingOf(context).top;
    return EdgeInsets.only(top: topInset + 8, bottom: 8);
  }

  double _floatingDateTop(double pinnedHeight) {
    if (AppChatChrome.current.value == ChatChromeStyle.color) {
      final glossy = AppVisualStyle.current.value.glossyChrome;
      return glossy ? 2 : 4;
    }
    final hasPinnedBar = _pinnedBar.loaded
        ? _pinnedBar.entry != null
        : chat?.hasPinnedMessage == true;
    final hasBanner = hasPinnedBar || _showsCallBanner;
    if (hasBanner && pinnedHeight > 0) {
      return _pinnedBannerTop() + pinnedHeight + 2;
    }
    return _pinnedBannerTop() + 2;
  }


  Widget _buildMessagesListContent() {
    if (_messages.isEmpty) return const SizedBox.shrink();

    final items = _buildCombinedItems();
    final visibleCount = _visibleMessageCount;

    return LayoutBuilder(
      builder: (context, listConstraints) =>
          _buildMessagesStack(items, visibleCount, listConstraints.biggest),
    );
  }

  Widget _buildMessagesStack(
    List<Object> items,
    int visibleCount,
    Size listSize,
  ) {
    return Stack(
      key: _listKey,
      children: [
        ValueListenableBuilder<double>(
          valueListenable: AppCacheExtent.current,
          builder: (context, userCacheExtent, _) =>
              ValueListenableBuilder<double?>(
                valueListenable: _scrollNav.jumpCacheExtent,
                builder: (context, jumpExtent, _) {
                  final cacheExtent =
                      jumpExtent != null && jumpExtent < userCacheExtent
                      ? jumpExtent
                      : userCacheExtent;
                  return ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: AnchoredMessageList(
                      controller: _scrollController,
                      cacheExtent: cacheExtent,
                      cacheGrowthAllowed: _routeSettled,
                      padding: _messagesListPadding(context),
                      epoch: _scrollNav.listEpoch,
                      itemCount: items.length,
                      anchorIndex: _scrollNav.anchorIndexIn(
                        items,
                        _messageIdOfItem,
                      ),
                      loadingOlder: _isLoadingMore,
                      loadingNewer: _chatController.isLoadingNewer,
                      bottomSpacer: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_recommendations case final recommendations?
                              when !_chatController.hasNewer)
                            ChannelRecommendationsView(
                              recommendations: recommendations,
                            ),
                          ValueListenableBuilder<double>(
                            valueListenable: _composerHeight,
                            builder: (context, height, _) => SizedBox(
                              height: _composerUnderlap ? height : 0,
                            ),
                          ),
                        ],
                      ),
                      itemBuilder: (context, itemIndex) {
                        final item = items[itemIndex];

                        if (item is _DateSeparatorItem) {
                          return DateSeparatorLabel(
                            key: item.key,
                            date: item.date,
                          );
                        }

                        if (item is _UnreadSeparatorItem) {
                          return UnreadSeparatorBar(key: _unreadSeparatorKey);
                        }

                        final msgItem = item as _MessageItem;
                        final message = _withPinMark(msgItem.message);
                        final msgIndex = msgItem.index;
                        final flight = _flightFor(message.id);
                        final isMe = message.senderId == _myId;
                        final prevMessage = msgIndex > 0
                            ? _messages[msgIndex - 1]
                            : null;
                        final nextMessage = msgIndex < visibleCount - 1
                            ? _messages[msgIndex + 1]
                            : null;

                        final channelPost =
                            !_commentsMode && _isChannel && !message.isControl;
                        final isChannelPost = channelPost && _commentsEnabled;
                        final bool isCommentedPost =
                            _commentsMode && message.id == _screen.commentPostId;

                        final bubble = MessageBubble(
                          message: message,
                          isMe: isMe,
                          channelPost: channelPost,
                          views: channelPost
                              ? _channelViews.of(message.id)
                              : null,
                          myId: _myId,
                          prevMessage: prevMessage,
                          nextMessage: nextMessage,
                          separatedAbove:
                              itemIndex > 0 &&
                              items[itemIndex - 1] is! _MessageItem,
                          separatedBelow:
                              itemIndex + 1 < items.length &&
                              items[itemIndex + 1] is! _MessageItem,
                          chatType: _commentsMode
                              ? 'CHAT'
                              : (chat?.type ?? 'CHAT'),
                          chatId: _screen.chatId,
                          photoActions: _photoActions,
                          overrideStatus: _effectiveStatus(message),
                          otherReadTime: _otherReadTime,
                          reactionsListenable: _reactionNotifierFor(message),
                          reactionAnimation: _reactionAnimation,
                          uploadProgress: _photoProgressFor(message),
                          onCancelUpload: _cancelUploadFor(message),
                          onCancelUploadItem: _cancelUploadItemFor(message),
                          onReplyTap: (id) => unawaited(
                            _scrollNav.goTo(
                              id,
                              time: message.replyInfo?.time ?? 0,
                              fromId: message.id,
                            ),
                          ),
                          resolveLocalMessage: _chatController.byId,
                          listWidth: listSize.width,
                          listHeight: listSize.height,
                          onAvatarTap: _openSenderProfile,
                          onForwardedSourceTap: _openForwardedSource,
                          onStickerTap: _openStickerPack,
                          onReactionTap: message.isControl
                              ? null
                              : (emoji) => _reactToMessage(message, emoji),
                          peerName: _screen.name,
                          peerAvatarUrl: _screen.imageUrl,
                          senderNameOverride: isCommentedPost || channelPost
                              ? _chatName
                              : null,
                          senderAvatarOverride: isCommentedPost
                              ? _chatImageUrl
                              : null,
                          textSelection: _textSelection,
                          textSelectionDrag: _textSelectionDrag,
                          textSelectionController: _textSelectionController,
                          textSelectionExitTest: _isPointInsideChatPane,
                          onExitTextSelection: _exitTextSelection,
                          commentsLabel: isChannelPost
                              ? _commentsLabelFor(message.id)
                              : null,
                          onCommentsTap: isChannelPost
                              ? () => _openComments(message)
                              : null,
                          geometry: flight?.geometry,
                        );

                        final canReport = !isMe && !message.isControl;
                        final unsent = int.tryParse(message.id) == null;
                        final failedSend = isFailedOutgoingMessage(
                          message,
                          _myId,
                        );
                        final reportTypeId = _complaintTypeId(
                          chat?.type ?? _screen.chatType,
                        );

                        final pressable = MessageRowHitArea(
                          messageId: message.id,
                          child: SelectableMessageRow(
                            message: message,
                          outgoing: isMe && !channelPost,
                          failedSend: failedSend,
                          likelyForwarded: bubble.likelyForwarded,
                          composerHeight: _composerHeight,
                          selectedIds: _selectedIds,
                          selectionAnim: _selectionAnim,
                          isSelectionActive: () => _selectionMode,
                          onToggleSelection: () => _toggleSelection(message),
                          onEnterSelection: () => _enterSelection(message),
                          onStartTextSelection:
                              (pos, granularity, showHandles) =>
                                  _startTextSelection(
                                    message,
                                    pos,
                                    granularity,
                                    showHandles,
                                  ),
                          onDragTextSelection: _onTextSelectionDrag,
                          textSelectionController: _textSelectionController,
                          isTextSelectionActive: () =>
                              _textSelection.value?.id == message.id,
                          onCopySelected: () => _copySelected(
                            _selectedMessages(_selectedIds.value),
                          ),
                          onForwardSelected: _forwardSelected,
                          onDeleteSelected: () => unawaited(_deleteSelected()),
                          onClearSelection: _clearSelection,
                          onDelete: () =>
                              _confirmDeleteMessage(message.id, isMe),
                          allowDelete:
                              !message.isControl &&
                              (isMe || !_isChannel || _canDeleteOthers),
                          onEdit: _canEditMessage(message)
                              ? () => _startEditMessage(message)
                              : null,
                          onRetry: isMe && _canRetrySend(message)
                              ? () => _retrySend(message)
                              : null,
                          onReply: message.isControl || unsent || !_canReply
                              ? null
                              : () => _textSend.startReply(message),
                          onForward:
                              message.isControl ||
                                  unsent ||
                                  (chat?.forwardDisabled ?? false)
                              ? null
                              : () => _forwardMessages([message]),
                          allowCopy: !(chat?.copyDisabled ?? false),
                          onMarkUnread: message.isControl || unsent
                              ? null
                              : () => _markMessageUnread(message),
                          onPin: _canPinMessage(message)
                              ? () => _togglePinMessage(message)
                              : null,
                          pinChoices: _pinChoices(message),
                          onCopyLink: _canLinkMessage(message)
                              ? () => _copyMessageLink(message)
                              : null,
                          onSave: _canSaveVoice(message)
                              ? () => _saveVoice(message)
                              : _canSaveVideoNote(message)
                              ? () => _saveVideoNote(message)
                              : null,
                          onSaveAs: _savableFile(message) == null
                              ? null
                              : () => _saveFileAs(message),
                          isPinned: () => _isPinned(message),
                          loadReadBy: _canShowReadBy(message)
                              ? () => _loadReadBy(message)
                              : null,
                          onReaderTap: _openSenderProfile,
                          loadReportReasons: canReport
                              ? () => _loadReportReasons(reportTypeId)
                              : null,
                          onReport: canReport
                              ? (reasonId) => _reportMessage(
                                  message,
                                  reportTypeId,
                                  reasonId,
                                )
                              : null,
                          onReact: message.isControl
                              ? null
                              : (emoji) => _reactToMessage(message, emoji),
                          onDoubleTapReact: message.isControl
                              ? null
                              : (emoji) => _reactToMessage(
                                  message,
                                  emoji,
                                  emphasize: true,
                                ),
                            reactions: _reactionNotifierFor(message),
                            reactionSettings: _reactionSettings,
                            child: bubble,
                          ),
                        );

                        final isChannel =
                            (chat?.type ?? _screen.chatType) == 'CHANNEL';
                        final swipeable =
                            (failedSend ||
                                message.isControl ||
                                isChannel ||
                                !_canReply)
                            ? pressable
                            : SwipeToReply(
                                onReply: () => _textSend.startReply(message),
                                child: pressable,
                              );

                        final Widget child;
                        if (_deletingIds.contains(message.id)) {
                          child = DeletingMessageAnimation(
                            key: ValueKey('del_${message.id}'),
                            onComplete: () => _finalizeDelete(message.id),
                            child: IgnorePointer(child: swipeable),
                          );
                        } else {
                          child = swipeable;
                        }

                        final highlightable = ValueListenableBuilder<String?>(
                          valueListenable: _scrollNav.highlightMessageId,
                          builder: (context, hl, c) => AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            color: hl == message.id
                                ? Theme.of(
                                    context,
                                  ).colorScheme.primary.withValues(alpha: 0.12)
                                : Colors.transparent,
                            child: c,
                          ),
                          child: child,
                        );

                        final builtItem = MessageEnter(
                          key: ValueKey('msg_${message.id}'),
                          entering:
                              flight != null ||
                              _enteringIds.contains(message.id),
                          progress: flight?.controller,
                          hidden: flight?.carriesBubble ?? false,
                          child: RepaintBoundary(
                            child: KeyedSubtree(
                              key: _keyForMessage(message.id),
                              child: highlightable,
                            ),
                          ),
                        );
                        if (_screen.preview) {
                          return IgnorePointer(child: builtItem);
                        }
                        return message.id == _prank.bubbleId
                            ? KeyedSubtree(
                                key: _prank.bubbleKey,
                                child: builtItem,
                              )
                            : builtItem;
                      },
                    ),
                  );
                },
              ),
        ),
        ThrottledMessageScrollbar(
          controller: _scrollController,
          itemCountOf: () => _messages.length,
          jumpCacheExtent: _scrollNav.jumpCacheExtent,
        ),
        ValueListenableBuilder<double>(
          valueListenable: _pinnedBannerHeight,
          builder: (context, pinnedHeight, child) => Positioned(
            top: _floatingDateTop(pinnedHeight),
            left: 0,
            right: 0,
            child: child!,
          ),
          child: IgnorePointer(
            child: ValueListenableBuilder<DateTime?>(
              valueListenable: _floatingDate,
              builder: (context, date, _) {
                if (date == null) return const SizedBox.shrink();
                return AnimatedBuilder(
                  animation: _floatingDateCurved,
                  builder: (context, child) {
                    final t = _floatingDateCurved.value;
                    return Opacity(
                      opacity: t,
                      child: Transform.scale(
                        scale: 0.82 + 0.18 * t,
                        child: child,
                      ),
                    );
                  },
                  child: DateSeparatorLabel(date: date, floating: true),
                );
              },
            ),
          ),
        ),
        ScrollDownButton(
          composerHeight: _composerHeight,
          materialComposer: _materialComposer,
          composerUnderlap: _composerUnderlap,
          frosted: _effectiveChrome == ChatChromeStyle.transparent,
          liquidChrome: _liquidChrome,
          pillBackdrop: _pillBackdrop,
          scrollDownCurved: _scrollDownCurved,
          unreadBelow: _scrollNav.unreadBelow,
          onTap: _scrollNav.onScrollDownTap,
        ),
      ],
    );
  }


  Future<void> _openAttachmentSheetScheduled() async {
    final picked = await showScheduleOptionsPicker(
      context,
      target: _sendTargetKind,
    );
    if (picked == null || !mounted) return;
    await _openAttachmentSheet(
      scheduledTime: picked.time.millisecondsSinceEpoch,
      notify: picked.notify,
    );
  }

  Future<void> _openAttachmentSheet({
    int? scheduledTime,
    bool notify = true,
  }) async {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final hadKeyboard = keyboard > 0;
    if (hadKeyboard) {
      setState(() => _keyboardReserve = keyboard);
    }
    final overKeyboard = hadKeyboard && await _coverKeyboard();
    if (!mounted) return;
    if (!overKeyboard) {
      if (hadKeyboard) setState(() => _keyboardReserve = keyboard);
      FocusManager.instance.primaryFocus?.unfocus();
    }
    final draft = _composerCaptionDraft();
    void sendPhotos(
      List<PickedPhoto> picked,
      String caption, {
      bool separate = false,
      bool notifyOverride = true,
      int? scheduledOverride,
    }) {
      final onConfirmed = draft.isEmpty ? null : _consumeComposerText;
      final targetTime = scheduledTime ?? scheduledOverride;
      final targetNotify = scheduledTime != null ? notify : notifyOverride;
      unawaited(
        targetTime == null
            ? _mediaSend.sendPhotos(
                picked,
                caption,
                separate: separate,
                notify: targetNotify,
                onConfirmed: onConfirmed,
              )
            : _mediaSend.sendScheduledPhotos(
                picked,
                caption,
                targetTime,
                separate: separate,
                notify: targetNotify,
                onConfirmed: onConfirmed,
              ),
      );
    }

    await showAttachmentSheet(
      context,
      title: _chatName,
      initialCaption: draft,
      canSend: _mediaSend.allowsPhotos,
      sendTarget: _sendTargetKind,
      alreadyScheduled: scheduledTime != null,
      onSend: (picked, caption) =>
          sendPhotos(picked, caption, notifyOverride: notify),
      onSendWithOptions:
          (
            picked,
            caption, {
            required bool separate,
            required bool notify,
            int? scheduledTime,
          }) => sendPhotos(
            picked,
            caption,
            separate: separate,
            notifyOverride: notify,
            scheduledOverride: scheduledTime,
          ),
      videoNote: VideoNoteSend(
        limit: const Duration(milliseconds: VideoNoteController.maxMs),
        send: (file, durationMs, flags) => unawaited(
          _mediaSend.sendVideoNoteWithOptions(
            file,
            durationMs,
            flags: flags,
            notify: notify,
            scheduledTime: scheduledTime,
          ),
        ),
      ),
      onSendSeparately: (picked, caption) => sendPhotos(
        picked,
        caption,
        separate: true,
        notifyOverride: notify,
      ),
      onPickFile: _encryptionEnabled
          ? () => _refuseUnencrypted((l) => l.chatScreenNoEncryptFiles)
          : () => _pickAndUploadFile(
              scheduledTime: scheduledTime,
              notify: notify,
            ),
      onShareLocation: _encryptionEnabled
          ? () => _refuseUnencrypted((l) => l.chatScreenNoEncryptLocation)
          : () => unawaited(
              _mediaSend.shareLocation(
                notify: notify,
                scheduledTime: scheduledTime,
              ),
            ),
      onCreatePoll: _encryptionEnabled
          ? () => _refuseUnencrypted((l) => l.chatScreenNoEncryptPolls)
          : () => unawaited(
              _createPoll(
                scheduledTime: scheduledTime,
                notify: notify,
              ),
            ),
      onSendContact: _encryptionEnabled
          ? (_) => _refuseUnencrypted((l) => l.chatScreenNoEncryptContacts)
          : (contact) => unawaited(
              _mediaSend.sendContact(
                contact,
                notify: notify,
                scheduledTime: scheduledTime,
              ),
            ),
      overKeyboard: overKeyboard,
    );
    if (!mounted || !hadKeyboard || overKeyboard) return;
    _messageFocusNode.requestFocus();
    await Future.delayed(const Duration(milliseconds: 350));
    if (mounted) setState(() => _keyboardReserve = 0);
  }

  // #***! шторка вложений встаёт поверх клавиатуры, а чат держит её место,
  // чтобы после закрытия клавиатура оказалась ровно там же
  Future<bool> _coverKeyboard() async {
    if (_screen.embedded || _screen.preview) return false;
    _coversKeyboard = true;
    final engaged = await KeyboardCover.instance.engage();
    if (!engaged) _coversKeyboard = false;
    return engaged;
  }

  void _onKeyboardCoverChanged() {
    if (KeyboardCover.instance.active.value || !_coversKeyboard) return;
    _coversKeyboard = false;
    if (mounted) setState(() => _keyboardReserve = 0);
  }

  // #***! как в телеграме: кнопка переключает панель и клавиатуру, открытая
  // клавиатура уезжает поверх панели, которая уже стоит на её месте
  void _toggleStickerPanel() {
    if (_stickers.showPanel.value) {
      _stickers.yieldToKeyboard();
      if (!_messageFocusNode.hasFocus) {
        _messageFocusNode.requestFocus();
      } else if (_stickers.softKeyboard) {
        unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.show'));
      }
      return;
    }
    final view = View.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    if (keyboard > 120) {
      _stickers.showInPlaceOfKeyboard(keyboard);
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    _stickers.show(
      landscape: view.physicalSize.width > view.physicalSize.height,
    );
  }

  bool get _stickerPanelHoldsBack =>
      _stickers.showPanel.value && !IosRelease.isIOS;

  void _onComposerFocusChanged() {
    if (_messageFocusNode.hasFocus && _stickers.softKeyboard) {
      _stickers.yieldToKeyboard();
    }
  }

  void _insertAnimoji(Animoji animoji) {
    _messageController.insertAnimoji(animoji);
    unawaited(animojiModule.noteUsed(animoji));
    Haptics.selection();
  }

  Future<void> _createPoll({
    int? scheduledTime,
    bool notify = true,
  }) async {
    final draft = await showCreatePollSheet(
      context,
      sendTarget: _sendTargetKind,
      alreadyScheduled: scheduledTime != null,
    );
    if (draft == null || !mounted) return;
    final targetTime = scheduledTime ?? draft.scheduledTime;
    final targetNotify = scheduledTime != null ? notify : draft.notify;
    final cover = draft.cover;
    final coverSize = cover == null ? null : await imageFileDimensions(cover);
    if (!mounted) return;
    final description = draft.description;
    await _mediaSend.sendAttachMessage(
      [
        if (cover != null)
          PhotoAttachment(
            localPath: cover.path,
            width: coverSize?.$1,
            height: coverSize?.$2,
          ),
        PollAttachment(pollId: 0, title: draft.title),
      ],
      text: description.isEmpty ? null : description,
      scheduledTime: targetTime,
      (beforeSend, reply) async {
        String? coverToken;
        if (cover != null) {
          coverToken = await UploadService.instance.uploadPhoto(
            cover,
            item: draft.coverItem,
            cancel: Completer<void>().future,
            onProgress: (_, _) {},
            beforeSend: beforeSend,
          );
          if (coverToken == null) return null;
        }
        return messagesModule.sendPollMessage(
          _screen.chatId,
          draft.title,
          draft.answers,
          multiple: draft.multiple,
          anonymous: !draft.showVoters,
          canChangeAnswer: draft.canChangeAnswer,
          description: description,
          coverToken: coverToken,
          notify: targetNotify,
          scheduledTime: targetTime,
          beforeSend: beforeSend,
          replyToMessageId: reply?.messageId,
          replySourceChatId: reply?.sourceChatId,
        );
      },
    );
  }

  void _refuseUnencrypted(String Function(AppLocalizations l10n) message) {
    if (!mounted) return;
    _showAttachmentPanel.value = false;
    showCustomNotification(context, message(AppLocalizations.of(context)!));
  }

  Future<bool> _handlePasteMedia() async {
    if (!await ClipboardMedia.hasMedia()) return false;
    unawaited(_pasteClipboardMedia());
    return true;
  }

  Future<void> _pasteClipboardMedia() async {
    if (_pastePending) return;
    _pastePending = true;
    try {
      final payload = await ClipboardMedia.read();
      if (!mounted) return;
      final items = payload == null
          ? const <PastedAttachment>[]
          : await materializeClipboardMedia(payload);
      if (!mounted) return;
      await _offerPastedAttachments(items);
    } finally {
      _pastePending = false;
    }
  }

  Future<void> _insertKeyboardContent(KeyboardInsertedContent content) async {
    if (_pastePending) return;
    _pastePending = true;
    try {
      final data = content.data;
      final stored = data == null || data.isEmpty
          ? null
          : await storePastedImage(
              ClipboardImageData(
                bytes: data,
                extension: pastedImageExtension(content.mimeType),
              ),
            );
      if (!mounted) return;
      await _offerPastedAttachments(stored == null ? const [] : [stored]);
    } finally {
      _pastePending = false;
    }
  }

  Future<void> _offerPastedAttachments(List<PastedAttachment> items) async {
    if (_myId == 0) return;
    if (items.isEmpty) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.pasteAttachFailed,
      );
      return;
    }

    final media = items.where((it) => it.isMedia).toList();
    final documents = items.where((it) => !it.isMedia).toList();
    if (_encryptionEnabled && documents.isNotEmpty) {
      _refuseUnencrypted((l) => l.chatScreenNoEncryptFiles);
      if (media.isEmpty) return;
      documents.clear();
    }

    final limits = await ServerLimits.load(_myId);
    if (!mounted) return;
    UploadViolation? violation;
    bool refused(PastedAttachment it) {
      final found = switch (it.kind) {
        PastedAttachmentKind.image => limits.checkPhoto(
          it.size,
          encrypted: _encryptionEnabled,
        ),
        PastedAttachmentKind.video => null,
        PastedAttachmentKind.file => limits.checkFile(it.name, it.size),
      };
      violation ??= found;
      return found != null;
    }

    media.removeWhere(refused);
    documents.removeWhere(refused);
    if (violation case final found?) {
      showCustomNotification(
        context,
        found.message(AppLocalizations.of(context)!),
      );
    }
    if (media.isEmpty && documents.isEmpty) return;

    final draft = documents.isEmpty ? _composerCaptionDraft() : '';
    final result = await showPastePreviewSheet(
      context,
      items: [...media, ...documents],
      initialCaption: draft,
      sendTarget: _sendTargetKind,
    );
    if (result == null || !mounted) return;

    final scheduledTime = result.scheduledTime;
    final notify = result.notify;
    var step = 0;

    if (media.isNotEmpty) {
      final pickedPhotos = media
          .map((it) => PickedPhoto(item: GalleryItem.fromFile(it.file)))
          .toList();
      if (scheduledTime != null) {
        await _mediaSend.sendScheduledPhotos(
          pickedPhotos,
          result.caption,
          scheduledTime,
          notify: notify,
          onConfirmed: draft.isEmpty ? null : _consumeComposerText,
        );
      } else {
        await _mediaSend.sendPhotos(
          pickedPhotos,
          result.caption,
          notify: notify,
          onConfirmed: draft.isEmpty ? null : _consumeComposerText,
        );
      }
      step++;
    }
    for (final document in documents) {
      if (!mounted) return;
      await _mediaSend.uploadAsFile(
        source: document.file,
        filename: document.name,
        size: document.size,
        notify: notify,
        scheduledTime: scheduledTime == null
            ? null
            : scheduledTime + step * 1000,
      );
      step++;
    }
  }

  Future<void> _dropFiles(List<String> paths) async {
    if (_pastePending) return;
    _pastePending = true;
    try {
      final items = await materializeDroppedFiles(paths);
      if (!mounted || items.isEmpty) return;
      await _offerPastedAttachments(items);
    } finally {
      _pastePending = false;
    }
  }

  String _composerCaptionDraft() {
    if (_selectedCommand != null) return '';
    final content = _messageController.buildTrimmedContent();
    final fits =
        content.elements.isEmpty &&
        ServerLimits.of(_myId).fitsText(content.text);
    return fits ? content.text : '';
  }

  void _consumeComposerText() {
    _textSend.clearComposer(_myId, _screen.chatId);
  }

  Future<String?> _filePickerStartDirectory() async {
    if (!isDesktopPlatform) return null;
    try {
      return (await getDownloadsDirectory())?.path;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickAndUploadFile({
    int? scheduledTime,
    bool notify = true,
  }) async {
    final initialDirectory = await _filePickerStartDirectory();
    final result = await AppLock.instance.external(
      () => FilePicker.platform.pickFiles(initialDirectory: initialDirectory),
    );
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.first;
    if (picked.path == null) return;
    await _mediaSend.uploadAsFile(
      source: File(picked.path!),
      filename: picked.name,
      size: picked.size,
      notify: notify,
      scheduledTime: scheduledTime,
    );
  }
}

class _ChatMessageList extends StatefulWidget {
  final _ChatScreenState host;
  const _ChatMessageList(this.host, {super.key});

  @override
  State<_ChatMessageList> createState() => _ChatMessageListState();
}

class _ChatMessageListState extends State<_ChatMessageList> {
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: widget.host._messagesRev,
      builder: (context, _, _) => widget.host._buildMessagesListContent(),
    );
  }
}

