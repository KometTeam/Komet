import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:komet/core/calls/call_image_frames.dart';

void main() {
  test('a still image becomes one even-sized I420 frame', () {
    final source = img.Image(width: 1281, height: 721);
    img.fill(source, color: img.ColorRgb8(255, 255, 255));
    final frames = CallImageFrames.decode(img.encodePng(source));

    expect(frames.animated, isFalse);
    expect(frames.width, CallImageFrames.maxSide);
    expect(frames.width.isEven && frames.height.isEven, isTrue);
    expect(
      frames.frames.single.i420.length,
      CallImageFrames.i420Size(frames.width, frames.height),
    );
  });

  test('a GIF keeps its frames and their durations', () {
    final gif = img.Image(width: 64, height: 48, numChannels: 3);
    img.fill(gif, color: img.ColorRgb8(255, 0, 0));
    gif.frameDuration = 70;
    final second = img.Image(width: 64, height: 48, numChannels: 3);
    img.fill(second, color: img.ColorRgb8(0, 0, 255));
    second.frameDuration = 250;
    gif.addFrame(second);

    final frames = CallImageFrames.decode(img.encodeGif(gif));

    expect(frames.width, 64);
    expect(frames.height, 48);
    expect(frames.frames.map((f) => f.durationMs), [70, 250]);
  });

  test('an animation too big to decode whole keeps only its first frame', () {
    final gif = img.Image(width: 64, height: 48, numChannels: 3);
    img.fill(gif, color: img.ColorRgb8(255, 0, 0));
    for (var i = 1; i < 3; i++) {
      final frame = img.Image(width: 64, height: 48, numChannels: 3);
      img.fill(frame, color: img.ColorRgb8(0, 0, i * 80));
      gif.addFrame(frame);
    }
    final bytes = img.encodeGif(gif);

    expect(CallImageFrames.decode(bytes).frames, hasLength(3));
    final limited = CallImageFrames.decode(
      bytes,
      decodedBudget: 64 * 48 * 4 * 2,
    );
    expect(limited.animated, isFalse);
    expect(limited.width, 64);
  });

  test('a file over the size limit is refused before decoding', () {
    expect(
      () => CallImageFrames.decode(Uint8List(CallImageFrames.maxFileBytes + 1)),
      throwsFormatException,
    );
  });

  test('colours convert to limited-range BT.601', () {
    final white = img.Image(width: 2, height: 2);
    img.fill(white, color: img.ColorRgb8(255, 255, 255));
    expect(CallImageFrames.toI420(white), [235, 235, 235, 235, 128, 128]);

    final black = img.Image(width: 2, height: 2);
    img.fill(black, color: img.ColorRgb8(0, 0, 0));
    expect(CallImageFrames.toI420(black), [16, 16, 16, 16, 128, 128]);
  });
}
