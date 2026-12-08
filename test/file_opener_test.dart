import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/utils/file_opener.dart';

const _channel = MethodChannel('ru.komet.app/file_opener');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => FileOpener.debugNative = true);

  tearDown(() {
    FileOpener.debugNative = null;
    messenger.setMockMethodCallHandler(_channel, null);
  });

  test('every native answer maps to an outcome', () {
    expect(FileOpener.outcomeOf('done'), FileOpenOutcome.done);
    expect(FileOpener.outcomeOf('noAppToOpen'), FileOpenOutcome.noAppToOpen);
    expect(FileOpener.outcomeOf('fileNotFound'), FileOpenOutcome.fileNotFound);
    expect(
      FileOpener.outcomeOf('permissionDenied'),
      FileOpenOutcome.permissionDenied,
    );
    expect(FileOpener.outcomeOf('error'), FileOpenOutcome.error);
    expect(FileOpener.outcomeOf(null), FileOpenOutcome.error);
  });

  test('the path and type go to the app channel', () async {
    MethodCall? sent;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      sent = call;
      return 'done';
    });

    final result = await FileOpener.open(
      '/synthetic/report.pdf',
      type: 'application/pdf',
    );

    expect(result.opened, isTrue);
    expect(sent?.method, 'open');
    expect(sent?.arguments, {
      'path': '/synthetic/report.pdf',
      'type': 'application/pdf',
    });
  });

  test('without a type only the path is sent', () async {
    Object? arguments;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      arguments = call.arguments;
      return 'noAppToOpen';
    });

    final result = await FileOpener.open('/synthetic/archive.xyz');

    expect(arguments, {'path': '/synthetic/archive.xyz'});
    expect(result.outcome, FileOpenOutcome.noAppToOpen);
  });

  test('a missing channel is an error, not a crash', () async {
    final result = await FileOpener.open('/synthetic/report.pdf');
    expect(result.outcome, FileOpenOutcome.error);
  });
}
