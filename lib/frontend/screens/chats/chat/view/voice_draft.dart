import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../../backend/modules/messages.dart' show SendFlags;
import '../../../../../core/media/seekable_playback.dart';
import '../../../../../core/utils/haptics.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../../widgets/lottie_morph_toggle.dart';
import '../voice_record_controller.dart';

abstract interface class DraftRecorder {
  ValueListenable<bool> get isRecording;
  ValueListenable<bool> get locked;
  ValueListenable<bool> get paused;
  ValueListenable<int> get elapsedMs;
  ValueListenable<SeekablePlayback?> get preview;
  ValueListenable<VoiceTrim> get trim;
  VoiceDraftStage get stage;
  List<double> get amps;
  bool get canPause;
  bool get supportsTrim;
  bool get canTrim;
  double get trimStartSeconds;
  double get trimEndSeconds;
  double clampToTrim(double seconds);
  void setTrim(VoiceTrim trim);
  Future<void> pause();
  Future<void> resume();
  Future<void> togglePreview();
  Future<void> stop({
    required bool cancel,
    int? reportedMs,
    SendFlags flags,
    bool notify,
    int? scheduledTime,
  });
}

class VoiceDraftStage {
  Rect? _takeoff;

  void takeOffFrom(Rect globalRect) => _takeoff = globalRect;

  Rect? land() {
    final rect = _takeoff;
    _takeoff = null;
    return rect;
  }
}

const double _pauseButtonSize = 44;
const Duration _flightDuration = Duration(milliseconds: 460);

Color _pillColor(ColorScheme cs) =>
    Color.alphaBlend(Colors.black.withValues(alpha: 0.18), cs.primary);

Color _pauseButtonColor(ColorScheme cs) => Color.alphaBlend(
  cs.surfaceContainerHighest.withValues(alpha: 0.96),
  cs.surface,
);

String _clock(double seconds) {
  final total = seconds.isFinite ? seconds.floor().clamp(0, 359999) : 0;
  final minutes = total ~/ 60;
  final rest = (total % 60).toString().padLeft(2, '0');
  return '$minutes:$rest';
}

class VoicePauseAnchor extends StatefulWidget {
  const VoicePauseAnchor({
    super.key,
    required this.recorders,
    required this.child,
  });

  final List<DraftRecorder> recorders;
  final Widget child;

  @override
  State<VoicePauseAnchor> createState() => _VoicePauseAnchorState();
}

class _VoicePauseAnchorState extends State<VoicePauseAnchor> {
  final OverlayPortalController _portal = OverlayPortalController();
  final GlobalKey _buttonKey = GlobalKey();
  final LayerLink _link = LayerLink();

  DraftRecorder? get _active =>
      widget.recorders.where((r) => r.isRecording.value).firstOrNull;

  @override
  void initState() {
    super.initState();
    _portal.show();
  }

  void _onTap() {
    final rec = _active;
    if (rec == null) return;
    if (rec.paused.value) {
      rec.resume();
      return;
    }
    final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      rec.stage.takeOffFrom(box.localToGlobal(Offset.zero) & box.size);
    }
    rec.pause();
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: _buildButton,
        child: widget.child,
      ),
    );
  }

  Widget _buildButton(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return Align(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: Alignment.topCenter,
        followerAnchor: Alignment.bottomCenter,
        offset: const Offset(0, -12),
        child: AnimatedBuilder(
          animation: Listenable.merge([
            for (final rec in widget.recorders) ...[
              rec.isRecording,
              rec.locked,
              rec.paused,
            ],
          ]),
          builder: (context, _) {
            final rec = _active;
            final shown = rec != null && rec.canPause && rec.locked.value;
            final paused = rec?.paused.value ?? false;
            return IgnorePointer(
              ignoring: !shown,
              child: AnimatedScale(
                scale: shown ? 1 : 0.6,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutBack,
                child: AnimatedOpacity(
                  opacity: shown ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Semantics(
                    button: true,
                    label: paused
                        ? l10n.voiceDraftResumeRecording
                        : l10n.voiceDraftPauseRecording,
                    child: GestureDetector(
                      key: _buttonKey,
                      behavior: HitTestBehavior.opaque,
                      onTap: _onTap,
                      child: Container(
                        width: _pauseButtonSize,
                        height: _pauseButtonSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _pauseButtonColor(cs),
                          border: Border.all(
                            color: cs.outlineVariant.withValues(alpha: 0.4),
                            width: 0.6,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.16),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: LottieMorphToggle(
                          value: paused,
                          offIcon: Symbols.pause,
                          onIcon: Symbols.mic,
                          toOnAsset: 'assets/lottie/ic_pause_to_mic.json',
                          toOffAsset: 'assets/lottie/ic_mic_to_pause.json',
                          fill: 0,
                          size: 24,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class VoiceDraftStrip extends StatefulWidget {
  const VoiceDraftStrip({
    super.key,
    required this.recorder,
    required this.height,
  });

  final DraftRecorder recorder;
  final double height;

  @override
  State<VoiceDraftStrip> createState() => _VoiceDraftStripState();
}

const double _trackEdge = 14;
const double _handleHitWidth = 30;
const double _minSelectionWidth = 100;
const double _translucentPill = 0.22;

class _TrackGeometry {
  const _TrackGeometry(this.width);

  final double width;

  double get usable => math.max(1, width - 2 * _trackEdge);

  double barX(double fraction) => _trackEdge + fraction * usable;

  double left(VoiceTrim trim) => trim.start * usable;

  double right(VoiceTrim trim) => trim.end * usable + 2 * _trackEdge;
}

class _Mote {
  _Mote({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.life,
    required this.size,
  });

  double x;
  double y;
  double vx;
  double vy;
  double age = 0;
  final double life;
  final double size;
}

class _TrimDust extends ChangeNotifier {
  static const int _limit = 1600;

  final List<_Mote> motes = [];
  final math.Random _random = math.Random();

  bool get isEmpty => motes.isEmpty;

  void spawn(double fromX, double toX, double height, double direction) {
    final left = math.min(fromX, toX);
    final width = (toX - fromX).abs();
    if (width <= 0) return;
    final count = (width * height / 14).clamp(2, 180).round();
    for (var i = 0; i < count; i++) {
      motes.add(
        _Mote(
          x: left + _random.nextDouble() * width,
          y: height * (0.12 + _random.nextDouble() * 0.76),
          vx: direction * (24 + _random.nextDouble() * 96),
          vy: (_random.nextDouble() - 0.5) * 46 - 8,
          life: 0.5 + _random.nextDouble() * 0.7,
          size: 0.7 + _random.nextDouble() * 1.3,
        ),
      );
    }
    if (motes.length > _limit) motes.removeRange(0, motes.length - _limit);
    notifyListeners();
  }

  void advance(double dt) {
    for (final mote in motes) {
      mote
        ..age += dt
        ..x += mote.vx * dt
        ..y += mote.vy * dt
        ..vx *= 1 - math.min(1, dt * 1.6)
        ..vy -= 14 * dt;
    }
    motes.removeWhere((mote) => mote.age >= mote.life);
    notifyListeners();
  }
}

class _DustPainter extends CustomPainter {
  _DustPainter(this.dust, this.color) : super(repaint: dust);

  static const int _fades = 6;
  static const List<double> _radii = [0.8, 1.5];

  final _TrimDust dust;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final motes = dust.motes;
    if (motes.isEmpty) return;
    final buckets = _fades * _radii.length;
    final counts = List<int>.filled(buckets, 0);
    final slots = List<int>.filled(motes.length, 0);
    for (var i = 0; i < motes.length; i++) {
      final mote = motes[i];
      final fade = (1 - mote.age / mote.life).clamp(0.0, 0.999);
      final level = (fade * _fades).floor();
      final radius = mote.size * (0.6 + 0.4 * fade) < 1.1 ? 0 : 1;
      final slot = radius * _fades + level;
      slots[i] = slot;
      counts[slot]++;
    }
    final points = [for (final count in counts) Float32List(count * 2)];
    final filled = List<int>.filled(buckets, 0);
    for (var i = 0; i < motes.length; i++) {
      final slot = slots[i];
      final at = filled[slot]++ * 2;
      points[slot]
        ..[at] = motes[i].x
        ..[at + 1] = motes[i].y;
    }
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var slot = 0; slot < buckets; slot++) {
      if (counts[slot] == 0) continue;
      final fade = (slot % _fades + 0.5) / _fades;
      paint
        ..color = color.withValues(alpha: fade * fade)
        ..strokeWidth = _radii[slot ~/ _fades] * 2;
      canvas.drawRawPoints(ui.PointMode.points, points[slot], paint);
    }
  }

  @override
  bool shouldRepaint(_DustPainter old) =>
      old.color != color || !identical(old.dust, dust);
}

class _VoiceDraftStripState extends State<VoiceDraftStrip>
    with TickerProviderStateMixin {
  late final AnimationController _flight = AnimationController(
    vsync: this,
    duration: _flightDuration,
  );
  late final Ticker _dustTicker = createTicker(_onDustTick);
  final _TrimDust _dust = _TrimDust();
  final OverlayPortalController _portal = OverlayPortalController();
  final GlobalKey _pillKey = GlobalKey();
  Duration _dustLast = Duration.zero;
  Rect? _takeoff;
  Rect? _from;
  Rect? _to;
  bool _hovered = false;
  int _touches = 0;
  double? _dragOrigin;
  VoiceTrim? _dragTrim;

  DraftRecorder get _rec => widget.recorder;

  bool get _inFlight => _takeoff != null || _from != null;

  @override
  void initState() {
    super.initState();
    _takeoff = _rec.stage.land();
    if (_takeoff != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _launch());
    }
  }

  @override
  void dispose() {
    _flight.dispose();
    _dustTicker.dispose();
    _dust.dispose();
    super.dispose();
  }

  void _onDustTick(Duration elapsed) {
    final dt = (elapsed - _dustLast).inMicroseconds / 1e6;
    _dustLast = elapsed;
    _dust.advance(dt.clamp(0.0, 0.05));
    if (_dust.isEmpty) _dustTicker.stop();
  }

  void _scatter(double fromX, double toX, double direction) {
    _dust.spawn(fromX, toX, widget.height, direction);
    if (_dustTicker.isActive) return;
    _dustLast = Duration.zero;
    _dustTicker.start();
  }

  void _launch() {
    final takeoff = _takeoff;
    if (!mounted || takeoff == null) return;
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    final pill = _pillKey.currentContext?.findRenderObject();
    if (overlay is! RenderBox ||
        pill is! RenderBox ||
        !overlay.hasSize ||
        !pill.hasSize) {
      setState(() => _takeoff = null);
      return;
    }
    setState(() {
      _takeoff = null;
      _from = overlay.globalToLocal(takeoff.topLeft) & takeoff.size;
      _to = MatrixUtils.transformRect(
        pill.getTransformTo(overlay),
        Offset.zero & pill.size,
      );
    });
    _portal.show();
    _flight.forward(from: 0).whenCompleteOrCancel(() {
      if (!mounted) return;
      _portal.hide();
      setState(() {
        _from = null;
        _to = null;
      });
    });
  }

  double _minSpan(_TrackGeometry geometry) {
    final totalMs = _rec.elapsedMs.value;
    final byLength = totalMs > 0 ? VoiceRecordController.minMs / totalMs : 1.0;
    final byWidth = (_minSelectionWidth - 2 * _trackEdge) / geometry.usable;
    return math.max(byLength, byWidth);
  }

  bool _canTrim(_TrackGeometry geometry) =>
      _rec.supportsTrim && _rec.canTrim && _minSpan(geometry) < 1;

  void _startTrim(DragStartDetails details) {
    _dragOrigin = details.globalPosition.dx;
    _dragTrim = _rec.trim.value;
    Haptics.selection();
  }

  void _moveTrim(
    DragUpdateDetails details,
    _TrackGeometry geometry, {
    required bool leading,
  }) {
    final origin = _dragOrigin;
    final base = _dragTrim;
    if (origin == null || base == null) return;
    final delta = (details.globalPosition.dx - origin) / geometry.usable;
    final span = _minSpan(geometry);
    final current = _rec.trim.value;
    final next = leading
        ? VoiceTrim(
            (base.start + delta).clamp(0.0, current.end - span),
            current.end,
          )
        : VoiceTrim(
            current.start,
            (base.end + delta).clamp(current.start + span, 1.0),
          );
    if (leading && next.start > current.start) {
      _scatter(geometry.barX(current.start), geometry.barX(next.start), -1);
    }
    if (!leading && next.end < current.end) {
      _scatter(geometry.barX(next.end), geometry.barX(current.end), 1);
    }
    _rec.setTrim(next);
  }

  void _endTrim() {
    _dragOrigin = null;
    _dragTrim = null;
  }

  void _touch(int delta) {
    final next = math.max(0, _touches + delta);
    if (next == _touches) return;
    setState(() => _touches = next);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final h = widget.height;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) => _ghost(cs),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: l10n.voiceDraftDelete,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _rec.stop(cancel: true),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Symbols.delete, size: 24, color: cs.onSurface),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: h,
              child: MouseRegion(
                onEnter: (_) => setState(() => _hovered = true),
                onExit: (_) => setState(() => _hovered = false),
                child: Listener(
                  onPointerDown: (_) => _touch(1),
                  onPointerUp: (_) => _touch(-1),
                  onPointerCancel: (_) => _touch(-1),
                  child: LayoutBuilder(
                    builder: (context, constraints) => RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: Listenable.merge([
                          _rec.preview,
                          _rec.trim,
                          _rec.paused,
                        ]),
                        builder: (context, _) => _track(
                          cs,
                          l10n,
                          _TrackGeometry(constraints.maxWidth),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _track(
    ColorScheme cs,
    AppLocalizations l10n,
    _TrackGeometry geometry,
  ) {
    final h = widget.height;
    final trim = _rec.trim.value;
    final preview = _rec.preview.value;
    final left = geometry.left(trim);
    final right = geometry.right(trim);
    final trimmable = _canTrim(geometry);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(painter: _DustPainter(_dust, cs.primary)),
            ),
          ),
        ),
        Positioned(
          left: left,
          width: right - left,
          top: 0,
          bottom: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: cs.primary,
              borderRadius: BorderRadius.circular(h / 2),
            ),
          ),
        ),
        Positioned(
          left: _trackEdge,
          right: _trackEdge,
          top: h * 0.2,
          bottom: h * 0.2,
          child: RepaintBoundary(
            child: _DraftWave(
              recorder: _rec,
              preview: preview,
              trim: trim,
              color: cs.onPrimary,
            ),
          ),
        ),
        if (_rec.supportsTrim)
          for (final leading in const [true, false])
            Positioned(
              left:
                  (leading ? left + _trackEdge / 2 : right - _trackEdge / 2) -
                  _handleHitWidth / 2,
              width: _handleHitWidth,
              top: 0,
              bottom: 0,
              child: Semantics(
                label: leading
                    ? l10n.voiceDraftTrimStart
                    : l10n.voiceDraftTrimEnd,
                child: GestureDetector(
                  key: ValueKey(leading ? 'trim-start' : 'trim-end'),
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: trimmable ? _startTrim : null,
                  onHorizontalDragUpdate: trimmable
                      ? (d) => _moveTrim(d, geometry, leading: leading)
                      : null,
                  onHorizontalDragEnd: trimmable ? (_) => _endTrim() : null,
                  onHorizontalDragCancel: trimmable ? _endTrim : null,
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: trimmable ? 0.9 : 0.35,
                      duration: const Duration(milliseconds: 160),
                      child: Container(
                        width: 3,
                        height: h * 0.36,
                        decoration: BoxDecoration(
                          color: cs.onPrimary,
                          borderRadius: BorderRadius.circular(1.5),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        Positioned(
          left: left + _trackEdge,
          width: math.max(0, right - left - 2 * _trackEdge),
          top: 0,
          bottom: 0,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Opacity(
                opacity: _inFlight ? 0 : 1,
                child: _DraftPill(
                  key: _pillKey,
                  recorder: _rec,
                  preview: preview,
                  height: h - 10,
                  translucent: _hovered || _touches > 0,
                  cs: cs,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _ghost(ColorScheme cs) {
    final from = _from;
    final to = _to;
    if (from == null || to == null) return const SizedBox.shrink();
    final start = _pauseButtonColor(cs);
    final end = _pillColor(cs);
    return AnimatedBuilder(
      animation: _flight,
      builder: (context, _) {
        final t = Curves.easeInOutCubic.transform(_flight.value);
        final rect = Rect.lerp(from, to, t)!;
        final arc = math.sin(t * math.pi) * -18;
        final contentIn = ((t - 0.45) / 0.55).clamp(0.0, 1.0);
        return Positioned.fromRect(
          rect: rect.shift(Offset(0, arc)),
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Color.lerp(start, end, t),
                borderRadius: BorderRadius.circular(rect.shortestSide / 2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.16 * (1 - t)),
                    blurRadius: 8,
                  ),
                ],
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Opacity(
                    opacity: (1 - t * 2.2).clamp(0.0, 1.0),
                    child: Icon(
                      Symbols.pause,
                      size: ui.lerpDouble(24, 20, t),
                      color: Color.lerp(cs.onSurface, cs.onPrimary, t),
                    ),
                  ),
                  Opacity(
                    opacity: contentIn,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _PillLabel(
                        playing: false,
                        text: _clock(_rec.elapsedMs.value / 1000),
                        color: cs.onPrimary,
                        enabled: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DraftPill extends StatelessWidget {
  const _DraftPill({
    super.key,
    required this.recorder,
    required this.preview,
    required this.height,
    required this.translucent,
    required this.cs,
  });

  final DraftRecorder recorder;
  final SeekablePlayback? preview;
  final double height;
  final bool translucent;
  final ColorScheme cs;

  double _shownSeconds() {
    final audio = preview;
    final trim = recorder.trim.value;
    if (audio == null) return recorder.elapsedMs.value / 1000 * trim.span;
    final from = recorder.trimStartSeconds;
    final to = recorder.trimEndSeconds;
    final at = audio.position.value;
    final inside = at > from + 0.05 && at < to - 0.05;
    return audio.playing.value || inside ? at - from : to - from;
  }

  @override
  Widget build(BuildContext context) {
    final audio = preview;
    final l10n = AppLocalizations.of(context)!;
    return AnimatedBuilder(
      animation: Listenable.merge([
        recorder.elapsedMs,
        recorder.trim,
        ?audio?.playing,
        ?audio?.position,
        ?audio?.duration,
      ]),
      builder: (context, _) {
        final playing = audio?.playing.value ?? false;
        return Semantics(
          button: true,
          label: playing ? l10n.voiceDraftStopListening : l10n.voiceDraftListen,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: audio == null ? null : recorder.togglePreview,
            child: AnimatedOpacity(
              key: const ValueKey('voice-draft-pill'),
              opacity: translucent || playing ? _translucentPill : 1,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              child: Container(
                height: height,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: _pillColor(cs),
                  borderRadius: BorderRadius.circular(height / 2),
                ),
                child: _PillLabel(
                  playing: playing,
                  text: _clock(_shownSeconds()),
                  color: cs.onPrimary,
                  enabled: audio != null,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PillLabel extends StatelessWidget {
  const _PillLabel({
    required this.playing,
    required this.text,
    required this.color,
    required this.enabled,
  });

  final bool playing;
  final String text;
  final Color color;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedOpacity(
          opacity: enabled ? 1 : 0.5,
          duration: const Duration(milliseconds: 160),
          child: LottieMorphToggle(
            value: playing,
            offIcon: Symbols.play_arrow,
            onIcon: Symbols.pause,
            toOnAsset: 'assets/lottie/ic_play_to_pause.json',
            toOffAsset: 'assets/lottie/ic_pause_to_play.json',
            size: 20,
            color: color,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            color: color,
            fontSize: 15,
            fontWeight: FontWeight.w600,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _DraftWave extends StatefulWidget {
  const _DraftWave({
    required this.recorder,
    required this.preview,
    required this.trim,
    required this.color,
  });

  final DraftRecorder recorder;
  final SeekablePlayback? preview;
  final VoiceTrim trim;
  final Color color;

  @override
  State<_DraftWave> createState() => _DraftWaveState();
}

class _DraftWaveState extends State<_DraftWave> {
  late List<double> _snapshot = List.of(widget.recorder.amps);
  double _width = 0;

  @override
  void didUpdateWidget(_DraftWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.recorder.amps.length != _snapshot.length) {
      _snapshot = List.of(widget.recorder.amps);
    }
  }

  double _secondsAt(SeekablePlayback audio, double dx) {
    final total = audio.duration.value;
    if (_width <= 0 || total <= 0) return 0;
    return widget.recorder.clampToTrim((dx / _width).clamp(0.0, 1.0) * total);
  }

  VoiceDraftWavePainter _painter(double progress) => VoiceDraftWavePainter(
    amps: _snapshot,
    progress: progress,
    from: widget.trim.start,
    to: widget.trim.end,
    played: widget.color,
    rest: widget.color.withValues(alpha: 0.5),
  );

  @override
  Widget build(BuildContext context) {
    final audio = widget.preview;
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth;
        if (audio == null) {
          return CustomPaint(size: Size.infinite, painter: _painter(0));
        }
        final wave = AnimatedBuilder(
          animation: Listenable.merge([audio.position, audio.duration]),
          builder: (context, _) {
            final total = audio.duration.value;
            final progress = total > 0
                ? (audio.position.value / total).clamp(0.0, 1.0)
                : 0.0;
            return CustomPaint(
              size: Size.infinite,
              painter: _painter(progress),
            );
          },
        );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => audio.seekTo(_secondsAt(audio, d.localPosition.dx)),
          onHorizontalDragStart: (d) {
            audio.scrubStart();
            audio.scrubTo(_secondsAt(audio, d.localPosition.dx));
          },
          onHorizontalDragUpdate: (d) =>
              audio.scrubTo(_secondsAt(audio, d.localPosition.dx)),
          onHorizontalDragEnd: (_) => audio.scrubEnd(),
          onHorizontalDragCancel: audio.scrubEnd,
          child: wave,
        );
      },
    );
  }
}

class VoiceDraftWavePainter extends CustomPainter {
  const VoiceDraftWavePainter({
    required this.amps,
    required this.progress,
    required this.played,
    required this.rest,
    this.from = 0,
    this.to = 1,
  });

  static const double slot = 5;
  static const double barWidth = 3;

  final List<double> amps;
  final double progress;
  final double from;
  final double to;
  final Color played;
  final Color rest;

  static List<double> bucket(List<double> amps, int count) {
    if (count <= 0 || amps.isEmpty) return const [];
    final out = List<double>.filled(count, 0);
    if (amps.length <= count) {
      for (var i = 0; i < count; i++) {
        out[i] = amps[i * amps.length ~/ count];
      }
      return out;
    }
    for (var i = 0; i < count; i++) {
      final start = (i * amps.length / count).floor();
      final end = ((i + 1) * amps.length / count).ceil().clamp(
        start + 1,
        amps.length,
      );
      var peak = 0.0;
      for (var j = start; j < end; j++) {
        if (amps[j] > peak) peak = amps[j];
      }
      out[i] = peak;
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bars = bucket(amps, (size.width / slot).floor());
    if (bars.isEmpty) return;
    final step = size.width / bars.length;
    final center = size.height / 2;
    final paint = Paint();
    for (var i = 0; i < bars.length; i++) {
      final at = (i + 0.5) / bars.length;
      if (at < from || at > to) continue;
      final h = (bars[i] * size.height).clamp(3.0, size.height);
      final x = i * step + (step - barWidth) / 2;
      paint.color = at <= progress ? played : rest;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, center - h / 2, barWidth, h),
          const Radius.circular(barWidth / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(VoiceDraftWavePainter old) =>
      old.progress != progress ||
      old.from != from ||
      old.to != to ||
      old.played != played ||
      old.rest != rest ||
      !identical(old.amps, amps);
}
