import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../core/config/komet_settings.dart';
import '../../../../core/utils/format.dart';
import '../../../../l10n/app_localizations.dart';
import '../../hint_bubble.dart';
import '../../message_actions_overlay.dart' show MessageActionNote;

List<MessageActionNote> messageMetaNotes(
  AppLocalizations l10n, {
  required bool likelyForwarded,
  required int? typingMs,
}) => [
  if (likelyForwarded && KometSettings.showForward.value)
    MessageActionNote(Symbols.forward, l10n.metaMarksLikelyForwarded),
  if (typingMs != null && KometSettings.showTypingTime.value)
    MessageActionNote(
      Symbols.timer,
      l10n.metaMarksTypingTime(formatApproxDuration(l10n, typingMs)),
    ),
];

class MetaHintMark extends StatelessWidget {
  final ValueListenable<bool> enabled;
  final IconData icon;
  final String hint;
  final Color color;

  const MetaHintMark({
    super.key,
    required this.enabled,
    required this.icon,
    required this.hint,
    required this.color,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: enabled,
    builder: (context, enabled, _) => enabled
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => showHintBubble(context, hint),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Icon(icon, size: 12, fill: 1, color: color),
            ),
          )
        : const SizedBox.shrink(),
  );
}

class LikelyForwardedMark extends StatelessWidget {
  final Color color;

  const LikelyForwardedMark({super.key, required this.color});

  @override
  Widget build(BuildContext context) => MetaHintMark(
    enabled: KometSettings.showForward,
    icon: Symbols.forward,
    hint: AppLocalizations.of(context)!.metaMarksLikelyForwarded,
    color: color,
  );
}

class TypingTimeMark extends StatelessWidget {
  final int typingMs;
  final Color color;

  const TypingTimeMark({
    super.key,
    required this.typingMs,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return MetaHintMark(
      enabled: KometSettings.showTypingTime,
      icon: Symbols.timer,
      hint: l10n.metaMarksTypingTime(formatApproxDuration(l10n, typingMs)),
      color: color,
    );
  }
}

class SilentScheduledMark extends StatelessWidget {
  final Color color;
  final double size;

  const SilentScheduledMark({
    super.key,
    required this.color,
    this.size = 12,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Icon(
        Symbols.notifications_off,
        size: size,
        color: color,
      ),
    );
  }
}

class PinMark extends StatelessWidget {
  final bool forMe;
  final Color color;
  final double fontSize;

  const PinMark({
    super.key,
    required this.forMe,
    required this.color,
    this.fontSize = 11,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Semantics(
      label: forMe ? l10n.pinMarkForMe : l10n.pinMarkForAll,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            Icon(Symbols.push_pin, size: fontSize + 1, fill: 1, color: color),
            if (forMe)
              Text(
                '${l10n.pinMarkForYou} ·',
                style: TextStyle(color: color, fontSize: fontSize),
              ),
          ],
        ),
      ),
    );
  }
}

class ViewsMark extends StatelessWidget {
  final ValueListenable<int?> views;
  final Color color;
  final double fontSize;

  const ViewsMark({
    super.key,
    required this.views,
    required this.color,
    this.fontSize = 11,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int?>(
    valueListenable: views,
    builder: (context, count, _) {
      if (count == null) return const SizedBox.shrink();
      return Semantics(
        label: '${AppLocalizations.of(context)!.channelPostViews}: $count',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.visibility, size: fontSize + 2, color: color),
              const SizedBox(width: 2),
              Text(
                formatCompactCount(count),
                style: TextStyle(color: color, fontSize: fontSize),
              ),
            ],
          ),
        ),
      );
    },
  );
}
