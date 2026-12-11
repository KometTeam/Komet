import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../../core/config/app_motion.dart';
import '../../core/config/app_shape.dart';
import '../../core/config/launch_flags.dart';
import '../../core/push/fkm_controller.dart';
import '../../core/push/notification_nudge.dart';
import '../../l10n/app_localizations.dart';
import '../screens/profile/fkm_enable_flow.dart';
import 'sheet_helpers.dart';

const String notificationBellAsset =
    'assets/lottie/ic_notifications_off_to_active.json';

enum NotificationPromptChoice { primary, secondary }

class NotificationPrompts {
  NotificationPrompts._();

  static bool _showing = false;
  static bool _restoreOffered = false;

  static Future<void> maybeShow(BuildContext context) async {
    if (_showing || LaunchFlags.debugTest) return;
    final fkm = FkmController.instance;
    _showing = true;
    try {
      await fkm.ready;
      if (!context.mounted) return;
      if (!fkm.dismissed.value) _restoreOffered = false;
      if (fkm.enabled.value && fkm.dismissed.value) {
        if (_restoreOffered) return;
        _restoreOffered = true;
        await _offerRestore(context);
        return;
      }
      final nudge = NotificationNudge.instance;
      await nudge.load();
      if (!context.mounted || !nudge.shouldOffer) return;
      await nudge.markShown();
      if (!context.mounted) return;
      await _offerEnable(context, nudge);
    } finally {
      _showing = false;
    }
  }

  static Future<void> _offerEnable(
    BuildContext context,
    NotificationNudge nudge,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final choice = await showNotificationPromptSheet(
      context,
      title: l10n.notificationNudgeTitle,
      primaryLabel: l10n.notificationNudgeEnable,
      secondaryLabel: l10n.notificationNudgeNever,
    );
    switch (choice) {
      case NotificationPromptChoice.primary:
        if (context.mounted) await enableFkm(context);
      case NotificationPromptChoice.secondary:
        await nudge.neverAgain();
      case null:
        return;
    }
  }

  static Future<void> _offerRestore(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final choice = await showNotificationPromptSheet(
      context,
      title: l10n.fkmDismissedTitle,
      body: l10n.fkmDismissedBody,
      primaryLabel: l10n.fkmDismissedRestore,
      secondaryLabel: l10n.fkmDismissedDisable,
    );
    switch (choice) {
      case NotificationPromptChoice.primary:
        await FkmController.instance.restoreNotification();
      case NotificationPromptChoice.secondary:
        await FkmController.instance.setEnabled(false);
      case null:
        return;
    }
  }
}

Future<NotificationPromptChoice?> showNotificationPromptSheet(
  BuildContext context, {
  required String title,
  String? body,
  required String primaryLabel,
  required String secondaryLabel,
}) {
  final cs = Theme.of(context).colorScheme;
  return showAppBottomSheet<NotificationPromptChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: cs.surfaceContainerHigh,
    shape: kSheetShape,
    builder: (_) => NotificationPromptSheet(
      title: title,
      body: body,
      primaryLabel: primaryLabel,
      secondaryLabel: secondaryLabel,
    ),
  );
}

class NotificationPromptSheet extends StatelessWidget {
  const NotificationPromptSheet({
    super.key,
    required this.title,
    this.body,
    required this.primaryLabel,
    required this.secondaryLabel,
  });

  final String title;
  final String? body;
  final String primaryLabel;
  final String secondaryLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: RingingBell(color: cs.primary, size: 96)),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 15,
                  height: 1.35,
                ),
              ),
            ],
            const SizedBox(height: 28),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, NotificationPromptChoice.primary),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: AppShape.buttonBorder,
              ),
              child: Text(
                primaryLabel,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, NotificationPromptChoice.secondary),
              style: TextButton.styleFrom(
                foregroundColor: cs.onSurfaceVariant.withValues(alpha: 0.7),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: AppShape.buttonBorder,
              ),
              child: Text(
                secondaryLabel,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class RingingBell extends StatefulWidget {
  const RingingBell({super.key, required this.color, this.size = 96});

  static const Duration delay = Duration(milliseconds: 280);

  final Color color;
  final double size;

  @override
  State<RingingBell> createState() => _RingingBellState();
}

class _RingingBellState extends State<RingingBell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  Timer? _start;

  @override
  void initState() {
    super.initState();
    if (!AppMotion.enabled.value) {
      _controller.value = 1;
      return;
    }
    _start = Timer(RingingBell.delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _start?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: widget.size,
      child: Lottie.asset(
        notificationBellAsset,
        controller: _controller,
        fit: BoxFit.contain,
        delegates: LottieDelegates(
          values: [
            ValueDelegate.color(const ['**'], value: widget.color),
          ],
        ),
      ),
    );
  }
}
