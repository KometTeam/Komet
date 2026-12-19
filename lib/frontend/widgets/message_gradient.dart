import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../core/config/app_message_gradient.dart';

class MessageGradientTheme {
  static final Expando<(MessageGradientColors, ThemeData)> _cache =
      Expando<(MessageGradientColors, ThemeData)>();

  static ThemeData of(ThemeData base, MessageGradientColors colors) {
    final cached = _cache[base];
    if (cached != null && cached.$1 == colors) return cached.$2;
    final theme = base.copyWith(colorScheme: colors.applyTo(base.colorScheme));
    _cache[base] = (colors, theme);
    return theme;
  }
}

class MessageGradientFrame extends SingleChildRenderObjectWidget {
  const MessageGradientFrame({super.key, required Widget super.child});

  @override
  RenderMessageGradientFrame createRenderObject(BuildContext context) =>
      RenderMessageGradientFrame();
}

class RenderMessageGradientFrame extends RenderProxyBox {}

class MessageGradientBackground extends SingleChildRenderObjectWidget {
  const MessageGradientBackground({
    super.key,
    required this.colors,
    this.borderRadius,
    super.child,
  });

  final MessageGradientColors colors;
  final BorderRadiusGeometry? borderRadius;

  @override
  RenderMessageGradient createRenderObject(BuildContext context) =>
      RenderMessageGradient(
        colors: colors,
        borderRadius: borderRadius,
        textDirection: Directionality.maybeOf(context),
        scroll: _scrollOf(context),
        frame: _frameOf(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMessageGradient renderObject,
  ) {
    renderObject
      ..colors = colors
      ..borderRadius = borderRadius
      ..textDirection = Directionality.maybeOf(context)
      ..scroll = _scrollOf(context)
      ..frame = _frameOf(context)
      ..watchPlacement();
  }

  static Listenable? _scrollOf(BuildContext context) =>
      Scrollable.maybeOf(context, axis: Axis.vertical)?.position;

  static RenderMessageGradientFrame? _frameOf(BuildContext context) =>
      context.findAncestorRenderObjectOfType<RenderMessageGradientFrame>();
}

class RenderMessageGradient extends RenderProxyBox {
  RenderMessageGradient({
    required MessageGradientColors colors,
    BorderRadiusGeometry? borderRadius,
    TextDirection? textDirection,
    Listenable? scroll,
    RenderMessageGradientFrame? frame,
  }) : _colors = colors,
       _borderRadius = borderRadius,
       _textDirection = textDirection,
       _scroll = scroll,
       _frame = frame;

  final Paint _fill = Paint();
  double? _paintedTop;
  double? _paintedHeight;

  MessageGradientColors _colors;
  MessageGradientColors get colors => _colors;
  set colors(MessageGradientColors value) {
    if (value == _colors) return;
    _colors = value;
    markNeedsPaint();
  }

  BorderRadiusGeometry? _borderRadius;
  set borderRadius(BorderRadiusGeometry? value) {
    if (value == _borderRadius) return;
    _borderRadius = value;
    markNeedsPaint();
  }

  TextDirection? _textDirection;
  set textDirection(TextDirection? value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsPaint();
  }

  Listenable? _scroll;
  set scroll(Listenable? value) {
    if (identical(value, _scroll)) return;
    if (attached) _scroll?.removeListener(markNeedsPaint);
    _scroll = value;
    if (attached) _scroll?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  RenderMessageGradientFrame? _frame;
  set frame(RenderMessageGradientFrame? value) {
    if (identical(value, _frame)) return;
    _frame = value;
    markNeedsPaint();
  }

  BorderRadius get _resolvedRadius =>
      _borderRadius?.resolve(_textDirection) ?? BorderRadius.zero;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scroll?.addListener(markNeedsPaint);
    _GradientPlacementWatch.instance.attach(this);
  }

  @override
  void detach() {
    _scroll?.removeListener(markNeedsPaint);
    _GradientPlacementWatch.instance.detach(this);
    super.detach();
  }

  void watchPlacement() {
    if (attached) _GradientPlacementWatch.instance.watch(this);
  }

  bool get _moved {
    if (!attached || !hasSize) return false;
    final metrics = _frameMetrics();
    if (metrics == null) return false;
    final top = localToGlobal(Offset.zero, ancestor: metrics.ancestor).dy;
    return top != _paintedTop || metrics.height != _paintedHeight;
  }

  ({RenderObject? ancestor, double height})? _frameMetrics() {
    final frame = _frame;
    if (frame != null && frame.attached && frame.hasSize) {
      return (ancestor: frame, height: frame.size.height);
    }
    final root = owner?.rootNode;
    if (root is RenderView) return (ancestor: root, height: root.size.height);
    return null;
  }

  Shader? shaderFor(RenderBox painter, Offset paintOrigin) {
    final metrics = _frameMetrics();
    if (metrics == null || metrics.height <= 0) return null;
    final top = painter
        .localToGlobal(Offset.zero, ancestor: metrics.ancestor)
        .dy;
    return _shader(paintOrigin.dy - top, metrics.height);
  }

  Shader _shader(double frameTop, double height) => ui.Gradient.linear(
    Offset(0, frameTop),
    Offset(0, frameTop + height),
    _colors.stops,
  );

  @override
  void paint(PaintingContext context, Offset offset) {
    final metrics = _frameMetrics();
    if (metrics != null && metrics.height > 0 && !size.isEmpty) {
      final top = localToGlobal(Offset.zero, ancestor: metrics.ancestor).dy;
      _paintedTop = top;
      _paintedHeight = metrics.height;
      _fill.shader = _shader(offset.dy - top, metrics.height);
      context.canvas.drawRRect(_resolvedRadius.toRRect(offset & size), _fill);
      watchPlacement();
    }
    super.paint(context, offset);
  }
}

class _GradientPlacementWatch with WidgetsBindingObserver {
  _GradientPlacementWatch._();

  static final instance = _GradientPlacementWatch._();

  static const int _settleFrames = 20;

  final Set<RenderMessageGradient> _attached = {};
  final Map<RenderMessageGradient, int> _calmFrames = {};
  bool _scheduled = false;

  void attach(RenderMessageGradient gradient) {
    if (_attached.isEmpty) WidgetsBinding.instance.addObserver(this);
    _attached.add(gradient);
    watch(gradient);
  }

  void detach(RenderMessageGradient gradient) {
    _calmFrames.remove(gradient);
    if (_attached.remove(gradient) && _attached.isEmpty) {
      WidgetsBinding.instance.removeObserver(this);
    }
  }

  void watch(RenderMessageGradient gradient) {
    _calmFrames[gradient] = 0;
    _schedule();
  }

  @override
  void didChangeMetrics() {
    for (final gradient in _attached) {
      watch(gradient);
    }
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback(
      _check,
      debugLabel: 'MessageGradient.placement',
    );
  }

  void _check(Duration _) {
    _scheduled = false;
    for (final gradient in _calmFrames.keys.toList()) {
      if (!gradient.attached) {
        _calmFrames.remove(gradient);
        continue;
      }
      if (gradient._moved) {
        _calmFrames.remove(gradient);
        gradient.markNeedsPaint();
        continue;
      }
      final calm = _calmFrames[gradient]! + 1;
      if (calm >= _settleFrames) {
        _calmFrames.remove(gradient);
      } else {
        _calmFrames[gradient] = calm;
      }
    }
    if (_calmFrames.isNotEmpty) _schedule();
  }
}

@visibleForTesting
int get debugWatchedMessageGradients =>
    _GradientPlacementWatch.instance._calmFrames.length;
