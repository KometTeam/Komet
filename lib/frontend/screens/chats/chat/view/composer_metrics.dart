import 'package:flutter/material.dart';
import 'package:komet/core/config/app_composer_style.dart';

class ComposerMetrics {
  const ComposerMetrics({required this.glossy});

  factory ComposerMetrics.of(ComposerStyle style) =>
      ComposerMetrics(glossy: ComposerChrome.isGlossy(style));

  final bool glossy;

  double get controlSize => glossy ? 54 : 48;

  double get barSideInset => glossy ? 12 : 0;

  double get barVerticalInset => glossy ? 8 : 4;

  double get trayTuck => glossy ? barVerticalInset + controlSize / 2 : 0;

  double get traySideInset => glossy ? barSideInset : 8;

  bool get trayHidesAction => glossy;

  static Color solidPillColor(ColorScheme cs) => Color.alphaBlend(
    cs.surfaceContainerHighest.withValues(alpha: 0.92),
    cs.surface,
  );

  static BorderSide pillBorder(ColorScheme cs) =>
      BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5), width: 0.5);
}
