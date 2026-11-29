import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/ios_installer/signer_crypto.dart';
import 'package:komet/core/ios_installer/signer_process.dart';

void main() {
  late String executable;

  setUpAll(() async {
    final found = await SignerExecutable.locate();
    if (found == null) {
      markTestSkipped('komet-ios-signer is not built');
      return;
    }
    executable = found;
  });

  test('helper reports its protocol and Komet version', () async {
    if (executable.isEmpty) return;
    final process = await SignerProcess.start(executable, const {'op': 'info'});
    final events = await process.events.toList();
    final code = await process.exitCode;
    await process.dispose();
    expect(code, 0);
    expect(events, isNotEmpty);
    expect(events.first['ev'], 'info');
    expect(events.first['anyIpa'], isTrue);
    expect(events.first['version'], matches(RegExp(r'^\d+\.\d+')));
  });

  test('install refuses a local IPA without the custom IPA flag', () async {
    if (executable.isEmpty) return;
    final process = await SignerProcess.start(executable, const {
      'op': 'install',
      'udid': 'TEST-UDID-0001',
      'ipa': '/tmp/komet-unlisted.ipa',
    });
    final events = await process.events.toList();
    final code = await process.exitCode;
    await process.dispose();
    expect(code, 1);
    final error = events.where((event) => event['ev'] == 'error').firstOrNull;
    expect(error, isNotNull);
    expect('${error!['message']}', contains('Komet'));
  });

  test('install accepts a local IPA only with allow_custom_ipa', () async {
    if (executable.isEmpty) return;
    final process = await SignerProcess.start(executable, const {
      'op': 'install',
      'udid': 'TEST-UDID-0001',
      'ipa': '/tmp/komet-unlisted.ipa',
      'allow_custom_ipa': true,
    });
    final events = await process.events.toList();
    await process.exitCode;
    await process.dispose();
    final error = events.where((event) => event['ev'] == 'error').firstOrNull;
    expect(error, isNotNull);
    expect(error!['kind'], 'password');
  });

  test('certs without a session asks for Apple ID', () async {
    if (executable.isEmpty) return;
    final process = await SignerProcess.start(executable, const {
      'op': 'certs',
      'state': <String, String>{},
    });
    final events = await process.events.toList();
    await process.exitCode;
    await process.dispose();
    final error = events.where((event) => event['ev'] == 'error').firstOrNull;
    expect(error, isNotNull);
    expect(error!['kind'], 'password');
  });

  test('login error output carries no Apple ID', () async {
    if (executable.isEmpty) return;
    final process = await SignerProcess.start(executable, const {
      'op': 'login',
      'email': 'user@example.invalid',
    });
    final events = await process.events.toList();
    await process.exitCode;
    await process.dispose();
    expect(events.toString(), isNot(contains('user@example.invalid')));
    final error = events.where((event) => event['ev'] == 'error').firstOrNull;
    expect(error, isNotNull);
    expect(error!['kind'], 'password');
  });

  test('sealed install asks for Apple ID when no state is supplied', () async {
    if (executable.isEmpty) return;
    final process = await SignerProcess.start(executable, const {
      'op': 'install',
      'udid': 'TEST-UDID-0001',
      'sealed': true,
    });
    final events = <Map<String, Object?>>[];
    final key = Completer<Map<String, Object?>>();
    final subscription = process.events.listen((event) {
      events.add(event);
      if (event['ev'] == 'key' && !key.isCompleted) key.complete(event);
    });
    final keyEvent = await key.future.timeout(const Duration(seconds: 20));
    final seal = await HelperSeal.create('${keyEvent['pub']}');
    await process.send({
      'pub': seal.publicKeyBase64,
      'box': await seal.sealRequest({'state': <String, String>{}}),
    });
    final code = await process.exitCode.timeout(const Duration(seconds: 60));
    await subscription.cancel();
    await process.dispose();
    expect(code, 1);
    final error = events.where((event) => event['ev'] == 'error').firstOrNull;
    expect(error, isNotNull);
    expect(error!['kind'], 'password');
    expect(seal.publicKeyBase64, isNotEmpty);
  });
}
