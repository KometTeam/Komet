import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

class IosNativeSigner {
  static const MethodChannel _methods = MethodChannel(
    'ru.komet.app/ios_signer',
  );
  static const EventChannel _channel = EventChannel(
    'ru.komet.app/ios_signer_events',
  );

  static bool get isAvailable => Platform.isIOS;

  Stream<Map<String, Object?>> get events =>
      _channel.receiveBroadcastStream().map((event) => _asMap(event));

  Future<Map<String, Object?>> status() async =>
      _asMap(await _methods.invokeMethod<Object?>('status'));

  Future<Map<String, Object?>> facts() async =>
      _asMap(await _methods.invokeMethod<Object?>('facts'));

  Future<Map<String, Object?>> exportState(String helperPublicKey) async =>
      _asMap(
        await _methods.invokeMethod<Object?>('exportState', {
          'helperPub': helperPublicKey,
        }),
      );

  Future<void> importState(String box) =>
      _methods.invokeMethod<void>('importState', {'box': box});

  Future<void> signOut({bool everything = false}) =>
      _methods.invokeMethod<void>('signOut', {'everything': everything});

  Future<void> connect({
    required String host,
    required int port,
    required String pairingCode,
  }) => _methods.invokeMethod<void>('connect', {
    'host': host,
    'port': port,
    'pairingCode': pairingCode,
  });

  Future<void> disconnect() => _methods.invokeMethod<void>('disconnect');

  Future<void> discover() => _methods.invokeMethod<void>('discover');

  Future<void> startInvite() => _methods.invokeMethod<void>('startInvite');

  Future<void> stopInvite() => _methods.invokeMethod<void>('stopInvite');

  Future<void> startBleScan() => _methods.invokeMethod<void>('startBleScan');

  Future<void> stopBleScan() => _methods.invokeMethod<void>('stopBleScan');

  Future<void> startSign({
    String udid = '',
    bool newCertificate = false,
    String? profileOnly,
    String? kometIpa,
    String? email,
    String? password,
  }) {
    final arguments = <String, Object?>{
      'udid': udid,
      'newCert': newCertificate,
    };
    if (profileOnly != null) arguments['profileOnly'] = profileOnly;
    if (kometIpa != null) arguments['kometIpa'] = kometIpa;
    if (email != null && email.isNotEmpty) arguments['email'] = email;
    if (password != null && password.isNotEmpty) {
      arguments['password'] = password;
    }
    return _methods.invokeMethod<void>('startSign', arguments);
  }

  Future<void> submitBox(String box) =>
      _methods.invokeMethod<void>('submitBox', {'box': box});

  Future<void> submitAnswer(Map<String, Object?> answer) =>
      _methods.invokeMethod<void>('submitBox', answer);

  Future<void> want(String what) =>
      _methods.invokeMethod<void>('want', {'what': what});

  Future<void> updateAutomation({
    required bool enabled,
    required int intervalHours,
  }) => _methods.invokeMethod<void>('setAutomation', {
    'enabled': enabled,
    'intervalHours': intervalHours,
  });

  Future<void> stopSign() => _methods.invokeMethod<void>('stopSign');

  static Map<String, Object?> _asMap(Object? raw) {
    if (raw is Map) {
      return raw.map((key, value) => MapEntry('$key', value));
    }
    return const {};
  }
}
