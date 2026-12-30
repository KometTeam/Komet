import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/frontend/widgets/message_bubble.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/backend/modules/polls.dart';
import 'package:komet/main.dart' show api, pollsModule;
import 'package:komet/frontend/screens/chats/poll_create_screen.dart';
import 'package:komet/frontend/widgets/poll_voters_sheet.dart';
import 'package:komet/models/attachment.dart';
import 'package:komet/models/poll.dart';

Map<String, dynamic> _syntheticPoll({required int settings}) => {
  '_type': 'POLL',
  'pollId': 900001,
  'title': 'Synthetic question',
  'settings': settings,
  'version': 2,
  'answers': [
    {'answerId': 1, 'text': 'First synthetic answer'},
    {'answerId': 2, 'text': 'Second synthetic answer'},
  ],
  'state': {
    'total': 1,
    'result': [
      {
        'answerId': 1,
        'voteCount': 0,
        'votes': <Object>[],
        'rate': 0,
        'options': 0,
      },
      {
        'answerId': 2,
        'voteCount': 1,
        'votes': [
          {'userId': 4242, 'timestamp': 1700000000000},
        ],
        'rate': 100,
        'options': 1,
      },
    ],
    'voterPreviewIds': [4242],
  },
};

void main() {
  setUpAll(() => api.state);

  group('poll settings bits', () {
    test('default MAX poll shows voters and allows changing the answer', () {
      final poll = Poll.fromServerMap(_syntheticPoll(settings: 4));
      expect(poll.isAnonymous, isFalse);
      expect(poll.isMultiple, isFalse);
      expect(poll.isClosed, isFalse);
      expect(poll.settings & PollSettings.canChangeAnswer, isNot(0));
    });

    test('anonymous multiple-choice poll', () {
      final poll = Poll.fromServerMap(_syntheticPoll(settings: 3));
      expect(poll.isAnonymous, isTrue);
      expect(poll.isMultiple, isTrue);
      expect(poll.isClosed, isFalse);
    });

    test('ended poll keeps its other flags', () {
      final poll = Poll.fromServerMap(_syntheticPoll(settings: 12));
      expect(poll.isClosed, isTrue);
      expect(poll.isAnonymous, isFalse);
      expect(poll.withSettings(4).isClosed, isFalse);
    });

    test('only open polls that show voters and have no cover can be ended', () {
      expect(PollsModule.canEnd(0, hasCover: false), isTrue);
      expect(
        PollsModule.canEnd(PollSettings.canChangeAnswer, hasCover: false),
        isTrue,
      );
      expect(
        PollsModule.canEnd(PollSettings.multiple, hasCover: false),
        isTrue,
      );
      expect(
        PollsModule.canEnd(PollSettings.anonymous, hasCover: false),
        isFalse,
      );
      expect(PollsModule.canEnd(5, hasCover: false), isFalse);
      expect(PollsModule.canEnd(12, hasCover: false), isFalse);
      expect(PollsModule.canEnd(4, hasCover: true), isFalse);
    });

    test('poll attachment keeps the server snapshot for offline display', () {
      final attachment = PollAttachment.fromMap(_syntheticPoll(settings: 4));
      final snapshot = attachment.snapshot;
      expect(snapshot, isNotNull);
      expect(snapshot!.answers.map((a) => a.text), [
        'First synthetic answer',
        'Second synthetic answer',
      ]);
      expect(snapshot.total, 1);
      final restored = PollAttachment.fromMap(attachment.toMap());
      expect(restored.snapshot?.answers, hasLength(2));
      expect(
        const PollAttachment(pollId: 900001, title: 'Pending').snapshot,
        isNull,
      );
    });

    test('poll attachment carries settings from the message', () {
      final attachment = PollAttachment.fromMap(_syntheticPoll(settings: 12));
      expect(attachment.settings & PollSettings.closed, isNot(0));
      expect(attachment.toMap()['settings'], 12);
    });
  });

  test('voters keep their vote time', () {
    final poll = Poll.fromServerMap(_syntheticPoll(settings: 4));
    final answer = poll.answers.last;
    expect(answer.mine, isTrue);
    expect(answer.votes, [4242]);
    expect(answer.voters.single.timestamp, 1700000000000);
    expect(poll.votedBy(4242), isTrue);
    expect(poll.answers.first.voters, isEmpty);
  });

  testWidgets('poll with a cover shows the photo, description and question', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('synthetic_poll');
    addTearDown(() => directory.deleteSync(recursive: true));
    final cover = File('${directory.path}/cover.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 8, height: 6)));

    final message = CachedMessage(
      id: '900002',
      accountId: 1,
      chatId: 2,
      senderId: 3,
      text: 'Synthetic description',
      time: DateTime(2026, 1, 2, 5, 46).millisecondsSinceEpoch,
      attachments: [
        PhotoAttachment(localPath: cover.path, width: 400, height: 300),
        PollAttachment.fromMap(_syntheticPoll(settings: 4)),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageBubble(
              message: message,
              isMe: false,
              myId: 1,
              chatType: 'CHAT',
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Synthetic question'), findsOneWidget);
    expect(find.text('Second synthetic answer'), findsOneWidget);
    expect(find.text('Loading poll…'), findsNothing);
    expect(
      find.text('Synthetic description', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(MessageBubble),
        matching: find.byType(Image),
      ),
      findsWidgets,
    );
  });

  testWidgets('voters sheet lists votes and lets the author end the poll', (
    tester,
  ) async {
    pollsModule.putForTesting(Poll.fromServerMap(_syntheticPoll(settings: 4)));
    SharedPreferences.setMockInitialValues({});
    ContactCache.put(4242, 'Synthetic voter');
    var ended = 0;

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PollVotersSheet(
            chatId: 2,
            messageId: '900002',
            pollId: 900001,
            myId: 1,
            onEnd: () async {
              ended++;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('1 vote'), findsOneWidget);
    expect(find.text('SECOND SYNTHETIC ANSWER'), findsOneWidget);
    expect(find.text('FIRST SYNTHETIC ANSWER'), findsNothing);
    expect(find.text('1 vote · 100%'), findsOneWidget);
    expect(find.text('Synthetic voter'), findsOneWidget);

    await tester.tap(find.text('End poll'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End poll').last);
    await tester.pumpAndSettle();
    expect(ended, 1);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('create sheet builds a draft with MAX defaults', (tester) async {
    PollDraft? draft;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => draft = await showCreatePollSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Synthetic question');
    await tester.enterText(fields.at(1), 'Only synthetic answer');
    await tester.pump();
    expect(find.text('You can add 11 more answers'), findsOneWidget);

    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(draft, isNotNull);
    expect(draft!.title, 'Synthetic question');
    expect(draft!.answers, ['Only synthetic answer']);
    expect(draft!.showVoters, isTrue);
    expect(draft!.multiple, isFalse);
    expect(draft!.canChangeAnswer, isTrue);
    expect(draft!.cover, isNull);
  });
}
