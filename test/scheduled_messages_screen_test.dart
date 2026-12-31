import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/backend/modules/upload_service.dart';
import 'package:komet/core/protocol/opcode_map.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/chat_wallpaper_store.dart';
import 'package:komet/frontend/screens/chats/scheduled_messages_screen.dart';
import 'package:komet/frontend/widgets/message_bubble.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:material_symbols_icons/symbols.dart';

class _FakeScheduledApi extends Api {
  _FakeScheduledApi(this.items);

  final List<Map<String, dynamic>> items;
  final calls = <({int opcode, Map<dynamic, dynamic> payload})>[];

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    calls.add((opcode: opcode, payload: payload));
    if (opcode == Opcode.chatHistory) {
      return Packet(cmd: CmdType.ok, payload: {'messages': items});
    }
    return Packet(cmd: CmdType.ok, payload: const {});
  }
}

void main() {
  Widget wrap(Widget child) => MaterialApp(
    locale: const Locale('ru'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );

  testWidgets('renders scheduled messages as bubbles with date header and fire time', (
    tester,
  ) async {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 14, 35);
    final api = _FakeScheduledApi([
      {
        'id': 1,
        'sender': 10,
        'time': now.millisecondsSinceEpoch - 60000,
        'type': 'USER',
        'text': 'Synthetic scheduled message',
        'delayedAttributes': {
          'timeToFire': tomorrow.millisecondsSinceEpoch,
          'notifySender': false,
        },
      },
    ]);
    final push = StreamController<Packet>.broadcast();
    final uploads = StreamController<UploadJobEvent>.broadcast();

    await tester.pumpWidget(
      wrap(
        ScheduledMessagesScreen(
          chatId: 404,
          accountId: 10,
          chatName: 'Synthetic Chat',
          wallpaper: const ChatWallpaper.none(),
          messages: MessagesModule(api),
          pushStream: push.stream,
          uploadEvents: uploads.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MessageBubble), findsOneWidget);
    expect(find.text('Отправка завтра'), findsOneWidget);
    expect(find.text('14:35'), findsOneWidget);
    expect(find.byIcon(Symbols.notifications_off), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.byType(MessageBubble)));
    await tester.pumpAndSettle();

    expect(find.text('Отправить сейчас'), findsOneWidget);
    expect(find.text('Изменить время'), findsOneWidget);
    expect(find.text('Изменить'), findsOneWidget);
    expect(find.text('Выбрать'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await push.close();
    await uploads.close();
    await api.dispose();
  });

  testWidgets('empty state shows schedule hint and channel title', (
    tester,
  ) async {
    final api = _FakeScheduledApi(const []);
    final push = StreamController<Packet>.broadcast();
    final uploads = StreamController<UploadJobEvent>.broadcast();

    await tester.pumpWidget(
      wrap(
        ScheduledMessagesScreen(
          chatId: 505,
          accountId: 10,
          chatName: 'Synthetic Channel',
          chatType: 'CHANNEL',
          wallpaper: const ChatWallpaper.none(),
          messages: MessagesModule(api),
          pushStream: push.stream,
          uploadEvents: uploads.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Запланированные посты'), findsOneWidget);
    expect(find.text('Нет отложенных сообщений'), findsOneWidget);
    expect(
      find.text('Здесь появятся сообщения, запланированные на потом'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await push.close();
    await uploads.close();
    await api.dispose();
  });
}
