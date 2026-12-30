import 'package:flutter/widgets.dart';

import '../../l10n/app_localizations.dart';
import 'confirm_dialog.dart';

const int _quietParts = 10;

bool needsSplitConfirm(int parts) => parts > _quietParts;

Future<bool> confirmSplitSend(BuildContext context, int parts) {
  final l10n = AppLocalizations.of(context)!;
  return showConfirmDialog(
    context,
    message: l10n.chatSendSplitConfirm(parts),
    confirmLabel: l10n.chatSendConfirmAction,
  );
}
