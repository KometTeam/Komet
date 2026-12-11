import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/avatar_palette.dart';
import 'package:komet/frontend/widgets/komet_avatar.dart';

LinearGradient _gradientUnder(WidgetTester tester, Finder letter) {
  final box = tester.widget<DecoratedBox>(
    find.ancestor(of: letter, matching: find.byType(DecoratedBox)).first,
  );
  return (box.decoration as BoxDecoration).gradient! as LinearGradient;
}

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
    final (top1, bottom1) = AvatarPalette.gradients[1];
    final (top2, bottom2) = AvatarPalette.gradients[2];
    expect(_gradientUnder(tester, letters.at(0)).colors, [top1, bottom1]);
    expect(_gradientUnder(tester, letters.at(1)).colors, [top2, bottom2]);
    expect(
      tester.widget<Text>(letters.at(0)).style?.color,
      AvatarPalette.letterColor,
    );
  });
}
