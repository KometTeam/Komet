import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

class BlurredBackdrop extends StatelessWidget {
  final ImageProvider? source;
  final Color fallback;

  const BlurredBackdrop({
    super.key,
    required this.source,
    required this.fallback,
  });

  static const double _blurSigma = 24;
  static const int _decodeWidth = 96;
  static const Color _shade = Color(0x33000000);
  static final ImageFilter _blur = ImageFilter.blur(
    sigmaX: _blurSigma,
    sigmaY: _blurSigma,
  );

  @override
  Widget build(BuildContext context) {
    final image = source;
    if (image == null) return ColoredBox(color: fallback);
    final base = image is ResizeImage ? image.imageProvider : image;
    return ColoredBox(
      color: fallback,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ImageFiltered(
            imageFilter: _blur,
            child: Image(
              image: ResizeImage(base, width: _decodeWidth),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.expand(),
            ),
          ),
          const ColoredBox(color: _shade),
        ],
      ),
    );
  }
}
