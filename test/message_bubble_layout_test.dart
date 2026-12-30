import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/config/komet_settings.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/bubble_context.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/photo_bubble.dart';
import 'package:komet/frontend/widgets/message_bubble.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/models/attachment.dart';
import 'package:komet/frontend/widgets/avatar_palette.dart';

const int _me = 1;
const int _peer = 7;
const int _longNamePeer = 8;
const String _longName = 'Эмма Гавва - автор каналов - Стихомама - Некто';
const double _photoWidth = 240;
const double _maxBubbleWidth = 324;

CachedMessage _message({
  required String text,
  bool withReply = false,
  int senderId = _peer,
  String replyText = 'Пётр Синицын написал очень длинный ответ',
}) => CachedMessage(
  id: '1',
  accountId: _me,
  chatId: 2,
  senderId: senderId,
  text: text,
  time: DateTime(2026, 1, 1, 5, 46).millisecondsSinceEpoch,
  status: 'sent',
  payload: withReply
      ? {
          'link': {
            'type': 'REPLY',
            'message': {
              'id': '9',
              'sender': _me,
              'text': replyText,
              'time': 0,
              'attaches': [],
            },
          },
        }
      : null,
);

CachedMessage _photoReply() => CachedMessage(
  id: '1',
  accountId: _me,
  chatId: 2,
  senderId: _peer,
  text: 'Вот те раз, не может быть',
  time: DateTime(2026, 1, 1, 5, 46).millisecondsSinceEpoch,
  status: 'sent',
  attachments: [
    PhotoAttachment(
      baseUrl: 'https://example.com/synthetic.jpg',
      width: _photoWidth.toInt(),
      height: 240,
    ),
  ],
  payload: {
    'link': {
      'type': 'REPLY',
      'message': {
        'id': '9',
        'sender': _me,
        'text':
            'Эта функция, она для «спамеров - скамеров» и «мутных - анонимов»',
        'time': 0,
        'attaches': [],
      },
    },
  },
);

CachedMessage _photoWithCaption(
  String caption, {
  int senderId = _peer,
  double photoWidth = _photoWidth,
}) => CachedMessage(
  id: '1',
  accountId: _me,
  chatId: 2,
  senderId: senderId,
  text: caption,
  time: DateTime(2026, 1, 1, 5, 46).millisecondsSinceEpoch,
  status: 'sent',
  attachments: [
    PhotoAttachment(
      baseUrl: 'https://example.com/synthetic.jpg',
      width: photoWidth.toInt(),
      height: 240,
    ),
  ],
);

Future<void> _pumpColumn(
  WidgetTester tester,
  List<CachedMessage> messages, {
  required String chatType,
  double textScale = 1,
  Set<int> separatorsBefore = const {},
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < messages.length; i++)
                MessageBubble(
                  key: ValueKey('bubble$i'),
                  message: messages[i],
                  prevMessage: i > 0 ? messages[i - 1] : null,
                  nextMessage: i < messages.length - 1 ? messages[i + 1] : null,
                  separatedAbove: separatorsBefore.contains(i),
                  separatedBelow: separatorsBefore.contains(i + 1),
                  isMe: false,
                  myId: _me,
                  chatType: chatType,
                ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Rect _bubbleRect(WidgetTester tester, int index, String text) {
  final label = find.descendant(
    of: find.byKey(ValueKey('bubble$index')),
    matching: find.textContaining(text, findRichText: true),
  );
  final box = find.ancestor(of: label, matching: find.byType(Container)).first;
  return tester.getTopLeft(box) & tester.getSize(box);
}

Rect _backgroundRect(WidgetTester tester, int index) {
  final box = find
      .descendant(
        of: find.byKey(ValueKey('bubble$index')),
        matching: find.byType(Container),
      )
      .first;
  return tester.getTopLeft(box) & tester.getSize(box);
}

List<double> _gaps(WidgetTester tester, int count) => [
  for (var i = 0; i < count - 1; i++)
    _backgroundRect(tester, i + 1).top - _backgroundRect(tester, i).bottom,
];

CachedMessage _streamMessage(
  int index, {
  required int senderId,
  required int minute,
  String? text,
  List<MessageAttachment>? attachments,
}) => CachedMessage(
  id: '$index',
  accountId: _me,
  chatId: 2,
  senderId: senderId,
  text: text,
  time: DateTime(2026, 1, 1, 12, minute, index).millisecondsSinceEpoch,
  status: 'sent',
  attachments: attachments,
);

const _call = [CallAttachment(isVideo: false, durationMs: 42000)];

Future<void> _pumpBubble(
  WidgetTester tester,
  CachedMessage message, {
  String chatType = 'CHAT',
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: MessageBubble(
            message: message,
            isMe: false,
            myId: _me,
            chatType: chatType,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Rect _rectOf(WidgetTester tester, Finder finder) {
  final size = tester.getSize(finder);
  final topLeft = tester.getTopLeft(finder);
  return topLeft & size;
}

Rect _clockRect(WidgetTester tester) {
  var rect = Rect.zero;
  for (final element in find.textContaining('05:46').evaluate()) {
    final box = element.renderObject! as RenderBox;
    final candidate = box.localToGlobal(Offset.zero) & box.size;
    if (candidate.right > rect.right) rect = candidate;
  }
  return rect;
}

void main() {
  setUp(() {
    ContactCache.put(_peer, 'Пётр Синицын');
    ContactCache.put(_longNamePeer, _longName);
  });

  testWidgets('a long sender name pushes the clock to the bubble edge', (
    tester,
  ) async {
    await _pumpBubble(tester, _message(text: 'нет'));

    final header = _rectOf(tester, find.text('Пётр Синицын'));
    final clock = _clockRect(tester);
    final body = _rectOf(
      tester,
      find.textContaining('нет', findRichText: true),
    );

    expect(header.width, greaterThan(body.width));
    expect(clock.right, closeTo(header.right, 1));
  });

  testWidgets('a short reply quote fills the width the sender name opened up', (
    tester,
  ) async {
    await _pumpBubble(
      tester,
      _message(text: 'нет', withReply: true, replyText: 'ок'),
    );

    final header = _rectOf(tester, find.text('Пётр Синицын'));
    final label = _rectOf(tester, find.text('Вы'));
    final quote = _rectOf(
      tester,
      find
          .ancestor(of: find.text('Вы'), matching: find.byType(Container))
          .first,
    );
    final clock = _clockRect(tester);

    expect(quote.right, greaterThan(label.right));
    expect(quote.right, closeTo(header.right, 1));
    expect(clock.right, closeTo(header.right, 1));
  });

  testWidgets('a long reply quote widens the bubble past its own text', (
    tester,
  ) async {
    await _pumpBubble(tester, _message(text: 'т'));
    final withoutReply = _clockRect(tester).right;

    await _pumpBubble(tester, _message(text: 'т', withReply: true));

    final header = _rectOf(tester, find.text('Пётр Синицын'));
    final quote = _rectOf(
      tester,
      find
          .ancestor(of: find.text('Вы'), matching: find.byType(Container))
          .first,
    );
    final clock = _clockRect(tester);

    expect(clock.right, greaterThan(withoutReply + 40));
    expect(quote.right, greaterThan(header.right));
    expect(clock.right, closeTo(quote.right, 1));
    expect(quote.width, lessThanOrEqualTo(_maxBubbleWidth * 0.75 + 1));
  });

  testWidgets('grouped bubbles keep the same gap with and without avatars', (
    tester,
  ) async {
    final stream = [
      for (var i = 0; i < 4; i++)
        CachedMessage(
          id: '$i',
          accountId: _me,
          chatId: 2,
          senderId: 404,
          text: 'm$i',
          time: DateTime(2026, 1, 1, 12, 54).millisecondsSinceEpoch + i * 1000,
          status: 'sent',
        ),
    ];

    double gapAt(WidgetTester tester, int index) =>
        _bubbleRect(tester, index + 1, 'm${index + 1}').top -
        _bubbleRect(tester, index, 'm$index').bottom;

    await _pumpColumn(tester, stream, chatType: 'DIALOG', textScale: 0.35);
    final dialogGaps = [for (var i = 0; i < 3; i++) gapAt(tester, i)];

    await _pumpColumn(tester, stream, chatType: 'CHAT', textScale: 0.35);
    final groupGaps = [for (var i = 0; i < 3; i++) gapAt(tester, i)];

    expect(dialogGaps, everyElement(2.0));
    expect(groupGaps, dialogGaps);
  });

  testWidgets('звонки одного человека подряд стоят вплотную, как текст', (
    tester,
  ) async {
    final calls = [
      for (var i = 0; i < 3; i++)
        _streamMessage(i, senderId: _peer, minute: 54, attachments: _call),
    ];

    await _pumpColumn(tester, calls, chatType: 'DIALOG', textScale: 0.35);

    expect(_gaps(tester, calls.length), everyElement(2.0));
  });

  testWidgets('между группами один и тот же зазор при любых соседях', (
    tester,
  ) async {
    final stream = [
      _streamMessage(0, senderId: _peer, minute: 50, text: 'a0'),
      _streamMessage(1, senderId: 404, minute: 51, text: 'b1'),
      _streamMessage(2, senderId: 404, minute: 51, text: 'b2'),
      _streamMessage(3, senderId: _peer, minute: 52, attachments: _call),
      _streamMessage(4, senderId: 404, minute: 53, text: 'b4'),
    ];

    await _pumpColumn(tester, stream, chatType: 'DIALOG', textScale: 0.35);

    expect(_gaps(tester, stream.length), [8.0, 2.0, 8.0, 8.0]);
  });

  testWidgets('пауза дольше пяти минут начинает группу с именем и аватаркой', (
    tester,
  ) async {
    final stream = [
      _streamMessage(0, senderId: _peer, minute: 10, text: 'first'),
      _streamMessage(1, senderId: _peer, minute: 20, text: 'second'),
    ];

    await _pumpColumn(tester, stream, chatType: 'CHAT');

    expect(find.text('Пётр Синицын'), findsNWidgets(2));
    expect(find.byType(LetterAvatar), findsNWidgets(2));
    expect(
      _bubbleRect(tester, 1, 'second').top -
          _bubbleRect(tester, 0, 'first').bottom,
      8.0,
    );
  });

  testWidgets('разделитель между сообщениями разбивает группу', (tester) async {
    final stream = [
      _streamMessage(0, senderId: _peer, minute: 10, text: 'before'),
      _streamMessage(1, senderId: _peer, minute: 10, text: 'after'),
    ];

    await _pumpColumn(tester, stream, chatType: 'CHAT');
    expect(find.text('Пётр Синицын'), findsOneWidget);
    expect(find.byType(LetterAvatar), findsOneWidget);

    await _pumpColumn(tester, stream, chatType: 'CHAT', separatorsBefore: {1});
    expect(find.text('Пётр Синицын'), findsNWidgets(2));
    expect(find.byType(LetterAvatar), findsNWidgets(2));
  });

  testWidgets('a reply above a photo stays inside the photo width', (
    tester,
  ) async {
    await _pumpBubble(tester, _photoReply());

    final quote = _rectOf(
      tester,
      find
          .ancestor(of: find.text('Вы'), matching: find.byType(Container))
          .first,
    );
    final photo = _rectOf(tester, find.byType(PhotoBubble));

    expect(quote.left, closeTo(photo.left + 8, 1));
    expect(quote.right, closeTo(photo.right - 8, 1));
  });

  testWidgets('a bubble without a header or reply still hugs its text', (
    tester,
  ) async {
    await _pumpBubble(tester, _message(text: 'нет', senderId: 404));

    final clock = _clockRect(tester);
    final body = _rectOf(
      tester,
      find.textContaining('нет', findRichText: true),
    );

    expect(clock.left, closeTo(body.right + 8, 1));
    expect(clock.center.dy, closeTo(body.center.dy, 4));
  });

  testWidgets('часы с секундами ни на какой длине не наезжают на текст', (
    tester,
  ) async {
    KometSettings.fullTimestamp.value = true;
    addTearDown(() => KometSettings.fullTimestamp.value = false);

    for (var n = 8; n <= 44; n++) {
      await _pumpBubble(
        tester,
        _message(text: 'ф' * n, senderId: 404),
        chatType: 'DIALOG',
      );

      final clock = _clockRect(tester);
      final body = _rectOf(
        tester,
        find.textContaining('ф', findRichText: true),
      );
      final singleLine = body.height < 30;
      if (!singleLine) continue;

      final besideText = clock.left + 1 >= body.right;
      final belowText = clock.top + 1 >= body.bottom;
      expect(
        besideText || belowText,
        isTrue,
        reason:
            'ф x $n: часы $clock перекрывают строку $body '
            '(ширина пузыря ${clock.right - body.left})',
      );
    }
  });

  testWidgets('the clock drops below wrapped text instead of widening it', (
    tester,
  ) async {
    await _pumpBubble(
      tester,
      _message(text: '${'ф' * 14}\n${'ф' * 14}', senderId: 404),
      chatType: 'DIALOG',
    );

    final clock = _clockRect(tester);
    final body = _rectOf(tester, find.textContaining('ф', findRichText: true));

    expect(clock.top, greaterThanOrEqualTo(body.bottom - 2));
    expect(clock.right, lessThanOrEqualTo(body.right + 1));
  });

  testWidgets('подпись к фото занимает всю ширину, часы не режут строки', (
    tester,
  ) async {
    await _pumpBubble(
      tester,
      _photoWithCaption('Приглашаю к сотрудничеству, ${'словo ' * 12}конец'),
      chatType: 'DIALOG',
    );

    final caption = _rectOf(
      tester,
      find.textContaining('Приглашаю', findRichText: true),
    );
    final photo = _rectOf(tester, find.byType(PhotoBubble));
    final clock = _clockRect(tester);

    expect(
      caption.width,
      closeTo(
        photo.width -
            BubbleContext.captionPaddingHorizontal -
            BubbleContext.captionPaddingRight,
        0.5,
      ),
    );
    const metaInset = 4.0;
    expect(clock.right, closeTo(caption.right - metaInset, 1));
  });

  testWidgets('длинное имя отправителя не растягивает баббл шире фото', (
    tester,
  ) async {
    await _pumpBubble(
      tester,
      _photoWithCaption(
        'Подпись к фото',
        senderId: _longNamePeer,
        photoWidth: 180,
      ),
    );

    final photo = _rectOf(tester, find.byType(PhotoBubble));
    final name = _rectOf(tester, find.text(_longName));

    expect(photo.width, closeTo(_maxBubbleWidth * 180 / 240, 0.5));
    expect(name.right, lessThanOrEqualTo(photo.right + 1));
  });

  testWidgets('узкое фото с подписью не делает баббл уже минимума', (
    tester,
  ) async {
    await _pumpBubble(
      tester,
      _photoWithCaption('Короткая подпись', photoWidth: 90),
    );

    final photo = _rectOf(tester, find.byType(PhotoBubble));

    expect(photo.width, closeTo(BubbleContext.captionedMediaMinWidth, 0.5));
  });

  testWidgets('узкое фото без подписи остаётся узким', (tester) async {
    await _pumpBubble(tester, _photoWithCaption('', photoWidth: 60));

    final photo = _rectOf(tester, find.byType(PhotoBubble));

    expect(photo.width, closeTo(BubbleContext.photoMinSize, 0.5));
  });
}
