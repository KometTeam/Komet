import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/utils/format.dart';
import '../../../l10n/app_localizations.dart';
import '../glossy_pill.dart';

class ContactProfileMetadataCard extends StatelessWidget {
  const ContactProfileMetadataCard({
    super.key,
    required this.userId,
    required this.registrationTime,
    required this.onCopyId,
  });

  final int userId;
  final Object? registrationTime;
  final VoidCallback onCopyId;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final timestamp = registrationTime;
    final date =
        timestamp is int && timestamp > 0 && timestamp <= 8640000000000000
        ? formatDateTimeNumeric(DateTime.fromMillisecondsSinceEpoch(timestamp))
        : null;
    final labelStyle = TextStyle(color: cs.onSurfaceVariant, fontSize: 13);

    return Tooltip(
      message: l10n.callOutTapToCopy,
      child: GlossyPill(
        onTap: onCopyId,
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        depth: 6,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.chatInfoRowUserId, style: labelStyle),
                  const SizedBox(height: 4),
                  Text(
                    '$userId',
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (date != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      l10n.contactProfileInfoRegistration,
                      style: labelStyle,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      date,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Symbols.content_copy, size: 20, color: cs.primary),
          ],
        ),
      ),
    );
  }
}
