import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart' show SendFlags;
import 'package:komet/core/utils/format.dart';
import 'package:komet/frontend/screens/chats/chat/view/recording_options_sheet.dart';
import 'package:komet/l10n/app_localizations.dart';

void main() {
  group('formatDurationMmSs', () {
    test('keeps minutes and seconds under an hour', () {
      expect(formatSecondsMmSs(8), '0:08');
      expect(formatSecondsMmSs(3599), '59:59');
      expect(formatSecondsMmSs(65, padMinutes: true), '01:05');
    });

    test('shows hours from one hour up', () {
      expect(formatSecondsMmSs(3600), '1:00:00');
      expect(formatSecondsMmSs(3600, padMinutes: true), '1:00:00');
      expect(
        formatDurationMmSs(const Duration(milliseconds: 2147483647)),
        '596:31:23',
      );
    });

    test('shows a negative duration as zero', () {
      expect(formatSecondsMmSs(-1), '0:00');
      expect(formatDurationMmSs(const Duration(milliseconds: -1)), '0:00');
    });
  });

  test('accepts only values from 1 ms to an hour', () {
    expect(ReportedDuration.parse('1'), 1);
    expect(ReportedDuration.parse('3600000'), 3600000);
    expect(ReportedDuration.parse('0'), isNull);
    expect(ReportedDuration.parse('-1'), isNull);
    expect(ReportedDuration.parse('3600001'), isNull);
    expect(ReportedDuration.parse(''), isNull);
    expect(ReportedDuration.parse('-'), isNull);
  });

  Future<RecordingSendOptions?> pick(
    WidgetTester tester,
    Future<void> Function() act, {
    int recordedMs = 8230,
  }) async {
    RecordingSendOptions? result = (durationMs: -42, flags: SendFlags.standard);
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ru'),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  result = await showRecordingOptionsSheet(
                    context,
                    recordedMs: recordedMs,
                  );
                  closed = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await act();
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    return result;
  }

  final send = find.byKey(const ValueKey('recording-duration-send'));
  final field = find.byKey(const ValueKey('recording-duration-field'));

  testWidgets('sends the recorded length untouched', (tester) async {
    expect(await pick(tester, () => tester.tap(send)), (
      durationMs: 8230,
      flags: SendFlags.standard,
    ));
  });

  testWidgets('presets fill the field', (tester) async {
    final value = await pick(tester, () async {
      await tester.tap(find.text('Максимум'));
      await tester.pump();
      expect(find.text('≈ 1:00:00'), findsOneWidget);
      await tester.tap(send);
    });
    expect(value?.durationMs, ReportedDuration.max);
    expect(
      (await pick(tester, () async {
        await tester.tap(find.text('1'));
        await tester.pump();
        await tester.tap(send);
      }))?.durationMs,
      1,
    );
  });

  testWidgets('an out of range value cannot be sent', (tester) async {
    final value = await pick(tester, () async {
      await tester.enterText(field, '3600001');
      await tester.pump();
      expect(find.text('От 1 до 3600000'), findsOneWidget);
      await tester.tap(send);
      await tester.pump();
      expect(send, findsOneWidget);
      await tester.enterText(field, '0');
      await tester.pump();
      expect(find.text('От 1 до 3600000'), findsOneWidget);
      await tester.tap(send);
      await tester.pump();
      expect(send, findsOneWidget);
      await tester.enterText(field, '12345');
      await tester.pump();
      await tester.tap(send);
    });
    expect(value?.durationMs, 12345);
  });

  testWidgets('flags start off and toggle on their own', (tester) async {
    final value = await pick(tester, () async {
      await tester.tap(find.byKey(const ValueKey('recording-flag-isLive')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('recording-flag-detectShare')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('recording-flag-isLive')));
      await tester.pump();
      await tester.tap(send);
    });
    expect(value?.flags, const SendFlags(detectShare: true));
  });

  testWidgets('cancel sends nothing', (tester) async {
    expect(await pick(tester, () => tester.tap(find.text('Отмена'))), isNull);
  });
}
