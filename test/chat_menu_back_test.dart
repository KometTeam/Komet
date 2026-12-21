import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/chat_menu_overlay.dart';
import 'package:material_symbols_icons/symbols.dart';

void main() {
  Future<void> openChatWithMenu(
    WidgetTester tester, {
    void Function(BuildContext context)? onItem,
    VoidCallback? onChatBuild,
  }) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('chats')),
      ),
    );
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: Builder(
            builder: (context) {
              onChatBuild?.call();
              return TextButton(
                onPressed: () => showChatMenu(
                  context: context,
                  anchorRect: const Rect.fromLTWH(300, 20, 40, 40),
                  items: [
                    ChatMenuItem(
                      icon: Symbols.search,
                      label: 'Synthetic item',
                      onTap: () => onItem?.call(context),
                    ),
                  ],
                ),
                child: const Text('open menu'),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open menu'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic item'), findsOneWidget);
  }

  testWidgets('system back closes the menu first, then the chat', (
    tester,
  ) async {
    await openChatWithMenu(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Synthetic item'), findsNothing);
    expect(find.text('open menu'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('open menu'), findsNothing);
    expect(find.text('chats'), findsOneWidget);
  });

  testWidgets('closing the menu by a tap outside gives back to the chat', (
    tester,
  ) async {
    await openChatWithMenu(tester);

    await tester.tapAt(const Offset(20, 500));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic item'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('chats'), findsOneWidget);
  });

  testWidgets('a menu action can leave the screen', (tester) async {
    await openChatWithMenu(
      tester,
      onItem: (context) => Navigator.of(context).maybePop(),
    );

    await tester.tap(find.text('Synthetic item'));
    await tester.pumpAndSettle();
    expect(find.text('open menu'), findsNothing);
    expect(find.text('chats'), findsOneWidget);
  });

  testWidgets('opening the menu does not tie the chat to route changes', (
    tester,
  ) async {
    var builds = 0;
    await openChatWithMenu(tester, onChatBuild: () => builds++);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(builds, 1);
  });
}
