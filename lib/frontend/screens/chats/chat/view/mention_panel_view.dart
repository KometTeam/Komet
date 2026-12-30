import 'package:flutter/material.dart';

import 'package:komet/core/config/app_composer_style.dart';
import 'package:komet/frontend/screens/chats/chat/mention_panel_controller.dart';
import 'package:komet/frontend/widgets/glossy_pill.dart';
import 'package:komet/frontend/widgets/mention_suggestions_panel.dart';

import 'composer_metrics.dart';

class MentionPanelView extends StatelessWidget {
  const MentionPanelView({super.key, required this.mentionPanel});

  final MentionPanelController mentionPanel;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ComposerStyle>(
      valueListenable: AppComposerStyle.current,
      builder: (context, style, _) => ComposerTray(
        animation: mentionPanel.anim,
        metrics: ComposerMetrics.of(style),
        child: ValueListenableBuilder<List<MentionCandidate>>(
          valueListenable: mentionPanel.matches,
          builder: (context, matches, _) => ValueListenableBuilder<bool>(
            valueListenable: mentionPanel.loadingMore,
            builder: (context, loading, _) => MentionSuggestionsPanel(
              candidates: matches,
              loadingMore: loading && mentionPanel.hasMore,
              onSelected: mentionPanel.select,
              onLoadMore: mentionPanel.loadMore,
            ),
          ),
        ),
      ),
    );
  }
}

class ComposerTray extends StatelessWidget {
  const ComposerTray({
    super.key,
    required this.animation,
    required this.metrics,
    required this.child,
  });

  final Animation<double> animation;
  final ComposerMetrics metrics;
  final Widget child;

  static const double _radius = 24;

  @override
  Widget build(BuildContext context) {
    final surface = Padding(
      padding: EdgeInsets.symmetric(horizontal: metrics.traySideInset),
      child: _surface(
        Theme.of(context).colorScheme,
        Padding(
          padding: EdgeInsets.only(bottom: metrics.trayTuck),
          child: child,
        ),
      ),
    );
    return AnimatedBuilder(
      animation: animation,
      child: surface,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(
          animation.value.clamp(0.0, 1.0),
        );
        if (t == 0) return const SizedBox.shrink();
        return IgnorePointer(
          ignoring: t < 1,
          child: ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: t,
              child: child,
            ),
          ),
        );
      },
    );
  }

  Widget _surface(ColorScheme cs, Widget child) {
    const radius = BorderRadius.vertical(top: Radius.circular(_radius));
    if (metrics.glossy) {
      return GlossyPill(
        color: ComposerMetrics.solidPillColor(cs),
        borderRadius: radius,
        borderSide: ComposerMetrics.pillBorder(cs),
        depth: 8,
        child: Material(type: MaterialType.transparency, child: child),
      );
    }
    return Material(
      color: cs.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.3)),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
