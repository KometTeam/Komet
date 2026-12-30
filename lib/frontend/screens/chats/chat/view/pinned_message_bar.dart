import 'package:flutter/material.dart';
import 'package:komet/backend/modules/chat_preview.dart';
import 'package:komet/backend/modules/messages.dart' show CachedMessage;
import 'package:komet/core/config/app_frost.dart';
import 'package:komet/core/crypto/message_decryption_cache.dart';
import 'package:komet/frontend/screens/chats/chat/pinned_bar_controller.dart';
import 'package:komet/frontend/widgets/badged_icon.dart';
import 'package:komet/frontend/widgets/chat_menu_overlay.dart';
import 'package:komet/frontend/widgets/decrypted_text.dart';
import 'package:komet/frontend/widgets/liquid_glass.dart';
import 'package:komet/frontend/widgets/rolling_switcher.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/models/chat_preview_media.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'chat_preview_line.dart';

class PinnedBarActions {
  final void Function(PinnedBarEntry entry) onTap;
  final bool Function(PinnedBarEntry entry) canUnpin;
  final void Function(PinnedBarEntry entry) onUnpin;
  final VoidCallback onUnpinAll;
  final VoidCallback onOpenList;

  const PinnedBarActions({
    required this.onTap,
    required this.canUnpin,
    required this.onUnpin,
    required this.onUnpinAll,
    required this.onOpenList,
  });
}

class PinnedMessageBar extends StatelessWidget {
  final PinnedBarEntry entry;
  final PinnedBarActions actions;
  final bool floating;
  final bool frosted;
  final bool liquid;
  final BorderRadius? borderRadius;
  final BackdropKey? backdropKey;

  const PinnedMessageBar({
    super.key,
    required this.entry,
    required this.actions,
    this.floating = false,
    this.borderRadius,
    this.frosted = false,
    this.liquid = false,
    this.backdropKey,
  });

  void _openMenu(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final l10n = AppLocalizations.of(context)!;
    final canUnpin = actions.canUnpin(entry);
    final several = entry.total > 1;
    if (!canUnpin && !several) return;
    showChatMenu(
      context: context,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      items: [
        if (canUnpin)
          ChatMenuItem(
            icon: Symbols.keep_off,
            label: l10n.msgActionsUnpin,
            onTap: () => actions.onUnpin(entry),
          ),
        if (canUnpin && several)
          ChatMenuItem(
            icon: Symbols.delete_sweep,
            label: l10n.pinnedBarUnpinAll,
            onTap: actions.onUnpinAll,
          ),
        if (several)
          ChatMenuItem(
            icon: Symbols.notes,
            label: l10n.pinnedBarViewAll,
            onTap: actions.onOpenList,
          ),
      ],
    );
  }

  Widget? _trailing(ColorScheme cs, AppLocalizations l10n) {
    if (entry.total > 1) {
      return IconButton(
        icon: BadgedIcon(
          icon: Symbols.notes,
          badge: Symbols.push_pin,
          color: cs.primary,
        ),
        tooltip: l10n.pinnedBarOpenList,
        visualDensity: VisualDensity.compact,
        onPressed: actions.onOpenList,
      );
    }
    if (!actions.canUnpin(entry)) return null;
    return IconButton(
      icon: Icon(Symbols.close, color: cs.onSurfaceVariant),
      iconSize: 20,
      tooltip: l10n.msgActionsUnpin,
      visualDensity: VisualDensity.compact,
      onPressed: () => actions.onUnpin(entry),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final trailing = _trailing(cs, l10n);
    final content = Material(
      color: frosted ? AppFrost.glassTint(cs) : cs.surfaceContainerHigh,
      borderRadius: floating ? borderRadius ?? BorderRadius.circular(16) : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => actions.onTap(entry),
        onLongPress: () => _openMenu(context),
        onSecondaryTap: () => _openMenu(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              PinStrip(total: entry.total, active: entry.number - 1),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PinnedTitle(entry: entry),
                    const SizedBox(height: 2),
                    RollingSwitcher(
                      value: entry.number,
                      identity: entry.id,
                      alignment: AlignmentDirectional.centerStart,
                      child: PinnedMessagePreview(entry: entry),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing],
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

class _PinnedTitle extends StatelessWidget {
  final PinnedBarEntry entry;

  const _PinnedTitle({required this.entry});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = TextStyle(
      color: Theme.of(context).colorScheme.primary,
      fontWeight: FontWeight.w600,
      fontSize: 14,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            l10n.pinnedMessageTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        if (entry.total > 1) ...[
          const SizedBox(width: 4),
          RollingSwitcher(
            value: entry.number,
            child: Text('${entry.number}', style: style),
          ),
          const SizedBox(width: 4),
          Text(l10n.pinnedMessageOfTotal(entry.total), style: style),
        ],
      ],
    );
  }
}

class PinnedMessagePreview extends StatelessWidget {
  final PinnedBarEntry entry;

  const PinnedMessagePreview({super.key, required this.entry});

  @override
  Widget build(BuildContext context) {
    final message = entry.message;
    if (message == null) {
      return _text(context, entry.text, italic: entry.isPreview);
    }
    return DecryptedContent(
      accountId: message.accountId,
      chatId: message.chatId,
      messageId: message.id,
      cipherText: message.text ?? '',
      builder: (decryption) {
        final l10n = AppLocalizations.of(context)!;
        return switch (decryption?.state) {
          MessageDecryptionState.wrongKey => _text(
            context,
            l10n.messageBubbleWrongKey,
            italic: true,
          ),
          MessageDecryptionState.unavailable => _text(
            context,
            l10n.messageBubbleUnavailableOnDevice,
            italic: true,
          ),
          _ =>
            decryption?.plaintext == null
                ? _line(context, message)
                : _text(context, decryption!.plaintext),
        };
      },
    );
  }

  TextStyle _style(BuildContext context) => TextStyle(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    fontSize: 14,
  );

  Widget _text(BuildContext context, String? text, {bool italic = false}) =>
      ChatPreviewLine(
        text: text == null || text.isEmpty
            ? AppLocalizations.of(context)!.msgActionsNoText
            : text,
        italic: italic,
        style: _style(context),
      );

  Widget _line(BuildContext context, CachedMessage message) {
    final payload = message.previewPayload;
    final ownText = message.text;
    final hasOwnText = ownText != null && ownText.isNotEmpty;
    final text = hasOwnText ? ownText : messagePreviewText(payload);
    if (text == null || text.isEmpty) return _text(context, null, italic: true);
    return ChatPreviewLine(
      text: text,
      ranges: hasOwnText ? message.formatRanges : const [],
      media: ChatPreviewMedia.decode(messagePreviewMedia(payload)),
      style: _style(context),
    );
  }
}

typedef PinStripLayout = ({int count, int active, Set<int> dots});

PinStripLayout pinStripLayout(int total, int active) {
  if (total <= 3) return (count: total, active: active, dots: const {});
  if (total == 4) {
    return (count: 4, active: active, dots: {active < 2 ? 3 : 0});
  }
  if (active <= 1) return (count: 4, active: active, dots: const {3});
  if (active >= total - 2) {
    return (count: 4, active: active - (total - 4), dots: const {0});
  }
  return (count: 5, active: 2, dots: const {0, 4});
}

class PinStrip extends StatelessWidget {
  final int total;
  final int active;

  const PinStrip({super.key, required this.total, required this.active});

  static const double _height = 34;
  static const double _gap = 2;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final layout = pinStripLayout(total, active);
    return SizedBox(
      width: 3,
      height: _height,
      child: Column(
        spacing: _gap,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < layout.count; i++)
            Expanded(
              flex: layout.dots.contains(i) ? 1 : 3,
              child: AnimatedContainer(
                duration: RollingSwitcher.duration,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: i == layout.active ? 1 : 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
