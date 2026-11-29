import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/config/build_profile.dart';
import '../../../core/ios_installer/install_operation.dart';
import '../../../core/ios_installer/ios_native_signer.dart';
import '../../../core/ios_installer/models.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/connection_status.dart';
import '../../widgets/custom_notification.dart';
import '../../widgets/section_header.dart';
import '../../widgets/settings_card.dart';
import 'ios_installer_error_text.dart';
import 'ios_installer_stage_labels.dart';

class IosSignerScreen extends StatefulWidget {
  const IosSignerScreen({super.key});

  @override
  State<IosSignerScreen> createState() => _IosSignerScreenState();
}

class _IosSignerScreenState extends State<IosSignerScreen> {
  final IosNativeSigner _signer = IosNativeSigner();
  final TextEditingController _host = TextEditingController();
  final TextEditingController _port = TextEditingController();
  final TextEditingController _pairingCode = TextEditingController();
  final TextEditingController _twoFactor = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  StreamSubscription<Map<String, Object?>>? _events;
  Map<String, Object?> _status = const {};
  Map<String, Object?> _connection = const {};
  Map<String, Object?>? _helperEvent;
  InstallRunState _installRun = InstallRunState.idle;
  List<Map<String, Object?>> _apps = const [];
  List<Map<String, Object?>> _bleDesktops = const [];
  Map<String, Object?> _automation = const {};
  bool _invite = false;
  bool _busy = false;
  Timer? _bleScanTimer;

  @override
  void initState() {
    super.initState();
    _events = _signer.events.listen(_onEvent);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _bleScanTimer?.cancel();
    unawaited(_signer.stopBleScan());
    _events?.cancel();
    _host.dispose();
    _port.dispose();
    _pairingCode.dispose();
    _twoFactor.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final status = await _signer.status();
      if (!mounted) return;
      setState(() {
        _status = status;
        _apps = _mapList(status['apps']);
        _automation = _map(status['automation']);
      });
    } on Object {
      return;
    }
  }

  void _onEvent(Map<String, Object?> event) {
    if (!mounted) return;
    final type = '${event['type'] ?? ''}';
    switch (type) {
      case 'status':
        setState(() {
          _status = {..._status, ...event};
          _apps = _mapList(event['apps'] ?? _status['apps']);
          _automation = _map(
            event['automation'] ?? event['settings'] ?? _automation,
          );
        });
      case 'apps':
        setState(() => _apps = _mapList(event['apps']));
      case 'ble':
        setState(() {
          final id = '${event['id'] ?? ''}';
          if (id.isEmpty || _bleDesktops.any((item) => item['id'] == id)) {
            return;
          }
          _bleDesktops = [..._bleDesktops, event];
        });
      case 'connection':
        if (event['state'] == 'discovered') {
          final host = event['host'];
          final port = event['port'];
          if (host is String && host.isNotEmpty) _host.text = host;
          if (port is int && port > 0) _port.text = '$port';
        }
        setState(() {
          _connection = {..._connection, ...event};
          if (event['state'] is String) {
            _status = {
              ..._status,
              'connection': event['state'],
              'connected':
                  event['state'] == 'connected' || event['state'] == 'signing',
              'desktop': event['desktop'] ?? _status['desktop'],
              'helperVersion':
                  event['helperVersion'] ?? _status['helperVersion'],
            };
          }
        });
        if (event['state'] == 'connected') {
          showCustomNotification(
            context,
            AppLocalizations.of(context)!.iosSignerConnected,
          );
        }
      case 'helper':
        final helper = event['event'];
        if (helper is Map) {
          final map = helper.map((key, value) => MapEntry('$key', value));
          setState(() {
            _helperEvent = map;
            _installRun = _installRun.reduce(map);
            if (map['ev'] == 'done') _password.clear();
          });
          if (map['ev'] == 'done') {
            showCustomNotification(
              context,
              AppLocalizations.of(context)!.iosInstallerCompleted,
            );
          }
        }
      case 'invite':
        setState(() => _invite = event['active'] == true);
      case 'error':
        final message = event['message'];
        if (message is String && message.isNotEmpty) {
          showCustomNotification(context, message);
        }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on Object catch (error) {
      if (mounted) {
        showCustomNotification(context, _message(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(Object error) {
    final l10n = AppLocalizations.of(context)!;
    final code = switch (error) {
      IosInstallerException() => error.code,
      PlatformException() => error.code,
      _ => '',
    };
    final fallback = switch (error) {
      IosInstallerException() => error.message,
      PlatformException() => error.message ?? error.code,
      _ => '$error',
    };
    return iosSignerErrorMessage(l10n, code, fallback);
  }

  Future<void> _syncState() async {
    await _run(() => _signer.want('state'));
    if (!mounted) return;
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.iosSignerStateSynced,
    );
  }

  Future<void> _startBleScan() async {
    setState(() {
      _bleDesktops = const [];
    });
    _bleScanTimer?.cancel();
    _bleScanTimer = Timer(const Duration(seconds: 15), () {
      unawaited(_signer.stopBleScan());
    });
    await _run(_signer.startBleScan);
  }

  Future<void> _startSign({
    bool newCertificate = false,
    String? profileOnly,
  }) async {
    setState(() => _installRun = InstallRunState.idle);
    final email = _email.text.trim();
    final password = _password.text;
    try {
      await _run(
        () => _signer.startSign(
          udid: '',
          newCertificate: newCertificate,
          profileOnly: profileOnly,
          email: email.isEmpty ? null : email,
          password: password.isEmpty ? null : password,
        ),
      );
    } finally {
      _password.clear();
    }
  }

  Future<void> _signOutOptions() async {
    final l10n = AppLocalizations.of(context)!;
    final choice = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.iosInstallerSignOut),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(l10n.iosSignerSignOutKeep),
              onTap: () => Navigator.pop(dialogContext, 0),
            ),
            ListTile(
              title: Text(l10n.iosSignerSignOutForget),
              onTap: () => Navigator.pop(dialogContext, 1),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    await _run(() => _signer.signOut(everything: choice == 1));
  }

  Future<void> _toggleAutomation(bool value) async {
    final l10n = AppLocalizations.of(context)!;
    if (value && _automation['enabled'] != true) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.iosAutomationConsentTitle),
          content: Text(l10n.iosAutomationConsentBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.iosInstallerCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.iosAutomationConsentEnable),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    final interval = _automation['intervalHours'] is int
        ? _automation['intervalHours'] as int
        : 6;
    await _run(
      () => _signer.updateAutomation(enabled: value, intervalHours: interval),
    );
    await _refresh();
  }

  Future<void> _connect() async {
    final port = int.tryParse(_port.text.trim());
    if (port == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.iosSignerBadPort,
      );
      return;
    }
    await _run(
      () => _signer.connect(
        host: _host.text.trim(),
        port: port,
        pairingCode: _pairingCode.text.trim(),
      ),
    );
  }

  List<Map<String, Object?>> _mapList(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final entry in raw)
        if (entry is Map) _map(entry),
    ];
  }

  Map<String, Object?> _map(Object? raw) {
    if (raw is Map) return raw.map((key, value) => MapEntry('$key', value));
    return const {};
  }

  bool get _connected =>
      _connection['state'] == 'connected' ||
      _connection['state'] == 'signing' ||
      _status['connected'] == true;

  bool get _running =>
      _connection['state'] == 'signing' || _status['running'] == true;

  Widget? _helperSubtitle(Map<String, Object?> helper) {
    final message = helper['message'];
    if (message is String) return Text(message);
    final step = helper['step'];
    if (step is String) return Text(step);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (BuildProfile.isAppStoreBuild) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final signedIn = _status['signedIn'] == true;
    final until = _status['until'];
    final expiry = until is int && until > 0
        ? DateTime.fromMillisecondsSinceEpoch(until)
        : null;
    final desktop = '${_status['desktop'] ?? ''}';
    final helper = _helperEvent;
    return Scaffold(
      appBar: ConnectionTitleBar(
        titleText: l10n.iosInstallerTitle,
        backgroundColor: Theme.of(context).colorScheme.surface,
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
          children: [
            SettingsCard(
              children: [
                ListTile(
                  leading: Icon(
                    signedIn ? Symbols.verified : Symbols.error,
                    color: signedIn
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.error,
                  ),
                  title: Text(
                    signedIn
                        ? l10n.iosInstallerSignedInAs(
                            '${_status['email'] ?? ''}',
                          )
                        : l10n.iosInstallerNoSession,
                  ),
                  subtitle: expiry == null
                      ? null
                      : Text(
                          '${l10n.iosInstallerSession} '
                          '${DateFormat.yMMMd(l10n.localeName).add_Hm().format(expiry)}',
                        ),
                ),
                ListTile(
                  leading: const Icon(Symbols.computer),
                  title: Text(
                    _connected && desktop.isNotEmpty
                        ? l10n.iosSignerConnectedTo(desktop)
                        : l10n.iosSignerNotConnected,
                  ),
                  subtitle: Text('${_status['connection'] ?? 'idle'}'),
                  trailing: _connected
                      ? TextButton(
                          onPressed: _busy
                              ? null
                              : () => _run(_signer.disconnect),
                          child: Text(l10n.iosSignerDisconnect),
                        )
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 20),
            SectionHeader(l10n.iosSignerComputer),
            SettingsCard(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      TextField(
                        controller: _host,
                        decoration: InputDecoration(
                          labelText: l10n.iosSignerHost,
                          prefixIcon: const Icon(Symbols.lan),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _port,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: l10n.iosSignerPort,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _pairingCode,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: l10n.iosSignerPairingCode,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _busy || _connected ? null : _connect,
                              icon: const Icon(Symbols.link),
                              label: Text(l10n.iosSignerConnect),
                            ),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => _run(_signer.discover),
                            icon: const Icon(Symbols.search),
                            label: Text(l10n.iosSignerDiscover),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _startBleScan,
                        icon: const Icon(Symbols.bluetooth_searching),
                        label: Text(l10n.iosSignerBleScan),
                      ),
                      for (final desktop in _bleDesktops)
                        ListTile(
                          dense: true,
                          leading: const Icon(Symbols.computer),
                          title: Text('${desktop['name'] ?? ''}'),
                          subtitle: Text(l10n.iosSignerBleFound),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (!signedIn || _installRun.needsSignIn) ...[
              const SizedBox(height: 20),
              SectionHeader(l10n.iosInstallerAppleId),
              SettingsCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        TextField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: l10n.iosInstallerEmail,
                            prefixIcon: const Icon(Symbols.alternate_email),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _password,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            labelText: l10n.iosInstallerPassword,
                            helperText: l10n.iosInstallerPasswordHint,
                            prefixIcon: const Icon(Symbols.lock),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
            if (_apps.isNotEmpty) ...[
              const SizedBox(height: 20),
              SectionHeader(l10n.iosInstallerState),
              SettingsCard(
                children: [
                  for (final app in _apps)
                    ListTile(
                      leading: const Icon(Symbols.verified),
                      title: Text('${app['name'] ?? app['bundleId'] ?? ''}'),
                      subtitle: Text('${app['version'] ?? ''}'),
                      trailing: app['expires'] is int
                          ? Text(
                              l10n.iosInstallerExpires(
                                DateFormat.yMMMd(l10n.localeName).format(
                                  DateTime.fromMillisecondsSinceEpoch(
                                    app['expires']! as int,
                                  ),
                                ),
                              ),
                            )
                          : null,
                    ),
                ],
              ),
            ],
            if (_connected) ...[
              const SizedBox(height: 20),
              SectionHeader(l10n.iosInstallerAutomation),
              SettingsCard(
                children: [
                  SwitchListTile(
                    value: _automation['enabled'] == true,
                    onChanged: _busy ? null : _toggleAutomation,
                    title: Text(l10n.iosInstallerAutomationEnabled),
                    subtitle: Text(l10n.iosInstallerAutomationHint),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            SectionHeader(l10n.iosInstallerOperation),
            SettingsCard(
              children: [
                SwitchListTile(
                  value: _invite,
                  onChanged: _busy
                      ? null
                      : (value) => _run(
                          value ? _signer.startInvite : _signer.stopInvite,
                        ),
                  title: Text(l10n.iosSignerInvite),
                  subtitle: Text(l10n.iosSignerInviteHint),
                  secondary: const Icon(Symbols.bluetooth),
                ),
                ListTile(
                  leading: const Icon(Symbols.sync),
                  title: Text(l10n.iosSignerSync),
                  onTap: _connected && !_busy ? _syncState : null,
                ),
                ListTile(
                  leading: const Icon(Symbols.system_update),
                  title: Text(l10n.iosSignerUpdate),
                  subtitle: const Text('ru.komet.app'),
                  trailing: _running
                      ? TextButton(
                          onPressed: _busy
                              ? null
                              : () => _run(_signer.stopSign),
                          child: Text(l10n.iosInstallerCancel),
                        )
                      : null,
                  onTap: _connected && !_busy && !_running
                      ? () => _startSign()
                      : null,
                ),
                ListTile(
                  leading: const Icon(Symbols.autorenew),
                  title: Text(l10n.iosSignerRefreshProfile),
                  onTap: _connected && !_busy && !_running
                      ? () => _startSign(profileOnly: 'ru.komet.app')
                      : null,
                ),
                ListTile(
                  leading: const Icon(Symbols.new_releases),
                  title: Text(l10n.iosSignerNewCertificate),
                  onTap: _connected && !_busy && !_running
                      ? () => _startSign(newCertificate: true)
                      : null,
                ),
                if (signedIn)
                  ListTile(
                    leading: const Icon(Symbols.logout),
                    title: Text(l10n.iosInstallerSignOut),
                    onTap: _busy ? null : _signOutOptions,
                  ),
              ],
            ),
            if (_installRun.phase != InstallRunPhase.idle) ...[
              const SizedBox(height: 20),
              SectionHeader(l10n.iosInstallerOperation),
              SettingsCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _installRun.stage.isEmpty
                                    ? l10n.iosInstallerRunning
                                    : iosStageLabel(l10n, _installRun.stage),
                              ),
                            ),
                            Text(
                              '${_installRun.percent}%',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                          value: _installRun.percent / 100,
                        ),
                        if (_installRun.steps.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              _installRun.steps
                                  .map((step) => iosStageLabel(l10n, step))
                                  .join(' · '),
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurface.withValues(alpha: 0.65),
                              ),
                            ),
                          ),
                        if (_installRun.phase == InstallRunPhase.done &&
                            _installRun.expiresAt != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              l10n.iosInstallerInstalledUntil(
                                DateFormat.yMMMd(l10n.localeName).format(
                                  _installRun.expiresAt!,
                                ),
                              ),
                            ),
                          ),
                        if (_installRun.error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              _message(_installRun.error!),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
            if (helper != null) ...[
              const SizedBox(height: 20),
              SectionHeader(l10n.iosInstallerDiagnostics),
              SettingsCard(
                children: [
                  ListTile(
                    title: Text('${helper['ev'] ?? ''}'),
                    subtitle: _helperSubtitle(helper),
                  ),
                  if (helper['ev'] == 'need2fa')
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _twoFactor,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: l10n.iosSignerCode,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          FilledButton(
                            onPressed: () {
                              final code = _twoFactor.text.trim();
                              unawaited(
                                _run(
                                  () => _signer.submitAnswer({'code': code}),
                                ),
                              );
                            },
                            child: Text(l10n.iosInstallerSubmitCode),
                          ),
                        ],
                      ),
                    ),
                  if (helper['ev'] == 'need2fa')
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: () =>
                                _run(() => _signer.submitAnswer({'sms': 0})),
                            child: Text(l10n.iosInstallerSendSms),
                          ),
                          TextButton(
                            onPressed: () => _run(
                              () => _signer.submitAnswer({'resend': true}),
                            ),
                            child: Text(l10n.iosInstallerResend),
                          ),
                          TextButton(
                            onPressed: () => _run(
                              () => _signer.submitAnswer({'abort': true}),
                            ),
                            child: Text(l10n.iosInstallerCancel),
                          ),
                        ],
                      ),
                    ),
                  if (helper['ev'] == 'needcert')
                    Column(
                      children: [
                        ListTile(
                          leading: const Icon(Symbols.error),
                          title: Text(l10n.iosInstallerNoCertSlot),
                          trailing: TextButton(
                            onPressed: () => _run(
                              () => _signer.submitAnswer({'abort': true}),
                            ),
                            child: Text(l10n.iosInstallerCancel),
                          ),
                        ),
                        if (helper['certs'] is List)
                          for (final cert
                              in (helper['certs'] as List).whereType<Map>())
                            ListTile(
                              dense: true,
                              title: Text('${cert['name'] ?? ''}'),
                              subtitle: Text('${cert['machine'] ?? ''}'),
                              trailing: TextButton(
                                onPressed: cert['serial'] is String
                                    ? () => _run(
                                        () => _signer.submitAnswer({
                                          'revoke': [cert['serial']],
                                        }),
                                      )
                                    : null,
                                child: Text(l10n.iosSignerRevoke),
                              ),
                            ),
                      ],
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
