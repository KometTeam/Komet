import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/desktop_platform.dart';
import 'automation_plan.dart';
import 'automation_scheduler.dart';
import 'install_operation.dart';
import 'ios_ble_advertiser.dart';
import 'ipa_cache.dart';
import 'lan_link.dart';
import 'models.dart';
import 'ipa_source.dart';
import 'retry_policy.dart';
import 'signer_crypto.dart';
import 'signer_process.dart';
import 'signing_state_store.dart';
import 'vault.dart';

export 'install_operation.dart';
export 'models.dart';
export 'ipa_source.dart' show IosIpaBuild;

class IosInstaller extends ChangeNotifier {
  IosInstaller._();

  static const _prefAutoEnabled = 'ios_installer_auto_enabled';
  static const _prefInterval = 'ios_installer_interval_hours';
  static const _prefLead = 'ios_installer_min_profile_lead_hours';
  static const _prefPlan = 'ios_installer_plan';
  static const _prefRetry = 'ios_installer_retry';
  static const _prefLastReleaseTag = 'ios_installer_last_release_tag';

  static IosInstaller? _shared;

  static Future<IosInstaller> create() async {
    final installer = IosInstaller._();
    await installer._load();
    return installer;
  }

  static Future<IosInstaller> shared() async => _shared ??= await create();

  final IosSigningVault _vault = IosSigningVault();
  final IosIpaCache _cache = IosIpaCache();
  late final IosIpaSource _releases = IosIpaSource(cache: _cache);
  late final IosAutomationScheduler _scheduler = IosAutomationScheduler(
    onDue: _onAutomationDue,
  );
  final StreamController<IosInstallerEvent> _events =
      StreamController<IosInstallerEvent>.broadcast();

  SharedPreferences? _prefs;
  String? _executable;
  IosHelperInfo? _helperInfo;
  SigningStateStore _states = SigningStateStore.empty;
  String? _activeUdid;
  String? _relayUdid;

  SigningState get _signingState => _states.defaultState;
  List<IosDevice> _devices = const [];
  List<SigningCertificate> _certificates = const [];
  List<IosAppId> _appIds = const [];
  List<InstalledKometApp> _apps = const [];
  IosAutomationSettings _automation = IosAutomationSettings.defaults;
  AutomationPlan _plan = const AutomationPlan();
  IosInstallerOperation? _operation;
  InstallRunState _installRun = InstallRunState.idle;
  IosRetryState _retry = IosRetryState.reset;
  IosIpaBuild? _availableRelease;
  String? _lastInstalledReleaseTag;
  String? _startupError;
  List<String> _addresses = const [];

  SignerProcess? _process;
  HelperSeal? _seal;
  Completer<IosInstallerException?>? _operationDone;
  Timer? _idleTimer;
  bool _cancelling = false;
  IosSignerLink? _link;
  final IosBleAdvertiser _bleAdvertiser = IosBleAdvertiser();
  bool? _bleAvailable;
  IosSignerLinkPeer? _relayPeer;
  bool _disposed = false;
  AppLifecycleListener? _lifecycle;

  bool get isSupportedPlatform => !kIsWeb && isDesktopPlatform;
  bool get isReady => _executable != null;
  String? get startupError => _startupError;
  List<IosDevice> get devices => List.unmodifiable(_devices);
  List<SigningCertificate> get certificates => List.unmodifiable(_certificates);
  List<IosAppId> get appIds => List.unmodifiable(_appIds);
  List<InstalledKometApp> get apps => List.unmodifiable(_apps);
  IosHelperInfo? get helperInfo => _helperInfo;
  SigningState get signingState => _states.defaultState;

  SigningState signingStateFor(String udid) => _states.forDevice(udid);
  IosAutomationSettings get automation => _automation;
  IosInstallerOperation? get operation => _operation;
  InstallRunState get installRun => _installRun;
  IosIpaBuild? get availableRelease => _availableRelease;
  IosRetryState get retry => _retry;
  Stream<IosInstallerEvent> get events => _events.stream;
  IosSignerLink? get link => _link;
  bool get bleInviteRunning => _bleAdvertiser.running;
  bool get bleInviteSupported => _bleAdvertiser.isSupported;
  bool? get bleInviteAvailable => _bleAvailable;
  DateTime? get nextAutomationRun => _scheduler.nextRun;
  List<String> get linkAddresses => List.unmodifiable(_addresses);

  bool get hasStoredState =>
      !_states.defaultState.isEmpty || _states.devices.isNotEmpty;

  Future<void> _load() async {
    _prefs = await SharedPreferences.getInstance();
    final prefs = _prefs!;
    _automation = IosAutomationSettings(
      enabled: prefs.getBool(_prefAutoEnabled) ?? false,
      intervalHours: prefs.getInt(_prefInterval) ?? 6,
      minProfileLeadHours: prefs.getInt(_prefLead) ?? 72,
    );
    _lastInstalledReleaseTag = prefs.getString(_prefLastReleaseTag);
    final planRaw = prefs.getString(_prefPlan);
    if (planRaw != null) {
      try {
        _plan = AutomationPlan.fromJson(jsonDecode(planRaw));
      } on FormatException {
        _plan = const AutomationPlan();
      }
    }
    final retryRaw = prefs.getString(_prefRetry);
    if (retryRaw != null) {
      try {
        _retry = IosRetryState.fromJson(jsonDecode(retryRaw));
      } on FormatException {
        _retry = IosRetryState.reset;
      }
    }
    if (isSupportedPlatform) {
      unawaited(_probeBle());
    }
    _lifecycle = AppLifecycleListener(
      onResume: _scheduleAutomation,
      onShow: _scheduleAutomation,
    );
    _executable = await SignerExecutable.locate();
    if (isSupportedPlatform) {
      await _cache.purgeCorrupt();
      try {
        _states = await _vault.loadStore();
      } on IosInstallerException catch (error) {
        _startupError = error.message;
      }
      await _startLink();
    }
    _scheduleAutomation();
  }

  Future<void>? _initializing;
  bool _initialized = false;

  Future<void> initialize() {
    if (_initialized) return Future<void>.value();
    final running = _initializing;
    if (running != null) return running;
    return _initializing = _initialize().whenComplete(() {
      _initializing = null;
      _initialized = true;
    });
  }

  Future<void> _initialize() async {
    if (!isSupportedPlatform) return;
    if (_executable == null) {
      _startupError ??=
          'The Komet signing helper is not bundled with this build';
      notifyListeners();
      return;
    }
    try {
      await refreshEnvironment();
    } on IosInstallerException catch (error) {
      _startupError = error.message;
      notifyListeners();
    }
  }

  Future<void> refreshEnvironment() async {
    final info = await _runHelper(
      kind: IosOperationKind.checkEnvironment,
      request: const {'op': 'info'},
      timeout: const Duration(seconds: 60),
      quiet: true,
    );
    if (info != null && info['ev'] == 'info') {
      _helperInfo = IosHelperInfo(
        version: '${info['version'] ?? ''}',
        anyIpa: info['anyIpa'] == true,
        anisetteUrl: '${info['anisette'] ?? ''}',
      );
    }
    final devices = await _runHelper(
      kind: IosOperationKind.checkEnvironment,
      request: const {'op': 'devices'},
      timeout: const Duration(seconds: 90),
      quiet: true,
    );
    if (devices != null && devices['ev'] == 'devices') {
      _devices = _parseList(devices['devices'], IosDevice.tryParse);
    }
    if (_devices.isNotEmpty) {
      await _loadInstalledApps(_devices.first);
    }
    if (_signingState.hasDeveloperSession) {
      try {
        await _loadCertificates();
        await _loadAppIds();
      } on IosInstallerException {
        _certificates = const [];
      }
    }
    notifyListeners();
  }

  Future<void> _loadInstalledApps(IosDevice device) async {
    final apps = await _runHelper(
      kind: IosOperationKind.checkEnvironment,
      request: {'op': 'apps', 'udid': device.udid},
      timeout: const Duration(seconds: 120),
      quiet: true,
    );
    if (apps != null && apps['ev'] == 'apps') {
      _apps = _parseList(apps['apps'], InstalledKometApp.tryParse);
      _appsRefreshedAt = DateTime.now();
      _nextAppsRetry = null;
      notifyListeners();
    }
  }

  Future<void> _refreshAppsIfNeeded(IosDevice device) async {
    if (_loadingApps) return;
    final now = DateTime.now();
    if (_apps.isNotEmpty &&
        _appsRefreshedAt != null &&
        now.difference(_appsRefreshedAt!) < const Duration(seconds: 30)) {
      return;
    }
    final retryAt = _nextAppsRetry;
    if (retryAt != null && now.isBefore(retryAt)) return;
    _loadingApps = true;
    try {
      await _loadInstalledApps(device);
    } on IosInstallerException {
      _nextAppsRetry = now.add(const Duration(seconds: 10));
    } finally {
      _loadingApps = false;
    }
  }

  bool _refreshingDevices = false;
  bool _loadingApps = false;
  DateTime? _appsRefreshedAt;
  DateTime? _nextAppsRetry;

  Future<void> refreshDevices() async {
    if (!isSupportedPlatform ||
        _refreshingDevices ||
        (_operation?.active ?? false)) {
      return;
    }
    _refreshingDevices = true;
    try {
      final result = await _runHelper(
        kind: IosOperationKind.checkEnvironment,
        request: const {'op': 'devices'},
        timeout: const Duration(seconds: 20),
        quiet: true,
      );
      if (result == null || result['ev'] != 'devices') return;
      final devices = _parseList(result['devices'], IosDevice.tryParse);
      final changed =
          devices.length != _devices.length ||
          devices.any(
            (device) => !_devices.any(
              (known) =>
                  known.udid == device.udid &&
                  known.usb == device.usb &&
                  known.ip == device.ip,
            ),
          );
      _devices = devices;
      if (changed) notifyListeners();
      if (devices.isNotEmpty) {
        await _refreshAppsIfNeeded(devices.first);
      }
    } on IosInstallerException {
      return;
    } finally {
      _refreshingDevices = false;
    }
  }

  Future<void> refreshAppIds() async {
    if (_states.forDevice(_activeUdid).isEmpty) {
      throw const IosInstallerException(
        'AUTH_REQUIRED',
        'Sign in with the Apple ID first',
        kind: IosSignerErrorKind.userAction,
      );
    }
    await _loadAppIds();
    _emit(IosInstallerEventType.note, {
      'message': 'App IDs refreshed: ${_appIds.length}',
    });
    await _loadCertificates();
  }

  Future<void> _loadAppIds() async {
    final state = _states.forDevice(_activeUdid);
    if (state.isEmpty) return;
    final result = await _runHelper(
      kind: IosOperationKind.refreshAppIds,
      request: {'op': 'appids', 'state': state.toJson()},
      timeout: const Duration(seconds: 120),
      quiet: true,
    );
    if (result != null && result['ev'] == 'appids') {
      _appIds = _parseList(result['ids'], IosAppId.tryParse);
    }
  }

  Future<void> _loadCertificates() async {
    final state = _states.forDevice(_activeUdid);
    if (state.isEmpty) return;
    final result = await _runHelper(
      kind: IosOperationKind.refreshAppIds,
      request: {'op': 'certs', 'state': state.toJson()},
      timeout: const Duration(seconds: 120),
      quiet: true,
    );
    if (result != null && result['ev'] == 'certs') {
      _certificates = _parseList(result['certs'], SigningCertificate.tryParse);
      notifyListeners();
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    _activeUdid = null;
    if (email.trim().isEmpty || password.isEmpty) {
      throw const IosInstallerException(
        'AUTH_REQUIRED',
        'The Apple ID and password are required',
        kind: IosSignerErrorKind.userAction,
      );
    }
    final state = _states.defaultState.toJson();
    final result = await _runHelper(
      kind: IosOperationKind.authenticate,
      request: const {'op': 'login', 'sealed': true},
      secret: {'email': email.trim(), 'password': password, 'state': state},
      timeout: const Duration(minutes: 12),
    );
    if (result != null && result['ev'] == 'done') {
      _emit(IosInstallerEventType.note, {
        'message': 'Signed in to Apple Developer',
      });
      await _loadCertificates();
    }
  }

  Future<void> submitTwoFactorCode(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return;
    await _answer({'code': trimmed});
  }

  Future<void> requestSms([int id = 0]) => _answer({'sms': id});

  Future<void> sendToDevices() => _answer(const {'devices': true});

  Future<void> resendCode() => _answer(const {'resend': true});

  Future<void> abort() => _answer(const {'abort': true});

  Future<void> revokeCertificates(List<String> serials) =>
      _answer({'revoke': serials});

  Future<void> signAndInstall({
    required IosDevice device,
    bool newCertificate = false,
    String? profileOnlyBundle,
    String? ipaPath,
  }) async {
    final deviceState = _states.forDevice(device.udid);
    if (!deviceState.hasDeveloperSession) {
      throw const IosInstallerException(
        'AUTH_REQUIRED',
        'Sign in with the Apple ID before installing Komet',
        kind: IosSignerErrorKind.userAction,
      );
    }
    _activeUdid = device.udid;
    final request = <String, Object?>{
      'op': 'install',
      'udid': device.udid,
      'sealed': true,
      'new_cert': newCertificate,
    };
    if (profileOnlyBundle != null) {
      request['profile_only'] = profileOnlyBundle;
      request.remove('new_cert');
    } else if (ipaPath != null) {
      final file = File(ipaPath);
      if (!await file.exists()) {
        throw const IosInstallerException(
          'IPA_MISSING',
          'The selected IPA does not exist',
          kind: IosSignerErrorKind.userAction,
        );
      }
      request['ipa'] = file.path;
      request['allow_custom_ipa'] = true;
    } else {
      final ipa = await _resolveIpa();
      if (ipa != null) request['komet_ipa'] = ipa.path;
    }
    final secret = <String, Object?>{
      'state': _states.forDevice(_activeUdid).toJson(),
    };
    await _runHelper(
      kind: profileOnlyBundle == null
          ? IosOperationKind.signAndInstall
          : IosOperationKind.refreshProfiles,
      request: request,
      secret: secret,
      timeout: const Duration(minutes: 40),
    );
    try {
      await _loadInstalledApps(device);
    } on IosInstallerException {
      // The install succeeded; a stale app list is not a failure.
    }
    final tag = _availableRelease?.version;
    if (tag != null && tag.isNotEmpty) {
      _lastInstalledReleaseTag = tag;
      await _prefs?.setString(_prefLastReleaseTag, tag);
    }
  }

  Future<File?> _resolveIpa() async {
    final package = await PackageInfo.fromPlatform();
    final cached = await _cache.lookup(package.version);
    if (cached != null) return cached;
    final release = await _releases.latest();
    if (release == null) return null;
    _availableRelease = release;
    return _releases.download(
      release,
      onProgress: (progress) {
        final current = _operation;
        if (current == null) return;
        _operation = current.copyWith(
          percent: (progress * 100).round(),
          message: 'Downloading Komet ${release.version}',
        );
        notifyListeners();
      },
    );
  }

  Future<void> checkForUpdate() async {
    final release = await _releases.latest();
    _availableRelease = release;
    notifyListeners();
  }

  Future<void> updateAutomation(IosAutomationSettings settings) async {
    _automation = settings;
    if (settings.enabled && _plan.next == null) {
      final now = DateTime.now();
      _plan = AutomationPlan(release: now, profile: now);
    }
    final prefs = _prefs;
    if (prefs != null) {
      await prefs.setBool(_prefAutoEnabled, settings.enabled);
      await prefs.setInt(_prefInterval, settings.intervalHours);
      await prefs.setInt(_prefLead, settings.minProfileLeadHours);
    }
    _scheduleAutomation();
    _emit(IosInstallerEventType.automationChanged, {
      'enabled': settings.enabled,
      'intervalHours': settings.intervalHours,
    });
    notifyListeners();
  }

  Future<void> clearIpaCache() async {
    await _cache.clear();
    notifyListeners();
  }

  Future<void> signOut({bool everything = true}) async {
    _states = everything
        ? SigningStateStore.empty
        : _states.withoutSession(_activeUdid);
    await _vault.saveStore(_states);
    _emit(IosInstallerEventType.stateUpdated, {'signedIn': false});
    notifyListeners();
  }

  Future<void> cancelOperation() async {
    final process = _process;
    final done = _operationDone;
    if (process == null || done == null) return;
    _cancelling = true;
    _installRun = _installRun.cancelled();
    await process.kill();
    final current = _operation;
    if (current != null) {
      _operation = current.copyWith(
        phase: IosOperationPhase.cancelled,
        message: 'Cancelled',
        finishedAt: DateTime.now(),
      );
    }
    if (!done.isCompleted) {
      done.complete(
        const IosInstallerException(
          'CANCELLED',
          'The operation was cancelled',
          kind: IosSignerErrorKind.userAction,
        ),
      );
    }
    notifyListeners();
  }

  Future<void> _answer(Map<String, Object?> answer) async {
    final process = _process;
    if (process == null) return;
    final seal = _seal;
    if (seal != null) {
      await process.send({'box': await seal.sealAnswer(answer)});
    } else {
      await process.send(answer);
    }
    final current = _operation;
    if (current != null) {
      _operation = current.copyWith(
        phase: IosOperationPhase.running,
        message: '',
      );
      notifyListeners();
    }
  }

  Future<Map<String, Object?>?> _runHelper({
    required IosOperationKind kind,
    required Map<String, Object?> request,
    Map<String, Object?>? secret,
    Duration timeout = const Duration(minutes: 5),
    bool quiet = false,
  }) async {
    if (!isSupportedPlatform) {
      throw const IosInstallerException(
        'SIGNER_UNSUPPORTED',
        'The iOS installer runs on desktop only',
        kind: IosSignerErrorKind.userAction,
      );
    }
    final executable = _executable;
    if (executable == null) {
      throw const IosInstallerException(
        'SIGNER_NOT_FOUND',
        'The Komet signing helper is not bundled with this build',
        kind: IosSignerErrorKind.userAction,
      );
    }
    if (_operation?.active ?? false) {
      throw const IosInstallerException(
        'BUSY',
        'Another signing operation is running',
        kind: IosSignerErrorKind.transient,
      );
    }
    _cancelling = false;
    _seal = null;
    final installKind =
        kind == IosOperationKind.signAndInstall ||
        kind == IosOperationKind.refreshProfiles;
    if (installKind) _installRun = InstallRunState.idle;
    if (quiet) {
      _operation = null;
    } else {
      final operationId = '${DateTime.now().microsecondsSinceEpoch}';
      _operation = IosInstallerOperation(
        id: operationId,
        kind: kind,
        phase: IosOperationPhase.running,
        startedAt: DateTime.now(),
        message: 'Starting',
      );
      notifyListeners();
    }
    final done = Completer<IosInstallerException?>();
    _operationDone = done;
    final SignerProcess process;
    try {
      process = await SignerProcess.start(executable, request);
    } on Object catch (error) {
      _operation = _operation?.copyWith(
        phase: IosOperationPhase.failed,
        error: IosInstallerException(
          'SIGNER_NOT_FOUND',
          'The signing helper could not start: $error',
          kind: IosSignerErrorKind.userAction,
        ),
        finishedAt: DateTime.now(),
      );
      _operationDone = null;
      notifyListeners();
      throw IosInstallerException(
        'SIGNER_NOT_FOUND',
        'The signing helper could not start: $error',
        kind: IosSignerErrorKind.userAction,
      );
    }
    _process = process;
    _armIdleTimer(timeout);
    Map<String, Object?>? resultEvent;
    final subscription = process.events.listen((event) async {
      try {
        final ev = event['ev'];
        if (ev != 'state' && ev != 'key') resultEvent = event;
        if (event['ev'] == 'key' && secret != null && _seal == null) {
          final seal = await HelperSeal.create('${event['pub'] ?? ''}');
          _seal = seal;
          await process.send({
            'pub': seal.publicKeyBase64,
            'box': await seal.sealRequest(secret),
          });
          return;
        }
        if (event['ev'] == 'state' && event['box'] is String) {
          final seal = _seal;
          if (seal != null) {
            final state = await seal.openState(event['box'] as String);
            await _applyState({'state': state}, udid: _activeUdid);
          }
          return;
        }
        if (event['ev'] == 'state' && event['state'] is Map) {
          await _applyState(event, udid: _activeUdid);
          return;
        }
        _armIdleTimer(timeout);
        if (installKind) _installRun = _installRun.reduce(event);
        _handleEvent(event, quiet: quiet);
        if (event['ev'] == 'done') {
          if (!done.isCompleted) done.complete(null);
        } else if (event['ev'] == 'error') {
          if (!done.isCompleted) done.complete(helperError(event));
        }
      } on Object catch (error) {
        if (!done.isCompleted) {
          done.complete(
            IosInstallerException(
              'BAD_PROTOCOL',
              'The signing helper conversation failed: $error',
              kind: IosSignerErrorKind.critical,
            ),
          );
        }
      }
    });
    unawaited(
      process.exitCode.then((code) {
        if (done.isCompleted) return;
        if (code == 0 && resultEvent != null) {
          done.complete(null);
          return;
        }
        final tail = process.stderrTail.trim();
        done.complete(
          IosInstallerException(
            'SIGNER_CRASHED',
            tail.isEmpty
                ? 'The signing helper stopped unexpectedly'
                : 'The signing helper stopped: $tail',
            kind: IosSignerErrorKind.critical,
          ),
        );
      }),
    );
    IosInstallerException? failure;
    try {
      failure = await done.future;
    } finally {
      _idleTimer?.cancel();
      _idleTimer = null;
      await subscription.cancel();
      try {
        await process.kill();
      } on Object {
        // The helper is already gone.
      }
      await process.dispose();
      _process = null;
      _seal = null;
      _operationDone = null;
      final current = _operation;
      final installRun =
          kind == IosOperationKind.signAndInstall ||
          kind == IosOperationKind.refreshProfiles;
      if (quiet ||
          kind == IosOperationKind.checkEnvironment ||
          kind == IosOperationKind.refreshAppIds) {
        _operation = null;
      } else if (current != null) {
        final phase = _cancelling
            ? IosOperationPhase.cancelled
            : failure == null
            ? IosOperationPhase.succeeded
            : IosOperationPhase.failed;
        _operation = current.copyWith(
          phase: phase,
          error: failure,
          clearError: failure == null,
          finishedAt: DateTime.now(),
          message: failure == null ? '' : failure.message,
        );
        if (installKind && failure != null) {
          _installRun = _installRun.failedWith(failure);
        }
        if (failure != null) {
          _retry = IosRetryPolicy.retryable(failure)
              ? _retry.recordFailure(failure)
              : IosRetryState.reset;
          await _persistRetry();
          _emit(IosInstallerEventType.error, {
            'code': failure.code,
            'message': failure.message,
          });
        } else {
          _retry = IosRetryState.reset;
          await _persistRetry();
          if (installRun) {
            _emit(IosInstallerEventType.completed, {
              'message': 'The signing operation finished',
            });
          }
        }
      }
      notifyListeners();
      _scheduleAutomation();
    }
    if (failure != null) throw failure;
    return resultEvent;
  }

  void _armIdleTimer(Duration timeout) {
    _idleTimer?.cancel();
    _idleTimer = Timer(timeout, () async {
      final done = _operationDone;
      await _process?.kill();
      if (done != null && !done.isCompleted) {
        done.complete(
          const IosInstallerException(
            'TIMEOUT',
            'The signing helper stopped responding',
          ),
        );
      }
    });
  }

  void _handleEvent(Map<String, Object?> event, {required bool quiet}) {
    final current = _operation;
    switch (event['ev']) {
      case 'step':
        final step = '${event['step'] ?? ''}';
        if (current != null) {
          _operation = current.copyWith(stage: step, message: '');
        }
        if (!quiet) {
          _emit(IosInstallerEventType.stage, {
            'stage': step,
            'sessionUntil': event['sessionUntil'],
            'team': event['team'],
          });
          notifyListeners();
        }
      case 'progress':
        final percent = event['percent'];
        if (current != null && percent is int) {
          _operation = current.copyWith(
            stage: '${event['step'] ?? current.stage}',
            percent: percent.clamp(0, 100),
          );
          if (!quiet) notifyListeners();
        }
      case 'need2fa':
        if (current != null) {
          _operation = current.copyWith(
            phase: IosOperationPhase.waitingForTwoFactor,
            needsSms: event['sms'] == true,
            message: event['error'] is String
                ? event['error'] as String
                : 'Enter the two-factor code',
          );
          _emit(IosInstallerEventType.twoFactorRequired, {
            'sms': event['sms'] == true,
            'unknown': event['unknown'] == true,
            'error': event['error'],
            'numbers': event['numbers'],
            'message': 'Enter the two-factor code',
          });
          notifyListeners();
        }
      case 'needcert':
        final certs = _parseList(event['certs'], SigningCertificate.tryParse);
        _certificates = certs;
        if (current != null) {
          _operation = current.copyWith(
            phase: IosOperationPhase.waitingForCertificateChoice,
            certificates: certs,
            message: 'There is no free certificate slot',
          );
          _emit(IosInstallerEventType.certificateChoiceRequired, {
            'message': 'There is no free certificate slot',
            'certs': certs.length,
          });
          notifyListeners();
        }
      case 'note':
        _emit(IosInstallerEventType.note, {
          'message': '${event['message'] ?? ''}',
          'detail': event['detail'],
        });
      case 'item':
        _emit(IosInstallerEventType.appItem, Map.of(event));
      case 'done':
        final currentAfter = _operation;
        final installRun =
            currentAfter?.kind == IosOperationKind.signAndInstall ||
            currentAfter?.kind == IosOperationKind.refreshProfiles;
        if (currentAfter != null) {
          _operation = currentAfter.copyWith(
            percent: installRun ? 100 : currentAfter.percent,
            message: '',
            finishedAt: DateTime.now(),
          );
        }
        notifyListeners();
      case 'apps':
        _apps = _parseList(event['apps'], InstalledKometApp.tryParse);
        notifyListeners();
      case 'appids':
        _appIds = _parseList(event['ids'], IosAppId.tryParse);
        notifyListeners();
      case 'certs':
        _certificates = _parseList(event['certs'], SigningCertificate.tryParse);
        notifyListeners();
      case 'devices':
        _devices = _parseList(event['devices'], IosDevice.tryParse);
        notifyListeners();
    }
  }

  Future<void> _applyState(Map<String, Object?> event, {String? udid}) async {
    final state = SigningState.fromJson(event['state']);
    if (state.isEmpty) return;
    _states = _states.withState(udid ?? _activeUdid, state);
    try {
      await _vault.saveStore(_states);
    } on IosInstallerException {
      _startupError = 'The signing state could not be stored';
    }
    _emit(IosInstallerEventType.stateUpdated, {
      'email': state.email,
      'signedIn': state.hasDeveloperSession,
      'expires': state.sessionExpiresAt?.millisecondsSinceEpoch,
    });
    notifyListeners();
  }

  Future<void> _persistRetry() async {
    await _prefs?.setString(_prefRetry, jsonEncode(_retry.toJson()));
  }

  void _scheduleAutomation() {
    _scheduler.schedule(
      _automation,
      lastRun: null,
      retryAt: _retry.nextAttemptAt,
      nextAt: _plan.next ?? DateTime.now(),
    );
    unawaited(_persistPlan());
  }

  Future<void> _persistPlan() async {
    await _prefs?.setString(_prefPlan, jsonEncode(_plan.toJson()));
  }

  Future<void> _onAutomationDue() async {
    if (!_automation.enabled || !isSupportedPlatform) return;
    final now = DateTime.now();
    final releaseDue = _plan.releaseDue(now);
    final profileDue = _plan.profileDue(now);
    try {
      await refreshEnvironment();
      if (releaseDue) {
        _plan = _plan.withRelease(
          now.add(Duration(hours: _automation.intervalHours)),
        );
        await _checkRelease(now);
      }
      if (profileDue) {
        _plan = _plan.withProfile(
          now.add(Duration(hours: _automation.intervalHours)),
        );
        await _checkProfileExpiry(now);
      }
      await _persistPlan();
    } on IosInstallerException catch (error) {
      _emit(IosInstallerEventType.error, {
        'code': error.code,
        'message': error.message,
      });
    } on Object catch (error) {
      _emit(IosInstallerEventType.error, {
        'code': 'FAILED',
        'message': '$error',
      });
    }
    _scheduleAutomation();
  }

  Future<void> _checkRelease(DateTime now) async {
    final release = await _releases.latest();
    _availableRelease = release;
    final tag = release?.version;
    final updateAvailable =
        release != null &&
        tag != null &&
        tag.isNotEmpty &&
        _lastInstalledReleaseTag != null &&
        tag != _lastInstalledReleaseTag;
    if (!updateAvailable) return;
    final device = _devices.where((device) => device.reachable).firstOrNull;
    if (device == null) {
      throw const IosInstallerException(
        'DEVICE_NOT_FOUND',
        'No iPhone or iPad is connected',
      );
    }
    await signAndInstall(device: device);
  }

  Future<void> _checkProfileExpiry(DateTime now) async {
    final komet = _apps.where((app) => app.isKomet).firstOrNull;
    if (komet == null || !_expiringSoon(komet.expiresAt)) return;
    final device = _devices.where((item) => item.reachable).firstOrNull;
    if (device == null) {
      throw const IosInstallerException(
        'DEVICE_NOT_FOUND',
        'No iPhone or iPad is connected',
      );
    }
    await signAndInstall(device: device, profileOnlyBundle: komet.bundleId);
  }

  bool _expiringSoon(DateTime? expiry) {
    if (expiry == null) return false;
    return expiry.difference(DateTime.now()) <
        Duration(hours: _automation.minProfileLeadHours);
  }

  Future<void> _startLink() async {
    final link = IosSignerLink(
      desktopName: Platform.localHostname,
      onPeer: _onPeer,
      onPeersChanged: () {
        _emit(IosInstallerEventType.linkChanged, {
          'peers': _link?.peers.length ?? 0,
        });
        notifyListeners();
      },
    );
    try {
      await link.start();
      _link = link;
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      _addresses = [
        for (final interface in interfaces)
          for (final address in interface.addresses)
            if (!address.isLoopback) address.address,
      ];
      _emit(IosInstallerEventType.linkChanged, {'peers': 0});
    } on SocketException catch (error) {
      _startupError = 'The iOS device link could not start: ${error.message}';
    }
  }

  Future<void> _onPeer(IosSignerLinkPeer peer) async {
    peer.onClosed = () async {
      if (_relayPeer == peer) {
        await _process?.kill();
        _relayPeer = null;
      }
    };
    peer.messages.listen((message) {
      unawaited(_onPeerMessage(peer, message));
    });
  }

  Future<void> _onPeerMessage(
    IosSignerLinkPeer peer,
    Map<String, Object?> message,
  ) async {
    final type = '${message['type'] ?? ''}';
    switch (type) {
      case 'sign.start':
        await _startRelay(peer, message);
      case 'sign.box':
        if (_relayPeer != peer) {
          await peer.send({
            'v': 1,
            'type': 'sign.ev',
            'id': message['id'] ?? '',
            'event': {
              'ev': 'error',
              'kind': 'protocol',
              'message': 'No signing session is open',
            },
          });
          return;
        }
        final payload = Map<String, Object?>.of(message)
          ..remove('v')
          ..remove('type')
          ..remove('id');
        if (payload.isNotEmpty) await _process?.send(payload);
      case 'sign.stop':
        await _stopRelay(peer);
      case 'sign.want':
        await _sendStateToPhone(peer, message);
      case 'sign.keep':
        final box = message['box'];
        if (box is String && box.isNotEmpty) {
          try {
            final payload = await peer.openSealed(box);
            final state = payload['state'];
            if (state is Map) {
              await _applyState({'state': state}, udid: _relayUdid);
            }
          } on IosInstallerException {
            await peer.close();
            return;
          }
        }
      case 'sign.set':
        final enabled = message['enabled'];
        final interval = message['intervalHours'];
        final lead = message['minProfileLeadHours'];
        await updateAutomation(
          IosAutomationSettings(
            enabled: enabled == true,
            intervalHours: interval is int && interval > 0
                ? interval
                : _automation.intervalHours,
            minProfileLeadHours: lead is int && lead >= 0
                ? lead
                : _automation.minProfileLeadHours,
          ),
        );
        await peer.sendSealed({
          'type': 'sign.keep',
          'id': message['id'] ?? '',
          'ok': true,
          'settings': _automation.toJson(),
        });
      case 'sign.info':
        await peer.send({
          'v': 1,
          'type': 'sign.info',
          'id': message['id'] ?? '',
          'signedIn': _signingState.hasDeveloperSession,
          'hasState': !_signingState.isEmpty,
          'nextRun': _scheduler.nextRun?.millisecondsSinceEpoch,
          'automation': _automation.toJson(),
          'apps': _kometAppsJson(),
        });
      default:
        await peer.send({
          'v': 1,
          'type': 'sign.ev',
          'id': message['id'] ?? '',
          'event': {
            'ev': 'error',
            'kind': 'protocol',
            'message': 'Unknown message: $type',
          },
        });
    }
  }

  List<Map<String, Object?>> _kometAppsJson() => [
    for (final app in _apps)
      if (app.isKomet)
        {
          'bundleId': app.bundleId,
          'name': app.name,
          'version': app.version,
          'expires': app.expiresAt?.millisecondsSinceEpoch,
        },
  ];

  Future<void> _sendStateToPhone(
    IosSignerLinkPeer peer,
    Map<String, Object?> message,
  ) async {
    Map<String, Object?> request = const {};
    final box = message['box'];
    if (box is String && box.isNotEmpty) {
      try {
        request = await peer.openSealed(box);
      } on IosInstallerException {
        await peer.close();
        return;
      }
    }
    final what = '${request['what'] ?? 'state'}';
    if (what == 'apps') {
      await peer.sendSealed({
        'type': 'sign.keep',
        'id': message['id'] ?? '',
        'apps': _kometAppsJson(),
      });
      return;
    }
    if (what == 'settings') {
      await peer.sendSealed({
        'type': 'sign.keep',
        'id': message['id'] ?? '',
        'ok': true,
        'hasState': !_signingState.isEmpty,
        'signedIn': _signingState.hasDeveloperSession,
        'nextRun': _scheduler.nextRun?.millisecondsSinceEpoch,
        'settings': _automation.toJson(),
      });
      return;
    }
    if (_signingState.isEmpty) {
      await peer.sendSealed({
        'type': 'sign.keep',
        'id': message['id'] ?? '',
        'hasState': false,
      });
      return;
    }
    final deviceState = _states.forDevice(_relayUdid);
    await peer.sendSealed({
      'type': 'sign.keep',
      'id': message['id'] ?? '',
      'hasState': !deviceState.isEmpty,
      'state': deviceState.toJson(),
    });
  }

  Future<void> _startRelay(
    IosSignerLinkPeer peer,
    Map<String, Object?> message,
  ) async {
    if (_process != null) {
      await peer.send({
        'v': 1,
        'type': 'sign.ev',
        'id': message['id'] ?? '',
        'event': {
          'ev': 'error',
          'kind': 'other',
          'message': 'The desktop is busy signing',
        },
      });
      return;
    }
    final executable = _executable;
    if (executable == null) {
      await peer.send({
        'v': 1,
        'type': 'sign.ev',
        'id': message['id'] ?? '',
        'event': {
          'ev': 'error',
          'kind': 'other',
          'message': 'The signing helper is missing',
        },
      });
      return;
    }
    var udid = '${message['udid'] ?? ''}';
    if (udid.isEmpty) {
      final byAddress = _devices
          .where((device) => device.ip == peer.remoteHost)
          .firstOrNull;
      final reachable = _devices.where((device) => device.reachable).toList();
      udid =
          byAddress?.udid ??
          (reachable.length == 1 ? reachable.first.udid : '');
    }
    if (udid.isEmpty) {
      _relayPeer = null;
      await peer.send({
        'v': 1,
        'type': 'sign.ev',
        'id': message['id'] ?? '',
        'event': {
          'ev': 'error',
          'kind': 'device',
          'message': 'The computer has not detected this device',
        },
      });
      return;
    }
    final request = <String, Object?>{
      'op': 'install',
      'udid': udid,
      'sealed': true,
    };
    const aliases = {
      'ipa': ['ipa'],
      'komet_ipa': ['komet_ipa', 'kometIpa'],
      'save_ipa': ['save_ipa', 'saveIpa'],
      'profile_only': ['profile_only', 'profileOnly'],
      'new_cert': ['new_cert', 'newCert'],
      'no_ipa': ['no_ipa', 'noIpa'],
    };
    aliases.forEach((target, sources) {
      for (final source in sources) {
        if (message.containsKey(source)) {
          request[target] = message[source];
          break;
        }
      }
    });
    if (!request.containsKey('ipa') &&
        !request.containsKey('profile_only') &&
        request['no_ipa'] != true) {
      final package = await PackageInfo.fromPlatform();
      final cached = await _cache.lookup(package.version);
      if (cached != null) {
        request['komet_ipa'] = cached.path;
      } else {
        final ipa = await _resolveIpa();
        if (ipa != null) request['komet_ipa'] = ipa.path;
      }
    }
    _relayPeer = peer;
    _relayUdid = udid;
    final SignerProcess process;
    try {
      process = await SignerProcess.start(executable, request);
    } on Object catch (error) {
      _relayPeer = null;
      await peer.send({
        'v': 1,
        'type': 'sign.ev',
        'id': message['id'] ?? '',
        'event': {
          'ev': 'error',
          'kind': 'other',
          'message': 'The signing helper could not start: $error',
        },
      });
      return;
    }
    _process = process;
    final subscription = process.events.listen((event) async {
      final current = _relayPeer;
      if (current == null) return;
      switch (event['ev']) {
        case 'key':
          await current.send({
            'v': 1,
            'type': 'sign.key',
            'id': message['id'] ?? '',
            'pub': event['pub'],
          });
        case 'state':
          await current.send({
            'v': 1,
            'type': 'sign.state',
            'id': message['id'] ?? '',
            'box': event['box'],
          });
        default:
          await current.send({
            'v': 1,
            'type': 'sign.ev',
            'id': message['id'] ?? '',
            'event': event,
          });
      }
    });
    var cleaned = false;
    cleanRelay() async {
      if (cleaned) return;
      cleaned = true;
      await subscription.cancel();
      await process.dispose();
      if (_relayPeer == peer) _relayPeer = null;
      if (_relayUdid == udid) _relayUdid = null;
      if (_process == process) _process = null;
    }

    unawaited(
      process.exitCode.then((_) async {
        final current = _relayPeer;
        if (current != null) {
          await current.send({
            'v': 1,
            'type': 'sign.ev',
            'id': message['id'] ?? '',
            'event': {
              'ev': 'error',
              'kind': 'other',
              'message': 'The signing helper stopped',
            },
          });
        }
        await cleanRelay();
      }),
    );
    peer.relayCleanup = cleanRelay;
  }

  Future<void> _stopRelay(IosSignerLinkPeer peer) async {
    if (_relayPeer != peer) return;
    await _process?.kill();
    final cleanup = peer.relayCleanup;
    peer.relayCleanup = null;
    if (cleanup != null) await cleanup();
    await peer.send({
      'v': 1,
      'type': 'sign.ev',
      'id': '',
      'event': {'ev': 'error', 'kind': 'other', 'message': 'Stopped'},
    });
  }

  Future<void> _probeBle() async {
    _bleAvailable = await _bleAdvertiser.probe();
    notifyListeners();
  }

  Future<void> startBleInvite() async {
    _bleAvailable ??= await _bleAdvertiser.probe();
    if (_bleAvailable != true) {
      throw const IosInstallerException(
        'BLE_UNAVAILABLE',
        'Bluetooth advertising is unavailable',
        kind: IosSignerErrorKind.userAction,
      );
    }
    final started = await _bleAdvertiser.start(Platform.localHostname);
    if (!started) {
      throw const IosInstallerException(
        'BLE_UNAVAILABLE',
        'Bluetooth advertising is unavailable',
        kind: IosSignerErrorKind.userAction,
      );
    }
    notifyListeners();
  }

  Future<void> stopBleInvite() async {
    await _bleAdvertiser.stop();
    notifyListeners();
  }

  void regeneratePairingCode() {
    _link?.regeneratePairingCode();
    notifyListeners();
  }

  void _emit(IosInstallerEventType type, Map<String, Object?> data) {
    if (_disposed || _events.isClosed) return;
    _events.add(IosInstallerEvent(type, data));
  }

  List<T> _parseList<T>(Object? raw, T? Function(Object?) parse) {
    if (raw is! List) return const [];
    final parsed = <T>[];
    for (final entry in raw) {
      final value = parse(entry);
      if (value != null) parsed.add(value);
    }
    return parsed;
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _idleTimer?.cancel();
    _scheduler.dispose();
    _lifecycle?.dispose();
    unawaited(_bleAdvertiser.stop());
    unawaited(_process?.kill());
    final link = _link;
    if (link != null) unawaited(link.stop());
    unawaited(_events.close());
    super.dispose();
  }
}
