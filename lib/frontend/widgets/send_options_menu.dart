import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../l10n/app_localizations.dart';
import 'chat_menu_overlay.dart';

enum SendTargetKind { chat, channel, savedMessages }

SendTargetKind sendTargetKindOf({
  required String chatType,
  required int chatId,
  required int myId,
  int? peerId,
}) {
  if (chatType == 'CHANNEL') return SendTargetKind.channel;
  if (chatId == 0 || (chatType == 'DIALOG' && peerId != null && peerId == myId)) {
    return SendTargetKind.savedMessages;
  }
  return SendTargetKind.chat;
}

Rect? globalRectOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

Rect anchorRectAt(Offset globalPosition) =>
    Rect.fromCenter(center: globalPosition, width: 1, height: 1);

String scheduleActionLabel(AppLocalizations l10n, SendTargetKind target) =>
    switch (target) {
      SendTargetKind.channel => l10n.sendOptionSchedulePost,
      SendTargetKind.savedMessages => l10n.sendOptionSetReminder,
      SendTargetKind.chat => l10n.sendOptionScheduleMessage,
    };

String silentActionLabel(AppLocalizations l10n, SendTargetKind target) =>
    switch (target) {
      SendTargetKind.channel => l10n.sendOptionPostSilent,
      _ => l10n.sendOptionSendSilent,
    };

void showSendOptionsMenu({
  required BuildContext context,
  required Rect anchorRect,
  required SendTargetKind target,
  VoidCallback? onSchedule,
  VoidCallback? onSendSilent,
  List<ChatMenuItem> extraItems = const [],
}) {
  final l10n = AppLocalizations.of(context)!;
  final items = <ChatMenuItem>[];
  final hasExtras = extraItems.isNotEmpty;
  final canSilent = onSendSilent != null && target != SendTargetKind.savedMessages;

  if (onSchedule != null) {
    items.add(
      ChatMenuItem(
        icon: target == SendTargetKind.savedMessages
            ? Symbols.notifications_active
            : Symbols.schedule,
        label: scheduleActionLabel(l10n, target),
        dividerAfter: !canSilent && hasExtras,
        onTap: onSchedule,
      ),
    );
  }
  if (canSilent) {
    items.add(
      ChatMenuItem(
        icon: Symbols.notifications_off,
        label: silentActionLabel(l10n, target),
        dividerAfter: hasExtras,
        onTap: onSendSilent,
      ),
    );
  }
  items.addAll(extraItems);
  if (items.isEmpty) return;

  showChatMenu(
    context: context,
    anchorRect: anchorRect,
    compact: true,
    items: items,
  );
}
