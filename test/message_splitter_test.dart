import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/utils/message_splitter.dart';

const String _family = '👨\u{200D}👩\u{200D}👧';

List<String> _texts(String text, MessagePartLimit limit) => [
  for (final part in splitMessage(text, const [], limit)) part.text,
];

Map<String, dynamic> _element(String type, int from, int length) => {
  'type': type,
  'from': from,
  'length': length,
};

void main() {
  const ten = MessagePartLimit(maxLength: 10);

  test('text within the limit stays one trimmed message', () {
    expect(_texts('  abcdefghij \n', ten), ['abcdefghij']);
    expect(_texts('a' * 9000, const MessagePartLimit()), ['a' * 9000]);
    expect(_texts(' \n ', ten), isEmpty);
    expect(_texts('', ten), isEmpty);
  });

  test('words move to the next message whole', () {
    expect(_texts('aaaa bbbb cccc dddd', ten), ['aaaa bbbb', 'cccc dddd']);
    expect(_texts('aaaaa bbbb cccc', ten), ['aaaaa bbbb', 'cccc']);
    expect(_texts('ab cdefghijkl', ten), ['ab', 'cdefghijkl']);
  });

  test('a paragraph beats a line, a line a sentence, a sentence a word', () {
    const limit = MessagePartLimit(maxLength: 20);
    expect(_texts('aaaa bbbb cc\n\ndd\nee. ff gg', limit), [
      'aaaa bbbb cc',
      'dd\nee. ff gg',
    ]);
    expect(_texts('aaaa bbbb cc\ndd. ee ffff gggg', limit), [
      'aaaa bbbb cc',
      'dd. ee ffff gggg',
    ]);
    expect(_texts('aaaa bbbb cc. dd ee ffff gggg', limit), [
      'aaaa bbbb cc.',
      'dd ee ffff gggg',
    ]);
  });

  test('an early line break does not leave a tiny message', () {
    expect(_texts('a\nbbb ccc ddd', ten), ['a\nbbb ccc', 'ddd']);
  });

  test('a word longer than the limit is cut and nothing is lost', () {
    final text = [
      for (var i = 0; i < 47; i++) String.fromCharCode(97 + i % 26),
    ].join();
    final parts = _texts(text, ten);
    expect(parts.map((part) => part.length), [10, 10, 10, 10, 7]);
    expect(parts.join(), text);
  });

  test('a composed emoji is never cut', () {
    expect(_texts(_family * 3, ten), [_family, _family, _family]);
  });

  test('a symbol longer than the limit still makes progress', () {
    final parts = _texts(_family, const MessagePartLimit(maxLength: 3));
    expect(parts.join(), _family);
    expect(_texts('😀😁', const MessagePartLimit(maxLength: 1)), ['😀', '😁']);
  });

  test('a byte limit counts UTF-8', () {
    const limit = MessagePartLimit(maxBytes: 414);
    final text = List.filled(200, 'слово').join(' ');
    final parts = _texts(text, limit);
    expect(parts.length, greaterThan(1));
    for (final part in parts) {
      expect(utf8.encode(part).length, lessThanOrEqualTo(414));
    }
    expect(parts.join(' '), text);
  });

  test('every character survives in order', () {
    final text = [
      for (var i = 0; i < 400; i++) 'слово$i${i % 7 == 0 ? '.\n\n' : ' '}',
    ].join();
    final parts = _texts(text, const MessagePartLimit(maxLength: 97));
    String squeeze(String value) => value.replaceAll(RegExp(r'\s'), '');
    expect(squeeze(parts.join()), squeeze(text));
    expect(parts.every((part) => part.characters.length <= 97), isTrue);
  });

  test('formatting is shared between the messages it covers', () {
    final parts = splitMessage('  aaaa bbbb cccc dddd', [
      _element('STRONG', 7, 9),
    ], ten);
    expect(parts.map((part) => part.text), ['aaaa bbbb', 'cccc dddd']);
    expect(parts.first.elements, [_element('STRONG', 5, 4)]);
    expect(parts.last.elements, [_element('STRONG', 0, 4)]);
  });

  test('a mention and an animoji move whole', () {
    final parts = splitMessage('aaaa Ann Lee bbbb', [
      {..._element('USER_MENTION', 5, 7), 'entityId': 7},
    ], ten);
    expect(parts.map((part) => part.text), ['aaaa', 'Ann Lee', 'bbbb']);
    expect(parts[1].elements, [
      {..._element('USER_MENTION', 0, 7), 'entityId': 7},
    ]);

    final animoji = splitMessage('aaaaaaaaa😀b', [
      _element('ANIMOJI', 9, 2),
    ], ten);
    expect(animoji.map((part) => part.text), ['aaaaaaaaa', '😀b']);
    expect(animoji.last.elements, [_element('ANIMOJI', 0, 2)]);
  });

  test('a link longer than the limit is still split', () {
    final parts = splitMessage('see abcdefghijklmno', [
      _element('LINK', 4, 15),
    ], ten);
    expect(parts.map((part) => part.text), ['see', 'abcdefghij', 'klmno']);
    expect(parts.last.elements, [_element('LINK', 0, 5)]);
  });

  test('each part knows where it ended', () {
    const text = '  aaaa bbbb cccc dddd';
    final parts = splitMessage(text, const [], ten);
    expect(text.substring(parts.first.end).trim(), 'cccc dddd');
    expect(parts.last.end, text.length);
  });
}
