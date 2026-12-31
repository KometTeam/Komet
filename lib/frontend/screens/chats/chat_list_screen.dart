import 'dart:async';
import 'package:flutter/material.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/frontend/widgets/thumbnail_provider.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/scheduler.dart';
import 'chat_folders_sheet.dart';
import 'chat_preview_card.dart';
import 'chat_screen.dart';
import 'search_screen.dart';
import 'create_channel_flow.dart';
import 'create_group_flow.dart';
import 'folder_action_sheet.dart';
import 'folder_edit_sheet.dart';
import '../contacts/add_contact_sheet.dart';
import '../../widgets/adaptive_shell.dart';
import '../../widgets/chat_call_badge.dart';
import '../../../core/crypto/message_decryption_cache.dart';
import '../../widgets/decrypted_text.dart';
import '../../widgets/encryption_lock_badge.dart';
import '../../widgets/online_dot.dart';
import '../../widgets/custom_notification.dart';
import '../../widgets/hint_bubble.dart';
import '../../widgets/undo_notification.dart';
import 'chat_removal_undo.dart';
import '../contacts/find_user_sheet.dart';
import '../../widgets/glossy_pill.dart';
import '../../widgets/horizontal_wheel_scroll.dart';
import '../../widgets/sheet_helpers.dart';
import '../../widgets/swipe_route.dart';
import '../../widgets/route_probe.dart';
import '../../widgets/toast_placement.dart';
import '../../widgets/sliding_pill_nav.dart';
import '../../widgets/compact_bottom_navigation_bar.dart';
import '../../widgets/springy_tap.dart';
import '../../widgets/visible_page_tickers.dart';
import '../../widgets/informer_banner_tile.dart';
import '../../widgets/whats_new_sheet.dart';
import '../../../backend/modules/forward_sender.dart';
import '../../../backend/modules/share_sender.dart';
import '../../widgets/lottie_slash_icon.dart';
import '../../../core/utils/logger.dart';
import '../../../core/utils/format.dart';
import '../../../models/shared_payload.dart';
import '../../widgets/rich_message_controller.dart';
import 'share_composer_bar.dart';
import '../../../core/utils/link_opener.dart';
import '../../../core/utils/text_format.dart';
import '../../../core/utils/update_checker.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/chat_preview_media.dart';
import '../../../models/informer_banner.dart';

import '../calls/calls_tab.dart';
import '../contacts/contacts_tab.dart';
import '../profile/settings_tab.dart';
import '../auth/login_screen.dart';
import '../digital_id/digital_id_web_screen.dart';
import '../../widgets/account_switcher_overlay.dart';
import '../../widgets/local_avatar_builder.dart';
import '../../widgets/lost_account_dialog.dart';
import 'chat/view/chat_list_shimmer.dart';
import 'chat/view/archive_pull.dart';
import '../lock/archive_gate.dart';
import 'chat/view/drag_intercept_scroll.dart';
import 'chat/view/chat_list_tile.dart';
import 'chat/view/chat_preview_line.dart';
import '../../widgets/connection_status.dart';
import '../../../backend/api.dart';
import '../../../core/protocol/opcode_map.dart';
import '../../../core/protocol/packet.dart';
import '../../../core/utils/haptics.dart';
import '../../../core/config/build_profile.dart';
import '../../../core/config/whats_new.dart';
import '../../../core/config/app_motion.dart';
import '../../../core/config/app_animations.dart';
import '../../../core/config/app_frost.dart';
import '../../../core/config/app_spectrum_background.dart';
import '../../../core/config/app_nav_pill_style.dart';
import '../../../core/config/app_bottom_navigation_style.dart';
import '../../../core/config/app_main_navigation_tabs.dart';
import '../../../core/cache/info_cache.dart';
import '../../../core/cache/official_options.dart';
import '../../../core/config/app_visual_style.dart';
import '../../../core/config/app_stories.dart';
import '../../../core/whats_new/spotlight_ids.dart';
import '../../../core/config/app_colors.dart';
import '../../../core/config/komet_settings.dart';
import '../../../backend/models/chat_folder.dart';
import '../../../backend/modules/account.dart';
import '../../../backend/modules/chats.dart';
import '../../../backend/modules/cloud_storage.dart';
import '../../../backend/modules/contacts.dart';
import '../../../backend/modules/folders.dart';
import '../../../core/cache/message_session_cache.dart';
import '../../../core/storage/app_database.dart';
import '../../../core/storage/draft_store.dart';
import '../../../core/storage/archived_chats_store.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/crypto/outgoing_message_policy.dart';
import '../../../core/storage/chat_encryption_store.dart';
import '../../../core/storage/token_storage.dart';
import '../../../core/storage/chat_activity_store.dart';
import '../../../main.dart'
    show
        accountModule,
        animojiModule,
        api,
        appRouteObserver,
        bannersModule,
        messagesModule,
        storiesModule;
import '../../widgets/attachment/attachment_sheet.dart';
import '../../widgets/attachment/photo_pick.dart';
import '../../widgets/spectrum_background.dart';
import '../../widgets/spectrum_tint.dart';
import '../../widgets/split_send_confirm.dart';
import '../../widgets/update_dialog.dart';
import '../stories/story_composer_screen.dart';
import '../stories/story_owner_info.dart';
import '../../../backend/modules/webapp.dart';
import '../../../models/story.dart';
import '../webapp/open_mini_app.dart';
import '../stories/story_ring.dart';
import '../../widgets/attachment/bubbles/bubble_context.dart';
import '../../widgets/sending_clock_icon.dart';
import '../stories/story_viewer_screen.dart';
import '../../widgets/media_playback_pill.dart';
import '../../../core/config/app_fonts.dart';
import '../lock/lock_glyph.dart';
import '../../../core/security/app_lock.dart';
import '../../widgets/verified_mark.dart';
import '../../widgets/seasonal_snow.dart';
import '../../widgets/app_scroll_behavior.dart';
import '../../widgets/avatar_palette.dart';
import '../../../core/config/server_limits.dart';

const String _savedWelcomeKey = 'welcome.saved.dialog.message';

// #***! вкладки смонтированы все сразу, так что открытая вкладка это состояние,
// а не отдельный экран: по нему вкладки понимают, что их только что открыли
final ValueNotifier<int> activeNavTab = ValueNotifier<int>(0);

class _StoriesScrollPhysics extends BouncingScrollPhysics {
  final bool Function() blockPositive;
  final bool Function() allowPullOverscrollTop;
  final bool Function() archiveClaimsPull;
  final double Function() archivePullBase;

  const _StoriesScrollPhysics({
    required this.blockPositive,
    required this.allowPullOverscrollTop,
    required this.archiveClaimsPull,
    required this.archivePullBase,
    super.parent,
  });

  @override
  _StoriesScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _StoriesScrollPhysics(
      blockPositive: blockPositive,
      allowPullOverscrollTop: allowPullOverscrollTop,
      archiveClaimsPull: archiveClaimsPull,
      archivePullBase: archivePullBase,
      parent: buildParent(ancestor),
    );
  }

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    if (offset > 0 && !allowPullOverscrollTop()) {
      return min(offset, max(0.0, position.pixels - position.minScrollExtent));
    }
    return _withArchiveResistance(position, offset);
  }

  double _withArchiveResistance(ScrollMetrics position, double offset) {
    if (position.pixels > position.maxScrollExtent || !archiveClaimsPull()) {
      return super.applyPhysicsToUserOffset(position, offset);
    }
    final inRange = max(0.0, position.pixels - position.minScrollExtent);
    if (offset <= inRange) return offset;
    final overscroll = position.minScrollExtent - position.pixels;
    final pulled = max(0.0, overscroll - archivePullBase());
    return inRange + archivePullOffset(pulled, offset - inRange);
  }

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    if (blockPositive() &&
        value > position.pixels &&
        value > position.minScrollExtent &&
        position.pixels <= position.minScrollExtent) {
      return value - position.minScrollExtent;
    }
    if (!allowPullOverscrollTop() &&
        value < position.minScrollExtent &&
        position.pixels >= position.minScrollExtent) {
      return value - position.minScrollExtent;
    }
    return super.applyBoundaryConditions(position, value);
  }
}

class ForwardTarget {
  final int chatId;
  final String name;
  final String imageUrl;
  final String chatType;

  const ForwardTarget({
    required this.chatId,
    required this.name,
    required this.imageUrl,
    required this.chatType,
  });
}

Future<ForwardTarget?> openForwardScreen({
  required BuildContext context,
  int messageCount = 1,
  ForwardRequest? batch,
}) {
  return pushSwipeable<ForwardTarget>(
    context,
    (_) => ChatListScreen(
      forwardMode: true,
      forwardMessageCount: messageCount,
      forwardBatch: batch,
    ),
  );
}

class ChatListScreen extends StatefulWidget {
  final ValueChanged<DesktopChatSelection>? onChatSelected;
  final bool forwardMode;
  final int forwardMessageCount;
  final ForwardRequest? forwardBatch;
  final bool archiveMode;
  final SharedPayload? sharePayload;

  const ChatListScreen({
    super.key,
    this.onChatSelected,
    this.forwardMode = false,
    this.forwardMessageCount = 1,
    this.forwardBatch,
    this.archiveMode = false,
    this.sharePayload,
  });

  static _ChatListScreenState? _root;

  static bool selectTab(int index) {
    final root = _root;
    if (root == null || !root.mounted || index < 0 || index > 3) return false;
    root._onNavTabSelected(index);
    return true;
  }

  static bool selectFolder(String folderId) {
    final root = _root;
    if (root == null || !root.mounted) return false;
    root._onNavTabSelected(0);
    return root._selectFolder(folderId);
  }

  static bool openSavedMessages() {
    final root = _root;
    if (root == null || !root.mounted) return false;
    root._openSavedMessages();
    return true;
  }

  static bool openSearch() {
    final root = _root;
    if (root == null || !root.mounted) return false;
    root._openSearch();
    return true;
  }

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

enum _DeleteKind { personalLike, ownerGroup, blocked }

class _ChatListScreenState extends State<ChatListScreen>
    with TickerProviderStateMixin, RouteAware, SpectrumSurface {
  final ValueNotifier<String?> _selectedFolder = ValueNotifier(null);
  String? get _selectedFolderId => _selectedFolder.value;
  set _selectedFolderId(String? id) => _selectedFolder.value = id;
  int? _folderSwitchTarget;
  final ValueNotifier<int> _chatListData = ValueNotifier(0);
  late final Listenable _folderStripChanges = Listenable.merge([
    chats.chatsChanged,
    _selectedFolder,
    _chatListData,
  ]);

  List<ChatFolder> _folders = [];
  Set<int> _contactIds = <int>{};

  int _currentNavIndex = 0;

  List<int> get _visibleNavIndices => AppMainNavigationTabs.current.value
      .visibleIndices(including: _currentNavIndex);

  List<PillNavItem> _chatsNavItems(AppLocalizations l10n, List<int> indices) {
    final items = [
      PillNavItem(
        icon: Symbols.chat_bubble,
        label: l10n.chatListNavChats,
        spotlightId: SpotlightIds.navChats,
      ),
      PillNavItem(
        icon: Symbols.call,
        label: l10n.chatListNavCalls,
        spotlightId: SpotlightIds.navCalls,
      ),
      PillNavItem(
        icon: Symbols.person_pin,
        label: l10n.chatListNavContacts,
        spotlightId: SpotlightIds.navContacts,
      ),
      PillNavItem(
        icon: Symbols.settings,
        label: l10n.attachSheetSettings,
        longPressable: true,
        animationAsset: AppAnimations.settings,
        spotlightId: SpotlightIds.navSettings,
      ),
    ];
    return [for (final index in indices) items[index]];
  }

  double _navPageAnimStart = 0;
  double _navPageAnimEnd = 0;
  final ValueNotifier<double> _navDragDx = ValueNotifier(0);
  double _navDragBaseLeft = 0;
  double _revealAnimBegin = 0.0;
  double _closeAnimBegin = 0.0;
  static const double _kStoriesPullTriggerPx = 16.0;
  static const double _kStoriesRowExtent = 96.0;
  int _storiesDragDirection = 0;
  final ArchivePullController _archivePull = ArchivePullController();
  late final ArchiveWheelPull _archiveWheel = ArchiveWheelPull(
    vsync: this,
    controller: _archivePull,
  );
  bool _archiveWasRevealed = false;
  Offset? _archiveTapPosition;

  final _StoriesUi _storiesUi = _StoriesUi();
  double get _pullRatio => _storiesUi.pullRatio;
  set _pullRatio(double v) => _storiesUi.pullRatio = v;
  bool get _storiesDockedOpen => _storiesUi.dockedOpen;
  set _storiesDockedOpen(bool v) => _storiesUi.dockedOpen = v;
  bool get _storiesOverscrollRevealArmed => _storiesUi.overscrollRevealArmed;
  set _storiesOverscrollRevealArmed(bool v) =>
      _storiesUi.overscrollRevealArmed = v;
  bool get _shouldCollapseSearch => _storiesUi.shouldCollapseSearch;
  set _shouldCollapseSearch(bool v) => _storiesUi.shouldCollapseSearch = v;

  bool _navDragging = false;
  bool _isFabOpen = false;
  bool _storiesAnimClosing = false;
  Timer? _contactRebuildTimer;
  Timer? _dayRolloverTimer;
  bool _deferReloads = false;
  bool _reloadQueued = false;
  bool _reloadInFlight = false;
  Timer? _settleTimer;
  bool get _shareMode => widget.sharePayload != null;
  bool get _picksRecipients => _shareMode || widget.forwardBatch != null;
  bool get _forwardPicking =>
      widget.forwardBatch != null && _selectedChats.isNotEmpty;
  bool get _isSelectionMode =>
      !_shareMode && !widget.forwardMode && _selectedChats.isNotEmpty;
  bool? _foldersListKnown;

  late AnimationController _navPageAnimController;
  late AnimationController _fabController;
  final BackdropKey _frostBackdrop = BackdropKey();
  late PageController _folderPageController;
  late AnimationController _storiesRevealController;

  final List<ScrollController> _folderChatScrollControllers = [];
  final ScrollController _folderStripScrollController = ScrollController();
  final List<VoidCallback> _folderChatScrollListenerFns = [];
  final Set<String> _selectedChats = {};
  final Set<int> _inflightContactIds = {};
  final Map<String, String> _selectedChatNames = {};
  RichMessageController? _shareCaption;
  PreparedShare? _preparedShare;
  bool _shareSending = false;
  late bool _forwardHideSender = widget.forwardBatch?.hideSender ?? false;
  final Map<int, int> _forwardProgress = {};

  DateTime _storiesRevealLayoutSettleUntil =
      DateTime.fromMillisecondsSinceEpoch(0);
  ProfileData? _profile;

  Object? get _profileKey {
    final p = _profile;
    if (p == null) return null;
    return Object.hash(p.id, p.firstName, p.lastName, p.photoId, p.baseUrl);
  }

  List<CachedChat> _chats = [];
  List<CachedChat> _chatsWithArchived = [];
  Set<int> _archivedIds = const {};
  int _archivedCount = 0;
  bool _archiveHadChats = false;

  final ValueNotifier<int> _chatListMoves = ValueNotifier(0);
  final Set<String> _knownChatIds = {};
  bool _didInitialChatLoad = false;
  Set<String> _enteringChatIds = {};

  SessionState _sessionState = SessionState.disconnected;

  StreamSubscription? _stateSub;
  StreamSubscription<LoginStatus>? _loginSub;
  StreamSubscription<Packet>? _typingSub;
  StreamSubscription<MessageEvent>? _typingMsgSub;
  String? _presentedInformerId;

  Object? _contextKey;
  Widget? _cachedHeader;
  Object? _headerCacheKey;
  Widget? _cachedPager;
  Object? _pagerCacheKey;
  final Map<int, ({Object key, Widget page})> _builtPages = {};
  final Set<int> _stalePages = {};
  List<String> _builtPagesFolderIds = const [];
  int _tilesRevision = 0;
  int _warmPages = 0;
  bool _warmUpScheduled = false;
  Widget? _callsTab;
  Widget? _contactsTab;
  Widget? _settingsTab;
  double? _tabsBottomPadding;

  Widget _getChatsBody(BuildContext context) {
    final theme = Theme.of(context);
    _contextKey = Object.hash(
      theme.colorScheme,
      theme.textTheme,
      Localizations.localeOf(context),
      MediaQuery.textScalerOf(context),
    );
    return _buildChatsTabBody(context);
  }

  Widget _chatsHeader(BuildContext context) {
    final key = Object.hashAll([
      _contextKey,
      Object.hashAll([
        for (final f in _folders) Object.hash(f.id, f.title, f.emoji),
      ]),
      _isInitialLoading,
      _foldersListKnown,
      _isSelectionMode,
      _shouldCollapseSearch,
      _selectedChats.length,
      _storiesDockedOpen,
      _storiesAnimClosing,
      _storiesOverscrollRevealArmed,
      storiesModule.storiesChanged.value,
      _sessionState,
      _profileKey,
    ]);
    final cached = _cachedHeader;
    if (cached != null && key == _headerCacheKey) return cached;
    _headerCacheKey = key;
    return _cachedHeader = _buildPinnedChatsHeader(context);
  }

  Widget _chatsPager() {
    final pageCount = _folderPageCount;
    final center = _selectedFolderIndex;
    final key = Object.hashAll([
      pageCount,
      _warmPages,
      for (var i = center - 1; i <= center + 1; i++)
        if (i >= 0 && i < pageCount) _folderPageKey(i),
    ]);
    final cached = _cachedPager;
    if (cached != null && key == _pagerCacheKey) return cached;
    _pagerCacheKey = key;
    return _cachedPager = PageView.builder(
      controller: _folderPageController,
      physics: pageCount <= 1
          ? const NeverScrollableScrollPhysics()
          : const BouncingScrollPhysics(),
      allowImplicitScrolling: _warmPages > 0,
      scrollCacheExtent: ScrollCacheExtent.viewport(_warmPages.toDouble()),
      onPageChanged: _onFolderPageChanged,
      itemCount: pageCount,
      itemBuilder: (context, pageIndex) => _folderPage(pageIndex),
    );
  }

  Object _folderPageKey(int pageIndex) => Object.hashAll([
    _contextKey,
    pageIndex < _folders.length ? _folders[pageIndex].id : null,
    identityHashCode(_chatsForPageIndex(pageIndex)),
    _isInitialLoading,
    _isSelectionMode,
    Object.hashAllUnordered(_selectedChats),
    _profileKey,
    storiesModule.storiesChanged.value,
    _tilesRevision,
    _shouldShowArchiveEntry(pageIndex),
    KometSettings.archiveOnPull.value,
  ]);

  bool _isNearSelectedFolder(int pageIndex) =>
      (pageIndex - _selectedFolderIndex).abs() <= 1;

  Widget _folderPage(int pageIndex) {
    final folderIds = [for (final f in _folders) f.id];
    if (!listEquals(folderIds, _builtPagesFolderIds)) {
      _builtPagesFolderIds = folderIds;
      _builtPages.clear();
      _stalePages.clear();
      _tileCache.clear();
      _stablePageChats.removeWhere(
        (id, _) => id.isNotEmpty && !folderIds.contains(id),
      );
    }
    final key = _folderPageKey(pageIndex);
    final built = _builtPages[pageIndex];
    if (built != null &&
        (built.key == key || !_isNearSelectedFolder(pageIndex))) {
      if (built.key == key) {
        _stalePages.remove(pageIndex);
      } else {
        _stalePages.add(pageIndex);
      }
      return built.page;
    }
    _stalePages.remove(pageIndex);
    final pageChatIds = {
      for (final chat in _chatsForPageIndex(pageIndex)) chat.id,
    };
    _tileCache[pageIndex]?.removeWhere((id, _) => !pageChatIds.contains(id));
    final page = _buildFolderChatPage(pageIndex);
    _builtPages[pageIndex] = (key: key, page: page);
    return page;
  }

  void _refreshNearFolderPages() {
    if (!mounted) return;
    if (_stalePages.any(_isNearSelectedFolder)) setState(() {});
  }

  void _onFolderPageChanged(int pageIndex) {
    if (_folderSwitchTarget != null) return;
    if (pageIndex < 0 || pageIndex >= _folders.length) return;
    _selectedFolderId = _folders[pageIndex].id;
  }

  void _scheduleFolderWarmUp() {
    if (_warmUpScheduled || _warmPages >= _folderPageCount - 1) return;
    _warmUpScheduled = true;
    unawaited(
      SchedulerBinding.instance.scheduleTask(() {
        _warmUpScheduled = false;
        if (!mounted || _warmPages >= _folderPageCount - 1) return;
        setState(() => _warmPages++);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _scheduleFolderWarmUp(),
        );
      }, Priority.idle),
    );
  }

  Widget _navTab(int index, double bottomPadding) {
    if (_tabsBottomPadding != bottomPadding) {
      _tabsBottomPadding = bottomPadding;
      _callsTab = CallsTab(bottomPadding: bottomPadding);
      _contactsTab = ContactsTab(bottomPadding: bottomPadding);
      _settingsTab = SettingsTab(bottomPadding: bottomPadding);
    }
    return switch (index) {
      1 => _callsTab!,
      2 => _contactsTab!,
      _ => _settingsTab!,
    };
  }

  void _toggleSelection(String chatId) {
    Haptics.selection();
    setState(() {
      if (_selectedChats.contains(chatId)) {
        _selectedChats.remove(chatId);
      } else {
        _selectedChats.add(chatId);
      }

      _shouldCollapseSearch = _isSelectionMode;
    });
  }

  void _initShare() {
    if (widget.forwardBatch != null) _shareCaption = RichMessageController();
    final payload = widget.sharePayload;
    if (payload == null) return;
    _shareCaption = RichMessageController(
      text: payload.isTextOnly ? (payload.text ?? '') : '',
    );
    unawaited(
      PreparedShare.prepare(payload).then((prepared) {
        if (mounted) setState(() => _preparedShare = prepared);
      }),
    );
  }

  Future<void> _toggleRecipient(String chatId, String name) async {
    final myId = _profile?.id ?? 0;
    final chatIdValue = int.tryParse(chatId) ?? 0;
    if (widget.forwardBatch != null && !_selectedChats.contains(chatId)) {
      try {
        await E2eeService.instance.ensureLoaded(myId);
      } catch (_) {
        if (mounted) {
          showCustomNotification(
            context,
            AppLocalizations.of(context)!.forwardFailed,
          );
        }
        return;
      }
      if (!mounted || _profile?.id != myId) return;
      if (OutgoingMessagePolicy.requiresEncryption(myId, chatIdValue)) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.e2eeForwardBlocked,
        );
        return;
      }
    }
    Haptics.selection();
    setState(() {
      if (_selectedChats.remove(chatId)) {
        _selectedChatNames.remove(chatId);
      } else {
        _selectedChats.add(chatId);
        _selectedChatNames[chatId] = name;
      }
    });
  }

  List<String> get _shareRecipientNames => [
    for (final id in _selectedChats)
      _selectedChatNames[id] ?? AppLocalizations.of(context)!.hubChatTileTitle,
  ];

  Future<void> _sendShare(RichMessageContent content) async {
    final caption = content.text;
    final prepared = _preparedShare;
    final myId = _profile?.id ?? 0;
    if (prepared == null || myId == 0 || _selectedChats.isEmpty) return;
    if (_shareSending) return;

    final targets = <int>[];
    for (final raw in _selectedChats) {
      final id = int.tryParse(raw);
      if (id != null) targets.add(id);
    }
    if (targets.isEmpty) return;

    final limits = await ServerLimits.load(myId);
    if (!mounted || _shareSending) return;
    final violation = [
      for (final photo in prepared.photos)
        limits.checkImage(photo.source.size),
      for (final document in prepared.documents)
        limits.checkFile(document.source.name, document.source.size),
    ].nonNulls.firstOrNull;
    if (violation != null) {
      showCustomNotification(
        context,
        violation.message(AppLocalizations.of(context)!),
      );
      return;
    }

    if (prepared.isTextOnly) {
      final parts = ShareSender.textParts(myId, prepared, caption).length;
      if (needsSplitConfirm(parts) &&
          (!await confirmSplitSend(context, parts) ||
              !mounted ||
              _shareSending)) {
        return;
      }
    }

    setState(() => _shareSending = true);
    Haptics.send();

    ShareSendResult? result;
    try {
      result = await ShareSender.send(
        accountId: myId,
        chatIds: targets,
        share: prepared,
        caption: caption,
      );
    } on UnencryptedSendException {
      if (mounted) {
        setState(() => _shareSending = false);
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.shareEncryptedUnsupported,
        );
      }
      return;
    } catch (e) {
      logger.w('Поделиться: отправка не удалась: $e');
    }

    if (!mounted) return;
    setState(() => _shareSending = false);

    if (result == null) {
      Haptics.error();
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatListShareSendFailed,
      );
      return;
    }

    final navigator = Navigator.of(context);
    if (targets.length == 1) {
      final chatId = targets.first;
      final chat = _chats.where((c) => c.id == chatId).firstOrNull;
      final name =
          _selectedChatNames[chatId.toString()] ??
          chat?.title ??
          AppLocalizations.of(context)!.hubChatTileTitle;
      navigator.pop();
      unawaited(
        pushSwipeable(
          navigator.context,
          (_) => ChatScreen(
            chatId: chatId,
            name: name,
            imageUrl: chat?.iconUrl ?? '',
            chatType: chat?.type ?? 'DIALOG',
          ),
        ),
      );
      return;
    }
    navigator.pop();
  }

  Widget _buildShareComposer(ColorScheme cs) {
    final prepared = _preparedShare;
    final controller = _shareCaption;
    if (prepared == null || controller == null) return const SizedBox.shrink();
    if (_selectedChats.isEmpty) return const SizedBox.shrink();
    return ShareComposerBar.forShare(
      l10n: AppLocalizations.of(context)!,
      share: prepared,
      controller: controller,
      recipientNames: _shareRecipientNames,
      sending: _shareSending,
      onSend: _sendShare,
    );
  }

  Widget _buildForwardComposer() {
    final batch = widget.forwardBatch;
    final controller = _shareCaption;
    if (batch == null || controller == null || _selectedChats.isEmpty) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final count = batch.messages.length;
    return ShareComposerBar(
      title: _forwardHideSender
          ? count == 1
                ? l10n.forwardWithoutSender
                : l10n.forwardWithoutSenderCount(count)
          : count == 1
          ? l10n.forwardOneTitle
          : l10n.forwardBatchTitle(count),
      hintText: l10n.forwardCommentHint,
      controller: controller,
      recipientNames: _shareRecipientNames,
      sending: _shareSending,
      onSend: _sendForward,
      headerAction: Builder(
        builder: (buttonContext) => IconButton(
          tooltip: _forwardHideSender
              ? l10n.forwardShowSender
              : l10n.forwardHideSender,
          icon: LottieSlashIcon(
            asset: 'assets/lottie/ic_person_on_to_off.json',
            slashed: _forwardHideSender,
            color: _forwardHideSender
                ? cs.primary
                : batch.canHideSender
                ? cs.onSurfaceVariant
                : cs.onSurfaceVariant.withValues(alpha: 0.38),
            size: 20,
          ),
          onPressed: _shareSending
              ? null
              : () => _toggleForwardHideSender(buttonContext),
        ),
      ),
    );
  }

  void _toggleForwardHideSender(BuildContext buttonContext) {
    final batch = widget.forwardBatch;
    if (batch == null) return;
    if (!_forwardHideSender && !batch.canHideSender) {
      Haptics.error();
      showHintBubble(
        buttonContext,
        AppLocalizations.of(context)!.forwardHideSenderUnavailable,
      );
      return;
    }
    Haptics.selection();
    setState(() => _forwardHideSender = !_forwardHideSender);
  }

  Future<void> _sendForward(RichMessageContent content) async {
    final batch = widget.forwardBatch;
    final myId = _profile?.id ?? 0;
    if (batch == null || myId == 0 || _shareSending) return;
    final targets = [for (final raw in _selectedChats) ?int.tryParse(raw)];
    if (targets.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    if (api.state != SessionState.online) {
      showCustomNotification(context, l10n.forwardOffline);
      return;
    }
    setState(() => _shareSending = true);
    Haptics.send();
    final result = await ForwardSender.send(
      accountId: myId,
      chatIds: targets,
      request: batch.withHideSender(_forwardHideSender),
      caption: ForwardCaption(content.text, content.elements),
      resumeFrom: {..._forwardProgress},
    );
    if (!mounted) return;
    final delivered = result.delivered.length;
    final failed = result.unfinished.length;
    if (failed == 0) {
      setState(() => _shareSending = false);
      showCustomNotification(context, l10n.forwardDelivered(delivered));
      Navigator.of(context).pop();
      return;
    }
    Haptics.error();
    setState(() {
      _shareSending = false;
      _forwardProgress
        ..clear()
        ..addAll(result.unfinished);
      for (final chatId in result.delivered) {
        _selectedChats.remove('$chatId');
        _selectedChatNames.remove('$chatId');
      }
    });
    showCustomNotification(
      context,
      delivered == 0
          ? l10n.forwardFailed
          : l10n.forwardDeliveredPartly(delivered, failed),
    );
  }

  void _clearSelection() {
    setState(() {
      _selectedChats.clear();
      _shouldCollapseSearch = false;
    });
  }

  List<CachedChat> _selectedChatObjects() {
    if (_selectedChats.isEmpty) return const [];
    final ids = <int>{};
    for (final s in _selectedChats) {
      final v = int.tryParse(s);
      if (v != null) ids.add(v);
    }
    return _chats.where((c) => ids.contains(c.id)).toList();
  }

  _DeleteKind _categorizeChat(CachedChat c, int myId) {
    if (c.type == 'DIALOG') return _DeleteKind.personalLike;
    if (c.iAmAdmin(myId)) return _DeleteKind.ownerGroup;
    return _DeleteKind.blocked;
  }

  _DeleteKind? _selectionDeleteCategoryFor(List<CachedChat> selected) {
    if (_sessionState != SessionState.online) return null;
    final myId = _profile?.id;
    if (myId == null) return null;
    if (selected.isEmpty) return null;
    final cats = selected.map((c) => _categorizeChat(c, myId)).toSet();
    if (cats.contains(_DeleteKind.blocked)) return null;
    if (cats.length > 1) return null;
    return cats.single;
  }

  Future<void> _onPinTap() async {
    final selected = _selectedChatObjects();
    if (selected.isEmpty) return;
    final anyPinned = selected.any((c) => (c.favIndex ?? 0) > 0);
    final err = await chats.togglePin(
      api,
      chatIds: selected.map((c) => c.id).toList(),
      pin: !anyPinned,
    );
    if (!mounted) return;
    if (err != null) showCustomNotification(context, err);
    _clearSelection();
  }

  Future<void> _onAddToFolderTap() async {
    final chatIds = _selectedChatObjects().map((c) => c.id).toList();
    if (chatIds.isEmpty) return;
    _clearSelection();
    await showChatFoldersSheet(context, chatIds: chatIds);
  }

  Future<void> _onMuteTap() async {
    final selected = _selectedChatObjects();
    if (selected.isEmpty) return;
    final anyMuted = selected.any((c) => c.isMuted);
    final targetDDU = anyMuted ? ChatsModule.muteOff : ChatsModule.muteForever;

    final errors = <String>[];
    for (final c in selected) {
      final err = await chats.setChatMute(
        api,
        chatId: c.id,
        dontDisturbUntil: targetDDU,
      );
      if (err != null) errors.add(err);
    }
    if (!mounted) return;
    if (errors.isNotEmpty) {
      showCustomNotification(
        context,
        errors.length == 1
            ? errors.first
            : AppLocalizations.of(
                context,
              )!.chatListMuteFailedCount(errors.length, errors.first),
      );
    }
    _clearSelection();
  }

  Future<void> _onArchiveTap() async {
    final selected = _selectedChatObjects();
    if (selected.isEmpty) return;
    final p = _profile;
    if (p == null) return;
    final archive = !widget.archiveMode;
    final chatIds = selected.map((c) => c.id).toList();
    final done = await _setArchived(p.id, chatIds, archive);
    if (!done || !mounted) return;
    _clearSelection();
    final l10n = AppLocalizations.of(context)!;
    showUndoNotification(
      context,
      archive
          ? l10n.undoChatsArchived(chatIds.length)
          : l10n.undoChatsUnarchived(chatIds.length),
      onUndo: () => unawaited(_setArchived(p.id, chatIds, !archive)),
      onCommit: () {},
    );
  }

  Future<bool> _setArchived(
    int accountId,
    List<int> chatIds,
    bool archived,
  ) async {
    try {
      await FoldersModule.setChatsArchived(
        api,
        accountId,
        chatIds,
        archived: archived,
      );
      return true;
    } catch (e) {
      if (mounted) {
        showCustomNotification(
          context,
          e is PacketError
              ? e.message
              : AppLocalizations.of(context)!.chatListArchiveFailed,
        );
      }
      return false;
    }
  }

  Future<void> _onDeleteTap() async {
    final selectedBefore = _selectedChatObjects();
    if (selectedBefore.isEmpty) return;
    final myId = _profile?.id;
    if (myId == null) return;

    await chats.refreshChats(api, selectedBefore.map((c) => c.id).toList());
    if (!mounted) return;

    final selectedAfter = _selectedChatObjects();
    if (selectedAfter.isEmpty) return;
    final cats = selectedAfter.map((c) => _categorizeChat(c, myId)).toSet();
    if (cats.contains(_DeleteKind.blocked) || cats.length > 1) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatListDeleteStatusChanged,
      );
      return;
    }
    final kind = cats.single;

    final choice = await _showDeleteConfirmDialog(selectedAfter, kind);
    if (!mounted || choice == null) return;

    final forAllById = {
      for (final c in selectedAfter)
        c.id: kind == _DeleteKind.ownerGroup || (choice.forAll && c.id != 0),
    };
    final lastEventById = {
      for (final c in selectedAfter) c.id: c.lastEventTime,
    };
    _clearSelection();
    removeChatsWithUndo(
      context,
      message: AppLocalizations.of(
        context,
      )!.undoChatsDeleted(selectedAfter.length),
      chatIds: forAllById.keys.toList(),
      remove: (chatId) => chats.deleteChat(
        api,
        chatId: chatId,
        lastEventTime: lastEventById[chatId]!,
        forAll: forAllById[chatId]!,
      ),
    );
  }

  Future<({bool forAll})?> _showDeleteConfirmDialog(
    List<CachedChat> selected,
    _DeleteKind kind,
  ) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final count = selected.length;
    final single = count == 1 ? selected.first : null;

    String title;
    String body;
    String primaryLabel;
    switch (kind) {
      case _DeleteKind.personalLike:
        title = single != null
            ? l10n.chatListDeleteChatWith(single.title ?? '')
            : l10n.chatListDeleteChatsCount(count);
        body = l10n.chatListDeleteIrreversible;
        primaryLabel = count == 1
            ? l10n.chatInfoDeleteChatTitle
            : l10n.chatInfoDeleteChatConfirm;
      case _DeleteKind.ownerGroup:
        title = single != null
            ? l10n.chatListDeleteOwnedChat(single.title ?? '')
            : l10n.chatListDeleteGroupsForAll(count);
        body = single != null
            ? l10n.chatListDeleteOwnedChatBody
            : l10n.chatListDeleteCannotUndo;
        primaryLabel = count == 1
            ? l10n.chatListDeleteChatForAll
            : l10n.chatListDeleteForAll;
      case _DeleteKind.blocked:
        return Future.value(null);
    }

    final offerForAll =
        kind == _DeleteKind.personalLike && selected.any((c) => c.id != 0);
    var forAll = false;
    return showAppBottomSheet<({bool forAll})>(
      context: context,
      backgroundColor: cs.surfaceContainerHigh,
      shape: kSheetShape,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  body,
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
                ),
                if (offerForAll) ...[
                  const SizedBox(height: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setSheetState(() => forAll = !forAll),
                    child: Row(
                      children: [
                        Checkbox(
                          value: forAll,
                          onChanged: (v) =>
                              setSheetState(() => forAll = v ?? false),
                        ),
                        Text(
                          l10n.chatInfoClearHistoryForAll,
                          style: TextStyle(color: cs.onSurface, fontSize: 15),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                if (kind == _DeleteKind.ownerGroup && single != null) ...[
                  Container(
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Text(
                      l10n.channelDeleteTransfer,
                      style: TextStyle(
                        color: cs.onSurface.withValues(alpha: 0.4),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                GestureDetector(
                  onTap: () => Navigator.pop(ctx, (forAll: forAll)),
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cs.error,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Text(
                      primaryLabel,
                      style: TextStyle(
                        color: cs.onError,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _isInitialLoading = true;
  DateTime _storiesLockdownUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _folderWheelUntil = DateTime.fromMillisecondsSinceEpoch(0);

  bool _shouldBlockPositiveScroll() {
    if (_archivePull.revealed) return false;
    if (_pullRatio > 0 ||
        _storiesDockedOpen ||
        _storiesRevealController.isAnimating) {
      return true;
    }
    if (DateTime.now().isBefore(_storiesLockdownUntil)) {
      return true;
    }
    return false;
  }

  void _onArchiveModeChanged() {
    if (!mounted) return;
    _archivePull.hide();
    setState(() {});
  }

  void _onArchivePullChanged() {
    final revealed = _archivePull.revealed;
    if (revealed && !_archiveWasRevealed) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _settleRevealedArchive(),
      );
    }
    _archiveWasRevealed = revealed;
  }

  void _settleRevealedArchive() {
    if (!mounted || !_archivePull.revealed) return;
    final c = _activeChatScrollController();
    if (c == null || !c.hasClients) return;
    final top = c.position.minScrollExtent;
    if (c.position.pixels <= top) return;
    c.animateTo(
      top,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutQuint,
    );
  }

  bool get _archiveCanPull =>
      KometSettings.archiveOnPull.value &&
      !_archivePull.revealed &&
      _shouldShowArchiveEntry(_selectedFolderIndex) &&
      _storiesStagePassed;

  bool _archiveClaimsPull() =>
      _archivePull.claimsDrag(canPull: _archiveCanPull);

  bool get _storiesStagePassed =>
      !AppStories.current.value ||
      (_storiesDockedOpen && !_storiesRevealController.isAnimating);

  bool _allowStoriesPullOverscrollTop() {
    if (_archiveClaimsPull()) return true;
    if (_storiesFollowDrag) return false;
    return _storiesRevealAllowed();
  }

  bool _storiesRevealAllowed() {
    if (!AppStories.current.value) return false;
    if (_storiesDockedOpen ||
        _storiesRevealController.isAnimating ||
        _pullRatio > 0) {
      return true;
    }
    return _storiesOverscrollRevealArmed;
  }

  late AnimationController _shimmerController;

  @override
  void initState() {
    super.initState();
    if (!widget.forwardMode && !widget.archiveMode && !_shareMode) {
      ChatListScreen._root = this;
    }
    _initShare();
    _scheduleDayRollover();
    _fabController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _navPageAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
      value: 1.0,
    );
    if (ChatListScreen._root == this) {
      AppMainNavigationTabs.current.addListener(_onNavTabsChanged);
    }
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    _syncShimmer();

    _storiesRevealController =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 400),
          )
          ..addListener(_onStoriesRevealTick)
          ..addStatusListener(_onStoriesRevealStatus);

    _folderPageController = PageController();
    _syncFolderChatScrollControllers();

    _sessionState = api.state;
    _stateSub = api.stateStream.listen((state) {
      if (mounted) {
        setState(() {
          _sessionState = state;
        });
        _syncShimmer();
        if (state == SessionState.online) {
          _requestReload();
          _maybeLoadStories();
        }
      }
    });

    _loginSub = accountModule.loginStatusStream.listen((status) {
      if (status == LoginStatus.success) {
        _requestReload();
        _maybeLoadStories();
      }
    });
    chats.chatOrderRevision.addListener(_onChatsChanged);
    ContactCache.officialRevision.addListener(_onOfficialRevision);
    ArchivedChatsStore.instance.revision.addListener(_onArchivedChanged);
    ChatEncryptionStore.instance.revision.addListener(_onEncryptionChanged);
    E2eeService.instance.revision.addListener(_onEncryptionChanged);
    DraftStore.instance.revision.addListener(_onDraftsChanged);
    AppStories.current.addListener(_onStoriesEnabledChanged);
    storiesModule.storiesChanged.addListener(_onStoriesDataChanged);
    KometSettings.hideAllChatsFolder.addListener(_requestReload);
    KometSettings.archiveOnPull.addListener(_onArchiveModeChanged);
    _archivePull.addListener(_onArchivePullChanged);
    KometSettings.showHiddenChats.addListener(_requestReload);
    ContactsModule.revision.addListener(_requestReload);
    FoldersModule.revision.addListener(_requestReload);
    bannersModule.activeBanner.addListener(_onActiveInformerChanged);
    _maybeLoadStories();
    _typingSub = api.pushStream
        .where((p) => p.opcode == Opcode.notifTyping)
        .listen(_onTypingPush);
    _typingMsgSub = chats.messageEvents.listen(_onTypingMessageEvent);
    unawaited(_runReload());
  }

  void _onTypingPush(Packet packet) {
    final payload = packet.payload;
    if (payload is! Map) return;
    final chatId = payload['chatId'];
    final userId = payload['userId'];
    if (chatId is! int || userId is! int) return;
    if (userId == (_profile?.id ?? 0)) return;
    ChatActivityStore.instance.mark(
      chatId,
      userId,
      chatActivityFromType(payload['type']),
    );
  }

  void _onTypingMessageEvent(MessageEvent event) {
    if (event is MessageAddedEvent) {
      ChatActivityStore.instance.clearUser(
        event.chatId,
        event.message.senderId,
      );
    }
  }

  void _onDraftsChanged() {
    if (!mounted) return;
    _tilesRevision++;
    _requestReload();
  }

  void _onArchivedChanged() {
    if (mounted) _requestReload();
  }

  void _onEncryptionChanged() {
    if (mounted) setState(() => _tilesRevision++);
  }

  void _onStoriesEnabledChanged() {
    if (!mounted) return;
    if (!AppStories.current.value) {
      _storiesRevealController.stop();
      _pullRatio = 0;
      _storiesDockedOpen = false;
      _storiesAnimClosing = false;
      _storiesOverscrollRevealArmed = false;
    } else {
      _maybeLoadStories();
    }
    setState(() {});
  }

  void _onStoriesDataChanged() {
    if (mounted) setState(() {});
  }

  void _maybeLoadStories() {
    if (!AppStories.current.value) return;
    if (api.state != SessionState.online || !accountModule.isLoggedIn) return;
    unawaited(storiesModule.loadFeed());
  }

  StoryOwnerInfo? _selfOwnerInfo() {
    final p = _profile;
    if (p == null) return null;
    final name = [p.firstName, p.lastName]
        .where((s) => s != null && s.trim().isNotEmpty)
        .map((s) => s!.trim())
        .join(' ');
    return StoryOwnerInfo(
      name: name.isEmpty
          ? AppLocalizations.of(context)!.callParticipantYou
          : name,
      avatarUrl: p.baseUrl,
    );
  }

  Map<int, StoryOwnerInfo> _storyOwnerOverrides() {
    final me = _profile?.id;
    final self = _selfOwnerInfo();
    if (me == null || self == null) return const {};
    return {
      me: StoryOwnerInfo(
        name: AppLocalizations.of(context)!.chatListYourStory,
        avatarUrl: self.avatarUrl,
      ),
    };
  }

  StoryPreview? _storyPreviewFor(int ownerId) {
    if (!AppStories.current.value || ownerId == 0) return null;
    final preview = storiesModule.previewFor(ownerId);
    return (preview == null || preview.isEmpty) ? null : preview;
  }

  void _openStoriesForOwner(int ownerId, [Offset? origin]) {
    final index = storiesModule.previews.indexWhere(
      (p) => p.owner.ownerId == ownerId,
    );
    if (index < 0) return;
    Haptics.tap();
    _openStories(index, origin);
  }

  void _openStories(int index, [Offset? origin]) {
    final previews = storiesModule.previews;
    if (previews.isEmpty) return;
    openStoryViewer(
      context,
      previews: previews,
      initialIndex: index.clamp(0, previews.length - 1),
      ownerOverrides: _storyOwnerOverrides(),
      origin: origin,
    );
  }

  ModalRoute<Object?>? _route;

  void _onRoute(ModalRoute<Object?> route) {
    _route = route;
    if (route is PageRoute) appRouteObserver.subscribe(this, route);
  }

  @override
  void didPushNext() {
    _deferReloads = true;
  }

  @override
  void didPopNext() {
    _settleTimer?.cancel();
    _settleTimer = Timer(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      _deferReloads = false;
      if (_reloadQueued) {
        _reloadQueued = false;
        unawaited(_runReload());
      }
    });
    _scheduleInformerPresentation();
  }

  void _requestReload() {
    if (!mounted) return;
    if (_deferReloads || _reloadInFlight) {
      _reloadQueued = true;
      return;
    }
    unawaited(_runReload());
  }

  Future<void> _runReload() async {
    _reloadInFlight = true;
    try {
      await _reloadChatsAndFolders();
    } finally {
      _reloadInFlight = false;
      if (_reloadQueued && mounted && !_deferReloads) {
        _reloadQueued = false;
        unawaited(_runReload());
      }
    }
  }

  void _onChatsChanged() {
    _requestReload();
  }

  void _prefetchPeerOptions(List<CachedChat> items, int myId) {
    final peers = <int>[];
    for (final chat in items) {
      if (chat.type != 'DIALOG') continue;
      final peer = chat.participants.keys.firstWhere(
        (id) => id != myId,
        orElse: () => 0,
      );
      if (peer != 0) peers.add(peer);
    }
    OfficialOptions.requestAll(peers);
  }

  void _onOfficialRevision() {
    if (mounted) setState(() => _tilesRevision++);
  }

  Future<void> _reloadChatsAndFolders() async {
    final p = await AppDatabase.loadActiveProfile();
    if (p == null) {
      _syncFolderChatScrollControllersForCount(1);
      if (mounted) {
        setState(() {
          _folders = [];
          _selectedFolderId = null;
          _foldersListKnown = null;
          _isInitialLoading = false;
        });
        _syncShimmer();
      }
      return;
    }

    try {
      final ensureLoadedFuture = chats.ensureLoaded(p.id);
      final foldersFuture = FoldersModule.loadFolders(p.id);
      final foldersKnownFuture = FoldersModule.hasReceivedFoldersList(p.id);
      final contactsFuture = ContactsModule.getContacts(
        p.id,
        includeDeleted: true,
      );
      await ensureLoadedFuture;
      final loadedChats = chats.chatsSnapshot(
        includeHidden:
            widget.archiveMode || KometSettings.showHiddenChats.value,
      );
      final archivedIds = ArchivedChatsStore.instance.archivedChatIds(p.id);
      var archivedCount = 0;
      for (final c in loadedChats) {
        if (!archivedIds.contains(c.id)) continue;
        if (CloudStorageModule.isCloudStorageGroup(c)) continue;
        archivedCount++;
      }
      var folders = await foldersFuture;
      final foldersKnown = await foldersKnownFuture;
      final contactIds = (await contactsFuture).map((c) => c.id).toSet();

      if (widget.archiveMode) {
        folders = const [];
      } else {
        final hasRealFolders = folders.any(
          (f) => !FoldersModule.isAllChatsFolder(f),
        );
        if (KometSettings.hideAllChatsFolder.value && hasRealFolders) {
          folders = folders
              .where((f) => !FoldersModule.isAllChatsFolder(f))
              .toList();
        } else if (mounted &&
            !folders.any((f) => FoldersModule.isAllChatsFolder(f))) {
          final allChatsFolder = ChatFolder(
            id: FoldersModule.allChatsFolderId,
            title: AppLocalizations.of(context)!.chatListAllChatsFolder,
          );
          folders = [allChatsFolder, ...folders];
        }
      }

      final pageCount = folders.isEmpty ? 1 : folders.length;
      _syncFolderChatScrollControllersForCount(pageCount);

      final visibleChats = loadedChats
          .where((c) => !CloudStorageModule.isCloudStorageGroup(c))
          .toList();
      final filteredChats = visibleChats
          .where(
            (c) => widget.archiveMode
                ? archivedIds.contains(c.id)
                : !archivedIds.contains(c.id),
          )
          .toList();

      final newIds = filteredChats.map((c) => c.id.toString()).toSet();
      final entering = _didInitialChatLoad
          ? newIds.difference(_knownChatIds)
          : <String>{};
      _knownChatIds
        ..clear()
        ..addAll(newIds);
      _didInitialChatLoad = true;

      if (mounted) {
        setState(() {
          _profile = p;
          _chats = filteredChats;
          _chatsWithArchived = visibleChats;
          _archivedIds = archivedIds;
          _prefetchPeerOptions(visibleChats, p.id);
          _archivedCount = archivedCount;
          _contactIds = contactIds;
          _enteringChatIds = entering;
          _chatListMoves.value++;
          _folders = folders;
          _foldersListKnown = foldersKnown;
          if (_selectedFolderId != null &&
              !_folders.any((f) => f.id == _selectedFolderId)) {
            _selectedFolderId = null;
          }
          if (_folders.isNotEmpty) {
            final preferred = FoldersModule.preferredInitialFolderId(_folders);
            if (_selectedFolderId == null ||
                !_folders.any((f) => f.id == _selectedFolderId)) {
              _selectedFolderId = preferred;
            }
          } else {
            _selectedFolderId = null;
          }
          _isInitialLoading = false;
        });
        if (archivedCount == 0) _archivePull.hide();
        _chatListData.value++;
        _scheduleFolderWarmUp();
        _syncShimmer();
        _prefetchContactsForChats(loadedChats);
        unawaited(_prefetchPresenceForChats(loadedChats));
        unawaited(_prefetchMessagesForChats(filteredChats));
        if (widget.archiveMode) {
          if (filteredChats.isNotEmpty) {
            _archiveHadChats = true;
          } else if (_archiveHadChats) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) Navigator.of(context).maybePop();
            });
          }
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _jumpFolderPageToSelection();
          if (_enteringChatIds.isNotEmpty) _enteringChatIds = <String>{};
        });
      }
    } catch (_) {
      _syncFolderChatScrollControllersForCount(1);
      if (mounted) {
        setState(() {
          _folders = [];
          _selectedFolderId = null;
          _foldersListKnown = null;
          _isInitialLoading = false;
        });
        _syncShimmer();
      }
    } finally {
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _jumpFolderPageToSelection();
        });
      }
    }
  }

  bool get _showFoldersShimmer {
    if (_profile == null) return false;
    if (_foldersListKnown != false) return false;
    return _sessionState != SessionState.disconnected;
  }

  void _syncShimmer() {
    final needed = _isInitialLoading || _showFoldersShimmer;
    if (needed == _shimmerController.isAnimating) return;
    if (needed) {
      _shimmerController.repeat();
    } else {
      _shimmerController.stop();
    }
  }

  int get _folderPageCount => _folders.isEmpty ? 1 : _folders.length;

  int get _selectedFolderIndex {
    if (_folders.isEmpty) return 0;
    final i = _folders.indexWhere((f) => f.id == _selectedFolderId);
    if (i >= 0) return i;
    return 0;
  }

  int _folderIndexForId(String? id) {
    if (_folders.isEmpty) return 0;
    if (id == null) return 0;
    final i = _folders.indexWhere((f) => f.id == id);
    if (i >= 0) return i;
    final pref = FoldersModule.preferredInitialFolderId(_folders);
    if (pref != null) {
      final j = _folders.indexWhere((f) => f.id == pref);
      if (j >= 0) return j;
    }
    return 0;
  }

  bool _presencePrefetchRunning = false;
  bool _messagePrefetchRunning = false;

  // #***! прогревает MessageSessionCache для верхних чатов списка, чтобы
  // открытие чата, который пользователь ещё не заходил в этой сессии, было
  // таким же мгновенным, как повторное открытие — то же поведение, что и
  // у Telegram/TDLib, где last_message и последние сообщения топовых чатов
  // уже лежат в локальной БД до тапа, а не читаются с диска в момент клика.
  static const int _messagePrefetchTopN = 20;

  Future<void> _prefetchMessagesForChats(List<CachedChat> chats) async {
    if (_messagePrefetchRunning) return;
    final myId = _profile?.id;
    if (myId == null) return;
    final targets = chats
        .take(_messagePrefetchTopN)
        .where((c) => MessageSessionCache.get(myId, c.id) == null)
        .toList();
    if (targets.isEmpty) return;
    _messagePrefetchRunning = true;
    try {
      for (final target in targets) {
        if (!mounted) return;
        final rows = await AppDatabase.loadMessages(
          myId,
          target.id,
          limit: 20,
          onlyVisible: !KometSettings.viewDeleted.value,
        );
        if (rows.isEmpty) continue;
        final decoded = rows.reversed
            .map((r) => CachedMessage.fromDbRow(r))
            .toList();
        MessageSessionCache.save(myId, target.id, decoded, reachedStart: false);
      }
    } finally {
      _messagePrefetchRunning = false;
    }
  }

  Set<int> _dialogPeerIds(List<CachedChat> chats) {
    final myId = _profile?.id;
    final ids = <int>{};
    for (final chat in chats) {
      if (chat.type != 'DIALOG' || chat.id == 0) continue;
      for (final entry in chat.participants.entries) {
        if (entry.key != myId) {
          ids.add(entry.key);
          break;
        }
      }
    }
    return ids;
  }

  Future<void> _prefetchPresenceForChats(List<CachedChat> chats) async {
    if (_presencePrefetchRunning) return;
    if (_sessionState != SessionState.online) return;
    final ids = _dialogPeerIds(chats);
    if (ids.isEmpty) return;
    _presencePrefetchRunning = true;
    try {
      await PresenceFetch.ensureFor(ids);
    } finally {
      _presencePrefetchRunning = false;
    }
  }

  Future<void> _prefetchContactsForChats(List<CachedChat> chats) async {
    final myId = _profile?.id;
    final ids = _dialogPeerIds(chats);
    for (final chat in chats) {
      final senderId = chat.lastMsgSenderId;
      if (senderId != null && senderId != myId) ids.add(senderId);
    }
    ids.removeWhere((id) => ContactCache.get(id) != null);
    ids.removeAll(_inflightContactIds);
    if (ids.isEmpty) return;
    _inflightContactIds.addAll(ids);
    try {
      await messagesModule.ensureContactNames(ids);
    } finally {
      _inflightContactIds.removeAll(ids);
      if (ids.any((id) => ContactCache.get(id) != null)) {
        _scheduleContactRebuild();
      }
    }
  }

  void _scheduleDayRollover() {
    final now = DateTime.now();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    _dayRolloverTimer = Timer(nextMidnight.difference(now), () {
      if (!mounted) return;
      setState(() => _tilesRevision++);
      _scheduleDayRollover();
    });
  }

  void _scheduleContactRebuild() {
    if (!mounted) return;
    _contactRebuildTimer?.cancel();
    _contactRebuildTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      setState(() => _tilesRevision++);
    });
  }

  int? _pageChatsBaseKey;
  final Map<int, List<CachedChat>> _pageChatsCache = {};
  final Map<String, List<CachedChat>> _stablePageChats = {};

  static bool _sameChatOrder(List<CachedChat> a, List<CachedChat> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
      if (((a[i].favIndex ?? 0) > 0) != ((b[i].favIndex ?? 0) > 0)) {
        return false;
      }
    }
    return true;
  }

  List<CachedChat> _chatsForPageIndex(int pageIndex) {
    final baseKey = Object.hash(
      identityHashCode(_chats),
      identityHashCode(_chatsWithArchived),
      identityHashCode(_folders),
      identityHashCode(_contactIds),
    );
    if (_pageChatsBaseKey != baseKey) {
      _pageChatsBaseKey = baseKey;
      _pageChatsCache.clear();
    }
    final cached = _pageChatsCache[pageIndex];
    if (cached != null) return cached;

    List<CachedChat> base;
    if (_folders.isEmpty) {
      base = _chats;
    } else if (pageIndex < 0 || pageIndex >= _folders.length) {
      base = _chats;
    } else {
      final folder = _folders[pageIndex];
      final myId = _profile?.id ?? 0;
      base = FoldersModule.isAllChatsFolder(folder)
          ? _chats
          : FoldersModule.chatsForFolder(
              _chatsWithArchived,
              folder,
              myId: myId,
              contactIds: _contactIds,
              archivedIds: _archivedIds,
            );
    }
    final pinned = base.where((c) => (c.favIndex ?? 0) > 0).toList()
      ..sort((a, b) => a.favIndex!.compareTo(b.favIndex!));
    final regular = base.where((c) => (c.favIndex ?? 0) <= 0).toList();
    var result = [...pinned, ...regular];
    final stableKey = pageIndex < _folders.length ? _folders[pageIndex].id : '';
    final previous = _stablePageChats[stableKey];
    if (previous != null && _sameChatOrder(previous, result)) {
      result = previous;
    }
    _stablePageChats[stableKey] = result;
    _pageChatsCache[pageIndex] = result;
    return result;
  }

  void _syncFolderChatScrollControllers() {
    _syncFolderChatScrollControllersForCount(_folderPageCount);
  }

  void _syncFolderChatScrollControllersForCount(int n) {
    while (_folderChatScrollControllers.length < n) {
      final i = _folderChatScrollControllers.length;
      void fn() => _onFolderChatScrollAt(i);
      final c = DragInterceptScrollController(intercept: _consumeStoriesDrag);
      c.addListener(fn);
      _folderChatScrollControllers.add(c);
      _folderChatScrollListenerFns.add(fn);
    }
    while (_folderChatScrollControllers.length > n) {
      final c = _folderChatScrollControllers.removeLast();
      final fn = _folderChatScrollListenerFns.removeLast();
      c.removeListener(fn);
      c.dispose();
    }
  }

  bool _isChatScrollControllerActive(int index) {
    if (_folderPageCount <= 1) return index == 0;
    if (!_folderPageController.hasClients) {
      return index == _selectedFolderIndex;
    }
    final p = _folderPageController.page;
    if (p == null) return index == _selectedFolderIndex;
    final r = p.round().clamp(0, _folderPageCount - 1);
    return r == index;
  }

  void _onFolderChatScrollAt(int index) {
    if (!_isChatScrollControllerActive(index)) return;
    if (index < 0 || index >= _folderChatScrollControllers.length) return;
    final c = _folderChatScrollControllers[index];
    _applyChatScrollOffset(c);
  }

  void _applyChatScrollOffset(ScrollController c) {
    if (!c.hasClients) return;
    final double offset = c.offset;
    if (_isSelectionMode && !_shouldCollapseSearch && offset < 132) {
      _shouldCollapseSearch = true;
      _storiesUi.notify();
    }

    _archivePull.onScroll(offset, canPull: _archiveCanPull);
    if (offset < 0) {
      if (_archivePull.pulling || _storiesFollowDrag) return;
      if (!_allowStoriesPullOverscrollTop()) {
        return;
      }
      final dragRatio = (offset.abs() / 80.0).clamp(0.0, 1.0);
      if (_storiesRevealController.isAnimating) {
        return;
      }
      if (!_storiesDockedOpen && offset.abs() >= _kStoriesPullTriggerPx) {
        _startStoriesAutoReveal(dragRatio);
      } else if (!_storiesDockedOpen) {
        if (dragRatio != _pullRatio) {
          _pullRatio = dragRatio;
          _storiesUi.notify();
        }
      }
    } else {
      if (_storiesDockedOpen &&
          offset > 12 &&
          DateTime.now().isAfter(_storiesRevealLayoutSettleUntil)) {
        _startStoriesAutoClose();
      }
      if (_storiesDockedOpen || _storiesRevealController.isAnimating) {
        return;
      }
      final disarm = offset > 3 && _storiesOverscrollRevealArmed;
      final clearPull = _pullRatio > 0 && !_storiesFollowDrag;
      if (disarm || clearPull) {
        if (disarm) _storiesOverscrollRevealArmed = false;
        if (clearPull) _pullRatio = 0.0;
        _storiesUi.notify();
      }
    }
  }

  ScrollController? _activeChatScrollController() {
    if (_folderChatScrollControllers.isEmpty) return null;
    if (!_folderPageController.hasClients) {
      return _folderChatScrollControllers.first;
    }
    final p = _folderPageController.page;
    final i = (p != null ? p.round() : _selectedFolderIndex).clamp(
      0,
      _folderChatScrollControllers.length - 1,
    );
    return _folderChatScrollControllers[i];
  }

  void _jumpFolderPageToSelection() {
    if (!_folderPageController.hasClients) return;
    final target = _folderIndexForId(_selectedFolderId);
    final current = _folderPageController.page?.round();
    if (current != target) {
      _folderPageController.jumpToPage(target);
    }
  }

  String _formatTime(int? timestamp) {
    if (timestamp == null || timestamp == 0) return '';
    return formatChatListStamp(
      AppLocalizations.of(context)!,
      DateTime.fromMillisecondsSinceEpoch(timestamp),
    );
  }

  void _onStoriesRevealTick() {
    if (!mounted) return;
    final t = Curves.easeOutCubic.transform(_storiesRevealController.value);
    if (_storiesAnimClosing) {
      _pullRatio = _closeAnimBegin * (1.0 - t);
    } else {
      _pullRatio = _revealAnimBegin + (1.0 - _revealAnimBegin) * t;
    }
    _storiesUi.notify();
  }

  void _onStoriesRevealStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.completed) {
      if (_storiesAnimClosing) {
        _pullRatio = 0.0;
        _storiesDockedOpen = false;
        _storiesAnimClosing = false;
        _storiesOverscrollRevealArmed = true;
      } else {
        _pullRatio = 1.0;
        _storiesDockedOpen = true;
        _storiesRevealLayoutSettleUntil = DateTime.now().add(
          const Duration(milliseconds: 520),
        );
      }
      _storiesUi.notify();
    }
  }

  void _startStoriesAutoReveal(double suggestedFrom) {
    if (_storiesRevealController.isAnimating && !_storiesAnimClosing) return;
    if (_storiesDockedOpen) return;
    _storiesRevealController.stop();
    _storiesAnimClosing = false;
    final from = max(_pullRatio, suggestedFrom.clamp(0.0, 1.0));
    if (from >= 1.0) {
      _pullRatio = 1.0;
      _storiesDockedOpen = true;
      _storiesUi.notify();
      _storiesRevealLayoutSettleUntil = DateTime.now().add(
        const Duration(milliseconds: 520),
      );
      return;
    }
    _revealAnimBegin = from;
    _storiesRevealController.duration = Duration(
      milliseconds: (260 + 240 * (1.0 - from)).round(),
    );
    _storiesRevealController.reset();
    _storiesRevealController.forward(from: 0);
  }

  bool get _storiesFollowDrag =>
      AppStories.current.value &&
      _currentNavIndex == 0 &&
      !widget.forwardMode &&
      !widget.archiveMode &&
      !_shareMode &&
      !_isSelectionMode;

  double _consumeStoriesDrag(ScrollMetrics position, double offset) {
    if (!_storiesFollowDrag || _storiesRevealController.isAnimating) return 0;
    if (_archivePull.pulling) return 0;
    if (position.pixels > position.minScrollExtent + 0.5) return 0;
    final wanted = _pullRatio + offset / _kStoriesRowExtent;
    final next = wanted.clamp(0.0, 1.0);
    if (next == _pullRatio) return 0;
    final consumed = next == wanted
        ? offset
        : (next - _pullRatio) * _kStoriesRowExtent;
    _storiesDragDirection = consumed > 0 ? 1 : -1;
    _pullRatio = next;
    final docked = next >= 1;
    if (docked != _storiesDockedOpen) {
      _storiesDockedOpen = docked;
      if (docked) {
        _storiesRevealLayoutSettleUntil = DateTime.now().add(
          const Duration(milliseconds: 520),
        );
      }
    }
    _storiesUi.notify();
    return consumed;
  }

  void _settleStoriesDrag() {
    final direction = _storiesDragDirection;
    _storiesDragDirection = 0;
    if (direction == 0 || _storiesRevealController.isAnimating) return;
    final ratio = _pullRatio;
    if (ratio <= 0 || ratio >= 1) return;
    final open = direction > 0 ? ratio > 0.2 : ratio > 0.8;
    if (open) {
      _startStoriesAutoReveal(ratio);
    } else {
      _startStoriesAutoClose(lockdown: false);
    }
  }

  void _startStoriesAutoClose({bool lockdown = true}) {
    if (_pullRatio <= 0 &&
        !_storiesDockedOpen &&
        !_storiesRevealController.isAnimating) {
      return;
    }
    if (_storiesAnimClosing && _storiesRevealController.isAnimating) return;
    if (lockdown) {
      _storiesLockdownUntil = DateTime.now().add(
        const Duration(milliseconds: 800),
      );
    }
    _storiesRevealController.stop();
    _storiesAnimClosing = true;
    final from = _pullRatio.clamp(0.0, 1.0);
    if (from <= 0) {
      _pullRatio = 0.0;
      _storiesDockedOpen = false;
      _storiesAnimClosing = false;
      _storiesOverscrollRevealArmed = true;
      _storiesUi.notify();
      return;
    }
    _closeAnimBegin = from;
    _storiesRevealController.duration = Duration(
      milliseconds: (260 + 240 * from).round(),
    );
    _storiesRevealController.reset();
    _storiesRevealController.forward(from: 0);
  }

  bool _handleStoriesScrollNotification(ScrollNotification n) {
    if (_currentNavIndex != 0) return false;

    if (n is ScrollEndNotification) {
      if (n.metrics.pixels <= 0.5) {
        _storiesOverscrollRevealArmed = true;
        _storiesUi.notify();
      }
      return false;
    }

    if (n is OverscrollNotification && n.overscroll > 0) {
      if ((_storiesDockedOpen ||
              _storiesRevealController.isAnimating ||
              _pullRatio > 0) &&
          !_storiesAnimClosing &&
          DateTime.now().isAfter(_storiesRevealLayoutSettleUntil)) {
        _startStoriesAutoClose();
      }
      return false;
    }

    if (n is! ScrollUpdateNotification) return false;
    if (!_storiesDockedOpen || _storiesRevealController.isAnimating) {
      return false;
    }
    if (!DateTime.now().isAfter(_storiesRevealLayoutSettleUntil)) {
      return false;
    }
    if (n.dragDetails == null) {
      return false;
    }
    final m = n.metrics;
    if (m.axis != Axis.vertical) return false;
    if (m.pixels > m.minScrollExtent + 1.0) return false;
    final d = n.scrollDelta;
    if (d == null || d <= 0) return false;
    _startStoriesAutoClose();
    return false;
  }

  @override
  void dispose() {
    if (ChatListScreen._root == this) ChatListScreen._root = null;
    _shareCaption?.dispose();
    appRouteObserver.unsubscribe(this);
    _settleTimer?.cancel();
    chats.chatOrderRevision.removeListener(_onChatsChanged);
    ContactCache.officialRevision.removeListener(_onOfficialRevision);
    ArchivedChatsStore.instance.revision.removeListener(_onArchivedChanged);
    ChatEncryptionStore.instance.revision.removeListener(_onEncryptionChanged);
    E2eeService.instance.revision.removeListener(_onEncryptionChanged);
    DraftStore.instance.revision.removeListener(_onDraftsChanged);
    AppStories.current.removeListener(_onStoriesEnabledChanged);
    storiesModule.storiesChanged.removeListener(_onStoriesDataChanged);
    KometSettings.hideAllChatsFolder.removeListener(_requestReload);
    KometSettings.archiveOnPull.removeListener(_onArchiveModeChanged);
    _archivePull.removeListener(_onArchivePullChanged);
    _archiveWheel.dispose();
    _archivePull.dispose();
    _selectedFolder.dispose();
    _chatListData.dispose();
    _chatListMoves.dispose();
    KometSettings.showHiddenChats.removeListener(_requestReload);
    ContactsModule.revision.removeListener(_requestReload);
    FoldersModule.revision.removeListener(_requestReload);
    bannersModule.activeBanner.removeListener(_onActiveInformerChanged);
    _loginSub?.cancel();
    _stateSub?.cancel();
    _typingSub?.cancel();
    _typingMsgSub?.cancel();
    _fabController.dispose();
    AppMainNavigationTabs.current.removeListener(_onNavTabsChanged);
    _navPageAnimController.dispose();
    _storiesRevealController
      ..removeListener(_onStoriesRevealTick)
      ..removeStatusListener(_onStoriesRevealStatus)
      ..dispose();
    _shimmerController.dispose();
    _folderPageController.dispose();
    _folderStripScrollController.dispose();
    while (_folderChatScrollControllers.isNotEmpty) {
      final c = _folderChatScrollControllers.removeLast();
      final fn = _folderChatScrollListenerFns.removeLast();
      c.removeListener(fn);
      c.dispose();
    }
    _contactRebuildTimer?.cancel();
    _dayRolloverTimer?.cancel();
    _storiesUi.dispose();
    _navDragDx.dispose();
    super.dispose();
  }

  double _effectivePageNavRowT(PillNavGeometry geometry, List<int> indices) {
    if (_navDragging) {
      final left = _navDragBaseLeft + _navDragDx.value;
      return ((left - 4) / geometry.inactiveWidth).clamp(
        0.0,
        (indices.length - 1).toDouble(),
      );
    }
    if (_navPageAnimController.isAnimating) {
      final t = Curves.easeOutCubic.transform(_navPageAnimController.value);
      return ui.lerpDouble(_navPageAnimStart, _navPageAnimEnd, t)!;
    }
    return max(0, indices.indexOf(_currentNavIndex)).toDouble();
  }

  double _navPageShift(int index, double position) {
    final from = _navPageAnimStart.round();
    final to = _navPageAnimEnd.round();
    final skipsTabs =
        !_navDragging &&
        _navPageAnimController.isAnimating &&
        (to - from).abs() > 1;
    if (!skipsTabs) return index - position;
    final progress =
        ((position - _navPageAnimStart) /
                (_navPageAnimEnd - _navPageAnimStart))
            .clamp(0.0, 1.0);
    final direction = (to - from).sign.toDouble();
    if (index == from) return -progress * direction;
    if (index == to) return (1 - progress) * direction;
    return index < from ? -2.0 : 2.0;
  }

  void _onNavTabsChanged() {
    final visible = AppMainNavigationTabs.current.value.visibleIndices();
    final selected = visible.contains(_currentNavIndex) ? _currentNavIndex : 0;
    _snapNavTab(selected, visible);
    if (selected == 0) _scheduleInformerPresentation();
  }

  void _snapNavTab(int index, List<int> indices) {
    _navPageAnimController.stop();
    setState(() {
      _currentNavIndex = index;
      _navDragging = false;
      _navPageAnimStart = _navPageAnimEnd = indices.indexOf(index).toDouble();
    });
    _navPageAnimController.value = 1.0;
    _navDragDx.value = 0;
    if (ChatListScreen._root == this) activeNavTab.value = index;
  }

  void _onNavTabSelected(int index) {
    if (index == _currentNavIndex && !_navPageAnimController.isAnimating) {
      return;
    }
    Haptics.selection();
    final previous = _visibleNavIndices;
    final next = AppMainNavigationTabs.current.value.visibleIndices(
      including: index,
    );
    if (_navDragging || !listEquals(previous, next)) {
      _snapNavTab(index, next);
    } else {
      double fromT;
      if (_navPageAnimController.isAnimating) {
        final t = Curves.easeOutCubic.transform(_navPageAnimController.value);
        fromT = ui.lerpDouble(_navPageAnimStart, _navPageAnimEnd, t)!;
      } else {
        fromT = previous.indexOf(_currentNavIndex).toDouble();
      }
      _navPageAnimStart = fromT;
      _navPageAnimEnd = next.indexOf(index).toDouble();
      setState(() => _currentNavIndex = index);
      activeNavTab.value = index;
      if (AppMotion.enabled.value) {
        _navPageAnimController.forward(from: 0);
      } else {
        _navPageAnimController.value = 1.0;
      }
    }
    if (index == 0) _scheduleInformerPresentation();
  }

  void _toggleFab() {
    Haptics.tap();
    setState(() {
      _isFabOpen = !_isFabOpen;
      if (_isFabOpen) {
        _fabController.forward();
      } else {
        _fabController.reverse();
      }
    });
  }

  void _markInformerPresented(InformerBanner banner) {
    if (widget.forwardMode || widget.archiveMode || _currentNavIndex != 0) {
      return;
    }
    final route = _route;
    if (route != null && !route.isCurrent) return;
    if (_presentedInformerId == banner.id) return;
    if (bannersModule.activeBanner.value?.id != banner.id) return;
    _presentedInformerId = banner.id;
    unawaited(_persistInformerPresentation(banner));
  }

  Future<void> _persistInformerPresentation(InformerBanner banner) async {
    try {
      await bannersModule.markShown(banner);
    } catch (_) {}
  }

  void _onActiveInformerChanged() {
    if (bannersModule.activeBanner.value == null) {
      _presentedInformerId = null;
      return;
    }
    _scheduleInformerPresentation();
  }

  void _scheduleInformerPresentation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final banner = bannersModule.activeBanner.value;
      if (banner != null) _markInformerPresented(banner);
    });
  }

  Future<void> _closeInformer(InformerBanner banner) async {
    Haptics.tap();
    try {
      await bannersModule.close(banner);
    } catch (_) {
      bannersModule.refresh();
    }
  }

  Future<void> _openInformer(InformerBanner banner) async {
    Haptics.tap();
    try {
      await bannersModule.markClicked(banner);
    } catch (_) {
      bannersModule.refresh();
    }
    if (!mounted) return;

    final url = banner.url?.trim();
    if (url != null && url.isNotEmpty) {
      await openExternalUrl(context, url);
      return;
    }
    if (!banner.isUpdate || !BuildProfile.selfUpdate) return;

    final result = await UpdateChecker.checkNow();
    if (!mounted) return;
    switch (result.status) {
      case UpdateCheckStatus.updateAvailable:
        await showUpdateDialog(context, result.update!);
        return;
      case UpdateCheckStatus.upToDate:
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.updateUpToDate,
        );
        return;
      case UpdateCheckStatus.failed:
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.updateCheckFailed,
        );
        return;
    }
  }

  Future<void> _openWhatsNew(String version) {
    Haptics.tap();
    return showWhatsNewSheet(context, version);
  }

  Widget _buildWhatsNewBanner(String version) {
    final l10n = AppLocalizations.of(context)!;
    final banner = InformerBanner(
      id: 'whats-new-$version',
      title: l10n.whatsNewBannerTitle(version),
      description: l10n.whatsNewBannerSubtitle,
    );
    return InformerBannerTile(
      key: ValueKey(banner.id),
      banner: banner,
      onTap: () => unawaited(_openWhatsNew(version)),
      onClose: () => unawaited(WhatsNew.dismiss()),
    );
  }

  Widget _buildInformerBanner() {
    return ValueListenableBuilder<String?>(
      valueListenable: WhatsNew.pendingVersion,
      builder: (context, whatsNew, _) =>
          ValueListenableBuilder<InformerBanner?>(
            valueListenable: bannersModule.activeBanner,
            builder: (context, banner, _) {
              return ClipRect(
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: whatsNew != null
                      ? _buildWhatsNewBanner(whatsNew)
                      : banner == null
                      ? const SizedBox(width: double.infinity)
                      : InformerBannerTile(
                          key: ValueKey(banner.id),
                          banner: banner,
                          animojiLoader: animojiModule.fetchById,
                          note: AppLocalizations.of(
                            context,
                          )!.informerBannerServerNote,
                          onPresented: _markInformerPresented,
                          onTap: banner.isClickable
                              ? () => unawaited(_openInformer(banner))
                              : null,
                          onClose: banner.hidesCloseButton
                              ? null
                              : () => unawaited(_closeInformer(banner)),
                        ),
                ),
              );
            },
          ),
    );
  }

  Widget _buildPinnedChatsHeader(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      color: cs.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(
            height: 0,
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: 220,
              maxHeight: 220,
              child: SeasonalSnowLayer(
                flakeCount: 12,
                seed: 1203,
                opacity: 0.72,
              ),
            ),
          ),
          ListenableBuilder(
            listenable: _storiesUi,
            builder: (context, _) => ClipRect(
              clipBehavior: Clip.hardEdge,
              child: AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _shouldCollapseSearch
                    ? const SizedBox(width: double.infinity, height: 52)
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 6, 20, 3),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      if (_shareMode)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            right: 4,
                                          ),
                                          child: IconButton(
                                            key: const ValueKey('share-back'),
                                            visualDensity:
                                                VisualDensity.compact,
                                            icon: Icon(
                                              Symbols.arrow_back,
                                              color: cs.onSurface,
                                              weight: 500,
                                            ),
                                            onPressed: () => Navigator.of(
                                              context,
                                            ).maybePop(),
                                          ),
                                        ),
                                      if (AppStories.current.value &&
                                          !_shareMode &&
                                          _pullRatio < 0.8 &&
                                          storiesModule.hasAny)
                                        Opacity(
                                          opacity: 1.0 - _pullRatio,
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () => _openStories(0),
                                            child: SizedBox(
                                              width:
                                                  (FoldedStoryStack.widthFor(
                                                        storiesModule
                                                            .previews
                                                            .length,
                                                      ) +
                                                      8) *
                                                  (1.0 - _pullRatio),
                                              height:
                                                  FoldedStoryStack.outerSize,
                                              child: OverflowBox(
                                                alignment: Alignment.centerLeft,
                                                maxWidth:
                                                    FoldedStoryStack.widthFor(
                                                      storiesModule
                                                          .previews
                                                          .length,
                                                    ),
                                                child: FoldedStoryStack(
                                                  previews:
                                                      storiesModule.previews,
                                                  opacity: 1.0 - _pullRatio,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      Flexible(
                                        child: Text(
                                          _picksRecipients &&
                                                  _selectedChats.isNotEmpty
                                              ? AppLocalizations.of(
                                                  context,
                                                )!.chatListRecipientsCount(
                                                  _selectedChats.length,
                                                )
                                              : connectionStatusLabel(
                                                      AppLocalizations.of(
                                                        context,
                                                      )!,
                                                      _sessionState,
                                                    ) ??
                                                    (_profile?.firstName ??
                                                        AppLocalizations.of(
                                                          context,
                                                        )!.hubChatTileTitle),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: cs.onSurface,
                                            fontSize: 20,
                                            fontWeight: FontWeight.w600,
                                            fontFamily: displayFontOf(context),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!widget.forwardMode &&
                                        !widget.archiveMode &&
                                        !_shareMode)
                                      const _LockNowButton(),
                                    PopupMenuButton<int>(
                                      icon: Icon(
                                        Symbols.more_vert,
                                        color: cs.outline,
                                        weight: 400,
                                      ),
                                      offset: const Offset(0, 48),
                                      elevation: 4,
                                      color: cs.surfaceContainerHigh,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      onSelected: _onOverflowMenuSelected,
                                      itemBuilder: (context) => [
                                        _buildPopupMenuItem(
                                          1,
                                          AppLocalizations.of(
                                            context,
                                          )!.chatListSavedMessages,
                                          Symbols.bookmark,
                                        ),
                                        _buildPopupMenuItem(
                                          2,
                                          AppLocalizations.of(
                                            context,
                                          )!.chatListReadAll,
                                          Symbols.done_all,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (AppStories.current.value)
                            SizedBox(
                              height: _kStoriesRowExtent * _pullRatio,
                              child: Opacity(
                                opacity: _pullRatio,
                                child: _buildStoriesRow(),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 3, 20, 8),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: (widget.forwardMode || _shareMode)
                                  ? null
                                  : _openSearch,
                              child: GlossyPill(
                                color: cs.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(50),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                depth: 6,
                                child: SizedBox(
                                  height: 44,
                                  child: Row(
                                    children: [
                                      Icon(
                                        Symbols.search,
                                        color: cs.outline,
                                        size: 20,
                                        weight: 400,
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        widget.forwardMode
                                            ? AppLocalizations.of(
                                                context,
                                              )!.chatListForwardingHint
                                            : AppLocalizations.of(
                                                context,
                                              )!.chatInfoMembersSearchHint,
                                        style: TextStyle(
                                          color: cs.outline,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
          if (_folders.length > 1)
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              height: 34,
              color: cs.surface,
              child: _showFoldersShimmer
                  ? FolderStripShimmer(shimmer: _shimmerController)
                  : ListenableBuilder(
                      listenable: _folderStripChanges,
                      builder: (context, _) => LayoutBuilder(
                        builder: (context, constraints) =>
                            _buildFolderStrip(constraints.maxWidth),
                      ),
                    ),
            ),
          if (!widget.forwardMode)
            const MediaPlaybackPill(margin: EdgeInsets.fromLTRB(20, 6, 20, 2)),
          if (!widget.forwardMode) _buildInformerBanner(),
        ],
      ),
    );
  }

  Object get _tileContextKey => Object.hash(
    _contextKey,
    _profileKey,
    _tilesRevision,
    _isSelectionMode,
    _forwardPicking,
    storiesModule.storiesChanged.value,
  );

  final Map<int, Map<int, ({Object key, Widget tile})>> _tileCache = {};

  Widget _chatTile(int pageIndex, CachedChat baseChat) {
    final id = baseChat.id;
    final key = Object.hash(
      _tileContextKey,
      _selectedChats.contains(id.toString()),
    );
    final cache = _tileCache.putIfAbsent(pageIndex, () => {});
    final cached = cache[id];
    if (cached != null && cached.key == key) return cached.tile;
    final tile = ValueListenableBuilder<CachedChat>(
      key: ValueKey('chat_$id'),
      valueListenable: chats.chatListenable(baseChat),
      builder: (context, chat, _) => _chatTileContent(context, chat),
    );
    cache[id] = (key: key, tile: tile);
    return tile;
  }

  Widget _chatTileContent(BuildContext context, CachedChat chat) {
    final isPinned = (chat.favIndex ?? 0) > 0;

    if (chat.type.isNotEmpty && chat.type == "DIALOG" && chat.id != 0) {
      int secondId = _profile?.id ?? 0;
      for (final entry in chat.participants.entries) {
        if (entry.key != _profile?.id) {
          secondId = entry.key;
          break;
        }
      }
      final name = ContactCache.get(secondId) ?? chat.title;
      final avatar = ContactCache.getAvatar(secondId) ?? chat.iconUrl;
      final isVerified = ContactCache.isOfficial(secondId) || chat.isOfficial;

      final isPlaceholder = chat.isLastMsgDeleted;
      final previewText = isPlaceholder
          ? AppLocalizations.of(context)!.chatListOpenToLoad
          : (chat.lastMsgTextOneLine ?? '');
      return _animateChatTile(
        chat.id.toString(),
        _buildChatItem(
          chat.id.toString(),
          name ?? AppLocalizations.of(context)!.msgActionsReadByUnknownUser,
          previewText,
          _formatTime(chat.lastMsgTime),
          avatar ?? "",
          presenceUserId: secondId,
          unreadCount: chat.unreadCount,
          hasMention: chat.hasUnreadMention,
          isMuted: chat.isMuted,
          isVerified: isVerified,
          isPinned: isPinned,
          chatType: "DIALOG",
          messageItalic: isPlaceholder,
          draft: _draftFor(chat.id),
          ownStatus: _ownStatusFor(chat, isPlaceholder),
          ownRead: chat.lastMsgReadByOthers,
          messageRanges: isPlaceholder ? const [] : chat.lastMsgFormatRanges,
          previewMessageId: isPlaceholder ? null : chat.lastMsgId,
          previewCipherText: isPlaceholder ? null : chat.lastMsgTextOneLine,
          previewMedia: isPlaceholder ? null : chat.lastMsgMedia,
          titleIcon: chatKindIcon(
            'DIALOG',
            isBot: _isBotDialog(secondId, chat),
          ),
          hasMiniApp: _hasMiniApp(secondId, chat),
          hasCall: chat.activeCall != null,
        ),
      );
    } else {
      final isPlaceholder = chat.isLastMsgDeleted;
      final isSavedWelcome =
          chat.id == 0 && chat.lastMsgText == _savedWelcomeKey;
      final sender = chat.lastMsgSenderId != null
          ? ContactCache.get(chat.lastMsgSenderId!)
          : null;

      final senderPrefix =
          !isPlaceholder && sender?.isNotEmpty == true && chat.id != 0
          ? "$sender: "
          : "";
      final body = isPlaceholder
          ? AppLocalizations.of(context)!.chatListOpenToLoad
          : isSavedWelcome
          ? AppLocalizations.of(context)!.savedMessagesEmptyPreview
          : (chat.lastMsgTextOneLine ?? '');

      return _animateChatTile(
        chat.id.toString(),
        _buildChatItem(
          chat.id.toString(),
          chat.id == 0
              ? AppLocalizations.of(context)!.chatListSavedMessages
              : chat.title ?? AppLocalizations.of(context)!.hubChatTileTitle,
          body,
          _formatTime(chat.lastMsgTime),
          (chat.iconUrl != null && chat.iconUrl!.isNotEmpty)
              ? chat.iconUrl!
              : '',
          unreadCount: chat.unreadCount,
          hasMention: chat.hasUnreadMention,
          isMuted: chat.isMuted,
          isVerified: chat.isOfficial,
          isPinned: isPinned,
          chatType: chat.type,
          messageItalic: isPlaceholder || isSavedWelcome,
          draft: chat.id == 0 ? null : _draftFor(chat.id),
          ownStatus: _ownStatusFor(chat, isPlaceholder),
          ownRead: chat.lastMsgReadByOthers,
          messageRanges: isPlaceholder || isSavedWelcome
              ? const []
              : chat.lastMsgFormatRanges,
          previewMessageId: isPlaceholder ? null : chat.lastMsgId,
          previewPrefix: senderPrefix,
          previewCipherText: isPlaceholder || isSavedWelcome
              ? null
              : chat.lastMsgText,
          previewMedia: isPlaceholder ? null : chat.lastMsgMedia,
          titleIcon: chat.id == 0
              ? null
              : chatKindIcon(chat.type, isBot: false),
          hasCall: chat.activeCall != null,
        ),
      );
    }
  }

  Widget _buildFolderChatPage(int pageIndex) {
    final pageChats = _chatsForPageIndex(pageIndex);
    final sc = _folderChatScrollControllers[pageIndex];
    final cs = Theme.of(context).colorScheme;
    final pinnedCount = _isInitialLoading
        ? 0
        : pageChats.where((c) => (c.favIndex ?? 0) > 0).length;
    final hasSeparator = pinnedCount > 0 && pinnedCount < pageChats.length;
    final totalItems = _isInitialLoading
        ? 10
        : pageChats.length + (hasSeparator ? 1 : 0);
    final idToIndex = <String, int>{
      for (var i = 0; i < pageChats.length; i++) pageChats[i].id.toString(): i,
    };
    final showArchive = _shouldShowArchiveEntry(pageIndex);
    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification n) {
        if (_currentNavIndex != 0) return false;
        if (!_folderPageController.hasClients) {
          if (pageIndex != _selectedFolderIndex) return false;
        } else {
          final p = _folderPageController.page;
          if (p == null) {
            if (pageIndex != _selectedFolderIndex) return false;
          } else {
            final r = p.round().clamp(0, _folderPageCount - 1);
            if (r != pageIndex) return false;
          }
        }
        return _handleStoriesScrollNotification(n);
      },
      child: CustomScrollView(
        controller: sc,
        physics: _StoriesScrollPhysics(
          blockPositive: _shouldBlockPositiveScroll,
          allowPullOverscrollTop: _allowStoriesPullOverscrollTop,
          archiveClaimsPull: _archiveClaimsPull,
          archivePullBase: () => _archivePull.pullBase,
          parent: const AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          if (showArchive && KometSettings.archiveOnPull.value)
            SliverArchivePull(
              controller: _archivePull,
              child: ArchivePullCell(
                controller: _archivePull,
                pullLabel: AppLocalizations.of(context)!.chatListArchivePull,
                releaseLabel: AppLocalizations.of(
                  context,
                )!.chatListArchiveRelease,
                rowBuilder: (avatarVisible) => _buildArchiveEntry(
                  cs,
                  accent: true,
                  avatarVisible: avatarVisible,
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 8)),
          if (showArchive && !KometSettings.archiveOnPull.value)
            SliverToBoxAdapter(child: _buildArchiveEntry(cs)),
          if (pageChats.isEmpty && !_isInitialLoading)
            SliverFillRemaining(
              child: Center(
                child: Text(
                  AppLocalizations.of(context)!.chatListEmpty,
                  style: TextStyle(
                    color: cs.onSurface.withValues(alpha: 0.6),
                    fontSize: 16,
                  ),
                ),
              ),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  if (_isInitialLoading) {
                    return ChatShimmerTile(shimmer: _shimmerController);
                  }

                  if (hasSeparator && index == pinnedCount) {
                    return Padding(
                      key: const ValueKey('pinned_divider'),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Divider(
                        height: 1,
                        thickness: 0.5,
                        color: cs.outlineVariant.withValues(alpha: 0.5),
                      ),
                    );
                  }

                  final chatIndex = hasSeparator && index > pinnedCount
                      ? index - 1
                      : index;
                  return _chatTile(pageIndex, pageChats[chatIndex]);
                },
                childCount: totalItems,
                findChildIndexCallback: (Key key) {
                  if (key is! ValueKey<String>) return null;
                  final v = key.value;
                  if (!v.startsWith('chat_')) return null;
                  final idx = idToIndex[v.substring(5)];
                  if (idx == null) return null;
                  return hasSeparator && idx >= pinnedCount ? idx + 1 : idx;
                },
              ),
            ),
          ValueListenableBuilder<BottomNavigationStyle>(
            valueListenable: AppBottomNavigationStyle.current,
            builder: (context, style, _) {
              final compact = style == BottomNavigationStyle.compact;
              final keyboardVisible =
                  MediaQuery.viewInsetsOf(context).bottom > 0;
              final bottom = compact && keyboardVisible
                  ? 12.0
                  : MediaQuery.viewPaddingOf(context).bottom +
                        (compact
                            ? CompactBottomNavigationBar.contentHeight(
                                    context,
                                  ) +
                                  12
                            : 100);
              return SliverPadding(padding: EdgeInsets.only(bottom: bottom));
            },
          ),
        ],
      ),
    );
  }

  Widget _buildChatsTabBody(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _storiesLockdownUntil = DateTime.fromMillisecondsSinceEpoch(0);
        _archivePull.pointerDown(event);
      },
      onPointerUp: _onChatsPointerReleased,
      onPointerCancel: _onChatsPointerReleased,
      onPointerPanZoomStart: _archivePull.pointerDown,
      onPointerPanZoomEnd: _onChatsPointerReleased,
      onPointerHover: _archivePull.pointerHover,
      onPointerSignal: _onChatsPointerSignal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _chatsHeader(context),
          Expanded(
            child: NotificationListener<ScrollEndNotification>(
              onNotification: (n) {
                if (n.depth == 0) _refreshNearFolderPages();
                return false;
              },
              child: ValueListenableBuilder<bool>(
                valueListenable: _archiveWheel.active,
                builder: (context, wheelPulling, child) =>
                    IgnorePointer(ignoring: wheelPulling, child: child),
                child: _chatsPager(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onChatsPointerReleased(PointerEvent event) {
    _archivePull.pointerUp(event);
    if (!_archivePull.touching) _settleStoriesDrag();
  }

  void _onFolderStripPointerSignal(PointerSignalEvent signal) {
    if (signal is! PointerScrollEvent) return;
    final dy = signal.scrollDelta.dy;
    if (dy == 0) return;
    _folderWheelUntil = DateTime.now().add(
      const Duration(milliseconds: 120),
    );
    scrollHorizontallyWithWheel(_folderStripScrollController, signal);
  }

  void _onChatsPointerSignal(PointerSignalEvent signal) {
    if (signal is! PointerScrollEvent) return;
    if (DateTime.now().isBefore(_folderWheelUntil)) {
      GestureBinding.instance.pointerSignalResolver.register(signal, (_) {});
      return;
    }
    final dy = signal.scrollDelta.dy;
    if (_archiveWheel.active.value) {
      GestureBinding.instance.pointerSignalResolver.register(signal, (_) {});
      _archiveWheel.add(-dy);
      return;
    }
    if (_shouldBlockPositiveScroll() && dy > 0) {
      _storiesLockdownUntil = DateTime.now().add(
        const Duration(milliseconds: 300),
      );
    }
    final ac = _activeChatScrollController();
    if (ac == null || !ac.hasClients || ac.offset > 0) return;
    if (dy < 0 && _archiveCanPull && !_archivePull.touching) {
      GestureBinding.instance.pointerSignalResolver.register(
        signal,
        (_) => _archiveWheel.start(ac.position, -dy),
      );
      return;
    }
    if (dy < 0) {
      if (_storiesRevealAllowed()) {
        _startStoriesAutoReveal(max(_pullRatio, 0.18));
      }
    } else if (dy > 0 && _pullRatio > 0) {
      _startStoriesAutoClose();
    }
  }

  Widget _buildDockedBottomNav(
    PillNavGeometry geometry,
    double bottomInset,
    List<int> indices,
    List<PillNavItem> items,
  ) {
    final inactiveWidth = geometry.inactiveWidth;
    final bubbleW = geometry.activeWidth - 8;

    double bubbleLeftForIndex(int index) => index * inactiveWidth + 4;

    final minBubbleLeft = bubbleLeftForIndex(0);
    final maxBubbleLeft = bubbleLeftForIndex(indices.length - 1);

    int indexForBubbleLeft(double left) {
      final cx = left + bubbleW / 2;
      var best = 0;
      var bestD = double.infinity;
      for (var i = 0; i < indices.length; i++) {
        final c = bubbleLeftForIndex(i) + bubbleW / 2;
        final d = (c - cx).abs();
        if (d < bestD) {
          bestD = d;
          best = i;
        }
      }
      return best;
    }

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      left: 8,
      right: 8,
      bottom: _isSelectionMode ? -100 : bottomInset + 10.0,
      child: RepaintBoundary(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          supportedDevices: directTouchDevices,
          onHorizontalDragStart: (_) {
            if (_isSelectionMode) return;
            _navPageAnimController.stop();
            _navPageAnimController.value = 1.0;
            _navDragDx.value = 0;
            setState(() {
              _navDragging = true;
              _navDragBaseLeft = bubbleLeftForIndex(
                indices.indexOf(_currentNavIndex),
              );
            });
          },
          onHorizontalDragUpdate: (details) {
            if (!_navDragging) return;
            _navDragDx.value += details.delta.dx;
          },
          onHorizontalDragEnd: (_) {
            if (!_navDragging) return;
            final left = (_navDragBaseLeft + _navDragDx.value).clamp(
              minBubbleLeft,
              maxBubbleLeft,
            );
            final next = indices[indexForBubbleLeft(left)];
            _snapNavTab(
              next,
              AppMainNavigationTabs.current.value.visibleIndices(
                including: next,
              ),
            );
            if (next == 0) _scheduleInformerPresentation();
          },
          onHorizontalDragCancel: () {
            if (!_navDragging) return;
            _navDragDx.value = 0;
            setState(() {
              _navDragging = false;
            });
          },
          child: ValueListenableBuilder<double>(
            valueListenable: _navDragDx,
            builder: (context, navDragDx, _) {
              final position = _navDragging
                  ? ((_navDragBaseLeft + navDragDx).clamp(
                              minBubbleLeft,
                              maxBubbleLeft,
                            ) -
                            4) /
                        inactiveWidth
                  : max(0, indices.indexOf(_currentNavIndex)).toDouble();
              return ToastObstruction(
                child: SlidingPillNav(
                  key: ValueKey(indices.join(',')),
                  items: items,
                  position: position,
                  animationDuration: _navDragging
                      ? Duration.zero
                      : const Duration(milliseconds: 350),
                  geometry: geometry,
                  iconSize: 20,
                  labelGap: 4,
                  backdropKey: _frostBackdrop,
                  onTap: (index) => _onNavTabSelected(indices[index]),
                  onItemLongPress: (index, pos) {
                    if (indices[index] == 3) _openAccountSwitcher(pos);
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return RouteProbe(
      onRoute: _onRoute,
      child: HeroMode(
        enabled: false,
        child: widget.archiveMode
            ? _buildArchiveScaffold(cs)
            : ValueListenableBuilder<BottomNavigationStyle>(
                valueListenable: AppBottomNavigationStyle.current,
                builder: (context, style, _) => _buildMainScaffold(cs, style),
              ),
      ),
    );
  }

  Widget _buildMainScaffold(ColorScheme cs, BottomNavigationStyle navStyle) {
    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (widget.forwardMode) {
              if (widget.forwardBatch == null) return _getChatsBody(context);
              return Column(
                children: [
                  Expanded(child: _getChatsBody(context)),
                  _buildForwardComposer(),
                ],
              );
            }
            if (_shareMode) {
              return Column(
                children: [
                  Expanded(child: _getChatsBody(context)),
                  _buildShareComposer(cs),
                ],
              );
            }
            final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
            final compactNav = navStyle == BottomNavigationStyle.compact;
            final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
            final compactHeight = CompactBottomNavigationBar.contentHeight(
              context,
            );
            final contentBottomPadding = compactNav
                ? (keyboardVisible ? 12.0 : bottomInset + compactHeight + 12)
                : 120.0;
            final fabBottom =
                bottomInset + (compactNav ? compactHeight + 12 : 90);
            final pageW = constraints.maxWidth;
            final pageH = constraints.maxHeight;
            final indices = _visibleNavIndices;
            final items = _chatsNavItems(
              AppLocalizations.of(context)!,
              indices,
            );
            final geometry = PillNavGeometry.fromInnerWidth(
              pageW - 20,
              indices.length,
            );

            final pageMotion = Listenable.merge([
              _navPageAnimController,
              _navDragDx,
            ]);
            double pagePosition() => _effectivePageNavRowT(geometry, indices);
            Widget page(int index, Widget body) => RepaintBoundary(
              child: SizedBox(
                width: pageW,
                height: pageH,
                child: VisiblePageTickers(
                  index: index,
                  positionChanges: pageMotion,
                  pagePosition: pagePosition,
                  child: body,
                ),
              ),
            );

            return Stack(
              children: [
                if (AppSpectrumBackground.isEnabled)
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: Listenable.merge([
                        _navPageAnimController,
                        _navDragDx,
                      ]),
                      child: const RepaintBoundary(child: SpectrumBackground()),
                      builder: (context, child) {
                        final pageDisplayT = pagePosition();
                        return Transform.translate(
                          offset: Offset(
                            -pageDisplayT * pageW * SpectrumTuning.parallax,
                            0,
                          ),
                          child: child,
                        );
                      },
                    ),
                  ),
                ClipRect(
                  child: SizedBox(
                    width: pageW,
                    height: pageH,
                    child: Stack(
                      children: [
                        for (var i = 0; i <= 3; i++)
                          Offstage(
                            offstage: !indices.contains(i),
                            child: AnimatedBuilder(
                              animation: pageMotion,
                              child: page(
                                indices.indexOf(i),
                                i == 0
                                    ? _getChatsBody(context)
                                    : _navTab(i, contentBottomPadding),
                              ),
                              builder: (context, child) => Transform.translate(
                                offset: Offset(
                                  _navPageShift(
                                        indices.indexOf(i),
                                        pagePosition(),
                                      ) *
                                      pageW,
                                  0,
                                ),
                                child: child,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (compactNav) ...[
                  if (!_isSelectionMode)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ToastObstruction(
                        child: CompactBottomNavigationBar(
                          key: ValueKey(indices.join(',')),
                          items: items,
                          currentIndex: indices.indexOf(_currentNavIndex),
                          onTap: (index) => _onNavTabSelected(indices[index]),
                          onItemLongPress: (index, position) {
                            if (indices[index] == 3) {
                              _openAccountSwitcher(position);
                            }
                          },
                        ),
                      ),
                    ),
                ] else
                  _buildDockedBottomNav(geometry, bottomInset, indices, items),
                AnimatedBuilder(
                  animation: Listenable.merge([
                    _fabController,
                    _navPageAnimController,
                  ]),
                  builder: (context, _) {
                    final pageDisplayT = pagePosition();
                    final showChatsFab =
                        !_isSelectionMode &&
                        !(compactNav && keyboardVisible) &&
                        (_navDragging || _navPageAnimController.isAnimating
                            ? pageDisplayT < 1.0
                            : _currentNavIndex == 0);
                    final double val = Curves.easeOutCubic.transform(
                      _fabController.value,
                    );
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        if (_fabController.value > 0)
                          Positioned.fill(
                            child: GestureDetector(
                              onTap: _toggleFab,
                              behavior: HitTestBehavior.opaque,
                              child: Container(
                                color: Colors.black.withValues(
                                  alpha: val * 0.2,
                                ),
                              ),
                            ),
                          ),
                        if (showChatsFab) ...[
                          if (_fabController.value > 0)
                            Positioned(
                              right: 20,
                              bottom: fabBottom + 74,
                              child: RepaintBoundary(
                                child: Transform.scale(
                                  scale: val,
                                  alignment: Alignment.bottomRight,
                                  child: Opacity(
                                    opacity: val > 0.5 ? (val - 0.5) * 2 : 0,
                                    child: _buildFabMenu(),
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            right: 20,
                            bottom: fabBottom,
                            child: ToastObstruction(
                              child: ValueListenableBuilder<VisualStyle>(
                                valueListenable: AppVisualStyle.current,
                                builder: (context, style, child) =>
                                    ValueListenableBuilder<NavPillStyle>(
                                      valueListenable: AppNavPillStyle.current,
                                      builder: (context, navStyle, child) {
                                        final liquid =
                                            style.glossyChrome &&
                                            NavPillMaterial.isLiquid(navStyle);
                                        final frost =
                                            style.glossyChrome &&
                                            NavPillMaterial.isFrost(navStyle);
                                        return GlossyPill(
                                          onTap: _toggleFab,
                                          color: liquid
                                              ? AppFrost.glassTint(cs)
                                              : frost
                                              ? AppFrost.controlTint(cs)
                                              : cs.primaryContainer,
                                          blurSigma: frost
                                              ? AppFrost.sigma
                                              : null,
                                          liquid: liquid,
                                          backdropKey: _frostBackdrop,
                                          borderRadius: BorderRadius.circular(
                                            28,
                                          ),
                                          elevated: true,
                                          depth: 12,
                                          child: child!,
                                        );
                                      },
                                      child: child,
                                    ),
                                child: SizedBox(
                                  width: 56,
                                  height: 56,
                                  child: Center(
                                    child: Transform.rotate(
                                      angle: val * (pi / 4),
                                      child: Icon(
                                        Symbols.add,
                                        color: cs.onPrimaryContainer,
                                        size: 28,
                                        weight: 400,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
                _buildSelectionActionBar(cs),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildArchiveScaffold(ColorScheme cs) {
    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(
              children: [
                _buildArchiveAppBar(cs),
                Expanded(child: _buildFolderChatPage(0)),
              ],
            ),
            _buildSelectionActionBar(cs),
          ],
        ),
      ),
    );
  }

  Widget _buildArchiveAppBar(ColorScheme cs) {
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            IconButton(
              icon: Icon(Symbols.arrow_back, color: cs.onSurface),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 4),
            Text(
              AppLocalizations.of(context)!.chatListArchive,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 20,
                fontWeight: FontWeight.w600,
                fontFamily: displayFontOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _shouldShowArchiveEntry(int pageIndex) {
    if (widget.archiveMode || widget.forwardMode) return false;
    if (_isInitialLoading) return false;
    if (_archivedCount <= 0) return false;
    if (_folders.isEmpty) return pageIndex == 0;
    final allIdx = _folders.indexWhere(
      (f) => FoldersModule.isAllChatsFolder(f),
    );
    return pageIndex == (allIdx >= 0 ? allIdx : 0);
  }

  void _openArchive(BuildContext anchor) {
    final tapPosition = _archiveTapPosition;
    _archiveTapPosition = null;
    if (_isSelectionMode) return;
    pushPastArchiveLock(
      anchor,
      tapPosition: tapPosition,
      destination: () => SwipeRoute<void>(
        builder: (_) =>
            const ArchiveSessionScope(child: ChatListScreen(archiveMode: true)),
      ),
    );
  }

  Widget _buildArchiveEntry(
    ColorScheme cs, {
    bool accent = false,
    bool avatarVisible = true,
  }) {
    return Builder(
      builder: (rowContext) => InkWell(
        onTapDown: (details) => _archiveTapPosition = details.globalPosition,
        onTap: () => _openArchive(rowContext),
        child: Container(
          height: kArchiveRowExtent,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Opacity(
                opacity: avatarVisible ? 1 : 0,
                child: CircleAvatar(
                  radius: 24,
                  backgroundColor: accent
                      ? cs.primary
                      : cs.surfaceContainerHighest,
                  child: Icon(
                    Symbols.archive,
                    color: accent ? cs.onPrimary : cs.onSurfaceVariant,
                    size: 24,
                    weight: 500,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        AppLocalizations.of(context)!.chatListArchive,
                        style: TextStyle(
                          color: cs.onSurface,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    ArchiveLockBadge(color: cs.onSurfaceVariant),
                  ],
                ),
              ),
              ValueListenableBuilder<int>(
                valueListenable: chats.chatsChanged,
                builder: (context, _, _) {
                  final unread = _liveUnread(
                    _chatsWithArchived.where(
                      (c) => _archivedIds.contains(c.id),
                    ),
                  ).total;
                  if (unread <= 0) return const SizedBox.shrink();
                  return Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primary,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      unread > 99 ? '99+' : '$unread',
                      style: TextStyle(
                        color: cs.onPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),
              Icon(Symbols.chevron_right, color: cs.outline),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionActionBar(ColorScheme cs) {
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      top: _isSelectionMode ? 0 : -80,
      left: 0,
      right: 0,
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: cs.surface,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Builder(
          builder: (_) {
            final selected = _selectedChatObjects();
            final deleteCategory = _selectionDeleteCategoryFor(selected);
            final anyMuted = selected.any((c) => c.isMuted);
            final anyPinned = selected.any((c) => (c.favIndex ?? 0) > 0);
            return Row(
              children: [
                IconButton(
                  icon: Icon(Symbols.arrow_back, color: cs.onSurface),
                  onPressed: _clearSelection,
                ),
                const SizedBox(width: 8),
                Text(
                  _selectedChats.length.toString(),
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                if (deleteCategory != null)
                  IconButton(
                    icon: Icon(Symbols.delete, color: cs.onSurface),
                    onPressed: _onDeleteTap,
                  ),
                IconButton(
                  icon: Icon(
                    widget.archiveMode ? Symbols.unarchive : Symbols.archive,
                    color: cs.onSurface,
                  ),
                  onPressed: selected.isEmpty ? null : _onArchiveTap,
                ),
                IconButton(
                  icon: Icon(
                    anyPinned ? Symbols.keep_off : Symbols.keep,
                    color: cs.onSurface,
                  ),
                  onPressed: selected.isEmpty ? null : _onPinTap,
                ),
                IconButton(
                  icon: Icon(Symbols.drive_file_move, color: cs.onSurface),
                  tooltip: AppLocalizations.of(context)!.chatFoldersAddTo,
                  onPressed: selected.isEmpty ? null : _onAddToFolderTap,
                ),
                IconButton(
                  icon: Icon(
                    anyMuted ? Symbols.volume_up : Symbols.volume_off,
                    color: cs.onSurface,
                  ),
                  onPressed: selected.isEmpty ? null : _onMuteTap,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildStoriesRow() {
    final previews = storiesModule.previews;
    final me = _profile?.id;
    final selfInfo = _selfOwnerInfo();
    final myIndex = me == null
        ? -1
        : previews.indexWhere((p) => p.owner.ownerId == me);
    final otherIndices = <int>[
      for (var i = 0; i < previews.length; i++)
        if (i != myIndex) i,
    ];
    return ListView.builder(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      itemCount: otherIndices.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return StorySelfTile(
            preview: myIndex >= 0 ? previews[myIndex] : null,
            selfId: _profile?.id,
            selfInfo: selfInfo == null
                ? null
                : StoryOwnerInfo(
                    name: AppLocalizations.of(context)!.chatListYourStory,
                    avatarUrl: selfInfo.avatarUrl,
                  ),
            onOpen: (center) => _openStories(myIndex < 0 ? 0 : myIndex, center),
            onAdd: _composeStory,
          );
        }
        final gi = otherIndices[index - 1];
        return StoryRing(
          preview: previews[gi],
          onTap: (center) => _openStories(gi, center),
        );
      },
    );
  }

  Future<void> _composeStory() async {
    await showAttachmentSheet(
      context,
      title: AppLocalizations.of(context)!.chatListNewStory,
      canSend: (photos) async {
        final picked = photos.first;
        if (picked.item.isVideo) return true;
        final file =
            picked.editedFile ??
            picked.item.localFile ??
            await picked.item.originFile();
        if (file == null || !mounted) return true;
        return allowsImageUpload(context, file);
      },
      onSend: (photos, caption) async {
        if (photos.isEmpty) return;
        final picked = photos.first;
        final isVideo = picked.item.isVideo;
        final file =
            picked.editedFile ??
            picked.item.localFile ??
            await picked.item.originFile();
        if (file == null) {
          if (mounted) {
            showCustomNotification(
              context,
              isVideo
                  ? AppLocalizations.of(context)!.chatListOpenVideoFailed
                  : AppLocalizations.of(context)!.chatListOpenPhotoFailed,
            );
          }
          return;
        }
        if (!mounted) return;
        pushSwipeable(
          context,
          (_) => StoryComposerScreen(
            file: file,
            isVideo: isVideo,
            durationMs: picked.item.duration?.inMilliseconds,
          ),
        );
      },
    );
  }

  String _folderChipLabel(ChatFolder f) {
    final e = f.emoji;
    if (e != null && e.isNotEmpty) return '$e ${f.title}';
    return f.title;
  }

  bool _selectFolder(String folderId) {
    final target = _folders.indexWhere((f) => f.id == folderId);
    if (target < 0) return false;
    _selectedFolderId = folderId;
    _refreshNearFolderPages();
    if (!_folderPageController.hasClients) return true;
    final cur = _folderPageController.page?.round() ?? 0;
    if (cur == target) return true;
    _folderSwitchTarget = target;
    if ((target - cur).abs() > 1) {
      _folderPageController.jumpToPage(target > cur ? target - 1 : target + 1);
    }
    _folderPageController
        .animateToPage(
          target,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (!mounted || _folderSwitchTarget != target) return;
          _folderSwitchTarget = null;
          final settled = _folderPageController.hasClients
              ? _folderPageController.page?.round()
              : null;
          if (settled != null) _onFolderPageChanged(settled);
        });
    return true;
  }

  static ({int total, int loud}) _liveUnread(Iterable<CachedChat> list) {
    var total = 0;
    var loud = 0;
    for (final stale in list) {
      final chat = chats.chatListenable(stale).value;
      final count = chat.unreadCount;
      if (count <= 0) continue;
      total += count;
      if (!chat.isMuted) loud += count;
    }
    return (total: total, loud: loud);
  }

  static const double _folderStripInset = 20;
  static const double _folderChipGap = 8;
  static const double _folderChipPadding = 12;
  static const double _folderBadgeGap = 6;
  static const TextStyle _folderChipTextStyle = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
  );
  static const TextStyle _countBadgeTextStyle = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    height: 1.1,
  );

  Widget _buildFolderStrip(double maxWidth) {
    final unread = [
      for (var i = 0; i < _folders.length; i++)
        _liveUnread(_chatsForPageIndex(i)),
    ];
    final widths = [
      for (var i = 0; i < _folders.length; i++)
        _folderChipWidth(_folders[i], _badgeLabel(unread[i].total)),
    ];
    final used =
        widths.fold(0.0, (sum, w) => sum + w) +
        _folderChipGap * (_folders.length - 1) +
        _folderStripInset * 2;
    final free = maxWidth - used;
    const padding = EdgeInsets.symmetric(
      horizontal: _folderStripInset,
      vertical: 2,
    );
    final chips = [
      for (var i = 0; i < _folders.length; i++) ...[
        if (i > 0) const SizedBox(width: _folderChipGap),
        free < 0
            ? _buildFolderChip(_folders[i], unread[i])
            : SizedBox(
                width: widths[i] + free / _folders.length,
                child: _buildFolderChip(_folders[i], unread[i]),
              ),
      ],
    ];
    if (free < 0) {
      return Listener(
        onPointerSignal: _onFolderStripPointerSignal,
        child: ListView(
          controller: _folderStripScrollController,
          scrollDirection: Axis.horizontal,
          padding: padding,
          physics: const BouncingScrollPhysics(),
          children: chips,
        ),
      );
    }
    return Padding(
      padding: padding,
      child: Row(children: chips),
    );
  }

  static String? _badgeLabel(int total) =>
      total <= 0 ? null : (total > 99 ? '99+' : '$total');

  final Map<(String, String?), double> _folderChipWidths = {};
  Object? _folderChipWidthsKey;

  double _folderChipWidth(ChatFolder folder, String? badge) {
    if (_folderChipWidthsKey != _contextKey) {
      _folderChipWidthsKey = _contextKey;
      _folderChipWidths.clear();
    }
    return _folderChipWidths.putIfAbsent((
      _folderChipLabel(folder),
      badge,
    ), () => _measureFolderChip(folder, badge));
  }

  double _measureFolderChip(ChatFolder folder, String? badge) {
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: base.merge(style)),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width.ceilToDouble();
    }

    var width =
        _folderChipPadding * 2 +
        measure(_folderChipLabel(folder), _folderChipTextStyle) +
        2;
    if (badge != null) {
      width +=
          _folderBadgeGap +
          max(20.0, measure(badge, _countBadgeTextStyle) + 12);
    }
    return width;
  }

  Widget _buildFolderChip(ChatFolder folder, ({int total, int loud}) unread) {
    final cs = Theme.of(context).colorScheme;
    final badge = _badgeLabel(unread.total);
    final folderId = folder.id;
    final isSelected = _selectedFolderId == folderId;
    return GestureDetector(
      onTap: () => _selectFolder(folderId),
      onLongPress: () {
        Haptics.medium();
        showFolderActionSheet(context, folder: folder);
      },
      child: GlossyPill(
        color: isSelected ? cs.primaryContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(50),
        padding: const EdgeInsets.symmetric(
          horizontal: _folderChipPadding,
          vertical: 4,
        ),
        depth: 4,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  _folderChipLabel(folder),
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: _folderChipTextStyle.copyWith(
                    color: isSelected ? cs.onPrimaryContainer : cs.primary,
                  ),
                ),
              ),
              if (badge != null)
                Padding(
                  padding: const EdgeInsets.only(left: _folderBadgeGap),
                  child: _countBadge(cs, badge, muted: unread.loud == 0),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String? _draftFor(int chatId) {
    final raw = DraftStore.instance.get(_profile?.id ?? 0, chatId);
    if (raw == null) return null;
    final oneLine = raw.replaceAll('\n', ' ').trim();
    return oneLine.isEmpty ? null : oneLine;
  }

  static const double _ownStatusIconSize = 14;

  String? _ownStatusFor(CachedChat chat, bool isPlaceholder) {
    if (isPlaceholder || chat.id == 0) return null;
    final me = _profile?.id;
    if (me == null || chat.lastMsgSenderId != me) return null;
    return chat.lastMsgStatus ?? 'sent';
  }

  Widget _ownStatusIcon(ColorScheme cs, String status, bool read) {
    final sending = isSendingStatus(status);
    final effective = (read && !sending && status != 'error') ? 'read' : status;
    final visual = messageStatusVisual(effective, dimColor: cs.outline);
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: sending
          ? SendingClockIcon(color: visual.color, size: _ownStatusIconSize)
          : Icon(
              visual.icon,
              size: _ownStatusIconSize,
              color: visual.color,
              weight: 400,
            ),
    );
  }

  Widget _animateChatTile(String id, Widget child) {
    return AnimatedChatTile(
      key: ValueKey('chat_$id'),
      id: id,
      moves: _chatListMoves,
      isNew: _enteringChatIds.contains(id),
      child: child,
    );
  }

  Widget _buildPreviewLine(
    ColorScheme cs,
    String message,
    List<FormatRange> messageRanges,
    String? draft,
    bool messageItalic, {
    String prefix = '',
    ChatPreviewMedia? media,
  }) {
    if (draft != null) {
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: AppLocalizations.of(context)!.chatListDraftPrefix,
              style: TextStyle(color: cs.error),
            ),
            TextSpan(
              text: chatPreviewSnippet(draft),
              style: TextStyle(color: cs.outline),
            ),
          ],
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            fontStyle: FontStyle.italic,
            height: 1.2,
          ),
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    return ChatPreviewLine(
      prefix: prefix,
      text: message,
      ranges: messageRanges,
      media: media,
      italic: messageItalic,
      style: TextStyle(
        color: cs.outline,
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.2,
      ),
    );
  }

  Widget _countBadge(ColorScheme cs, String label, {required bool muted}) {
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: muted ? cs.surfaceContainerHighest : cs.primary,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: _countBadgeTextStyle.copyWith(
          color: muted ? cs.outline : cs.onPrimary,
        ),
      ),
    );
  }

  bool get _canPreviewChats =>
      !widget.forwardMode && !_shareMode && !_isSelectionMode;

  void _openChatFromList(
    String id,
    String name,
    String imageUrl,
    String chatType,
  ) {
    if (imageUrl.isNotEmpty) {
      unawaited(
        precacheImage(
          networkThumbnailProvider(imageUrl, kAvatarThumbSize),
          context,
        ),
      );
    }
    if (widget.onChatSelected != null) {
      widget.onChatSelected!(
        DesktopChatSelection(
          chatId: int.parse(id),
          name: name,
          imageUrl: imageUrl,
          chatType: chatType,
        ),
      );
    } else {
      pushSwipeable(
        context,
        (context) => ChatScreen(
          chatId: int.parse(id),
          name: name,
          imageUrl: imageUrl,
          chatType: chatType,
        ),
      );
    }
  }

  CachedChat? _chatById(int chatId) {
    for (final chat in _chatsWithArchived) {
      if (chat.id == chatId) return chats.chatListenable(chat).value;
    }
    return null;
  }

  void _previewChat(String id, String name, String imageUrl, String chatType) {
    final chatId = int.tryParse(id);
    if (chatId == null) return;
    final chat = _chatById(chatId);
    unawaited(
      showChatPreview(
        context,
        chatId: chatId,
        name: name,
        imageUrl: imageUrl,
        chatType: chatType,
        hasUnread: (chat?.unreadCount ?? 0) > 0 && chat?.lastMsgId != null,
        onOpen: () => _openChatFromList(id, name, imageUrl, chatType),
        onMarkRead: () => _markChatRead(chatId),
      ),
    );
  }

  Future<void> _markChatRead(int chatId) async {
    final myId = _profile?.id;
    final chat = _chatById(chatId);
    final lastId = chat?.lastMsgId;
    if (myId == null || chat == null || lastId == null) return;
    await chats.markRead(
      api,
      myId,
      chatId,
      lastId.toString(),
      chat.lastMsgTime ?? 0,
    );
  }

  Widget _buildChatItem(
    String id,
    String name,
    String message,
    String time,
    String imageUrl, {
    int presenceUserId = 0,
    bool isRead = false,
    int unreadCount = 0,
    bool hasMention = false,
    bool isMuted = false,
    bool isVerified = false,
    bool isPinned = false,
    String chatType = "CHAT",
    bool messageItalic = false,
    String? draft,
    String? ownStatus,
    bool ownRead = false,
    List<FormatRange> messageRanges = const [],
    int? previewMessageId,
    String previewPrefix = '',
    String? previewCipherText,
    ChatPreviewMedia? previewMedia,
    IconData? titleIcon,
    bool hasMiniApp = false,
    bool hasCall = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isSelected = _selectedChats.contains(id);
    final e2eeInfo = E2eeService.instance.info(
      _profile?.id ?? 0,
      int.tryParse(id) ?? 0,
    );
    final isEncrypted =
        ChatEncryptionStore.instance.isEnabled(
          _profile?.id ?? 0,
          int.tryParse(id) ?? 0,
        ) ||
        E2eeService.instance.isOn(_profile?.id ?? 0, int.tryParse(id) ?? 0);
    final e2eeVerified =
        e2eeInfo?.phase == E2eePhase.established && e2eeInfo!.verified;
    final showVerified = isVerified || e2eeVerified;
    final Widget? statusIcon = (ownStatus != null && draft == null)
        ? _ownStatusIcon(cs, ownStatus, ownRead)
        : null;
    final canDecryptPreview =
        isEncrypted &&
        draft == null &&
        previewMessageId != null &&
        (previewCipherText?.isNotEmpty ?? false);
    final Widget messageLine = canDecryptPreview
        ? DecryptedContent(
            accountId: _profile?.id ?? 0,
            chatId: int.tryParse(id) ?? 0,
            messageId: previewMessageId.toString(),
            cipherText: previewCipherText!,
            builder: (decryption) => switch (decryption?.state) {
              null => _buildPreviewLine(
                cs,
                message,
                messageRanges,
                draft,
                messageItalic,
                prefix: previewPrefix,
                media: previewMedia,
              ),
              MessageDecryptionState.wrongKey => _buildPreviewLine(
                cs,
                AppLocalizations.of(context)!.chatListPreviewWrongKey,
                const [],
                draft,
                true,
                prefix: previewPrefix,
              ),
              MessageDecryptionState.unavailable => _buildPreviewLine(
                cs,
                AppLocalizations.of(context)!.chatListPreviewUnavailable,
                const [],
                draft,
                true,
                prefix: previewPrefix,
              ),
              MessageDecryptionState.decrypted => _buildPreviewLine(
                cs,
                decryption!.plaintext ?? '',
                const [],
                draft,
                messageItalic,
                prefix: previewPrefix,
              ),
            },
          )
        : _buildPreviewLine(
            cs,
            message,
            messageRanges,
            draft,
            messageItalic,
            prefix: previewPrefix,
            media: previewMedia,
          );

    final storyOwnerId = chatType == 'DIALOG'
        ? presenceUserId
        : (int.tryParse(id) ?? 0);
    final story = (_isSelectionMode || widget.forwardMode)
        ? null
        : _storyPreviewFor(storyOwnerId);
    final avatarRadius = story == null ? 24.0 : 20.0;

    // #***! id "0" это Избранное — метка-закладка вместо буквы "И"
    final isSavedMessages = id == '0';
    final Widget rawAvatar = LocalAvatarBuilder(
      userId: chatType == 'DIALOG' ? presenceUserId : 0,
      builder: (context, local) {
        if (isSavedMessages) {
          return CircleAvatar(
            radius: avatarRadius,
            backgroundColor: cs.primary,
            child: Icon(
              Symbols.bookmark,
              fill: 1,
              color: cs.onPrimary,
              size: story == null ? 26 : 22,
            ),
          );
        }
        final photo = local != null
            ? thumbnailProvider(local, kAvatarThumbSize)
            : imageUrl.isNotEmpty
            ? networkThumbnailProvider(imageUrl, kAvatarThumbSize)
            : null;
        if (photo != null) {
          return CircleAvatar(
            radius: avatarRadius,
            backgroundColor: cs.surfaceContainerHighest,
            backgroundImage: photo,
          );
        }
        return LetterAvatar(
          name: name,
          size: avatarRadius * 2,
          colorId: chatType == 'DIALOG' && presenceUserId != 0
              ? presenceUserId
              : int.tryParse(id),
          fontSize: story == null ? 20 : 17,
        );
      },
    );

    final Widget avatarCircle = story == null
        ? rawAvatar
        : Builder(
            builder: (avatarContext) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _openStoriesForOwner(
                storyOwnerId,
                storyOriginOf(avatarContext),
              ),
              child: StoryAvatarRing(
                diameter: avatarRadius * 2,
                total: story.totalCount,
                read: story.readCount,
                strokeWidth: 2.2,
                ringGap: 4,
                haloWidth: 1.5,
                child: rawAvatar,
              ),
            ),
          );
    return SpringyTap(
      key: ValueKey('chat_$id'),
      child: InkWell(
        onTap: () {
          if (widget.forwardMode && !_forwardPicking) {
            Navigator.of(context).pop(
              ForwardTarget(
                chatId: int.parse(id),
                name: name,
                imageUrl: imageUrl,
                chatType: chatType,
              ),
            );
            return;
          }
          if (_shareMode || _forwardPicking) {
            _toggleRecipient(id, name);
            return;
          }
          if (_isSelectionMode) {
            _toggleSelection(id);
            return;
          }
          _openChatFromList(id, name, imageUrl, chatType);
        },
        onLongPress: widget.forwardBatch != null
            ? () => _toggleRecipient(id, name)
            : (widget.forwardMode || _shareMode)
            ? null
            : () => _toggleSelection(id),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          color: isSelected
              ? cs.primary.withValues(alpha: 0.08)
              : Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                GestureDetector(
                  onLongPress: _canPreviewChats
                      ? () => _previewChat(id, name, imageUrl, chatType)
                      : null,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      avatarCircle,
                      if (isEncrypted)
                        Positioned(
                          left: -2,
                          bottom: -2,
                          child: EncryptionLockBadge(
                            size: 18,
                            verified: showVerified,
                          ),
                        ),
                      if (isSelected)
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: Container(
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              color: cs.primary,
                              shape: BoxShape.circle,
                              border: Border.all(color: cs.surface, width: 2),
                            ),
                            child: Icon(
                              Symbols.check,
                              color: cs.onPrimary,
                              size: 14,
                            ),
                          ),
                        )
                      else if (hasCall)
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: ChatCallBadge(borderColor: cs.surface),
                        )
                      else if (presenceUserId != 0)
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: OnlineDot(
                            userId: presenceUserId,
                            borderColor: cs.surface,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (titleIcon != null) ...[
                                      Icon(
                                        titleIcon,
                                        color: cs.outline,
                                        size: 15,
                                        weight: 500,
                                        fill: 1,
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Flexible(
                                      child: Text(
                                        name,
                                        style: TextStyle(
                                          color: cs.onSurface,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          height: 1.1,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (showVerified) ...[
                                      const SizedBox(width: 4),
                                      VerifiedMark(color: cs.primary, size: 16),
                                    ],
                                  ],
                                ),
                              ),
                              if (isMuted) ...[
                                const SizedBox(width: 4),
                                Icon(
                                  Symbols.notifications_off,
                                  color: cs.outlineVariant,
                                  size: 14,
                                  weight: 400,
                                ),
                              ],
                              if (isPinned) ...[
                                const SizedBox(width: 4),
                                Icon(
                                  Symbols.keep,
                                  color: cs.outlineVariant,
                                  size: 14,
                                  weight: 400,
                                ),
                              ],
                              const SizedBox(width: 8),
                              Text(
                                time,
                                style: TextStyle(
                                  color: cs.outline,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: ActivitySubtitle(
                                  chatId: int.tryParse(id) ?? 0,
                                  group: chatType != 'DIALOG',
                                  child: messageLine,
                                ),
                              ),
                              ?statusIcon,
                              const SizedBox(width: 8),
                              if (hasMention) ...[
                                _countBadge(cs, '@', muted: isMuted),
                                const SizedBox(width: 4),
                              ],
                              if (unreadCount > 0)
                                _countBadge(
                                  cs,
                                  unreadCount.toString(),
                                  muted: isMuted,
                                )
                              else if (isRead)
                                Icon(
                                  Symbols.done_all,
                                  color: cs.primary,
                                  size: 16,
                                  weight: 400,
                                ),
                              if (hasMiniApp) ...[
                                const SizedBox(width: 8),
                                _miniAppButton(
                                  cs,
                                  botId: presenceUserId,
                                  chatId: int.tryParse(id) ?? 0,
                                  name: name,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _isBotDialog(int contactId, CachedChat chat) {
    if (contactId == 0 || contactId == _profile?.id) return false;
    if (ContactCache.getOptions(contactId)?.contains('BOT') == true) {
      return true;
    }
    return chat.options.contains('BOT');
  }

  bool _hasMiniApp(int contactId, CachedChat chat) {
    if (contactId == 0 || widget.forwardMode || _isSelectionMode) return false;
    final options = ContactCache.getOptions(contactId);
    if (options != null && options.any(kMiniAppOptions.contains)) return true;
    return chat.options.any(kMiniAppOptions.contains);
  }

  Widget _miniAppButton(
    ColorScheme cs, {
    required int botId,
    required int chatId,
    required String name,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => unawaited(
        openMiniApp(context, botId: botId, chatId: chatId, title: name),
      ),
      child: Container(
        height: 18,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: cs.primary,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          AppLocalizations.of(context)!.miniAppOpen,
          style: TextStyle(
            color: cs.onPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            height: 1,
          ),
        ),
      ),
    );
  }

  Future<void> _startAddAccount() async {
    final previousId = await TokenStorage.getActiveAccountId();
    await resetDigitalIdSession();
    try {
      await accountModule.beginAddAccount();
    } catch (_) {}
    if (!mounted) return;
    await Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => LoginScreen(returnToAccountId: previousId),
      ),
      (route) => false,
    );
  }

  Future<void> _resolveLostAccount(int accountId) async {
    final profile = await AppDatabase.loadProfile(accountId);
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final name = profile == null
        ? l10n.contactIdFallback('$accountId')
        : [
            profile.firstName,
            profile.lastName ?? '',
          ].where((part) => part.isNotEmpty).join(' ');
    final choice = await showLostAccountDialog(context, name: name);
    if (!mounted) return;
    switch (choice) {
      case LostAccountChoice.signIn:
        await _startAddAccount();
      case LostAccountChoice.remove:
        await accountModule.removeAccount(accountId);
        if (mounted) {
          showCustomNotification(context, l10n.accountSessionLostRemoved);
        }
      case null:
        return;
    }
  }

  void _openAccountSwitcher(Offset point) {
    Haptics.medium();
    final controller = AccountSwitcherController()..attach(point);
    showAccountSwitcher(
      context: context,
      tapPoint: point,
      controller: controller,
      onSelected: (accountId) async {
        controller.dispose();
        if (!mounted) return;
        if (accountId == null) {
          await _startAddAccount();
          return;
        }
        if (!await accountModule.hasStoredSession(accountId)) {
          await _resolveLostAccount(accountId);
          return;
        }
        await resetDigitalIdSession();
        try {
          await accountModule.switchAccount(accountId);
        } on AccountSessionLostException {
          await _resolveLostAccount(accountId);
          return;
        } catch (e) {
          logger.w('Переключение на аккаунт $accountId не удалось: $e');
          if (!mounted) return;
          showCustomNotification(
            context,
            AppLocalizations.of(context)!.accountSwitchFailed,
          );
          return;
        }
        if (!mounted) return;
        await Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AdaptiveShell()),
          (route) => false,
        );
      },
    );
  }

  Widget _buildFabMenu() {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _buildFabMenuItem(
          Symbols.edit_square,
          l10n.chatListMessagePerson,
          onTap: () {
            _toggleFab();
            unawaited(_messagePerson());
          },
        ),
        const SizedBox(height: 4),
        _buildFabMenuItem(
          Symbols.group_add,
          l10n.chatListCreateGroup,
          onTap: () {
            _toggleFab();
            showCreateGroupFlow(context);
          },
        ),
        const SizedBox(height: 4),
        _buildFabMenuItem(
          Symbols.campaign,
          l10n.chatListCreateChannel,
          onTap: () {
            _toggleFab();
            showCreateChannelFlow(context);
          },
        ),
        const SizedBox(height: 4),
        _buildFabMenuItem(
          Symbols.person_add,
          l10n.chatListCreateContact,
          onTap: () {
            _toggleFab();
            showAddContactSheet(context);
          },
        ),
        const SizedBox(height: 4),
        _buildFabMenuItem(
          Symbols.create_new_folder,
          l10n.chatListCreateFolder,
          onTap: () {
            _toggleFab();
            showFolderEditSheet(context);
          },
        ),
      ],
    );
  }

  Future<void> _messagePerson() async {
    final found = await showFindUserSheet(
      context,
      title: AppLocalizations.of(context)!.chatListMessagePerson,
      actionLabel: AppLocalizations.of(context)!.chatListMessageAction,
    );
    if (found == null || !mounted) return;
    _openChatFromList(
      found.chatId.toString(),
      found.name,
      found.avatarUrl,
      'DIALOG',
    );
  }

  Widget _buildFabMenuItem(IconData icon, String title, {VoidCallback? onTap}) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 220,
      child: GlossyPill(
        onTap: onTap,
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(100),
        elevated: true,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(icon, color: cs.onSurface, size: 22),
            const SizedBox(width: 12),
            Text(
              title,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onOverflowMenuSelected(int value) {
    switch (value) {
      case 1:
        _openSavedMessages();
      case 2:
        unawaited(_markAllChatsRead());
    }
  }

  void _openSearch() =>
      unawaited(pushSwipeable(context, (_) => const SearchScreen()));

  void _openSavedMessages() {
    CachedChat? self;
    for (final c in _chats) {
      if (c.id == 0) {
        self = c;
        break;
      }
    }
    final name = AppLocalizations.of(context)!.chatListSavedMessages;
    pushSwipeable(
      context,
      (_) => ChatScreen(
        chatId: 0,
        name: name,
        imageUrl: self?.iconUrl ?? '',
        chatType: self?.type ?? 'DIALOG',
      ),
    );
  }

  Future<void> _markAllChatsRead() async {
    final p = _profile ?? await AppDatabase.loadActiveProfile();
    if (p == null) return;
    final all = await chats.getChats(
      p.id,
      includeHidden: KometSettings.showHiddenChats.value,
    );
    final targets = all
        .where((c) => c.unreadCount > 0)
        .where((c) => c.lastMsgId != null)
        .where((c) => !CloudStorageModule.isCloudStorageGroup(c))
        .toList();
    if (targets.isEmpty) {
      if (mounted) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.chatListNoUnreadChats,
        );
      }
      return;
    }
    for (final c in targets) {
      await chats.markRead(
        api,
        p.id,
        c.id,
        c.lastMsgId!.toString(),
        c.lastMsgTime ?? 0,
      );
    }
    if (mounted) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.chatListAllMarkedRead,
      );
    }
  }

  PopupMenuItem<int> _buildPopupMenuItem(
    int value,
    String title,
    IconData icon,
  ) {
    final cs = Theme.of(context).colorScheme;
    return PopupMenuItem<int>(
      value: value,
      child: Row(
        children: [
          Icon(icon, color: cs.onSurface, size: 20),
          const SizedBox(width: 12),
          Text(
            title,
            style: TextStyle(
              color: cs.onSurface,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _StoriesUi extends ChangeNotifier {
  double pullRatio = 0.0;
  bool dockedOpen = false;
  bool overscrollRevealArmed = true;
  bool shouldCollapseSearch = false;

  void notify() => notifyListeners();
}

class _LockNowButton extends StatefulWidget {
  const _LockNowButton();

  @override
  State<_LockNowButton> createState() => _LockNowButtonState();
}

class _LockNowButtonState extends State<_LockNowButton> {
  final GlobalKey _glyphKey = GlobalKey();

  void _lock() {
    final box = _glyphKey.currentContext?.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    Haptics.medium();
    AppLock.instance.lock(origin: origin);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lock = AppLock.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: lock.enabled,
      builder: (context, enabled, _) {
        if (!enabled) return const SizedBox.shrink();
        return IconButton(
          tooltip: AppLocalizations.of(context)!.lockNow,
          onPressed: _lock,
          icon: ValueListenableBuilder<bool>(
            valueListenable: lock.locked,
            builder: (context, locked, child) => AnimatedOpacity(
              opacity: locked ? 0 : 1,
              duration: const Duration(milliseconds: 180),
              child: child,
            ),
            child: LockGlyph(
              key: _glyphKey,
              closed: 0,
              size: 24,
              color: cs.outline,
              holeColor: cs.surface,
            ),
          ),
        );
      },
    );
  }
}
