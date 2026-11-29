import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart' as ble;
import 'package:dbus/dbus.dart';

import 'ios_bluetooth_ids.dart';
import 'signer_crypto.dart';

class IosBleAdvertiser {
  static const serviceUuid = kometSignerServiceUuid;

  final _nonce = randomBytes(8);
  bool _running = false;
  DBusClient? _client;
  _Advertisement? _advertisement;
  DBusObjectPath? _adapter;

  bool get isSupported =>
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;
  bool get running => _running;

  Future<bool> probe() async {
    if (!Platform.isLinux) return true;
    DBusClient? client;
    try {
      client = DBusClient.system();
      final bus = DBusRemoteObject(
        client,
        name: 'org.freedesktop.DBus',
        path: DBusObjectPath('/org/freedesktop/DBus'),
      );
      final response = await bus
          .callMethod('org.freedesktop.DBus', 'NameHasOwner', [
            const DBusString('org.bluez'),
          ])
          .timeout(const Duration(seconds: 2));
      return response.returnValues.first.asBoolean() == true;
    } on Object {
      return false;
    } finally {
      await client?.close();
    }
  }

  Future<bool> start(String name) async {
    if (_running) return true;
    if (!await probe()) return false;
    try {
      if (Platform.isLinux) {
        await _startLinux(name);
      } else {
        await ble.PeripheralManager().startAdvertising(
          ble.Advertisement(
            name: name,
            serviceUUIDs: [ble.UUID.fromString(serviceUuid)],
          ),
        );
      }
      _running = true;
      return true;
    } on Object {
      await stop();
      return false;
    }
  }

  Future<void> _startLinux(String name) async {
    final client = DBusClient.system();
    final adapter = await _findAdapter(client);
    if (adapter == null) {
      await client.close();
      throw StateError('No Bluetooth adapter');
    }
    final advertisement = _Advertisement(name, _nonce);
    await client.registerObject(advertisement);
    final manager = DBusRemoteObject(client, name: 'org.bluez', path: adapter);
    await manager
        .callMethod(
          'org.bluez.LEAdvertisingManager1',
          'RegisterAdvertisement',
          [
            DBusObjectPath(advertisement.path.value),
            DBusDict.stringVariant({}),
          ],
        )
        .timeout(const Duration(seconds: 5));
    _client = client;
    _advertisement = advertisement;
    _adapter = adapter;
  }

  Future<DBusObjectPath?> _findAdapter(DBusClient client) async {
    for (var index = 0; index < 4; index++) {
      final path = DBusObjectPath('/org/bluez/hci$index');
      final object = DBusRemoteObject(client, name: 'org.bluez', path: path);
      try {
        await object
            .getProperty('org.bluez.Adapter1', 'Address')
            .timeout(const Duration(milliseconds: 500));
        return path;
      } on Object {
        continue;
      }
    }
    return null;
  }

  Future<void> stop() async {
    final client = _client;
    final advertisement = _advertisement;
    final adapter = _adapter;
    _running = false;
    _client = null;
    _advertisement = null;
    _adapter = null;
    if (client == null) {
      if (Platform.isWindows || Platform.isMacOS) {
        try {
          await ble.PeripheralManager().stopAdvertising();
        } on Object {
          return;
        }
      }
      return;
    }
    try {
      if (adapter != null && advertisement != null) {
        final manager = DBusRemoteObject(
          client,
          name: 'org.bluez',
          path: adapter,
        );
        await manager.callMethod(
          'org.bluez.LEAdvertisingManager1',
          'UnregisterAdvertisement',
          [DBusObjectPath(advertisement.path.value)],
        );
      }
    } on Object {
      // The adapter may already be gone.
    }
    if (advertisement != null) {
      try {
        await client.unregisterObject(advertisement);
      } on Object {
        // Ignore a closed bus.
      }
    }
    await client.close();
  }
}

class _Advertisement extends DBusObject {
  _Advertisement(this.name, this.nonce) : super(DBusObjectPath(_path));

  static const _path = '/ru/komet/signer/advertisement0';
  static const _interface = 'org.bluez.LEAdvertisement1';

  final String name;
  final Uint8List nonce;

  DBusValue _property(String property) {
    return switch (property) {
      'Type' => const DBusString('peripheral'),
      'ServiceUUIDs' => DBusArray.string([IosBleAdvertiser.serviceUuid]),
      'LocalName' => DBusString(name),
      'ServiceData' => DBusDict.stringVariant({
        IosBleAdvertiser.serviceUuid: DBusArray.byte([1, ...nonce]),
      }),
      _ => throw StateError('Unknown property $property'),
    };
  }

  @override
  List<DBusIntrospectInterface> introspect() => [
    DBusIntrospectInterface(
      _interface,
      properties: [
        DBusIntrospectProperty('Type', DBusSignature('s')),
        DBusIntrospectProperty('ServiceUUIDs', DBusSignature('as')),
        DBusIntrospectProperty('LocalName', DBusSignature('s')),
        DBusIntrospectProperty('ServiceData', DBusSignature('a{sv}')),
      ],
    ),
  ];

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface != _interface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    return DBusGetAllPropertiesResponse({
      for (final property in [
        'Type',
        'ServiceUUIDs',
        'LocalName',
        'ServiceData',
      ])
        property: _property(property),
    });
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    if (interface != _interface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    try {
      return DBusGetPropertyResponse(_property(name));
    } on Object {
      return DBusMethodErrorResponse.unknownProperty();
    }
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(
    DBusMethodCall methodCall,
  ) async => DBusMethodErrorResponse.unknownMethod();
}
