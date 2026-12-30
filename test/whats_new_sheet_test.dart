import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/config/whats_new.dart';
import 'package:komet/frontend/widgets/whats_new_sheet.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _version = '1.2.3';

Future<void> _openSheet(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showWhatsNewSheet(context, _version),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.runAsync(() => WhatsNew.document('en'));
  await tester.tap(find.text('open'));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Komet',
      packageName: 'test',
      version: _version,
      buildNumber: '7',
      buildSignature: '',
    );
    await WhatsNew.preview(true);
  });

  tearDown(() => WhatsNew.preview(false));

  testWidgets('the banner stays while the notes are open', (tester) async {
    await _openSheet(tester);

    expect(find.text('Got it'), findsOneWidget);
    expect(WhatsNew.pendingVersion.value, _version);
  });

  testWidgets('the button marks the notes as read', (tester) async {
    await _openSheet(tester);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();

    expect(find.text('Got it'), findsNothing);
    expect(WhatsNew.pendingVersion.value, isNull);
  });

  testWidgets('tapping outside marks the notes as read', (tester) async {
    await _openSheet(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.text('Got it'), findsNothing);
    expect(WhatsNew.pendingVersion.value, isNull);
  });
}
