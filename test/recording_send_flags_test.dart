import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/crypto/e2ee_service.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/storage/chat_encryption_store.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _account = 101;
const _chat = 404;

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPathProvider(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

class _RecordingApi extends Api {
  final payloads = <Map<dynamic, dynamic>>[];

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    beforeSend?.call();
    payloads.add(payload);
    return Packet(cmd: CmdType.ok, payload: const {});
  }

  Map<dynamic, dynamic> get message =>
      payloads.single['message'] as Map<dynamic, dynamic>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _RecordingApi api;
  late MessagesModule sender;

  setUpAll(AppDatabase.init);

  setUp(() async {
    SharedPreferences.setMockInitialValues({'active_account_id': '$_account'});
    final directory = await Directory.systemTemp.createTemp(
      'synthetic_send_flags',
    );
    final previousProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    await databaseFactory.setDatabasesPath(directory.path);
    await AppDatabase.saveProfile(ProfileData.stub(_account));
    E2eeService.instance.forgetAccount(_account);
    await ChatEncryptionStore.instance.setEnabled(_account, _chat, false);
    api = _RecordingApi();
    sender = MessagesModule(api);
    addTearDown(() async {
      await api.dispose();
      await AppDatabase.close();
      PathProviderPlatform.instance = previousProvider;
      await directory.delete(recursive: true);
    });
  });

  test('a voice message sends both flags off by default', () async {
    await sender.sendAudioMessage(_chat, 'synthetic', duration: 1000);
    expect(api.message['isLive'], isFalse);
    expect(api.message['detectShare'], isFalse);
  });

  test('a video note sends both flags off by default', () async {
    await sender.sendVideoNoteMessage(_chat, 'synthetic', duration: 1000);
    expect(api.message['isLive'], isFalse);
    expect(api.message['detectShare'], isFalse);
  });

  test('a voice message sends the chosen flags as they are', () async {
    await sender.sendAudioMessage(
      _chat,
      'synthetic',
      duration: 1000,
      wave: Uint8List(80),
      flags: const SendFlags(isLive: true),
    );
    expect(api.message['isLive'], isTrue);
    expect(api.message['detectShare'], isFalse);
  });

  test('a video note sends the chosen flags as they are', () async {
    await sender.sendVideoNoteMessage(
      _chat,
      'synthetic',
      duration: 1000,
      flags: const SendFlags(detectShare: true),
    );
    expect(api.message['isLive'], isFalse);
    expect(api.message['detectShare'], isTrue);
  });
}
