import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/screens/profile/chat_settings_screen.dart';
import 'package:komet/frontend/widgets/settings_card.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/main.dart' show api;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() => api.state);

  testWidgets('a setting that could not be saved goes back and says so', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ChatSettingsScreen(),
      ),
    );
    await tester.pump();

    final tile = find.widgetWithText(
      SettingsToggleTile,
      'Возвращать чаты из архива',
    );
    expect(tester.widget<SettingsToggleTile>(tile).value, isFalse);

    await tester.tap(tile);
    await tester.pump();
    await tester.pump();

    expect(tester.widget<SettingsToggleTile>(tile).value, isFalse);
    expect(find.text('Не удалось сохранить настройку'), findsOne);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
  });
}
