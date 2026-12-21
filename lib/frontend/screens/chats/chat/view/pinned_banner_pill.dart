import 'package:flutter/material.dart';
import 'package:komet/core/media/media_playback.dart';
import 'package:komet/frontend/screens/chats/chat/pinned_bar_controller.dart';
import 'package:komet/frontend/widgets/media_playback_pill.dart';

import 'pinned_message_bar.dart';

class PinnedBarView extends StatelessWidget {
  final PinnedBarController controller;
  final PinnedBarEntry? remembered;
  final PinnedBarActions actions;
  final bool frosted;
  final bool liquidChrome;
  final BackdropKey? backdropKey;

  const PinnedBarView({
    super.key,
    required this.controller,
    required this.remembered,
    required this.actions,
    required this.frosted,
    required this.liquidChrome,
    required this.backdropKey,
  });

  PinnedBarEntry? get _entry =>
      controller.loaded ? controller.entry : remembered;

  Widget? _bar({required bool floating, BorderRadius? borderRadius}) {
    final entry = _entry;
    if (entry == null) return null;
    return PinnedMessageBar(
      entry: entry,
      actions: actions,
      floating: floating,
      borderRadius: borderRadius,
      frosted: frosted,
      liquid: liquidChrome,
      backdropKey: backdropKey,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) =>
        _bar(floating: false) ?? const SizedBox(width: double.infinity),
  );

  Widget withPlayback() => ListenableBuilder(
    listenable: Listenable.merge([controller, MediaPlayback.instance.primary]),
    builder: (context, _) {
      final merged = MediaPlayback.instance.primary.value != null;
      final bar = _bar(
        floating: true,
        borderRadius: merged
            ? const BorderRadius.vertical(top: Radius.circular(16))
            : null,
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?bar,
          MediaPlaybackPill(
            borderRadius: bar == null
                ? BorderRadius.circular(16)
                : const BorderRadius.vertical(bottom: Radius.circular(16)),
          ),
        ],
      );
    },
  );
}
