import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

class CallImageFrame {
  const CallImageFrame(this.i420, this.durationMs);

  final Uint8List i420;
  final int durationMs;
}

class CallImageFrames {
  const CallImageFrames({
    required this.width,
    required this.height,
    required this.frames,
  });

  final int width;
  final int height;
  final List<CallImageFrame> frames;

  bool get animated => frames.length > 1;

  static const int maxSide = 640;
  static const int maxBytes = 48 * 1024 * 1024;
  static const int maxFileBytes = 32 * 1024 * 1024;
  static const int maxSourcePixels = 40 * 1000 * 1000;
  static const int maxDecodedBytes = 256 * 1024 * 1024;
  static const int minFrameMs = 20;
  static const int defaultFrameMs = 100;

  static Future<CallImageFrames> load(String path) =>
      compute(_decodeFile, path);

  static CallImageFrames decode(
    Uint8List bytes, {
    int decodedBudget = maxDecodedBytes,
  }) {
    if (bytes.length > maxFileBytes) {
      throw const FormatException('image file too large');
    }
    final decoder = img.findDecoderForData(bytes);
    final info = decoder?.startDecode(bytes);
    if (decoder == null ||
        info == null ||
        info.width <= 0 ||
        info.height <= 0) {
      throw const FormatException('unsupported image');
    }
    final pixels = info.width * info.height;
    if (pixels > maxSourcePixels) {
      throw const FormatException('image too large');
    }
    final frameCount = math.max(1, info.numFrames);
    final fitsWhole = pixels * 4 * frameCount <= decodedBudget;
    final decoded = decoder.decode(bytes, frame: fitsWhole ? null : 0);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw const FormatException('unsupported image');
    }
    final source = _upright(decoded);
    final scale = math.min(
      1.0,
      maxSide / math.max(source.width, source.height),
    );
    final width = _even(source.width * scale);
    final height = _even(source.height * scale);
    final frameBytes = i420Size(width, height);
    final cap = math.max(1, maxBytes ~/ frameBytes);
    final all = source.frames;
    final step = (all.length / cap).ceil().clamp(1, all.length);

    final frames = <CallImageFrame>[];
    for (var i = 0; i < all.length; i += step) {
      var duration = 0;
      for (var j = i; j < math.min(i + step, all.length); j++) {
        duration += _frameMs(all[j]);
      }
      final scaled = all[i].width == width && all[i].height == height
          ? all[i]
          : img.copyResize(
              all[i],
              width: width,
              height: height,
              interpolation: img.Interpolation.average,
            );
      frames.add(CallImageFrame(toI420(scaled), duration));
    }
    return CallImageFrames(width: width, height: height, frames: frames);
  }

  static int i420Size(int width, int height) {
    final chroma = ((width + 1) ~/ 2) * ((height + 1) ~/ 2);
    return width * height + 2 * chroma;
  }

  static Uint8List toI420(img.Image image) {
    final width = image.width;
    final height = image.height;
    final chromaWidth = (width + 1) ~/ 2;
    final chromaHeight = (height + 1) ~/ 2;
    final out = Uint8List(i420Size(width, height));
    final uOffset = width * height;
    final vOffset = uOffset + chromaWidth * chromaHeight;
    final rgba = image.convert(format: img.Format.uint8, numChannels: 4);
    final px = rgba.getBytes(order: img.ChannelOrder.rgba);

    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final p = (y * width + x) * 4;
        final a = px[p + 3];
        final r = _overBlack(px[p], a);
        final g = _overBlack(px[p + 1], a);
        final b = _overBlack(px[p + 2], a);
        out[y * width + x] = ((66 * r + 129 * g + 25 * b + 128) >> 8) + 16;
      }
    }

    for (var cy = 0; cy < chromaHeight; cy++) {
      for (var cx = 0; cx < chromaWidth; cx++) {
        var r = 0, g = 0, b = 0, n = 0;
        for (var dy = 0; dy < 2; dy++) {
          final y = cy * 2 + dy;
          if (y >= height) continue;
          for (var dx = 0; dx < 2; dx++) {
            final x = cx * 2 + dx;
            if (x >= width) continue;
            final p = (y * width + x) * 4;
            final a = px[p + 3];
            r += _overBlack(px[p], a);
            g += _overBlack(px[p + 1], a);
            b += _overBlack(px[p + 2], a);
            n++;
          }
        }
        r ~/= n;
        g ~/= n;
        b ~/= n;
        final i = cy * chromaWidth + cx;
        out[uOffset + i] = ((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128;
        out[vOffset + i] = ((112 * r - 94 * g - 18 * b + 128) >> 8) + 128;
      }
    }
    return out;
  }

  static CallImageFrames _decodeFile(String path) {
    final file = File(path);
    if (file.lengthSync() > maxFileBytes) {
      throw const FormatException('image file too large');
    }
    return decode(file.readAsBytesSync());
  }

  static img.Image _upright(img.Image image) {
    final ifd = image.exif.imageIfd;
    if (!ifd.hasOrientation || ifd.orientation == 1) return image;
    return img.bakeOrientation(image);
  }

  static int _overBlack(int channel, int alpha) =>
      alpha == 255 ? channel : channel * alpha ~/ 255;

  static int _even(double value) => math.max(2, value.round() & ~1);

  static int _frameMs(img.Image frame) {
    final ms = frame.frameDuration;
    return ms < minFrameMs ? defaultFrameMs : ms;
  }
}
