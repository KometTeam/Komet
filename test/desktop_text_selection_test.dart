import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/frontend/screens/chats/chat/view/message_row_widgets.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/share_bubble.dart';
import 'package:komet/frontend/widgets/message_bubble.dart';
import 'package:komet/frontend/widgets/reaction_picker.dart';
import 'package:komet/frontend/widgets/selectable_message_text.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/main.dart' show accountModule;
import 'package:komet/models/attachment.dart';

const _messageId = 'synthetic-message';

CachedMessage _message({String text = 'Synthetic selectable text'}) =>
    CachedMessage(
      id: _messageId,
      accountId: 1,
      chatId: 2,
      senderId: 3,
      text: text,
      time: DateTime(2026, 1, 1).millisecondsSinceEpoch,
      attachments: const [
        ShareAttachment(
          title: 'Synthetic title',
          description: 'Synthetic description',
          url: 'https://example.test/synthetic',
          host: 'example.test',
        ),
      ],
    );

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('ru'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

Widget _row({
  required ValueNotifier<Set<String>> selectedIds,
  required bool Function() isSelectionActive,
  required void Function(
    Offset position,
    MessageTextSelectionGranularity granularity,
    bool showHandles,
  )
  onStart,
  required ValueChanged<Offset?> onDrag,
  ValueChanged<String>? onDoubleTapReact,
  ValueChanged<String>? onReact,
  int Function()? enterSelection,
  MessageTextSelectionController? controller,
  bool Function()? isTextSelectionActive,
  VoidCallback? onReply,
  VoidCallback? onCopySelected,
  VoidCallback? onForwardSelected,
  VoidCallback? onDeleteSelected,
  VoidCallback? onClearSelection,
  Widget? child,
}) => SelectableMessageRow(
  message: _message(),
  outgoing: false,
  selectedIds: selectedIds,
  selectionAnim: kAlwaysDismissedAnimation,
  isSelectionActive: isSelectionActive,
  onToggleSelection: () {},
  onEnterSelection: () {
    enterSelection?.call();
  },
  onStartTextSelection: onStart,
  onDragTextSelection: onDrag,
  textSelectionController: controller,
  isTextSelectionActive: isTextSelectionActive,
  onReply: onReply,
  onCopySelected: onCopySelected,
  onForwardSelected: onForwardSelected,
  onDeleteSelected: onDeleteSelected,
  onClearSelection: onClearSelection,
  onDelete: () {},
  isPinned: () => false,
  onDoubleTapReact: onDoubleTapReact,
  onReact: onReact,
  child:
      child ??
      const SizedBox(
        width: 320,
        height: 80,
        child: SelectableTextHitArea(
          child: Text('Synthetic selectable text'),
        ),
      ),
);

void main() {
  setUpAll(() {
    accountModule.doubleTapReaction.value;
  });

  testWidgets('mouse drag starts a character selection on the first press', (
    tester,
  ) async {
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    final starts =
        <({
          Offset position,
          MessageTextSelectionGranularity granularity,
          bool showHandles,
        })>[];
    final drags = <Offset?>[];

    await tester.pumpWidget(
      _app(
        _row(
          selectedIds: selected,
          isSelectionActive: () => false,
          onStart: (position, granularity, showHandles) => starts.add((
            position: position,
            granularity: granularity,
            showHandles: showHandles,
          )),
          onDrag: drags.add,
        ),
      ),
    );

    final center = tester.getCenter(find.text('Synthetic selectable text'));
    final gesture = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(starts, hasLength(1));
    expect(
      starts.single.granularity,
      MessageTextSelectionGranularity.character,
    );
    expect(starts.single.position, center);
    expect(starts.single.showHandles, isFalse);
    expect(drags.length, greaterThanOrEqualTo(2));
    expect(drags.last, isNull);
  });

  testWidgets('mouse double and triple clicks select a word and a paragraph', (
    tester,
  ) async {
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    final starts = <MessageTextSelectionGranularity>[];
    final reacted = <String>[];

    await tester.pumpWidget(
      _app(
        _row(
          selectedIds: selected,
          isSelectionActive: () => false,
          onStart: (_, granularity, _) => starts.add(granularity),
          onDrag: (_) {},
          onDoubleTapReact: reacted.add,
        ),
      ),
    );

    final center = tester.getCenter(find.text('Synthetic selectable text'));
    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 300));
    expect(starts, [MessageTextSelectionGranularity.word]);
    expect(reacted, isEmpty);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 300));

    expect(starts, [
      MessageTextSelectionGranularity.word,
      MessageTextSelectionGranularity.word,
      MessageTextSelectionGranularity.paragraph,
    ]);
    expect(reacted, isEmpty);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('a word selection can be dragged further', (tester) async {
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    final starts = <MessageTextSelectionGranularity>[];
    final drags = <Offset?>[];

    await tester.pumpWidget(
      _app(
        _row(
          selectedIds: selected,
          isSelectionActive: () => false,
          onStart: (_, granularity, _) => starts.add(granularity),
          onDrag: drags.add,
        ),
      ),
    );

    final center = tester.getCenter(find.text('Synthetic selectable text'));
    final gesture = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 80));
    await gesture.down(center);
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(starts, [MessageTextSelectionGranularity.word]);
    expect(drags.whereType<Offset>(), isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('a mouse long press does not enter the touch selection model', (
    tester,
  ) async {
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    var entered = 0;
    final starts = <MessageTextSelectionGranularity>[];

    await tester.pumpWidget(
      _app(
        _row(
          selectedIds: selected,
          isSelectionActive: () => false,
          onStart: (_, granularity, _) => starts.add(granularity),
          onDrag: (_) {},
          enterSelection: () => entered++,
        ),
      ),
    );

    final center = tester.getCenter(find.text('Synthetic selectable text'));
    final gesture = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 700));

    expect(entered, 0);
    expect(starts, isEmpty);

    await gesture.up();
    await tester.pump();
  });

  testWidgets('a touch long press keeps the long-press selection model', (
    tester,
  ) async {
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    var entered = 0;
    final starts = <MessageTextSelectionGranularity>[];
    final handles = <bool>[];
    var selectionActive = false;

    await tester.pumpWidget(
      _app(
        _row(
          selectedIds: selected,
          isSelectionActive: () => selectionActive,
          onStart: (_, granularity, showHandles) {
            starts.add(granularity);
            handles.add(showHandles);
          },
          onDrag: (_) {},
          enterSelection: () => entered++,
        ),
      ),
    );

    final center = tester.getCenter(find.text('Synthetic selectable text'));
    final first = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 700));
    await first.up();
    await tester.pump();

    expect(entered, 1);
    expect(starts, isEmpty);

    selectionActive = true;
    selected.value = {_messageId};
    await tester.pump();

    final second = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 700));
    await second.up();
    await tester.pump();

    expect(starts, [MessageTextSelectionGranularity.word]);
    expect(handles, [true]);
  });

  testWidgets('a right click on a text selection shows copy and select all', (
    tester,
  ) async {
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    final controller = MessageTextSelectionController();

    await tester.pumpWidget(
      _app(
        _row(
          selectedIds: selected,
          isSelectionActive: () => false,
          onStart: (_, _, _) {},
          onDrag: (_) {},
          controller: controller,
          isTextSelectionActive: () => true,
          onReact: (_) {},
          child: SelectableMessageText(
            initialGlobalPosition: const Offset(12, 12),
            controller: controller,
            onExit: () {},
            child: const Text('Synthetic selectable text'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tapAt(
      tester.getCenter(find.text('Synthetic selectable text')),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(find.text('Копировать'), findsWidgets);
    expect(find.text('Выбрать всё'), findsWidgets);
    expect(find.text('Удалить'), findsOneWidget);
    expect(find.byType(ReactionGlyph), findsWidgets);
  });

  testWidgets('a paragraph selection copies only that paragraph', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final controller = MessageTextSelectionController();
    await tester.pumpWidget(
      _app(
        Align(
          alignment: Alignment.topLeft,
          child: SelectableMessageText(
            initialGlobalPosition: const Offset(10, 10),
            granularity: MessageTextSelectionGranularity.paragraph,
            controller: controller,
            onExit: () {},
            child: const Text('First paragraph\nSecond paragraph'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    controller.copy();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    expect(copied, 'First paragraph');
  });

  testWidgets(
    'a right click outside keeps a mouse selection, a left one ends it',
    (tester) async {
      var exits = 0;
      await tester.pumpWidget(
        _app(
          Align(
            alignment: Alignment.topLeft,
            child: SelectableMessageText(
              initialGlobalPosition: const Offset(10, 10),
              showHandles: false,
              onExit: () => exits++,
              child: const Text('Hello world'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 800)),
      );

      Future<void> clickOutside(int buttons) async {
        final mouse = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: buttons,
        );
        await mouse.down(const Offset(600, 500));
        await mouse.up();
        await tester.pump();
        await tester.pump();
      }

      await clickOutside(kSecondaryMouseButton);
      expect(exits, 0);

      await clickOutside(kPrimaryMouseButton);
      expect(exits, 1);
    },
  );

  testWidgets('suppressing a text selection keeps its range', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final controller = MessageTextSelectionController();
    Widget viewer({required bool suppressed}) => _app(
      Align(
        alignment: Alignment.topLeft,
        child: SelectableMessageText(
          initialGlobalPosition: const Offset(10, 10),
          controller: controller,
          suppressed: suppressed,
          onExit: () {},
          child: const Text('Hello world'),
        ),
      ),
    );

    await tester.pumpWidget(viewer(suppressed: false));
    await tester.pump();
    await tester.pump();
    await tester.pumpWidget(viewer(suppressed: true));
    await tester.pump();

    expect(controller.isActive, isTrue);
    controller.copy();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    expect(copied, 'Hello');
  });

  testWidgets('a mouse drag selects text from outside the text bounds', (
    tester,
  ) async {
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    final starts =
        <({MessageTextSelectionGranularity granularity, bool showHandles})>[];

    await tester.pumpWidget(
      _app(
        _row(
          selectedIds: selected,
          isSelectionActive: () => false,
          onStart: (_, granularity, showHandles) =>
              starts.add((granularity: granularity, showHandles: showHandles)),
          onDrag: (_) {},
          child: const SizedBox(
            width: 320,
            height: 160,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableTextHitArea(
                  child: Text('Synthetic selectable text'),
                ),
                SizedBox(height: 120),
              ],
            ),
          ),
        ),
      ),
    );

    final text = find.text('Synthetic selectable text');
    final empty = tester.getBottomLeft(text) + const Offset(40, 40);

    final gesture = await tester.startGesture(
      empty,
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(starts, hasLength(1));
    expect(
      starts.single.granularity,
      MessageTextSelectionGranularity.character,
    );
    expect(starts.single.showHandles, isFalse);
  });

  testWidgets('a drag from empty space reaches the nearest text', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final controller = MessageTextSelectionController();
    final drag = ValueNotifier<Offset?>(null);
    addTearDown(drag.dispose);
    await tester.pumpWidget(
      _app(
        Align(
          alignment: Alignment.topLeft,
          child: SelectableMessageText(
            initialGlobalPosition: const Offset(200, 80),
            granularity: MessageTextSelectionGranularity.character,
            controller: controller,
            showHandles: false,
            dragPosition: drag,
            onExit: () {},
            child: const Text('Hello world'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    drag.value = const Offset(10, 10);
    await tester.pump();
    controller.copy();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    expect(copied, isNotNull);
    expect(copied, contains('ello world'));
  });

  testWidgets('a double click outside text triggers the reaction', (
    tester,
  ) async {
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    final starts = <MessageTextSelectionGranularity>[];
    final reacted = <String>[];

    await tester.pumpWidget(
      _app(
        _row(
          selectedIds: selected,
          isSelectionActive: () => false,
          onStart: (_, granularity, _) => starts.add(granularity),
          onDrag: (_) {},
          onDoubleTapReact: reacted.add,
          child: const SizedBox(
            width: 320,
            height: 160,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableTextHitArea(
                  child: Text('Synthetic selectable text'),
                ),
                SizedBox(height: 120),
              ],
            ),
          ),
        ),
      ),
    );

    final empty =
        tester.getBottomLeft(find.text('Synthetic selectable text')) +
        const Offset(40, 40);
    await tester.tapAt(empty, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(empty, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 300));

    expect(starts, isEmpty);
    expect(reacted, ['❤️']);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('a right click on selected messages shows batch actions', (
    tester,
  ) async {
    final selected = ValueNotifier<Set<String>>({_messageId});
    addTearDown(selected.dispose);
    var cleared = 0;

    await tester.pumpWidget(
      _app(
        _row(
          selectedIds: selected,
          isSelectionActive: () => true,
          onStart: (_, _, _) {},
          onDrag: (_) {},
          onReact: (_) {},
          onReply: () {},
          onCopySelected: () {},
          onForwardSelected: () {},
          onDeleteSelected: () {},
          onClearSelection: () => cleared++,
        ),
      ),
    );

    await tester.tapAt(
      tester.getCenter(find.text('Synthetic selectable text')),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(find.text('Ответить'), findsOneWidget);
    expect(find.text('Копировать выбранное как текст'), findsOneWidget);
    expect(find.text('Переслать выбранное'), findsOneWidget);
    expect(find.text('Удалить выбранное'), findsOneWidget);

    await tester.tap(find.text('Отменить выбор'));
    await tester.pumpAndSettle();
    expect(cleared, 1);
  });

  testWidgets('message rows report their id through hit testing', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        Column(
          children: const [
            MessageRowHitArea(
              messageId: 'first',
              child: SizedBox(
                width: 320,
                height: 60,
                child: Text('First row'),
              ),
            ),
            MessageRowHitArea(
              messageId: 'second',
              child: SizedBox(
                width: 320,
                height: 60,
                child: Text('Second row'),
              ),
            ),
          ],
        ),
      ),
    );

    final result = HitTestResult();
    tester.binding.hitTestInView(
      result,
      tester.getCenter(find.text('Second row')),
      tester.view.viewId,
    );

    expect(
      result.path
          .map((entry) => entry.target)
          .whereType<RenderMessageRowHitArea>()
          .map((render) => render.messageId),
      ['second'],
    );
  });

  testWidgets('bubble text and share captions expose the I-beam cursor', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        Align(
          alignment: Alignment.topLeft,
          child: MessageBubble(
            message: _message(),
            isMe: false,
            myId: 1,
            chatType: 'CHANNEL',
            textSelection: ValueNotifier(null),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(ShareBubble), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is MouseRegion && widget.cursor == SystemMouseCursors.text,
      ),
      findsWidgets,
    );
  });
}
