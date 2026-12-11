import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/frontend/widgets/message_bubble.dart';
import 'package:komet/frontend/widgets/selectable_message_text.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/main.dart' show api, pollsModule;
import 'package:komet/models/attachment.dart';
import 'package:komet/models/poll.dart';
import 'package:material_symbols_icons/symbols.dart';

typedef _Request = ({
  String id,
  Offset pos,
  MessageTextSelectionGranularity granularity,
  bool showHandles,
  bool suppressed,
});

const _myId = 1;

Map<String, dynamic> _pollMap(int pollId, {required int settings}) => {
  '_type': 'POLL',
  'pollId': pollId,
  'title': 'Synthetic question',
  'settings': settings,
  'version': 1,
  'answers': [
    {'answerId': 1, 'text': 'First synthetic answer'},
    {'answerId': 2, 'text': 'Second synthetic answer'},
  ],
  'state': {
    'total': 1,
    'result': [
      {
        'answerId': 1,
        'voteCount': 1,
        'votes': [
          {'userId': 4242, 'timestamp': 1700000000000},
        ],
        'rate': 100,
        'options': 0,
      },
      {
        'answerId': 2,
        'voteCount': 0,
        'votes': <Object>[],
        'rate': 0,
        'options': 0,
      },
    ],
    'voterPreviewIds': [4242],
  },
};

CachedMessage _pollMessage(int pollId, {required int settings, String? text}) {
  final map = _pollMap(pollId, settings: settings);
  pollsModule.putForTesting(Poll.fromServerMap(map));
  return CachedMessage(
    id: '${pollId + 1}',
    accountId: 1,
    chatId: 2,
    senderId: 3,
    text: text,
    time: DateTime(2026, 1, 2, 5, 46).millisecondsSinceEpoch,
    attachments: [PollAttachment.fromMap(map)],
  );
}

Future<ValueNotifier<_Request?>> _pumpBubble(
  WidgetTester tester,
  CachedMessage message,
  MessageTextSelectionController controller,
) async {
  final request = ValueNotifier<_Request?>(null);
  addTearDown(request.dispose);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: MessageBubble(
            message: message,
            isMe: false,
            myId: _myId,
            chatType: 'CHAT',
            textSelection: request,
            textSelectionController: controller,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return request;
}

_Request _selectAt(String messageId, Offset position) => (
  id: messageId,
  pos: position,
  granularity: MessageTextSelectionGranularity.word,
  showHandles: false,
  suppressed: false,
);

void _captureClipboard(WidgetTester tester, void Function(String?) onCopy) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      onCopy((call.arguments as Map)['text'] as String?);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

void main() {
  setUpAll(() => api.state);

  testWidgets('only marked text joins a selection when marks exist', (
    tester,
  ) async {
    String? copied;
    _captureClipboard(tester, (text) => copied = text);
    final controller = MessageTextSelectionController();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Align(
          alignment: Alignment.topLeft,
          child: SelectableMessageText(
            initialGlobalPosition: const Offset(10, 10),
            controller: controller,
            onExit: () {},
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableTextMark(child: Text('Marked first')),
                Text('Unmarked counter'),
                SelectableTextMark(child: Text('Marked second')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    controller.selectAll();
    controller.copy();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    expect(copied, 'Marked first\nMarked second');
  });

  testWidgets('a poll selection covers the description, question and answers', (
    tester,
  ) async {
    String? copied;
    _captureClipboard(tester, (text) => copied = text);
    final controller = MessageTextSelectionController();
    final message = _pollMessage(
      910001,
      settings: 4,
      text: 'Synthetic description',
    );
    final request = await _pumpBubble(tester, message, controller);

    request.value = _selectAt(
      message.id,
      tester.getCenter(find.text('Synthetic question')),
    );
    await tester.pump();
    await tester.pump();
    expect(controller.isActive, isTrue);

    controller.selectAll();
    controller.copy();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    expect(
      copied,
      'Synthetic description\n'
      'Synthetic question\n'
      'First synthetic answer\n'
      'Second synthetic answer',
    );
  });

  testWidgets('starting a selection keeps the picked answers of a poll', (
    tester,
  ) async {
    final controller = MessageTextSelectionController();
    final message = _pollMessage(910011, settings: PollSettings.multiple);
    final request = await _pumpBubble(tester, message, controller);

    await tester.tap(find.text('Second synthetic answer'));
    await tester.pump();
    expect(find.byIcon(Symbols.check_box), findsOneWidget);

    request.value = _selectAt(
      message.id,
      tester.getCenter(find.text('Synthetic question')),
    );
    await tester.pump();
    await tester.pump();

    expect(controller.isActive, isTrue);
    expect(find.byIcon(Symbols.check_box), findsOneWidget);
  });

  testWidgets('dragging the mouse across an answer does not pick it', (
    tester,
  ) async {
    final message = _pollMessage(910021, settings: PollSettings.multiple);
    await _pumpBubble(tester, message, MessageTextSelectionController());

    final start = tester.getTopLeft(find.text('First synthetic answer'));
    final mouse = await tester.startGesture(
      start + const Offset(2, 6),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(12, 0));
    await mouse.up();
    await tester.pump();
    expect(find.byIcon(Symbols.check_box), findsNothing);

    final click = await tester.startGesture(
      start + const Offset(2, 6),
      kind: PointerDeviceKind.mouse,
    );
    await click.up();
    await tester.pump();
    expect(find.byIcon(Symbols.check_box), findsOneWidget);
  });
}
