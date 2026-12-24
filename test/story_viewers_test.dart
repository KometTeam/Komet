import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/messages.dart' show ContactCache;
import 'package:komet/backend/modules/stories.dart';
import 'package:komet/core/protocol/opcode_map.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/frontend/screens/stories/story_viewers_popover.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/models/story.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StatsApi extends Api {
  final requests = <(int, Map<dynamic, dynamic>)>[];

  @override
  SessionState get state => SessionState.online;

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    requests.add((opcode, payload));
    return Packet(
      cmd: 1,
      seq: 1,
      opcode: opcode,
      payload: {
        'storyDetailedStats': [
          {
            'userId': 301,
            'reaction': {'reactionType': 0, 'id': '❤️'},
          },
          {'userId': 302},
          {'reaction': null},
        ],
        'marker': 77,
      },
    );
  }
}

StoryViewersPage _page(int from, int count, {int nextMarker = 0}) =>
    StoryViewersPage(
      viewers: [
        for (var i = from; i < from + count; i++) StoryViewer(userId: i),
      ],
      nextMarker: nextMarker,
    );

final _ru = lookupAppLocalizations(const Locale('ru'));

void main() {
  test('viewers are requested by story, filter and marker', () async {
    final api = _StatsApi();
    final page = await StoriesModule(
      api,
    ).loadViewers(9001, filter: StoryViewersFilter.reacted, marker: 5);

    final (opcode, payload) = api.requests.single;
    expect(opcode, Opcode.storiesGetDetailedStats);
    expect(payload, {'storyId': 9001, 'marker': 5, 'filter': 1});
    expect(page.viewers.map((v) => v.userId), [301, 302]);
    expect(page.viewers.first.reaction?.id, '❤️');
    expect(page.viewers.last.reaction, isNull);
    expect(page.nextMarker, 77);
  });

  test('an answer without a marker is the last page', () {
    expect(StoryViewersPage.fromMap({'storyDetailedStats': []}).nextMarker, 0);
    expect(StoryViewersPage.fromMap(null).viewers, isEmpty);
  });

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    for (var id = 1000; id < 1060; id++) {
      ContactCache.put(id, 'Synthetic $id');
      ContactCache.putOptions(id, const {});
    }
  });

  Future<List<int?>> openPopover(
    WidgetTester tester,
    StoryViewersLoader load,
  ) async {
    final picked = <int?>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => picked.add(
                await showStoryViewers(
                  context,
                  anchor: const Rect.fromLTWH(10, 540, 60, 44),
                  expectedCount: 1,
                  emptyText: 'nobody',
                  load: load,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return picked;
  }

  testWidgets('the list opens above the counter and returns the tapped user', (
    tester,
  ) async {
    final answer = Completer<StoryViewersPage>();
    final picked = await openPopover(tester, (_) => answer.future);
    expect(find.text('Synthetic 1000'), findsNothing);

    answer.complete(_page(1000, 2));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic 1000'), findsOneWidget);
    expect(find.text('Synthetic 1001'), findsOneWidget);
    expect(
      tester.getBottomLeft(find.byType(ListView)).dy,
      lessThanOrEqualTo(540),
    );

    await tester.tap(find.text('Synthetic 1001'));
    await tester.pumpAndSettle();
    expect(picked, [1001]);
  });

  testWidgets('further pages load on scroll and repeats end the list', (
    tester,
  ) async {
    final markers = <int>[];
    await openPopover(tester, (marker) async {
      markers.add(marker);
      return switch (marker) {
        0 => _page(1000, 30, nextMarker: 1),
        1 => _page(1025, 20, nextMarker: 2),
        _ => _page(1000, 30, nextMarker: 3),
      };
    });
    await tester.pumpAndSettle();
    expect(markers, [0]);

    for (var i = 0; i < 8; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    expect(markers, [0, 1, 2]);
    expect(find.text('Synthetic 1044'), findsOneWidget);
  });

  testWidgets('an empty list says so', (tester) async {
    await openPopover(tester, (_) async => const StoryViewersPage());
    await tester.pumpAndSettle();
    expect(find.text('nobody'), findsOneWidget);
  });

  testWidgets('a failed load can be retried', (tester) async {
    var attempts = 0;
    await openPopover(tester, (_) async {
      if (attempts++ == 0) throw const PacketError('synthetic');
      return _page(1000, 1);
    });
    await tester.pumpAndSettle();
    expect(find.text(_ru.storyViewersFailed), findsOneWidget);

    await tester.tap(find.text(_ru.storyViewersFailed));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic 1000'), findsOneWidget);
  });
}
