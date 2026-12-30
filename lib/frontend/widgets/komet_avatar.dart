import 'package:flutter/material.dart';
import 'package:komet/frontend/widgets/thumbnail_provider.dart';

import '../../core/config/app_spectrum_background.dart';
import 'avatar_palette.dart';
import 'local_avatar_builder.dart';
import 'spectrum_tint.dart';

class KometAvatar extends StatefulWidget {
  final String name;
  final String? imageUrl;
  final double size;
  final double? fontSize;
  final bool fadeIn;
  final int? userId;
  final int? colorId;

  const KometAvatar({
    super.key,
    required this.name,
    required this.size,
    this.imageUrl,
    this.fontSize,
    this.fadeIn = true,
    this.userId,
    this.colorId,
  });

  static const _fadeInDuration = Duration(milliseconds: 500);
  static const _fadeOutDuration = Duration(milliseconds: 1000);
  static const _decodeSteps = [48, 96, 144, 192, 288, 384, 576, 768, 1152];

  static int decodeSizeFor(double size) {
    final wanted = (size * 3).round();
    for (final step in _decodeSteps) {
      if (step >= wanted) return step;
    }
    return wanted;
  }

  @override
  State<KometAvatar> createState() => _KometAvatarState();
}

class _KometAvatarState extends State<KometAvatar>
    implements SpectrumTintSource {
  Color _background = const Color(0xFF000000);
  bool _registered = false;
  int _decodeSize = 0;
  bool _keepPrevious = false;

  @override
  void initState() {
    super.initState();
    AppSpectrumBackground.current.addListener(_syncRegistration);
    _syncRegistration();
    _decodeSize = KometAvatar.decodeSizeFor(widget.size);
  }

  @override
  void didUpdateWidget(KometAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wanted = KometAvatar.decodeSizeFor(widget.size);
    final sameImage =
        oldWidget.imageUrl == widget.imageUrl &&
        oldWidget.userId == widget.userId;
    if (!sameImage) {
      _decodeSize = wanted;
      _keepPrevious = false;
    } else if (wanted > _decodeSize) {
      _decodeSize = wanted;
      _keepPrevious = true;
    }
  }

  @override
  void dispose() {
    AppSpectrumBackground.current.removeListener(_syncRegistration);
    if (_registered) SpectrumTintRegistry.instance.unregister(this);
    super.dispose();
  }

  void _syncRegistration() {
    final shouldRegister = AppSpectrumBackground.isEnabled;
    if (shouldRegister == _registered) return;
    _registered = shouldRegister;
    if (shouldRegister) {
      SpectrumTintRegistry.instance.register(this);
    } else {
      SpectrumTintRegistry.instance.unregister(this);
    }
  }

  @override
  BuildContext? get tintContext => mounted ? context : null;

  @override
  String? get tintImageUrl => widget.imageUrl;

  @override
  Color get tintFallbackColor => _background;

  @override
  double get tintWeight => widget.size;

  @override
  Widget build(BuildContext context) {
    final colorId = widget.colorId ?? widget.userId;
    _background = AvatarPalette.colorFor(
      colorId,
      widget.name,
      accent: AvatarPalette.accentOf(context),
    );
    final placeholder = LetterAvatarFill(
      name: widget.name,
      colorId: colorId,
      fontSize: widget.fontSize ?? widget.size * 0.4,
    );
    final url = widget.imageUrl;
    final cache = _decodeSize;
    final remote = (url != null && url.isNotEmpty)
        ? NetworkThumbnail(
            url: url,
            size: cache,
            gaplessPlayback: _keepPrevious,
            fadeInDuration: widget.fadeIn
                ? KometAvatar._fadeInDuration
                : Duration.zero,
            fadeOutDuration: widget.fadeIn
                ? KometAvatar._fadeOutDuration
                : Duration.zero,
            errorBuilder: (_, _, _) => placeholder,
          )
        : placeholder;
    return Container(
      width: widget.size,
      height: widget.size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
      ),
      child: LocalAvatarBuilder(
        userId: widget.userId ?? 0,
        builder: (context, local) => local == null
            ? remote
            : Image(
                image: thumbnailProvider(local, cache),
                fit: BoxFit.cover,
                gaplessPlayback: _keepPrevious,
                errorBuilder: (_, _, _) => remote,
              ),
      ),
    );
  }
}
