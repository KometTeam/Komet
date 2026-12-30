import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/split_send_confirm.dart';
import 'package:komet/l10n/app_localizations.dart';

void main() {
  test('only a flood of messages asks first', () {
    expect(needsSplitConfirm(1), isFalse);
    expect(needsSplitConfirm(10), isFalse);
    expect(needsSplitConfirm(11), isTrue);
  });

  testWidgets('the question names the number of messages', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox();
          },
        ),
      ),
    );

    final answer = confirmSplitSend(context, 23);
    await tester.pumpAndSettle();
    expect(find.text('Текст уйдёт 23 сообщениями. Отправить?'), findsOneWidget);
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
  });
}
