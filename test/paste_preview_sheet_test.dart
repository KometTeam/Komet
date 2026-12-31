import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/media/clipboard/pasted_attachment.dart';
import 'package:komet/frontend/widgets/attachment/paste_preview_sheet.dart';
import 'package:komet/l10n/app_localizations.dart';

void main() {
  late Directory tempDir;
  late PastedAttachment imageItem;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('synthetic_paste_preview');
    final file = File('${tempDir.path}/sample.png');
    await file.writeAsBytes(const [1, 2, 3, 4]);
    imageItem = PastedAttachment(
      file: file,
      kind: PastedAttachmentKind.image,
      name: 'sample.png',
      size: 4,
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> openSheet(
    WidgetTester tester,
    void Function(PastePreviewResult?) onResult,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                onResult(
                  await showPastePreviewSheet(
                    context,
                    items: [imageItem],
                    initialCaption: 'Подпись',
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('tap on send returns caption with default notify and no schedule', (
    tester,
  ) async {
    PastePreviewResult? result;
    await openSheet(tester, (value) => result = value);

    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.caption, 'Подпись');
    expect(result!.notify, isTrue);
    expect(result!.scheduledTime, isNull);
  });

  testWidgets('right-click send silent returns notify false', (tester) async {
    PastePreviewResult? result;
    await openSheet(tester, (value) => result = value);

    await tester.tap(find.text('Отправить'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    expect(find.text('Отправить без звука'), findsOneWidget);
    expect(find.text('Отправить позже'), findsOneWidget);

    await tester.tap(find.text('Отправить без звука'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.caption, 'Подпись');
    expect(result!.notify, isFalse);
    expect(result!.scheduledTime, isNull);
  });

  testWidgets('right-click schedule returns selected scheduledTime', (
    tester,
  ) async {
    PastePreviewResult? result;
    await openSheet(tester, (value) => result = value);

    await tester.tap(find.text('Отправить'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Отправить позже'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.caption, 'Подпись');
    expect(result!.scheduledTime, isNotNull);
  });

  testWidgets('long-press on send opens send options menu', (tester) async {
    await openSheet(tester, (_) {});

    await tester.longPress(find.text('Отправить'));
    await tester.pumpAndSettle();

    expect(find.text('Отправить позже'), findsOneWidget);
    expect(find.text('Отправить без звука'), findsOneWidget);
  });
}
