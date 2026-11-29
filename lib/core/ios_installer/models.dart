import 'dart:convert';

enum IosSignerErrorKind { transient, userAction, critical }

class IosInstallerException implements Exception {
  const IosInstallerException(
    this.code,
    this.message, {
    this.kind = IosSignerErrorKind.transient,
    this.detail,
  });

  final String code;
  final String message;
  final IosSignerErrorKind kind;
  final String? detail;

  @override
  String toString() => '$code: $message';
}

enum IosDeviceLink { usb, wifi }

class IosDevice {
  const IosDevice({
    required this.udid,
    required this.name,
    this.usb = false,
    this.ip = '',
    this.model = '',
    this.iosVersion = '',
  });

  final String udid;
  final String name;
  final bool usb;
  final String ip;
  final String model;
  final String iosVersion;

  bool get reachable => usb || ip.isNotEmpty;
  IosDeviceLink get link => usb ? IosDeviceLink.usb : IosDeviceLink.wifi;
  String get displayName => name.isEmpty ? udid : name;

  static IosDevice? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final udid = raw['udid'];
    if (udid is! String || udid.isEmpty) return null;
    return IosDevice(
      udid: udid,
      name: raw['name'] is String ? raw['name'] as String : '',
      usb: raw['usb'] == true,
      ip: raw['ip'] is String ? raw['ip'] as String : '',
      model: raw['model'] is String ? raw['model'] as String : '',
      iosVersion: raw['ios'] is String ? raw['ios'] as String : '',
    );
  }
}

class SigningCertificate {
  const SigningCertificate({
    required this.serial,
    required this.name,
    this.machine = '',
    this.expiresAt,
    this.ours = false,
  });

  final String serial;
  final String name;
  final String machine;
  final DateTime? expiresAt;
  final bool ours;

  bool get expired => expiresAt != null && expiresAt!.isBefore(DateTime.now());

  static SigningCertificate? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final serial = raw['serial'];
    if (serial is! String || serial.isEmpty) return null;
    return SigningCertificate(
      serial: serial,
      name: raw['name'] is String ? raw['name'] as String : '',
      machine: raw['machine'] is String ? raw['machine'] as String : '',
      expiresAt: parseSeconds(raw['expires']),
      ours: raw['ours'] == true,
    );
  }
}

class InstalledKometApp {
  const InstalledKometApp({
    required this.bundleId,
    required this.name,
    this.version = '',
    this.team = '',
    this.expiresAt,
  });

  final String bundleId;
  final String name;
  final String version;
  final String team;
  final DateTime? expiresAt;

  bool get isKomet =>
      bundleId == 'ru.komet.app' || bundleId.startsWith('ru.komet.app.');

  static InstalledKometApp? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final bundleId = raw['bundleId'];
    if (bundleId is! String || bundleId.isEmpty) return null;
    return InstalledKometApp(
      bundleId: bundleId,
      name: raw['name'] is String ? raw['name'] as String : bundleId,
      version: raw['version'] is String ? raw['version'] as String : '',
      team: raw['team'] is String ? raw['team'] as String : '',
      expiresAt: parseSeconds(raw['expires']),
    );
  }
}

class IosAppId {
  const IosAppId({required this.identifier, this.name = '', this.expiresAt});

  final String identifier;
  final String name;
  final DateTime? expiresAt;

  static IosAppId? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    return IosAppId(
      identifier: id,
      name: raw['name'] is String ? raw['name'] as String : '',
      expiresAt: parseSeconds(raw['expires']),
    );
  }
}

class IosAppIdsSnapshot {
  const IosAppIdsSnapshot({
    this.team = '',
    this.teamName = '',
    this.max = 0,
    this.available = 0,
    this.ids = const [],
  });

  final String team;
  final String teamName;
  final int max;
  final int available;
  final List<IosAppId> ids;
}

class IosHelperInfo {
  const IosHelperInfo({
    required this.version,
    this.anyIpa = false,
    this.anisetteUrl = '',
  });

  final String version;
  final bool anyIpa;
  final String anisetteUrl;
}

class SigningState {
  const SigningState(this.values);

  static const empty = SigningState(<String, String>{});

  final Map<String, String> values;

  bool get isEmpty => values.isEmpty;
  String get email => values['email'] ?? '';
  String get anisetteUrl => values['anisette_url'] ?? '';

  DateTime? get sessionExpiresAt => parseMillis(values['xcode_token_expiry']);

  bool get hasDeveloperSession =>
      (values['xcode_token'] ?? '').isNotEmpty &&
      (sessionExpiresAt?.isAfter(DateTime.now()) ?? false);

  SigningState withoutSession() {
    const sessionKeys = [
      'xcode_token',
      'xcode_token_expiry',
      'xcode_token_duration',
      'adsid',
    ];
    return SigningState({
      for (final entry in values.entries)
        if (!sessionKeys.contains(entry.key)) entry.key: entry.value,
    });
  }

  static SigningState fromJson(Object? raw) {
    if (raw is! Map) return empty;
    return SigningState({
      for (final entry in raw.entries)
        if (entry.key is String && entry.value is String)
          entry.key as String: entry.value as String,
    });
  }

  Map<String, String> toJson() => Map<String, String>.of(values);
}

class IosAutomationSettings {
  const IosAutomationSettings({
    this.enabled = false,
    this.intervalHours = 6,
    this.minProfileLeadHours = 72,
  });

  static const defaults = IosAutomationSettings();

  final bool enabled;
  final int intervalHours;
  final int minProfileLeadHours;

  IosAutomationSettings copyWith({
    bool? enabled,
    int? intervalHours,
    int? minProfileLeadHours,
  }) {
    return IosAutomationSettings(
      enabled: enabled ?? this.enabled,
      intervalHours: intervalHours ?? this.intervalHours,
      minProfileLeadHours: minProfileLeadHours ?? this.minProfileLeadHours,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'intervalHours': intervalHours,
    'minProfileLeadHours': minProfileLeadHours,
  };

  static IosAutomationSettings fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final interval = raw['intervalHours'];
    final lead = raw['minProfileLeadHours'];
    return IosAutomationSettings(
      enabled: raw['enabled'] == true,
      intervalHours: interval is int && interval > 0 ? interval : 6,
      minProfileLeadHours: lead is int && lead >= 0 ? lead : 72,
    );
  }
}

enum IosOperationKind {
  checkEnvironment,
  authenticate,
  signAndInstall,
  refreshAppIds,
  refreshProfiles,
  exportState,
}

enum IosOperationPhase {
  idle,
  running,
  waitingForTwoFactor,
  waitingForCertificateChoice,
  succeeded,
  failed,
  cancelled,
}

class IosInstallerOperation {
  const IosInstallerOperation({
    required this.id,
    required this.kind,
    this.phase = IosOperationPhase.idle,
    this.stage = '',
    this.percent = 0,
    this.message = '',
    this.error,
    this.needsSms = false,
    this.certificates = const [],
    this.startedAt,
    this.finishedAt,
  });

  final String id;
  final IosOperationKind kind;
  final IosOperationPhase phase;
  final String stage;
  final int percent;
  final String message;
  final IosInstallerException? error;
  final bool needsSms;
  final List<SigningCertificate> certificates;
  final DateTime? startedAt;
  final DateTime? finishedAt;

  bool get active =>
      phase == IosOperationPhase.running ||
      phase == IosOperationPhase.waitingForTwoFactor ||
      phase == IosOperationPhase.waitingForCertificateChoice;

  bool get finished =>
      phase == IosOperationPhase.succeeded ||
      phase == IosOperationPhase.failed ||
      phase == IosOperationPhase.cancelled;

  IosInstallerOperation copyWith({
    IosOperationPhase? phase,
    String? stage,
    int? percent,
    String? message,
    IosInstallerException? error,
    bool clearError = false,
    bool? needsSms,
    List<SigningCertificate>? certificates,
    DateTime? startedAt,
    DateTime? finishedAt,
  }) {
    return IosInstallerOperation(
      id: id,
      kind: kind,
      phase: phase ?? this.phase,
      stage: stage ?? this.stage,
      percent: percent ?? this.percent,
      message: message ?? this.message,
      error: clearError ? null : error ?? this.error,
      needsSms: needsSms ?? this.needsSms,
      certificates: certificates ?? this.certificates,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
    );
  }
}

enum IosInstallerEventType {
  progress,
  stage,
  twoFactorRequired,
  certificateChoiceRequired,
  note,
  appItem,
  completed,
  stateUpdated,
  error,
  linkChanged,
  automationChanged,
}

class IosInstallerEvent {
  const IosInstallerEvent(this.type, [this.data = const <String, Object?>{}]);

  final IosInstallerEventType type;
  final Map<String, Object?> data;

  String get message =>
      data['message'] is String ? data['message'] as String : '';
}

DateTime? parseMillis(Object? raw) {
  final value = raw is int ? raw : int.tryParse('${raw ?? ''}');
  if (value == null || value <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(value);
}

DateTime? parseSeconds(Object? raw) {
  final value = raw is int ? raw : int.tryParse('${raw ?? ''}');
  if (value == null || value <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(value * 1000);
}

Map<String, Object?> decodeJsonObject(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is Map<String, Object?>) return decoded;
  if (decoded is Map) {
    return decoded.map((key, value) => MapEntry('$key', value));
  }
  throw const FormatException('JSON object expected');
}

IosInstallerException helperError(Map<String, Object?> event) {
  final kind = event['kind'] is String ? event['kind'] as String : 'other';
  final message = event['message'] is String
      ? event['message'] as String
      : 'The signing helper reported an error';
  final detail = event['detail'] is String ? event['detail'] as String : null;
  final helperCode = event['code'];
  var code = 'COULD_NOT_SIGN';
  if (kind == 'auth' || kind == 'password') code = 'AUTH_REQUIRED';
  if (kind == 'session') code = 'SESSION_EXPIRED';
  if (kind == 'developer') {
    code = helperCode is int ? 'DEVELOPER_$helperCode' : 'DEVELOPER_ERROR';
  }
  if (kind == 'device') code = 'DEVICE_NOT_FOUND';
  if (kind == 'needipa') code = 'IPA_MISSING';
  if (kind == 'certs') code = 'NO_CERT_SLOT';
  var errorKind = IosSignerErrorKind.critical;
  if (kind == 'auth' ||
      kind == 'password' ||
      kind == 'session' ||
      kind == 'developer' ||
      kind == 'certs') {
    errorKind = IosSignerErrorKind.userAction;
  }
  if (kind == 'device') errorKind = IosSignerErrorKind.transient;
  var effectiveMessage = message;
  if (kind == 'device') {
    final haystack = '${detail ?? ''} $message'.toLowerCase();
    if (haystack.contains('socket') ||
        haystack.contains('usbmuxd') ||
        haystack.contains('connection refused')) {
      code = 'USBMUXD_UNAVAILABLE';
      errorKind = IosSignerErrorKind.userAction;
      effectiveMessage =
          'usbmuxd is not running: install and start usbmuxd, '
          'then reconnect the device';
    }
  }
  return IosInstallerException(
    code,
    effectiveMessage,
    kind: errorKind,
    detail: detail,
  );
}
