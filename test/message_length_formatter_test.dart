import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/message_length_formatter.dart';
import 'package:komet/frontend/widgets/rich_message_controller.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/models/animoji.dart';

TextEditingValue _value(String text, [int? cursor]) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: cursor ?? text.length),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const formatter = MessageLengthFormatter(maxLength: 5);

  test('text within the limit passes unchanged', () {
    final next = _value('abcde');
    expect(formatter.formatEditUpdate(_value('abcd'), next), same(next));
  });

  test('typing past the limit keeps the old text', () {
    final old = _value('abcde');
    expect(formatter.formatEditUpdate(old, _value('abcdef')), same(old));
  });

  test('a paste in the middle is cut without losing the tail', () {
    final result = formatter.formatEditUpdate(
      _value('abz', 2),
      _value('ab12345z', 7),
    );
    expect(result.text, 'ab12z');
    expect(result.selection.baseOffset, 4);
  });

  test('an emoji is never cut in half', () {
    final result = formatter.formatEditUpdate(
      _value('abcd'),
      _value('abcd\u{1F600}'),
    );
    expect(result.text, 'abcd');
    final sameHalf = formatter.formatEditUpdate(
      _value('abc\u{1F600}', 3),
      _value('abc\u{1F601}\u{1F600}', 5),
    );
    expect(sameHalf.text, 'abc\u{1F600}');
  });

  test('text that is already too long can be shortened', () {
    final next = _value('abcdefg');
    expect(formatter.formatEditUpdate(_value('abcdefgh'), next), same(next));
  });

  test('animoji count as the emoji they are sent with', () {
    final controller = RichMessageController(text: 'ab')
      ..selection = const TextSelection.collapsed(offset: 2)
      ..insertAnimoji(
        const Animoji(
          id: 1,
          emoji: '\u{1F600}',
          lottieUrl: 'https://example.com/synthetic.json',
        ),
      );
    addTearDown(controller.dispose);
    expect(controller.hiddenLength, 1);

    final limited = MessageLengthFormatter(
      controller: controller,
      maxLength: 5,
    );
    final full = _value('${controller.text}c');
    expect(limited.formatEditUpdate(controller.value, full), same(full));
    expect(limited.formatEditUpdate(full, _value('${full.text}d')), same(full));
  });

  testWidgets('the field stops at the limit and says why', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: TextField(
              controller: controller,
              inputFormatters: const [formatter],
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'abcdefgh');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(controller.text, 'abcde');
    expect(
      find.text('В сообщении может быть не больше 5 символов.'),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });
}
