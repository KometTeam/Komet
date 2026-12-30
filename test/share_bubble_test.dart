import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/frontend/screens/chats/chat/view/message_row_widgets.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/bubble_context.dart';
import 'package:komet/frontend/widgets/attachment/bubbles/share_bubble.dart';
import 'package:komet/frontend/widgets/message_bubble.dart';
import 'package:komet/frontend/widgets/thumbnail_provider.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/models/attachment.dart';
import 'package:octo_image/octo_image.dart';

Widget _app(Widget body) => MaterialApp(
  locale: const Locale('ru'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: body),
);

Future<void> _pump(WidgetTester tester, ShareAttachment share) async {
  tester.view.physicalSize = const Size(1600, 1200);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _app(
      Align(
        alignment: Alignment.topLeft,
        child: Builder(
          builder: (context) => ShareBubble(
            share: share,
            ctx: BubbleContext(
              context: context,
              cs: Theme.of(context).colorScheme,
              text: Colors.black,
              shape: BubbleShape.singleMiddle,
              contentType: MessageType.attachment,
              hasPhotoWithCaption: false,
              hasMultiplePhotosNoCaption: false,
              message: CachedMessage(
                id: 'synthetic-share-message',
                accountId: 1,
                chatId: 2,
                senderId: 3,
                time: 123456,
              ),
              isMe: false,
              myId: 1,
              chatType: 'DIALOG',
              chatName: 'Synthetic chat',
              maxMediaWidth: 640,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

ShareAttachment _share({required int width, required int height}) =>
    ShareAttachment(
      url: 'https://example.com/synthetic',
      host: 'example.com',
      title: 'Synthetic title',
      description: 'Synthetic description',
      image: PhotoAttachment(
        baseUrl: 'https://example.com/synthetic.jpg',
        width: width,
        height: height,
      ),
    );

void main() {
  testWidgets('a wide link image renders below the text', (tester) async {
    await _pump(tester, _share(width: 1200, height: 630));

    final image = find.byType(CachedNetworkImage);
    expect(tester.getSize(image), const Size(640, 336));
    expect(
      tester.getTopLeft(image).dy,
      greaterThan(tester.getTopLeft(find.text('Synthetic title')).dy),
    );
  });

  testWidgets('a compact link thumbnail decodes for a square crop', (
    tester,
  ) async {
    await _pump(tester, _share(width: 720, height: 180));

    final thumbnail = find.byType(NetworkThumbnail);
    final image = tester.widget<OctoImage>(
      find.descendant(of: thumbnail, matching: find.byType(OctoImage)),
    );
    expect(tester.getSize(thumbnail), const Size.square(56));
    expect(image.fit, BoxFit.cover);
    expect(
      image.image,
      isA<CoverThumbnail>().having((p) => p.size, 'side', 112),
    );
    expect(
      tester.getTopLeft(thumbnail).dx,
      greaterThan(tester.getTopLeft(find.text('Synthetic title')).dx),
    );
  });

  testWidgets('selected group links fit beside the avatar and checkbox', (
    tester,
  ) async {
    const listSize = Size(320, 640);
    tester.view.physicalSize = listSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final selected = ValueNotifier<Set<String>>({'167'});
    addTearDown(selected.dispose);

    for (final share in [
      const ShareAttachment(url: 'https://example.test', title: 'Link'),
      _share(width: 1200, height: 630),
    ]) {
      final message = CachedMessage(
        id: '167',
        accountId: 1,
        chatId: 2,
        senderId: 3,
        time: 123000,
        attachments: [share],
      );
      await tester.pumpWidget(
        _app(
          ListView(
            children: [
              SelectableMessageRow(
                message: message,
                outgoing: false,
                selectedIds: selected,
                selectionAnim: kAlwaysCompleteAnimation,
                isSelectionActive: () => true,
                onToggleSelection: () {},
                onEnterSelection: () {},
                onStartTextSelection: (_, _, _) {},
                onDragTextSelection: (_) {},
                onDelete: () {},
                isPinned: () => false,
                child: MessageBubble(
                  message: message,
                  isMe: false,
                  myId: 1,
                  chatType: 'CHAT',
                  listWidth: listSize.width,
                  listHeight: listSize.height,
                ),
              ),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final row = tester.getRect(find.byType(SelectableMessageRow));
      final bubble = tester.getRect(find.byType(ShareBubble));
      expect(bubble.right, lessThanOrEqualTo(row.right - 8));
      if (share.image != null) {
        final preview = tester.getSize(find.byType(CachedNetworkImage));
        expect(preview.aspectRatio, closeTo(1200 / 630, 0.001));
      }
    }
  });
}
