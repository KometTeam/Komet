import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart' show SendFlags;
import 'package:komet/core/media/native_video_note_recorder.dart';
import 'package:komet/frontend/screens/chats/chat/video_note_controller.dart';

class _FakeRecorder extends NativeVideoNoteRecorder {
  _FakeRecorder(this.dir);

  final Directory dir;
  final starts = <int>[];
  final merges = <List<String>>[];
  var _segment = 0;
  var mergeFails = false;

  @override
  bool get isAvailable => true;

  @override
  Future<void> start() async => starts.add(_segment);

  @override
  Future<String?> stop() async {
    final file = File('${dir.path}/segment_${_segment++}.mp4')
      ..writeAsBytesSync([_segment]);
    return file.path;
  }

  @override
  Future<String?> merge(List<String> inputs, String output) async {
    merges.add(List.of(inputs));
    if (mergeFails) return null;
    File(output).writeAsBytesSync([
      for (final path in inputs) ...File(path).readAsBytesSync(),
    ]);
    return output;
  }

  @override
  Future<double> amplitude() async => 0.5;

  @override
  Future<bool> setTorch(bool on) async => false;

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _FakeRecorder recorder;
  late List<(String, int)> sent;
  late List<SendFlags> flagsSent;
  late VideoNoteController note;
  late bool mounted;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('komet-note-pause-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => dir.path,
        );
    recorder = _FakeRecorder(dir)..textureId = 7;
    sent = [];
    flagsSent = [];
    mounted = true;
    note = VideoNoteController(
      contextOf: () => throw StateError('no context'),
      isMounted: () => mounted,
      onRecorded: (file, ms, flags) async {
        sent.add((file.path, ms));
        flagsSent.add(flags);
      },
      formatElapsed: (ms) => '$ms',
      bottomInset: () => 0,
      recorder: recorder,
    );
  });

  tearDown(() async {
    note.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> recordFor(Duration duration) => Future<void>.delayed(duration);

  Future<void> lock() async {
    await note.start();
    note.handleDrag(const Offset(0, -200));
    expect(note.locked.value, isTrue);
  }

  test('a paused note continues into the same message', () async {
    await lock();
    await recordFor(const Duration(milliseconds: 500));

    await note.pause();
    expect(note.paused.value, isTrue);
    expect(note.isRecording.value, isTrue);
    expect(recorder.merges, isEmpty);

    await note.resume();
    expect(note.paused.value, isFalse);
    expect(recorder.starts, hasLength(2));
    await recordFor(const Duration(milliseconds: 500));

    await note.pause();
    expect(recorder.merges.single.map((p) => p.split('/').last), [
      'segment_0.mp4',
      'segment_1.mp4',
    ]);

    await note.stop(cancel: false);
    expect(recorder.merges, hasLength(1));
    expect(sent, hasLength(1));
    expect(File(sent.single.$1).readAsBytesSync(), [1, 2]);
    expect(sent.single.$2, greaterThanOrEqualTo(900));
    expect(File('${dir.path}/segment_0.mp4').existsSync(), isFalse);
    expect(File('${dir.path}/segment_1.mp4').existsSync(), isFalse);
  });

  test('deleting a paused note removes every piece', () async {
    await lock();
    await recordFor(const Duration(milliseconds: 300));
    await note.pause();
    await note.resume();
    await recordFor(const Duration(milliseconds: 300));
    await note.pause();

    await note.stop(cancel: true);

    expect(sent, isEmpty);
    expect(note.isRecording.value, isFalse);
    expect(
      dir.listSync().whereType<File>().where((f) => f.path.endsWith('.mp4')),
      isEmpty,
    );
  });

  test('a chosen duration goes to the request as is', () async {
    await lock();
    await recordFor(const Duration(milliseconds: 900));
    await note.pause();

    await note.stop(
      cancel: false,
      reportedMs: 1,
      flags: const SendFlags(isLive: true),
    );

    expect(sent.single.$2, 1);
    expect(flagsSent.single, const SendFlags(isLive: true));
  });

  test('a chosen duration does not skip the minimum length', () async {
    await lock();
    await note.stop(cancel: false, reportedMs: 60000);

    expect(sent, isEmpty);
  });

  test('pausing needs the recording to be locked first', () async {
    await note.start();
    await note.pause();
    expect(note.paused.value, isFalse);
    await note.stop(cancel: true);
  });

  for (final pausedFirst in [true, false]) {
    test('a failed merge keeps the note, paused first: $pausedFirst', () async {
      await lock();
      await recordFor(const Duration(milliseconds: 500));
      await note.pause();
      await note.resume();
      await recordFor(const Duration(milliseconds: 500));
      mounted = false;
      recorder.mergeFails = true;
      if (pausedFirst) await note.pause();

      await note.stop(cancel: false);

      expect(sent, isEmpty);
      expect(note.isRecording.value, isTrue);
      expect(note.paused.value, isTrue);
      expect(note.locked.value, isTrue);
      expect(File('${dir.path}/segment_0.mp4').existsSync(), isTrue);
      expect(File('${dir.path}/segment_1.mp4').existsSync(), isTrue);

      recorder.mergeFails = false;
      await note.stop(cancel: false);

      expect(File(sent.single.$1).readAsBytesSync(), [1, 2]);
      expect(sent.single.$2, inInclusiveRange(900, 2000));
      expect(File('${dir.path}/segment_0.mp4').existsSync(), isFalse);
    });
  }
}
