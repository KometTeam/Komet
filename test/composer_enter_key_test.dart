import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/forward_sender.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/config/app_chat_chrome.dart';
import 'package:komet/core/config/app_composer_background.dart';
import 'package:komet/core/config/app_composer_style.dart';
import 'package:komet/core/config/app_send_on_enter.dart';
import 'package:komet/frontend/screens/chats/chat/upload_status.dart';
import 'package:komet/frontend/screens/chats/chat/video_note_controller.dart';
import 'package:komet/frontend/screens/chats/chat/view/composer_input.dart';
import 'package:komet/frontend/screens/chats/chat/voice_record_controller.dart';
import 'package:komet/frontend/screens/profile/chat_settings_screen.dart';
import 'package:komet/frontend/widgets/rich_message_controller.dart';
import 'package:komet/frontend/widgets/settings_card.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/main.dart' show api;
import 'package:shared_preferences/shared_preferences.dart';

class _Composer {
  final focusNode = FocusNode();
  final hasText = ValueNotifier(true);
  int sent = 0;
}

Future<_Composer> _pumpComposer(WidgetTester tester) async {
  final composer = _Composer();
  final forwards = ValueNotifier<ForwardRequest?>(null);
  final reply = ValueNotifier<CachedMessage?>(null);
  final uploadStatus = ValueNotifier(const UploadStatus());
  final messageController = RichMessageController()..text = 'Synthetic text';
  final attachAnimation = AnimationController(
    vsync: const TestVSync(),
    duration: const Duration(milliseconds: 1),
  );
  late BuildContext composerContext;
  final voice = VoiceRecordController(
    contextOf: () => composerContext,
    isMounted: () => true,
    myId: () => 7,
    onRecorded:
        (File file, int durationMs, List<double> amplitudes, _) async {},
  );
  final note = VideoNoteController(
    contextOf: () => composerContext,
    isMounted: () => true,
    onRecorded: (File file, int durationMs, _) async {},
    formatElapsed: (milliseconds) => '$milliseconds',
    bottomInset: () => 0,
  );

  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) {
          composerContext = context;
          return Scaffold(
            bottomNavigationBar: ComposerInputBar(
              bottomPadding: 0,
              chatType: 'DIALOG',
              chrome: ChatChromeStyle.color,
              style: ComposerStyle.materialYou,
              background: ComposerBackground.standard,
              attachAnim: attachAnimation,
              replyTo: reply,
              forward: forwards,
              myId: 7,
              hasText: composer.hasText,
              uploadStatus: uploadStatus,
              messageController: messageController,
              messageFocusNode: composer.focusNode,
              voiceRec: voice,
              note: note,
              onToggleStickerPanel: () {},
              onSendText: () => composer.sent++,
              onScheduleMessage: () {},
              onOpenAttach: () {},
              onOpenAttachScheduled: () {},
              onSendHistory: (_) async {},
              onCancelReply: () {},
              onCancelForward: () {},
              onToggleForwardSender: () {},
              formatElapsed: (milliseconds) => '$milliseconds',
              contextMenuBuilder: (context, state) => const SizedBox.shrink(),
              isMuted: false,
              onToggleMute: () {},
              showStickerButton: false,
            ),
          );
        },
      ),
    ),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    forwards.dispose();
    reply.dispose();
    composer.hasText.dispose();
    uploadStatus.dispose();
    messageController.dispose();
    composer.focusNode.dispose();
    attachAnimation.dispose();
    voice.dispose();
    note.dispose();
  });
  composer.focusNode.requestFocus();
  await tester.pump();
  return composer;
}

Future<bool> _pressWith(
  WidgetTester tester,
  LogicalKeyboardKey modifier,
) async {
  await tester.sendKeyDownEvent(modifier);
  final handled = await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.sendKeyUpEvent(modifier);
  return handled;
}

const _mobile = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

const _desktop = TargetPlatformVariant({
  TargetPlatform.linux,
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

void main() {
  setUpAll(() => api.state);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => AppSendOnEnter.current.value = AppSendOnEnter.defaultValue);

  testWidgets('Enter starts a new line on phones by default', (tester) async {
    AppSendOnEnter.current.value = AppSendOnEnter.defaultValue;
    final composer = await _pumpComposer(tester);

    expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isFalse);
    expect(composer.sent, 0);
    expect(
      tester.testTextInput.setClientArgs?['inputAction'],
      'TextInputAction.newline',
    );
  }, variant: _mobile);

  testWidgets('Enter sends on desktop by default', (tester) async {
    AppSendOnEnter.current.value = AppSendOnEnter.defaultValue;
    final composer = await _pumpComposer(tester);

    expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isTrue);
    expect(composer.sent, 1);
    expect(await _pressWith(tester, LogicalKeyboardKey.shiftLeft), isFalse);
    expect(composer.sent, 1);
  }, variant: _desktop);

  testWidgets('Ctrl+Enter sends when Enter is set to start a new line', (
    tester,
  ) async {
    AppSendOnEnter.current.value = false;
    final composer = await _pumpComposer(tester);

    expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isFalse);
    expect(composer.sent, 0);
    expect(await _pressWith(tester, LogicalKeyboardKey.controlLeft), isTrue);
    expect(composer.sent, 1);
  }, variant: _desktop);

  testWidgets('the phone keyboard gets a send key once the setting is on', (
    tester,
  ) async {
    AppSendOnEnter.current.value = true;
    final composer = await _pumpComposer(tester);

    expect(
      tester.testTextInput.setClientArgs?['inputAction'],
      'TextInputAction.send',
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();

    expect(composer.sent, 1);
    expect(composer.focusNode.hasFocus, isTrue);
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.enter), isTrue);
    expect(composer.sent, 2);

    composer.hasText.value = false;
    await tester.testTextInput.receiveAction(TextInputAction.send);
    expect(composer.sent, 2);
  }, variant: _mobile);

  testWidgets('the switch in chat settings is saved', (tester) async {
    AppSendOnEnter.current.value = false;
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ChatSettingsScreen(),
      ),
    );
    await tester.pump();

    final tile = find.widgetWithText(SettingsToggleTile, 'Отправлять по Enter');
    expect(tile, findsOne);
    expect(find.text('Если выключено, Enter переносит строку'), findsOne);
    await tester.tap(tile);
    await tester.pump();

    expect(AppSendOnEnter.current.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(AppSendOnEnter.prefKey), isTrue);
  });
}
