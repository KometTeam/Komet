import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/app_scroll_behavior.dart';

void main() {
  testWidgets('mouse drag does not scroll, touch drag does', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const AppScrollBehavior(),
        home: Scaffold(
          body: ListView.builder(
            controller: controller,
            itemCount: 100,
            itemBuilder: (_, index) =>
                SizedBox(height: 48, child: Text('Synthetic item $index')),
          ),
        ),
      ),
    );

    final center = tester.getCenter(find.byType(ListView));
    final mouse = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(0, -120));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();

    expect(controller.offset, 0);

    final touch = await tester.startGesture(center);
    await touch.moveBy(const Offset(0, -120));
    await tester.pump();
    await touch.up();
    await tester.pumpAndSettle();

    expect(controller.offset, greaterThan(0));
  });
}
