import 'dart:io';
import 'dart:typed_data';

class Mp4Box {
  const Mp4Box(this.type, this.offset, this.size, this.headerSize);

  final String type;
  final int offset;
  final int size;
  final int headerSize;

  int get bodyStart => offset + headerSize;
  int get end => offset + size;
}

class Mp4Track {
  const Mp4Track({
    required this.handler,
    required this.codec,
    required this.hadEditList,
    required this.reordersFrames,
    this.width,
    this.height,
    this.avcProfile,
    this.avcLevel,
  });

  final String handler;
  final String codec;
  final bool hadEditList;
  final bool reordersFrames;
  final int? width;
  final int? height;
  final int? avcProfile;
  final int? avcLevel;

  @override
  String toString() {
    final parts = [
      '$handler $codec',
      if (width != null && height != null) '${width}x$height',
      if (avcProfile != null) 'profile=$avcProfile level=$avcLevel',
      if (reordersFrames) 'b-frames',
      if (hadEditList) 'edts',
    ];
    return parts.join(' ');
  }
}

class Mp4EditListReport {
  const Mp4EditListReport({
    required this.layout,
    required this.tracks,
    required this.stripped,
    required this.fileSize,
  });

  final List<String> layout;
  final List<Mp4Track> tracks;
  final int stripped;
  final int fileSize;

  bool get moovAfterMdat {
    final moov = layout.indexOf('moov');
    final mdat = layout.indexOf('mdat');
    return moov >= 0 && mdat >= 0 && moov > mdat;
  }

  @override
  String toString() =>
      '$fileSize B [${layout.join(' ')}] '
      'tracks: ${tracks.join('; ')} · edts removed: $stripped';
}

class Mp4EditList {
  static const int _maxMoovBytes = 32 << 20;
  static final Uint8List _free = Uint8List.fromList('free'.codeUnits);

  static Future<Mp4EditListReport?> strip(String path) async {
    final file = await File(path).open(mode: FileMode.append);
    try {
      final length = await file.length();
      final topLevel = await _readTopLevel(file, length);
      final moov = topLevel.where((b) => b.type == 'moov').firstOrNull;
      if (moov == null || moov.size > _maxMoovBytes) return null;
      await file.setPosition(moov.offset);
      final bytes = await file.read(moov.size);
      if (bytes.length != moov.size) return null;
      final scan = scanMoov(bytes, moov.offset);
      for (final offset in scan.editListOffsets) {
        await file.setPosition(offset + 4);
        await file.writeFrom(_free);
      }
      return Mp4EditListReport(
        layout: [for (final b in topLevel) b.type],
        tracks: scan.tracks,
        stripped: scan.editListOffsets.length,
        fileSize: length,
      );
    } finally {
      await file.close();
    }
  }

  static Future<List<Mp4Box>> _readTopLevel(
    RandomAccessFile file,
    int length,
  ) async {
    final boxes = <Mp4Box>[];
    var offset = 0;
    while (offset + 8 <= length) {
      await file.setPosition(offset);
      final header = await file.read(16);
      final box = parseHeader(header, 0, header.length, offset, length);
      if (box == null) break;
      boxes.add(box);
      offset = box.end;
    }
    return boxes;
  }

  static Mp4Box? parseHeader(
    Uint8List data,
    int at,
    int limit,
    int absoluteOffset,
    int containerEnd,
  ) {
    if (at + 8 > limit) return null;
    final view = ByteData.sublistView(data);
    var size = view.getUint32(at);
    final type = String.fromCharCodes(data, at + 4, at + 8);
    var headerSize = 8;
    if (size == 1) {
      if (at + 16 > limit) return null;
      size = view.getUint64(at + 8);
      headerSize = 16;
    } else if (size == 0) {
      size = containerEnd - absoluteOffset;
    }
    if (size < headerSize || absoluteOffset + size > containerEnd) return null;
    return Mp4Box(type, absoluteOffset, size, headerSize);
  }

  static List<Mp4Box> children(Uint8List data, int start, int end) {
    final boxes = <Mp4Box>[];
    var at = start;
    while (at + 8 <= end) {
      final box = parseHeader(data, at, end, at, end);
      if (box == null) break;
      boxes.add(box);
      at = box.end;
    }
    return boxes;
  }

  static MoovScan scanMoov(Uint8List moov, int moovOffset) {
    final root = parseHeader(moov, 0, moov.length, 0, moov.length);
    final editLists = <int>[];
    final tracks = <Mp4Track>[];
    if (root == null) return MoovScan(editLists, tracks);
    for (final trak in children(moov, root.bodyStart, root.end)) {
      if (trak.type != 'trak') continue;
      final parts = children(moov, trak.bodyStart, trak.end);
      final edts = parts.where((b) => b.type == 'edts').toList();
      editLists.addAll(edts.map((b) => moovOffset + b.offset));
      tracks.add(_describeTrack(moov, parts, hadEditList: edts.isNotEmpty));
    }
    return MoovScan(editLists, tracks);
  }

  static Mp4Track _describeTrack(
    Uint8List data,
    List<Mp4Box> trakParts, {
    required bool hadEditList,
  }) {
    final mdia = _child(data, trakParts, 'mdia');
    final mdiaParts = mdia == null
        ? const <Mp4Box>[]
        : children(data, mdia.bodyStart, mdia.end);
    final hdlr = _child(data, mdiaParts, 'hdlr');
    final handler = hdlr != null && hdlr.bodyStart + 12 <= hdlr.end
        ? String.fromCharCodes(data, hdlr.bodyStart + 8, hdlr.bodyStart + 12)
        : '?';
    final minf = _child(data, mdiaParts, 'minf');
    final stbl = minf == null
        ? null
        : _child(data, children(data, minf.bodyStart, minf.end), 'stbl');
    final stblParts = stbl == null
        ? const <Mp4Box>[]
        : children(data, stbl.bodyStart, stbl.end);
    final reorders = stblParts.any((b) => b.type == 'ctts');
    final stsd = _child(data, stblParts, 'stsd');
    final entry = stsd == null
        ? null
        : children(data, stsd.bodyStart + 8, stsd.end).firstOrNull;
    if (entry == null) {
      return Mp4Track(
        handler: handler,
        codec: '?',
        hadEditList: hadEditList,
        reordersFrames: reorders,
      );
    }
    int? width;
    int? height;
    int? profile;
    int? level;
    if (handler == 'vide' && entry.bodyStart + 78 <= entry.end) {
      final view = ByteData.sublistView(data);
      width = view.getUint16(entry.bodyStart + 24);
      height = view.getUint16(entry.bodyStart + 26);
      final avcC = children(
        data,
        entry.bodyStart + 78,
        entry.end,
      ).where((b) => b.type == 'avcC').firstOrNull;
      if (avcC != null && avcC.bodyStart + 4 <= avcC.end) {
        profile = data[avcC.bodyStart + 1];
        level = data[avcC.bodyStart + 3];
      }
    }
    return Mp4Track(
      handler: handler,
      codec: entry.type,
      hadEditList: hadEditList,
      reordersFrames: reorders,
      width: width,
      height: height,
      avcProfile: profile,
      avcLevel: level,
    );
  }

  static Mp4Box? _child(Uint8List data, List<Mp4Box> boxes, String type) =>
      boxes.where((b) => b.type == type).firstOrNull;
}

class MoovScan {
  const MoovScan(this.editListOffsets, this.tracks);

  final List<int> editListOffsets;
  final List<Mp4Track> tracks;
}
