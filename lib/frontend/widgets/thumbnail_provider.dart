import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:octo_image/octo_image.dart';

const _maxCoverAspectRatio = 4;

typedef CoverThumbnailKey<T extends Object> = ({T coverSource, int side});

class CoverThumbnail<T extends Object>
    extends ImageProvider<CoverThumbnailKey<T>> {
  const CoverThumbnail(this.source, this.size) : assert(size > 0);

  final ImageProvider<T> source;
  final int size;

  @override
  Future<CoverThumbnailKey<T>> obtainKey(ImageConfiguration configuration) =>
      source
          .obtainKey(configuration)
          .then((key) => (coverSource: key, side: size));

  @override
  ImageStreamCompleter loadImage(
    CoverThumbnailKey<T> key,
    ImageDecoderCallback decode,
  ) {
    final stream = source.loadImage(
      key.coverSource,
      (buffer, {getTargetSize}) => decode(buffer, getTargetSize: _targetSize),
    );
    stream.addEphemeralErrorListener((_, _) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
    });
    return stream;
  }

  ui.TargetImageSize _targetSize(int width, int height) {
    final shortSide = math.min(width, height);
    final longSide = math.max(width, height);
    final scale = math.min(
      1.0,
      math.min(size / shortSide, size * _maxCoverAspectRatio / longSide),
    );
    return ui.TargetImageSize(
      width: math.max(1, (width * scale).round()),
      height: math.max(1, (height * scale).round()),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CoverThumbnail<T> &&
      source == other.source &&
      size == other.size;

  @override
  int get hashCode => Object.hash(source, size);
}

ImageProvider thumbnailProvider(
  ImageProvider source,
  int size, {
  BoxFit fit = BoxFit.cover,
}) {
  assert(fit == BoxFit.cover || fit == BoxFit.contain);
  if (fit == BoxFit.contain) {
    return ResizeImage(
      source,
      width: size,
      height: size,
      policy: ResizeImagePolicy.fit,
    );
  }
  return CoverThumbnail(source, size);
}

ImageProvider networkThumbnailProvider(String url, int size) {
  final diskSize = size * _maxCoverAspectRatio;
  return thumbnailProvider(
    CachedNetworkImageProvider(url, maxWidth: diskSize, maxHeight: diskSize),
    size,
  );
}

class NetworkThumbnail extends StatelessWidget {
  const NetworkThumbnail({
    super.key,
    required this.url,
    required this.size,
    required this.errorBuilder,
    this.placeholderBuilder,
    this.fit = BoxFit.cover,
    this.gaplessPlayback = false,
    this.fadeInDuration = const Duration(milliseconds: 500),
    this.fadeOutDuration = const Duration(milliseconds: 1000),
  });

  final String url;
  final int size;
  final BoxFit fit;
  final ImageErrorWidgetBuilder errorBuilder;
  final WidgetBuilder? placeholderBuilder;
  final bool gaplessPlayback;
  final Duration fadeInDuration;
  final Duration fadeOutDuration;

  @override
  Widget build(BuildContext context) => OctoImage(
    image: thumbnailProvider(CachedNetworkImageProvider(url), size, fit: fit),
    fit: fit,
    placeholderBuilder: placeholderBuilder ?? (_) => Container(),
    errorBuilder: errorBuilder,
    gaplessPlayback: gaplessPlayback,
    fadeInDuration: fadeInDuration,
    fadeOutDuration: fadeOutDuration,
  );
}
