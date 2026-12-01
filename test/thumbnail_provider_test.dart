import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:komet/frontend/widgets/thumbnail_provider.dart';

Future<(int, int)> _decodeThumbnail(
  int width,
  int height, {
  BoxFit fit = BoxFit.cover,
}) async {
  final png = img.encodePng(img.Image(width: width, height: height));
  final provider = thumbnailProvider(MemoryImage(png), 144, fit: fit);
  final stream = provider.resolve(ImageConfiguration.empty);
  final frame = Completer<ImageInfo>();
  final listener = ImageStreamListener(
    (info, _) => frame.complete(info),
    onError: (error, stack) => frame.completeError(error, stack),
  );
  stream.addListener(listener);
  try {
    final info = await frame.future;
    final size = (info.image.width, info.image.height);
    info.dispose();
    return size;
  } finally {
    stream.removeListener(listener);
    await provider.evict();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a landscape thumbnail retains enough pixels for a square crop',
    () async {
      expect(await _decodeThumbnail(2000, 500), (576, 144));
    },
  );

  test('a portrait thumbnail preserves aspect ratio', () async {
    expect(await _decodeThumbnail(300, 400), (144, 192));
  });

  test('a tall thumbnail caps its long edge without stretching', () async {
    final (width, height) = await _decodeThumbnail(400, 4000);
    expect(height, 576);
    expect(width, closeTo(57.6, 1));
  });

  test('a thumbnail smaller than the target keeps its source size', () async {
    expect(await _decodeThumbnail(32, 48), (32, 48));
  });

  test('network thumbnails bound both dimensions of the disk cache', () {
    final provider = networkThumbnailProvider(
      'https://example.invalid/avatar',
      144,
    );
    final source =
        (provider as CoverThumbnail).source as CachedNetworkImageProvider;
    expect((source.maxWidth, source.maxHeight), (576, 576));
  });

  test(
    'contained sticker thumbnails keep both edges within the target',
    () async {
      expect(await _decodeThumbnail(400, 4000, fit: BoxFit.contain), (14, 144));
    },
  );
}
