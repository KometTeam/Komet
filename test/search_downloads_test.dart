import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/media/audio_file_metadata.dart';
import 'package:komet/core/utils/download_history.dart';
import 'package:komet/core/utils/media_cache.dart';
import 'package:komet/frontend/screens/chats/search/search_downloads.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String directory;

  _SyntheticPathProvider(this.directory);

  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('download kinds are inferred from synthetic file names', () {
    expect(downloadKindForName('sample.gif'), DownloadKind.gif);
    expect(downloadKindForName('clip.mp4'), DownloadKind.video);
    expect(downloadKindForName('sound.ogg'), DownloadKind.audio);
    expect(downloadKindForName('picture.png'), DownloadKind.photo);
    expect(downloadKindForName('package.zip'), DownloadKind.file);
  });

  testWidgets('the files tab shows persisted download metadata', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'synthetic_downloads_test',
    );
    addTearDown(() {
      DownloadHistory.resetForTesting();
      MediaCache.resetForTesting();
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    MediaCache.resetForTesting();
    SharedPreferences.setMockInitialValues({});

    await tester.runAsync(() async {
      DownloadHistory.resetForTesting();
      final file = await MediaCache.fileFor('synthetic-package.zip');
      await file.writeAsBytes(List<int>.filled(2048, 1));
      await DownloadHistory.record(
        const DownloadMetadata(
          cacheName: 'synthetic-package.zip',
          name: 'sample-package.zip',
          kind: DownloadKind.file,
          sourceName: 'Synthetic channel',
          chatId: 77,
          messageId: 'synthetic-message',
          messageTime: 123456,
        ),
        file,
      );
      DownloadHistory.resetForTesting();
      await DownloadHistory.load();
    });

    final record = DownloadHistory.records.value.single;
    expect(record.chatId, 77);
    expect(record.messageId, 'synthetic-message');
    expect(record.messageTime, 123456);

    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SearchDownloads(
            query: '',
            highlightCacheName: 'synthetic-package.zip',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Скачанные'), findsOneWidget);
    expect(find.text('sample-package.zip'), findsOneWidget);
    expect(find.text('2.0 КБ • Synthetic channel'), findsOneWidget);
    expect(find.text('zip'), findsOneWidget);
    expect(find.byKey(const ValueKey('downloads-clear')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('download-highlight-synthetic-package.zip')),
      findsOneWidget,
    );

    await tester.longPress(find.text('sample-package.zip'));
    await tester.pumpAndSettle();

    expect(find.text('Перейти к сообщению'), findsOneWidget);
    expect(find.text('Сохранить как…'), findsOneWidget);
  });

  testWidgets('the query filters downloads by name and source', (tester) async {
    final directory = Directory.systemTemp.createTempSync(
      'synthetic_downloads_filter_test',
    );
    addTearDown(() {
      DownloadHistory.resetForTesting();
      MediaCache.resetForTesting();
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    MediaCache.resetForTesting();
    SharedPreferences.setMockInitialValues({});

    await tester.runAsync(() async {
      DownloadHistory.resetForTesting();
      for (final (cacheName, name, source) in const [
        ('synthetic-report.pdf', 'quarterly-report.pdf', 'Synthetic work'),
        ('synthetic-tool.apk', 'synthetic-tool.apk', 'Synthetic apps'),
      ]) {
        final file = await MediaCache.fileFor(cacheName);
        await file.writeAsBytes(List<int>.filled(512, 1));
        await DownloadHistory.record(
          DownloadMetadata(
            cacheName: cacheName,
            name: name,
            kind: DownloadKind.file,
            sourceName: source,
          ),
          file,
        );
      }
    });

    Future<void> show(String query) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SearchDownloads(query: query)),
        ),
      );
      await tester.pump();
    }

    await show('');
    expect(find.text('quarterly-report.pdf'), findsOneWidget);
    expect(find.text('synthetic-tool.apk'), findsOneWidget);

    await show('REPORT');
    expect(find.text('quarterly-report.pdf'), findsOneWidget);
    expect(find.text('synthetic-tool.apk'), findsNothing);

    await show('apps');
    expect(find.text('quarterly-report.pdf'), findsNothing);
    expect(find.text('synthetic-tool.apk'), findsOneWidget);

    await show('missing');
    expect(find.text('Среди скачанных файлов такого нет'), findsOneWidget);
  });

  testWidgets('audio downloads show embedded title, artist and cover', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'synthetic_audio_downloads_test',
    );
    addTearDown(() {
      AudioFileMetadata.resetForTesting();
      DownloadHistory.resetForTesting();
      MediaCache.resetForTesting();
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    MediaCache.resetForTesting();
    AudioFileMetadata.resetForTesting();
    SharedPreferences.setMockInitialValues({});
    late AudioFileMetadataInfo metadata;

    await tester.runAsync(() async {
      DownloadHistory.resetForTesting();
      final file = await MediaCache.fileFor('synthetic-audio.mp3');
      await file.writeAsBytes(
        await File('test/fixtures/audio_metadata.mp3').readAsBytes(),
      );
      await DownloadHistory.record(
        const DownloadMetadata(
          cacheName: 'synthetic-audio.mp3',
          name: 'fallback-name.mp3',
          kind: DownloadKind.audio,
          sourceName: 'Fallback source',
        ),
        file,
      );
      metadata = (await AudioFileMetadata.read(
        file,
        cacheName: 'synthetic-audio.mp3',
      ))!;
    });

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SearchDownloads(
            query: '',
            audioMetadataLoader: (_) async => metadata,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('Synthetic Track'), findsOneWidget);
    expect(find.textContaining('Synthetic Artist'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });
}
