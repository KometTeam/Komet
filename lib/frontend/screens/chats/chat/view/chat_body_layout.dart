import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:komet/backend/modules/chats.dart' show CachedChat;
import 'package:komet/core/config/app_chat_chrome.dart';
import 'package:komet/core/config/app_composer_style.dart';
import 'package:komet/core/config/app_visual_style.dart';
import 'package:komet/core/storage/chat_wallpaper_store.dart'
    show ChatWallpaper;
import 'package:komet/frontend/screens/chats/chat/command_panel_controller.dart';
import 'package:komet/frontend/screens/chats/chat/chat_search_controller.dart';
import 'package:komet/frontend/screens/chats/chat/mention_panel_controller.dart';
import 'package:komet/frontend/screens/chats/chat/video_note_controller.dart';
import 'package:komet/frontend/screens/chats/chat/message_search_result.dart';
import 'package:komet/frontend/widgets/chat_wallpaper_view.dart';
import 'package:komet/frontend/widgets/seasonal_snow.dart';
import 'package:komet/frontend/widgets/toast_placement.dart';

import 'chat_call_banner.dart';
import 'command_panel_view.dart';
import 'composer_metrics.dart';
import 'measure_size.dart';
import 'mention_panel_view.dart';
import 'message_list_decorations.dart';
import 'pinned_banner_pill.dart';
import 'search_view.dart';
import '../../../../../core/config/ios_release.dart';

class ChatBodyLayout extends StatelessWidget {
  final bool underlap;
  final ColorScheme cs;
  final CachedChat? chat;
  final ChatChromeStyle effectiveChrome;
  final bool liquidChrome;
  final BackdropKey? pillBackdrop;
  final VoidCallback onJumpToPinnedMessage;
  final VoidCallback? onUnpinCurrentMessage;
  final VoidCallback? onJoinCall;
  final bool composerFrosted;
  final ValueListenable<double> composerHeight;
  final ValueChanged<double> onComposerMeasured;
  final ValueNotifier<double> pinnedBannerHeight;
  final Widget Function(BuildContext) composerAreaBuilder;
  final Widget messagesArea;
  final MentionPanelController mentionPanel;
  final CommandPanelController commandPanel;
  final VideoNoteController note;
  final Animation<double> searchAnim;
  final ChatSearchController search;
  final void Function(MessageSearchResult) onOpenSearchResult;
  final String Function(int senderId) searchSenderName;
  final String? Function(int senderId) searchSenderAvatar;
  final bool chromeVignette;
  final bool composerPaintsSurface;
  final double pinnedBannerTop;
  final double defaultEdgeVignetteHeight;
  final ChatWallpaper? wallpaper;

  const ChatBodyLayout({
    super.key,
    required this.underlap,
    required this.cs,
    required this.chat,
    required this.effectiveChrome,
    required this.liquidChrome,
    required this.pillBackdrop,
    required this.onJumpToPinnedMessage,
    required this.onUnpinCurrentMessage,
    required this.onJoinCall,
    required this.composerFrosted,
    required this.composerHeight,
    required this.onComposerMeasured,
    required this.pinnedBannerHeight,
    required this.composerAreaBuilder,
    required this.messagesArea,
    required this.mentionPanel,
    required this.commandPanel,
    required this.note,
    required this.searchAnim,
    required this.search,
    required this.onOpenSearchResult,
    required this.searchSenderName,
    required this.searchSenderAvatar,
    required this.chromeVignette,
    required this.composerPaintsSurface,
    required this.pinnedBannerTop,
    required this.defaultEdgeVignetteHeight,
    required this.wallpaper,
  });

  Widget? _pinnedBanner({required bool floating, BorderRadius? borderRadius}) {
    return buildPinnedMessageBanner(
      chat: chat,
      floating: floating,
      borderRadius: borderRadius,
      frosted: effectiveChrome == ChatChromeStyle.transparent,
      liquidChrome: liquidChrome,
      backdropKey: pillBackdrop,
      onTap: onJumpToPinnedMessage,
      onUnpinRequested: onUnpinCurrentMessage,
    );
  }

  Widget? _callBanner({required bool floating}) {
    final call = chat?.activeCall;
    final join = onJoinCall;
    if (call == null || join == null) return null;
    return ChatCallBanner(
      call: call,
      onJoin: join,
      floating: floating,
      frosted: effectiveChrome == ChatChromeStyle.transparent,
      liquid: liquidChrome,
      backdropKey: pillBackdrop,
    );
  }

  Widget _composerPanels({required double composerTop}) {
    return ValueListenableBuilder<ComposerStyle>(
      valueListenable: AppComposerStyle.current,
      builder: (context, style, _) {
        final tuck = ComposerMetrics.of(style).trayTuck;
        return Positioned(
          left: 0,
          right: 0,
          bottom: composerTop - tuck,
          child: TextFieldTapRegion(
            enabled: IosRelease.isIOS,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                MentionPanelView(mentionPanel: mentionPanel),
                ListenableBuilder(
                  listenable: mentionPanel.anim,
                  builder: (context, child) => Padding(
                    padding: EdgeInsets.only(
                      bottom: mentionPanel.anim.value == 0 ? tuck : 0,
                    ),
                    child: child,
                  ),
                  child: CommandPanelView(commandPanel: commandPanel),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final composer = ToastObstruction(
      child: MeasureSize(
        onHeight: onComposerMeasured,
        child: Builder(builder: composerAreaBuilder),
      ),
    );

    if (!underlap) {
      final callBanner = _callBanner(floating: false);
      final banner = _pinnedBanner(floating: false);
      final frosted = composerFrosted;
      return Column(
        children: [
          ?callBanner,
          ?banner,
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                if (wallpaper != null)
                  Positioned.fill(
                    child: ChatWallpaperView(wallpaper: wallpaper!),
                  ),
                const Positioned.fill(child: SeasonalSnowLayer()),
                Positioned.fill(child: messagesArea),
                ValueListenableBuilder<double>(
                  valueListenable: composerHeight,
                  builder: (context, height, _) =>
                      _composerPanels(composerTop: frosted ? height : 0),
                ),
                VideoNoteRecordingLayer(controller: note),
                if (frosted)
                  Positioned(left: 0, right: 0, bottom: 0, child: composer),
                SearchOverlay(
                  cs: cs,
                  searchAnim: searchAnim,
                  search: search,
                  onOpenResult: onOpenSearchResult,
                  senderName: searchSenderName,
                  senderAvatar: searchSenderAvatar,
                ),
              ],
            ),
          ),
          if (!frosted) composer,
        ],
      );
    }

    final vignette = chromeVignette;
    final callBanner = _callBanner(floating: true);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (wallpaper != null)
          Positioned.fill(child: ChatWallpaperView(wallpaper: wallpaper!)),
        const Positioned.fill(child: SeasonalSnowLayer()),
        Positioned.fill(child: messagesArea),
        SearchOverlay(
          cs: cs,
          searchAnim: searchAnim,
          search: search,
          onOpenResult: onOpenSearchResult,
          senderName: searchSenderName,
          senderAvatar: searchSenderAvatar,
        ),
        if (vignette) ...[
          if (AppVisualStyle.current.value.glossyChrome)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: MessageListEdgeVignette(
                top: true,
                height: defaultEdgeVignetteHeight,
              ),
            ),
          ValueListenableBuilder<double>(
            valueListenable: composerHeight,
            builder: (context, height, _) => composerPaintsSurface
                ? Positioned(
                    left: 0,
                    right: 0,
                    bottom: height,
                    child: const MessageListEdgeFade(height: 24.0),
                  )
                : Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: MessageListEdgeVignette(top: false, height: height),
                  ),
          ),
        ],
        Positioned(
          top: pinnedBannerTop,
          left: 8,
          right: 8,
          child: AnimatedBuilder(
            animation: searchAnim,
            builder: (context, child) => IgnorePointer(
              ignoring: searchAnim.value > 0,
              child: Opacity(
                opacity: (1 - searchAnim.value).clamp(0.0, 1.0),
                child: child,
              ),
            ),
            child: MeasureSize(
              onHeight: (value) => pinnedBannerHeight.value = value,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (callBanner != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: callBanner,
                    ),
                  buildPinnedAndPill(
                    chat: chat,
                    frosted: effectiveChrome == ChatChromeStyle.transparent,
                    liquidChrome: liquidChrome,
                    backdropKey: pillBackdrop,
                    onTap: onJumpToPinnedMessage,
                    onUnpinRequested: onUnpinCurrentMessage,
                  ),
                ],
              ),
            ),
          ),
        ),
        ValueListenableBuilder<double>(
          valueListenable: composerHeight,
          builder: (context, height, _) => _composerPanels(composerTop: height),
        ),
        VideoNoteRecordingLayer(controller: note),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Builder(
            builder: (context) => MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: composer,
            ),
          ),
        ),
      ],
    );
  }
}
