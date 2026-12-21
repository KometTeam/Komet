import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../backend/modules/messages.dart';
import '../../../core/config/app_fonts.dart';
import '../../../core/storage/chat_wallpaper_store.dart' show ChatWallpaper;
import '../../../l10n/app_localizations.dart';
import '../../../main.dart' show messagesModule;
import '../../../models/chat_pins.dart';
import '../../widgets/chat_wallpaper_view.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/small_spinner.dart';
import 'chat/view/message_list_decorations.dart';
import 'chat/view/message_row_widgets.dart';

class PinnedMessagesScreen extends StatefulWidget {
  final ValueListenable<ChatPins?> pins;
  final int myId;
  final String chatType;
  final int chatId;
  final String chatName;
  final String? chatImageUrl;
  final ChatWallpaper? wallpaper;
  final bool canUnpin;
  final bool allowCopy;
  final VoidCallback onNeedOlder;
  final void Function(CachedMessage message) onUnpin;
  final Future<bool> Function() onUnpinAll;
  final void Function(CachedMessage message)? onForward;
  final void Function(CachedMessage message)? onCopyLink;

  const PinnedMessagesScreen({
    super.key,
    required this.pins,
    required this.myId,
    required this.chatType,
    required this.chatId,
    required this.chatName,
    required this.chatImageUrl,
    required this.wallpaper,
    required this.canUnpin,
    required this.allowCopy,
    required this.onNeedOlder,
    required this.onUnpin,
    required this.onUnpinAll,
    this.onForward,
    this.onCopyLink,
  });

  @override
  State<PinnedMessagesScreen> createState() => _PinnedMessagesScreenState();
}

class _PinnedMessagesScreenState extends State<PinnedMessagesScreen> {
  static const double _prefetchExtent = 600;

  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<Set<String>> _noSelection = ValueNotifier(const {});

  bool get _isChannel => widget.chatType == 'CHANNEL';

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_loadOlderNearEnd);
    widget.pins.addListener(_onPinsChanged);
    _onPinsChanged();
  }

  @override
  void dispose() {
    widget.pins.removeListener(_onPinsChanged);
    _scrollController.dispose();
    _noSelection.dispose();
    super.dispose();
  }

  void _onPinsChanged() {
    unawaited(_loadSenderNames());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadOlderNearEnd();
    });
  }

  Future<void> _loadSenderNames() async {
    if (widget.chatType == 'DIALOG') return;
    final unknown = {
      for (final message
          in widget.pins.value?.messages ?? const <CachedMessage>[])
        if (message.senderId != 0 &&
            message.senderId != widget.myId &&
            ContactCache.get(message.senderId) == null)
          message.senderId,
    };
    if (unknown.isEmpty) return;
    final resolved = await messagesModule.ensureContactNames(unknown);
    if (resolved && mounted) setState(() {});
  }

  void _loadOlderNearEnd() {
    if (widget.pins.value?.hasOlder != true) return;
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (!position.hasContentDimensions) return;
    if (position.maxScrollExtent - position.pixels <= _prefetchExtent) {
      widget.onNeedOlder();
    }
  }

  Future<void> _unpinAll() async {
    final done = await widget.onUnpinAll();
    if (done && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final wallpaper = widget.wallpaper;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerHigh,
        foregroundColor: cs.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Text(
          l10n.pinnedMessagesTitle,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            fontFamily: displayFontOf(context),
          ),
        ),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (wallpaper != null) ChatWallpaperView(wallpaper: wallpaper),
          SafeArea(
            top: false,
            child: ValueListenableBuilder<ChatPins?>(
              valueListenable: widget.pins,
              builder: (context, pins, _) => Column(
                children: [
                  Expanded(child: _content(cs, l10n, pins)),
                  _bottomButton(cs, l10n, pins),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(ColorScheme cs, AppLocalizations l10n, ChatPins? pins) {
    if (pins == null) return const Center(child: SmallSpinner(size: 36));
    if (pins.isEmpty) {
      return Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            l10n.pinnedMessagesEmpty,
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
          ),
        ),
      );
    }
    final messages = pins.messages;
    return LayoutBuilder(
      builder: (context, constraints) => ListView.builder(
        controller: _scrollController,
        reverse: true,
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: messages.length + (pins.hasOlder ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == messages.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: SmallSpinner(size: 24)),
            );
          }
          return _row(
            messages,
            messages.length - 1 - index,
            constraints.biggest,
          );
        },
      ),
    );
  }

  Widget _row(List<CachedMessage> messages, int index, Size listSize) {
    final message = messages[index];
    final previous = index > 0 ? messages[index - 1] : null;
    final next = index + 1 < messages.length ? messages[index + 1] : null;
    final startsDay = previous == null || !_sameDay(previous, message);
    final endsDay = next != null && !_sameDay(message, next);
    final isMe = message.senderId == widget.myId;
    final channelPost = _isChannel && !message.isControl;
    final forward = widget.onForward;
    final copyLink = widget.onCopyLink;
    return Column(
      key: ValueKey('pin_${message.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (startsDay)
          DateSeparatorLabel(
            date: DateTime.fromMillisecondsSinceEpoch(message.time),
          ),
        SelectableMessageRow(
          message: message,
          outgoing: isMe && !channelPost,
          selectedIds: _noSelection,
          selectionAnim: kAlwaysDismissedAnimation,
          isSelectionActive: () => false,
          onToggleSelection: () {},
          onEnterSelection: () {},
          onStartTextSelection: (_, _, _) {},
          onDragTextSelection: (_) {},
          onDelete: () {},
          allowDelete: false,
          allowCopy: widget.allowCopy,
          onForward: forward == null ? null : () => forward(message),
          onCopyLink: copyLink == null ? null : () => copyLink(message),
          onPin: widget.canUnpin ? () => widget.onUnpin(message) : null,
          isPinned: () => true,
          onShowInChat: () => Navigator.of(context).pop(message),
          child: MessageBubble(
            message: message,
            isMe: isMe,
            channelPost: channelPost,
            myId: widget.myId,
            prevMessage: previous,
            nextMessage: next,
            separatedAbove: startsDay,
            separatedBelow: endsDay,
            chatType: widget.chatType,
            chatId: widget.chatId,
            listWidth: listSize.width,
            listHeight: listSize.height,
            peerName: widget.chatName,
            peerAvatarUrl: widget.chatImageUrl,
            senderNameOverride: channelPost ? widget.chatName : null,
          ),
        ),
      ],
    );
  }

  static bool _sameDay(CachedMessage a, CachedMessage b) => DateUtils.isSameDay(
    DateTime.fromMillisecondsSinceEpoch(a.time),
    DateTime.fromMillisecondsSinceEpoch(b.time),
  );

  Widget _bottomButton(ColorScheme cs, AppLocalizations l10n, ChatPins? pins) {
    final unpinAll = widget.canUnpin && pins != null && !pins.isEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: SizedBox(
        width: double.infinity,
        height: 48,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: cs.surfaceContainerHigh,
            foregroundColor: cs.onSurface,
            shape: const StadiumBorder(),
          ),
          onPressed: unpinAll
              ? () => unawaited(_unpinAll())
              : () => Navigator.of(context).pop(),
          child: Text(
            unpinAll
                ? l10n.pinnedMessagesUnpinAll
                : l10n.pinnedMessagesBackToChat,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
