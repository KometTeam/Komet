import 'package:flutter/material.dart';

import '../../../core/push/fkm_bridge.dart';
import '../../../core/push/fkm_controller.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/custom_notification.dart';

Future<bool> enableFkm(BuildContext context) async {
  final applied = await FkmController.instance.setEnabled(true);
  if (!context.mounted) return applied;
  if (!applied) {
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.notificationsFkmPermissionDenied,
    );
    return false;
  }
  await _offerBatteryExemption(context);
  return true;
}

Future<void> _offerBatteryExemption(BuildContext context) async {
  if (await FkmBridge.instance.isIgnoringBatteryOptimizations()) return;
  if (!context.mounted) return;
  final l10n = AppLocalizations.of(context)!;
  final confirmed = await showConfirmDialog(
    context,
    title: l10n.notificationsFkmBatteryTitle,
    message: l10n.notificationsFkmBatteryMessage,
    confirmLabel: l10n.notificationsFkmBatteryAction,
  );
  if (!confirmed) return;
  await FkmBridge.instance.requestIgnoreBatteryOptimizations();
}
