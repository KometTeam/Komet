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
import 'package:visibility_detector/visibility_detector.dart';

const _video = VideoAttachment(
  baseUrl: 'https://example.com/synthetic-portrait.mp4',
  thumbnail: 'https://example.com/synthetic-portrait.jpg',
  videoId: 42,
  videoToken: 'synthetic-token',
  width: 720,
  height: 1280,
  duration: 35000,
);

CachedMessage _message(VideoAttachment video) => CachedMessage(
  id: 'synthetic-portrait-message',
  accountId: 1,
  chatId: 2,
  senderId: 7,
  time: 123456,
  attachments: [video],
);

Future<void> _pump(
  WidgetTester tester, {
  VideoAttachment video = _video,
  double listHeight = 800,
}) async {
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
          child: SizedBox(
            height: listHeight,
            child: LayoutBuilder(
              builder: (context, constraints) => ListView(
                children: [
                  MessageBubble(
                    message: _message(video),
                    isMe: false,
                    myId: 1,
                    chatType: 'DIALOG',
                    listWidth: constraints.maxWidth,
                    listHeight: constraints.maxHeight,
                  ),
                  const SizedBox(height: 400),
                ],
              ),
            ),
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

  testWidgets('a portrait preview fits inside a short chat viewport', (
    tester,
  ) async {
    await _pump(tester, listHeight: 300);
    final detector = find.descendant(
      of: find.byType(VideoBubble),
      matching: find.byType(VisibilityDetector),
    );
    await tester.ensureVisible(detector);
    await tester.pump();

    final viewport = tester.getRect(find.byType(ListView));
    final preview = tester.getRect(detector);
    expect(viewport.size, const Size(800, 300));
    expect(preview.size, const Size(600, 225));
    expect(preview.intersect(viewport), preview);
  });

  testWidgets('video with missing or invalid dimensions uses a 16:9 box', (
    tester,
  ) async {
    for (final (width, height) in [(null, null), (720, null), (0, 1280)]) {
      await _pump(
        tester,
        video: VideoAttachment(
          width: width,
          height: height,
          thumbnail: 'https://example.test/unknown-size.jpg',
        ),
      );
      final box = tester.getSize(find.byType(VideoBubble));
      expect(box, const Size(600, 337.5));
      expect(tester.getSize(find.byType(CachedNetworkImage)), box);
      expect(find.byType(BlurredBackdrop), findsNothing);
    }
  });
}
