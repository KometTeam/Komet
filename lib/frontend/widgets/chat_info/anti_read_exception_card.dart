import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/config/komet_settings.dart';
import '../../../core/storage/token_storage.dart';
import '../../../core/utils/haptics.dart';
import '../../../l10n/app_localizations.dart';
import '../hint_bubble.dart';
import '../settings_card.dart';

class AntiReadExceptionCard extends StatefulWidget {
  const AntiReadExceptionCard({
    super.key,
    required this.accountId,
    required this.chatId,
  });

  final int accountId;
  final int chatId;

  @override
  State<AntiReadExceptionCard> createState() => _AntiReadExceptionCardState();
}

class _AntiReadExceptionCardState extends State<AntiReadExceptionCard> {
  final _tileKey = GlobalKey();
  late final int _accountGeneration;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _accountGeneration = KometSettings.antiReadAccountGeneration(
      widget.accountId,
    );
  }

  bool get _accountCurrent =>
      KometSettings.antiReadAccountGeneration(widget.accountId) ==
          _accountGeneration &&
      TokenStorage.knownActiveAccountId == widget.accountId;

  Future<void> _save(bool value) async {
    if (_saving || !KometSettings.antiRead.value || !_accountCurrent) return;
    setState(() => _saving = true);
    Haptics.selection();
    var saved = false;
    try {
      saved = await KometSettings.setAntiReadException(
        widget.accountId,
        widget.chatId,
        value,
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() => _saving = false);
    final anchor = _tileKey.currentContext;
    if (!saved && _accountCurrent && anchor != null && anchor.mounted) {
      showHintBubble(
        anchor,
        AppLocalizations.of(anchor)!.antiReadExceptionSaveFailed,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ValueListenableBuilder<bool>(
      valueListenable: KometSettings.antiRead,
      builder: (context, enabled, _) {
        if (!enabled) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: SettingsCard(
            children: [
              ValueListenableBuilder<Set<String>>(
                valueListenable: KometSettings.antiReadExceptions,
                builder: (context, _, _) => SettingsToggleTile(
                  key: _tileKey,
                  icon: Symbols.mark_chat_read,
                  label: l10n.antiReadExceptionTitle,
                  subtitle: l10n.antiReadExceptionSubtitle,
                  value: KometSettings.isAntiReadException(
                    widget.accountId,
                    widget.chatId,
                  ),
                  enabled: !_saving && _accountCurrent,
                  onChanged: _save,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
