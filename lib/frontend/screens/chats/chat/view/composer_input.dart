import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/config/app_chat_chrome.dart';
import 'package:komet/core/config/app_colors.dart';
import 'package:komet/core/config/app_composer_background.dart';
import 'package:komet/core/config/app_composer_style.dart';
import 'package:komet/core/config/app_frost.dart';
import 'package:komet/core/config/app_send_on_enter.dart';
import 'package:komet/core/config/input_platform.dart';
import 'package:komet/backend/modules/forward_sender.dart';
import 'package:komet/frontend/screens/chats/chat/upload_status.dart';
import 'package:komet/frontend/screens/chats/chat/video_note_controller.dart';
import 'package:komet/frontend/screens/chats/chat/voice_record_controller.dart';
import 'package:komet/frontend/screens/chats/chat/view/recording_options_sheet.dart';
import 'package:komet/frontend/screens/chats/chat/view/voice_draft.dart';
import 'package:komet/frontend/widgets/composer_morph_icon.dart';
import 'package:komet/frontend/widgets/glossy_pill.dart';
import 'package:komet/frontend/widgets/liquid_glass.dart';
import 'package:komet/frontend/widgets/sender_badge.dart';
import 'package:komet/frontend/widgets/selection_toolbar.dart';
import 'package:komet/frontend/widgets/lottie_slash_icon.dart';
import 'package:komet/frontend/widgets/paste_media_scope.dart';
import 'package:komet/frontend/widgets/reply_preview.dart';
import 'package:komet/frontend/widgets/rich_message_controller.dart';
import 'package:komet/frontend/widgets/send_options_menu.dart';
import 'package:komet/l10n/app_localizations.dart';

import 'composer_metrics.dart';

class ComposerInputBar extends StatelessWidget {
  const ComposerInputBar({
    super.key,
    required this.chatType,
    required this.chrome,
    required this.style,
    required this.background,
    this.backdropKey,
    required this.attachAnim,
    this.trayAnim,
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
    required this.onSendText,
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
    this.onPickReplyChat,
    required this.formatElapsed,
    required this.contextMenuBuilder,
    this.onPasteMedia,
    this.onInsertContent,
    required this.isMuted,
    required this.onToggleMute,
    this.channelSubscribed = true,
    this.channelSubscribing = false,
    this.canPostToChannel = false,
    this.onSubscribe,
    this.showStickerButton = true,
    this.stickersShown = false,
    this.showAttachButton = true,
    this.forceSend = false,
    this.readOnly = false,
    this.hintText,
    required this.bottomPadding,
    this.vignette = false,
  });

  final String chatType;
  final ChatChromeStyle chrome;
  final ComposerStyle style;
  final ComposerBackground background;
  final BackdropKey? backdropKey;
  final Animation<double> attachAnim;
  final Animation<double>? trayAnim;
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
  final VoidCallback onSendText;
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
  final VoidCallback? onPickReplyChat;
  final String Function(int ms) formatElapsed;
  final Widget Function(BuildContext, EditableTextState) contextMenuBuilder;
  final Future<bool> Function()? onPasteMedia;
  final Future<void> Function(KeyboardInsertedContent content)? onInsertContent;
  final bool isMuted;
  final VoidCallback onToggleMute;
  final bool channelSubscribed;
  final bool channelSubscribing;
  final bool canPostToChannel;
  final VoidCallback? onSubscribe;
  final bool showStickerButton;
  final bool stickersShown;
  final bool showAttachButton;
  final bool forceSend;
  final bool readOnly;
  final String? hintText;
  final double bottomPadding;
  final bool vignette;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ForwardRequest?>(
      valueListenable: forward,
      builder: (context, request, _) => _build(context, request),
    );
  }

  void _sendIfReady(bool hasForward) {
    if (hasText.value || hasForward || forceSend) onSendText();
  }

  KeyEventResult _handleEnter(
    KeyEvent event, {
    required bool sendOnEnter,
    required bool hasForward,
  }) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.enter) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final sends =
        sendOnEnter || keyboard.isControlPressed || keyboard.isMetaPressed;
    if (!sends || keyboard.isShiftPressed) return KeyEventResult.ignored;
    _sendIfReady(hasForward);
    return KeyEventResult.handled;
  }

  Widget _textField(ColorScheme cs, bool hasForward) {
    return ValueListenableBuilder<bool>(
      valueListenable: AppSendOnEnter.current,
      builder: (context, sendOnEnter, _) {
        final showsSendKey = sendOnEnter && isTouchPlatform;
        return Focus(
          onKeyEvent: (_, event) => _handleEnter(
            event,
            sendOnEnter: sendOnEnter,
            hasForward: hasForward,
          ),
          child: PasteMediaScope(
            onPaste: onPasteMedia,
            child: TextField(
              controller: messageController,
              focusNode: messageFocusNode,
              readOnly: readOnly,
              style: TextStyle(color: cs.onSurface, fontSize: 16),
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textInputAction: showsSendKey
                  ? TextInputAction.send
                  : TextInputAction.newline,
              onEditingComplete: showsSendKey
                  ? () => _sendIfReady(hasForward)
                  : null,
              textCapitalization: TextCapitalization.sentences,
              textAlignVertical: TextAlignVertical.center,
              contextMenuBuilder: contextMenuBuilder,
              contentInsertionConfiguration: _insertionConfig(onInsertContent),
              decoration: InputDecoration(
                hintText:
                    hintText ??
                    AppLocalizations.of(context)?.composerHintMessage,
                hintStyle: TextStyle(color: cs.onSurfaceVariant, fontSize: 16),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _build(BuildContext context, ForwardRequest? request) {
    final cs = Theme.of(context).colorScheme;
    final mutedIcon = cs.onSurfaceVariant.withValues(alpha: 0.85);
    final hasForward = request != null;

    final isChannel = chatType == "CHANNEL";
    final isGroup = chatType == "CHAT" || chatType == "GROUP";
    if ((isChannel || isGroup) && !hasForward && !channelSubscribed) {
      final l10n = AppLocalizations.of(context)!;
      return ComposerPillBar(
        label: isChannel
            ? l10n.chatInfoActionSubscribe
            : l10n.chatInfoActionJoin,
        primary: true,
        busy: channelSubscribing,
        onTap: onSubscribe,
      );
    }

    // Regular channel members can't post — show the mute toggle instead of
    // a composer. Groups always keep the real composer once joined.
    if (isChannel && !hasForward && !canPostToChannel) {
      final l10n = AppLocalizations.of(context)!;
      return ComposerPillBar(
        label: isMuted
            ? l10n.notificationsFkmEnableLabel
            : l10n.composerInputMuteNotifications,
        onTap: onToggleMute,
      );
    }

    final bar = SafeArea(
      bottom: false,
      minimum: EdgeInsets.only(bottom: bottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _messagePreview(context, cs, request),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: _barSideInset,
              vertical: _barVerticalInset,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (onOpenMiniApp != null) ...[
                  _actionSurface(
                    color: cs.primary,
                    onTap: onOpenMiniApp,
                    borderSide: BorderSide.none,
                    child: SizedBox(
                      width: _controlSize,
                      height: _controlSize,
                      child: Center(
                        child: Icon(
                          Symbols.apps,
                          color: cs.onPrimary,
                          size: 24,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: _actionGap),
                ],
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    constraints: BoxConstraints(
                      minHeight: _controlSize,
                      maxHeight: 180,
                    ),
                    child: _fieldSurface(
                      cs,
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          AnimatedBuilder(
                            animation: Listenable.merge([
                              voiceRec.isRecording,
                              note.isRecording,
                            ]),
                            builder: (context, child) {
                              final recording =
                                  voiceRec.isRecording.value ||
                                  note.isRecording.value;
                              return IgnorePointer(
                                ignoring: recording,
                                child: AnimatedOpacity(
                                  opacity: recording ? 0 : 1,
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOut,
                                  child: child,
                                ),
                              );
                            },
                            child: AnimatedBuilder(
                              animation: attachAnim,
                              builder: (context, child) {
                                final t = attachAnim.value;
                                return IgnorePointer(
                                  ignoring: t > 0.5,
                                  child: Opacity(
                                    opacity: (1 - t).clamp(0.0, 1.0),
                                    child: child,
                                  ),
                                );
                              },
                              child: Padding(
                                padding: EdgeInsets.only(
                                  left: _fieldSideInset,
                                  right: _fieldTrailingInset,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    if (showStickerButton) ...[
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: onToggleStickerPanel,
                                        child: ComposerMorphIcon(
                                          action: stickersShown
                                              ? ComposerAction.keyboard
                                              : ComposerAction.stickers,
                                          color: mutedIcon,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                    ],
                                    Expanded(child: _textField(cs, hasForward)),
                                    if (scheduledCount != null &&
                                        onOpenScheduled != null)
                                      _ScheduledComposerButton(
                                        count: scheduledCount!,
                                        color: mutedIcon,
                                        badgeColor: cs.primary,
                                        onTap: onOpenScheduled!,
                                      ),
                                    if (showAttachButton)
                                      _AttachButton(
                                        onOpen: onOpenAttach,
                                        onLongOpen: onOpenAttachScheduled,
                                        uploadStatus: uploadStatus,
                                        mutedIcon: mutedIcon,
                                        cs: cs,
                                        slot: _attachSlot,
                                        leading: _attachLeading,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: SizedBox(
                              height: _controlSize,
                              child: AnimatedBuilder(
                                animation: attachAnim,
                                builder: (context, child) {
                                  final t = attachAnim.value;
                                  return IgnorePointer(
                                    ignoring: t < 0.5,
                                    child: Opacity(
                                      opacity: t.clamp(0.0, 1.0),
                                      child: child,
                                    ),
                                  );
                                },
                                child: _HistoryStrip(
                                  anim: attachAnim,
                                  cs: cs,
                                  onTapEntry: onSendHistory,
                                ),
                              ),
                            ),
                          ),
                          Positioned.fill(
                            child: AnimatedBuilder(
                              animation: Listenable.merge([
                                voiceRec.isRecording,
                                note.isRecording,
                              ]),
                              builder: (context, _) {
                                final video = note.isRecording.value;
                                final recording =
                                    video || voiceRec.isRecording.value;
                                return IgnorePointer(
                                  ignoring: !recording,
                                  child: AnimatedSlide(
                                    offset: recording
                                        ? Offset.zero
                                        : const Offset(0.06, 0),
                                    duration: const Duration(milliseconds: 200),
                                    curve: Curves.easeOutCubic,
                                    child: AnimatedOpacity(
                                      opacity: recording ? 1 : 0,
                                      duration: const Duration(
                                        milliseconds: 180,
                                      ),
                                      curve: Curves.easeOut,
                                      child: _recordingIndicator(cs, video),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                AnimatedBuilder(
                  animation: _actionCollapse,
                  builder: (context, child) {
                    final t = _actionCollapsed;
                    return ClipRect(
                      clipper: _ButtonClipper(t),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        widthFactor: (1 - t).clamp(0.0, 1.0),
                        child: IgnorePointer(ignoring: t > 0.5, child: child),
                      ),
                    );
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(width: _actionGap),
                      AnimatedBuilder(
                        animation: _actionCollapse,
                        builder: (context, child) {
                          final t = _actionCollapsed;
                          return Transform.translate(
                            offset: Offset(t * 80, 0),
                            child: Opacity(
                              opacity: (1 - t * 1.5).clamp(0.0, 1.0),
                              child: child,
                            ),
                          );
                        },
                        child: ValueListenableBuilder<bool>(
                          valueListenable: hasText,
                          builder: (context, hasText, _) =>
                              ValueListenableBuilder<bool>(
                                valueListenable: voiceRec.locked,
                                builder: (context, voiceLocked, _) =>
                                    ValueListenableBuilder<bool>(
                                      valueListenable: voiceRec.isRecording,
                                      builder: (context, voiceRecording, _) =>
                                          AnimatedBuilder(
                                            animation: Listenable.merge([
                                              note.videoNoteMode,
                                              note.isRecording,
                                              note.locked,
                                              note.paused,
                                              voiceRec.paused,
                                            ]),
                                            builder: (context, _) {
                                              final videoMode =
                                                  note.videoNoteMode.value;
                                              final noteRecording =
                                                  note.isRecording.value;
                                              final recording =
                                                  voiceRecording ||
                                                  noteRecording;
                                              final locked = noteRecording
                                                  ? note.locked.value
                                                  : voiceLocked;
                                              final draft = noteRecording
                                                  ? note.paused.value
                                                  : voiceRecording &&
                                                        voiceRec.paused.value;
                                              final recordTint = draft
                                                  ? cs.primary
                                                  : cs.error;
                                              final sendMode =
                                                  hasText ||
                                                  hasForward ||
                                                  locked ||
                                                  forceSend;
                                              final canSendOptions =
                                                  (hasText || hasForward) &&
                                                  !forceSend;
                                              final openSendOptions =
                                                  onSendOptions;
                                              final openRecordingOptions =
                                                  onRecordingSendOptions;
                                              final pill = Builder(
                                                builder: (btnContext) => _actionSurface(
                                                  color: _flat
                                                      ? Colors.transparent
                                                      : recording
                                                      ? recordTint
                                                      : _frost
                                                      ? AppFrost.glassTint(cs)
                                                      : cs.surfaceContainerHighest,
                                                  onTap:
                                                      (hasText ||
                                                          hasForward ||
                                                          forceSend)
                                                      ? onSendText
                                                      : locked
                                                      ? () => noteRecording
                                                            ? note.stop(
                                                                cancel: false,
                                                              )
                                                            : voiceRec.stop(
                                                                cancel: false,
                                                              )
                                                      : null,
                                                  onLongPress: canSendOptions
                                                      ? () {
                                                          if (openSendOptions !=
                                                              null) {
                                                            final rect =
                                                                globalRectOf(
                                                                  btnContext,
                                                                );
                                                            if (rect != null) {
                                                              openSendOptions(
                                                                rect,
                                                              );
                                                            }
                                                            return;
                                                          }
                                                          if (hasText &&
                                                              !hasForward) {
                                                            onScheduleMessage();
                                                          }
                                                        }
                                                      : recording && locked
                                                      ? () {
                                                          final active =
                                                              noteRecording
                                                              ? note
                                                              : voiceRec;
                                                          if (openRecordingOptions !=
                                                              null) {
                                                            final rect =
                                                                globalRectOf(
                                                                  btnContext,
                                                                );
                                                            if (rect != null) {
                                                              openRecordingOptions(
                                                                rect,
                                                                active,
                                                              );
                                                            }
                                                            return;
                                                          }
                                                          sendRecordingWithOptions(
                                                            context,
                                                            active,
                                                          );
                                                        }
                                                      : null,
                                                  child: SizedBox(
                                                    width: _controlSize,
                                                    height: _controlSize,
                                                    child: Center(
                                                      child: ComposerMorphIcon(
                                                        action: sendMode
                                                            ? ComposerAction
                                                                  .send
                                                            : videoMode
                                                            ? ComposerAction
                                                                  .videocam
                                                            : ComposerAction
                                                                  .mic,
                                                        color: recording
                                                            ? (_flat
                                                                  ? recordTint
                                                                  : draft
                                                                  ? cs.onPrimary
                                                                  : cs.onError)
                                                            : sendMode
                                                            ? cs.primary
                                                            : _flat
                                                            ? cs.onSurfaceVariant
                                                            : cs.onSurface,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              );
                                              final visual =
                                                  _recordingButtonVisual(
                                                    pill: pill,
                                                    cs: cs,
                                                    active:
                                                        recording && !locked,
                                                  );
                                              final voiceEnabled =
                                                  !sendMode && !forceSend;
                                              return GestureDetector(
                                                onSecondaryTapUp:
                                                    canSendOptions &&
                                                        openSendOptions != null
                                                    ? (details) =>
                                                          openSendOptions(
                                                            anchorRectAt(
                                                              details
                                                                  .globalPosition,
                                                            ),
                                                          )
                                                    : recording &&
                                                          locked &&
                                                          openRecordingOptions !=
                                                              null
                                                    ? (details) =>
                                                          openRecordingOptions(
                                                            anchorRectAt(
                                                              details
                                                                  .globalPosition,
                                                            ),
                                                            noteRecording
                                                                ? note
                                                                : voiceRec,
                                                          )
                                                    : null,
                                                onTap: voiceEnabled
                                                    ? note.toggleMode
                                                    : null,
                                                onLongPressStart: voiceEnabled
                                                    ? (_) => videoMode
                                                          ? note.start()
                                                          : voiceRec.start()
                                                    : null,
                                                onLongPressMoveUpdate:
                                                    voiceEnabled
                                                    ? (d) => videoMode
                                                          ? note.handleDrag(
                                                              d.offsetFromOrigin,
                                                            )
                                                          : voiceRec.handleDrag(
                                                              d.offsetFromOrigin,
                                                            )
                                                    : null,
                                                onLongPressEnd: voiceEnabled
                                                    ? (_) => videoMode
                                                          ? note.handleEnd()
                                                          : voiceRec.handleEnd()
                                                    : null,
                                                child: VoicePauseAnchor(
                                                  recorders: [voiceRec, note],
                                                  child: visual,
                                                ),
                                              );
                                            },
                                          ),
                                    ),
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return SelectionToolbarFloor(child: _barSurface(cs, bar));
  }

  ComposerMetrics get _metrics => ComposerMetrics.of(style);

  Animation<double>? get _trayCollapse =>
      _metrics.trayHidesAction ? trayAnim : null;

  Listenable get _actionCollapse =>
      Listenable.merge([attachAnim, ?_trayCollapse]);

  double get _actionCollapsed {
    final tray = Curves.easeOutCubic.transform(
      (_trayCollapse?.value ?? 0).clamp(0.0, 1.0),
    );
    return attachAnim.value > tray ? attachAnim.value : tray;
  }

  bool get _flat => !_metrics.glossy;

  bool get _frost => ComposerMaterial.isFrost(background);

  bool get _liquid => ComposerMaterial.isLiquid(background);

  bool get _translucent => _frost || _liquid;

  double get _controlSize => _metrics.controlSize;

  double get _barSideInset => _metrics.barSideInset;

  double get _barVerticalInset => _metrics.barVerticalInset;

  double get _fieldSideInset => _flat ? 12 : 14;

  double get _fieldTrailingInset => _flat ? 0 : 14;

  double get _actionGap => _flat ? 0 : 8;

  double get _attachSlot => _flat ? 48 : 36;

  double get _attachLeading => _flat ? 0 : 12;

  Widget _barSurface(ColorScheme cs, Widget child) {
    if (!_flat || _translucent) return child;
    if (chrome == ChatChromeStyle.blur) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        border: vignette ? null : Border(top: AppFrost.hairline(cs)),
      ),
      child: child,
    );
  }

  Color _solidPillColor(ColorScheme cs) => ComposerMetrics.solidPillColor(cs);

  BorderSide _pillBorder(ColorScheme cs) => ComposerMetrics.pillBorder(cs);

  Widget _fieldSurface(ColorScheme cs, Widget child) {
    if (_flat) return child;
    return GlossyPill(
      color: _translucent ? AppFrost.glassTint(cs) : _solidPillColor(cs),
      blurSigma: _frost ? AppFrost.sigma : null,
      liquid: _liquid,
      backdropKey: backdropKey,
      borderRadius: BorderRadius.circular(28),
      depth: 8,
      borderSide: _pillBorder(cs),
      child: child,
    );
  }

  Widget _actionSurface({
    required Color color,
    required Widget child,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
    BorderSide? borderSide,
  }) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, tinted, _) => _actionSurfaceOf(
        color: tinted ?? color,
        onTap: onTap,
        onLongPress: onLongPress,
        borderSide: borderSide,
        child: child,
      ),
    );
  }

  Widget _actionSurfaceOf({
    required Color color,
    required Widget child,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
    BorderSide? borderSide,
  }) {
    if (_flat) {
      return Material(
        color: color,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, onLongPress: onLongPress, child: child),
      );
    }
    return GlossyPill(
      color: color,
      blurSigma: _frost ? AppFrost.sigma : null,
      liquid: _liquid,
      backdropKey: backdropKey,
      borderRadius: BorderRadius.circular(_controlSize / 2),
      borderSide: borderSide,
      onTap: onTap,
      onLongPress: onLongPress,
      keepInkLayer: true,
      depth: 8,
      child: child,
    );
  }

  Widget _replyIconButton(ColorScheme cs) {
    final icon = Icon(Symbols.reply, size: 20, color: cs.primary);
    if (onPickReplyChat == null) return icon;
    return InkWell(
      onTap: onPickReplyChat,
      customBorder: const CircleBorder(),
      child: Padding(padding: const EdgeInsets.all(4), child: icon),
    );
  }

  Widget _messagePreview(
    BuildContext context,
    ColorScheme cs,
    ForwardRequest? request,
  ) {
    if (request != null) return _forwardPreview(context, cs, request);
    return _replyPreview(cs);
  }

  Widget _forwardPreview(
    BuildContext context,
    ColorScheme cs,
    ForwardRequest request,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final messages = request.messages;
    final hideSender = request.hideSender;
    final first = messages.first;
    final senderName = ContactCache.get(first.senderId);
    final info = ReplyInfo(
      senderId: first.senderId,
      text: first.text,
      attachments: first.attachments,
    );
    final preview = info.previewText();
    final visual = ReplyPreview.of(
      text: first.text,
      attachments: first.attachments,
    );
    final title = hideSender
        ? messages.length == 1
              ? l10n.forwardWithoutSender
              : l10n.forwardWithoutSenderCount(messages.length)
        : messages.length == 1
        ? first.senderId == myId
              ? l10n.composerInputForwardFromYou
              : senderName == null
              ? l10n.composerInputForwardMessage
              : l10n.composerInputForwardFrom(senderName)
        : l10n.composerInputForwardCount(messages.length);
    final senderToggleColor = hideSender
        ? cs.primary
        : request.canHideSender
        ? cs.onSurfaceVariant
        : cs.onSurfaceVariant.withValues(alpha: 0.38);
    final row = Padding(
      padding: _previewPadding,
      child: Row(
        children: [
          Icon(Symbols.forward, size: 20, color: cs.primary),
          const SizedBox(width: 10),
          Container(width: 2, height: 34, color: cs.primary),
          const SizedBox(width: 10),
          _previewThumb(cs, visual),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (preview.isNotEmpty) _previewLine(cs, visual, preview),
              ],
            ),
          ),
          IconButton(
            tooltip: hideSender
                ? l10n.forwardShowSender
                : l10n.forwardHideSender,
            icon: LottieSlashIcon(
              asset: 'assets/lottie/ic_person_on_to_off.json',
              slashed: hideSender,
              color: senderToggleColor,
              size: 20,
            ),
            onPressed: onToggleForwardSender,
          ),
          IconButton(
            icon: const Icon(Symbols.close, size: 20),
            color: cs.onSurfaceVariant,
            onPressed: onCancelForward,
          ),
        ],
      ),
    );
    return _previewSurface(cs, row);
  }

  Widget _replyPreview(ColorScheme cs) {
    return ValueListenableBuilder<CachedMessage?>(
      valueListenable: replyTo,
      builder: (context, reply, _) {
        if (reply == null) return const SizedBox.shrink();
        final l10n = AppLocalizations.of(context)!;
        final name = reply.senderId == myId
            ? l10n.callParticipantYou
            : (ContactCache.get(reply.senderId) ?? l10n.composerHintMessage);
        final info = ReplyInfo(
          senderId: reply.senderId,
          text: reply.text,
          attachments: reply.attachments,
        );
        final preview = info.previewText();
        final visual = ReplyPreview.of(
          text: reply.text,
          attachments: reply.attachments,
        );
        final row = Padding(
          padding: _previewPadding,
          child: Row(
            children: [
              _replyIconButton(cs),
              const SizedBox(width: 10),
              Container(width: 2, height: 34, color: cs.primary),
              const SizedBox(width: 10),
              _previewThumb(cs, visual),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            l10n.composerInputReplyTo(name),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: cs.primary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (reply.senderId != myId)
                          SenderBadge(senderId: reply.senderId, size: 13),
                      ],
                    ),
                    if (preview.isNotEmpty) _previewLine(cs, visual, preview),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Symbols.close, size: 20),
                color: cs.onSurfaceVariant,
                onPressed: onCancelReply,
              ),
            ],
          ),
        );
        return _previewSurface(cs, row);
      },
    );
  }

  static const double _previewThumbSide = 34;

  Widget _previewThumb(ColorScheme cs, ReplyPreview preview) {
    if (!preview.hasMedia) return const SizedBox.shrink();
    const size = Size(_previewThumbSide, _previewThumbSide);
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: preview.thumbnail(size: size, cs: cs, radius: 6),
    );
  }

  Widget _previewLine(ColorScheme cs, ReplyPreview preview, String text) {
    final icon = preview.hasMedia ? null : preview.icon;
    final style = TextStyle(color: cs.onSurfaceVariant, fontSize: 13);
    if (icon == null) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: cs.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
  }

  bool get _previewFloats =>
      !_flat && !_translucent && chrome != ChatChromeStyle.transparent;

  EdgeInsets get _previewPadding => _previewFloats
      ? const EdgeInsets.fromLTRB(16, 4, 6, 4)
      : const EdgeInsets.fromLTRB(16, 6, 8, 2);

  Widget _previewSurface(ColorScheme cs, Widget child) {
    if (_previewFloats) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          _barSideInset,
          _barVerticalInset,
          _barSideInset,
          0,
        ),
        child: GlossyPill(
          color: _solidPillColor(cs),
          borderRadius: BorderRadius.circular(28),
          depth: 8,
          borderSide: _pillBorder(cs),
          child: child,
        ),
      );
    }
    if (_flat && _translucent) return child;
    if (!_translucent && chrome != ChatChromeStyle.transparent) return child;
    return GlassSurface(
      liquid: _liquid,
      frostTint: AppFrost.glassTint(cs),
      border: Border(top: AppFrost.hairline(cs)),
      backdropKey: backdropKey,
      child: child,
    );
  }

  Widget _recordingButtonVisual({
    required Widget pill,
    required ColorScheme cs,
    required bool active,
  }) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: active ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, a, _) {
        return ValueListenableBuilder<double>(
          valueListenable: voiceRec.amplitude,
          builder: (context, amp, _) => TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: a <= 0.001 ? 0.0 : amp),
            duration: const Duration(milliseconds: 110),
            builder: (context, v, _) {
              final glow = a * (88.0 + v * 76.0);
              return Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Positioned(
                    left: _controlSize / 2 - glow / 2,
                    top: _controlSize / 2 - glow / 2,
                    child: Container(
                      width: glow,
                      height: glow,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: cs.error.withValues(
                          alpha: a * (0.16 + v * 0.12),
                        ),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: note.isRecording,
                    builder: (context, video, _) => _lockChip(
                      cs,
                      a,
                      video ? note.lockDrag : voiceRec.lockDrag,
                    ),
                  ),
                  Transform.scale(
                    scale: 1.0 + a * 0.14 + a * v * 0.24,
                    child: pill,
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _lockChip(
    ColorScheme cs,
    double reveal,
    ValueListenable<double> lockDrag,
  ) {
    return Positioned(
      bottom: _controlSize + 8,
      child: ValueListenableBuilder<double>(
        valueListenable: lockDrag,
        builder: (context, lock, _) => Opacity(
          opacity: (reveal * (0.5 + lock * 0.5)).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, lock * 12),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
              decoration: BoxDecoration(
                color: Color.alphaBlend(
                  cs.surfaceContainerHighest.withValues(alpha: 0.96),
                  cs.surface,
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 6,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Symbols.lock,
                    size: 16,
                    color: lock > 0.6 ? cs.primary : cs.onSurfaceVariant,
                  ),
                  Icon(
                    Symbols.keyboard_arrow_up,
                    size: 14,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _recordingIndicator(ColorScheme cs, bool video) {
    final DraftRecorder recorder = video ? note : voiceRec;
    return ValueListenableBuilder<bool>(
      valueListenable: recorder.paused,
      builder: (context, paused, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: paused
            ? Padding(
                key: const ValueKey('voice-draft'),
                padding: EdgeInsets.symmetric(horizontal: _fieldSideInset - 4),
                child: VoiceDraftStrip(
                  recorder: recorder,
                  height: _controlSize - 12,
                ),
              )
            : KeyedSubtree(
                key: const ValueKey('voice-live'),
                child: _liveIndicator(cs, video),
              ),
      ),
    );
  }

  Widget _liveIndicator(ColorScheme cs, bool video) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: _fieldSideInset),
      child: Row(
        children: [
          if (video)
            _RecordingDot(color: cs.error)
          else
            ValueListenableBuilder<double>(
              valueListenable: voiceRec.amplitude,
              builder: (context, amp, child) => TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: amp),
                duration: const Duration(milliseconds: 120),
                builder: (context, v, child) =>
                    Transform.scale(scale: 1.0 + v * 0.7, child: child),
                child: child,
              ),
              child: _RecordingDot(color: cs.error),
            ),
          const SizedBox(width: 12),
          ValueListenableBuilder<int>(
            valueListenable: video ? note.elapsedMs : voiceRec.elapsedMs,
            builder: (context, ms, _) => Text(
              formatElapsed(ms),
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 16,
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: ValueListenableBuilder<double>(
              valueListenable: video ? note.cancelDrag : voiceRec.cancelDrag,
              builder: (context, drag, _) {
                final l10n = AppLocalizations.of(context)!;
                if (video) {
                  return Opacity(
                    opacity: (0.55 + drag * 0.45).clamp(0.0, 1.0),
                    child: Center(
                      child: Text(
                        l10n.composerInputSwipeToCancel,
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  );
                }
                if (drag > 0.01) {
                  return Opacity(
                    opacity: (0.45 + drag * 0.55).clamp(0.0, 1.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Icon(
                          Symbols.arrow_back,
                          size: 16,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          l10n.chatInfoActionCancel,
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return SizedBox(
                  height: 26,
                  child: ValueListenableBuilder<int>(
                    valueListenable: voiceRec.waveRev,
                    builder: (context, _, _) => RepaintBoundary(
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _LiveWavePainter(
                          amps: voiceRec.amps,
                          color: cs.primary.withValues(alpha: 0.85),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 8),
          ValueListenableBuilder<bool>(
            valueListenable: video ? note.locked : voiceRec.locked,
            builder: (context, locked, _) => locked
                ? GestureDetector(
                    onTap: () => video
                        ? note.stop(cancel: true)
                        : voiceRec.stop(cancel: true),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(Symbols.delete, size: 22, color: cs.error),
                    ),
                  )
                : video
                ? const SizedBox.shrink()
                : Text(
                    AppLocalizations.of(
                      context,
                    )!.composerInputSwipeToCancelHint,
                    style: TextStyle(color: cs.mutedText, fontSize: 11),
                  ),
          ),
        ],
      ),
    );
  }
}

const List<String> _insertableMimeTypes = [
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
];

ContentInsertionConfiguration? _insertionConfig(
  Future<void> Function(KeyboardInsertedContent content)? onInsert,
) {
  if (onInsert == null) return null;
  return ContentInsertionConfiguration(
    allowedMimeTypes: _insertableMimeTypes,
    onContentInserted: onInsert,
  );
}

class _AttachButton extends StatelessWidget {
  final VoidCallback onOpen;
  final VoidCallback onLongOpen;
  final ValueListenable<UploadStatus> uploadStatus;
  final Color mutedIcon;
  final ColorScheme cs;
  final double slot;
  final double leading;

  const _AttachButton({
    required this.onOpen,
    required this.onLongOpen,
    required this.uploadStatus,
    required this.mutedIcon,
    required this.cs,
    required this.slot,
    required this.leading,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UploadStatus>(
      valueListenable: uploadStatus,
      builder: (context, status, _) {
        final iconColor = status.awaitingResponse
            ? cs.primary
            : (status.active
                  ? cs.onSurfaceVariant.withValues(alpha: 0.5)
                  : mutedIcon);
        final disabled = status.active;
        return SizedBox(
          width: slot,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: disabled ? null : onOpen,
            onLongPress: disabled ? null : onLongOpen,
            child: Padding(
              padding: EdgeInsets.only(left: leading),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (status.active)
                    SizedBox(
                      width: 30,
                      height: 30,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: status.progressValue,
                        color: cs.primary,
                      ),
                    ),
                  Icon(
                    Symbols.attachment,
                    color: iconColor,
                    size: 22,
                    weight: 400,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HistoryStrip extends StatelessWidget {
  final Animation<double> anim;
  final ColorScheme cs;
  final Future<void> Function(FileHistoryEntry entry) onTapEntry;

  const _HistoryStrip({
    required this.anim,
    required this.cs,
    required this.onTapEntry,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<FileHistoryEntry>>(
      valueListenable: FileHistoryCache.notifier,
      builder: (context, history, _) {
        if (history.isEmpty) {
          return Center(
            child: AnimatedBuilder(
              animation: anim,
              builder: (context, _) {
                final v = anim.value.clamp(0.0, 1.0);
                return Opacity(
                  opacity: v,
                  child: Text(
                    AppLocalizations.of(context)!.composerInputHistoryEmpty,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  ),
                );
              },
            ),
          );
        }
        return ListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          itemCount: history.length,
          itemBuilder: (ctx, idx) {
            final e = history[idx];
            final startInterval = (idx * 0.05).clamp(0.0, 0.45);
            return AnimatedBuilder(
              animation: anim,
              builder: (context, child) {
                final raw = ((anim.value - startInterval) / 0.45).clamp(
                  0.0,
                  1.0,
                );
                final v = Curves.easeOutCubic.transform(raw);
                return Opacity(
                  opacity: v,
                  child: Transform.translate(
                    offset: Offset(-14 * (1 - v), 0),
                    child: child,
                  ),
                );
              },
              child: Container(
                width: 54,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.3),
                  ),
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onTapEntry(e),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _iconForFilename(e.filename),
                              color: cs.onSurfaceVariant,
                              size: 22,
                            ),
                            const SizedBox(height: 2),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                              ),
                              child: Text(
                                _labelForEntry(e),
                                style: TextStyle(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 9,
                                ),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: -2,
                      right: -2,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => FileHistoryCache.remove(e.fileId),
                        child: Container(
                          width: 18,
                          height: 18,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: cs.outlineVariant.withValues(alpha: 0.5),
                              width: 0.5,
                            ),
                          ),
                          child: Icon(
                            Symbols.close,
                            size: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _ButtonClipper extends CustomClipper<Rect> {
  final double t;
  const _ButtonClipper(this.t);

  @override
  Rect getClip(Size size) {
    if (t <= 0.001) {
      return Rect.fromLTRB(-120, -260, size.width + 120, size.height + 40);
    }
    return Rect.fromLTRB(0, 0, size.width, size.height);
  }

  @override
  bool shouldReclip(_ButtonClipper old) => old.t != t;
}

class _RecordingDot extends StatefulWidget {
  final Color color;
  const _RecordingDot({required this.color});

  @override
  State<_RecordingDot> createState() => _RecordingDotState();
}

class _RecordingDotState extends State<_RecordingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 1.0, end: 0.25).animate(_c),
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      ),
    );
  }
}

class _LiveWavePainter extends CustomPainter {
  final List<double> amps;
  final Color color;

  const _LiveWavePainter({required this.amps, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const slot = 5.0;
    const barW = 3.0;
    final count = (size.width / slot).floor();
    if (count <= 0 || amps.isEmpty) return;

    final start = amps.length > count ? amps.length - count : 0;
    final visible = amps.sublist(start);
    final center = size.height / 2;
    final paint = Paint()..color = color;
    final offset = size.width - visible.length * slot;

    for (var i = 0; i < visible.length; i++) {
      final h = (visible[i] * size.height).clamp(2.0, size.height);
      final x = offset + i * slot + (slot - barW) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, center - h / 2, barW, h),
          const Radius.circular(barW / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LiveWavePainter old) => true;
}

String _labelForEntry(FileHistoryEntry e) {
  final n = e.filename;
  if (n == null || n.isEmpty) return e.fileId.toString();
  final lastDot = n.lastIndexOf('.');
  return lastDot > 0 ? n.substring(0, lastDot) : n;
}

IconData _iconForFilename(String? name) {
  if (name == null || !name.contains('.')) return Symbols.description;
  final ext = name.split('.').last.toLowerCase();
  switch (ext) {
    case 'jpg':
    case 'jpeg':
    case 'png':
    case 'gif':
    case 'webp':
    case 'bmp':
    case 'heic':
    case 'heif':
      return Symbols.image;
    case 'mp4':
    case 'mov':
    case 'avi':
    case 'mkv':
    case 'webm':
    case '3gp':
      return Symbols.movie;
    case 'mp3':
    case 'wav':
    case 'ogg':
    case 'flac':
    case 'm4a':
    case 'aac':
      return Symbols.audio_file;
    case 'pdf':
      return Symbols.picture_as_pdf;
    case 'zip':
    case 'rar':
    case '7z':
    case 'tar':
    case 'gz':
      return Symbols.folder_zip;
    case 'doc':
    case 'docx':
    case 'txt':
    case 'rtf':
    case 'odt':
    case 'md':
      return Symbols.article;
    case 'xls':
    case 'xlsx':
    case 'csv':
      return Symbols.table_chart;
    case 'ppt':
    case 'pptx':
      return Symbols.slideshow;
    case 'dart':
    case 'js':
    case 'ts':
    case 'py':
    case 'java':
    case 'kt':
    case 'swift':
    case 'cpp':
    case 'c':
    case 'h':
    case 'rs':
    case 'go':
    case 'rb':
    case 'php':
    case 'html':
    case 'css':
    case 'json':
    case 'xml':
    case 'yaml':
    case 'yml':
      return Symbols.code;
    default:
      return Symbols.description;
  }
}

class BotStartPrompt {
  final Listenable revision;
  final bool Function() due;
  final VoidCallback onStart;

  const BotStartPrompt({
    required this.revision,
    required this.due,
    required this.onStart,
  });
}

class ComposerPillBar extends StatelessWidget {
  final String label;
  final bool primary;
  final bool busy;
  final VoidCallback? onTap;

  const ComposerPillBar({
    super.key,
    required this.label,
    this.primary = false,
    this.busy = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final foreground = primary ? cs.onPrimary : cs.onSurface;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: GlossyPill(
          onTap: busy ? null : onTap,
          color: primary
              ? cs.primary
              : Color.alphaBlend(
                  cs.surfaceContainerHighest.withValues(alpha: 0.92),
                  cs.surface,
                ),
          borderRadius: BorderRadius.circular(28),
          padding: const EdgeInsets.symmetric(vertical: 16),
          depth: 8,
          borderSide: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.5),
            width: 0.5,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Center(
              child: busy
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: foreground,
                      ),
                    )
                  : Text(
                      label,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 16,
                        fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScheduledComposerButton extends StatelessWidget {
  final ValueListenable<int> count;
  final Color color;
  final Color badgeColor;
  final VoidCallback onTap;

  const _ScheduledComposerButton({
    required this.count,
    required this.color,
    required this.badgeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: count,
      builder: (context, value, _) {
        if (value <= 0) return const SizedBox.shrink();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(Symbols.schedule, color: color, size: 22),
                Positioned(
                  top: -2,
                  right: -2,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: badgeColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
