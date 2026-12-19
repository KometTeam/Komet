import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/backend/modules/upload_service.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/frontend/screens/chats/chat/chat_controller.dart';
import 'package:komet/frontend/screens/chats/chat/chat_media_send_controller.dart';
import 'package:komet/frontend/screens/chats/chat/upload_status.dart';
import 'package:komet/models/attachment.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _me = 101;
const int _chatId = 303;

class _SyntheticPaths extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPaths(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getTemporaryPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ChatController chat;
  late ChatMediaSendController media;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('komet-retry-flags-');
    final previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SyntheticPaths(dir.path);
    await AppDatabase.init();
    await AppDatabase.saveProfile(ProfileData.stub(_me));
    chat = ChatController()
      ..myId = _me
      ..chatId = _chatId;
    media = ChatMediaSendController(
      chatController: chat,
      showAttachmentPanel: ValueNotifier(false),
      uploadStatus: ValueNotifier(const UploadStatus()),
      bumpMessages: () {},
      scrollToBottom: () {},
      setLastSentId: (_) {},
      notify: (_) {},
      isMounted: () => true,
      encryptionEnabled: () => false,
      encryptOutgoing: (text, {notify = true}) async => text,
      confirmSend: () async => true,
      markHasScheduled: () {},
      takeReply: () => null,
    );
    addTearDown(() async {
      await AppDatabase.loadChat(_me, _chatId);
      await AppDatabase.close();
      PathProviderPlatform.instance = previous;
      await dir.delete(recursive: true);
    });
  });

  const flags = SendFlags(isLive: true, detectShare: true);

  for (final note in [false, true]) {
    test('a retry keeps the chosen flags, video note: $note', () async {
      final file = File('${dir.path}/synthetic.bin')..writeAsBytesSync([1]);
      final MessageAttachment attachment = note
          ? VideoAttachment(videoType: 1, duration: 900, localPath: file.path)
          : AudioAttachment(duration: 900, localPath: file.path);
      final sent = media.addOptimisticMediaMessage(attachment, flags: flags);
      expect(sent.previewPayload['attaches'], hasLength(1));

      final failed = sent.copyWith(status: 'error');
      chat.setMessageAt(chat.indexOfId(sent.id), failed);
      final settled = UploadService.instance.events.firstWhere(
        (event) => event is UploadJobFailed,
      );
      await media.retry(failed);

      final again = chat.messages.single;
      expect(again.id, isNot(sent.id));
      expect(SendFlags.fromPayload(again.payload), flags);
      await settled;
    });
  }

  test('a message without flags carries no payload', () {
    final sent = media.addOptimisticMediaMessage(
      const AudioAttachment(duration: 900, localPath: '/tmp/synthetic.ogg'),
    );
    expect(sent.payload, isNull);
  });
}
