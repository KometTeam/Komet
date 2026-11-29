import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_symbols_icons/symbols.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../../core/cache/self_presence.dart';
import '../../../core/config/build_profile.dart';
import '../../../core/config/app_colors.dart';
import '../../../core/config/komet_settings.dart';
import '../../../core/config/ios_release.dart';
import '../../../core/config/legal_links.dart';
import '../../../core/config/app_show_extra_info.dart';
import '../../../core/storage/app_database.dart';
import '../../../core/utils/desktop_platform.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/link_opener.dart';
import '../../../core/utils/logger.dart';
import '../../../core/utils/update_checker.dart';
import '../../../l10n/app_localizations.dart';
import '../../../main.dart';
import '../../../backend/modules/contacts.dart';
import '../../widgets/animated_slash_icon.dart';
import 'ios_installer_screen_stub.dart'
    if (dart.library.io) 'ios_installer_screen.dart';
import 'ios_signer_screen_stub.dart'
    if (dart.library.io) 'ios_signer_screen.dart';
import 'media_devices_screen.dart';
import 'storage_screen.dart';
import '../../widgets/spotlight.dart';
import '../../../core/whats_new/spotlight_ids.dart';
import '../../widgets/attachment/photo_hero.dart';
import '../../widgets/avatar_gallery.dart';
import '../../widgets/badged_icon.dart';
import '../../widgets/photo_viewer.dart';
import '../../widgets/avatar_photo_actions.dart';
import '../../widgets/connection_status.dart';
import '../../widgets/glossy_pill.dart';
import '../../widgets/info_action_sheet.dart';
import '../../widgets/komet_avatar.dart';
import '../../widgets/profile_header_scroll.dart';
import '../../widgets/reload_on_reconnect.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/sheet_helpers.dart';
import '../../widgets/small_spinner.dart';
import '../../widgets/spoiler.dart';
import '../../widgets/custom_notification.dart';
import '../../widgets/update_dialog.dart';
import '../chats/chat_list_screen.dart' show activeNavTab;
import '../auth/login_screen.dart';
import '../auth/proxy_settings_sheet.dart';
import '../../../core/config/app_digital_id_mode.dart';
import '../../../core/utils/webview_support.dart';
import '../digital_id/digital_id_screen.dart';
import '../digital_id/digital_id_web_screen.dart';
import '../webapp/web_app_bridge.dart';
import '../webapp/web_app_screen.dart';
import 'avatar_carousel.dart';
import 'language_screen.dart';
import 'cloud_storage_screen.dart';
import 'customization_section.dart';
import 'debug_menu_screen.dart';
import 'devices_screen.dart';
import '../../widgets/spectrum_tint.dart';
import 'edit_profile_screen.dart';
import 'info_screen.dart';
import 'komet_settings_screen.dart';
import 'notifications_screen.dart';
import 'profile_qr_sheet.dart';
import 'security_screen.dart';
import 'spoof_screen.dart';
import '../../widgets/media_playback_pill.dart';
import '../../../core/config/app_fonts.dart';
import '../../../core/config/app_shape.dart';
import 'chat_settings_screen.dart';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key, this.bottomPadding = 120});

  final double bottomPadding;

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

const int _settingsTabIndex = 3;
const double _headerVignette = 64;
const int _avatarHistoryPageSize = 50;
const int _avatarThumbSize = 264;

class _SettingsTabState extends State<SettingsTab>
    with ReloadOnReconnect, SpectrumSurface {
  ProfileData? _profile;
  List<String> _avatarUrls = const [];
  List<int?> _avatarIds = const [];
  List<AvatarPhoto> _avatarPhotos = const [];
  int _avatarIndex = 0;
  bool _avatarForward = true;
  final GlobalKey _avatarMenuKey = GlobalKey();
  final GlobalKey _avatarHeroKey = GlobalKey();
  bool _isPhoneVisible = false;
  ScrollController? _scrollController;
  double _headerDelta = 0;
  bool _headerEverExpanded = false;
  bool _expandArmed = false;
  bool _headerDragging = false;
  bool _zoneHapticFired = false;
  bool _pastCommitPoint = false;
  String? _appVersionLabel;
  bool _debugMenuVisible = false;
  bool _isCheckingForUpdates = false;
  int _versionSecretTapCount = 0;
  Timer? _versionSecretTapResetTimer;
  StreamSubscription? _profileUpdateSub;
  bool _avatarsLoading = false;
  bool _loggingOut = false;

  @override
  void reloadAfterReconnect() {
    if (!_avatarsLoading) unawaited(_loadAvatars());
  }

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _loadAppVersion();
    final appState = KometApp.stateOf(context);
    if (appState != null) {
      _profileUpdateSub = appState.profileUpdateStream.listen((_) {
        if (mounted) _loadProfile();
      });
    }
    activeNavTab.addListener(_onNavTabChanged);
  }

  // #***! вкладку не размонтируют, поэтому при открытии сами возвращаемся
  // к шапке: иначе настройки открываются там же, где их закрыли
  void _onNavTabChanged() {
    if (!mounted || activeNavTab.value != _settingsTabIndex) return;
    _resetHeaderScroll();
  }

  void _resetHeaderScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _scrollController;
      if (!mounted || c == null || !c.hasClients) return;
      final target = math.min(_headerDelta, c.position.maxScrollExtent);
      if ((c.offset - target).abs() < 1) return;
      c.jumpTo(target);
    });
  }

  @override
  void dispose() {
    _versionSecretTapResetTimer?.cancel();
    activeNavTab.removeListener(_onNavTabChanged);
    _profileUpdateSub?.cancel();
    _scrollController?.dispose();
    super.dispose();
  }

  void _syncHeaderDelta(double delta) {
    if (_scrollController == null) {
      _scrollController = ScrollController(initialScrollOffset: delta);
      _headerDelta = delta;
      return;
    }
    if (_headerDelta == delta) return;
    final prev = _headerDelta;
    _headerDelta = delta;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _scrollController;
      if (!mounted || c == null || !c.hasClients) return;
      final target = (c.offset + (delta - prev)).clamp(
        0.0,
        c.position.maxScrollExtent,
      );
      c.jumpTo(target);
    });
  }

  bool _handleScrollNotification(ScrollNotification n, double delta) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification) {
      _headerDragging = n.dragDetails != null;
      if (n.dragDetails != null) {
        final px = n.metrics.pixels;
        _expandArmed = delta > 0 && px <= delta + 8;
        _zoneHapticFired = px < delta;
        _pastCommitPoint = px < delta / 2;
      }
    } else if (n is ScrollUpdateNotification) {
      if (n.dragDetails != null && delta > 0) {
        final px = n.metrics.pixels;
        if (px < delta) {
          if (!_zoneHapticFired) {
            _zoneHapticFired = true;
            HapticFeedback.lightImpact();
          }
        } else {
          _zoneHapticFired = false;
        }
        final pastCommit = px < delta / 2;
        if (pastCommit != _pastCommitPoint) {
          _pastCommitPoint = pastCommit;
          HapticFeedback.mediumImpact();
        }
      }
    } else if (n is ScrollEndNotification) {
      if (_headerDragging) {
        _headerDragging = false;
        _snapHeader(delta);
      }
    }
    return false;
  }

  void _snapHeader(double delta) {
    final c = _scrollController;
    if (c == null || !c.hasClients || delta <= 0) return;
    final collapsed = math.min(delta, c.position.maxScrollExtent);
    final offset = c.offset;
    if (offset <= 0 || offset >= collapsed) return;
    final target = offset < collapsed / 2 ? 0.0 : collapsed;
    if ((target - offset).abs() < 1) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !c.hasClients) return;
      c.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _scheduleVersionSecretTapReset() {
    _versionSecretTapResetTimer?.cancel();
    _versionSecretTapResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _versionSecretTapCount = 0);
    });
  }

  void _onVersionLabelTap() {
    if (!BuildProfile.devTools) return;
    _scheduleVersionSecretTapReset();
    setState(() {
      _versionSecretTapCount++;
      if (_versionSecretTapCount >= 7) {
        _versionSecretTapCount = 0;
        _versionSecretTapResetTimer?.cancel();
        _debugMenuVisible = !_debugMenuVisible;
      }
    });
  }

  Future<void> _loadProfile() async {
    final p = await AppDatabase.loadActiveProfile();
    if (!mounted) return;
    // #***! фото могли сменить с другого устройства, тогда список истории
    // в кэше уже неверен и его надо перечитать
    if (p != null && p.photoId != _profile?.photoId) {
      ContactsModule.invalidatePhotos(p.id);
    }
    setState(() {
      _profile = p;
      _rebuildAvatarPhotos();
    });
    await _loadAvatars();
  }

  // #***! список фото нужен вместе с id, а кэшу модуля можно верить:
  // он сам сбрасывается при загрузке и удалении аватарки
  Future<void> _loadAvatars() async {
    final profile = _profile;
    if (profile == null || profile.id <= 0) return;
    final ContactPhotos photos;
    _avatarsLoading = true;
    try {
      photos =
          ContactsModule.cachedPhotos(profile.id) ??
          await ContactsModule.fetchPhotos(
            api,
            profile.id,
            count: _avatarHistoryPageSize,
          );
    } catch (e) {
      logger.w('Не удалось получить аватарки профиля: $e');
      return;
    } finally {
      _avatarsLoading = false;
    }
    if (!mounted) return;
    final ids = List<int?>.generate(photos.urls.length, (i) => photos.idAt(i));
    if (listEquals(_avatarUrls, photos.urls) && listEquals(_avatarIds, ids)) {
      return;
    }
    setState(() {
      _avatarUrls = photos.urls;
      _avatarIds = ids;
      _rebuildAvatarPhotos();
    });
  }

  // #***! готовый список держим полем: шапка перестраивается на каждом кадре
  // прокрутки, собирать его в build значило бы мусорить каждый кадр
  void _rebuildAvatarPhotos() {
    _avatarPhotos = buildAvatarPhotos(
      urls: _avatarUrls,
      ids: _avatarIds,
      baseUrl: _profile?.baseUrl,
      mainPhotoId: _profile?.photoId,
    );
    _avatarIndex = indexOfMainAvatar(_avatarPhotos, _profile?.photoId);
  }

  int get _fullAvatarCacheWidth {
    final width = MediaQuery.sizeOf(context).width;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return (width * dpr).round().clamp(264, 2048);
  }

  AvatarPhoto? get _currentAvatar {
    if (_avatarPhotos.isEmpty) return null;
    return _avatarPhotos[_avatarIndex
        .clamp(0, _avatarPhotos.length - 1)
        .toInt()];
  }

  void _stepAvatar(int delta) {
    final next = _avatarIndex + delta;
    if (next < 0 || next >= _avatarPhotos.length) return;
    setState(() {
      _avatarForward = delta > 0;
      _avatarIndex = next;
    });
  }

  void _onAvatarSwipe(DragEndDetails details) {
    final vx = details.primaryVelocity ?? 0;
    if (vx.abs() < 120) return;
    _stepAvatar(vx < 0 ? 1 : -1);
  }

  String get _fullName {
    final profile = _profile;
    if (profile == null) return '';
    final last = profile.lastName;
    return last == null || last.isEmpty
        ? profile.firstName
        : '${profile.firstName} $last';
  }

  void _openAvatarViewer(double radius) {
    final profile = _profile;
    final current = _currentAvatar;
    if (profile == null || current == null) return;
    openAvatarViewer(
      context,
      AvatarGallery(
        contactId: profile.id,
        name: _fullName,
        currentUrl: profile.baseUrl ?? '',
        mainPhotoId: profile.photoId,
        initialUrl: current.url,
        initialPhotoId: current.id,
        onDelete: _removeAvatar,
      ),
      origin: () => photoHeroRect(_avatarHeroKey),
      image: _avatarThumbnail(current.url),
      radius: BorderRadius.circular(radius),
    );
  }

  static ImageProvider _avatarThumbnail(String url) =>
      ResizeImage.resizeIfNeeded(
        _avatarThumbSize,
        _avatarThumbSize,
        CachedNetworkImageProvider(url),
      );

  void _openAvatarMenu() {
    final rect = anchorRectOf(_avatarMenuKey);
    final current = _currentAvatar;
    if (rect == null || current == null) return;
    final id = current.id;
    showAvatarMenu(
      context: context,
      anchorRect: rect,
      onSave: () => saveAvatarPhoto(context, current.url),
      onDelete: id == null ? null : () => _deleteAvatar(id),
    );
  }

  Future<void> _deleteAvatar(int id) async {
    if (!await confirmAvatarDeletion(context)) return;
    if (mounted) await _removeAvatar(id);
  }

  Future<void> _removeAvatar(int id) async {
    try {
      final profile = await accountModule.removeProfilePhoto(id);
      if (!mounted) return;
      await _applyProfileAfterDeletion(profile);
      if (mounted) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.settingsTabPhotoDeleted,
        );
      }
    } catch (e) {
      if (mounted) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.settingsTabPhotoDeleteFailed('$e'),
        );
      }
    }
  }

  // #***! сервер сам назначает новую основную, к ней и перелистываем.
  // Старый список уже неверен: удалённое фото в нём ещё есть, и показывать его
  // нельзя — до перезагрузки списка живём одной аватаркой из свежего профиля
  Future<void> _applyProfileAfterDeletion(ProfileData profile) async {
    setState(() {
      _profile = profile;
      _avatarUrls = const [];
      _avatarIds = const [];
      _avatarForward = false;
      _rebuildAvatarPhotos();
    });
    await _loadAvatars();
    if (mounted) KometApp.stateOf(context)?.notifyProfileUpdate();
  }

  Future<void> _loadAppVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _appVersionLabel = l10n.settingsTabAppVersion(
        info.version,
        info.buildNumber,
      );
    });
  }

  Future<void> _checkForUpdates() async {
    if (!BuildProfile.selfUpdate || _isCheckingForUpdates) return;
    setState(() => _isCheckingForUpdates = true);

    final result = await UpdateChecker.checkNow();
    if (!mounted) return;
    setState(() => _isCheckingForUpdates = false);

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

  Future<void> _openCloudStorage(BuildContext context) async {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final ok = await showInfoActionSheet(
      context,
      headerIcon: Symbols.cloud,
      title: l10n.cloudStorageTitle,
      subtitle: l10n.settingsTabCloudStorageSubtitle,
      items: [
        InfoActionSheetItem(
          icon: Symbols.cloud_done,
          title: l10n.settingsTabCloudStorageWhitelistTitle,
          body: l10n.settingsTabCloudStorageWhitelistBody,
        ),
        InfoActionSheetItem(
          icon: Symbols.inventory_2,
          title: l10n.settingsTabCloudStorageLimitsTitle,
          body: l10n.settingsTabCloudStorageLimitsBody,
        ),
        InfoActionSheetItem(
          icon: Symbols.gpp_maybe,
          title: l10n.settingsTabCloudStoragePrivacyTitle,
          body: l10n.settingsTabCloudStoragePrivacyBody,
          titleColor: cs.error,
        ),
      ],
      confirmLabel: l10n.photoEditorOk,
      confirmDelay: const Duration(seconds: 3),
      seenKey: 'cloud_storage_intro_seen',
    );
    if (!ok || !context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CloudStorageScreen()),
    );
  }

  Future<void> _confirmLogout() async {
    if (_loggingOut) return;
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: cs.surfaceContainerHigh,
      shape: kSheetShape,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.settingsTabLogoutConfirmTitle,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.settingsTabLogoutConfirmBody,
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.error,
                    foregroundColor: cs.onError,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: AppShape.buttonBorder,
                  ),
                  child: Text(l10n.settingsTabLogoutConfirm),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(l10n.chatInfoActionCancel),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (confirmed != true || !mounted || _loggingOut) return;
    _loggingOut = true;
    try {
      await _doLogout();
    } finally {
      _loggingOut = false;
    }
  }

  Future<void> _doLogout() async {
    final navState = KometApp.navigatorKey.currentState;
    try {
      await accountModule.logout();
    } catch (e) {
      if (mounted) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.settingsTabLogoutFailed('$e'),
        );
      }
      return;
    }
    await resetDigitalIdSession();
    if (navState != null) {
      await navState.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;

    if (_profile == null) {
      return const Center(child: SmallSpinner(size: 36));
    }

    final String fullName =
        '${_profile!.firstName}${_profile!.lastName != null ? ' ${_profile!.lastName}' : ''}';
    final String phone = _profile!.phone == 0
        ? l10n.profilePhoneRegenFailed
        : '+${_profile!.phone}';

    final size = MediaQuery.sizeOf(context);
    final topPad = MediaQuery.paddingOf(context).top;
    final hasPhoto = (_profile!.baseUrl ?? '').isNotEmpty;

    return ValueListenableBuilder<bool>(
      valueListenable: KometSettings.selfOnlineCheck,
      builder: (context, statusEnabled, _) {
        final collapsedH = topPad + (statusEnabled ? 268.0 : 242.0);
        final expandedH = hasPhoto
            ? math.max(collapsedH, math.min(size.width, size.height * 0.65))
            : collapsedH;
        final delta = expandedH - collapsedH;
        _syncHeaderDelta(delta);
        return Scaffold(
          backgroundColor: spectrumSurfaceColor(cs),
          body: NotificationListener<ScrollNotification>(
            onNotification: (n) => _handleScrollNotification(n, delta),
            child: CustomScrollView(
              key: ValueKey(delta),
              controller: _scrollController ??= ScrollController(
                initialScrollOffset: delta,
              ),
              physics: HeaderPullScrollPhysics(
                delta: delta,
                isArmed: () => _expandArmed,
                parent: const BouncingScrollPhysics(),
              ),
              slivers: [
                SliverPersistentHeader(
                  delegate: MorphHeaderDelegate(
                    collapsedExtent: collapsedH,
                    expandedExtent: expandedH,
                    headerBuilder: (ctx, t) =>
                        _buildHeader(ctx, cs, fullName, phone, t),
                  ),
                ),
                SliverToBoxAdapter(child: _buildBioCard(cs, l10n)),
                const SliverToBoxAdapter(
                  child: MediaPlaybackPill(
                    margin: EdgeInsets.fromLTRB(16, 8, 16, 0),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: ValueListenableBuilder<bool>(
                      valueListenable: AppShowExtraInfo.current,
                      builder: (context, showExtraInfo, _) {
                        return _buildSection(
                          context,
                          items: [
                            if (BuildProfile.digitalId)
                              _SettingsItem(
                                icon: Symbols.badge,
                                label: l10n.digitalIdTitle,
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) =>
                                          AppDigitalIdNative.current.value ||
                                              !webViewSupported
                                          ? const DigitalIdScreen()
                                          : const DigitalIdWebScreen(),
                                    ),
                                  );
                                },
                              ),
                            _SettingsItem(
                              icon: Symbols.language,
                              label: l10n.settingsTabSferumSignIn,
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => WebAppScreen(
                                      title: l10n.settingsTabSferumTitle,
                                      entryPoint: WebAppEntryPoint.settings,
                                      loader: () => webAppModule.fetchSferum(),
                                    ),
                                  ),
                                );
                              },
                            ),
                            if (showExtraInfo)
                              _SettingsItem(
                                icon: Symbols.info,
                                label: AppLocalizations.of(context)!.infoTitle,
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => const InfoScreen(),
                                    ),
                                  );
                                },
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: CustomizationSection(),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _buildSection(
                      context,
                      items: [
                        _SettingsItem(
                          leading: BadgedIcon(
                            icon: Symbols.chat,
                            badge: Symbols.folder,
                            size: 22,
                            weight: 400,
                            color: cs.onSurfaceVariant,
                          ),
                          label: l10n.chatSettingsTitle,
                          spotlightId: SpotlightIds.settingsChats,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) =>
                                    const ChatSettingsScreen(),
                              ),
                            );
                          },
                        ),
                        _SettingsItem(
                          icon: Symbols.notifications_active,
                          label: l10n.notificationsTitle,
                          spotlightId: SpotlightIds.settingsNotifications,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) =>
                                    const NotificationsScreen(),
                              ),
                            );
                          },
                        ),
                        _SettingsItem(
                          icon: Symbols.translate,
                          label: l10n.loginLanguage,
                          spotlightId: SpotlightIds.settingsLanguage,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const LanguageScreen(),
                              ),
                            );
                          },
                        ),
                        _SettingsItem(
                          icon: Symbols.videocam,
                          label: l10n.mediaDevicesTitle,
                          spotlightId: SpotlightIds.settingsMediaDevices,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) =>
                                    const MediaDevicesScreen(),
                              ),
                            );
                          },
                        ),
                        if (!kIsWeb)
                          _SettingsItem(
                            icon: Symbols.storage,
                            label: l10n.storageTitle,
                            spotlightId: SpotlightIds.settingsStorage,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => const StorageScreen(),
                                ),
                              );
                            },
                          ),
                        if (!BuildProfile.isAppStoreBuild && isDesktopPlatform)
                          _SettingsItem(
                            icon: Symbols.phone_iphone,
                            label: l10n.iosInstallerTitle,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) =>
                                      const IosInstallerScreen(),
                                ),
                              );
                            },
                          ),
                        if (!BuildProfile.isAppStoreBuild && IosRelease.isIOS)
                          _SettingsItem(
                            icon: Symbols.phone_iphone,
                            label: l10n.iosInstallerTitle,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => const IosSignerScreen(),
                                ),
                              );
                            },
                          ),
                        _SettingsItem(
                          icon: Symbols.cloud,
                          label: BuildProfile.isStoreRelease
                              ? l10n.settingsTabCloudStorage
                              : l10n.settingsTabCloudStorageBeta,
                          spotlightId: SpotlightIds.settingsCloud,
                          onTap: () => _openCloudStorage(context),
                        ),
                        _SettingsItem(
                          icon: Symbols.vpn_lock,
                          label: l10n.proxySettingsTitle,
                          spotlightId: SpotlightIds.settingsProxy,
                          onTap: () {
                            final cs = Theme.of(context).colorScheme;
                            showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: cs.surfaceContainerHigh,
                              shape: kSheetShape,
                              builder: (_) {
                                return SafeArea(
                                  child: const ProxySettingsSheet(),
                                );
                              },
                            );
                          },
                        ),
                        if (BuildProfile.spoofUi)
                          _SettingsItem(
                            icon: Symbols.shield_lock,
                            label: AppLocalizations.of(
                              context,
                            )!.profileMenuSpoof,
                            spotlightId: SpotlightIds.settingsSpoof,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => const SpoofScreen(),
                                ),
                              );
                            },
                          ),
                        _SettingsItem(
                          icon: Symbols.lock,
                          label: l10n.securityTitle,
                          spotlightId: SpotlightIds.settingsSecurity,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                settings: const RouteSettings(
                                  name: 'SecurityScreen',
                                ),
                                builder: (context) => const SecurityScreen(),
                              ),
                            );
                          },
                        ),
                        _SettingsItem(
                          icon: Symbols.devices,
                          label: l10n.devicesTitle,
                          spotlightId: SpotlightIds.settingsDevices,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const DevicesScreen(),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 340),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      return ClipRect(
                        child: Align(
                          alignment: Alignment.topCenter,
                          heightFactor: animation.value.clamp(0.0, 1.0),
                          child: FadeTransition(
                            opacity: animation,
                            child: child,
                          ),
                        ),
                      );
                    },
                    layoutBuilder: (currentChild, previousChildren) {
                      return Stack(
                        alignment: Alignment.topCenter,
                        clipBehavior: Clip.none,
                        children: <Widget>[...previousChildren, ?currentChild],
                      );
                    },
                    child: _debugMenuVisible
                        ? KeyedSubtree(
                            key: const ValueKey('developers_settings_row'),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                              child: _buildSection(
                                context,
                                items: [
                                  _SettingsItem(
                                    icon: Symbols.construction,
                                    label: l10n.settingsTabDevelopers,
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (context) =>
                                              const DebugMenuScreen(),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('developers_settings_hidden'),
                          ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _buildSection(
                      context,
                      items: [
                        if (BuildProfile.selfUpdate)
                          _SettingsItem(
                            icon: Symbols.system_update,
                            label: _isCheckingForUpdates
                                ? l10n.updateChecking
                                : l10n.updateCheck,
                            onTap: _isCheckingForUpdates
                                ? null
                                : _checkForUpdates,
                          ),
                        _SettingsItem(
                          leading: Image.asset(
                            'assets/komet.png',
                            width: 22,
                            height: 22,
                            color: cs.onSurfaceVariant,
                          ),
                          label: 'Komet',
                          spotlightId: SpotlightIds.settingsKomet,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) =>
                                    const KometSettingsScreen(),
                              ),
                            );
                          },
                        ),
                        _SettingsItem(
                          icon: Symbols.policy,
                          label: l10n.settingsTabPrivacyPolicy,
                          onTap: () => openExternalUrl(
                            context,
                            LegalLinks.privacyPolicy,
                          ),
                        ),
                        _SettingsItem(
                          icon: Symbols.gavel,
                          label: l10n.settingsTabTermsOfUse,
                          onTap: () =>
                              openExternalUrl(context, LegalLinks.terms),
                        ),
                        _SettingsItem(
                          icon: Symbols.logout,
                          label: l10n.settingsTabLogout,
                          tintColor: cs.error,
                          onTap: _confirmLogout,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_appVersionLabel != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 28, 16, 12),
                      child: Center(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _onVersionLabelTap,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 8,
                            ),
                            child: Text(
                              _appVersionLabel!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: cs.onSurfaceVariant.withValues(
                                  alpha: 0.75,
                                ),
                                fontSize: 13,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(height: widget.bottomPadding),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ColorScheme cs,
    String name,
    String phone,
    double t,
  ) {
    final topPad = MediaQuery.paddingOf(context).top;
    final hasPhoto = (_profile?.baseUrl ?? '').isNotEmpty;
    final phoneMissing = (_profile?.phone ?? 0) == 0;
    final pt = hasPhoto ? t : 0.0;
    if (pt > 0) _headerEverExpanded = true;

    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          const avatarSize = 88.0;
          final avatarRect = Rect.lerp(
            Rect.fromLTWH(
              (w - avatarSize) / 2,
              topPad + 68,
              avatarSize,
              avatarSize,
            ),
            Rect.fromLTWH(0, 0, w, h),
            pt,
          )!;
          final radius = lerpDouble(avatarSize / 2, 0, pt)!;
          final iconColor = Color.lerp(cs.onSurfaceVariant, Colors.white, pt)!;
          final nameColor = Color.lerp(cs.onSurface, Colors.white, pt)!;
          final subColor = Color.lerp(
            cs.onSurfaceVariant,
            Colors.white.withValues(alpha: 0.85),
            pt,
          )!;

          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned.fromRect(
                rect: avatarRect,
                child: GestureDetector(
                  key: _avatarHeroKey,
                  onTap: () => _openAvatarViewer(radius),
                  child: _buildMorphAvatar(cs, name, radius, pt),
                ),
              ),
              if (hasPhoto)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: topPad + 72,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: pt,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.black38, Colors.transparent],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (hasPhoto)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 150,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: pt,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black54],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              // #***! виньетка как на чужом профиле: развёрнутое фото уводим
              // в цвет фона, чтобы не обрывалось резкой границей
              if (hasPhoto)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: _headerVignette,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: pt,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              spectrumSurfaceColor(cs).withValues(alpha: 0),
                              spectrumSurfaceColor(cs).withValues(alpha: 0.55),
                              spectrumSurfaceColor(cs),
                            ],
                            stops: const [0.0, 0.55, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 8,
                right: 8,
                top: topPad + 8,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: Icon(
                        Symbols.qr_code_2,
                        color: iconColor,
                        size: 26,
                        weight: 400,
                      ),
                      onPressed: () => showProfileQrSheet(
                        context,
                        name: name,
                        avatarUrl: _profile?.baseUrl,
                      ),
                    ),
                    Expanded(
                      child: Opacity(
                        opacity: 1 - pt,
                        child: const ConnectionStatusLine(
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasPhoto)
                          IconButton(
                            key: _avatarMenuKey,
                            icon: Icon(
                              Symbols.more_vert,
                              color: iconColor,
                              size: 22,
                              weight: 400,
                            ),
                            onPressed: _currentAvatar == null
                                ? null
                                : _openAvatarMenu,
                          ),
                        IconButton(
                          icon: Icon(
                            Symbols.edit,
                            color: iconColor,
                            size: 22,
                            weight: 400,
                          ),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const EditProfileScreen(),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: lerpDouble(20, 14, pt)!,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _headerAligned(
                      pt,
                      Text(
                        name,
                        style: TextStyle(
                          color: nameColor,
                          fontSize: lerpDouble(20, 26, pt),
                          fontWeight: FontWeight.w700,
                          fontFamily: displayFontOf(context),
                        ),
                      ),
                    ),
                    _headerAligned(
                      pt,
                      _buildOnlineStatus(cs, textColor: subColor),
                    ),
                    const SizedBox(height: 6),
                    _headerAligned(
                      pt,
                      phoneMissing
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              child: Text(
                                phone,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: subColor,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w400,
                                  height: 1.3,
                                ),
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                GestureDetector(
                                  onTap: () => setState(
                                    () => _isPhoneVisible = !_isPhoneVisible,
                                  ),
                                  child: MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: Spoiler(
                                      revealed: _isPhoneVisible,
                                      color: subColor,
                                      child: Text(
                                        phone,
                                        style: TextStyle(
                                          color: subColor,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w400,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                AnimatedSlashIcon(
                                  icon: Symbols.visibility,
                                  slashedIcon: Symbols.visibility_off,
                                  slashed: !_isPhoneVisible,
                                  size: 14,
                                  color: Color.lerp(
                                    cs.mutedText,
                                    Colors.white70,
                                    pt,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _headerAligned(double t, Widget child) {
    return Align(
      alignment: Alignment.lerp(Alignment.center, Alignment.centerLeft, t)!,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: lerpDouble(12, 18, t)!),
        child: child,
      ),
    );
  }

  Widget _buildMorphAvatar(
    ColorScheme cs,
    String name,
    double radius,
    double pt,
  ) {
    final photos = _avatarPhotos;
    final index = _avatarIndex.clamp(0, math.max(0, photos.length - 1)).toInt();
    final base = photos.isEmpty ? null : photos[index].url;
    final borderOpacity = (1 - pt * 2).clamp(0.0, 1.0);
    if (base == null || base.isEmpty) {
      return Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: cs.primary.withValues(alpha: 0.5),
            width: 2.5,
          ),
        ),
        child: KometAvatar(name: name, size: 88, fontSize: 32),
      );
    }
    final letterFallback = ColoredBox(
      color: cs.primaryContainer,
      child: Center(
        child: Text(
          name.isNotEmpty ? name[0].toUpperCase() : '?',
          style: TextStyle(
            color: cs.onPrimaryContainer,
            fontSize: 32,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
    final isMain = photos[index].id == _profile?.photoId;
    final rawUrl = _profile?.baseRawUrl;
    final arrowOpacity = ((pt - 0.35) / 0.35).clamp(0.0, 1.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          // #***! свайп по самой аватарке, без вложенного скролла:
          // шапка морфится и ломала бы пейджеру размер вьюпорта
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragEnd: photos.length > 1 ? _onAvatarSwipe : null,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                final incoming = child.key == ValueKey(base);
                final dx = (_avatarForward ? 1.0 : -1.0) * (incoming ? 1 : -1);
                return SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(dx, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: FadeTransition(opacity: animation, child: child),
                );
              },
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, ?current],
              ),
              child: Stack(
                key: ValueKey(base),
                fit: StackFit.expand,
                children: [
                  // #***! уменьшенный кадр показываем сразу, поверх него
                  // догружается полноразмерный — иначе в развёрнутой шапке мыло
                  CachedNetworkImage(
                    imageUrl: base,
                    fit: BoxFit.cover,
                    memCacheWidth: _avatarThumbSize,
                    memCacheHeight: _avatarThumbSize,
                    placeholder: (_, _) => letterFallback,
                    errorWidget: (_, _, _) => letterFallback,
                  ),
                  if (_headerEverExpanded)
                    CachedNetworkImage(
                      imageUrl: isMain && rawUrl != null && rawUrl.isNotEmpty
                          ? rawUrl
                          : base,
                      fit: BoxFit.cover,
                      // #***! шире экрана декодировать незачем
                      memCacheWidth: _fullAvatarCacheWidth,
                      fadeInDuration: const Duration(milliseconds: 250),
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (photos.length > 1 && arrowOpacity > 0) ...[
          if (index > 0)
            _avatarArrow(
              alignLeft: true,
              opacity: arrowOpacity,
              onTap: () => _stepAvatar(-1),
            ),
          if (index < photos.length - 1)
            _avatarArrow(
              alignLeft: false,
              opacity: arrowOpacity,
              onTap: () => _stepAvatar(1),
            ),
        ],
        if (borderOpacity > 0)
          IgnorePointer(
            child: Opacity(
              opacity: borderOpacity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(
                    color: cs.primary.withValues(alpha: 0.5),
                    width: 2.5,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  // #***! био показываем карточкой как на чужом профиле, тап ведёт в редактор
  Widget _buildBioCard(ColorScheme cs, AppLocalizations l10n) {
    final bio = _profile?.description ?? '';
    if (bio.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: GestureDetector(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const EditProfileScreen()),
        ),
        child: GlossyPill(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          depth: 6,
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.editProfileBio,
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
                const SizedBox(height: 4),
                Text(
                  bio,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _avatarArrow({
    required bool alignLeft,
    required double opacity,
    required VoidCallback onTap,
  }) {
    return Positioned(
      top: 0,
      bottom: 0,
      left: alignLeft ? 6 : null,
      right: alignLeft ? null : 6,
      child: Center(
        child: Opacity(
          opacity: opacity,
          child: Material(
            color: Colors.black.withValues(alpha: 0.35),
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                  alignLeft ? Symbols.chevron_left : Symbols.chevron_right,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _formatSelfSeen(AppLocalizations l10n, int seconds) {
    final dt = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    final now = DateTime.now();
    final time = formatClock(dt);
    final isToday =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    if (isToday) return time;
    final datePart = dt.year == now.year
        ? formatDayMonth(l10n, dt)
        : formatDateWords(l10n, dt);
    return '$datePart, $time';
  }

  Widget _buildOnlineStatus(ColorScheme cs, {Color? textColor}) {
    return ValueListenableBuilder<bool>(
      valueListenable: KometSettings.selfOnlineCheck,
      builder: (context, enabled, _) {
        if (!enabled) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: ValueListenableBuilder<bool>(
            valueListenable: SelfPresence.isOnline,
            builder: (context, online, _) => ValueListenableBuilder<int?>(
              valueListenable: SelfPresence.lastSeenSeconds,
              builder: (context, seen, _) {
                final l10n = AppLocalizations.of(context)!;
                final label = online
                    ? l10n.settingsTabOnline
                    : (seen != null
                          ? l10n.settingsTabLastSeen(
                              _formatSelfSeen(l10n, seen),
                            )
                          : l10n.settingsTabOffline);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Symbols.check_circle,
                      fill: 1,
                      size: 15,
                      color: online ? kSuccessGreen : cs.mutedText,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      style: TextStyle(
                        color: textColor ?? cs.onSurfaceVariant,
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildSection(
    BuildContext context, {
    required List<_SettingsItem> items,
  }) {
    return SettingsCard(
      children: List.generate(items.length, (index) {
        final item = items[index];
        final tile = SettingsNavTile(
          icon: item.icon,
          leading: item.leading,
          label: item.label,
          tintColor: item.tintColor,
          onTap: item.onTap,
          isLast: index == items.length - 1,
        );
        final spotlightId = item.spotlightId;
        if (spotlightId == null) return tile;
        return SpotlightTarget(
          id: spotlightId,
          onActivate: item.onTap,
          child: tile,
        );
      }),
    );
  }
}

class _SettingsItem {
  final IconData? icon;
  final Widget? leading;
  final String label;
  final VoidCallback? onTap;
  final Color? tintColor;
  final String? spotlightId;

  const _SettingsItem({
    this.icon,
    this.leading,
    required this.label,
    this.onTap,
    this.tintColor,
    this.spotlightId,
  });
}
