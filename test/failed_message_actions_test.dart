import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/frontend/screens/chats/chat/view/message_row_widgets.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/frontend/widgets/message_actions_overlay.dart';
import 'package:komet/main.dart' show accountModule;

CachedMessage _message({int senderId = 101, String status = 'error'}) =>
    CachedMessage(
      id: 'temp_failed_1',
      accountId: 101,
      chatId: 303,
      senderId: senderId,
      text: 'Synthetic failed message',
      time: 1700000000000,
      status: status,
    );

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('ru'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

void main() {
  setUpAll(() {
    accountModule.doubleTapReaction.value;
  });
  test('only an outgoing error is treated as a failed send', () {
    expect(isFailedOutgoingMessage(_message(), 101), isTrue);
    expect(isFailedOutgoingMessage(_message(status: 'pending'), 101), isFalse);
    expect(isFailedOutgoingMessage(_message(senderId: 202), 101), isFalse);
  });

  testWidgets(
    'a failed send has a separate retry button and a delete-only menu',
    (tester) async {
      final selected = ValueNotifier<Set<String>>(const {});
      addTearDown(selected.dispose);
      var retries = 0;

      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 340,
            child: SelectableMessageRow(
              message: _message(),
              outgoing: true,
              failedSend: true,
              selectedIds: selected,
              selectionAnim: kAlwaysDismissedAnimation,
              isSelectionActive: () => false,
              onToggleSelection: () {},
              onEnterSelection: () {},
              onStartTextSelection: (_, _, _) {},
              onDragTextSelection: (_) {},
              onDelete: () {},
              onRetry: () => retries++,
              onReply: () {},
              onForward: () {},
              onMarkUnread: () {},
              onPin: () {},
              onCopyLink: () {},
              extraActions: [
                MessageActionItem(Icons.bookmark, 'Synthetic bookmark', () {}),
              ],
              onReact: (_) {},
              onDoubleTapReact: (_) {},
              isPinned: () => false,
              child: const SizedBox(
                height: 72,
                child: Center(child: Text('failed source row')),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final retry = find.byKey(
        const ValueKey('failed-message-retry-temp_failed_1'),
      );
      expect(retry, findsOneWidget);
      expect(find.text('Отправить повторно'), findsOneWidget);
      await tester.tap(retry);
      await tester.pump(const Duration(milliseconds: 250));
      expect(retries, 1);
      expect(find.text('Удалить'), findsNothing);

      await tester.tap(find.text('failed source row'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 350));

      final sourceOpacity = tester.widget<Opacity>(
        find.byKey(const ValueKey('message-actions-source-temp_failed_1')),
      );
      expect(sourceOpacity.opacity, 0);
      expect(find.text('Ответить'), findsNothing);
      expect(find.text('Переслать'), findsNothing);
      expect(find.text('Непрочитанное'), findsNothing);
      expect(find.text('Synthetic bookmark'), findsNothing);
      expect(find.text('Удалить'), findsOneWidget);
      expect(find.text('Отправить повторно'), findsOneWidget);

      await tester.tapAt(const Offset(4, 4));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final restoredOpacity = tester.widget<Opacity>(
        find.byKey(const ValueKey('message-actions-source-temp_failed_1')),
      );
      expect(restoredOpacity.opacity, 1);
    },
  );
  testWidgets('a normal message exposes and invokes a bookmark action', (
    tester,
  ) async {
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    var saved = 0;
    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 340,
          child: SelectableMessageRow(
            message: const CachedMessage(
              id: '731001',
              accountId: 101,
              chatId: 303,
              senderId: 202,
              text: 'Synthetic message',
              time: 1700000000000,
              status: 'sent',
            ),
            outgoing: false,
            selectedIds: selected,
            selectionAnim: kAlwaysDismissedAnimation,
            isSelectionActive: () => false,
            onToggleSelection: () {},
            onEnterSelection: () {},
            onStartTextSelection: (_, _, _) {},
            onDragTextSelection: (_) {},
            onDelete: () {},
            isPinned: () => false,
            extraActions: [
              MessageActionItem(
                Icons.bookmark,
                'Synthetic bookmark',
                () => saved++,
              ),
            ],
            child: const SizedBox(
              height: 72,
              child: Center(child: Text('normal source row')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('normal source row'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Synthetic bookmark'), findsOneWidget);
    await tester.tap(find.text('Synthetic bookmark'));
    await tester.pumpAndSettle();
    expect(saved, 1);
    expect(find.text('Synthetic bookmark'), findsNothing);
  });
  testWidgets(
    'late menu loading stays dismissed and scope revocation cancels action',
    (tester) async {
      final selected = ValueNotifier<Set<String>>(const {});
      final scope = ValueNotifier<int>(0);
      addTearDown(selected.dispose);
      addTearDown(scope.dispose);
      var invoked = 0;
      var loaded = 0;
      final pending = <Completer<MessageActionItem?>>[];
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 340,
            child: SelectableMessageRow(
              message: const CachedMessage(
                id: '731002',
                accountId: 101,
                chatId: 303,
                senderId: 202,
                text: 'Synthetic message',
                time: 1700000000000,
                status: 'sent',
              ),
              outgoing: false,
              selectedIds: selected,
              selectionAnim: kAlwaysDismissedAnimation,
              isSelectionActive: () => false,
              onToggleSelection: () {},
              onEnterSelection: () {},
              onStartTextSelection: (_, _, _) {},
              onDragTextSelection: (_) {},
              onDelete: () {},
              isPinned: () => false,
              loadExtraAction: () {
                loaded++;
                final request = Completer<MessageActionItem?>();
                pending.add(request);
                return request.future;
              },
              extraActionScopeChanges: scope,
              child: const SizedBox(
                height: 72,
                child: Center(child: Text('async source row')),
              ),
            ),
          ),
        ),
      );

      Future<void> open() async {
        await tester.tap(find.text('async source row'));
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 350));
      }

      MessageActionItem action(String label) =>
          MessageActionItem(Icons.bookmark, label, () => invoked++);

      await open();
      expect(loaded, 1);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      pending[0].complete(action('Stale action'));
      await tester.pump();
      expect(find.text('Stale action'), findsNothing);

      await open();
      expect(loaded, 2);
      pending[1].complete(action('Current action'));
      await tester.pumpAndSettle();
      expect(find.text('Current action'), findsOneWidget);
      await tester.tap(find.text('Current action'));
      await tester.pump();
      scope.value++;
      await tester.pumpAndSettle();
      expect(invoked, 0);
      expect(find.text('Current action'), findsNothing);

      await open();
      expect(loaded, 3);
      scope.value++;
      await tester.pumpAndSettle();
      pending[2].complete(action('Revoked action'));
      await tester.pump();
      expect(find.text('Revoked action'), findsNothing);
      expect(invoked, 0);
    },
  );
}
