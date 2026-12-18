import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/calls/call_session.dart';
import '../../../core/config/app_colors.dart';
import 'call_controls.dart';

class CallTileButton extends StatelessWidget {
  final IconData icon;
  final bool compact;
  final String tooltip;
  final VoidCallback onTap;

  const CallTileButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.compact = false,
  });

  static double sideFor({required bool compact}) => compact ? 28 : 34;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: CallPressScale(
        child: Material(
          color: Colors.black.withValues(alpha: 0.45),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox.square(
              dimension: sideFor(compact: compact),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutBack,
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: Icon(
                  icon,
                  key: ValueKey(icon),
                  size: compact ? 15 : 18,
                  color: Colors.white,
                  weight: 600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CallExpandButton extends StatelessWidget {
  final bool expanded;
  final bool compact;
  final String tooltip;
  final VoidCallback onTap;

  const CallExpandButton({
    super.key,
    required this.expanded,
    required this.tooltip,
    required this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) => CallTileButton(
    icon: expanded ? Symbols.close_fullscreen : Symbols.open_in_full,
    tooltip: tooltip,
    onTap: onTap,
    compact: compact,
  );
}

class CallStage extends StatefulWidget {
  static const double _radius = 18;

  final Widget media;
  final String label;
  final IconData labelIcon;
  final bool speaking;
  final String collapseTooltip;
  final VoidCallback onCollapse;
  final bool fullscreen;
  final String fullscreenTooltip;
  final VoidCallback onToggleFullscreen;
  final Object? mediaKey;
  final Widget Function(bool iconsOnly)? sourceSwitch;

  const CallStage({
    super.key,
    required this.media,
    required this.label,
    required this.labelIcon,
    required this.collapseTooltip,
    required this.onCollapse,
    required this.fullscreenTooltip,
    required this.onToggleFullscreen,
    this.speaking = false,
    this.fullscreen = false,
    this.mediaKey,
    this.sourceSwitch,
  });

  @override
  State<CallStage> createState() => _CallStageState();
}

class _CallStageState extends State<CallStage>
    with SingleTickerProviderStateMixin {
  static const double _doubleTapScale = 2.5;

  final TransformationController _zoom = TransformationController();
  late final AnimationController _zoomMotion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addListener(_onZoomTick);
  Animatable<Matrix4>? _zoomPath;
  Offset? _doubleTapAt;

  @override
  void didUpdateWidget(CallStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaKey == widget.mediaKey) return;
    _zoomMotion.stop();
    _zoomPath = null;
    _zoom.value = Matrix4.identity();
  }

  @override
  void dispose() {
    _zoomMotion.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _onZoomTick() {
    final path = _zoomPath;
    if (path != null) _zoom.value = path.evaluate(_zoomMotion);
  }

  void _toggleZoom() {
    final at = _doubleTapAt;
    final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
    final target = zoomed || at == null
        ? Matrix4.identity()
        : (Matrix4.diagonal3Values(_doubleTapScale, _doubleTapScale, 1)
            ..setTranslationRaw(
              -at.dx * (_doubleTapScale - 1),
              -at.dy * (_doubleTapScale - 1),
              0,
            ));
    _zoomPath = Matrix4Tween(
      begin: _zoom.value,
      end: target,
    ).chain(CurveTween(curve: Curves.easeOutCubic));
    _zoomMotion.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final radius = widget.fullscreen ? 0.0 : CallStage._radius;
    final inset = widget.fullscreen
        ? MediaQuery.paddingOf(context)
        : EdgeInsets.zero;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          GestureDetector(
            onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
            onDoubleTap: _toggleZoom,
            child: InteractiveViewer(
              transformationController: _zoom,
              maxScale: 5,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: KeyedSubtree(
                  key: ValueKey(widget.mediaKey),
                  child: SizedBox.expand(child: widget.media),
                ),
              ),
            ),
          ),
          Positioned(
            left: (wide ? 14 : 10) + inset.left,
            bottom: (wide ? 14 : 10) + inset.bottom,
            right: 64 + inset.right,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final sourceSwitch = widget.sourceSwitch;
                final iconsOnly =
                    constraints.maxWidth <
                    MediaQuery.textScalerOf(
                      context,
                    ).scale(CallSourceSwitch.labelledWidth);
                return Align(
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: _StageLabel(
                          icon: widget.labelIcon,
                          text: widget.label,
                        ),
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.centerLeft,
                        child: sourceSwitch == null
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: sourceSwitch(iconsOnly),
                              ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Positioned(
            top: (wide ? 12 : 8) + inset.top,
            right: (wide ? 12 : 8) + inset.right,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CallTileButton(
                  icon: widget.fullscreen
                      ? Symbols.fullscreen_exit
                      : Symbols.fullscreen,
                  tooltip: widget.fullscreenTooltip,
                  onTap: widget.onToggleFullscreen,
                ),
                if (!widget.fullscreen) ...[
                  const SizedBox(width: 8),
                  CallExpandButton(
                    expanded: true,
                    tooltip: widget.collapseTooltip,
                    onTap: widget.onCollapse,
                  ),
                ],
              ],
            ),
          ),
          IgnorePointer(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: widget.speaking ? kSuccessGreen : Colors.transparent,
                  width: 2.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StageLabel extends StatelessWidget {
  final IconData icon;
  final String text;

  const _StageLabel({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: Colors.white, fill: 1),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CallSourceSwitch extends StatelessWidget {
  static const Duration _move = Duration(milliseconds: 220);
  static const double labelledWidth = 300;

  final CallVideoSource value;
  final ValueChanged<CallVideoSource> onChanged;
  final String screenLabel;
  final String cameraLabel;
  final bool iconsOnly;

  const CallSourceSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.screenLabel,
    required this.cameraLabel,
    this.iconsOnly = false,
  });

  void _select(CallVideoSource source) {
    if (source != value) onChanged(source);
  }

  @override
  Widget build(BuildContext context) {
    final screen = value == CallVideoSource.screen;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: IntrinsicWidth(
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedAlign(
                  duration: _move,
                  curve: Curves.easeOutCubic,
                  alignment: screen
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: 0.5,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: _SourceSegment(
                      icon: Symbols.screen_share,
                      label: screenLabel,
                      iconOnly: iconsOnly,
                      selected: screen,
                      onTap: () => _select(CallVideoSource.screen),
                    ),
                  ),
                  Expanded(
                    child: _SourceSegment(
                      icon: Symbols.videocam,
                      label: cameraLabel,
                      iconOnly: iconsOnly,
                      selected: !screen,
                      onTap: () => _select(CallVideoSource.camera),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceSegment extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool iconOnly;
  final bool selected;
  final VoidCallback onTap;

  const _SourceSegment({
    required this.icon,
    required this.label,
    required this.iconOnly,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final segment = Semantics(
      button: true,
      selected: selected,
      label: iconOnly ? label : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: selected ? Colors.black : Colors.white),
          duration: CallSourceSwitch._move,
          builder: (context, color, _) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 16, color: color, fill: 1),
                if (!iconOnly) ...[
                  const SizedBox(width: 6),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: color,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return iconOnly ? Tooltip(message: label, child: segment) : segment;
  }
}

class CallSidebarHandle extends StatelessWidget {
  static const double width = 28;

  final bool open;
  final String tooltip;
  final VoidCallback onTap;

  const CallSidebarHandle({
    super.key,
    required this.open,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Center(
        child: Tooltip(
          message: tooltip,
          child: CallPressScale(
            child: Material(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: SizedBox(
                  width: 24,
                  height: 56,
                  child: AnimatedRotation(
                    turns: open ? 0 : 0.5,
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    child: Icon(
                      Symbols.chevron_right,
                      size: 20,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CallStrip<T extends Object> extends StatelessWidget {
  static const double aspect = 4 / 3;

  final List<T> ids;
  final double extent;
  final Axis axis;
  final double gap;
  final Widget Function(BuildContext context, T id, Size size) tileBuilder;

  const CallStrip({
    super.key,
    required this.ids,
    required this.extent,
    required this.tileBuilder,
    this.axis = Axis.horizontal,
    this.gap = 8,
  });

  static Size tileSize(double extent, Axis axis) => axis == Axis.horizontal
      ? Size(extent * aspect, extent)
      : Size(extent, extent / aspect);

  static int fittingCount(
    double length,
    double extent,
    double gap, {
    Axis axis = Axis.horizontal,
  }) {
    final tile = tileSize(extent, axis);
    final main = axis == Axis.horizontal ? tile.width : tile.height;
    return ((length + gap) / (main + gap)).ceil();
  }

  @override
  Widget build(BuildContext context) {
    final tile = tileSize(extent, axis);
    final horizontal = axis == Axis.horizontal;
    return SizedBox(
      width: horizontal ? null : extent,
      height: horizontal ? extent : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final main = horizontal ? tile.width : tile.height;
          final available = horizontal
              ? constraints.maxWidth
              : constraints.maxHeight;
          final total = ids.length * (main + gap) - gap;
          Widget item(T id) => SizedBox.fromSize(
            key: ValueKey(id),
            size: tile,
            child: RepaintBoundary(child: tileBuilder(context, id, tile)),
          );
          Widget spacer() =>
              horizontal ? SizedBox(width: gap) : SizedBox(height: gap);
          if (total <= available) {
            return Flex(
              direction: axis,
              mainAxisAlignment: horizontal
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                for (final (index, id) in ids.indexed) ...[
                  if (index > 0) spacer(),
                  item(id),
                ],
              ],
            );
          }
          return ListView.separated(
            scrollDirection: axis,
            itemCount: ids.length,
            separatorBuilder: (_, _) => spacer(),
            itemBuilder: (context, index) => item(ids[index]),
          );
        },
      ),
    );
  }
}
