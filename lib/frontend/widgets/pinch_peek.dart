import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

class TwoFingerScaleRecognizer extends ScaleGestureRecognizer {
  TwoFingerScaleRecognizer({super.debugOwner});

  @override
  void resolve(GestureDisposition disposition) {
    if (disposition == GestureDisposition.accepted && pointerCount < 2) return;
    super.resolve(disposition);
  }
}

class PinchPeekController extends ChangeNotifier {
  PinchPeekController({this.maxScale = 4});

  final double maxScale;

  double _scale = 1;
  Offset _origin = Offset.zero;
  Offset _pan = Offset.zero;

  double get scale => _scale;

  Offset get pan => _pan;

  bool get zoomed => _scale > 1.001 || _pan != Offset.zero;

  Matrix4 get transform => Matrix4.identity()
    ..translateByDouble(_pan.dx + _origin.dx, _pan.dy + _origin.dy, 0, 1)
    ..scaleByDouble(_scale, _scale, 1, 1)
    ..translateByDouble(-_origin.dx, -_origin.dy, 0, 1);

  void begin(Offset origin) {
    _origin = origin;
    _scale = 1;
    _pan = Offset.zero;
    notifyListeners();
  }

  void update({required double scale, required Offset focal}) {
    _scale = scale.clamp(1.0, maxScale);
    _pan = focal - _origin;
    notifyListeners();
  }

  void settle(double t, {required double fromScale, required Offset fromPan}) {
    _scale = fromScale + (1 - fromScale) * t;
    _pan = Offset.lerp(fromPan, Offset.zero, t)!;
    notifyListeners();
  }
}

class PinchPeekDetector extends StatefulWidget {
  const PinchPeekDetector({
    super.key,
    required this.controller,
    required this.child,
    this.enabled = true,
  });

  final PinchPeekController controller;
  final Widget child;
  final bool enabled;

  @override
  State<PinchPeekDetector> createState() => _PinchPeekDetectorState();
}

class _PinchPeekDetectorState extends State<PinchPeekDetector>
    with SingleTickerProviderStateMixin {
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addListener(_onSettle);

  bool _active = false;
  double _fromScale = 1;
  Offset _fromPan = Offset.zero;

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  void _onStart(ScaleStartDetails details) {
    if (details.pointerCount < 2) return;
    _settle.stop();
    _active = true;
    widget.controller.begin(details.localFocalPoint);
  }

  void _onUpdate(ScaleUpdateDetails details) {
    if (!_active) return;
    if (details.pointerCount < 2) {
      _release();
      return;
    }
    widget.controller.update(
      scale: details.scale,
      focal: details.localFocalPoint,
    );
  }

  void _release() {
    if (!_active) return;
    _active = false;
    _fromScale = widget.controller.scale;
    _fromPan = widget.controller.pan;
    _settle.forward(from: 0);
  }

  void _onSettle() {
    widget.controller.settle(
      Curves.easeOutCubic.transform(_settle.value),
      fromScale: _fromScale,
      fromPan: _fromPan,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return RawGestureDetector(
      gestures: {
        TwoFingerScaleRecognizer:
            GestureRecognizerFactoryWithHandlers<TwoFingerScaleRecognizer>(
              () => TwoFingerScaleRecognizer(debugOwner: this),
              (recognizer) => recognizer
                ..onStart = _onStart
                ..onUpdate = _onUpdate
                ..onEnd = (_) => _release(),
            ),
      },
      child: widget.child,
    );
  }
}

class PinchPeekTransform extends StatelessWidget {
  const PinchPeekTransform({
    super.key,
    required this.controller,
    required this.child,
  });

  final PinchPeekController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) =>
          Transform(transform: controller.transform, child: child),
    );
  }
}
