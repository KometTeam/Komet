import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/frontend/screens/chats/chat/pinned_bar_controller.dart';
import 'package:komet/frontend/screens/chats/chat/view/pinned_message_bar.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/meta_marks.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/models/chat_pins.dart';

CachedMessage _pin(int n, {int options = CachedMessage.pinnedForAll}) =>
    CachedMessage(
      id: '$n',
      accountId: 101,
      chatId: 909,
      senderId: 202,
      text: 'Synthetic pin $n',
      time: n * 10,
      status: 'sent',
    ).withPinOptions(options);

ChatPins _pins(int from, int to, {int? total, bool hasOlder = false}) =>
    ChatPins(
      messages: [for (var n = from; n <= to; n++) _pin(n)],
      total: total,
      hasOlder: hasOlder,
    );

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('ru'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

void main() {
  group('ChatPins', () {
    test('numbers continue after the pins that are not loaded yet', () {
      final pins = _pins(4, 6, total: 6, hasOlder: true);
      expect(pins.numberAt(0), 4);
      expect(pins.numberAt(2), 6);
      expect(_pins(1, 3, total: 9).total, 3);
    });

    test('the active pin is the newest one above the bottom', () {
      final pins = _pins(1, 3);
      expect(pins.indexAt(null), 2);
      expect(pins.indexAt(30), 2);
      expect(pins.indexAt(29), 1);
      expect(pins.indexAt(5), 0);
    });

    test('a stale mark is dropped only inside the loaded range', () {
      final pins = _pins(4, 6, total: 6, hasOlder: true);
      final stale = _pin(9);
      final older = _pin(2);
      expect(pins.pinOptionsOf(stale), 0);
      expect(pins.pinOptionsOf(older), CachedMessage.pinnedForAll);
      expect(_pins(4, 6).pinOptionsOf(older), 0);
      expect(
        pins.pinOptionsOf(_pin(5, options: 0)),
        CachedMessage.pinnedForAll,
      );
    });
  });

  test('pin bits do not touch the other message options', () {
    final message = CachedMessage(
      id: '1',
      accountId: 101,
      chatId: 909,
      senderId: 202,
      text: 'Synthetic',
      time: 1,
      status: 'sent',
      payload: const {'text': 'Synthetic', 'options': 3},
    );
    final pinned = message.withPinOptions(CachedMessage.pinnedForMe);
    expect(pinned.payload!['options'], 3 | CachedMessage.pinnedForMe);
    expect(pinned.isPinnedForMe, isTrue);
    expect(pinned.withPinOptions(0).payload!['options'], 3);
    expect(message.isPinned, isFalse);
  });

  test('the strip keeps the newest pin at the bottom', () {
    expect(pinStripLayout(4, 1).dots, {3});
    expect(pinStripLayout(9, 4).dots, {0, 4});
    for (var total = 1; total <= 12; total++) {
      for (var active = 0; active < total; active++) {
        final layout = pinStripLayout(total, active);
        expect(layout.active, inInclusiveRange(0, layout.count - 1));
        expect(layout.dots, isNot(contains(layout.active)));
        expect(layout.count, lessThanOrEqualTo(5));
      }
      final newest = pinStripLayout(total, total - 1);
      expect(newest.active, newest.count - 1);
      expect(pinStripLayout(total, 0).active, 0);
    }
  });

  group('PinnedBarController', () {
    late int olderRequests;
    late PinnedBarController bar;

    setUp(() {
      olderRequests = 0;
      bar = PinnedBarController(onNeedOlder: () => olderRequests++);
    });

    tearDown(() => bar.dispose());

    test('scrolling switches to the nearest pin', () {
      bar.pins = _pins(1, 3);
      expect(bar.entry!.number, 3);
      bar.follow(25, byUser: true);
      expect(bar.entry!.number, 2);
      bar.follow(12, byUser: true);
      expect(bar.entry!.number, 1);
      bar.follow(30, byUser: true);
      expect(bar.entry!.number, 3);
    });

    test('a tap shows the previous pin until the user scrolls', () {
      bar.pins = _pins(1, 3);
      bar.follow(30, byUser: true);
      bar.stepBackFrom('3');
      expect(bar.entry!.number, 2);
      bar.follow(30, byUser: false);
      expect(bar.entry!.number, 2);
      bar.stepBackFrom('2');
      bar.stepBackFrom('1');
      expect(bar.entry!.number, 3);
      bar.stepBackFrom('3');
      bar.follow(30, byUser: true);
      expect(bar.entry!.number, 3);
    });

    test('another jump releases the pin shown after a tap', () {
      bar.pins = _pins(1, 3);
      bar.stepBackFrom('3');
      expect(bar.entry!.number, 2);
      bar.release();
      expect(bar.entry!.number, 3);
    });

    test('older pins are requested and the pending step is finished', () {
      bar.pins = _pins(4, 6, total: 6, hasOlder: true);
      bar.follow(35, byUser: true);
      expect(olderRequests, 1);
      bar.stepBackFrom('4');
      expect(olderRequests, 2);
      expect(bar.entry!.number, 4);
      bar.pins = _pins(1, 6);
      expect(bar.entry!.number, 3);
    });

    test('listeners learn that a loaded chat has no pins', () {
      var changes = 0;
      bar.addListener(() => changes++);
      bar.pins = ChatPins(messages: const []);
      expect(bar.loaded, isTrue);
      expect(bar.entry, isNull);
      expect(changes, 1);
    });
  });

  testWidgets('the bar shows the number and opens the list', (tester) async {
    var opened = 0;
    var tapped = 0;
    Widget bar(int number, {int total = 5}) => _app(
      PinnedMessageBar(
        entry: PinnedBarEntry.pinned(
          _pin(number),
          number: number,
          total: total,
        ),
        actions: PinnedBarActions(
          onTap: (_) => tapped++,
          canUnpin: (_) => true,
          onUnpin: (_) {},
          onUnpinAll: () {},
          onOpenList: () => opened++,
        ),
      ),
    );

    await tester.pumpWidget(bar(4));
    expect(find.text('4'), findsOneWidget);
    expect(find.text('из 5'), findsOneWidget);
    expect(find.textContaining('Synthetic pin 4'), findsOneWidget);

    await tester.tap(find.byTooltip('Показать закреплённые сообщения'));
    expect((opened, tapped), (1, 0));
    await tester.tap(find.text('Закреплённое сообщение'));
    expect((opened, tapped), (1, 1));

    await tester.pumpWidget(bar(5));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('4'), findsOneWidget);
    final incoming = tester.getCenter(find.text('5')).dy;
    final outgoing = tester.getCenter(find.text('4')).dy;
    expect(incoming, lessThan(outgoing));
    await tester.pumpAndSettle();
    expect(find.text('4'), findsNothing);

    await tester.pumpWidget(bar(1, total: 1));
    await tester.pumpAndSettle();
    expect(find.textContaining('из '), findsNothing);
    expect(find.byTooltip('Открепить'), findsOneWidget);
  });

  testWidgets('the meta mark tells personal pins apart', (tester) async {
    Widget mark({required bool forMe}) =>
        _app(PinMark(forMe: forMe, color: Colors.black));
    await tester.pumpWidget(mark(forMe: true));
    expect(find.text('для вас ·'), findsOneWidget);
    await tester.pumpWidget(mark(forMe: false));
    expect(find.text('для вас ·'), findsNothing);
  });
}
