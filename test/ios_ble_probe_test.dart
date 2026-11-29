import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/ios_installer/ios_ble_advertiser.dart';
import 'package:komet/core/ios_installer/ios_bluetooth_invite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('advertising probe finishes quickly without BlueZ', () async {
    final watch = Stopwatch()..start();
    await IosBleAdvertiser().probe();
    watch.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
  });

  test('scan finishes when the plugin is not available', () async {
    final watch = Stopwatch()..start();
    final found = await IosBluetoothInvite().scan(
      timeout: const Duration(milliseconds: 100),
    );
    watch.stop();
    expect(found, isEmpty);
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });
}
