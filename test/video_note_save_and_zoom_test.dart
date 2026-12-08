import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/utils/media_cache_names.dart';
import 'package:komet/core/utils/media_saver.dart';
import 'package:komet/frontend/widgets/pinch_peek.dart';
import 'package:komet/l10n/app_localizations_ru.dart';
import 'package:komet/models/attachment.dart';

const _note = VideoAttachment(
  videoId: 880011,
  videoToken: 'synthetic',
  videoType: 1,
);
const _clip = VideoAttachment(
  videoId: 880012,
  videoToken: 'synthetic',
  videoType: 0,
);

CachedMessage _message(List<MessageAttachment> attachments) => CachedMessage(
  id: '880100',
  accountId: 1,
  chatId: 880200,
  senderId: 880300,
  text: '',
  time: 1700000000000,
  attachments: attachments,
);

void main() {
  group('video note in a message', () {
    test('is found among the attachments and ordinary videos are not', () {
      expect(_message(const [_note]).videoNoteAttachment?.videoId, 880011);
      expect(_message(const [_clip]).videoNoteAttachment, isNull);
    });

    test('is found inside a forwarded message', () {
      final message = _message(const [
        ForwardedMessageAttachment(
          originalSenderId: 880301,
          originalMessageId: '880101',
          originalChatId: 880201,
          originalAttachments: [_note],
        ),
      ]);
      expect(message.videoNoteAttachment?.videoId, 880011);
    });

    test('its cache file is counted as video', () {
      expect(videoNoteCacheName(880011), 'videonote_880011.mp4');
      expect(
        mediaCacheKindOf(videoNoteCacheName(880011)),
        MediaCacheKind.video,
      );
    });

    test(
      'without a video id or a local file there is nothing to save',
      () async {
        final result = await saveVideoNote(
          note: const VideoAttachment(videoType: 1),
          resolveUrl: () async => fail('nothing to resolve'),
          messageTime: 1700000000000,
        );
        expect(result.ok, isFalse);
        expect(result.failure, MediaSaveFailure.noLink);
      },
    );
  });

  group('mediaSaveNotice', () {
    final l10n = AppLocalizationsRu();

    test('names the gallery, the folder or the failure', () {
      expect(
        mediaSaveNotice(l10n, const MediaSaveResult(ok: true, toGallery: true)),
        l10n.photoViewerSavedToGallery,
      );
      expect(
        mediaSaveNotice(
          l10n,
          const MediaSaveResult(ok: true, location: '/synthetic/Downloads'),
        ),
        l10n.photoViewerSavedTo('/synthetic/Downloads'),
      );
      expect(
        mediaSaveNotice(
          l10n,
          const MediaSaveResult(ok: false, failure: MediaSaveFailure.noLink),
        ),
        l10n.notificationsSaveFailed(l10n.photoViewerErrorNoLink),
      );
    });
  });

  group('PinchPeek', () {
    Future<(PinchPeekController, ScrollController)> pump(
      WidgetTester tester,
    ) async {
      final peek = PinchPeekController();
      final scroll = ScrollController();
      addTearDown(peek.dispose);
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ListView(
            controller: scroll,
            children: [
              Center(
                child: PinchPeekDetector(
                  controller: peek,
                  child: PinchPeekTransform(
                    controller: peek,
                    child: Container(
                      key: const Key('note'),
                      width: 200,
                      height: 200,
                      color: const Color(0xFF336699),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      );
      return (peek, scroll);
    }

    testWidgets('two fingers zoom in and the picture springs back', (
      tester,
    ) async {
      final (peek, scroll) = await pump(tester);
      final center = tester.getCenter(find.byKey(const Key('note')));

      final first = await tester.startGesture(center - const Offset(20, 0));
      final second = await tester.startGesture(
        center + const Offset(20, 0),
        pointer: 2,
      );
      for (var i = 1; i <= 6; i++) {
        await first.moveBy(const Offset(-10, 0));
        await second.moveBy(const Offset(10, 0));
        await tester.pump();
      }

      expect(peek.scale, greaterThan(2));
      expect(peek.zoomed, isTrue);
      expect(scroll.offset, 0);

      await first.up();
      await second.up();
      await tester.pumpAndSettle();

      expect(peek.zoomed, isFalse);
      expect(peek.scale, 1);
    });

    testWidgets('one finger keeps scrolling the chat', (tester) async {
      final (peek, scroll) = await pump(tester);

      await tester.drag(find.byKey(const Key('note')), const Offset(0, -300));
      await tester.pumpAndSettle();

      expect(scroll.offset, greaterThan(0));
      expect(peek.zoomed, isFalse);
    });

    test('zoom stays between natural size and the limit', () {
      final peek = PinchPeekController(maxScale: 3)..begin(Offset.zero);
      addTearDown(peek.dispose);
      peek.update(scale: 0.4, focal: Offset.zero);
      expect(peek.scale, 1);
      peek.update(scale: 9, focal: Offset.zero);
      expect(peek.scale, 3);
    });
  });
}
