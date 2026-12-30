import 'dart:math' as math;
import 'dart:typed_data';

class RingbackCadence {
  const RingbackCadence({
    this.frequency = 425,
    this.on = const Duration(seconds: 1),
    this.off = const Duration(seconds: 4),
    this.sampleRate = 16000,
    this.amplitude = 0.35,
    this.fade = const Duration(milliseconds: 12),
  });

  final double frequency;
  final Duration on;
  final Duration off;
  final int sampleRate;
  final double amplitude;
  final Duration fade;

  int _samples(Duration d) => d.inMicroseconds * sampleRate ~/ 1000000;

  int get onSamples => _samples(on);

  int get periodSamples => _samples(on + off);
}

Uint8List ringbackWav([RingbackCadence cadence = const RingbackCadence()]) {
  const header = 44;
  final samples = cadence.periodSamples;
  final dataBytes = samples * 2;
  final bytes = ByteData(header + dataBytes);

  void ascii(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      bytes.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  bytes.setUint32(4, header - 8 + dataBytes, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 1, Endian.little);
  bytes.setUint32(24, cadence.sampleRate, Endian.little);
  bytes.setUint32(28, cadence.sampleRate * 2, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  bytes.setUint32(40, dataBytes, Endian.little);

  final toneSamples = cadence.onSamples;
  final fadeSamples = math.max(1, cadence._samples(cadence.fade));
  final step = 2 * math.pi * cadence.frequency / cadence.sampleRate;
  for (var i = 0; i < toneSamples; i++) {
    final edge = math.min(i, toneSamples - 1 - i);
    final envelope = edge >= fadeSamples ? 1.0 : edge / fadeSamples;
    final value = math.sin(step * i) * cadence.amplitude * envelope;
    bytes.setInt16(header + i * 2, (value * 32767).round(), Endian.little);
  }
  return bytes.buffer.asUint8List();
}
