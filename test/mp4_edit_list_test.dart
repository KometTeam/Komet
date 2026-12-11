import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/media/mp4_edit_list.dart';

Uint8List _box(String type, List<int> body) {
  final out = BytesBuilder();
  final header = ByteData(8)..setUint32(0, body.length + 8);
  out.add(header.buffer.asUint8List(0, 4));
  out.add(type.codeUnits);
  out.add(body);
  return out.toBytes();
}

Uint8List _largeBox(String type, List<int> body) {
  final header = ByteData(16)
    ..setUint32(0, 1)
    ..setUint64(8, body.length + 16);
  final bytes = header.buffer.asUint8List();
  bytes.setRange(4, 8, type.codeUnits);
  return Uint8List.fromList([...bytes, ...body]);
}

List<int> _concat(List<List<int>> parts) => [for (final p in parts) ...p];

Uint8List _fullBox(String type, List<int> body) =>
    _box(type, [0, 0, 0, 0, ...body]);

Uint8List _hdlr(String handler) =>
    _fullBox('hdlr', [0, 0, 0, 0, ...handler.codeUnits, ...List.filled(13, 0)]);

Uint8List _avc1({required int width, required int height}) {
  final entry = ByteData(78)
    ..setUint16(6, 1)
    ..setUint16(24, width)
    ..setUint16(26, height);
  final avcC = _box('avcC', [1, 100, 0, 30, 0xff]);
  return _box('avc1', [...entry.buffer.asUint8List(), ...avcC]);
}

Uint8List _trak({
  required String handler,
  required Uint8List sampleEntry,
  required bool editList,
  required bool ctts,
}) {
  final stbl = _box(
    'stbl',
    _concat([
      _fullBox('stsd', [0, 0, 0, 1, ...sampleEntry]),
      if (ctts) _fullBox('ctts', [0, 0, 0, 0]),
    ]),
  );
  return _box(
    'trak',
    _concat([
      _fullBox('tkhd', List.filled(80, 0)),
      if (editList) _box('edts', _fullBox('elst', [0, 0, 0, 0])),
      _box('mdia', _concat([_hdlr(handler), _box('minf', stbl)])),
    ]),
  );
}

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('mp4_edts'));
  tearDown(() async => dir.delete(recursive: true));

  Future<File> write(List<int> bytes) async {
    final file = File('${dir.path}/note.mp4');
    await file.writeAsBytes(bytes);
    return file;
  }

  test('removes edit lists from a moov written after mdat', () async {
    final mdatPayload = [...'xxedtsxx'.codeUnits, ...List.filled(70000, 7)];
    final moov = _box(
      'moov',
      _concat([
        _fullBox('mvhd', List.filled(96, 0)),
        _trak(
          handler: 'vide',
          sampleEntry: _avc1(width: 480, height: 480),
          editList: true,
          ctts: true,
        ),
        _trak(
          handler: 'soun',
          sampleEntry: _box('mp4a', List.filled(28, 0)),
          editList: true,
          ctts: false,
        ),
      ]),
    );
    final original = _concat([
      _box('ftyp', 'isom'.codeUnits),
      _box('mdat', mdatPayload),
      moov,
    ]);
    final file = await write(original);

    final report = await Mp4EditList.strip(file.path);

    expect(report, isNotNull);
    expect(report!.layout, ['ftyp', 'mdat', 'moov']);
    expect(report.moovAfterMdat, isTrue);
    expect(report.stripped, 2);
    final video = report.tracks.first;
    expect(video.handler, 'vide');
    expect(video.codec, 'avc1');
    expect((video.width, video.height), (480, 480));
    expect((video.avcProfile, video.avcLevel), (100, 30));
    expect(video.reordersFrames, isTrue);
    expect(report.tracks.last.handler, 'soun');
    expect(report.tracks.last.reordersFrames, isFalse);

    final after = await file.readAsBytes();
    expect(after.length, original.length);
    final text = String.fromCharCodes(after);
    expect('edts'.allMatches(text).length, 1);
    expect(text.indexOf('edts'), text.indexOf('xxedtsxx') + 2);
    expect(
      Mp4EditList.scanMoov(
        Uint8List.sublistView(after, original.length - moov.length),
        0,
      ).editListOffsets,
      isEmpty,
    );
  });

  test('leaves a file without edit lists untouched', () async {
    final original = _concat([
      _box('ftyp', 'isom'.codeUnits),
      _box(
        'moov',
        _trak(
          handler: 'vide',
          sampleEntry: _avc1(width: 720, height: 720),
          editList: false,
          ctts: false,
        ),
      ),
      _largeBox('mdat', List.filled(32, 1)),
    ]);
    final file = await write(original);

    final report = await Mp4EditList.strip(file.path);

    expect(report!.layout, ['ftyp', 'moov', 'mdat']);
    expect(report.moovAfterMdat, isFalse);
    expect(report.stripped, 0);
    expect(await file.readAsBytes(), original);
  });

  test('returns null when there is no moov', () async {
    final file = await write(_box('ftyp', 'isom'.codeUnits));
    expect(await Mp4EditList.strip(file.path), isNull);
  });
}
