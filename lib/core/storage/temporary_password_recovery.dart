import 'dart:convert';

import 'token_storage.dart';

class TemporaryPasswordRecovery {
  const TemporaryPasswordRecovery({
    required this.accountId,
    required this.password,
  });

  final int accountId;
  final String password;

  static Future<TemporaryPasswordRecovery?> read(int accountId) async {
    final raw = await TokenStorage.readSecure(
      'temporary_2fa_recovery_$accountId',
    );
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    if (data['accountId'] != accountId) {
      throw const FormatException('Invalid recovery account');
    }
    return TemporaryPasswordRecovery(
      accountId: accountId,
      password: data['password'] as String,
    );
  }
}
