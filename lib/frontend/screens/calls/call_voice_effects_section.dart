import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/calls/call_voice_effects.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/hint_bubble.dart';

class CallVoiceEffectsSection extends StatelessWidget {
  final CallVoiceEffects effects;

  const CallVoiceEffectsSection({super.key, required this.effects});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<(CallVoiceEffect?, bool)>(
      valueListenable: effects.state,
      builder: (context, state, _) {
        final (selected, switching) = state;
        if (selected == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text(
                l10n.callVoiceEffectsTitle,
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(
                l10n.callVoiceEffectsSubtitle,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ),
            for (final preset in CallVoiceEffect.values)
              Builder(
                builder: (anchor) {
                  final label = switch (preset) {
                    CallVoiceEffect.original => l10n.callVoiceEffectOriginal,
                    CallVoiceEffect.robot => l10n.callVoiceEffectRobot,
                  };
                  final icon = switch (preset) {
                    CallVoiceEffect.original => Symbols.mic,
                    CallVoiceEffect.robot => Symbols.graphic_eq,
                  };
                  final isSelected = selected == preset;
                  return ListTile(
                    leading: Icon(
                      icon,
                      color: isSelected ? cs.primary : cs.onSurface,
                    ),
                    title: Text(label),
                    trailing: isSelected
                        ? Icon(Symbols.check, color: cs.primary)
                        : null,
                    selected: isSelected,
                    enabled: !switching,
                    onTap: () async {
                      final applied = await effects.select(preset);
                      if (!applied &&
                          anchor.mounted &&
                          effects.selected != null) {
                        showHintBubble(anchor, l10n.callVoiceEffectFailed);
                      }
                    },
                  );
                },
              ),
          ],
        );
      },
    );
  }
}
