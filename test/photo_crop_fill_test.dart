import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/config/komet_settings.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/blurred_backdrop.dart';
import 'package:komet/frontend/widgets/message_bubble.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/models/attachment.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

const int _me = 1;
const int _peer = 7;

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String directory;

  _SyntheticPathProvider(this.directory);

  @override
  Future<String?> getTemporaryPath() async => directory;

  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

CachedMessage _photo(int width, int height, {String? caption}) =>
    CachedMessage(
      id: '1',
      accountId: _me,
      chatId: 2,
      senderId: _peer,
      text: caption,
      time: DateTime(2026, 1, 1, 5, 46).millisecondsSinceEpoch,
      status: 'sent',
      attachments: [
        PhotoAttachment(
          baseUrl: 'https://example.com/synthetic-$width-$height.jpg',
          width: width,
          height: height,
        ),
      ],
    );

Future<void> _pumpBubble(
  WidgetTester tester,
  CachedMessage message, {
  Size physicalSize = const Size(1080, 2400),
  double devicePixelRatio = 2.5,
}) async {
  tester.view.physicalSize = physicalSize;
  tester.view.devicePixelRatio = devicePixelRatio;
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
            chatType: 'DIALOG',
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

CachedNetworkImage _networkImage(WidgetTester tester) =>
    tester.widget<CachedNetworkImage>(find.byType(CachedNetworkImage));

void _expectDecodeKeepsAspect(CachedNetworkImage image, double aspect) {
  final ratio = image.memCacheWidth! / image.memCacheHeight!;
  expect(ratio, closeTo(aspect, aspect * 0.01));
}

void main() {
  late Directory cache;

  setUp(() {
    cache = Directory.systemTemp.createTempSync('photo_crop_fill');
    PathProviderPlatform.instance = _SyntheticPathProvider(cache.path);
    KometSettings.autoDownloadPhoto.value = true;
  });

  tearDown(() {
    KometSettings.autoDownloadPhoto.value = true;
    cache.deleteSync(recursive: true);
  });

  testWidgets('a tall captioned screenshot keeps the caption min width', (
    tester,
  ) async {
    await _pumpBubble(tester, _photo(1080, 2340, caption: 'подпись'));

    expect(find.byType(BlurredBackdrop), findsNothing);
    final image = _networkImage(tester);
    expect(image.width, 200);
    expect(image.height, 324);
    _expectDecodeKeepsAspect(image, 1080 / 2340);
  });

  testWidgets('a wide panorama is cropped at the sides', (tester) async {
    await _pumpBubble(tester, _photo(4000, 1000));

    expect(find.byType(BlurredBackdrop), findsNothing);
    _expectDecodeKeepsAspect(_networkImage(tester), 4);
  });

  testWidgets('a photo that would lose too much gets edge bars', (
    tester,
  ) async {
    await _pumpBubble(tester, _photo(1080, 5000, caption: 'подпись'));

    final fill = tester.widget<BlurredBackdrop>(find.byType(BlurredBackdrop));
    expect(fill.source, isNotNull);
    final image = _networkImage(tester);
    expect(image.height, 324);
    expect(image.width, closeTo(324 * 1080 / 5000, 0.1));
    _expectDecodeKeepsAspect(image, 1080 / 5000);
  });

  testWidgets('a square photo fills a square media box on a wide window', (
    tester,
  ) async {
    await _pumpBubble(
      tester,
      _photo(1080, 1080),
      physicalSize: const Size(2400, 2400),
      devicePixelRatio: 2,
    );

    expect(find.byType(BlurredBackdrop), findsNothing);
    final image = _networkImage(tester);
    expect(image.width, 640);
    expect(image.height, 640);
  });

  testWidgets('edge bars never download a photo that waits for a tap', (
    tester,
  ) async {
    KometSettings.autoDownloadPhoto.value = false;
    await _pumpBubble(tester, _photo(1080, 5000, caption: 'подпись'));

    final fill = tester.widget<BlurredBackdrop>(find.byType(BlurredBackdrop));
    expect(fill.source, isNull);
  });
}
