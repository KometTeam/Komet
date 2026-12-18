import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/cache/cache_janitor.dart';
import 'package:komet/core/utils/download_progress.dart';
import 'package:komet/core/utils/file_download.dart';
import 'package:komet/core/utils/media_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late HttpServer server;
  HttpOverrides? originalOverrides;
  late Completer<void> halfSent;
  late Completer<void> releaseRest;
  var requests = 0;

  String url(String path) => 'http://127.0.0.1:${server.port}/$path';

  setUp(() async {
    originalOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    temp = await Directory.systemTemp.createTemp('komet-cache-cancel-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => temp.path,
        );
    MediaCache.resetForTesting();
    halfSent = Completer<void>();
    releaseRest = Completer<void>();
    requests = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      final response = request.response
        ..bufferOutput = false
        ..contentLength = 8;
      try {
        if (request.uri.path == '/halves') {
          response.add(List.filled(4, 1));
          await response.flush();
          if (!halfSent.isCompleted) halfSent.complete();
          await releaseRest.future;
          response.add(List.filled(4, 2));
        } else {
          response.add(List.filled(8, 3));
        }
        await response.close();
      } catch (_) {}
    });
  });

  tearDown(() async {
    if (!releaseRest.isCompleted) releaseRest.complete();
    HttpOverrides.global = originalOverrides;
    await server.close(force: true);
    MediaCache.resetForTesting();
    CacheJanitor.instance.resetForTesting();
    await temp.delete(recursive: true);
  });

  Future<List<String>> leftovers() async => [
    await for (final entity in temp.list(recursive: true))
      if (entity is File) entity.path,
  ];

  test('cancelling mid-stream leaves neither the file nor a .part', () async {
    final progress = <double>[];
    final job = MediaCache.getOrDownload(
      'synthetic-cancel.bin',
      url('halves'),
      onProgress: progress.add,
    );
    await halfSent.future;
    for (var i = 0; i < 200 && progress.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(progress, isNotEmpty);

    MediaCache.cancelDownload('synthetic-cancel.bin');
    expect(await job, isNull);
    expect(await MediaCache.existing('synthetic-cancel.bin'), isNull);
    expect(await leftovers(), isEmpty);
  });

  test('a download started after a cancel completes normally', () async {
    final first = MediaCache.getOrDownload(
      'synthetic-retry.bin',
      url('halves'),
    );
    await halfSent.future;
    MediaCache.cancelDownload('synthetic-retry.bin');
    final second = MediaCache.getOrDownload(
      'synthetic-retry.bin',
      url('whole'),
    );

    expect(await first, isNull);
    final file = await second;
    expect(file, isNotNull);
    expect(await file!.readAsBytes(), List.filled(8, 3));
  });

  test('a ticket taken before the cancel never reaches the server', () async {
    final ticket = MediaCache.cancellationTicket('synthetic-stale.bin');
    MediaCache.cancelDownload('synthetic-stale.bin');
    final file = await MediaCache.getOrDownload(
      'synthetic-stale.bin',
      url('whole'),
      cancelTicket: ticket,
    );
    expect(file, isNull);
    expect(requests, 0);
  });

  test('cancelling while the link resolves reports a cancellation', () async {
    final link = Completer<String?>();
    final reported = <double?>[];
    final report = MediaDownloadProgress.reporter('synthetic-link.bin');
    final job = ensureCachedFile(
      'synthetic-link.bin',
      () => link.future,
      onProgress: reported.add,
    );

    MediaDownloadProgress.cancel('synthetic-link.bin');
    report(0.5);
    link.complete(url('whole'));
    final result = await job;

    expect(result.cancelled, isTrue);
    expect(result.ok, isFalse);
    expect(requests, 0);
    expect(reported, isEmpty);
    expect(MediaDownloadProgress.notifier('synthetic-link.bin').value, isNull);
  });
}
