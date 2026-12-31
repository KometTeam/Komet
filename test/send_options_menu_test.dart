import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/send_options_menu.dart';
import 'package:komet/l10n/app_localizations.dart';

Widget _host(Widget child, {Locale locale = const Locale('ru')}) => MaterialApp(
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

void main() {
  test('sendTargetKindOf resolves chat, channel, and saved messages', () {
    expect(
      sendTargetKindOf(chatType: 'CHANNEL', chatId: 10, myId: 1),
      SendTargetKind.channel,
    );
    expect(
      sendTargetKindOf(chatType: 'DIALOG', chatId: 0, myId: 1),
      SendTargetKind.savedMessages,
    );
    expect(
      sendTargetKindOf(chatType: 'DIALOG', chatId: 22, myId: 1, peerId: 1),
      SendTargetKind.savedMessages,
    );
    expect(
      sendTargetKindOf(chatType: 'DIALOG', chatId: 22, myId: 1, peerId: 2),
      SendTargetKind.chat,
    );
    expect(
      sendTargetKindOf(chatType: 'CHAT', chatId: 33, myId: 1),
      SendTargetKind.chat,
    );
  });

  testWidgets('chat menu shows schedule and silent options', (tester) async {
    var scheduled = false;
    var silent = false;
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showSendOptionsMenu(
              context: context,
              anchorRect: const Rect.fromLTWH(100, 100, 40, 40),
              target: SendTargetKind.chat,
              onSchedule: () => scheduled = true,
              onSendSilent: () => silent = true,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Отправить позже'), findsOneWidget);
    expect(find.text('Отправить без звука'), findsOneWidget);

    await tester.tap(find.text('Отправить без звука'));
    await tester.pumpAndSettle();

    expect(silent, isTrue);
    expect(scheduled, isFalse);
  });

  testWidgets('channel menu shows post labels', (tester) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showSendOptionsMenu(
              context: context,
              anchorRect: const Rect.fromLTWH(100, 100, 40, 40),
              target: SendTargetKind.channel,
              onSchedule: () {},
              onSendSilent: () {},
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Запланировать пост'), findsOneWidget);
    expect(find.text('Опубликовать без звука'), findsOneWidget);
  });

  testWidgets('saved messages menu hides silent send option', (tester) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showSendOptionsMenu(
              context: context,
              anchorRect: const Rect.fromLTWH(100, 100, 40, 40),
              target: SendTargetKind.savedMessages,
              onSchedule: () {},
              onSendSilent: () {},
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Задать напоминание'), findsOneWidget);
    expect(find.text('Отправить без звука'), findsNothing);
  });
}
