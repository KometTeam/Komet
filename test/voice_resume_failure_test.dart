import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/media/opus_ogg_encoder.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/frontend/screens/chats/chat/voice_record_controller.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:record/record.dart';

const int _second = 1000 * OpusOggEncoder.samplesPerMs;

class _SyntheticPaths extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPaths(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getTemporaryPath() async => path;
}

class _FakeRecorder implements AudioRecorder {
  bool busy = false;
  String? _path;

  @override
  Future<bool> hasPermission({bool request = true}) async => true;

  @override
  Future<bool> isEncoderSupported(AudioEncoder encoder) async => true;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    if (busy) throw StateError('busy');
    File(path).writeAsBytesSync([1, 2, 3]);
    _path = path;
  }

  @override
  Future<String?> stop() async => _path;

  @override
  Stream<Amplitude> onAmplitudeChanged(Duration interval) =>
      const Stream.empty();

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File segment;
  late _FakeRecorder recorder;
  late VoiceRecordController voice;

  List<String> files() => [
    for (final file in dir.listSync().whereType<File>())
      if (file.path.endsWith('.wav')) file.uri.pathSegments.last,
  ];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('komet-voice-resume-');
    final previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SyntheticPaths(dir.path);
    await AppDatabase.init();
    segment = File('${dir.path}/segment.wav')
      ..writeAsBytesSync(OpusOggEncoder.wavFromPcm(Int16List(_second * 2)));
    recorder = _FakeRecorder();
    voice = VoiceRecordController(
      contextOf: () => throw StateError('no context'),
      isMounted: () => true,
      myId: () => 101,
      onRecorded: (_, _, _, _) async {},
      recorder: recorder,
    );
    addTearDown(() async {
      voice.dispose();
      await AppDatabase.close();
      PathProviderPlatform.instance = previous;
      await dir.delete(recursive: true);
    });
  });

  void showDraft({int? maxMs}) => voice.debugShowDraft(
    samples: _second * 2,
    amps: List.filled(20, 0.5),
    segments: [segment.path],
    directory: dir.path,
    maxMs: maxMs,
  );

  const half = VoiceTrim(0, 0.5);

  test('a trim survives a recording that could not continue', () async {
    showDraft();
    voice.setTrim(half);
    recorder.busy = true;

    await expectLater(voice.resume(), throwsStateError);

    expect(voice.paused.value, isTrue);
    expect(voice.trim.value, half);
    expect(voice.elapsedMs.value, 2000);
    expect(files(), ['segment.wav']);
  });

  test('a trim survives the length limit', () async {
    showDraft(maxMs: 900);
    voice.setTrim(half);

    await expectLater(voice.resume(), throwsStateError);

    expect(voice.paused.value, isTrue);
    expect(voice.trim.value, half);
    expect(files(), ['segment.wav']);
  });

  test('a trim that frees room lets the recording go on', () async {
    showDraft(maxMs: 1500);
    voice.setTrim(half);

    await voice.resume();

    expect(voice.paused.value, isFalse);
    expect(voice.trim.value, VoiceTrim.full);
    expect(voice.elapsedMs.value, inInclusiveRange(1000, 1200));
    expect(files(), isNot(contains('segment.wav')));
  });

  test('a pause that could not be encoded keeps the time', () async {
    if (!await OpusOggEncoder.ensureAvailable()) {
      markTestSkipped('libopus is not available');
      return;
    }
    await voice.start();
    expect(voice.isRecording.value, isTrue);
    voice.handleDrag(const Offset(0, -200));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await expectLater(voice.pause(), throwsStateError);
    expect(voice.paused.value, isTrue);

    await voice.resume();
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(voice.elapsedMs.value, greaterThanOrEqualTo(600));
  });
}
