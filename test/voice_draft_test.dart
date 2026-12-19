import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/media/opus_ogg_encoder.dart';
import 'package:komet/frontend/screens/chats/chat/view/voice_draft.dart';
import 'package:komet/frontend/screens/chats/chat/voice_record_controller.dart';
import 'package:komet/l10n/app_localizations.dart';

Uint8List _wav(List<int> samples) {
  final data = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(i * 2, samples[i], Endian.little);
  }
  final body = data.buffer.asUint8List();
  final header = ByteData(44)
    ..setUint32(0, 0x46464952, Endian.little)
    ..setUint32(4, 36 + body.length, Endian.little)
    ..setUint32(8, 0x45564157, Endian.little)
    ..setUint32(12, 0x20746d66, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 48000, Endian.little)
    ..setUint32(28, 96000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x61746164, Endian.little)
    ..setUint32(40, body.length, Endian.little);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...body]);
}

VoiceRecordController _recorder() => VoiceRecordController(
  contextOf: () => throw StateError('no context'),
  isMounted: () => false,
  myId: () => 0,
  onRecorded: (File file, int durationMs, List<double> amps, _) async {},
);

Widget _host(VoiceRecordController rec) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(
        width: 320,
        height: 56,
        child: VoiceDraftStrip(recorder: rec, height: 44),
      ),
    ),
  ),
);

double _pillOpacity(WidgetTester tester) => tester
    .widgetList<Opacity>(find.byType(Opacity))
    .firstWhere((o) => o.child.runtimeType.toString() == '_DraftPill')
    .opacity;

void main() {
  test('paused segments are joined into one PCM stream in order', () {
    final joined = OpusOggEncoder.joinWavPcm([
      _wav([1, 2, 3]),
      _wav([4, 5]),
      _wav([6]),
    ]);
    expect(joined, [1, 2, 3, 4, 5, 6]);
  });

  test('a broken segment refuses the whole draft', () {
    expect(
      OpusOggEncoder.joinWavPcm([
        _wav([1]),
        Uint8List.fromList([1, 2, 3]),
      ]),
      isNull,
    );
  });

  test('the draft waveform fills the strip whatever the length', () {
    final short = VoiceDraftWavePainter.bucket([0.2, 0.9], 6);
    expect(short, [0.2, 0.2, 0.2, 0.9, 0.9, 0.9]);

    final long = VoiceDraftWavePainter.bucket([
      0.1,
      0.5,
      0.3,
      0.8,
      0.2,
      0.4,
    ], 3);
    expect(long, [0.5, 0.8, 0.4]);

    expect(VoiceDraftWavePainter.bucket(const [], 10), isEmpty);
  });

  testWidgets('the pause button flies into the middle of the waveform', (
    tester,
  ) async {
    final rec = _recorder();
    addTearDown(rec.dispose);
    rec.stage.takeOffFrom(const Rect.fromLTWH(300, 400, 44, 44));

    await tester.pumpWidget(_host(rec));
    expect(_pillOpacity(tester), 0);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(_pillOpacity(tester), 0);

    await tester.pumpAndSettle();
    expect(_pillOpacity(tester), 1);
    expect(find.text('0:00'), findsOneWidget);
    expect(rec.stage.land(), isNull);
  });

  testWidgets('without a takeoff the pill is shown at once', (tester) async {
    final rec = _recorder();
    addTearDown(rec.dispose);

    await tester.pumpWidget(_host(rec));
    expect(_pillOpacity(tester), 1);
  });

  _trimTests();
}

void _trimTests() {
  test('a trim of paused segments is written off the UI isolate', () async {
    final dir = await Directory.systemTemp.createTemp('komet-voice-trim-');
    addTearDown(() => dir.delete(recursive: true));
    final first = File('${dir.path}/a.wav')
      ..writeAsBytesSync(_wav(List.generate(60, (i) => i)));
    final second = File('${dir.path}/b.wav')
      ..writeAsBytesSync(_wav(List.generate(40, (i) => 60 + i)));
    final target = '${dir.path}/cut.wav';

    final samples = await OpusOggEncoder.writeTrimmedWav(
      [first.path, second.path],
      target,
      start: 0.5,
      end: 0.75,
    );

    expect(samples, 25);
    final written = OpusOggEncoder.joinWavPcm([File(target).readAsBytesSync()]);
    expect(written, List.generate(25, (i) => 50 + i));
  });

  test('a written WAV reads back sample for sample', () {
    final pcm = Int16List.fromList([0, 1, -1, 32767, -32768, 1234]);
    expect(OpusOggEncoder.joinWavPcm([OpusOggEncoder.wavFromPcm(pcm)]), pcm);
  });

  test('a trim keeps only the chosen samples and amplitudes', () {
    final pcm = Int16List.fromList(List.generate(100, (i) => i));
    final cut = OpusOggEncoder.cutPcm(pcm, 0.25, 0.5);
    expect(cut.first, 25);
    expect(cut.length, 25);

    final amps = VoiceRecordController.cutAmps(
      List.generate(10, (i) => i / 10),
      const VoiceTrim(0.2, 0.6),
    );
    expect(amps, [0.2, 0.3, 0.4, 0.5]);
    expect(VoiceRecordController.cutAmps(const [0.1, 0.2], VoiceTrim.full), [
      0.1,
      0.2,
    ]);
  });

  testWidgets('dragging the end handle trims the draft and scatters dust', (
    tester,
  ) async {
    final rec = _recorder();
    addTearDown(rec.dispose);
    rec.debugShowDraft(
      samples: 48000 * 6,
      amps: List.generate(80, (i) => (i % 7) / 7),
    );

    await tester.pumpWidget(_host(rec));
    expect(rec.trim.value, VoiceTrim.full);
    expect(find.text('0:06'), findsOneWidget);

    await tester.drag(
      find.byKey(const ValueKey('trim-end')),
      const Offset(-120, 0),
    );
    await tester.pump(const Duration(milliseconds: 16));
    final trimmed = rec.trim.value;
    expect(trimmed.start, 0);
    expect(trimmed.end, lessThan(0.7));
    expect(trimmed.end, greaterThan(0.3));
    expect(find.text('0:0${(6 * trimmed.end).floor()}'), findsOneWidget);

    await tester.pumpAndSettle();
  });

  testWidgets('a handle cannot squeeze the draft below the minimum', (
    tester,
  ) async {
    final rec = _recorder();
    addTearDown(rec.dispose);
    rec.debugShowDraft(samples: 48000 * 6, amps: const [0.5, 0.4]);

    await tester.pumpWidget(_host(rec));
    await tester.drag(
      find.byKey(const ValueKey('trim-start')),
      const Offset(400, 0),
    );
    await tester.pumpAndSettle();
    final trim = rec.trim.value;
    expect(trim.end, 1);
    expect(trim.start, lessThan(1));
    expect(trim.span, greaterThan(0.2));
  });

  testWidgets('hovering the strip makes the pill translucent', (tester) async {
    final rec = _recorder();
    addTearDown(rec.dispose);
    rec.debugShowDraft(samples: 48000 * 3, amps: const [0.5]);

    await tester.pumpWidget(_host(rec));
    double pill() => tester
        .widget<AnimatedOpacity>(find.byKey(const ValueKey('voice-draft-pill')))
        .opacity;
    expect(pill(), 1);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(VoiceDraftStrip)));
    await tester.pump();
    expect(pill(), lessThan(0.5));

    await mouse.moveTo(const Offset(1, 1));
    await tester.pump();
    expect(pill(), 1);
  });
}
