import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart' show SendFlags;
import 'package:komet/core/media/gallery_source.dart';
import 'package:komet/frontend/screens/chats/chat/view/recording_options_sheet.dart';
import 'package:komet/frontend/widgets/attachment/attachment_sheet.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.dir);
  final String dir;

  @override
  Future<String?> getTemporaryPath() async => dir;
}

class _SingleVideoSource implements GallerySource {
  _SingleVideoSource(this.video);
  final File video;

  @override
  Future<GalleryPermission> ensurePermission() async =>
      GalleryPermission.granted;

  @override
  Future<List<GalleryAlbum>> albums() async => const [];

  @override
  void selectAlbum(GalleryAlbum album) {}

  @override
  void setSort(GallerySort sort) {}

  @override
  Future<GalleryPage> load({
    int offset = 0,
    int limit = GallerySource.pageSize,
  }) async => GalleryPage(items: [GalleryItem.fromFile(video)], hasMore: false);

  @override
  Future<void> openSettings() async {}

  @override
  Future<void> manageAccess() async {}
}

typedef _Sent = ({File file, int durationMs, SendFlags flags});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final hasFfmpeg = () {
    try {
      return Process.runSync('ffmpeg', const ['-version']).exitCode == 0 &&
          Process.runSync('ffprobe', const ['-version']).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }();

  late Directory tmp;
  late File video;

  setUpAll(() {
    if (!hasFfmpeg) return;
    tmp = Directory.systemTemp.createTempSync('synthetic_note');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    video = File('${tmp.path}/source.mp4');
    final made = Process.runSync('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=320x240:rate=30:duration=2',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      video.path,
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
  });

  tearDownAll(() {
    if (hasFfmpeg) tmp.deleteSync(recursive: true);
  });

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 1500 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(ready(), isTrue);
  }

  bool shown(Finder finder) => finder.evaluate().isNotEmpty;

  Future<List<_Sent>> openNoteMenu(WidgetTester tester) async {
    final sent = <_Sent>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    body: AttachmentSheet(
                      onSend: (_, _) {},
                      onSendSeparately: (_, _) {},
                      videoNote: VideoNoteSend(
                        limit: const Duration(minutes: 1),
                        send: (file, durationMs, flags) => sent.add((
                          file: file,
                          durationMs: durationMs,
                          flags: flags,
                        )),
                      ),
                      gallerySource: _SingleVideoSource(video),
                    ),
                  ),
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
    await tester.pump(const Duration(milliseconds: 500));

    final tile = find.byKey(ValueKey(video.path));
    await waitFor(tester, () => shown(tile));
    await tester.tapAt(tester.getTopRight(tile) + const Offset(-16, 16));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Symbols.more_horiz));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return sent;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
  }

  final noteItem = find.text('Отправить как кружок');
  final field = find.byKey(const ValueKey('recording-duration-field'));
  final send = find.byKey(const ValueKey('recording-duration-send'));

  testWidgets('a tap sends the note with its own length', (tester) async {
    final sent = await openNoteMenu(tester);
    await tester.tap(noteItem);
    await waitFor(tester, () => sent.isNotEmpty);

    expect(find.byType(RecordingOptionsSheet), findsNothing);
    expect(sent.single.durationMs, closeTo(2000, 50));
    expect(sent.single.flags, SendFlags.standard);
    expect(sent.single.file.lengthSync(), greaterThan(0));
    await close(tester);
  }, skip: !hasFfmpeg);

  testWidgets('a long press sends the chosen length and flags', (tester) async {
    final sent = await openNoteMenu(tester);
    await tester.longPress(noteItem);
    await waitFor(tester, () => shown(field));
    await tester.pump(const Duration(milliseconds: 500));

    final shownMs = int.parse(tester.widget<TextField>(field).controller!.text);
    expect(shownMs, closeTo(2000, 50));
    expect(sent, isEmpty);

    await tester.enterText(field, '12345');
    await tester.tap(find.byKey(const ValueKey('recording-flag-isLive')));
    await tester.pump();
    await tester.ensureVisible(send);
    await tester.tap(send);
    await waitFor(tester, () => sent.isNotEmpty);

    expect(sent.single.durationMs, 12345);
    expect(sent.single.flags, const SendFlags(isLive: true));
    expect(sent.single.file.lengthSync(), greaterThan(0));
    await close(tester);
  }, skip: !hasFfmpeg);

  testWidgets('cancelling the options keeps the sheet and sends nothing', (
    tester,
  ) async {
    final sent = await openNoteMenu(tester);
    await tester.longPress(noteItem);
    await waitFor(tester, () => shown(field));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Отмена'));
    await waitFor(tester, () => !shown(field));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(sent, isEmpty);
    expect(find.byType(AttachmentSheet), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await close(tester);
  }, skip: !hasFfmpeg);
}
