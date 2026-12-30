import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:opus_dart/opus_dart.dart';

import '../utils/logger.dart';
import 'ogg_page_writer.dart';

// #***! WAV в ogg/opus, в этом формате сервер берёт голосовые
/// Кодирует PCM в Ogg/Opus через libopus (FFI) на платформах, где у системы нет
/// своего Opus-энкодера (Windows). Сырые Opus-пакеты выдаёт [opus_dart], а
/// Ogg-контейнер (страницы, лейсинг, CRC32, OpusHead/OpusTags) собирается здесь.
///
/// Формат совпадает с тем, что шлёт оригинальный клиент: моно, 48000 Hz,
/// pre-skip 312, vendor «libopus unknown».
class OpusOggEncoder {
  static const int _sampleRate = 48000;
  static const int _channels = 1;
  // #***! preSkip 312 это задержка кодека, плеер обязан её знать
  static const int _preSkip = 312;
  // #***! кадр 20 мс при 48 кГц
  static const int _frameSamples = 960; // 20 мс @ 48 кГц
  // #***! serial произвольный, взяли Komt
  static const int _serial = 0x4b6f6d74; // 'Komt'
  static const String _vendor = 'libopus unknown';

  static bool _initialized = false;
  static bool _available = false;

  // #***! нативного кодека может не быть, тогда голосовые не пишутся
  /// Лениво загружает libopus и инициализирует opus_dart: на Windows —
  /// вендоренную `opus.dll` рядом с exe, на Android — через
  /// `opus_flutter_android`, на iOS/macOS — статически слинкованную
  /// `ogg_opus_player` (см. `-force_load` в ios/Podfile).
  /// Возвращает `false`, если кодек недоступен.
  static Future<bool> ensureAvailable() async {
    if (_initialized) return _available;
    _initialized = true;
    try {
      final DynamicLibrary lib;
      if (Platform.isIOS || Platform.isMacOS) {
        lib = DynamicLibrary.process();
      } else if (Platform.isWindows) {
        lib = DynamicLibrary.open('opus.dll');
      } else if (Platform.isAndroid) {
        lib = DynamicLibrary.open('libopus.so');
      } else if (Platform.isLinux) {
        lib = DynamicLibrary.open('libopus.so.0');
      } else {
        return false;
      }
      initOpus(lib as dynamic);
      _available = true;
    } catch (e) {
      logger.w('OpusOggEncoder: libopus недоступна: $e');
      _available = false;
    }
    return _available;
  }

  // #***! весь путь, WAV в PCM в пакеты опуса в Ogg
  /// Склеивает WAV-куски записи (16-bit PCM моно 48 кГц), оставляет долю
  /// [start]..[end] и кодирует её в Ogg/Opus в фоновом изоляте.
  /// Возвращает `null`, если кодек недоступен или WAV не распознан.
  static Future<({Uint8List ogg, int samples})?> encodeWavFiles(
    List<String> paths, {
    double start = 0,
    double end = 1,
  }) => compute(_encodeWavFilesJob, (paths, start, end));

  static Future<int?> writeTrimmedWav(
    List<String> paths,
    String target, {
    required double start,
    required double end,
  }) => compute(_writeTrimmedWavJob, (paths, target, start, end));

  static Future<({Uint8List ogg, int samples})?> _encodeWavFilesJob(
    (List<String>, double, double) job,
  ) async {
    final (paths, start, end) = job;
    final pcm = _readTrimmed(paths, start, end);
    if (pcm == null || pcm.isEmpty || !await ensureAvailable()) return null;
    try {
      return (ogg: _encodePcm(pcm), samples: pcm.length);
    } catch (e) {
      logger.w('OpusOggEncoder: ошибка кодирования: $e');
      return null;
    }
  }

  static int? _writeTrimmedWavJob((List<String>, String, double, double) job) {
    final (paths, target, start, end) = job;
    final pcm = _readTrimmed(paths, start, end);
    if (pcm == null) return null;
    try {
      File(target).writeAsBytesSync(wavFromPcm(pcm), flush: true);
      return pcm.length;
    } catch (e) {
      logger.w('OpusOggEncoder: не записал обрезанный WAV: $e');
      return null;
    }
  }

  static Int16List? _readTrimmed(List<String> paths, double start, double end) {
    if (paths.isEmpty) return null;
    try {
      final pcm = joinWavPcm([
        for (final path in paths) File(path).readAsBytesSync(),
      ]);
      return pcm == null ? null : cutPcm(pcm, start, end);
    } catch (e) {
      logger.w('OpusOggEncoder: не прочитал куски записи: $e');
      return null;
    }
  }

  static Int16List cutPcm(Int16List pcm, double start, double end) {
    if (start <= 0 && end >= 1) return pcm;
    final from = (start * pcm.length).round().clamp(0, pcm.length);
    final to = (end * pcm.length).round().clamp(from, pcm.length);
    return Int16List.sublistView(pcm, from, to);
  }

  static Uint8List _encodePcm(Int16List pcm) {
    final encoder = SimpleOpusEncoder(
      sampleRate: _sampleRate,
      channels: _channels,
      application: Application.audio,
    );
    final packets = <Uint8List>[];
    try {
      for (var off = 0; off < pcm.length; off += _frameSamples) {
        final end = off + _frameSamples;
        final Int16List frame;
        if (end <= pcm.length) {
          frame = Int16List.sublistView(pcm, off, end);
        } else {
          frame = Int16List(_frameSamples)
            ..setRange(0, pcm.length - off, pcm, off);
        }
        packets.add(encoder.encode(input: frame));
      }
    } finally {
      encoder.destroy();
    }
    return _buildOgg(packets, totalSamples: pcm.length);
  }

  // #***! первые две страницы обязательные, OpusHead и OpusTags
  static Uint8List _buildOgg(
    List<Uint8List> packets, {
    required int totalSamples,
  }) {
    final out = BytesBuilder();
    var seq = 0;

    out.add(
      _page(
        headerType: 0x02,
        granulePos: 0,
        seq: seq++,
        packets: [_opusHead()],
      ),
    );
    out.add(
      _page(
        headerType: 0x00,
        granulePos: 0,
        seq: seq++,
        packets: [_opusTags()],
      ),
    );

    var pagePackets = <Uint8List>[];
    var pageSegments = 0;
    var samples = 0;

    void flush({required bool last}) {
      final granule = last ? totalSamples + _preSkip : samples + _preSkip;
      out.add(
        _page(
          headerType: last ? 0x04 : 0x00,
          granulePos: granule,
          seq: seq++,
          packets: pagePackets,
        ),
      );
      pagePackets = <Uint8List>[];
      pageSegments = 0;
    }

    for (var i = 0; i < packets.length; i++) {
      final p = packets[i];
      final segs = (p.length ~/ 255) + 1;
      if (pagePackets.isNotEmpty && pageSegments + segs > 255) {
        flush(last: false);
      }
      pagePackets.add(p);
      pageSegments += segs;
      samples += _frameSamples;
    }
    flush(last: true);

    return out.toBytes();
  }

  // #***! заголовок с частотой каналами и preSkip
  static Uint8List _opusHead() {
    final b = BytesBuilder();
    b.add(_ascii('OpusHead'));
    final d = ByteData(11);
    d.setUint8(0, 1); // version
    d.setUint8(1, _channels);
    d.setUint16(2, _preSkip, Endian.little);
    d.setUint32(4, _sampleRate, Endian.little);
    d.setUint16(8, 0, Endian.little); // output gain
    d.setUint8(10, 0); // channel mapping family
    b.add(d.buffer.asUint8List());
    return b.toBytes();
  }

  static Uint8List _opusTags() {
    final vendor = _ascii(_vendor);
    final b = BytesBuilder();
    b.add(_ascii('OpusTags'));
    final len = ByteData(4)..setUint32(0, vendor.length, Endian.little);
    b.add(len.buffer.asUint8List());
    b.add(vendor);
    final count = ByteData(4)..setUint32(0, 0, Endian.little);
    b.add(count.buffer.asUint8List());
    return b.toBytes();
  }

  static Uint8List _page({
    required int headerType,
    required int granulePos,
    required int seq,
    required List<Uint8List> packets,
  }) => OggPageWriter.page(
    headerType: headerType,
    granulePos: granulePos,
    serial: _serial,
    sequence: seq,
    packets: packets,
  );

  static Uint8List _ascii(String s) => Uint8List.fromList(s.codeUnits);

  static const int samplesPerMs = _sampleRate ~/ 1000;

  static Uint8List wavFromPcm(Int16List pcm) {
    final bytes = pcm.length * 2;
    final out = ByteData(44 + bytes)
      ..setUint32(0, 0x46464952, Endian.little)
      ..setUint32(4, 36 + bytes, Endian.little)
      ..setUint32(8, 0x45564157, Endian.little)
      ..setUint32(12, 0x20746d66, Endian.little)
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, _channels, Endian.little)
      ..setUint32(24, _sampleRate, Endian.little)
      ..setUint32(28, _sampleRate * _channels * 2, Endian.little)
      ..setUint16(32, _channels * 2, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(36, 0x61746164, Endian.little)
      ..setUint32(40, bytes, Endian.little);
    if (Endian.host == Endian.little) {
      out.buffer
          .asUint8List(44, bytes)
          .setAll(0, pcm.buffer.asUint8List(pcm.offsetInBytes, bytes));
    } else {
      for (var i = 0; i < pcm.length; i++) {
        out.setInt16(44 + i * 2, pcm[i], Endian.little);
      }
    }
    return out.buffer.asUint8List();
  }

  static Int16List? joinWavPcm(List<Uint8List> wavs) {
    final parts = <Int16List>[];
    var total = 0;
    for (final wav in wavs) {
      final pcm = _pcmFromWav(wav);
      if (pcm == null) return null;
      parts.add(pcm);
      total += pcm.length;
    }
    if (parts.length == 1) return parts.single;
    final joined = Int16List(total);
    var at = 0;
    for (final part in parts) {
      joined.setAll(at, part);
      at += part.length;
    }
    return joined;
  }

  // #***! из WAV берём только PCM, остальные чанки мимо
  static Int16List? _pcmFromWav(Uint8List bytes) {
    if (bytes.length < 12) return null;
    if (String.fromCharCodes(bytes, 0, 4) != 'RIFF' ||
        String.fromCharCodes(bytes, 8, 12) != 'WAVE') {
      return null;
    }
    final bd = ByteData.sublistView(bytes);
    var off = 12;
    while (off + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes, off, off + 4);
      final size = bd.getUint32(off + 4, Endian.little);
      final body = off + 8;
      if (id == 'data') {
        final end = (body + size) <= bytes.length ? body + size : bytes.length;
        final n = (end - body) ~/ 2;
        final pcm = Int16List(n);
        if (Endian.host == Endian.little) {
          pcm.buffer.asUint8List().setRange(0, n * 2, bytes, body);
        } else {
          for (var i = 0; i < n; i++) {
            pcm[i] = bd.getInt16(body + i * 2, Endian.little);
          }
        }
        return pcm;
      }
      off = body + size + (size & 1);
    }
    return null;
  }
}
