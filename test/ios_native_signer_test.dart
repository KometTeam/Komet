import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/ios_installer/ios_native_signer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ru.komet.app/ios_signer');
  MethodCall? captured;

  setUp(() {
    captured = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          captured = call;
          return <String, Object?>{};
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('startSign forwards the typed Apple ID once', () async {
    await IosNativeSigner().startSign(
      udid: '',
      email: 'user@example.invalid',
      password: 'synthetic',
    );
    expect(captured?.method, 'startSign');
    expect(captured?.arguments['email'], 'user@example.invalid');
    expect(captured?.arguments['password'], 'synthetic');
  });

  test('signOut keeps the certificate when everything is false', () async {
    await IosNativeSigner().signOut(everything: false);
    expect(captured?.method, 'signOut');
    expect(captured?.arguments['everything'], false);
  });

  test('automation is sent as sign.set style settings', () async {
    await IosNativeSigner().updateAutomation(enabled: true, intervalHours: 6);
    expect(captured?.method, 'setAutomation');
    expect(captured?.arguments['enabled'], true);
    expect(captured?.arguments['intervalHours'], 6);
  });
}
