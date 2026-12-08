import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/core/config/app_composer_style.dart';
import 'package:komet/frontend/screens/chats/chat/mention_panel_controller.dart';
import 'package:komet/frontend/screens/chats/chat/view/composer_metrics.dart';
import 'package:komet/frontend/screens/chats/chat/view/mention_panel_view.dart';
import 'package:komet/frontend/widgets/mention_suggestions_panel.dart';
import 'package:komet/frontend/widgets/verified_mark.dart';
import 'package:komet/l10n/app_localizations.dart';

const int _me = 700100;

ChatMemberEntry _member(
  int id,
  String name, {
  bool contact = false,
  bool verified = false,
}) => ChatMemberEntry(
  id: id,
  fullName: name,
  presenceStatus: 0,
  isContact: contact,
  verified: verified,
);

class _Harness {
  _Harness({List<ChatMemberEntry>? members, this.self, String text = '@'}) {
    value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    controller = MentionPanelController(
      vsync: const TestVSync(),
      chatId: 700900,
      enabled: () => true,
      selfId: () => _me,
      valueOf: () => value,
      onSelected: (candidate, _) => picked.add(candidate),
      loadPage: (chatId, marker, count) async => marker == 0
          ? ChatMembersPage(members: members ?? const [], marker: 1)
          : const ChatMembersPage(members: [], marker: 1),
      loadSelf: self == null ? null : () async => self,
    );
  }

  final MentionCandidate? self;
  late TextEditingValue value;
  late final MentionPanelController controller;
  final picked = <MentionCandidate>[];

  void type(String text) {
    value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    controller.update();
  }

  Future<List<MentionCandidate>> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    return controller.matches.value;
  }
}

void main() {
  group('MentionPanelController', () {
    test('lists contacts first, then others, and you last', () async {
      final harness = _Harness(
        members: [
          _member(_me, 'Синтетический Я'),
          _member(700201, 'Борис Тестов'),
          _member(700202, 'Анна Пробная', contact: true),
        ],
      );
      addTearDown(harness.controller.dispose);
      harness.controller.update();

      final found = await harness.settle();

      expect(found.map((c) => c.id), [700202, 700201, _me]);
      expect(found.last.isSelf, isTrue);
      expect(found.take(2).any((c) => c.isSelf), isFalse);
    });

    test('you can be found by name and picked', () async {
      final harness = _Harness(
        members: [
          _member(_me, 'Синтетический Я'),
          _member(700201, 'Борис Тестов'),
        ],
      );
      addTearDown(harness.controller.dispose);
      harness.type('@син');

      final found = await harness.settle();
      expect(found.map((c) => c.id), [_me]);

      harness.controller.select(found.single);
      expect(harness.picked.single.id, _me);
    });

    test('you are offered even before your page of members arrives', () async {
      final harness = _Harness(
        members: [_member(700201, 'Борис Тестов')],
        self: const MentionCandidate(id: _me, name: 'Синтетический Я'),
      );
      addTearDown(harness.controller.dispose);
      harness.controller.update();

      final found = await harness.settle();

      expect(found.map((c) => c.id), [700201, _me]);
      expect(found.last.isSelf, isTrue);
    });

    test('a profile of another account is not offered as you', () async {
      final harness = _Harness(
        members: [_member(700201, 'Борис Тестов')],
        self: const MentionCandidate(id: 700999, name: 'Чужой профиль'),
      );
      addTearDown(harness.controller.dispose);
      harness.controller.update();

      expect((await harness.settle()).map((c) => c.id), [700201]);
    });

    test('carries the verified mark from the member list', () async {
      final harness = _Harness(
        members: [
          _member(700201, 'Официальный Бот', verified: true),
          _member(700202, 'Обычный Участник'),
        ],
      );
      addTearDown(harness.controller.dispose);
      harness.controller.update();

      final found = await harness.settle();

      expect(
        {for (final c in found) c.id: c.verified},
        {700201: true, 700202: false},
      );
    });

    test('a page that lands after dispose is ignored', () async {
      final page = Completer<ChatMembersPage?>();
      final controller = MentionPanelController(
        vsync: const TestVSync(),
        chatId: 700900,
        enabled: () => true,
        selfId: () => _me,
        valueOf: () => const TextEditingValue(
          text: '@',
          selection: TextSelection.collapsed(offset: 1),
        ),
        onSelected: (_, _) {},
        loadPage: (_, _, _) => page.future,
      );
      controller.update();
      controller.dispose();

      page.complete(
        ChatMembersPage(members: [_member(700201, 'Поздний')], marker: 1),
      );
      await Future<void>.delayed(Duration.zero);
    });
  });

  group('ComposerMetrics', () {
    test('the glossy tray tucks down to the middle of the input pill', () {
      final metrics = ComposerMetrics.of(ComposerStyle.glossy);
      expect(
        metrics.trayTuck,
        metrics.barVerticalInset + metrics.controlSize / 2,
      );
      expect(metrics.trayHidesAction, isTrue);
      expect(metrics.traySideInset, metrics.barSideInset);
    });

    test('the flat tray sits on top of the bar and keeps the button', () {
      final metrics = ComposerMetrics.of(ComposerStyle.materialYou);
      expect(metrics.trayTuck, 0);
      expect(metrics.trayHidesAction, isFalse);
    });
  });

  group('MentionSuggestionTile', () {
    Future<void> pump(WidgetTester tester, MentionCandidate candidate) =>
        tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: MentionSuggestionTile(candidate: candidate, onTap: () {}),
            ),
          ),
        );

    testWidgets('shows the verified mark only for verified people', (
      tester,
    ) async {
      await pump(
        tester,
        const MentionCandidate(id: 1, name: 'Официальный', verified: true),
      );
      expect(find.byType(VerifiedMark), findsOneWidget);

      await pump(tester, const MentionCandidate(id: 2, name: 'Обычный'));
      expect(find.byType(VerifiedMark), findsNothing);
    });

    testWidgets('marks your own row', (tester) async {
      await pump(
        tester,
        const MentionCandidate(id: _me, name: 'Синтетический Я', isSelf: true),
      );
      expect(find.text('это вы'), findsOneWidget);
    });
  });

  group('ComposerTray', () {
    testWidgets('stays out of the tree while closed and reserves the tuck', (
      tester,
    ) async {
      final anim = AnimationController(vsync: const TestVSync());
      addTearDown(anim.dispose);
      final metrics = ComposerMetrics.of(ComposerStyle.glossy);
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.bottomCenter,
            child: ComposerTray(
              animation: anim,
              metrics: metrics,
              child: const SizedBox(
                key: Key('list'),
                width: double.infinity,
                height: 100,
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('list')), findsNothing);

      anim.value = 1;
      await tester.pump();
      final list = tester.getRect(find.byKey(const Key('list')));
      final tray = tester.getRect(find.byType(ComposerTray));
      expect(tray.bottom - list.bottom, metrics.trayTuck);
      expect(list.left - tray.left, metrics.traySideInset);
    });
  });
}
