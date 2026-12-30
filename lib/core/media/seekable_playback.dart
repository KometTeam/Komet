import 'package:flutter/foundation.dart';

abstract interface class SeekablePlayback {
  ValueListenable<bool> get playing;
  ValueListenable<double> get position;
  ValueListenable<double> get duration;
  bool get scrubbing;
  Future<void> seekTo(double seconds);
  void scrubStart();
  void scrubTo(double seconds);
  Future<void> scrubEnd();
}
