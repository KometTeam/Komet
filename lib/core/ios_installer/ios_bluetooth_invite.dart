import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ios_bluetooth_ids.dart';

class IosNearbyInvite {
  const IosNearbyInvite({required this.id, required this.name});

  final String id;
  final String name;
}

class IosBluetoothInvite {
  static final Guid service = Guid(kometSignerServiceUuid);

  Future<List<IosNearbyInvite>> scan({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    try {
      if (!await FlutterBluePlus.isSupported) return const [];
    } on Object {
      return const [];
    }
    String? adapter;
    try {
      final state = await FlutterBluePlus.adapterState
          .firstWhere(
            (state) => state.toString() != 'BmAdapterStateEnum.unknown',
          )
          .timeout(const Duration(seconds: 2));
      adapter = state.toString();
    } on Object {
      return const [];
    }
    if (adapter != 'BmAdapterStateEnum.on') return const [];
    final found = <String, IosNearbyInvite>{};
    final subscription = FlutterBluePlus.onScanResults.listen((results) {
      for (final result in results) {
        final name = result.advertisementData.advName.isNotEmpty
            ? result.advertisementData.advName
            : result.device.platformName;
        if (name.isEmpty) continue;
        found[result.device.remoteId.str] = IosNearbyInvite(
          id: result.device.remoteId.str,
          name: name,
        );
      }
    });
    try {
      await FlutterBluePlus.startScan(
        withServices: [service],
        timeout: timeout,
      );
      final deadline = DateTime.now().add(timeout + const Duration(seconds: 2));
      while (FlutterBluePlus.isScanningNow &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } on Object {
      return const [];
    } finally {
      await subscription.cancel();
      await FlutterBluePlus.stopScan();
    }
    return found.values.toList();
  }
}
