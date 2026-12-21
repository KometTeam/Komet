import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/config/app_message_actions_style.dart';
import 'package:komet/frontend/screens/chats/chat/view/message_list_decorations.dart';
import 'package:komet/frontend/screens/chats/pinned_messages_screen.dart';
import 'package:komet/frontend/widgets/message_actions_overlay.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/models/chat_pins.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _myId = 101;

CachedMessage _pin(int n, {required int day}) => CachedMessage(
  id: '$n',
  accountId: _myId,
  chatId: 909,
  senderId: 202,
  text: 'Synthetic pin $n',
  time: DateTime(2024, 3, day, 12, n).millisecondsSinceEpoch,
  status: 'sent',
).withPinOptions(CachedMessage.pinnedForAll);

Widget _app(Widget home) => MaterialApp(
  locale: const Locale('ru'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget screen(
    ValueNotifier<ChatPins?> pins, {
    bool canUnpin = true,
    Future<bool> Function()? onUnpinAll,
  }) => PinnedMessagesScreen(
    pins: pins,
    myId: _myId,
    chatType: 'DIALOG',
    chatId: 909,
    chatName: 'Synthetic dialog',
    chatImageUrl: null,
    wallpaper: null,
    canUnpin: canUnpin,
    allowCopy: true,
    onNeedOlder: () {},
    onUnpin: (_) {},
    onUnpinAll: onUnpinAll ?? () async => false,
  );

  testWidgets('pins are listed by day and unpinned at once', (tester) async {
    final pins = ValueNotifier<ChatPins?>(
      ChatPins(messages: [_pin(1, day: 1), _pin(2, day: 2), _pin(3, day: 2)]),
    );
    addTearDown(pins.dispose);
    var unpinned = 0;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => screen(
                  pins,
                  onUnpinAll: () async {
                    unpinned++;
                    return true;
                  },
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(DateSeparatorLabel), findsNWidgets(2));
    double top(int n) => tester
        .getTopLeft(find.textContaining('Synthetic pin $n', findRichText: true))
        .dy;
    expect(top(1), lessThan(top(2)));
    expect(top(2), lessThan(top(3)));
    expect(find.byIcon(Symbols.push_pin), findsNWidgets(3));

    await tester.tap(find.text('Открепить все сообщения'));
    await tester.pumpAndSettle();
    expect(unpinned, 1);
    expect(find.byType(PinnedMessagesScreen), findsNothing);
  });

  testWidgets('an empty list offers only the way back', (tester) async {
    final pins = ValueNotifier<ChatPins?>(ChatPins(messages: const []));
    addTearDown(pins.dispose);
    await tester.pumpWidget(_app(screen(pins)));
    expect(find.text('Нет закреплённых сообщений'), findsOneWidget);
    expect(find.text('Открепить все сообщения'), findsNothing);
    expect(find.text('Вернуться назад'), findsOneWidget);
  });

  testWidgets('without the right nothing can be unpinned', (tester) async {
    final pins = ValueNotifier<ChatPins?>(
      ChatPins(messages: [_pin(1, day: 1)]),
    );
    addTearDown(pins.dispose);
    await tester.pumpWidget(_app(screen(pins, canUnpin: false)));
    expect(find.text('Открепить все сообщения'), findsNothing);
    expect(find.text('Вернуться назад'), findsOneWidget);
  });

  testWidgets('pinning asks for whom', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chosen = <String>[];
    var pinned = 0;
    final controller = MessageActionsController();
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Center(
            child: RepaintBoundary(
              child: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showMessageActions(
                    context: context,
                    originRect: const Rect.fromLTWH(300, 300, 200, 60),
                    tapPoint: const Offset(350, 330),
                    outgoing: false,
                    bottomReservedSpace: 0,
                    messageText: 'Synthetic',
                    copyText: null,
                    controller: controller,
                    style: MessageActionsStyle.list,
                    interaction: MessageActionsInteraction.click,
                    onPin: () => pinned++,
                    pinChoices: [
                      MessageActionItem(
                        Symbols.person,
                        'Только для себя',
                        () => chosen.add('me'),
                      ),
                      MessageActionItem(
                        Symbols.group,
                        'Для всех с уведомлением',
                        () => chosen.add('all'),
                      ),
                    ],
                    onDispose: controller.dispose,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Закрепить'));
    await tester.pumpAndSettle();
    expect(chosen, isEmpty);
    await tester.tap(find.text('Только для себя'));
    await tester.pumpAndSettle();
    expect(chosen, ['me']);
    expect(pinned, 0);
  });
}
