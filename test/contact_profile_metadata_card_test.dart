import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/utils/format.dart';
import 'package:komet/frontend/widgets/chat_info/contact_profile_metadata_card.dart';
import 'package:komet/l10n/app_localizations.dart';

const _userId = 123456789;
const _registrationTime = 1700000001000;

Widget _profile({
  required Object? registrationTime,
  required VoidCallback onCopyId,
  Locale locale = const Locale('en'),
}) => MaterialApp(
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: ContactProfileMetadataCard(
      userId: _userId,
      registrationTime: registrationTime,
      onCopyId: onCopyId,
    ),
  ),
);

void main() {
  testWidgets('shows user ID and server registration date and copies the ID', (
    tester,
  ) async {
    var copies = 0;
    await tester.pumpWidget(
      _profile(registrationTime: _registrationTime, onCopyId: () => copies++),
    );
    await tester.pumpAndSettle();

    expect(find.text('User ID'), findsOneWidget);
    expect(find.text('$_userId'), findsOneWidget);
    expect(find.text('Registration'), findsOneWidget);
    expect(
      find.text(
        formatDateTimeNumeric(
          DateTime.fromMillisecondsSinceEpoch(_registrationTime),
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('$_userId'));
    expect(copies, 1);
  });

  testWidgets('localizes metadata labels to Russian', (tester) async {
    await tester.pumpWidget(
      _profile(
        registrationTime: _registrationTime,
        onCopyId: () {},
        locale: const Locale('ru'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ID пользователя'), findsOneWidget);
    expect(find.text('Регистрация'), findsOneWidget);
  });

  for (final invalid in <Object?>[
    null,
    0,
    -1,
    '1700000001000',
    8640000000000001,
  ]) {
    testWidgets('invalid or absent timestamp $invalid omits registration', (
      tester,
    ) async {
      var copies = 0;
      await tester.pumpWidget(
        _profile(registrationTime: invalid, onCopyId: () => copies++),
      );
      await tester.pumpAndSettle();

      expect(find.text('$_userId'), findsOneWidget);
      expect(find.text('Registration'), findsNothing);
      await tester.tap(find.text('$_userId'));
      expect(copies, 1);
      expect(tester.takeException(), isNull);
    });
  }
}
