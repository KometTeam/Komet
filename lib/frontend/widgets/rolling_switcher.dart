import 'package:flutter/material.dart';

class RollingSwitcher extends StatefulWidget {
  final int value;
  final Object? identity;
  final AlignmentGeometry alignment;
  final Widget child;

  const RollingSwitcher({
    super.key,
    required this.value,
    this.identity,
    this.alignment = Alignment.center,
    required this.child,
  });

  static const Duration duration = Duration(milliseconds: 260);

  @override
  State<RollingSwitcher> createState() => _RollingSwitcherState();
}

class _RollingSwitcherState extends State<RollingSwitcher> {
  bool _increasing = true;

  ValueKey<(int, Object?)> get _key =>
      ValueKey((widget.value, widget.identity));

  @override
  void didUpdateWidget(RollingSwitcher old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value) _increasing = widget.value > old.value;
  }

  @override
  Widget build(BuildContext context) {
    final current = _key;
    return AnimatedSwitcher(
      duration: RollingSwitcher.duration,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (child, previous) =>
          Stack(alignment: widget.alignment, children: [...previous, ?child]),
      transitionBuilder: (child, animation) {
        final fromAbove = (child.key == current) == _increasing;
        return ClipRect(
          child: FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween(
                begin: Offset(0, fromAbove ? -1 : 1),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
        );
      },
      child: KeyedSubtree(key: current, child: widget.child),
    );
  }
}
