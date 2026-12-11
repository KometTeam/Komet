import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/push/notification_nudge.dart';
import 'package:komet/frontend/widgets/notification_prompts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ValueNotifier<bool> enabled;
  late DateTime now;
  late bool nativeEverEnabled;

  NotificationNudge nudge({bool applies = true}) => NotificationNudge(
    enabled: enabled,
    applies: applies,
    ready: () async {},
    wasEverEnabled: () async => nativeEverEnabled,
    clock: () => now,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    enabled = ValueNotifier(false);
    now = DateTime(2026, 3, 1, 12);
    nativeEverEnabled = false;
  });

  tearDown(() => enabled.dispose());

  test('never enabled: shows the dot and offers the sheet', () async {
    final n = nudge();
    await n.load();
    expect(n.showsDot.value, isTrue);
    expect(n.shouldOffer, isTrue);
    n.dispose();
  });

  test('enabled now: no dot, no sheet', () async {
    enabled.value = true;
    final n = nudge();
    await n.load();
    expect(n.showsDot.value, isFalse);
    expect(n.shouldOffer, isFalse);
    n.dispose();
  });

  test('turned off after being on is left alone for good', () async {
    final n = nudge();
    await n.load();
    enabled.value = true;
    enabled.value = false;
    expect(n.showsDot.value, isFalse);
    expect(n.shouldOffer, isFalse);
    n.dispose();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(NotificationNudge.everEnabledKey), isTrue);
    final next = nudge();
    await next.load();
    expect(next.showsDot.value, isFalse);
    next.dispose();
  });

  test('turned on before the update counts as deliberate', () async {
    nativeEverEnabled = true;
    final n = nudge();
    await n.load();
    expect(n.showsDot.value, isFalse);
    expect(n.shouldOffer, isFalse);
    n.dispose();
  });

  test('offers the sheet at most once a day', () async {
    final n = nudge();
    await n.load();
    await n.markShown();
    expect(n.shouldOffer, isFalse);
    now = now.add(const Duration(hours: 23, minutes: 59));
    expect(n.shouldOffer, isFalse);
    now = now.add(const Duration(minutes: 1));
    expect(n.shouldOffer, isTrue);
    n.dispose();
  });

  test('a clock moved backwards does not silence it', () async {
    final n = nudge();
    await n.load();
    await n.markShown();
    now = now.subtract(const Duration(days: 3));
    expect(n.shouldOffer, isTrue);
    n.dispose();
  });

  test('"never again" keeps the dot but stops the sheet', () async {
    final n = nudge();
    await n.load();
    await n.neverAgain();
    expect(n.showsDot.value, isTrue);
    expect(n.shouldOffer, isFalse);
    n.dispose();

    final next = nudge();
    await next.load();
    expect(next.shouldOffer, isFalse);
    next.dispose();
  });

  test('dev dot preview lights the dot without offering the sheet', () async {
    enabled.value = true;
    final n = nudge();
    await n.load();
    n.previewDot(true);
    expect(n.showsDot.value, isTrue);
    expect(n.shouldOffer, isFalse);
    n.previewDot(false);
    expect(n.showsDot.value, isFalse);
    n.dispose();
  });

  test('builds where it does not apply stay quiet', () async {
    final n = nudge(applies: false);
    await n.load();
    expect(n.showsDot.value, isFalse);
    expect(n.shouldOffer, isFalse);
    n.dispose();
  });

  testWidgets('prompt sheet returns the pressed button', (tester) async {
    final results = <NotificationPromptChoice?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await showNotificationPromptSheet(
                context,
                title: 'Title',
                body: 'Body',
                primaryLabel: 'Primary',
                secondaryLabel: 'Secondary',
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Title'), findsOneWidget);
    expect(find.text('Body'), findsOneWidget);
    expect(find.byType(RingingBell), findsOneWidget);
    await tester.tap(find.text('Secondary'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Primary'));
    await tester.pumpAndSettle();

    expect(results, [
      NotificationPromptChoice.secondary,
      NotificationPromptChoice.primary,
    ]);
  });
}
