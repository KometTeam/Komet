import 'dart:async';
import 'story_reply_quote.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:komet/frontend/widgets/thumbnail_provider.dart';
import 'package:komet/main.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../../backend/modules/messages.dart';
import '../screens/webapp/web_app_bridge.dart';
import '../screens/webapp/web_app_screen.dart';
import '../../core/config/app_bubble_behavior.dart';
import '../../core/config/app_bubble_shape.dart';
import '../../core/crypto/message_decryption_cache.dart';
import 'decrypted_text.dart';
import '../../core/utils/bubble_radius.dart';
import '../../core/utils/emoji_keyword_index.dart';
import '../../core/utils/text_format.dart';
import '../../core/utils/webview_support.dart';
import '../../core/config/app_link_preview.dart';
import '../../core/config/app_message_gradient.dart';
import '../../l10n/app_localizations.dart';
import 'custom_notification.dart';
import 'hint_bubble.dart';
import 'link_confirm_sheet.dart';
import 'formatted_message_text.dart';
import 'reply_preview.dart';
import 'sender_badge.dart';
import 'text_entity_actions.dart';
import 'photo_viewer.dart';
import 'selectable_message_text.dart';
import 'avatar_palette.dart';
import '../../models/attachment.dart';
import '../../models/animoji.dart';
import '../../models/reaction_info.dart';
import '../../models/upload_bytes.dart';
import 'attachment/bubbles/voice_bubble.dart';
import 'attachment/bubbles/bubble_context.dart';
import 'attachment/bubbles/poll_bubble.dart';
import 'attachment/bubbles/share_bubble.dart';
import 'attachment/bubbles/call_bubble.dart';
import 'attachment/bubbles/control_bubble.dart';
import 'attachment/bubbles/location_bubble.dart';
import 'attachment/bubbles/contact_bubble.dart';
import 'attachment/bubbles/sticker_bubble.dart';
import 'attachment/bubbles/photo_bubble.dart';
import 'attachment/bubbles/video_bubble.dart';
import 'attachment/bubbles/file_bubble.dart';
import 'attachment/bubbles/forwarded_bubble.dart';
import 'lottie_image.dart';
import 'message_animoji.dart';
import 'bubble_geometry.dart';
import 'message_gradient.dart';
import 'text_with_meta.dart';
import 'official_name.dart';
import 'sending_clock_icon.dart';

final Expando<MessageType> _contentTypeCache = Expando<MessageType>();
final Expando<List<MessageAttachment>> _contentAttachmentsCache =
    Expando<List<MessageAttachment>>();
final Expando<List<String>> _jumboAnimojiUrlsCache = Expando<List<String>>();

class ReactionAnimationEvent {
  final String messageId;
  final String emoji;
  final int token;
  final bool emphasized;

  const ReactionAnimationEvent({
    required this.messageId,
    required this.emoji,
    required this.token,
    this.emphasized = false,
  });
}

typedef ReactionAnimojiResolver = Animoji? Function(String emoji);

class _CapIntrinsicWidth extends SingleChildRenderObjectWidget {
  final double cap;

  const _CapIntrinsicWidth({required this.cap, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCapIntrinsicWidth(cap);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCapIntrinsicWidth renderObject,
  ) {
    renderObject.cap = cap;
  }
}

class _RenderCapIntrinsicWidth extends RenderProxyBox {
  _RenderCapIntrinsicWidth(this._cap);

  double _cap;
  set cap(double value) {
    if (value == _cap) return;
    _cap = value;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      math.min(super.computeMinIntrinsicWidth(height), _cap);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      math.min(super.computeMaxIntrinsicWidth(height), _cap);
}

class _IntrinsicColumn extends MultiChildRenderObjectWidget {
  const _IntrinsicColumn({
    required this.stretch,
    required this.measureLast,
    this.fillHeight = false,
    required super.children,
  });

  final bool stretch;
  final bool measureLast;
  final bool fillHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderIntrinsicColumn(
        stretch: stretch,
        measureLast: measureLast,
        fillHeight: fillHeight,
        textDirection: Directionality.of(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderIntrinsicColumn renderObject,
  ) {
    renderObject
      ..stretch = stretch
      ..measureLast = measureLast
      ..fillHeight = fillHeight
      ..textDirection = Directionality.of(context);
  }
}

class _IntrinsicColumnParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderIntrinsicColumn extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _IntrinsicColumnParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _IntrinsicColumnParentData> {
  _RenderIntrinsicColumn({
    required bool stretch,
    required bool measureLast,
    required bool fillHeight,
    required TextDirection textDirection,
  }) : _stretch = stretch,
       _measureLast = measureLast,
       _fillHeight = fillHeight,
       _textDirection = textDirection;

  bool _stretch;
  set stretch(bool value) {
    if (value == _stretch) return;
    _stretch = value;
    markNeedsLayout();
  }

  bool _measureLast;
  set measureLast(bool value) {
    if (value == _measureLast) return;
    _measureLast = value;
    markNeedsLayout();
  }

  bool _fillHeight;
  set fillHeight(bool value) {
    if (value == _fillHeight) return;
    _fillHeight = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  double? _layoutIntrinsicWidth;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _IntrinsicColumnParentData) {
      child.parentData = _IntrinsicColumnParentData();
    }
  }

  static double _crossIntrinsicWidth(RenderBox child) =>
      child.getMaxIntrinsicWidth(child.getMaxIntrinsicHeight(double.infinity));

  @override
  double computeMaxIntrinsicWidth(double height) {
    var widest = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      widest = math.max(widest, _crossIntrinsicWidth(child));
    }
    return widest;
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      getMaxIntrinsicWidth(height);

  double _stackedHeight(
    double width,
    double Function(RenderBox child, double width) heightOf,
  ) {
    final extent = width.isFinite
        ? width
        : getMaxIntrinsicWidth(double.infinity);
    var total = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      total += heightOf(child, extent);
    }
    return total;
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _stackedHeight(width, (child, w) => child.getMinIntrinsicHeight(w));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _stackedHeight(width, (child, w) => child.getMaxIntrinsicHeight(w));

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  BoxConstraints _childConstraints(double width) => _stretch
      ? BoxConstraints.tightFor(width: width)
      : BoxConstraints(maxWidth: width);

  Size _sizeFor(double width, double stacked, BoxConstraints constraints) {
    final main = _fillHeight && constraints.maxHeight.isFinite
        ? constraints.maxHeight
        : stacked;
    return Size(width, constraints.constrainHeight(main));
  }

  @override
  @protected
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final width = constraints.hasTightWidth
        ? constraints.maxWidth
        : constraints.constrainWidth(
            getMaxIntrinsicWidth(constraints.maxHeight),
          );
    final childConstraints = _childConstraints(width);
    var stacked = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      stacked += child.getDryLayout(childConstraints).height;
    }
    return _sizeFor(width, stacked, constraints);
  }

  double? _intrinsicWidthAfterLooseLayout(RenderBox child) {
    RenderBox? inner = child;
    while (inner is RenderBubbleGeometryReporter) {
      inner = inner.child;
    }
    final loose = BoxConstraints(maxWidth: constraints.maxWidth);
    switch (inner) {
      case RenderTextWithMeta():
        child.layout(loose, parentUsesSize: true);
        return inner.layoutIntrinsicWidth;
      case _RenderIntrinsicColumn():
        child.layout(loose, parentUsesSize: true);
        return inner._layoutIntrinsicWidth;
      case RenderParagraph() when isPlainParagraph(inner):
        child.layout(loose, parentUsesSize: true);
        final width = child.size.width;
        return width < constraints.maxWidth ? width : double.infinity;
      default:
        return null;
    }
  }

  double _resolveWidth() {
    if (constraints.hasTightWidth) return constraints.maxWidth;
    final measured = _measureLast ? lastChild : firstChild;
    final fromLayout = measured == null
        ? null
        : _intrinsicWidthAfterLooseLayout(measured);
    if (fromLayout == null) {
      return constraints.constrainWidth(
        getMaxIntrinsicWidth(constraints.maxHeight),
      );
    }
    var widest = fromLayout;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (child == measured) continue;
      widest = math.max(widest, _crossIntrinsicWidth(child));
    }
    return constraints.constrainWidth(widest);
  }

  @override
  void performLayout() {
    final width = _resolveWidth();
    final childConstraints = _childConstraints(width);
    var stacked = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      child.layout(childConstraints, parentUsesSize: true);
      final dx = _stretch || _textDirection == TextDirection.ltr
          ? 0.0
          : width - child.size.width;
      (child.parentData! as _IntrinsicColumnParentData).offset = Offset(
        dx,
        stacked,
      );
      stacked += child.size.height;
    }
    size = _sizeFor(width, stacked, constraints);
    _layoutIntrinsicWidth = constraints.minWidth > 0
        ? null
        : size.width < constraints.maxWidth
        ? size.width
        : double.infinity;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }
}

class _HeaderAboveMatchWidth extends MultiChildRenderObjectWidget {
  _HeaderAboveMatchWidth({required Widget content, required Widget header})
    : super(children: [content, header]);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHeaderAboveMatchWidth();
}

class _HeaderAboveMatchWidthParentData
    extends ContainerBoxParentData<RenderBox> {}

class _RenderHeaderAboveMatchWidth extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeaderAboveMatchWidthParentData>,
        RenderBoxContainerDefaultsMixin<
          RenderBox,
          _HeaderAboveMatchWidthParentData
        > {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HeaderAboveMatchWidthParentData) {
      child.parentData = _HeaderAboveMatchWidthParentData();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      firstChild!.getMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      firstChild!.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      firstChild!.getMinIntrinsicHeight(width) +
      lastChild!.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      firstChild!.getMaxIntrinsicHeight(width) +
      lastChild!.getMaxIntrinsicHeight(width);

  @override
  void performLayout() {
    final RenderBox content = firstChild!;
    final RenderBox header = childAfter(content)!;

    content.layout(constraints.loosen(), parentUsesSize: true);
    final double width = constraints.constrainWidth(content.size.width);

    header.layout(
      BoxConstraints.tightFor(width: width).enforce(constraints.loosen()),
      parentUsesSize: true,
    );

    (header.parentData! as _HeaderAboveMatchWidthParentData).offset =
        Offset.zero;
    (content.parentData! as _HeaderAboveMatchWidthParentData).offset = Offset(
      0,
      header.size.height,
    );

    size = constraints.constrain(
      Size(width, header.size.height + content.size.height),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }
}

/// Stacks [bottom] directly beneath [top] and forces [bottom] to take exactly
/// [top]'s rendered width. Used to keep an inline keyboard and a comments footer
/// pinned to their post's natural width instead of stretching to the bubble max
/// — the latter would otherwise inflate a narrow post (single photo, link
/// preview) to the full bubble width.
class _StackMatchTopWidth extends MultiChildRenderObjectWidget {
  _StackMatchTopWidth({
    required Widget top,
    required Widget bottom,
    this.growForBottom = false,
  }) : super(children: [top, bottom]);

  final bool growForBottom;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStackMatchTopWidth(growForBottom);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderStackMatchTopWidth renderObject,
  ) {
    renderObject.growForBottom = growForBottom;
  }
}

class _StackMatchTopWidthParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderStackMatchTopWidth extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _StackMatchTopWidthParentData>,
        RenderBoxContainerDefaultsMixin<
          RenderBox,
          _StackMatchTopWidthParentData
        > {
  _RenderStackMatchTopWidth(this._growForBottom);

  bool _growForBottom;
  set growForBottom(bool value) {
    if (value == _growForBottom) return;
    _growForBottom = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _StackMatchTopWidthParentData) {
      child.parentData = _StackMatchTopWidthParentData();
    }
  }

  @override
  void performLayout() {
    final RenderBox top = firstChild!;
    final RenderBox bottom = childAfter(top)!;

    top.layout(constraints.loosen(), parentUsesSize: true);
    final Size topSize = top.size;
    (top.parentData! as _StackMatchTopWidthParentData).offset = Offset.zero;

    double width = topSize.width;
    if (_growForBottom) {
      width = math.max(width, bottom.getMaxIntrinsicWidth(double.infinity));
    }
    width = constraints.constrainWidth(width);

    bottom.layout(
      BoxConstraints.tightFor(width: width).enforce(constraints),
      parentUsesSize: true,
    );
    final Size bottomSize = bottom.size;
    (bottom.parentData! as _StackMatchTopWidthParentData).offset = Offset(
      0,
      topSize.height,
    );

    size = constraints.constrain(
      Size(math.max(width, topSize.width), topSize.height + bottomSize.height),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }
}

class _ReactionsFlow extends MultiChildRenderObjectWidget {
  _ReactionsFlow({required List<Widget> chips, Widget? meta})
    : hasMeta = meta != null,
      super(children: [...chips, ?meta]);

  final bool hasMeta;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReactionsFlow(hasMeta);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReactionsFlow renderObject,
  ) {
    renderObject.hasMeta = hasMeta;
  }
}

class _ReactionsFlowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderReactionsFlow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ReactionsFlowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ReactionsFlowParentData> {
  _RenderReactionsFlow(this._hasMeta);

  static const double _spacing = 4;
  static const double _runSpacing = 4;
  static const double _metaGap = 8;

  bool _hasMeta;
  set hasMeta(bool value) {
    if (value == _hasMeta) return;
    _hasMeta = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ReactionsFlowParentData) {
      child.parentData = _ReactionsFlowParentData();
    }
  }

  List<RenderBox> get _children {
    final result = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      result.add(child);
      child = childAfter(child);
    }
    return result;
  }

  List<RenderBox> get _chips {
    final all = _children;
    return _hasMeta && all.isNotEmpty ? all.sublist(0, all.length - 1) : all;
  }

  RenderBox? get _meta => _hasMeta ? lastChild : null;

  @override
  double computeMaxIntrinsicWidth(double height) {
    final chips = _chips;
    var total = 0.0;
    for (final chip in chips) {
      total += chip.getMaxIntrinsicWidth(double.infinity);
    }
    if (chips.length > 1) total += _spacing * (chips.length - 1);
    final meta = _meta;
    if (meta != null) {
      total +=
          (chips.isEmpty ? 0 : _metaGap) +
          meta.getMaxIntrinsicWidth(double.infinity);
    }
    return total;
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    var widest = 0.0;
    for (final child in _children) {
      widest = math.max(widest, child.getMinIntrinsicWidth(double.infinity));
    }
    return widest;
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _flow(BoxConstraints(maxWidth: width), dry: true).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _flow(constraints, dry: true);

  @override
  void performLayout() {
    size = _flow(constraints, dry: false);
  }

  Size _flow(BoxConstraints constraints, {required bool dry}) {
    final childConstraints = BoxConstraints(maxWidth: constraints.maxWidth);
    Size measure(RenderBox child) {
      if (dry) return child.getDryLayout(childConstraints);
      child.layout(childConstraints, parentUsesSize: true);
      return child.size;
    }

    final limit = constraints.maxWidth;
    final placements = <RenderBox, Offset>{};
    var x = 0.0;
    var y = 0.0;
    var lineHeight = 0.0;
    var widest = 0.0;
    var hasLine = false;
    for (final chip in _chips) {
      final chipSize = measure(chip);
      if (hasLine && x + chipSize.width > limit) {
        y += lineHeight + _runSpacing;
        x = 0;
        lineHeight = 0;
      }
      placements[chip] = Offset(x, y);
      x += chipSize.width;
      widest = math.max(widest, x);
      x += _spacing;
      lineHeight = math.max(lineHeight, chipSize.height);
      hasLine = true;
    }

    final lineEnd = hasLine ? x - _spacing : 0.0;
    var height = hasLine ? y + lineHeight : 0.0;
    final meta = _meta;
    Size? metaSize;
    var metaTop = 0.0;
    var metaInline = true;
    if (meta != null) {
      metaSize = measure(meta);
      final gap = hasLine ? _metaGap : 0.0;
      metaInline = lineEnd + gap + metaSize.width <= limit;
      if (metaInline) {
        widest = math.max(widest, lineEnd + gap + metaSize.width);
        metaTop = hasLine ? y + lineHeight - metaSize.height : 0;
        height = math.max(height, metaTop + metaSize.height);
        if (metaTop < 0) {
          for (final chip in placements.keys) {
            placements[chip] = placements[chip]!.translate(0, -metaTop);
          }
          height -= metaTop;
          metaTop = 0;
        }
      } else {
        metaTop = height + _runSpacing;
        height = metaTop + metaSize.height;
        widest = math.max(widest, metaSize.width);
      }
    }

    final width = constraints.hasBoundedWidth ? constraints.maxWidth : widest;
    final result = constraints.constrain(Size(width, height));
    if (dry) return result;

    placements.forEach((chip, offset) {
      (chip.parentData! as _ReactionsFlowParentData).offset = offset;
    });
    if (meta != null && metaSize != null) {
      (meta.parentData! as _ReactionsFlowParentData).offset = Offset(
        result.width - metaSize.width,
        metaTop,
      );
    }
    return result;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }
}

class _ReactionAnimojiGlyph extends StatefulWidget {
  final String messageId;
  final String emoji;
  final Animoji animoji;
  final ValueListenable<ReactionAnimationEvent?>? animation;

  const _ReactionAnimojiGlyph({
    required this.messageId,
    required this.emoji,
    required this.animoji,
    this.animation,
  });

  @override
  State<_ReactionAnimojiGlyph> createState() => _ReactionAnimojiGlyphState();
}

class _ReactionAnimojiGlyphState extends State<_ReactionAnimojiGlyph> {
  static const double _size = 18;
  static const double _effectSize = _size * 2;

  int? _playingToken;
  bool _bodyPlaying = false;
  bool _effectPlaying = false;

  @override
  void initState() {
    super.initState();
    widget.animation?.addListener(_onAnimation);
  }

  @override
  void didUpdateWidget(_ReactionAnimojiGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.animation, widget.animation)) {
      oldWidget.animation?.removeListener(_onAnimation);
      widget.animation?.addListener(_onAnimation);
    }
    if (oldWidget.messageId != widget.messageId ||
        EmojiKeywordIndex.normalize(oldWidget.emoji) !=
            EmojiKeywordIndex.normalize(widget.emoji)) {
      _playingToken = null;
      _bodyPlaying = false;
      _effectPlaying = false;
    }
  }

  @override
  void dispose() {
    widget.animation?.removeListener(_onAnimation);
    super.dispose();
  }

  void _onAnimation() {
    final event = widget.animation?.value;
    if (event == null ||
        event.messageId != widget.messageId ||
        EmojiKeywordIndex.normalize(event.emoji) !=
            EmojiKeywordIndex.normalize(widget.emoji) ||
        event.token == _playingToken) {
      return;
    }
    final bodyUrl = widget.animoji.lottieUrl;
    final effectUrl = widget.animoji.lottiePlayUrl;
    setState(() {
      _playingToken = event.token;
      _bodyPlaying = bodyUrl != null && bodyUrl.isNotEmpty;
      _effectPlaying = effectUrl != null && effectUrl.isNotEmpty;
    });
  }

  void _onBodyCompleted() {
    if (!mounted) return;
    setState(() {
      _bodyPlaying = false;
      if (!_effectPlaying) _playingToken = null;
    });
  }

  void _onEffectCompleted() {
    if (!mounted) return;
    setState(() {
      _effectPlaying = false;
      if (!_bodyPlaying) _playingToken = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final staticUrl = widget.animoji.iconUrl;
    final bodyAnimationUrl = widget.animoji.lottieUrl;
    final effectAnimationUrl = widget.animoji.lottiePlayUrl;
    final Widget body;
    if (_bodyPlaying) {
      body = LottieImage(
        key: ValueKey(('body', _playingToken)),
        url: staticUrl,
        lottieUrl: bodyAnimationUrl,
        size: _size,
        memCacheWidth: 64,
        shimmer: false,
        eager: true,
        repeat: false,
        onCompleted: _onBodyCompleted,
      );
    } else if (staticUrl != null && staticUrl.isNotEmpty) {
      body = LottieImage(
        url: staticUrl,
        size: _size,
        memCacheWidth: 64,
        shimmer: false,
      );
    } else if (bodyAnimationUrl != null && bodyAnimationUrl.isNotEmpty) {
      body = LottieImage(
        lottieUrl: bodyAnimationUrl,
        size: _size,
        memCacheWidth: 64,
        shimmer: false,
        animate: false,
        repeat: false,
      );
    } else {
      body = Text(widget.emoji, style: const TextStyle(fontSize: 13));
    }

    return SizedBox(
      width: _size,
      height: _size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          body,
          if (_effectPlaying)
            Positioned(
              left: -(_effectSize - _size) / 2,
              top: -(_effectSize - _size) / 2,
              width: _effectSize,
              height: _effectSize,
              child: LottieImage(
                key: ValueKey(('effect', _playingToken)),
                lottieUrl: effectAnimationUrl,
                size: _effectSize,
                memCacheWidth: 128,
                shimmer: false,
                eager: true,
                repeat: false,
                onCompleted: _onEffectCompleted,
              ),
            ),
        ],
      ),
    );
  }
}

class _ReactionEmphasis extends StatefulWidget {
  final String messageId;
  final String emoji;
  final ValueListenable<ReactionAnimationEvent?>? animation;
  final Widget child;

  const _ReactionEmphasis({
    super.key,
    required this.messageId,
    required this.emoji,
    required this.animation,
    required this.child,
  });

  @override
  State<_ReactionEmphasis> createState() => _ReactionEmphasisState();
}

class _ReactionEmphasisState extends State<_ReactionEmphasis>
    with SingleTickerProviderStateMixin {
  static const double _peak = 1.65;
  static const Duration _grow = Duration(milliseconds: 150);
  static const Duration _hold = Duration(seconds: 1);
  static const Duration _settle = Duration(milliseconds: 300);
  static const Animation<double> _rest = AlwaysStoppedAnimation(1);

  static final Animatable<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(
        begin: 1,
        end: _peak,
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: _grow.inMilliseconds.toDouble(),
    ),
    TweenSequenceItem(
      tween: ConstantTween<double>(_peak),
      weight: _hold.inMilliseconds.toDouble(),
    ),
    TweenSequenceItem(
      tween: Tween<double>(
        begin: _peak,
        end: 1,
      ).chain(CurveTween(curve: Curves.easeInOutCubic)),
      weight: _settle.inMilliseconds.toDouble(),
    ),
  ]);

  AnimationController? _controller;
  Animation<double>? _scaleAnimation;
  int? _token;

  @override
  void initState() {
    super.initState();
    widget.animation?.addListener(_onAnimation);
  }

  @override
  void didUpdateWidget(_ReactionEmphasis oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.animation, widget.animation)) {
      oldWidget.animation?.removeListener(_onAnimation);
      widget.animation?.addListener(_onAnimation);
    }
  }

  @override
  void dispose() {
    widget.animation?.removeListener(_onAnimation);
    _controller?.dispose();
    super.dispose();
  }

  void _onAnimation() {
    final event = widget.animation?.value;
    if (event == null ||
        !event.emphasized ||
        event.token == _token ||
        event.messageId != widget.messageId ||
        EmojiKeywordIndex.normalize(event.emoji) !=
            EmojiKeywordIndex.normalize(widget.emoji)) {
      return;
    }
    _token = event.token;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
    final controller = _controller ??= AnimationController(
      vsync: this,
      duration: _grow + _hold + _settle,
    );
    if (_scaleAnimation == null) {
      setState(() => _scaleAnimation = controller.drive(_scale));
    }
    controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) =>
      ScaleTransition(scale: _scaleAnimation ?? _rest, child: widget.child);
}

class MessageBubble extends StatelessWidget {
  static const int forwardBurstWindowMs = 250;

  static final Color _reactionChipBg = Colors.black.withValues(alpha: 0.18);
  static const BorderRadius _reactionChipRadius = BorderRadius.all(
    Radius.circular(10),
  );

  static Color bubbleTextColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? Colors.white
      : Colors.black;

  final CachedMessage message;
  final bool isMe;
  final bool channelPost;
  final ValueListenable<int?>? views;
  final int myId;
  final CachedMessage? prevMessage;
  final CachedMessage? nextMessage;
  final bool separatedAbove;
  final bool separatedBelow;
  final String chatType;
  final int? chatId;
  final PhotoViewerActions? photoActions;
  final String? overrideStatus;
  final ValueListenable<int>? otherReadTime;
  final ValueListenable<Map<String, dynamic>?>? reactionsListenable;
  final ValueListenable<ReactionAnimationEvent?>? reactionAnimation;
  final ReactionAnimojiResolver? reactionAnimojiResolver;
  final ValueListenable<List<UploadBytes>>? uploadProgress;
  final VoidCallback? onCancelUpload;
  final void Function(int index)? onCancelUploadItem;
  final void Function(String messageId)? onReplyTap;
  final void Function(int senderId)? onAvatarTap;
  final ForwardedSourceTap? onForwardedSourceTap;
  final void Function(StickerAttachment sticker)? onStickerTap;
  final void Function(String emoji)? onReactionTap;
  final String? peerName;
  final String? peerAvatarUrl;
  final String? senderNameOverride;
  final String? senderAvatarOverride;
  final ValueListenable<
    ({
      String id,
      Offset pos,
      MessageTextSelectionGranularity granularity,
      bool showHandles,
      bool suppressed,
    })?
  >?
  textSelection;
  final ValueListenable<Offset?>? textSelectionDrag;
  final MessageTextSelectionController? textSelectionController;
  final bool Function(Offset globalPosition)? textSelectionExitTest;
  final void Function(String messageId)? onExitTextSelection;
  final String? commentsLabel;
  final VoidCallback? onCommentsTap;
  final CachedMessage? Function(String messageId)? resolveLocalMessage;
  final double? listWidth;
  final double? listHeight;
  final BubbleGeometry? geometry;

  const MessageBubble({
    super.key,
    required this.message,
    required this.isMe,
    this.channelPost = false,
    this.views,
    required this.myId,
    this.prevMessage,
    this.nextMessage,
    this.separatedAbove = false,
    this.separatedBelow = false,
    required this.chatType,
    this.chatId,
    this.photoActions,
    this.overrideStatus,
    this.otherReadTime,
    this.reactionsListenable,
    this.reactionAnimation,
    this.reactionAnimojiResolver,
    this.uploadProgress,
    this.onCancelUpload,
    this.onCancelUploadItem,
    this.onReplyTap,
    this.onAvatarTap,
    this.onForwardedSourceTap,
    this.onStickerTap,
    this.onReactionTap,
    this.peerName,
    this.peerAvatarUrl,
    this.senderNameOverride,
    this.senderAvatarOverride,
    this.textSelection,
    this.textSelectionDrag,
    this.textSelectionController,
    this.textSelectionExitTest,
    this.onExitTextSelection,
    this.commentsLabel,
    this.onCommentsTap,
    this.resolveLocalMessage,
    this.listWidth,
    this.listHeight,
    this.geometry,
  });

  bool _computeHasPhotoWithCaption() {
    if (!_rendersAlbum) return false;
    return _contentText?.isNotEmpty ?? false;
  }

  bool _computeHasMultiplePhotosNoCaption() {
    final hasCaption = _contentText?.isNotEmpty ?? false;
    return _albumMedia.length >= 2 && !hasCaption;
  }

  // #***! фото и видео идут одним альбомом, одиночное видео рисует VideoBubble
  List<MessageAttachment> get _albumMedia =>
      _contentAttachments.where(PhotoBubble.isAlbumMedia).toList();

  bool get _rendersAlbum {
    final album = _albumMedia;
    if (album.length >= 2) return true;
    return album.length == 1 && album.single is PhotoAttachment;
  }

  ForwardedMessageAttachment? get _forwarded => message.forwardedAttachment;

  List<MessageAttachment> get _renderableAttachments =>
      message.attachments
          ?.where(
            (a) => a is! InlineKeyboardAttachment && a is! StoryReplyAttachment,
          )
          .toList() ??
      const [];

  StoryReplyAttachment? get _storyReply {
    for (final a in message.attachments ?? const <MessageAttachment>[]) {
      if (a is StoryReplyAttachment) return a;
    }
    return null;
  }

  List<MessageAttachment> get _contentAttachments =>
      _contentAttachmentsCache[message] ??= _computeContentAttachments();

  List<MessageAttachment> _computeContentAttachments() {
    final forwarded = _forwarded;
    if (forwarded != null) {
      if (forwarded.originalContact != null) {
        return [forwarded.originalContact!];
      }
      return forwarded.originalAttachments
              ?.where((a) => a is! InlineKeyboardAttachment)
              .toList() ??
          const [];
    }
    return _renderableAttachments;
  }

  MessageAttachment? get _primaryAttachment {
    final attachments = _contentAttachments;
    return attachments.isEmpty ? null : attachments.first;
  }

  String? get _contentText {
    final forwarded = _forwarded;
    return forwarded == null ? message.text : forwarded.originalText;
  }

  bool get _outgoing => isMe && !channelPost;

  bool get _showsStatus {
    if (!isMe) return false;
    if (!channelPost) return true;
    final status = overrideStatus ?? message.status;
    return isSendingStatus(status) || status == 'error';
  }

  bool get _showsSenderName =>
      !_outgoing && (chatType == "CHAT" || channelPost) && !_groupedWithPrev;

  bool get _stretchesTextRow => message.replyInfo != null || _showsSenderName;

  bool get likelyForwarded =>
      !message.isControl &&
      (_sentInOneBurstWith(prevMessage) || _sentInOneBurstWith(nextMessage));

  bool _sentInOneBurstWith(CachedMessage? other) =>
      other != null &&
      !other.isControl &&
      other.senderId == message.senderId &&
      (other.time - message.time).abs() <= forwardBurstWindowMs;

  // #***! одна группа это один отправитель подряд без паузы в 5 минут и без
  // разделителя между ними; по ней же форма, отступы, имя и аватарка
  static const int _groupWindowMs = 300000;

  bool get _groupedWithPrev =>
      !separatedAbove && _sameGroup(prevMessage, message);

  bool get _groupedWithNext =>
      !separatedBelow && _sameGroup(message, nextMessage);

  bool _sameGroup(CachedMessage? a, CachedMessage? b) =>
      a != null &&
      b != null &&
      !a.isControl &&
      !b.isControl &&
      (channelPost || a.senderId == b.senderId) &&
      (b.time - a.time).abs() < _groupWindowMs;

  BubbleShape _computeShape() {
    if (message.isControl) return BubbleShape.singleMiddle;
    final groupedWithPrev = _groupedWithPrev;
    final groupedWithNext = _groupedWithNext;
    if (!groupedWithPrev && !groupedWithNext) return BubbleShape.singleMiddle;
    if (!groupedWithPrev && groupedWithNext) return BubbleShape.singleTop;
    if (groupedWithPrev && !groupedWithNext) return BubbleShape.singleBottom;
    return BubbleShape.groupedMiddle;
  }

  bool get _hasShareAttachment {
    return _primaryAttachment is ShareAttachment;
  }

  bool get _isVideoNote {
    final first = _primaryAttachment;
    return first is VideoAttachment && first.isNote;
  }

  bool get _isSticker => _primaryAttachment is StickerAttachment;

  bool get _mediaDictatesWidth {
    final attachments = _contentAttachments;
    if (attachments.isEmpty) return false;
    if (attachments.any(
      (a) =>
          a is ContactAttachment || a is PollAttachment || a is ShareAttachment,
    )) {
      return false;
    }
    if (attachments.any((a) => a is PhotoAttachment)) return true;
    final first = attachments.first;
    return first is VideoAttachment && !first.isNote;
  }

  static const int _jumboAnimojiLimit = 4;

  List<String>? get _jumboAnimojiUrls {
    if (message.attachments?.isNotEmpty ?? false) return null;
    final cached = _jumboAnimojiUrlsCache[message];
    if (cached != null) return cached;
    final computed = animojiOnlyLottieUrls(
      message.text,
      message.formatRanges,
      limit: _jumboAnimojiLimit,
    );
    if (computed != null) _jumboAnimojiUrlsCache[message] = computed;
    return computed;
  }

  MessageType get _contentType {
    if (_hasShareAttachment) return _computeContentType();
    return _contentTypeCache[message] ??= _computeContentType();
  }

  InlineKeyboardAttachment? get _inlineKeyboard {
    final attachments = message.attachments;
    if (attachments == null) return null;
    for (final a in attachments) {
      if (a is InlineKeyboardAttachment && !a.isEmpty) return a;
    }
    return null;
  }

  MessageType _computeContentType() {
    if (message.isControl) return MessageType.control;
    final attachments = _contentAttachments;
    if (attachments.isNotEmpty) {
      final first = attachments.first;
      if (first is ContactAttachment) return MessageType.attachment;
      if (first is UnknownAttachment) return MessageType.text;
      if (first.type == AttachmentType.audio) {
        return _forwarded == null ? MessageType.voice : MessageType.attachment;
      }
      if (first is ShareAttachment) {
        return AppLinkPreview.current.value
            ? MessageType.attachment
            : MessageType.text;
      }
      return MessageType.attachment;
    }

    if (_forwarded != null) return MessageType.text;

    final payload = message.payload;
    if (payload == null) return MessageType.text;
    if (payload['voice'] != null) return MessageType.voice;
    return MessageType.text;
  }

  EdgeInsets _paddingFor(MessageType contentType, BubbleShape shape) {
    switch (contentType) {
      case MessageType.text:
        if (shape == BubbleShape.groupedMiddle) {
          return const EdgeInsets.symmetric(horizontal: 14, vertical: 6);
        }
        return const EdgeInsets.symmetric(horizontal: 14, vertical: 10);
      case MessageType.attachment:
        return EdgeInsets.zero;
      case MessageType.voice:
        if (shape == BubbleShape.groupedMiddle) {
          return const EdgeInsets.symmetric(horizontal: 14, vertical: 4);
        }
        return const EdgeInsets.symmetric(horizontal: 14, vertical: 6);
      case MessageType.control:
        return const EdgeInsets.symmetric(horizontal: 14, vertical: 4);
    }
  }

  // #***! половина зазора с каждой стороны: внутри группы 1+1, между
  // группами 4+4 при любом типе соседей
  static const double _groupedMargin = 1;
  static const double _separateMargin = 4;

  static double _marginFor(bool grouped) =>
      grouped ? _groupedMargin : _separateMargin;

  BorderRadius _borderRadiusFor(
    BubbleStyle bubbleStyle,
    BubbleBehavior bubbleBehavior,
    BubbleShape shape,
    bool hasPhotoWithCaption,
    bool hasMultiplePhotosNoCaption,
  ) {
    final isTop =
        shape == BubbleShape.singleTop || shape == BubbleShape.singleMiddle;
    final isBottom =
        shape == BubbleShape.singleBottom || shape == BubbleShape.singleMiddle;
    return computeBubbleRadius(
      isMe: _outgoing,
      isTop: isTop,
      isBottom: isBottom,
      style: bubbleStyle,
      behavior: bubbleBehavior,
      hasPhotoWithCaption: hasPhotoWithCaption,
      hasMultiplePhotosNoCaption: hasMultiplePhotosNoCaption,
    );
  }

  static const double _replyWidthShare = 0.75;

  static const List<Color> _senderPalette = [
    Color(0xFFE57373),
    Color(0xFF64B5F6),
    Color(0xFF81C784),
    Color(0xFFFFB74D),
    Color(0xFFBA68C8),
    Color(0xFF4DD0E1),
    Color(0xFFF06292),
    Color(0xFFA1887F),
  ];

  Color _senderColor(int id) =>
      _senderPalette[id.abs() % _senderPalette.length];

  Widget _buildSenderHeader(ColorScheme cs, bool needsInset) {
    final name =
        senderNameOverride ??
        (channelPost ? peerName : ContactCache.get(message.senderId));
    if (name == null || name.isEmpty) return const SizedBox.shrink();
    final header = Padding(
      padding: needsInset
          ? const EdgeInsets.fromLTRB(12, 6, 12, 2)
          : const EdgeInsets.only(bottom: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: channelPost
                    ? cs.onSurface
                    : _senderColor(message.senderId),
                fontSize: channelPost ? 14 : 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (!channelPost) SenderBadge(senderId: message.senderId, size: 13),
        ],
      ),
    );

    final cb = channelPost ? null : onAvatarTap;
    if (cb == null) return header;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => cb(message.senderId),
      child: header,
    );
  }

  static const double _groupAvatarSize = 30;

  Widget _buildLeadingAvatar(ColorScheme cs) {
    final senderAvatar =
        senderAvatarOverride ?? ContactCache.getAvatar(message.senderId);
    final displaySender =
        senderNameOverride ?? ContactCache.get(message.senderId);
    final Widget avatar;
    if (senderAvatar != null && senderAvatar.isNotEmpty) {
      avatar = CircleAvatar(
        radius: _groupAvatarSize / 2,
        backgroundImage: networkThumbnailProvider(senderAvatar, 96),
        backgroundColor: cs.primaryContainer,
      );
    } else {
      avatar = LetterAvatar(
        name: displaySender ?? '',
        size: _groupAvatarSize,
        colorId: message.senderId,
        fontSize: 12,
      );
    }

    final cb = onAvatarTap;
    if (cb == null) return avatar;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => cb(message.senderId),
      child: avatar,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BubbleGeometryReporter(
      geometry: _reportedGeometry(context),
      slot: BubbleSlot.root,
      bubble: this,
      child: _outgoing
          ? ValueListenableBuilder<MessageGradientColors?>(
              valueListenable: AppMessageGradient.active,
              builder: (context, gradient, _) =>
                  _buildLinkAware(context, gradient),
            )
          : _buildLinkAware(context, null),
    );
  }

  Widget _buildLinkAware(
    BuildContext context,
    MessageGradientColors? gradient,
  ) {
    if (!_hasShareAttachment) return _buildBubble(context, gradient);
    return ValueListenableBuilder<bool>(
      valueListenable: AppLinkPreview.current,
      builder: (context, _, _) => _buildBubble(context, gradient),
    );
  }

  BubbleGeometry? _reportedGeometry(BuildContext context) =>
      BubbleChrome.hiddenOf(context) ? null : geometry;

  Widget _buildBubble(BuildContext context, MessageGradientColors? gradient) {
    final cs = Theme.of(context).colorScheme;
    final contentType = _contentType;

    if (message.isControl) {
      if (message.isSilentBotStart) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: _separateMargin),
        child: Center(child: _buildControlContent(cs)),
      );
    }

    final width = listWidth;
    final height = listHeight;
    if (width != null && height != null) {
      return _buildBubbleContent(
        context,
        cs,
        contentType,
        Size(width, height),
        gradient,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final position = Scrollable.maybeOf(
          context,
          axis: Axis.vertical,
        )?.position;
        final viewportHeight = position != null && position.hasViewportDimension
            ? math.min(constraints.maxHeight, position.viewportDimension)
            : constraints.maxHeight;
        return _buildBubbleContent(
          context,
          cs,
          contentType,
          Size(width ?? constraints.maxWidth, height ?? viewportHeight),
          gradient,
        );
      },
    );
  }

  // #***! сервер иногда шлёт REPLY-ссылку без текста цитаты (например для
  // ответа на пересланное сообщение) — если это сообщение уже загружено в
  // текущем чате, берём текст оттуда вместо "сообщение удалено"
  ReplyInfo? _resolvedReply(ReplyInfo? reply) {
    if (reply == null || !reply.missing) return reply;
    final id = reply.messageId;
    if (id == null) return reply;
    final local = resolveLocalMessage?.call(id);
    if (local == null) return reply;
    return ReplyInfo(
      messageId: local.id,
      senderId: local.senderId,
      text: local.selectableText,
      time: local.time,
      attachments: local.attachments,
    );
  }

  Widget _buildBubbleContent(
    BuildContext context,
    ColorScheme themeScheme,
    MessageType contentType,
    Size viewport,
    MessageGradientColors? gradient,
  ) {
    if (viewport.isEmpty) return const SizedBox.shrink();
    final jumboAnimoji = _jumboAnimojiUrls;
    final noBubbleBackground =
        _isVideoNote || _isSticker || jumboAnimoji != null;
    final tint = noBubbleBackground ? null : gradient;
    final tintedTheme = tint == null
        ? null
        : MessageGradientTheme.of(Theme.of(context), tint);
    final cs = tintedTheme?.colorScheme ?? themeScheme;
    final chromeHidden = BubbleChrome.hiddenOf(context);
    final shape = _computeShape();
    final hasReactions = _hasReactions();
    final hasPhotoCap =
        _computeHasPhotoWithCaption() ||
        (contentType == MessageType.attachment &&
            hasReactions &&
            !_isSticker &&
            !_isVideoNote &&
            _jumboAnimojiUrls == null);
    final hasMultiPhotos = _computeHasMultiplePhotosNoCaption();
    final textColor = tint?.textColor ?? bubbleTextColor(context);

    final topMargin = _marginFor(
      shape == BubbleShape.singleBottom || shape == BubbleShape.groupedMiddle,
    );
    final bottomMargin = _marginFor(
      shape == BubbleShape.singleTop || shape == BubbleShape.groupedMiddle,
    );
    final padding = jumboAnimoji != null
        ? EdgeInsets.zero
        : _paddingFor(contentType, shape);

    final showAvatarSlot = !_outgoing;
    final showAvatar =
        showAvatarSlot &&
        chatType == "CHAT" &&
        (shape == BubbleShape.singleBottom ||
            shape == BubbleShape.singleMiddle);
    final showSenderName = _showsSenderName;

    final keyboard = _inlineKeyboard;
    final isVideoNote = _isVideoNote;
    final postSize = viewport * 0.75;
    final maxBubbleWidth = isVideoNote
        ? (viewport.width - 24).clamp(0.0, 560.0).toDouble()
        : math.min(postSize.width, 640.0);
    final bubbleColor = noBubbleBackground || chromeHidden || tint != null
        ? Colors.transparent
        : (_outgoing ? cs.primaryContainer : cs.surfaceContainerHighest);

    BubbleContext makeCtx({bool metaInFooter = false}) => BubbleContext(
      context: context,
      cs: cs,
      text: textColor,
      metaInFooter: metaInFooter,
      likelyForwarded: likelyForwarded,
      shape: shape,
      contentType: contentType,
      hasPhotoWithCaption: hasPhotoCap,
      hasMultiplePhotosNoCaption: hasMultiPhotos,
      message: message,
      isMe: _outgoing,
      showsStatus: _showsStatus,
      myId: myId,
      chatType: chatType,
      chatId: chatId,
      maxMediaWidth: maxBubbleWidth,
      mediaMaxHeight: math.min(maxBubbleWidth, postSize.height),
      chatName: peerName,
      photoActions: photoActions,
      overrideStatus: overrideStatus,
      otherReadTime: otherReadTime,
      uploadProgress: uploadProgress,
      onCancelUpload: onCancelUpload,
      onCancelUploadItem: onCancelUploadItem,
      onStickerTap: onStickerTap,
      onForwardedSourceTap: onForwardedSourceTap,
      reactionInfo: _resolveReactionInfo(),
      views: views,
      selectable: _wrapSelectable,
      selectionScope: _selectionScope,
    );

    final reactionsInside = contentType != MessageType.text;

    final reply = _resolvedReply(message.replyInfo);
    final storyReply = reply == null ? _storyReply : null;
    final Widget? quote = reply != null
        ? _buildReplyQuote(context, cs, textColor, reply, maxBubbleWidth)
        : storyReply != null
        ? StoryReplyQuote(
            reply: storyReply,
            myId: myId,
            accent: _senderColor(storyReply.ownerId),
            textColor: textColor,
            tappable: onReplyTap != null,
          )
        : null;

    final bool hasCommentsFooter = onCommentsTap != null;
    final EdgeInsets containerPadding = hasCommentsFooter
        ? EdgeInsets.zero
        : padding;

    final Widget contentWithReactions = reactionsInside
        ? _contentWithReactionsFooter(
            cs,
            makeCtx,
            inset: padding == EdgeInsets.zero
                ? const EdgeInsets.fromLTRB(8, 4, 8, 6)
                : const EdgeInsets.only(top: 4),
          )
        : reactionsListenable != null
        ? ValueListenableBuilder<Map<String, dynamic>?>(
            valueListenable: reactionsListenable!,
            builder: (context, _, _) => _buildContent(makeCtx()),
          )
        : _buildContent(makeCtx());

    final Widget? senderHeader = showSenderName
        ? _buildSenderHeader(cs, padding == EdgeInsets.zero)
        : null;

    final Widget? replyHeader = quote == null
        ? null
        : Padding(
            padding: EdgeInsets.only(
              left: padding == EdgeInsets.zero ? 8 : 0,
              right: padding == EdgeInsets.zero ? 8 : 0,
              bottom: 4,
            ),
            child: quote,
          );

    final Widget innerContent =
        contentType == MessageType.text &&
            jumboAnimoji == null &&
            _stretchesTextRow
        ? _IntrinsicColumn(
            stretch: true,
            measureLast: true,
            children: [
              if (senderHeader != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: senderHeader,
                ),
              if (quote != null) ...[
                _CapIntrinsicWidth(
                  cap: maxBubbleWidth * _replyWidthShare,
                  child: quote,
                ),
                const SizedBox(height: 4),
              ],
              contentWithReactions,
            ],
          )
        : _mediaDictatesWidth && (senderHeader != null || replyHeader != null)
        ? _HeaderAboveMatchWidth(
            content: contentWithReactions,
            header: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [?senderHeader, ?replyHeader],
            ),
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ?senderHeader,
              if (replyHeader == null)
                contentWithReactions
              else
                _HeaderAboveMatchWidth(
                  content: contentWithReactions,
                  header: replyHeader,
                ),
            ],
          );

    final Widget bubbleBox = ListenableBuilder(
      listenable: Listenable.merge([
        AppBubbleShape.current,
        AppBubbleBehavior.current,
      ]),
      builder: (context, child) {
        final radius = noBubbleBackground
            ? null
            : _borderRadiusFor(
                AppBubbleShape.current.value,
                AppBubbleBehavior.current.value,
                shape,
                hasPhotoCap,
                hasMultiPhotos,
              );
        final Widget box = Container(
          constraints: BoxConstraints(
            maxWidth: maxBubbleWidth,
            minHeight: showAvatarSlot && chatType == "CHAT"
                ? _groupAvatarSize
                : 0,
          ),
          decoration: BoxDecoration(color: bubbleColor, borderRadius: radius),
          padding: containerPadding,
          child: child,
        );
        return BubbleGeometryReporter(
          geometry: _reportedGeometry(context),
          slot: BubbleSlot.background,
          child: tint == null || chromeHidden
              ? box
              : MessageGradientBackground(
                  colors: tint,
                  borderRadius: radius,
                  child: box,
                ),
        );
      },
      child: hasCommentsFooter
          ? _StackMatchTopWidth(
              growForBottom: true,
              top: Padding(padding: padding, child: innerContent),
              bottom: _buildCommentsFooter(context, cs),
            )
          : innerContent,
    );

    final Widget row = Padding(
      padding: EdgeInsets.only(
        left: 8,
        right: 8,
        top: topMargin,
        bottom: bottomMargin,
      ),
      child: Align(
        child: Row(
          mainAxisAlignment: _outgoing
              ? MainAxisAlignment.end
              : MainAxisAlignment.start,
          spacing: 8,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (showAvatar)
              _buildLeadingAvatar(cs)
            else if (showAvatarSlot && chatType == "CHAT")
              const SizedBox(width: _groupAvatarSize),
            Flexible(
              child: keyboard == null
                  ? bubbleBox
                  : _StackMatchTopWidth(
                      top: bubbleBox,
                      bottom: _buildInlineKeyboard(context, cs, keyboard),
                    ),
            ),
          ],
        ),
      ),
    );
    if (tintedTheme == null) return row;
    return Theme(data: tintedTheme, child: row);
  }

  Widget _buildCommentsFooter(BuildContext context, ColorScheme cs) {
    final label =
        commentsLabel ?? AppLocalizations.of(context)!.commentsTitle;
    final accent = _outgoing ? cs.onPrimaryContainer : cs.primary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onCommentsTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Divider(
              height: 0.5,
              thickness: 0.5,
              color: cs.onSurfaceVariant.withValues(alpha: 0.18),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  Icon(Symbols.mode_comment, size: 19, color: accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: accent,
                      ),
                    ),
                  ),
                  Icon(
                    Symbols.chevron_right,
                    size: 20,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineKeyboard(
    BuildContext context,
    ColorScheme cs,
    InlineKeyboardAttachment keyboard,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (r, row) in keyboard.rows.indexed)
            if (row.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  children: [
                    for (var i = 0; i < row.length; i++) ...[
                      if (i > 0) const SizedBox(width: 2),
                      Expanded(
                        child: Builder(
                          builder: (buttonContext) =>
                              _buildInlineKeyboardButton(
                                buttonContext,
                                cs,
                                keyboard,
                                row[i],
                                radius: _inlineKeyboardRadius(
                                  keyboard.rows,
                                  r,
                                  i,
                                ),
                              ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
        ],
      ),
    );
  }

  static BorderRadius _inlineKeyboardRadius(
    List<List<InlineKeyboardButton>> rows,
    int row,
    int col,
  ) {
    const outer = Radius.circular(14);
    const inner = Radius.circular(4);
    bool has(int r, int c) =>
        r >= 0 &&
        r < rows.length &&
        c >= 0 &&
        c < rows[r].length;
    Radius corner(bool vertical, bool horizontal) {
      final vNeighbor = has(row + (vertical ? -1 : 1), col);
      final hNeighbor = has(row, col + (horizontal ? -1 : 1));
      return vNeighbor || hNeighbor ? inner : outer;
    }
    return BorderRadius.only(
      topLeft: corner(true, true),
      topRight: corner(true, false),
      bottomLeft: corner(false, true),
      bottomRight: corner(false, false),
    );
  }

  Widget _buildInlineKeyboardButton(
    BuildContext context,
    ColorScheme cs,
    InlineKeyboardAttachment keyboard,
    InlineKeyboardButton button, {
    required BorderRadius radius,
  }) {
    final trailingIcon = switch (button.type) {
      'LINK' => Symbols.open_in_new,
      'OPEN_APP' => Symbols.chevron_right,
      _ => null,
    };
    final isClipboard = button.type == 'CLIPBOARD';
    return Material(
      color: cs.primary.withValues(alpha: 0.12),
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _onInlineButtonTap(context, keyboard, button),
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isClipboard ? 26 : 12,
                vertical: 10,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      button.text,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.primary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (trailingIcon != null) ...[
                    const SizedBox(width: 4),
                    Icon(trailingIcon, size: 16, color: cs.primary),
                  ],
                ],
              ),
            ),
            if (isClipboard)
              Positioned(
                top: 6,
                right: 8,
                child: Icon(
                  Symbols.content_copy,
                  size: 15,
                  weight: 500,
                  color: cs.primary.withValues(alpha: 0.85),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _onInlineButtonTap(
    BuildContext context,
    InlineKeyboardAttachment keyboard,
    InlineKeyboardButton button,
  ) async {
    switch (button.type) {
      case 'LINK':
        final url = button.url;
        if (url != null && url.isNotEmpty) {
          await openMessageLink(context, url, shownText: button.text);
        }
        return;
      case 'OPEN_APP':
        await _openMiniApp(context, button);
        return;
      case 'CLIPBOARD':
        final payload = button.payload;
        if (payload == null || payload.isEmpty) return;
        await copyTextEntity(
          context,
          payload,
          AppLocalizations.of(context)!.msgActionsCopied,
        );
        return;
      default:
        final callbackId = keyboard.callbackId;
        if (callbackId == null || callbackId.isEmpty) {
          showHintBubble(
            context,
            AppLocalizations.of(context)!.messageBubbleButtonUnsupported,
          );
          return;
        }
        final answer = await messagesModule.sendButtonCallback(
          chatId: message.chatId,
          messageId: message.id,
          callbackId: callbackId,
          payload: button.payload,
        );
        if (!context.mounted) return;
        final url = answer?['url']?.toString();
        if (url != null && url.isNotEmpty) {
          await openMessageLink(context, url);
          return;
        }
        final text = answer?['text']?.toString();
        if (text != null && text.isNotEmpty) showHintBubble(context, text);
    }
  }

  Future<void> _openMiniApp(
    BuildContext context,
    InlineKeyboardButton button,
  ) async {
    if (!webViewSupported) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.messageBubblePlatformUnavailable,
      );
      return;
    }

    final deeplink = button.webApp != null
        ? Uri.tryParse(button.webApp!)
        : null;
    final startParam =
        button.payload ??
        deeplink?.queryParameters['startapp'] ??
        deeplink?.queryParameters['startApp'];
    final chatId =
        int.tryParse(deeplink?.queryParameters['chat_id'] ?? '') ??
        message.chatId;
    final botId = button.contactId;

    if (botId == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.miniAppFailed,
      );
      return;
    }

    if (kDebugMode) {
      debugPrint(
        '[inline-kb] OPEN_APP botId=$botId chatId=$chatId startParam=$startParam',
      );
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WebAppScreen(
          title: button.text,
          entryPoint: WebAppEntryPoint.inlineButton,
          loader: () => webAppModule.fetchLaunch(
            botId,
            startParam: startParam,
            chatId: chatId,
          ),
        ),
      ),
    );
  }

  Map? _resolveReactionInfo() {
    final listenable = reactionsListenable;
    if (listenable != null) {
      final v = listenable.value;
      return v is Map ? v : null;
    }
    final info = message.payload?['reactionInfo'];
    if (info is Map) return info;
    return null;
  }

  bool _hasReactions() {
    final info = ReactionInfo.fromMap(_resolveReactionInfo());
    return info != null && info.counters.isNotEmpty;
  }

  Widget _contentWithReactionsFooter(
    ColorScheme cs,
    BubbleContext Function({bool metaInFooter}) makeCtx, {
    required EdgeInsets inset,
  }) {
    final listenable = reactionsListenable;
    if (listenable != null) {
      return ValueListenableBuilder<Map<String, dynamic>?>(
        valueListenable: listenable,
        builder: (context, info, _) =>
            _reactionsFooterLayout(cs, makeCtx, info, inset: inset),
      );
    }
    final info = message.payload?['reactionInfo'];
    return _reactionsFooterLayout(
      cs,
      makeCtx,
      info is Map ? info : null,
      inset: inset,
    );
  }

  Widget _reactionsFooterLayout(
    ColorScheme cs,
    BubbleContext Function({bool metaInFooter}) makeCtx,
    Map? info, {
    required EdgeInsets inset,
  }) {
    final chips = _buildReactionChipsFor(cs, ReactionInfo.fromMap(info));
    if (chips.isEmpty) return _buildContent(makeCtx());

    final carriesMeta =
        _contentType == MessageType.attachment ||
        _contentType == MessageType.voice;
    final ctx = makeCtx(metaInFooter: carriesMeta);

    final content = _buildContent(ctx);
    final footer = Padding(
      padding: inset,
      child: _ReactionsFlow(
        chips: chips,
        meta: carriesMeta ? ctx.footerMeta() : null,
      ),
    );

    // #***! у медиа ширину диктует само медиа, реакции переносим по строкам
    // чтобы длинный ряд чипов не растягивал бабл шире картинки
    if (_mediaDictatesWidth || _isVideoNote) {
      return _StackMatchTopWidth(top: content, bottom: footer);
    }
    if (_contentType != MessageType.text && !_isSticker) {
      return _StackMatchTopWidth(
        top: IntrinsicWidth(child: content),
        bottom: footer,
      );
    }

    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [content, footer],
      ),
    );
  }

  Widget _buildContent(BubbleContext ctx) {
    final jumbo = _jumboAnimojiUrls;
    if (jumbo != null) return _buildJumboAnimojiContent(ctx, jumbo);
    switch (ctx.contentType) {
      case MessageType.control:
        return _buildControlContent(ctx.cs);
      case MessageType.attachment:
        return _buildAttachmentContent(ctx);
      case MessageType.voice:
        return _buildVoiceContent(ctx);
      case MessageType.text:
        return _buildTextContent(ctx);
    }
  }

  Widget _buildJumboAnimojiContent(BubbleContext ctx, List<String> urls) {
    final n = urls.length;
    final size = switch (n) {
      1 => 96.0,
      2 => 76.0,
      3 => 64.0,
      _ => 56.0,
    };
    final cache = (size * 2).round();

    final animations = Stack(
      children: [
        Wrap(
          spacing: 2,
          runSpacing: 2,
          alignment: ctx.isMe ? WrapAlignment.end : WrapAlignment.start,
          children: [
            for (final url in urls)
              SizedBox(
                width: size,
                height: size,
                child: MessageAnimoji(
                  lottieUrl: url,
                  size: size,
                  memCacheWidth: cache,
                  eager: true,
                ),
              ),
          ],
        ),
        Positioned(
          bottom: BubbleContext.compactTimePadding,
          right: BubbleContext.compactTimePadding,
          child: _buildJumboAnimojiMeta(ctx),
        ),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: ctx.isMe
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [animations, _buildReactionsBarFor(ctx.cs, ctx.reactionInfo)],
    );
  }

  Widget _buildJumboAnimojiMeta(BubbleContext ctx) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...ctx.metaMarks(Colors.white),
          Text(
            ctx.timeLabel,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (ctx.showsStatus) ...[
            const SizedBox(width: 3),
            ctx.statusIcon(color: Colors.white, size: 13),
          ],
          if (ctx.message.deleted) ...[
            const SizedBox(width: 3),
            const Icon(Symbols.delete, size: 12, color: Colors.white),
          ],
        ],
      ),
    );
  }

  Widget _buildReactionsBarFor(
    ColorScheme cs,
    Map? info, {
    EdgeInsets inset = const EdgeInsets.only(top: 4),
  }) {
    final chips = _buildReactionChipsFor(cs, ReactionInfo.fromMap(info));
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: inset,
      child: Wrap(spacing: 4, runSpacing: 4, children: chips),
    );
  }

  List<Widget> _buildReactionChipsFor(ColorScheme cs, ReactionInfo? info) {
    if (info == null) return const [];
    final yourReaction = info.yourReaction;
    final isDialog = chatType == 'DIALOG';

    final chips = <Widget>[];
    for (final c in info.counters) {
      final isYours = yourReaction == c.reaction;

      Widget? avatar;
      if (isDialog) {
        final peerReacted = (c.count - (isYours ? 1 : 0)) >= 1;
        avatar = peerReacted
            ? _reactionAvatar(
                cs,
                peerAvatarUrl,
                peerName,
                AvatarPalette.chatColorId(
                  chatId: chatId ?? 0,
                  chatType: chatType,
                  myId: myId,
                ),
              )
            : _reactionAvatar(
                cs,
                ContactCache.getAvatar(myId),
                ContactCache.get(myId),
                myId,
              );
      }

      Widget chip = Container(
        padding: EdgeInsets.fromLTRB(7, 2, avatar != null ? 3 : 7, 2),
        decoration: BoxDecoration(
          color: isYours ? cs.primary.withValues(alpha: 0.22) : _reactionChipBg,
          borderRadius: _reactionChipRadius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ReactionEmphasis(
              key: ValueKey((message.id, c.reaction)),
              messageId: message.id,
              emoji: c.reaction,
              animation: reactionAnimation,
              child: switch (_resolveReactionAnimoji(c.reaction)) {
                final animoji? => _ReactionAnimojiGlyph(
                  messageId: message.id,
                  emoji: c.reaction,
                  animoji: animoji,
                  animation: reactionAnimation,
                ),
                null => Text(c.reaction, style: const TextStyle(fontSize: 13)),
              },
            ),
            if (c.count > 1) ...[
              const SizedBox(width: 3),
              Text(
                c.count.toString(),
                style: TextStyle(
                  color: isYours ? cs.primary : cs.onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (avatar != null) ...[const SizedBox(width: 5), avatar],
          ],
        ),
      );

      final onTap = onReactionTap;
      if (onTap != null) {
        chip = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onTap(c.reaction),
          child: chip,
        );
      }

      chips.add(chip);
    }
    return chips;
  }

  Animoji? _resolveReactionAnimoji(String emoji) =>
      reactionAnimojiResolver?.call(emoji) ?? animojiModule.findByEmoji(emoji);

  Widget _reactionAvatar(
    ColorScheme cs,
    String? url,
    String? name,
    int colorId,
  ) {
    const double diameter = 17;
    if (url != null && url.isNotEmpty) {
      return CircleAvatar(
        radius: diameter / 2,
        backgroundColor: cs.primaryContainer,
        backgroundImage: networkThumbnailProvider(url, 64),
      );
    }
    return LetterAvatar(
      name: name ?? '',
      size: diameter,
      colorId: colorId,
      fontSize: 9,
    );
  }

  Widget _buildControlContent(ColorScheme cs) => ControlBubble(
    key: ValueKey('control_${message.id}'),
    message: message,
    cs: cs,
    onUserTap: onAvatarTap,
  );

  Widget _wrapSelectable(Widget textWidget) =>
      _selectionScope(SelectableTextMark(child: textWidget));

  Widget _selectionScope(Widget child) {
    final listenable = textSelection;
    if (listenable == null || !message.hasSelectableContent) return child;
    return _MessageSelectionScope(
      messageId: message.id,
      request: listenable,
      drag: textSelectionDrag,
      controller: textSelectionController,
      shouldExitAt: textSelectionExitTest,
      onExit: onExitTextSelection,
      child: child,
    );
  }

  Widget _buildTextContent(BubbleContext ctx) => DecryptedContent(
    accountId: message.accountId,
    chatId: message.chatId,
    messageId: message.id,
    cipherText: message.text ?? '',
    builder: (decryption) => BubbleGeometryReporter(
      geometry: _reportedGeometry(ctx.context),
      slot: BubbleSlot.text,
      child: _buildTextContentBody(ctx, decryption),
    ),
  );

  Widget _buildTextContentBody(
    BubbleContext ctx,
    MessageDecryption? decryption,
  ) {
    final attachments = message.attachments;
    final isForwardedContact =
        attachments != null &&
        attachments.isNotEmpty &&
        attachments.first is ForwardedMessageAttachment &&
        (attachments.first as ForwardedMessageAttachment).originalContact !=
            null;

    final forwarded = message.forwardedAttachment;
    final isForwarded = forwarded != null && !isForwardedContact;

    final reactionChips = ctx.metaInFooter
        ? const <Widget>[]
        : _buildReactionChipsFor(
            ctx.cs,
            ReactionInfo.fromMap(ctx.reactionInfo),
          );
    final hasReactions = reactionChips.isNotEmpty;

    final activeFontFamily = Theme.of(
      ctx.context,
    ).textTheme.bodyLarge?.fontFamily;
    final textStyle = TextStyle(
      color: ctx.text,
      fontSize: 16,
      height: 1.3,
      fontFamily: activeFontFamily,
      fontVariations: activeFontFamily == 'Inter'
          ? const [FontVariation('wght', 300)]
          : null,
    );
    final ranges = message.formatRanges;
    final decryptedText = decryption?.plaintext;
    final l10n = AppLocalizations.of(ctx.context)!;

    final metaRow = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (decryption?.isDecrypted ?? false) ...[
          Icon(Symbols.lock, size: 11, weight: 700, fill: 1, color: ctx.dim),
          const SizedBox(width: 3),
        ],
        ...ctx.metaMarks(ctx.dim, fontSize: 10),
        Text(ctx.timeLabel, style: TextStyle(color: ctx.dim, fontSize: 10)),
        if (ctx.showsStatus) ...[const SizedBox(width: 4), ctx.statusIcon()],
        if (message.deleted) ...[const SizedBox(width: 4), ctx.deletedIcon()],
      ],
    );

    final Widget textWidget;
    if (decryption?.state == MessageDecryptionState.wrongKey ||
        decryption?.state == MessageDecryptionState.unavailable) {
      textWidget = _wrapSelectable(
        Text(
          decryption?.state == MessageDecryptionState.wrongKey
              ? l10n.messageBubbleWrongKey
              : l10n.messageBubbleUnavailableOnDevice,
          style: textStyle.copyWith(
            color: ctx.cs.error,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    } else if (decryptedText != null) {
      textWidget = _wrapSelectable(Text(decryptedText, style: textStyle));
    } else if (isForwarded) {
      textWidget = _buildForwardedInlineText(ctx, forwarded);
    } else if (FormattedMessageText.isFormatted(message.text, ranges)) {
      textWidget = _wrapSelectable(
        FormattedMessageText(
          text: message.text!,
          ranges: ranges,
          style: textStyle,
        ),
      );
    } else {
      textWidget = _wrapSelectable(Text(message.text ?? '', style: textStyle));
    }

    if (hasReactions) {
      return _IntrinsicColumn(
        stretch: false,
        measureLast: false,
        fillHeight: true,
        children: [
          textWidget,
          const SizedBox(height: 6),
          _ReactionsFlow(
            chips: reactionChips,
            meta: Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: metaRow,
            ),
          ),
        ],
      );
    }

    if (ctx.metaInFooter) return textWidget;
    return TextWithMeta(text: textWidget, meta: metaRow);
  }

  Widget _buildReplyQuote(
    BuildContext context,
    ColorScheme cs,
    Color textColor,
    ReplyInfo reply,
    double maxBubbleWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final accent = _senderColor(reply.senderId);
    final name = reply.senderId == myId
        ? l10n.callParticipantYou
        : (ContactCache.get(reply.senderId) ?? l10n.composerHintMessage);
    final rawPreview = reply.previewText();
    final quotedId = reply.messageId;

    if (reply.missing) {
      return Container(
        padding: const EdgeInsets.fromLTRB(8, 3, 8, 3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          color: accent.withValues(alpha: 0.10),
          border: Border(left: BorderSide(color: accent, width: 3)),
        ),
        child: Text(
          l10n.messageBubbleReplyDeleted,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: textColor.withValues(alpha: 0.7),
            fontSize: 13,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    }

    final preview = ReplyPreview.of(
      text: reply.text,
      attachments: reply.attachments,
    );

    final Widget? body;
    if (preview.hasMedia) {
      final maxSide = math.max(
        72.0,
        math.min(150.0, maxBubbleWidth * _replyWidthShare - 24),
      );
      final size = preview.box(maxSide: maxSide);
      body = Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 1),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: preview.thumbnail(size: size, cs: cs),
          ),
        ),
      );
    } else if (rawPreview.isNotEmpty) {
      body = _replyQuoteText(
        l10n,
        cs,
        textColor,
        preview.icon,
        rawPreview,
        quotedId,
      );
    } else {
      body = null;
    }

    final quote = Container(
      padding: const EdgeInsets.fromLTRB(8, 3, 8, 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        color: accent.withValues(alpha: 0.10),
        border: Border(left: BorderSide(color: accent, width: 3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OfficialName(
            contactId: reply.senderId == myId ? 0 : reply.senderId,
            text: name,
            iconSize: 12,
            style: TextStyle(
              color: accent,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          ?body,
        ],
      ),
    );

    final mid = reply.messageId;
    final cb = onReplyTap;
    if (mid != null && mid != '0' && cb != null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => cb(mid),
        child: quote,
      );
    }
    return quote;
  }

  Widget _replyQuoteText(
    AppLocalizations l10n,
    ColorScheme cs,
    Color textColor,
    IconData? icon,
    String rawPreview,
    String? quotedId,
  ) {
    return DecryptedContent(
      accountId: message.accountId,
      chatId: message.chatId,
      messageId: quotedId ?? '',
      cipherText: quotedId == null ? '' : rawPreview,
      builder: (decryption) {
        final wrongKey =
            decryption?.state == MessageDecryptionState.wrongKey ||
            decryption?.state == MessageDecryptionState.unavailable;
        final color = wrongKey ? cs.error : textColor.withValues(alpha: 0.85);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null && !wrongKey) ...[
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                decryption?.state == MessageDecryptionState.unavailable
                    ? l10n.messageBubbleUnavailableOnDevice
                    : wrongKey
                    ? l10n.messageBubbleWrongKey
                    : (decryption?.plaintext ?? rawPreview),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontStyle: wrongKey ? FontStyle.italic : null,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildForwardedInlineText(
    BubbleContext ctx,
    ForwardedMessageAttachment forwarded,
  ) {
    final origText = forwarded.originalText;
    final hasOrigText = origText != null && origText.isNotEmpty;
    final forwardedCtx = _forwardedContext(ctx, forwarded);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ForwardedHeader(
          ctx: ctx,
          forwarded: forwarded,
          padding: EdgeInsets.zero,
        ),
        if (hasOrigText) ...[
          const SizedBox(height: 2),
          forwardedCtx.caption(),
        ] else ...[
          const SizedBox(height: 2),
          _wrapSelectable(
            Text(
              message.text ?? '',
              style: TextStyle(color: ctx.text, fontSize: 16, height: 1.3),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildAttachmentContent(BubbleContext ctx) {
    final attachments = _renderableAttachments;
    if (attachments.isEmpty) {
      return _buildTextContent(ctx);
    }

    final first = attachments.first;
    if (first is ForwardedMessageAttachment) {
      return _buildForwardedAttachmentContent(ctx, first);
    }

    return _buildNativeAttachmentContent(ctx, attachments);
  }

  BubbleContext _forwardedContext(
    BubbleContext ctx,
    ForwardedMessageAttachment forwarded,
  ) => ctx.withPresentation(
    BubblePresentation(
      text: forwarded.originalText,
      formatRanges: forwarded.originalFormatRanges,
      sourceMessageId: forwarded.originalMessageId,
      sourceChatId: forwarded.originalChatId,
    ),
  );

  Widget _buildForwardedAttachmentContent(
    BubbleContext ctx,
    ForwardedMessageAttachment forwarded,
  ) {
    final forwardedCtx = _forwardedContext(ctx, forwarded);
    final attachments =
        forwarded.originalAttachments
            ?.where((a) => a is! InlineKeyboardAttachment)
            .toList() ??
        const <MessageAttachment>[];
    if (attachments.isEmpty && forwarded.originalContact == null) {
      return _buildForwardedInlineText(ctx, forwarded);
    }
    final content = _buildNativeAttachmentContent(
      forwardedCtx,
      attachments,
      contact: forwarded.originalContact,
      hasContentAbove: true,
    );
    final primary =
        forwarded.originalContact ??
        (attachments.isEmpty ? null : attachments.first);
    final floatingHeader =
        primary is StickerAttachment ||
        (primary is VideoAttachment && primary.isNote);

    if (floatingHeader) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ForwardedHeaderFloating(ctx: ctx, forwarded: forwarded),
          const SizedBox(height: 6),
          content,
        ],
      );
    }

    return _HeaderAboveMatchWidth(
      content: content,
      header: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: ForwardedHeader(ctx: ctx, forwarded: forwarded),
      ),
    );
  }

  Widget _buildNativeAttachmentContent(
    BubbleContext ctx,
    List<MessageAttachment> attachments, {
    ContactAttachment? contact,
    bool hasContentAbove = false,
  }) {
    if (contact != null) {
      return ContactBubble(ctx: ctx, contact: contact);
    }

    final contacts = attachments.whereType<ContactAttachment>().toList();
    if (contacts.isNotEmpty) {
      return ContactBubble(ctx: ctx, contact: contacts.first);
    }

    final polls = attachments.whereType<PollAttachment>().toList();
    if (polls.isNotEmpty) {
      return PollBubble(
        ctx: ctx,
        poll: polls.first,
        cover: attachments.whereType<PhotoAttachment>().toList(),
        hasContentAbove: hasContentAbove,
      );
    }

    final shares = attachments.whereType<ShareAttachment>().toList();
    if (shares.isNotEmpty) {
      return ShareBubble(ctx: ctx, share: shares.first);
    }

    if (attachments.isEmpty) {
      return const SizedBox.shrink();
    }

    final album = attachments.where(PhotoBubble.isAlbumMedia).toList();
    if (album.length < 2 &&
        !(album.length == 1 && album.single is PhotoAttachment)) {
      return _buildGenericAttachment(
        ctx,
        album.isEmpty ? attachments.first : album.single,
      );
    }

    return PhotoBubble(
      ctx: ctx,
      media: album,
      hasContentAbove: hasContentAbove,
    );
  }

  Widget _buildGenericAttachment(
    BubbleContext ctx,
    MessageAttachment attachment,
  ) {
    switch (attachment.type) {
      case AttachmentType.video:
        return VideoBubble(ctx: ctx, video: attachment as VideoAttachment);
      case AttachmentType.file:
        return FileBubble(ctx: ctx, file: attachment as FileAttachment);
      case AttachmentType.sticker:
        return StickerBubble(ctx: ctx, sticker: attachment);
      case AttachmentType.location:
        return LocationBubble(
          ctx: ctx,
          location: attachment as LocationAttachment,
        );
      case AttachmentType.call:
        return CallBubble(ctx: ctx, call: attachment as CallAttachment);
      case AttachmentType.audio:
        return Padding(
          padding: _paddingFor(MessageType.voice, ctx.shape),
          child: _buildVoiceAttachment(ctx, attachment as AudioAttachment),
        );
      default:
        return Padding(
          padding: _paddingFor(MessageType.text, ctx.shape),
          child: _buildTextContent(ctx),
        );
    }
  }

  Widget _buildVoiceContent(BubbleContext ctx) {
    AudioAttachment? audio;
    final attaches = message.attachments;
    if (attaches != null && attaches.isNotEmpty) {
      for (final a in attaches) {
        if (a is AudioAttachment) {
          audio = a;
          break;
        }
      }
    }

    return _buildVoiceAttachment(ctx, audio);
  }

  Widget _buildVoiceAttachment(BubbleContext ctx, AudioAttachment? audio) {
    var duration = ((audio?.duration ?? 0) / 1000).round();
    var url = audio?.fileUrl ?? audio?.baseUrl ?? '';

    if (duration == 0 && url.isEmpty) {
      final payload = message.payload;
      final voice = payload?['voice'] as Map<String, dynamic>?;
      duration = ((voice?['duration'] as int? ?? 0) / 1000).round();
      url = voice?['url']?.toString() ?? '';
    }

    final cachedTranscription = TranscriptionCache.get(ctx.sourceMessageId);

    return VoiceMessageBubble(
      duration: duration,
      url: url,
      textColor: ctx.text,
      isMe: ctx.isMe,
      showsStatus: ctx.showsStatus,
      views: ctx.views,
      deleted: message.deleted,
      status: overrideStatus ?? message.status,
      otherReadTime: otherReadTime,
      time: message.time,
      showMeta: !ctx.metaInFooter,
      likelyForwarded: ctx.likelyForwarded,
      pinned: message.isPinned,
      pinnedForMe: message.isPinnedForMe,
      cs: ctx.cs,
      waveData: audio?.waveform,
      chatId: message.chatId,
      messageId: message.id,
      sourceChatId: ctx.sourceChatId,
      sourceMessageId: ctx.sourceMessageId,
      senderId: message.senderId,
      audioId: audio?.audioId,
      preloadedText: cachedTranscription?.text,
      uploadProgress: ctx.uploadProgress,
    );
  }
}

typedef _SelectionRequest = ({
  String id,
  Offset pos,
  MessageTextSelectionGranularity granularity,
  bool showHandles,
  bool suppressed,
});

class _MessageSelectionScope extends StatefulWidget {
  const _MessageSelectionScope({
    required this.messageId,
    required this.request,
    required this.drag,
    required this.controller,
    required this.shouldExitAt,
    required this.onExit,
    required this.child,
  });

  final String messageId;
  final ValueListenable<_SelectionRequest?> request;
  final ValueListenable<Offset?>? drag;
  final MessageTextSelectionController? controller;
  final bool Function(Offset globalPosition)? shouldExitAt;
  final void Function(String messageId)? onExit;
  final Widget child;

  @override
  State<_MessageSelectionScope> createState() => _MessageSelectionScopeState();
}

class _MessageSelectionScopeState extends State<_MessageSelectionScope> {
  final GlobalKey _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<_SelectionRequest?>(
      valueListenable: widget.request,
      builder: (context, req, content) {
        if (req == null || req.id != widget.messageId) return content!;
        return SelectableMessageText(
          key: ValueKey((req.id, req.pos, req.granularity, req.showHandles)),
          initialGlobalPosition: req.pos,
          granularity: req.granularity,
          showHandles: req.showHandles,
          suppressed: req.suppressed,
          shouldExitAt: widget.shouldExitAt,
          controller: widget.controller,
          dragPosition: widget.drag,
          onExit: () => widget.onExit?.call(widget.messageId),
          child: content!,
        );
      },
      child: KeyedSubtree(key: _contentKey, child: widget.child),
    );
  }
}
