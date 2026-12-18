import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:komet/backend/modules/animoji.dart' show AnimojiModule;
import 'package:komet/backend/modules/message_info.dart';
import 'package:komet/backend/modules/messages.dart' show CachedMessage;
import 'package:komet/core/config/app_show_extra_info.dart';
import 'package:komet/core/config/app_fonts.dart';
import 'package:komet/core/config/app_frost.dart';
import 'package:komet/core/config/app_message_actions_style.dart';
import 'package:komet/core/crypto/message_decryption_cache.dart';
import 'package:komet/core/utils/haptics.dart';
import 'package:komet/core/utils/text_format.dart';
import 'package:komet/frontend/widgets/animated_text_swap.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/meta_marks.dart'
    show messageMetaNotes;
import 'package:komet/frontend/widgets/liquid_glass.dart';
import 'package:komet/frontend/widgets/message_actions_overlay.dart'
    show
        MessageActionItem,
        MessageActionNote,
        MessageActionsController,
        MessageActionsInteraction,
        MessageReader,
        ReactionEmoji,
        showMessageActions;
import 'package:komet/frontend/widgets/reaction_picker.dart'
    show availableReactions;
import 'package:komet/frontend/widgets/rich_message_controller.dart';
import 'package:komet/frontend/widgets/custom_notification.dart';
import 'package:komet/frontend/widgets/format_selection_toolbar.dart';
import 'package:komet/frontend/widgets/selectable_message_text.dart';
import 'package:komet/frontend/widgets/selection_check_circle.dart';
import 'package:komet/frontend/widgets/small_spinner.dart';
import 'package:komet/frontend/widgets/sticker_pin.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/main.dart'
    show accountModule, animojiModule, stickersModule;
import 'package:komet/models/attachment.dart' show PhotoAttachment;
import 'package:komet/models/chat_reaction_settings.dart';

import '../message_media_draft.dart';
import 'edit_media_strip.dart';
import '../../../../widgets/app_scroll_behavior.dart';

bool isFailedOutgoingMessage(CachedMessage message, int myId) =>
    message.senderId == myId && message.status == 'error';

class PinnedMessageBanner extends StatelessWidget {
  final String? text;
  final bool isPreview;
  final VoidCallback onTap;
  final VoidCallback? onUnpin;
  final bool floating;
  final bool frosted;
  final bool liquid;
  final BorderRadius? borderRadius;
  final BackdropKey? backdropKey;

  const PinnedMessageBanner({
    super.key,
    required this.text,
    required this.isPreview,
    required this.onTap,
    this.onUnpin,
    this.floating = false,
    this.borderRadius,
    this.frosted = false,
    this.liquid = false,
    this.backdropKey,
  });

  BorderRadius get _radius => borderRadius ?? BorderRadius.circular(16);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final content = Material(
      color: frosted ? AppFrost.glassTint(cs) : cs.surfaceContainerHigh,
      borderRadius: floating ? _radius : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 34,
                decoration: BoxDecoration(
                  color: cs.primary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      AppLocalizations.of(context)!.pinnedMessageTitle,
                      style: TextStyle(
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 2),
                    PinnedMessageText(
                      text: text,
                      isPreview: isPreview,
                      color: cs.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
              if (onUnpin != null) ...[
                const SizedBox(width: 8),
                IconButton(
                  icon: Icon(Symbols.close, color: cs.onSurfaceVariant),
                  iconSize: 20,
                  visualDensity: VisualDensity.compact,
                  onPressed: onUnpin,
                ),
              ],
            ],
          ),
        ),
      ),
    );

    final bottomBorder = Border(bottom: AppFrost.hairline(cs));

    if (frosted) {
      return GlassSurface(
        liquid: liquid,
        borderRadius: floating ? BorderRadius.circular(16) : BorderRadius.zero,
        frostTint: Colors.transparent,
        border: floating ? null : bottomBorder,
        backdropKey: backdropKey,
        child: content,
      );
    }

    if (!floating) {
      return DecoratedBox(
        decoration: BoxDecoration(border: bottomBorder),
        child: content,
      );
    }
    return content;
  }
}

class PinnedMessageText extends StatefulWidget {
  final String? text;
  final bool isPreview;
  final Color color;

  const PinnedMessageText({
    super.key,
    required this.text,
    required this.isPreview,
    required this.color,
  });

  @override
  State<PinnedMessageText> createState() => _PinnedMessageTextState();
}

class _PinnedMessageTextState extends State<PinnedMessageText> {
  late String? _primaryText;
  late bool _primaryIsPreview;
  late String? _secondaryText;
  late bool _secondaryIsPreview;
  bool _showSecondary = false;

  @override
  void initState() {
    super.initState();
    _primaryText = widget.text;
    _primaryIsPreview = widget.isPreview;
    _secondaryText = widget.text;
    _secondaryIsPreview = widget.isPreview;
  }

  @override
  void didUpdateWidget(covariant PinnedMessageText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text == oldWidget.text &&
        widget.isPreview == oldWidget.isPreview) {
      return;
    }
    if (_showSecondary) {
      _primaryText = widget.text;
      _primaryIsPreview = widget.isPreview;
    } else {
      _secondaryText = widget.text;
      _secondaryIsPreview = widget.isPreview;
    }
    _showSecondary = !_showSecondary;
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedTextSwap(
        showAlternate: _showSecondary,
        alternate: _buildText(context, _secondaryText, _secondaryIsPreview),
        child: _buildText(context, _primaryText, _primaryIsPreview),
      ),
    );
  }

  Widget _buildText(BuildContext context, String? text, bool isPreview) {
    final label = text == null || text.isEmpty
        ? AppLocalizations.of(context)!.msgActionsNoText
        : text;
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: widget.color,
        fontSize: 14,
        fontStyle: isPreview ? FontStyle.italic : null,
      ),
    );
  }
}

class MessageRowHitArea extends SingleChildRenderObjectWidget {
  final String messageId;

  const MessageRowHitArea({
    super.key,
    required this.messageId,
    super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderMessageRowHitArea(messageId);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMessageRowHitArea renderObject,
  ) {
    renderObject.messageId = messageId;
  }
}

class RenderMessageRowHitArea extends RenderProxyBox {
  RenderMessageRowHitArea(this.messageId);

  String messageId;
}

class SelectableMessageRow extends StatefulWidget {
  final Widget child;
  final CachedMessage message;
  final bool outgoing;
  final bool failedSend;
  final bool likelyForwarded;
  final ValueListenable<Set<String>> selectedIds;
  final Animation<double> selectionAnim;
  final bool Function() isSelectionActive;
  final VoidCallback onToggleSelection;
  final VoidCallback onEnterSelection;
  final void Function(
    Offset globalPosition,
    MessageTextSelectionGranularity granularity,
    bool showHandles,
  ) onStartTextSelection;
  final void Function(Offset? globalPosition) onDragTextSelection;
  final MessageTextSelectionController? textSelectionController;
  final bool Function()? isTextSelectionActive;
  final VoidCallback? onCopySelected;
  final VoidCallback? onForwardSelected;
  final VoidCallback? onDeleteSelected;
  final VoidCallback? onClearSelection;
  final VoidCallback onDelete;
  final bool allowDelete;
  final VoidCallback? onEdit;
  final VoidCallback? onRetry;
  final VoidCallback? onReply;
  final VoidCallback? onForward;
  final bool allowCopy;
  final VoidCallback? onMarkUnread;
  final VoidCallback? onPin;
  final VoidCallback? onCopyLink;
  final VoidCallback? onSave;
  final VoidCallback? onSaveAs;
  final bool Function() isPinned;
  final Future<List<MessageReader>> Function()? loadReadBy;
  final void Function(int userId)? onReaderTap;
  final Future<List<({int id, String title})>> Function()? loadReportReasons;
  final Future<bool> Function(int reasonId)? onReport;
  final void Function(String emoji)? onReact;
  final void Function(String emoji)? onDoubleTapReact;
  final ValueListenable<Map<String, dynamic>?>? reactions;
  final ValueListenable<ChatReactionSettings?>? reactionSettings;
  final ValueListenable<double>? composerHeight;

  const SelectableMessageRow({
    super.key,
    required this.child,
    required this.message,
    required this.outgoing,
    this.failedSend = false,
    this.likelyForwarded = false,
    required this.selectedIds,
    required this.selectionAnim,
    required this.isSelectionActive,
    required this.onToggleSelection,
    required this.onEnterSelection,
    required this.onStartTextSelection,
    required this.onDragTextSelection,
    this.textSelectionController,
    this.isTextSelectionActive,
    this.onCopySelected,
    this.onForwardSelected,
    this.onDeleteSelected,
    this.onClearSelection,
    required this.onDelete,
    this.allowDelete = true,
    this.onEdit,
    this.onRetry,
    this.onReply,
    this.onForward,
    this.allowCopy = true,
    this.onMarkUnread,
    this.onPin,
    this.onCopyLink,
    this.onSave,
    this.onSaveAs,
    required this.isPinned,
    this.loadReadBy,
    this.onReaderTap,
    this.loadReportReasons,
    this.onReport,
    this.onReact,
    this.onDoubleTapReact,
    this.reactions,
    this.reactionSettings,
    this.composerHeight,
  });

  @override
  State<SelectableMessageRow> createState() => _SelectableMessageRowState();
}

class _SelectableMessageRowState extends State<SelectableMessageRow> {
  static const double _gutterWidth = 40;

  static const Duration _multiClickTimeout = Duration(milliseconds: 400);
  static const double _multiClickSlop = 4;

  final GlobalKey _boundaryKey = GlobalKey();
  Offset? _lastTapDown;
  Timer? _openTimer;
  bool _menuOpen = false;

  ui.PointerDeviceKind? _lastPointerKind;
  Offset? _lastMouseDownPosition;
  Timer? _multiClickTimer;
  int _mouseClickCount = 0;
  Offset? _mouseDragOrigin;
  bool _mouseSelectionStarted = false;
  bool _suppressMouseTap = false;
  bool _pointerOverSelectableText = false;

  bool _isDesktopPointer(ui.PointerDeviceKind kind) =>
      kind == ui.PointerDeviceKind.mouse ||
      kind == ui.PointerDeviceKind.trackpad;

  bool get _canSelectText =>
      !widget.isSelectionActive() &&
      !widget.failedSend &&
      !widget.message.isControl &&
      widget.message.hasSelectableContent;

  bool _isPinnedNow() => widget.isPinned();

  int? get _stickerId =>
      int.tryParse(widget.message.stickerAttachment?.stickerId ?? '');

  VoidCallback? _pinStickerAction(int? stickerId) =>
      stickerId == null ? null : () => toggleStickerPin(context, stickerId);

  bool _isStickerPinned(int? stickerId) =>
      stickerId != null && stickersModule.isFavoriteSticker(stickerId);

  @override
  void dispose() {
    _openTimer?.cancel();
    _multiClickTimer?.cancel();
    super.dispose();
  }

  void _openMenu() {
    final ctx = _boundaryKey.currentContext;
    if (ctx == null) return;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) return;

    final origin = renderObject.localToGlobal(Offset.zero);
    final rect = origin & renderObject.size;
    final rawDpr = MediaQuery.of(ctx).devicePixelRatio;
    final dpr = rawDpr > 2.0 ? 2.0 : rawDpr;

    final ui.Image snapshot;
    try {
      snapshot = renderObject.toImageSync(pixelRatio: dpr);
    } catch (_) {
      return;
    }
    if (mounted) setState(() => _menuOpen = true);

    Haptics.tap();

    final failed = widget.failedSend;
    final controller = MessageActionsController();
    final offers = _reactionFilter();
    final stickerId = _stickerId;
    showMessageActions(
      context: ctx,
      snapshot: snapshot,
      originRect: rect,
      tapPoint: _lastTapDown ?? rect.center,
      outgoing: widget.outgoing,
      bottomReservedSpace: widget.composerHeight?.value ?? 0,
      messageText: widget.message.text,
      copyText: MessageDecryptionCache.instance.readableText(widget.message),
      controller: controller,
      style: AppMessageActionsStyle.effective,
      interaction: MessageActionsInteraction.tap,
      editHistory: failed ? null : widget.message.editHistory,
      infoRows: failed ? null : _infoRows(),
      notes: failed ? const [] : _metaNotes(),
      loadReadBy: failed ? null : widget.loadReadBy,
      onReaderTap: failed ? null : widget.onReaderTap,
      loadReportReasons: failed ? null : widget.loadReportReasons,
      onReport: failed ? null : widget.onReport,
      onDelete: widget.onDelete,
      allowDelete: widget.allowDelete,
      onEdit: failed ? null : widget.onEdit,
      onReply: failed ? null : widget.onReply,
      onForward: failed ? null : widget.onForward,
      allowCopy: !failed && widget.allowCopy,
      onMarkUnread: failed ? null : widget.onMarkUnread,
      onPin: failed ? null : widget.onPin,
      onCopyLink: failed ? null : widget.onCopyLink,
      onSave: failed ? null : widget.onSave,
      onSaveAs: failed ? null : widget.onSaveAs,
      isPinned: failed ? false : _isPinnedNow(),
      onPinSticker: failed ? null : _pinStickerAction(stickerId),
      isStickerPinned: !failed && _isStickerPinned(stickerId),
      onReact: !failed && (_reactionsOpen || _selectedReaction != null)
          ? widget.onReact
          : null,
      selectedReaction: failed ? null : _selectedReaction,
      quickReactions: failed ? const [] : _offeredQuickReactions(offers),
      loadReactionEmojis: failed
          ? null
          : () async {
              await animojiModule.ensureLoaded();
              return availableReactions()
                  .where((reaction) => offers(reaction.emoji))
                  .toList();
            },
      onDispose: () {
        controller.dispose();
        if (mounted && _menuOpen) setState(() => _menuOpen = false);
      },
    );
  }

  // #***! панель «Info» живёт под тем же тумблером, что и остальные
  // техподробности в интерфейсе
  List<MessageInfoRow>? _infoRows() => AppShowExtraInfo.current.value
      ? buildMessageInfoRows(widget.message)
      : null;

  List<MessageActionNote> _metaNotes() => messageMetaNotes(
    AppLocalizations.of(context)!,
    likelyForwarded: widget.likelyForwarded,
    typingMs: widget.message.typingMs,
  );

  ChatReactionSettings? get _settings => widget.reactionSettings?.value;

  bool get _reactionsOpen => _settings?.isActive ?? true;

  String? get _selectedReaction =>
      widget.reactions?.value?['yourReaction']?.toString();

  bool Function(String emoji) _reactionFilter() {
    final settings = _settings;
    if (settings == null) return (_) => true;
    final selected = _selectedReaction;
    final allowed = settings.filterFor(
      ChatReactionSettings.presentWithoutMine(widget.reactions?.value),
    );
    return (emoji) => emoji == selected || allowed(emoji);
  }

  List<ReactionEmoji> _offeredQuickReactions(bool Function(String) offers) {
    final quick = _quickReactionEmojis();
    final offered = quick.where((reaction) => offers(reaction.emoji)).toList();
    if (offered.length == quick.length || !_reactionsOpen) return offered;
    final seen = offered.map((reaction) => reaction.emoji).toSet();
    for (final reaction in availableReactions()) {
      if (offered.length >= quick.length) break;
      if (offers(reaction.emoji) && seen.add(reaction.emoji)) {
        offered.add(reaction);
      }
    }
    return offered;
  }

  List<ReactionEmoji> _quickReactionEmojis() {
    final quick = animojiModule.quickAnimojis;
    if (quick.isEmpty) {
      return AnimojiModule.fallbackReactions
          .map((e) => ReactionEmoji(emoji: e))
          .toList();
    }
    return quick.map(ReactionEmoji.fromAnimoji).toList();
  }

  void _onSecondaryTapDown(TapDownDetails details) {
    if (widget.selectedIds.value.isNotEmpty) {
      _showSelectionMenu(details);
      return;
    }
    final kind = details.kind;
    final textController = widget.textSelectionController;
    final textSelected =
        widget.isTextSelectionActive?.call() ??
        (textController?.isActive ?? false);
    final addSelectionActions =
        textController != null &&
        textSelected &&
        kind != null &&
        _isDesktopPointer(kind);
    final ctx = _boundaryKey.currentContext;
    if (ctx == null) return;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) return;

    final origin = renderObject.localToGlobal(Offset.zero);
    final rect = origin & renderObject.size;
    final failed = widget.failedSend;
    final controller = MessageActionsController();
    final stickerId = _stickerId;
    final offers = _reactionFilter();
    showMessageActions(
      context: ctx,
      originRect: rect,
      tapPoint: details.globalPosition,
      outgoing: widget.outgoing,
      bottomReservedSpace: widget.composerHeight?.value ?? 0,
      messageText: widget.message.text,
      copyText: MessageDecryptionCache.instance.readableText(widget.message),
      controller: controller,
      style: MessageActionsStyle.list,
      interaction: MessageActionsInteraction.click,
      editHistory: failed ? null : widget.message.editHistory,
      infoRows: failed ? null : _infoRows(),
      notes: failed ? const [] : _metaNotes(),
      loadReadBy: failed ? null : widget.loadReadBy,
      onReaderTap: failed ? null : widget.onReaderTap,
      loadReportReasons: failed ? null : widget.loadReportReasons,
      onReport: failed ? null : widget.onReport,
      onDelete: widget.onDelete,
      allowDelete: widget.allowDelete,
      onEdit: failed ? null : widget.onEdit,
      onReply: failed ? null : widget.onReply,
      onForward: failed ? null : widget.onForward,
      allowCopy: !failed && widget.allowCopy,
      onMarkUnread: failed ? null : widget.onMarkUnread,
      onPin: failed ? null : widget.onPin,
      onCopyLink: failed ? null : widget.onCopyLink,
      onSave: failed ? null : widget.onSave,
      onSaveAs: failed ? null : widget.onSaveAs,
      isPinned: failed ? false : _isPinnedNow(),
      onPinSticker: failed ? null : _pinStickerAction(stickerId),
      isStickerPinned: !failed && _isStickerPinned(stickerId),
      onReact: !failed && (_reactionsOpen || _selectedReaction != null)
          ? widget.onReact
          : null,
      selectedReaction: failed ? null : _selectedReaction,
      quickReactions: failed ? const [] : _offeredQuickReactions(offers),
      loadReactionEmojis: failed
          ? null
          : () async {
              await animojiModule.ensureLoaded();
              return availableReactions()
                  .where((reaction) => offers(reaction.emoji))
                  .toList();
            },
      onCopySelection: addSelectionActions && widget.allowCopy
          ? textController.copy
          : null,
      onSelectAllText: addSelectionActions ? textController.selectAll : null,
      onDispose: controller.dispose,
    );
  }

  void _showSelectionMenu(TapDownDetails details) {
    final ctx = _boundaryKey.currentContext;
    if (ctx == null) return;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) return;
    final origin = renderObject.localToGlobal(Offset.zero);
    final rect = origin & renderObject.size;
    final controller = MessageActionsController();
    final offers = _reactionFilter();
    final l10n = AppLocalizations.of(context)!;
    showMessageActions(
      context: ctx,
      originRect: rect,
      tapPoint: details.globalPosition,
      outgoing: widget.outgoing,
      bottomReservedSpace: widget.composerHeight?.value ?? 0,
      messageText: widget.message.text,
      copyText: null,
      controller: controller,
      style: MessageActionsStyle.list,
      interaction: MessageActionsInteraction.click,
      allowCopy: false,
      allowDelete: false,
      onReact: (_reactionsOpen || _selectedReaction != null)
          ? widget.onReact
          : null,
      selectedReaction: _selectedReaction,
      quickReactions: _offeredQuickReactions(offers),
      loadReactionEmojis: () async {
        await animojiModule.ensureLoaded();
        return availableReactions()
            .where((reaction) => offers(reaction.emoji))
            .toList();
      },
      extraActions: [
        if (widget.onReply != null)
          MessageActionItem(
            Symbols.reply,
            l10n.msgActionsReply,
            widget.onReply!,
          ),
        if (widget.onCopySelected != null)
          MessageActionItem(
            Symbols.content_copy,
            l10n.selectionCopyText,
            widget.onCopySelected!,
          ),
        if (widget.onForwardSelected != null)
          MessageActionItem(
            Symbols.forward,
            l10n.selectionForward,
            widget.onForwardSelected!,
          ),
        if (widget.onDeleteSelected != null)
          MessageActionItem(
            Symbols.delete,
            l10n.selectionDelete,
            widget.onDeleteSelected!,
            destructive: true,
          ),
        if (widget.onClearSelection != null)
          MessageActionItem(
            Symbols.close,
            l10n.selectionClear,
            widget.onClearSelection!,
          ),
      ],
      onDispose: controller.dispose,
    );
  }

  void _handleTap() {
    if (_lastPointerKind == ui.PointerDeviceKind.mouse ||
        _lastPointerKind == ui.PointerDeviceKind.trackpad) {
      _handleDesktopTap();
      return;
    }
    if (widget.isSelectionActive()) {
      if (!widget.failedSend) widget.onToggleSelection();
      return;
    }
    if (widget.failedSend) {
      _scheduleMenu();
      return;
    }
    final emoji = accountModule.doubleTapReaction.value;
    final react = widget.onDoubleTapReact;
    if (emoji != null &&
        react != null &&
        (_openTimer?.isActive ?? false) &&
        _reactionFilter()(emoji)) {
      _openTimer?.cancel();
      _openTimer = null;
      Haptics.tap();
      react(emoji);
      return;
    }
    _scheduleMenu();
  }

  void _handleDesktopTap() {
    if (_suppressMouseTap) {
      _suppressMouseTap = false;
      return;
    }
    if (widget.isSelectionActive()) {
      if (!widget.failedSend) widget.onToggleSelection();
      return;
    }
    if (_mouseClickCount != 2) return;
    final emoji = accountModule.doubleTapReaction.value;
    final react = widget.onDoubleTapReact;
    if (emoji != null && react != null && _reactionFilter()(emoji)) {
      Haptics.tap();
      react(emoji);
    }
  }

  bool _isOverSelectableText(Offset globalPosition, int viewId) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, globalPosition, viewId);
    return result.path.any(
      (entry) => entry.target is RenderSelectableTextHitArea,
    );
  }

  void _scheduleMenu() {
    _openTimer?.cancel();
    _openTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted && !widget.isSelectionActive()) _openMenu();
    });
  }

  void _onPointerDown(PointerDownEvent event) {
    _lastPointerKind = event.kind;
    if (!_isDesktopPointer(event.kind)) {
      _multiClickTimer?.cancel();
      _mouseClickCount = 0;
      _lastMouseDownPosition = null;
      _mouseDragOrigin = null;
      _mouseSelectionStarted = false;
      return;
    }
    if (event.buttons & kPrimaryMouseButton == 0) return;
    _pointerOverSelectableText = _isOverSelectableText(
      event.position,
      event.viewId,
    );
    final lastPosition = _lastMouseDownPosition;
    final repeated =
        (_multiClickTimer?.isActive ?? false) &&
        lastPosition != null &&
        (event.position - lastPosition).distance <= _multiClickSlop;
    _mouseClickCount = repeated
        ? (_mouseClickCount < 3 ? _mouseClickCount + 1 : 3)
        : 1;
    _lastMouseDownPosition = event.position;
    _multiClickTimer?.cancel();
    _multiClickTimer = Timer(_multiClickTimeout, () => _mouseClickCount = 0);
    _mouseDragOrigin = event.position;
    _mouseSelectionStarted = false;
    _suppressMouseTap = false;
    if (_mouseClickCount >= 2 &&
        _canSelectText &&
        _pointerOverSelectableText) {
      _suppressMouseTap = true;
      _openTimer?.cancel();
      widget.onStartTextSelection(
        event.position,
        _mouseClickCount >= 3
            ? MessageTextSelectionGranularity.paragraph
            : MessageTextSelectionGranularity.word,
        false,
      );
      _mouseSelectionStarted = true;
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_isDesktopPointer(event.kind)) return;
    if (event.buttons & kPrimaryMouseButton == 0) return;
    final origin = _mouseDragOrigin;
    if (origin == null) return;
    if (!_mouseSelectionStarted) {
      if ((event.position - origin).distance <= mouseTextSelectionSlop) return;
      if (!_canSelectText) return;
      _mouseSelectionStarted = true;
      _suppressMouseTap = true;
      _mouseClickCount = 0;
      _multiClickTimer?.cancel();
      _openTimer?.cancel();
      widget.onStartTextSelection(
        origin,
        MessageTextSelectionGranularity.character,
        false,
      );
    }
    widget.onDragTextSelection(event.position);
  }

  void _onPointerUp(PointerUpEvent event) {
    if (!_isDesktopPointer(event.kind)) return;
    _mouseDragOrigin = null;
    if (!_mouseSelectionStarted) return;
    _mouseSelectionStarted = false;
    widget.onDragTextSelection(null);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (!_isDesktopPointer(event.kind)) return;
    _mouseDragOrigin = null;
    if (!_mouseSelectionStarted) return;
    _mouseSelectionStarted = false;
    widget.onDragTextSelection(null);
  }

  bool _textSelectionPress = false;

  void _handleLongPressMove(Offset globalPosition) {
    if (!_textSelectionPress) return;
    widget.onDragTextSelection(globalPosition);
  }

  void _handleLongPressEnd() {
    if (!_textSelectionPress) return;
    _textSelectionPress = false;
    widget.onDragTextSelection(null);
  }

  void _handleLongPressStart(Offset globalPosition) {
    _textSelectionPress = false;
    if (widget.failedSend) {
      _lastTapDown = globalPosition;
      _openMenu();
      return;
    }
    if (!widget.isSelectionActive()) {
      widget.onEnterSelection();
      return;
    }
    final selected = widget.selectedIds.value.contains(widget.message.id);
    final hasText = widget.message.hasSelectableContent;
    if (selected && hasText && !widget.message.isControl) {
      _textSelectionPress = true;
      widget.onStartTextSelection(
        globalPosition,
        MessageTextSelectionGranularity.word,
        true,
      );
    } else {
      widget.onToggleSelection();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.message.isControl) return widget.child;
    final cs = Theme.of(context).colorScheme;

    return AnimatedBuilder(
      animation: widget.selectionAnim,
      builder: (context, _) {
        final t = Curves.easeOut.transform(
          widget.selectionAnim.value.clamp(0.0, 1.0),
        );
        return ValueListenableBuilder<Set<String>>(
          valueListenable: widget.selectedIds,
          builder: (context, selected, _) {
            final isSelected = selected.contains(widget.message.id);
            final active = selected.isNotEmpty;
            final messageChild = Padding(
              padding: EdgeInsets.only(left: _gutterWidth * t),
              child: widget.child,
            );
            final sourceChild = widget.failedSend && widget.onRetry != null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      messageChild,
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          end: 12,
                          top: 4,
                          bottom: 2,
                        ),
                        child: TextButton.icon(
                          key: ValueKey(
                            'failed-message-retry-${widget.message.id}',
                          ),
                          onPressed: widget.onRetry,
                          icon: const Icon(Symbols.refresh, size: 17),
                          label: Text(
                            AppLocalizations.of(context)!.msgActionsRetry,
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: cs.error,
                            minimumSize: Size.zero,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : messageChild;

            return Listener(
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerCancel,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) {
                  _lastTapDown = d.globalPosition;
                  if (d.kind != null) _lastPointerKind = d.kind;
                },
                onTap: _handleTap,
                onSecondaryTapDown: _onSecondaryTapDown,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  supportedDevices: directTouchDevices,
                  onLongPressStart: (d) =>
                      _handleLongPressStart(d.globalPosition),
                  onLongPressMoveUpdate: (d) =>
                      _handleLongPressMove(d.globalPosition),
                  onLongPressEnd: (_) => _handleLongPressEnd(),
                  onLongPressCancel: _handleLongPressEnd,
                  child: ColoredBox(
                    color: isSelected
                        ? cs.primary.withValues(alpha: 0.10)
                        : Colors.transparent,
                    child: Stack(
                      children: [
                        RepaintBoundary(
                          key: _boundaryKey,
                          child: Opacity(
                            key: ValueKey(
                              'message-actions-source-${widget.message.id}',
                            ),
                            opacity: _menuOpen ? 0 : 1,
                            child: IgnorePointer(
                              ignoring: active,
                              child: sourceChild,
                            ),
                          ),
                        ),
                        if (t > 0)
                          Positioned.fill(
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final rowHeight = constraints.maxHeight;
                                final diameter =
                                    SelectionCheckCircle.diameterFor(rowHeight);
                                return Padding(
                                  padding: EdgeInsetsDirectional.only(
                                    start: 8,
                                    bottom: SelectionCheckCircle.bottomInsetFor(
                                      rowHeight,
                                      diameter,
                                    ),
                                  ),
                                  child: Align(
                                    alignment: AlignmentDirectional.bottomStart,
                                    child: Opacity(
                                      opacity: t,
                                      child: SelectionCheckCircle(
                                        selected: isSelected,
                                        diameter: diameter,
                                      ),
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
            );
          },
        );
      },
    );
  }
}

class DeletingMessageAnimation extends StatefulWidget {
  final Widget child;
  final VoidCallback onComplete;

  const DeletingMessageAnimation({
    super.key,
    required this.child,
    required this.onComplete,
  });

  @override
  State<DeletingMessageAnimation> createState() =>
      _DeletingMessageAnimationState();
}

class _DeletingMessageAnimationState extends State<DeletingMessageAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<double> _scale;
  late final Animation<double> _collapse;
  bool _fired = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _opacity = Tween<double>(
      begin: 1,
      end: 0,
    ).animate(CurvedAnimation(parent: _ctrl, curve: const Interval(0.0, 0.6)));
    _scale = Tween<double>(
      begin: 1,
      end: 0.82,
    ).animate(CurvedAnimation(parent: _ctrl, curve: const Interval(0.0, 0.6)));
    _collapse = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: const Interval(0.35, 1.0, curve: Curves.easeInOut),
      ),
    );
    _ctrl.forward().whenComplete(() {
      if (_fired) return;
      _fired = true;
      widget.onComplete();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizeTransition(
      sizeFactor: _collapse,
      alignment: AlignmentDirectional.centerStart,
      child: FadeTransition(
        opacity: _opacity,
        child: ScaleTransition(
          scale: _scale,
          alignment: Alignment.center,
          child: widget.child,
        ),
      ),
    );
  }
}

typedef EditedMessage = ({
  String text,
  List<Map<String, dynamic>> elements,
  List<Map<String, dynamic>>? attachments,
});

class EditMessageSheet extends StatefulWidget {
  final String text;
  final Iterable<FormatRange> formatRanges;
  final List<PhotoAttachment>? photos;

  const EditMessageSheet({
    super.key,
    required this.text,
    required this.formatRanges,
    this.photos,
  });

  @override
  State<EditMessageSheet> createState() => _EditMessageSheetState();
}

class _EditMessageSheetState extends State<EditMessageSheet> {
  late final RichMessageController _controller;
  late final MessageMediaDraft? _media;
  late final Listenable _saveInputs;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _controller = RichMessageController(text: widget.text)
      ..setFormatRanges(widget.formatRanges);
    final photos = widget.photos;
    _media = photos == null ? null : MessageMediaDraft(photos);
    _saveInputs = Listenable.merge([_controller, ?_media]);
  }

  @override
  void dispose() {
    _controller.dispose();
    _media?.dispose();
    super.dispose();
  }

  bool get _canSave {
    if (_saving) return false;
    final media = _media;
    if (media == null || !media.isEmpty) return true;
    return _controller.text.trim().isNotEmpty;
  }

  Future<void> _save() async {
    final media = _media;
    List<Map<String, dynamic>>? attachments;
    if (media != null && media.changed) {
      setState(() => _saving = true);
      attachments = await media.settle();
      if (!mounted) return;
      setState(() => _saving = false);
      if (attachments == null) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.editMediaUploadFailed,
        );
        return;
      }
    }
    final content = _controller.buildContent();
    Navigator.of(context).pop<EditedMessage>((
      text: content.text,
      elements: content.elements,
      attachments: attachments,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final media = _media;
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.messageRowEditTitle,
            style: TextStyle(
              color: cs.onSurface,
              fontSize: 18,
              fontWeight: FontWeight.w600,
              fontFamily: displayFontOf(context),
            ),
          ),
          const SizedBox(height: 16),
          if (media != null) ...[
            EditMediaStrip(draft: media, enabled: !_saving),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _controller,
            autofocus: true,
            minLines: 1,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            style: TextStyle(color: cs.onSurface),
            contextMenuBuilder: (_, state) => FormatSelectionToolbar(
              controller: _controller,
              editableState: state,
            ),
            decoration: InputDecoration(
              hintText: media == null
                  ? l10n.scheduledMessageTextHint
                  : l10n.attachSheetAddCaptionHint,
              filled: true,
              fillColor: cs.surfaceContainerHighest,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 20),
          ListenableBuilder(
            listenable: _saveInputs,
            builder: (context, _) => FilledButton(
              onPressed: _canSave ? _save : null,
              child: _saving
                  ? SmallSpinner(size: 20, color: cs.onSurfaceVariant)
                  : Text(l10n.editProfileSave),
            ),
          ),
        ],
      ),
    );
  }
}
