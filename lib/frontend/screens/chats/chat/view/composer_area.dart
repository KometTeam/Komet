import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:komet/backend/modules/messages.dart'
    show CachedMessage, FileHistoryEntry;
import 'package:komet/frontend/commands/commands.dart' show SlashCommand;
import 'package:komet/core/config/app_chat_chrome.dart';
import 'package:komet/core/config/app_composer_background.dart';
import 'package:komet/core/config/app_composer_style.dart';
import 'package:komet/core/config/app_frost.dart';
import 'package:komet/core/media/clipboard/clipboard_media.dart';
import 'package:komet/models/animoji.dart' show Animoji;
import 'package:komet/models/sticker.dart' show StickerItem;
import 'package:komet/backend/modules/forward_sender.dart';
import 'package:komet/frontend/screens/chats/chat/sticker_panel_controller.dart';
import 'package:komet/frontend/screens/chats/chat/upload_status.dart'
    show UploadStatus;
import 'package:komet/frontend/screens/chats/chat/video_note_controller.dart';
import 'package:komet/frontend/screens/chats/chat/voice_record_controller.dart';
import 'package:komet/frontend/widgets/attachment_panel.dart';
import 'package:komet/frontend/widgets/e2ee_banner.dart';
import 'package:komet/frontend/widgets/format_selection_toolbar.dart';
import 'package:komet/frontend/widgets/rich_message_controller.dart';
import 'package:komet/frontend/widgets/send_options_menu.dart';
import 'package:komet/l10n/app_localizations.dart';

import 'command_arguments_form.dart';
import 'composer_input.dart';
import 'frosted_panel.dart';
import 'selection_bar.dart';
import 'sticker_panel_view.dart';
import 'voice_draft.dart';
import '../../../../../core/config/ios_release.dart';

class ComposerArea extends StatelessWidget {
  final Animation<double> selectionAnim;
  final Animation<double> searchAnim;
  final Animation<double> attachAnim;
  final Animation<double>? trayAnim;
  final StickerPanelController stickers;

  final SlashCommand? selectedCommand;
  final Map<String, TextEditingController> commandArgumentControllers;
  final Map<String, FocusNode> commandArgumentFocusNodes;
  final VoidCallback onCancelSelectedCommand;
  final VoidCallback onSendMessage;

  final ValueNotifier<bool> showAttachmentPanel;
  final VoidCallback onPickFile;
  final Future<bool> Function(int fileId) onSendFileById;

  final bool commentsMode;
  final String chatType;
  final int chatId;
  final String peerName;
  final VoidCallback onOpenEncryption;
  final ChatChromeStyle chrome;
  final bool chromeVignette;
  final BackdropKey? pillBackdrop;
  final BackdropKey? barBackdrop;
  final ValueListenable<CachedMessage?> replyTo;
  final ValueListenable<ForwardRequest?> forward;
  final int myId;
  final ValueListenable<bool> hasText;
  final ValueListenable<UploadStatus> uploadStatus;
  final RichMessageController messageController;
  final FocusNode messageFocusNode;
  final VoiceRecordController voiceRec;
  final VideoNoteController note;
  final VoidCallback onToggleStickerPanel;
  final VoidCallback? onOpenMiniApp;
  final VoidCallback onScheduleMessage;
  final void Function(Rect anchorRect)? onSendOptions;
  final void Function(Rect anchorRect, DraftRecorder recorder)?
  onRecordingSendOptions;
  final ValueListenable<int>? scheduledCount;
  final VoidCallback? onOpenScheduled;
  final VoidCallback onOpenAttach;
  final VoidCallback onOpenAttachScheduled;
  final Future<void> Function(FileHistoryEntry entry) onSendHistory;
  final VoidCallback onCancelReply;
  final VoidCallback onCancelForward;
  final VoidCallback onToggleForwardSender;
  final bool crossChatReplySupported;
  final Future<void> Function() onPickReplyChat;
  final String Function(int ms) formatElapsed;
  final Future<bool> Function()? onPasteMedia;
  final Future<void> Function(KeyboardInsertedContent content) onInsertContent;
  final bool isMuted;
  final VoidCallback onToggleMute;
  final bool channelSubscribed;
  final bool channelSubscribing;
  final bool canPostToChannel;
  final VoidCallback onSubscribe;

  final void Function(StickerItem sticker) onStickerTap;
  final void Function(StickerItem sticker)? onStickerSendSilent;
  final void Function(StickerItem sticker)? onStickerSchedule;
  final SendTargetKind sendTarget;
  final void Function(Animoji animoji) onEmojiTap;

  final ValueListenable<Set<String>> selectedIds;
  final VoidCallback onReplySelected;
  final VoidCallback onForwardSelected;
  final bool forwardDisabled;
  final bool replyDisabled;

  final bool composerFrosted;
  final BotStartPrompt? botStart;

  const ComposerArea({
    super.key,
    this.botStart,
    required this.selectionAnim,
    required this.searchAnim,
    required this.attachAnim,
    this.trayAnim,
    required this.stickers,
    required this.selectedCommand,
    required this.commandArgumentControllers,
    required this.commandArgumentFocusNodes,
    required this.onCancelSelectedCommand,
    required this.onSendMessage,
    required this.showAttachmentPanel,
    required this.onPickFile,
    required this.onSendFileById,
    required this.commentsMode,
    required this.chatType,
    required this.chatId,
    required this.peerName,
    required this.onOpenEncryption,
    required this.chrome,
    required this.chromeVignette,
    required this.pillBackdrop,
    required this.barBackdrop,
    required this.replyTo,
    required this.forward,
    required this.myId,
    required this.hasText,
    required this.uploadStatus,
    required this.messageController,
    required this.messageFocusNode,
    required this.voiceRec,
    required this.note,
    required this.onToggleStickerPanel,
    this.onOpenMiniApp,
    required this.onScheduleMessage,
    this.onSendOptions,
    this.onRecordingSendOptions,
    this.scheduledCount,
    this.onOpenScheduled,
    required this.onOpenAttach,
    required this.onOpenAttachScheduled,
    required this.onSendHistory,
    required this.onCancelReply,
    required this.onCancelForward,
    required this.onToggleForwardSender,
    required this.crossChatReplySupported,
    required this.onPickReplyChat,
    required this.formatElapsed,
    required this.onPasteMedia,
    required this.onInsertContent,
    required this.isMuted,
    required this.onToggleMute,
    required this.channelSubscribed,
    required this.channelSubscribing,
    this.canPostToChannel = false,
    required this.onSubscribe,
    required this.onStickerTap,
    this.onStickerSendSilent,
    this.onStickerSchedule,
    this.sendTarget = SendTargetKind.chat,
    required this.onEmojiTap,
    required this.selectedIds,
    required this.onReplySelected,
    required this.onForwardSelected,
    required this.forwardDisabled,
    this.replyDisabled = false,
    required this.composerFrosted,
  });

  Widget _withBotStart(BuildContext context, Widget bar) {
    final start = botStart;
    if (start == null) return bar;
    return ListenableBuilder(
      listenable: start.revision,
      builder: (context, _) => start.due()
          ? ComposerPillBar(
              label: AppLocalizations.of(context)!.botStart,
              primary: true,
              onTap: start.onStart,
            )
          : bar,
    );
  }

  VoidCallback? get _pasteMediaAction {
    final paste = onPasteMedia;
    if (paste == null || !ClipboardMedia.supported) return null;
    return () => unawaited(paste());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    stickers.safeBottom = MediaQuery.paddingOf(context).bottom;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (chatType == 'DIALOG' && myId != 0)
          E2eeBanner(
            accountId: myId,
            chatId: chatId,
            peerName: peerName,
            onOpenDetails: onOpenEncryption,
          ),
        AnimatedBuilder(
          animation: selectionAnim,
          builder: (context, child) {
            final t = Curves.easeOut.transform(
              selectionAnim.value.clamp(0.0, 1.0),
            );
            if (t == 0) return child!;
            if (t == 1) return const SizedBox.shrink();
            return ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: 1 - t,
                child: Transform.translate(
                  offset: Offset(0, 48 * t),
                  child: Opacity(opacity: 1 - t, child: child),
                ),
              ),
            );
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selectedCommand != null)
                CommandArgumentsForm(
                  key: ValueKey(selectedCommand!.name),
                  command: selectedCommand!,
                  controllers: commandArgumentControllers,
                  focusNodes: commandArgumentFocusNodes,
                  onCancel: onCancelSelectedCommand,
                  onSubmit: onSendMessage,
                ),
              AnimatedBuilder(
                animation: attachAnim,
                builder: (context, _) {
                  if (attachAnim.value == 0) {
                    return const SizedBox.shrink();
                  }
                  final curve = attachAnim.status == AnimationStatus.reverse
                      ? Curves.easeIn
                      : Curves.easeOut;
                  final t = curve.transform(attachAnim.value);
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: ClipRect(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        heightFactor: t,
                        child: Opacity(
                          opacity: t,
                          child: AttachmentPanel(
                            onClose: () => showAttachmentPanel.value = false,
                            onPickFile: onPickFile,
                            onSendById: onSendFileById,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              AnimatedBuilder(
                animation: stickers.anim,
                builder: (context, _) => _withBotStart(
                  context,
                  ComposerInputBar(
                    bottomPadding: stickers.barBottomPadding,
                    chatType: commentsMode ? 'CHAT' : chatType,
                    chrome: chrome,
                    vignette: chromeVignette,
                    style: AppComposerStyle.current.value,
                    background: AppComposerBackground.current.value,
                    backdropKey: pillBackdrop,
                    attachAnim: attachAnim,
                    trayAnim: trayAnim,
                    replyTo: replyTo,
                    forward: forward,
                    myId: myId,
                    hasText: hasText,
                    uploadStatus: uploadStatus,
                    messageController: messageController,
                    messageFocusNode: messageFocusNode,
                    voiceRec: voiceRec,
                    note: note,
                    onToggleStickerPanel: onToggleStickerPanel,
                    onOpenMiniApp: onOpenMiniApp,
                    onSendText: onSendMessage,
                    onScheduleMessage: onScheduleMessage,
                    onSendOptions: onSendOptions,
                    onRecordingSendOptions: onRecordingSendOptions,
                    scheduledCount: scheduledCount,
                    onOpenScheduled: onOpenScheduled,
                    onOpenAttach: onOpenAttach,
                    onOpenAttachScheduled: onOpenAttachScheduled,
                    onSendHistory: onSendHistory,
                    onCancelReply: onCancelReply,
                    onCancelForward: onCancelForward,
                    onToggleForwardSender: onToggleForwardSender,
                    onPickReplyChat: commentsMode || !crossChatReplySupported
                        ? null
                        : () => unawaited(onPickReplyChat()),
                    formatElapsed: formatElapsed,
                    contextMenuBuilder: (_, state) => FormatSelectionToolbar(
                      controller: messageController,
                      editableState: state,
                      onPasteMedia: _pasteMediaAction,
                    ),
                    onPasteMedia: ClipboardMedia.supported
                        ? onPasteMedia
                        : null,
                    onInsertContent: onInsertContent,
                    isMuted: isMuted,
                    onToggleMute: onToggleMute,
                    channelSubscribed: channelSubscribed,
                    canPostToChannel: canPostToChannel,
                    channelSubscribing: channelSubscribing,
                    onSubscribe: onSubscribe,
                    showStickerButton: !commentsMode && selectedCommand == null,
                    stickersShown: stickers.showPanel.value,
                    showAttachButton: !commentsMode && selectedCommand == null,
                    forceSend: commentsMode || selectedCommand != null,
                    readOnly: selectedCommand != null,
                    hintText: selectedCommand != null
                        ? AppLocalizations.of(context)!.composerHintCommandArgs
                        : commentsMode
                        ? AppLocalizations.of(context)!.composerHintComment
                        : null,
                  ),
                ),
              ),
              StickerPanelView(
                stickers: stickers,
                onStickerTap: onStickerTap,
                onStickerSendSilent: onStickerSendSilent,
                onStickerSchedule: onStickerSchedule,
                sendTarget: sendTarget,
                onEmojiTap: onEmojiTap,
              ),
            ],
          ),
        ),
        AnimatedBuilder(
          animation: selectionAnim,
          builder: (context, child) {
            final t = Curves.easeOut.transform(
              selectionAnim.value.clamp(0.0, 1.0),
            );
            if (t == 0) return const SizedBox.shrink();
            return ClipRect(
              child: Align(
                alignment: Alignment.bottomCenter,
                heightFactor: t,
                child: Opacity(opacity: t, child: child),
              ),
            );
          },
          child: ValueListenableBuilder<Set<String>>(
            valueListenable: selectedIds,
            builder: (context, selected, _) => SelectionBottomBar(
              cs: cs,
              selected: selected,
              onReply: onReplySelected,
              onForward: onForwardSelected,
              allowForward: !forwardDisabled,
              allowReply: !replyDisabled,
            ),
          ),
        ),
      ],
    );
    Widget wrapChrome(Widget child) {
      if (composerFrosted) {
        if (ComposerChrome.isGlossy(AppComposerStyle.current.value)) {
          return child;
        }
        return FrostedPanel(
          sigma: AppFrost.sigma,
          tint: AppFrost.glassTint(cs),
          border: Border(top: AppFrost.hairline(cs)),
          backdropKey: barBackdrop,
          child: child,
        );
      }
      if (chrome != ChatChromeStyle.blur) return child;
      return FrostedPanel(
        tint: AppFrost.blurPanelTint(cs),
        border: Border(top: AppFrost.hairline(cs)),
        backdropKey: barBackdrop,
        child: child,
      );
    }

    final base = TextFieldTapRegion(
      enabled: IosRelease.isIOS,
      child: wrapChrome(content),
    );
    return AnimatedBuilder(
      animation: searchAnim,
      builder: (context, _) {
        final s = Curves.easeOut.transform(searchAnim.value.clamp(0.0, 1.0));
        if (s == 0) return base;
        if (s >= 1) return const SizedBox.shrink();
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: 1 - s,
            child: Opacity(
              opacity: 1 - s,
              child: IgnorePointer(child: base),
            ),
          ),
        );
      },
    );
  }
}
