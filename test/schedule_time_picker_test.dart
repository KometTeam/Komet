import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/schedule_time_picker.dart';
import 'package:komet/frontend/widgets/send_options_menu.dart';
import 'package:komet/l10n/app_localizations.dart';

void main() {
  testWidgets('picker shows presets, toggles silent, and returns selection', (
    tester,
  ) async {
    ScheduleSelection? result;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showScheduleOptionsPicker(
                  context,
                  target: SendTargetKind.chat,
                );
              },
              child: const Text('Pick'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Pick'));
    await tester.pumpAndSettle();

    expect(find.text('Через 15 мин'), findsOneWidget);
    expect(find.text('Через 1 ч'), findsOneWidget);
    expect(find.text('Завтра утром'), findsOneWidget);
    expect(find.text('Без звука'), findsOneWidget);

    await tester.tap(find.text('Завтра утром'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(find.textContaining('Отправить без звука завтра'), findsOneWidget);

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.notify, isFalse);
    expect(result!.time.hour, 9);
    expect(result!.time.minute, 0);
  });

  testWidgets('channel picker uses post wording', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showScheduleOptionsPicker(
                context,
                target: SendTargetKind.channel,
              ),
              child: const Text('Pick'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Pick'));
    await tester.pumpAndSettle();

    expect(find.text('Schedule post'), findsOneWidget);
    expect(find.textContaining('Post '), findsOneWidget);
  });
}
