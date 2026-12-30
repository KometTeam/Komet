import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'text_format.dart';

class MessagePart {
  const MessagePart({
    required this.text,
    required this.elements,
    required this.end,
  });

  final String text;
  final List<Map<String, dynamic>> elements;
  final int end;
}

class MessagePartLimit {
  const MessagePartLimit({this.maxLength, this.maxBytes});

  final int? maxLength;
  final int? maxBytes;

  int reach(String text, int start, int end) {
    final cap = [?maxLength, ?maxBytes].fold(end - start, math.min);
    final windowEnd = math.min(end, start + cap + 2);
    final window = text.substring(start, windowEnd);
    final fitting = _fitting(window.characters);
    if (fitting > 0) return start + fitting;
    final runes = window.runes.map(String.fromCharCode);
    return start + math.max(_fitting(runes), runes.first.length);
  }

  int _fitting(Iterable<String> pieces) {
    var length = 0;
    var bytes = 0;
    for (final piece in pieces) {
      final nextLength = length + piece.length;
      if (nextLength > (maxLength ?? nextLength)) break;
      if (maxBytes case final max?) {
        bytes += utf8.encode(piece).length;
        if (bytes > max) break;
      }
      length = nextLength;
    }
    return length;
  }
}

final Set<String> _wholeElements = {
  textFormatToServer(TextFormat.animoji),
  textFormatToServer(TextFormat.userMention),
  textFormatToServer(TextFormat.link),
};

final RegExp _sentenceEnd = RegExp(r'[.!?…][)\]»”"]*$');

List<MessagePart> splitMessage(
  String text,
  List<Map<String, dynamic>> elements,
  MessagePartLimit limit,
) {
  final end = text.trimRight().length;
  final whole = [
    for (final element in elements)
      if (_wholeElements.contains(element['type'])) element,
  ];
  final parts = <MessagePart>[];
  var start = _skipSpaces(text, 0, end);
  while (start < end) {
    final cut = _cutAfter(text, start, end, whole, limit);
    final partEnd = start + text.substring(start, cut).trimRight().length;
    parts.add(
      MessagePart(
        text: text.substring(start, partEnd),
        elements: sliceElements(elements, start, partEnd),
        end: cut,
      ),
    );
    start = _skipSpaces(text, cut, end);
  }
  return parts;
}

List<Map<String, dynamic>> sliceElements(
  List<Map<String, dynamic>> elements,
  int start,
  int end,
) {
  final result = <Map<String, dynamic>>[];
  for (final element in elements) {
    final from = element['from'] as int;
    final to = math.min(from + (element['length'] as int), end) - start;
    final shifted = math.max(from - start, 0);
    if (to <= shifted) continue;
    result.add({...element, 'from': shifted, 'length': to - shifted});
  }
  return result;
}

int _cutAfter(
  String text,
  int start,
  int end,
  List<Map<String, dynamic>> whole,
  MessagePartLimit limit,
) {
  final reach = limit.reach(text, start, end);
  if (reach >= end) return end;
  return _outsideElements(_breakBefore(text, start, reach), start, whole);
}

int _breakBefore(String text, int start, int reach) {
  final middle = start + (reach - start) ~/ 2;
  int? line;
  int? sentence;
  int? word;
  for (var at = reach; at > start; at--) {
    if (!_isSpace(text, at)) continue;
    word ??= at;
    if (at < middle) break;
    if (text[at] == '\n') {
      if (_startsParagraph(text, at)) return at;
      line ??= at;
    } else if (sentence == null &&
        _sentenceEnd.hasMatch(text.substring(math.max(start, at - 4), at))) {
      sentence = at;
    }
  }
  return line ?? sentence ?? word ?? reach;
}

int _outsideElements(int cut, int start, List<Map<String, dynamic>> whole) {
  var result = cut;
  var moved = true;
  while (moved) {
    moved = false;
    for (final element in whole) {
      final from = element['from'] as int;
      final to = from + (element['length'] as int);
      if (from > start && from < result && result < to) {
        result = from;
        moved = true;
      }
    }
  }
  return result;
}

bool _startsParagraph(String text, int at) {
  var breaks = 0;
  for (var i = at; i < text.length && _isSpace(text, i); i++) {
    if (text[i] == '\n' && ++breaks == 2) return true;
  }
  return false;
}

int _skipSpaces(String text, int start, int end) {
  var at = start;
  while (at < end && _isSpace(text, at)) {
    at++;
  }
  return at;
}

bool _isSpace(String text, int at) => text[at].trim().isEmpty;
