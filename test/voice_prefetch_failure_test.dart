import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/media/voice_audio_controller.dart';
import 'package:komet/core/utils/media_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('komet-voice-prefetch-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => temp.path,
        );
    MediaCache.resetForTesting();
  });

  tearDown(() async {
    MediaCache.resetForTesting();
    await temp.delete(recursive: true);
  });

  VoiceAudioController uploading() => VoiceAudioController(
    cacheName: 'synthetic-upload.ogg',
    resolveUrl: () async => '',
    fallbackDuration: const Duration(seconds: 2),
  );

  test(
    'a background prefetch of a voice still uploading stays silent',
    () async {
      final audio = uploading();
      addTearDown(audio.dispose);

      await audio.prefetch();

      expect(audio.failure.value, VoiceAudioFailure.none);
    },
  );

  test('pressing play on audio that cannot load still reports it', () async {
    final audio = uploading();
    addTearDown(audio.dispose);

    await audio.play();

    expect(audio.failure.value, VoiceAudioFailure.download);
  });

  test('a sent recording adopted into the cache needs no download', () async {
    final recording = File('${temp.path}/synthetic_recording.ogg')
      ..writeAsBytesSync(List.filled(64, 7));

    final adopted = await MediaCache.adopt('4242.ogg', recording);

    expect(adopted, isNotNull);
    expect(await adopted!.readAsBytes(), List.filled(64, 7));
    expect(await MediaCache.existing('4242.ogg'), isNotNull);
    expect(MediaCache.presence('4242.ogg').value, isTrue);
    expect(
      temp.listSync(recursive: true).where((f) => f.path.endsWith('.part')),
      isEmpty,
    );
  });
}
