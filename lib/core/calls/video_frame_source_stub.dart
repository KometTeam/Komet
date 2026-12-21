// LOCAL BUILD STUB - do not commit.
// Upstream's call_session.dart (since 7a68988) needs VideoFrameSource /
// VideoSourceFrame from KometTeam/flutter-webrtc, but the public fork
// (pinned 8fcca4e) doesn't have them yet. "Picture instead of camera"
// in calls is disabled in this build; delete this file and its import in
// call_session.dart once the pinned flutter-webrtc provides the real types.
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

class VideoSourceFrame {
  final Uint8List i420;
  final int durationMs;

  const VideoSourceFrame(this.i420, {required this.durationMs});
}

class VideoFrameSource {
  VideoFrameSource._();

  static Future<VideoFrameSource> create() async => throw UnsupportedError(
    'Picture-as-camera needs a newer flutter-webrtc (local stub build)',
  );

  MediaStream get stream => throw UnsupportedError('stub');
  MediaStreamTrack? get track => null;

  Future<void> setFrames(
    int width,
    int height,
    List<VideoSourceFrame> frames,
  ) async {}

  Future<void> dispose() async {}
}
