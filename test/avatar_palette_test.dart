import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:komet/frontend/widgets/avatar_palette.dart';
import 'package:komet/frontend/widgets/komet_avatar.dart';

LinearGradient _gradientUnder(WidgetTester tester, Finder letter) {
  final box = tester.widget<DecoratedBox>(
    find.ancestor(of: letter, matching: find.byType(DecoratedBox)).first,
  );
  return (box.decoration as BoxDecoration).gradient! as LinearGradient;
}

double _hueGap(double a, double b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

Hct _hct(Color color) => Hct.fromInt(color.toARGB32());

void main() {
  test('the color follows the id and wraps around the palette', () {
    final count = AvatarPalette.gradients.length;
    expect(AvatarPalette.indexFor(3, 'Synthetic'), 3);
    expect(AvatarPalette.indexFor(3 + count, 'Other name'), 3);
    expect(AvatarPalette.indexFor(-(count + 2), 'Synthetic'), 2);
  });

  test('without an id the name picks a stable color', () {
    final first = AvatarPalette.indexFor(null, 'Synthetic Person');
    expect(AvatarPalette.indexFor(0, 'Synthetic Person'), first);
    expect(AvatarPalette.indexFor(null, 'Synthetic Person'), first);
    final spread = {
      for (final name in ['Anna', 'Boris', 'Clara', 'Dmitry', 'Elena', 'Fedor'])
        AvatarPalette.indexFor(null, name),
    };
    expect(spread.length, greaterThan(1));
  });

  test('a dialog takes the peer id, other chats their own id', () {
    expect(
      AvatarPalette.chatColorId(
        chatId: 0x55 ^ 0x07,
        chatType: 'DIALOG',
        myId: 0x07,
      ),
      0x55,
    );
    expect(
      AvatarPalette.chatColorId(chatId: -4242, chatType: 'CHAT', myId: 7),
      -4242,
    );
    expect(
      AvatarPalette.chatColorId(chatId: 99, chatType: 'DIALOG', myId: 0),
      99,
    );
  });

  test('the letter is the first visible character', () {
    expect(AvatarPalette.letterOf('  synthetic'), 'S');
    expect(AvatarPalette.letterOf(''), '?');
    expect(AvatarPalette.letterOf('👩‍💻 Coder'), '👩‍💻');
  });

  testWidgets('an avatar without a photo is painted with its id gradient', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Row(
          children: [
            KometAvatar(name: 'nova', size: 48, colorId: 1),
            KometAvatar(name: 'nova', size: 48, colorId: 2),
          ],
        ),
      ),
    );

    final letters = find.text('N');
    expect(letters, findsNWidgets(2));
    final accent = Theme.of(tester.element(letters.at(0))).colorScheme.primary;
    final palette = AvatarPalette.gradientsFor(accent);
    final (top1, bottom1) = palette[1];
    final (top2, bottom2) = palette[2];
    expect(_gradientUnder(tester, letters.at(0)).colors, [top1, bottom1]);
    expect(_gradientUnder(tester, letters.at(1)).colors, [top2, bottom2]);
    expect(
      tester.widget<Text>(letters.at(0)).style?.color,
      AvatarPalette.letterColor,
    );
  });

  group('accent tint', () {
    const accent = Color(0xFF00BFA5);

    test('pulls every pair toward the accent hue', () {
      final accentHue = _hct(accent).hue;
      final tinted = AvatarPalette.gradientsFor(accent);
      for (var i = 0; i < tinted.length; i++) {
        final before = _hueGap(
          _hct(AvatarPalette.gradients[i].$1).hue,
          accentHue,
        );
        final after = _hueGap(_hct(tinted[i].$1).hue, accentHue);
        expect(after, lessThanOrEqualTo(before + 1));
      }
    });

    test('keeps the tone so the white letter stays readable', () {
      for (final (index, (top, bottom)) in AvatarPalette.gradientsFor(
        accent,
      ).indexed) {
        final (baseTop, baseBottom) = AvatarPalette.gradients[index];
        expect(_hct(top).tone, closeTo(_hct(baseTop).tone, 1));
        expect(_hct(bottom).tone, closeTo(_hct(baseBottom).tone, 1));
      }
    });

    test('never makes a color louder than the original', () {
      const loud = Color(0xFFFF0000);
      for (final (index, (top, _)) in AvatarPalette.gradientsFor(
        loud,
      ).indexed) {
        final base = _hct(AvatarPalette.gradients[index].$1);
        expect(_hct(top).chroma, lessThanOrEqualTo(base.chroma + 1));
      }
    });

    test('a gray accent only mutes the palette', () {
      final tinted = AvatarPalette.gradientsFor(const Color(0xFF9E9E9E));
      for (final (index, (top, _)) in tinted.indexed) {
        final base = _hct(AvatarPalette.gradients[index].$1);
        expect(_hueGap(_hct(top).hue, base.hue), lessThan(3));
        expect(_hct(top).chroma, lessThan(base.chroma));
      }
    });

    test('both ends of a gradient turn the same way', () {
      final (top, bottom) = AvatarPalette.tint(
        AvatarPalette.gradients[3],
        _hct(const Color(0xFFFFB300)),
      );
      final (baseTop, baseBottom) = AvatarPalette.gradients[3];
      final topShift = _hct(top).hue - _hct(baseTop).hue;
      final bottomShift = _hct(bottom).hue - _hct(baseBottom).hue;
      expect(topShift, closeTo(bottomShift, 3));
    });

    testWidgets('an avatar follows the app accent', (tester) async {
      Future<List<Color>> colorsUnder(Color seed) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(colorSchemeSeed: seed),
            home: const KometAvatar(name: 'nova', size: 48, colorId: 1),
          ),
        );
        await tester.pumpAndSettle();
        return _gradientUnder(tester, find.text('N')).colors;
      }

      final teal = await colorsUnder(const Color(0xFF00BFA5));
      final pink = await colorsUnder(const Color(0xFFE91E63));
      expect(teal, isNot(pink));
    });
  });
}
