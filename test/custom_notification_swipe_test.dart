import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/custom_notification.dart';

void main() {
  Future<BuildContext> pumpHost(WidgetTester tester) async {
    late BuildContext host;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              host = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    return host;
  }

  for (final (name, offset) in [
    ('right', const Offset(400, 0)),
    ('left', const Offset(-400, 0)),
  ]) {
    testWidgets('a swipe to the $name dismisses the notification', (
      tester,
    ) async {
      showCustomNotification(await pumpHost(tester), 'Синтетическое');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Синтетическое'), findsOneWidget);

      await tester.fling(find.text('Синтетическое'), offset, 1500);
      await tester.pumpAndSettle();

      expect(find.text('Синтетическое'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('a short drag puts the notification back', (tester) async {
    showCustomNotification(
      await pumpHost(tester),
      'Синтетическое',
      duration: const Duration(seconds: 10),
    );
    await tester.pump(const Duration(milliseconds: 300));

    await tester.drag(find.text('Синтетическое'), const Offset(20, 0));
    await tester.pumpAndSettle();

    expect(find.text('Синтетическое'), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    expect(find.text('Синтетическое'), findsNothing);
  });

  testWidgets('the action still fires after the pill became swipeable', (
    tester,
  ) async {
    var taps = 0;
    showCustomNotification(
      await pumpHost(tester),
      'Синтетическое',
      action: (label: 'Вернуть', onTap: () => taps++),
    );
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Вернуть'));
    await tester.pump();

    expect(taps, 1);
    expect(find.text('Синтетическое'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('taps reach the screen again while the toast fades out', (
    tester,
  ) async {
    var taps = 0;
    late BuildContext host;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              host = context;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => taps++,
                child: const SizedBox.expand(),
              );
            },
          ),
        ),
      ),
    );
    showCustomNotification(host, 'Синтетическое');
    await tester.pump(const Duration(milliseconds: 300));
    final pill = tester.getCenter(find.text('Синтетическое'));

    await tester.tapAt(pill);
    expect(taps, 0);

    await tester.pump(const Duration(milliseconds: 2350));
    await tester.tapAt(pill);
    expect(taps, 1);
    await tester.pump(const Duration(seconds: 2));
  });
}

