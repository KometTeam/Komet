import 'package:flutter_test/flutter_test.dart';
import 'package:komet/frontend/widgets/desktop_chat_navigation.dart';

void main() {
  test('desktop chat navigation delivers external chats to the split pane', () {
    final navigation = DesktopChatNavigation();
    final owner = Object();
    DesktopChatSelection? opened;
    navigation.attach(owner, (selection) => opened = selection);

    const selection = DesktopChatSelection(
      chatId: 42,
      name: 'External chat',
      imageUrl: 'avatar',
      chatType: 'CHAT',
      initialMessageId: '100',
      initialMessageTime: 200,
      initialText: 'draft',
    );

    expect(navigation.open(selection), isTrue);
    expect(opened, same(selection));
  });

  test('desktop chat navigation is inactive outside the desktop shell', () {
    final navigation = DesktopChatNavigation();

    expect(
      navigation.open(
        const DesktopChatSelection(
          chatId: 42,
          name: 'External chat',
          imageUrl: '',
          chatType: 'CHAT',
        ),
      ),
      isFalse,
    );
  });

  test('stale shell cannot detach the active desktop handler', () {
    final navigation = DesktopChatNavigation();
    final staleOwner = Object();
    final activeOwner = Object();
    var calls = 0;
    navigation.attach(staleOwner, (_) {});
    navigation.attach(activeOwner, (_) => calls++);

    navigation.detach(staleOwner);
    expect(
      navigation.open(
        const DesktopChatSelection(
          chatId: 7,
          name: 'Chat',
          imageUrl: '',
          chatType: 'DIALOG',
        ),
      ),
      isTrue,
    );
    expect(calls, 1);
  });
}
