import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/config/komet_settings.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/blurred_backdrop.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/video_bubble.dart';
import 'package:komet/frontend/widgets/message_bubble.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/models/attachment.dart';

const _video = VideoAttachment(
  baseUrl: 'https://example.com/synthetic-portrait.mp4',
  thumbnail: 'https://example.com/synthetic-portrait.jpg',
  videoId: 42,
  videoToken: 'synthetic-token',
  width: 720,
  height: 1280,
  duration: 35000,
);

CachedMessage _message() => CachedMessage(
  id: 'synthetic-portrait-message',
  accountId: 1,
  chatId: 2,
  senderId: 7,
  time: 123456,
  attachments: const [_video],
);

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 1600);
  tester.view.devicePixelRatio = 2;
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
            message: _message(),
            isMe: false,
            myId: 1,
            chatType: 'DIALOG',
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() => KometSettings.autoDownloadVideo.value = true);
  tearDown(() => KometSettings.autoDownloadVideo.value = true);

  testWidgets('a 9:16 video keeps its whole frame on a wide window', (
    tester,
  ) async {
    await _pump(tester);

    expect(find.byType(BlurredBackdrop), findsOneWidget);
    final preview = tester.widget<CachedNetworkImage>(
      find.descendant(
        of: find.byType(VideoBubble),
        matching: find.byType(CachedNetworkImage),
      ),
    );
    expect(preview.width, closeTo(337.5, 0.1));
    expect(preview.height, 600);
  });
}
