import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/config/app_main_navigation_tabs.dart';
import '../../core/utils/haptics.dart';
import '../../l10n/app_localizations.dart';
import 'settings_card.dart';

class MainNavigationSettingsCard extends StatelessWidget {
  const MainNavigationSettingsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return SettingsPanel(
      padding: EdgeInsets.zero,
      child: ValueListenableBuilder<MainNavigationTabs>(
        valueListenable: AppMainNavigationTabs.current,
        builder: (context, tabs, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.appearanceNavigationTitle,
                    style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.appearanceNavigationSubtitle,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  ),
                ],
              ),
            ),
            SettingsToggleTile(
              icon: Symbols.call,
              label: l10n.chatListNavCalls,
              value: tabs.showCalls,
              onChanged: (show) {
                Haptics.selection();
                AppMainNavigationTabs.save(
                  AppMainNavigationTabs.current.value.withCalls(show),
                );
              },
            ),
            SettingsToggleTile(
              icon: Symbols.person_pin,
              label: l10n.chatListNavContacts,
              value: tabs.showContacts,
              onChanged: (show) {
                Haptics.selection();
                AppMainNavigationTabs.save(
                  AppMainNavigationTabs.current.value.withContacts(show),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
