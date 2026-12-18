import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:komet/core/config/app_message_actions_style.dart';
import 'package:komet/frontend/widgets/message_actions_overlay.dart';
import 'package:komet/l10n/app_localizations.dart';

const _forwarded = 'Сообщения скорее всего пересланы';
const _typing = 'Сообщение печаталось примерно ~1 мин';

Future<void> _openMenu(
  WidgetTester tester, {
  required List<MessageActionNote> notes,
}) async {
  final controller = MessageActionsController();
  addTearDown(controller.dispose);

  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showMessageActions(
              context: context,
              originRect: const Rect.fromLTWH(20, 120, 200, 40),
              tapPoint: const Offset(60, 140),
              outgoing: false,
              messageText: 'текст',
              copyText: 'текст',
              controller: controller,
              style: MessageActionsStyle.list,
              interaction: MessageActionsInteraction.click,
              onDelete: () {},
              notes: notes,
              onDispose: () {},
            ),
            child: const Text('open menu'),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('open menu'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('пометки сообщения стоят в меню ниже всех действий', (
    tester,
  ) async {
    await _openMenu(
      tester,
      notes: const [
        MessageActionNote(Symbols.forward, _forwarded),
        MessageActionNote(Symbols.timer, _typing),
      ],
    );

    expect(tester.takeException(), isNull);
    final forwarded = find.text(_forwarded);
    final typing = find.text(_typing);
    expect(forwarded, findsOneWidget);
    expect(typing, findsOneWidget);

    final lastAction = find.text('Удалить');
    expect(lastAction, findsOneWidget);
    expect(
      tester.getTopLeft(forwarded).dy,
      greaterThan(tester.getBottomLeft(lastAction).dy),
    );
    expect(
      tester.getTopLeft(typing).dy,
      greaterThan(tester.getBottomLeft(forwarded).dy),
    );
  });

  testWidgets('без пометок меню их не показывает', (tester) async {
    await _openMenu(tester, notes: const []);
    expect(find.text(_forwarded), findsNothing);
    expect(find.text(_typing), findsNothing);
  });
}
