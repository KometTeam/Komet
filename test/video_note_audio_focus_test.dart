import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/media/video_audio.dart';
import 'package:video_player/video_player.dart';

const _size = Size(240, 240);

VideoPlayerValue _value({bool playing = false, double volume = 1}) =>
    VideoPlayerValue(
      duration: const Duration(seconds: 10),
      size: _size,
      isInitialized: true,
      isPlaying: playing,
      volume: volume,
    );

class _Note extends VideoPlayerController {
  _Note() : super.file(File('/synthetic/note.mp4'));

  int pauses = 0;

  @override
  Future<void> pause() async => pauses++;
}

void main() {
  late int requests;
  late int abandons;
  late VoidCallback? loss;
  late VideoNoteAudioFocus focus;
  late _Note note;

  setUp(() {
    requests = 0;
    abandons = 0;
    loss = null;
    focus = VideoNoteAudioFocus(
      request: (onLoss) async {
        requests++;
        loss = onLoss;
        return true;
      },
      abandon: () async => abandons++,
    );
    note = _Note();
    note.value = _value();
  });

  tearDown(() => focus.follow(null));

  test('a circle playing without sound leaves the music alone', () async {
    focus.follow(note);
    note.value = _value(playing: true, volume: 0);
    await pumpEventQueue();
    expect(requests, 0);
    expect(focus.held, isFalse);
  });

  test('a circle with sound takes focus once and gives it back on pause', () async {
    focus.follow(note);
    note.value = _value(playing: true);
    note.value = _value(playing: true).copyWith(
      position: const Duration(seconds: 1),
    );
    await pumpEventQueue();
    expect(requests, 1);
    expect(focus.held, isTrue);

    note.value = _value();
    await pumpEventQueue();
    expect(abandons, 1);
    expect(focus.held, isFalse);
  });

  test('closing the circle releases focus', () async {
    focus.follow(note);
    note.value = _value(playing: true);
    await pumpEventQueue();

    focus.follow(null);
    await pumpEventQueue();
    expect(abandons, 1);
    expect(focus.held, isFalse);
  });

  test('losing focus to another app drops the hold', () async {
    focus.follow(note);
    note.value = _value(playing: true);
    await pumpEventQueue();

    loss!();
    expect(focus.held, isFalse);
    expect(note.pauses, 1);
  });

  test('audible means playing with the volume up', () {
    expect(VideoNoteAudioFocus.audible(_value(playing: true)), isTrue);
    expect(
      VideoNoteAudioFocus.audible(_value(playing: true, volume: 0)),
      isFalse,
    );
    expect(VideoNoteAudioFocus.audible(_value()), isFalse);
  });
}
