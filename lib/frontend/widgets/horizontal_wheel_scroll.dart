import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

void scrollHorizontallyWithWheel(
  ScrollController controller,
  PointerSignalEvent signal,
) {
  if (signal is! PointerScrollEvent) return;
  if (!controller.hasClients) return;
  final dy = signal.scrollDelta.dy;
  if (dy == 0) return;
  final position = controller.position;
  final next = (controller.offset + dy)
      .clamp(position.minScrollExtent, position.maxScrollExtent)
      .toDouble();
  if (next == controller.offset) return;
  controller.jumpTo(next);
}
