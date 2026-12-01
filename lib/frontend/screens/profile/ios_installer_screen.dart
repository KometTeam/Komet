import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/config/build_profile.dart';
import '../../../core/config/ios_custom_ipa.dart';
import '../../../core/ios_installer/ios_bluetooth_invite.dart';
import '../../../core/ios_installer/ios_installer.dart';
import '../../../core/utils/desktop_platform.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/connection_status.dart';
import '../../widgets/custom_notification.dart';
import '../../widgets/hint_bubble.dart';
import '../../widgets/section_header.dart';
import '../../widgets/settings_card.dart';
import 'ios_installer_error_text.dart';
import 'ios_installer_stage_labels.dart';
import '../../widgets/small_spinner.dart';

class IosInstallerScreen extends StatefulWidget {
  const IosInstallerScreen({super.key});

  @override
  State<IosInstallerScreen> createState() => _IosInstallerScreenState();
}

class _IosInstallerScreenState extends State<IosInstallerScreen> {
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _twoFactor = TextEditingController();
  final GlobalKey _pairingKey = GlobalKey();
  final Set<String> _revokeSerials = {};
  List<Map<String, Object?>> _twoFactorNumbers = const [];
  final IosBluetoothInvite _bluetooth = IosBluetoothInvite();
  List<IosNearbyInvite> _nearby = const [];
  bool _scanning = false;
  bool _twoFactorDialogOpen = false;
  Timer? _devicesTimer;
  IosInstaller? _installer;
  StreamSubscription<IosInstallerEvent>? _events;
  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    unawaited(_boot());
  }

  Future<void> _boot() async {
    if (BuildProfile.isAppStoreBuild || !isDesktopPlatform) {
      setState(() => _loading = false);
      return;
    }
    final IosInstaller installer;
    try {
      installer = await IosInstaller.shared();
    } on Object catch (error) {
      if (mounted) {
        setState(() => _loading = false);
        showCustomNotification(context, '$error');
      }
      return;
    }
    if (!mounted) return;
    _installer = installer;
    _email.text = installer.signingState.email;
    _events = installer.events.listen(_onEvent);
    installer.addListener(_onChanged);
    _devicesTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || (_installer?.operation?.active ?? false)) return;
      unawaited(_installer?.refreshDevices());
    });
    setState(() => _loading = false);
    await installer.initialize();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _onEvent(IosInstallerEvent event) {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    switch (event.type) {
      case IosInstallerEventType.twoFactorRequired:
        final numbers = event.data['numbers'];
        if (_twoFactorDialogOpen) break;
        if (numbers is List) {
          setState(() {
            _twoFactorNumbers = [
              for (final entry in numbers)
                if (entry is Map)
                  entry.map((key, value) => MapEntry('$key', value)),
            ];
          });
        }
        showCustomNotification(context, l10n.iosInstallerTwoFactorRequested);
        unawaited(_showTwoFactorDialog(l10n));
      case IosInstallerEventType.certificateChoiceRequired:
        showCustomNotification(context, l10n.iosInstallerNoCertSlot);
      case IosInstallerEventType.completed:
        showCustomNotification(context, l10n.iosInstallerCompleted);
      case IosInstallerEventType.error:
        showCustomNotification(
          context,
          iosSignerErrorMessage(
            l10n,
            '${event.data['code'] ?? ''}',
            event.message,
          ),
        );
      case IosInstallerEventType.note:
        if (event.message.isNotEmpty) {
          showCustomNotification(context, event.message);
        }
      case IosInstallerEventType.progress:
      case IosInstallerEventType.stage:
      case IosInstallerEventType.appItem:
      case IosInstallerEventType.stateUpdated:
      case IosInstallerEventType.linkChanged:
      case IosInstallerEventType.automationChanged:
        break;
    }
  }

  @override
  void dispose() {
    _events?.cancel();
    _devicesTimer?.cancel();
    _installer?.removeListener(_onChanged);
    _email.dispose();
    _password.dispose();
    _twoFactor.dispose();
    super.dispose();
  }

  Future<void> _showTwoFactorDialog(AppLocalizations l10n) async {
    if (_twoFactorDialogOpen || !mounted) return;
    _twoFactorDialogOpen = true;
    final controller = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.iosInstallerTwoFactor),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.iosInstallerTwoFactorHint),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l10n.iosInstallerTwoFactor,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                unawaited(_installer?.sendToDevices());
              },
              child: Text(l10n.iosInstallerSendToDevices),
            ),
            for (final number in _twoFactorNumbers)
              if (number['id'] is num && number['number'] is String)
                TextButton(
                  onPressed: () => unawaited(
                    _installer?.requestSms((number['id'] as num).toInt()),
                  ),
                  child: Text('SMS ${number['number']}'),
                ),
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                unawaited(_installer?.abort());
              },
              child: Text(l10n.iosInstallerCancel),
            ),
            FilledButton(
              onPressed: () {
                final code = controller.text.trim();
                Navigator.pop(dialogContext);
                unawaited(_installer?.submitTwoFactorCode(code));
              },
              child: Text(l10n.iosInstallerSubmitCode),
            ),
          ],
        ),
      );
    } finally {
      _twoFactorDialogOpen = false;
      controller.dispose();
    }
  }

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    setState(() => _submitting = true);
    try {
      await action();
      if (success != null && mounted) {
        showCustomNotification(context, success);
      }
    } on Object catch (error) {
      if (mounted) {
        final failure = error is IosInstallerException
            ? error
            : IosInstallerException('FAILED', '$error');
        final l10n = AppLocalizations.of(context)!;
        showCustomNotification(
          context,
          iosSignerErrorMessage(l10n, failure.code, failure.message),
        );
        if (failure.code == 'AUTH_REQUIRED') {
          _password.clear();
        }
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _signIn(IosInstaller installer) async {
    final l10n = AppLocalizations.of(context)!;
    await _run(() async {
      await installer.signIn(email: _email.text, password: _password.text);
      _password.clear();
    }, success: l10n.iosInstallerSignedIn);
  }

  Future<void> _install(IosInstaller installer, IosDevice device) async {
    final l10n = AppLocalizations.of(context)!;
    await _run(
      () => installer.signAndInstall(device: device),
      success: l10n.iosInstallerCompleted,
    );
  }

  Future<void> _refreshProfiles(
    IosInstaller installer,
    IosDevice device,
    InstalledKometApp app,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    await _run(
      () => installer.signAndInstall(
        device: device,
        profileOnlyBundle: app.bundleId,
      ),
      success: l10n.iosInstallerProfileRefreshed,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (BuildProfile.isAppStoreBuild) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final installer = _installer;
    final busy = _submitting || (installer?.operation?.active ?? false);
    return Scaffold(
      appBar: ConnectionTitleBar(
        titleText: l10n.iosInstallerTitle,
        backgroundColor: Theme.of(context).colorScheme.surface,
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const Center(child: SmallSpinner())
            : installer == null || !isDesktopPlatform
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    l10n.iosInstallerDesktopOnly,
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : ListView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
                children: [
                  _StatusPanel(
                    installer: installer,
                    pairingKey: _pairingKey,
                    onCopyPairing: () {
                      final code = installer.link?.pairingCode ?? '';
                      if (code.isNotEmpty) {
                        unawaited(Clipboard.setData(ClipboardData(text: code)));
                      }
                      showHintBubble(
                        _pairingKey.currentContext ?? context,
                        l10n.iosInstallerPairingCopied,
                      );
                    },
                    onRefresh: () => _run(installer.refreshEnvironment),
                    onRegenerate: installer.regeneratePairingCode,
                  ),
                  const SizedBox(height: 12),
                  _CollapsibleCard(
                    title: _requirementsTitle(l10n),
                    child: _buildRequirements(l10n),
                  ),
                  const SizedBox(height: 20),
                  SectionHeader(l10n.iosInstallerAppleId),
                  SettingsPanel(child: _buildSignIn(installer, l10n)),
                  if (installer.operation != null) ...[
                    const SizedBox(height: 20),
                    SectionHeader(l10n.iosInstallerOperation),
                    SettingsPanel(child: _buildOperation(installer, l10n)),
                  ],
                  const SizedBox(height: 20),
                  SectionHeader(l10n.iosInstallerDevices),
                  SettingsPanel(child: _buildDevices(installer, l10n)),
                  if (installer.bleInviteAvailable == true) ...[
                    const SizedBox(height: 20),
                    SectionHeader(l10n.iosInstallerBluetooth),
                    SettingsPanel(
                      child: Column(
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Symbols.bluetooth),
                            title: Text(l10n.iosInstallerBluetoothInvite),
                            subtitle: Text(
                              l10n.iosInstallerBluetoothInviteHint,
                            ),
                            trailing: Switch(
                              value: installer.bleInviteRunning,
                              onChanged: busy
                                  ? null
                                  : (value) => _run(
                                      value
                                          ? installer.startBleInvite
                                          : installer.stopBleInvite,
                                    ),
                            ),
                          ),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Symbols.bluetooth_searching),
                            title: Text(l10n.iosInstallerBluetoothScan),
                            subtitle: Text(
                              _nearby.isEmpty
                                  ? l10n.iosInstallerBluetoothHint
                                  : _nearby.map((item) => item.name).join(', '),
                            ),
                            trailing: _scanning
                                ? const SmallSpinner()
                                : IconButton(
                                    onPressed: busy ? null : _scanNearby,
                                    icon: const Icon(Symbols.search),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (IosCustomIpa.current.value) ...[
                    const SizedBox(height: 20),
                    SectionHeader(l10n.iosInstallerDevelopment),
                    SettingsPanel(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Symbols.upload_file),
                        title: Text(l10n.iosInstallerCustomIpa),
                        subtitle: Text(l10n.iosInstallerCustomIpaHint),
                        onTap: busy ? null : () => _pickIpa(installer, l10n),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  SectionHeader(l10n.iosInstallerState),
                  SettingsPanel(child: _buildState(installer, l10n)),
                  const SizedBox(height: 20),
                  SectionHeader(l10n.iosInstallerAutomation),
                  SettingsPanel(child: _buildAutomation(installer, l10n)),
                  const SizedBox(height: 20),
                  _CollapsibleCard(
                    title: l10n.iosInstallerDiagnostics,
                    summary: installer.helperInfo == null
                        ? l10n.iosInstallerHelperMissing
                        : l10n.iosInstallerHelperReady,
                    child: _buildDiagnostics(installer, l10n),
                  ),
                ],
              ),
      ),
    );
  }

  String _requirementsTitle(AppLocalizations l10n) {
    if (Platform.isLinux) return l10n.iosInstallerRequirementsLinux;
    if (Platform.isWindows) return l10n.iosInstallerRequirementsWindows;
    if (Platform.isMacOS) return l10n.iosInstallerRequirementsMacos;
    return l10n.iosInstallerRequirements;
  }

  Widget _buildRequirements(AppLocalizations l10n) {
    final items = <String>[
      if (Platform.isLinux) l10n.iosInstallerRequirementUsbmuxd,
      if (Platform.isWindows) l10n.iosInstallerRequirementWindows,
      l10n.iosInstallerRequirementDevice,
      l10n.iosInstallerRequirementNetwork,
      l10n.iosInstallerRequirementAppleId,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('• $item'),
          ),
      ],
    );
  }

  Widget _buildSignIn(IosInstaller installer, AppLocalizations l10n) {
    final signedIn = installer.signingState.hasDeveloperSession;
    final busy = _submitting || (installer.operation?.active ?? false);
    if (signedIn) {
      final session = installer.signingState.sessionExpiresAt;
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Symbols.verified_user),
        title: Text(l10n.iosInstallerSignedInAs(installer.signingState.email)),
        subtitle: session == null
            ? null
            : Text(
                '${l10n.iosInstallerSession} '
                '${DateFormat.yMMMd(l10n.localeName).add_Hm().format(session)}',
              ),
        trailing: TextButton(
          onPressed: busy
              ? null
              : () => _run(
                  () => installer.signOut(),
                  success: l10n.iosInstallerSignedOut,
                ),
          child: Text(l10n.iosInstallerSignOut),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _email,
          enabled: !busy,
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
          enabled: !busy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: l10n.iosInstallerPassword,
            helperText: l10n.iosInstallerPasswordHint,
            prefixIcon: const Icon(Symbols.lock),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: busy ? null : () => _signIn(installer),
                icon: const Icon(Symbols.login),
                label: Text(l10n.iosInstallerSignInAction),
              ),
            ),
            if (signedIn) ...[
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => _run(
                        () => installer.signOut(),
                        success: l10n.iosInstallerSignedOut,
                      ),
                child: Text(l10n.iosInstallerSignOut),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildOperation(IosInstaller installer, AppLocalizations l10n) {
    final operation = installer.operation!;
    final active = operation.active;
    final run = installer.installRun;
    final installRun =
        operation.kind == IosOperationKind.signAndInstall ||
        operation.kind == IosOperationKind.refreshProfiles;
    final percent = installRun ? run.percent : operation.percent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                installRun && run.stage.isNotEmpty
                    ? iosStageLabel(l10n, run.stage)
                    : operation.stage.isNotEmpty
                    ? iosStageLabel(l10n, operation.stage)
                    : operation.message.isEmpty
                    ? _phaseLabel(operation.phase, l10n)
                    : operation.message,
              ),
            ),
            if (active) Text('$percent%', style: const TextStyle(fontSize: 12)),
          ],
        ),
        const SizedBox(height: 10),
        LinearProgressIndicator(
          value:
              operation.phase == IosOperationPhase.waitingForTwoFactor ||
                  operation.phase ==
                      IosOperationPhase.waitingForCertificateChoice
              ? null
              : percent / 100,
        ),
        if (installRun && run.steps.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              run.steps.map((step) => iosStageLabel(l10n, step)).join(' · '),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.65),
              ),
            ),
          ),
        if (installRun &&
            run.phase == InstallRunPhase.done &&
            run.expiresAt != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l10n.iosInstallerInstalledUntil(
                DateFormat.yMMMd(l10n.localeName).format(run.expiresAt!),
              ),
            ),
          ),
        if (operation.phase == IosOperationPhase.waitingForTwoFactor) ...[
          const SizedBox(height: 16),
          TextField(
            controller: _twoFactor,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: l10n.iosInstallerTwoFactor,
              helperText: l10n.iosInstallerTwoFactorHint,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: () {
                  final code = _twoFactor.text.trim();
                  _twoFactor.clear();
                  unawaited(installer.submitTwoFactorCode(code));
                },
                child: Text(l10n.iosInstallerSubmitCode),
              ),
              for (final number in _twoFactorNumbers)
                if (number['number'] is String)
                  TextButton(
                    onPressed: number['id'] is num
                        ? () => unawaited(
                            installer.requestSms((number['id'] as num).toInt()),
                          )
                        : null,
                    child: Text('${number['number']}'),
                  )
                else
                  TextButton(
                    onPressed: () => unawaited(installer.requestSms()),
                    child: Text(l10n.iosInstallerSendSms),
                  ),
              TextButton(
                onPressed: () => unawaited(installer.resendCode()),
                child: Text(l10n.iosInstallerResend),
              ),
              TextButton(
                onPressed: () => unawaited(installer.abort()),
                child: Text(l10n.iosInstallerCancel),
              ),
            ],
          ),
        ],
        if (operation.phase ==
            IosOperationPhase.waitingForCertificateChoice) ...[
          const SizedBox(height: 12),
          Text(l10n.iosInstallerNoCertSlot),
          const SizedBox(height: 8),
          for (final cert in operation.certificates)
            CheckboxListTile(
              value: _revokeSerials.contains(cert.serial),
              onChanged: (value) {
                setState(() {
                  if (value == true) {
                    _revokeSerials.add(cert.serial);
                  } else {
                    _revokeSerials.remove(cert.serial);
                  }
                });
              },
              title: Text(cert.name),
              subtitle: Text(cert.machine),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: _revokeSerials.isEmpty
                    ? null
                    : () {
                        final serials = _revokeSerials.toList();
                        _revokeSerials.clear();
                        unawaited(installer.revokeCertificates(serials));
                      },
                child: Text(l10n.iosInstallerRevoke),
              ),
              TextButton(
                onPressed: () => unawaited(installer.abort()),
                child: Text(l10n.iosInstallerCancel),
              ),
            ],
          ),
        ],
        if (active) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => unawaited(installer.cancelOperation()),
              icon: const Icon(Symbols.close),
              label: Text(l10n.iosInstallerCancel),
            ),
          ),
        ],
        if ((installRun ? run.error : operation.error) != null &&
            operation.finished) ...[
          const SizedBox(height: 8),
          Text(
            iosSignerErrorMessage(
              l10n,
              (installRun ? run.error : operation.error)!.code,
              (installRun ? run.error : operation.error)!.message,
            ),
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontSize: 12,
            ),
          ),
          if ((installRun ? run.error : operation.error)!.detail
              case final detail? when detail.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(detail, style: const TextStyle(fontSize: 11)),
            ),
        ],
      ],
    );
  }

  Future<void> _scanNearby() async {
    if (_installer?.bleInviteAvailable == false) return;
    setState(() => _scanning = true);
    try {
      final found = await _bluetooth.scan().timeout(
        const Duration(seconds: 15),
      );
      if (!mounted) return;
      setState(() => _nearby = found);
    } on Object {
      if (!mounted) return;
      setState(() => _nearby = const []);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _setAutomation(IosInstaller installer, bool enabled) async {
    final l10n = AppLocalizations.of(context)!;
    if (enabled && !installer.automation.enabled) {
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
    await _run(
      () => installer.updateAutomation(
        installer.automation.copyWith(enabled: enabled),
      ),
    );
  }

  Future<void> _pickIpa(IosInstaller installer, AppLocalizations l10n) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['ipa'],
    );
    final path = result?.files.single.path;
    if (path == null) return;
    final device = installer.devices
        .where((item) => item.reachable)
        .firstOrNull;
    if (device == null) {
      if (mounted) showCustomNotification(context, l10n.iosInstallerNoDevices);
      return;
    }
    await _run(
      () => installer.signAndInstall(device: device, ipaPath: path),
      success: l10n.iosInstallerCompleted,
    );
  }

  Widget _buildDevices(IosInstaller installer, AppLocalizations l10n) {
    final busy = _submitting || (installer.operation?.active ?? false);
    final komet = installer.apps.where((app) => app.isKomet).firstOrNull;
    return Column(
      children: [
        if (installer.devices.isEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Symbols.phone_iphone),
            title: Text(l10n.iosInstallerNoDevices),
          ),
        for (final device in installer.devices)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Symbols.phone_iphone),
            title: Text(device.displayName),
            subtitle: Text(
              [
                device.usb ? l10n.iosInstallerUsb : l10n.iosInstallerWifi,
                if (device.ip.isNotEmpty) device.ip,
                if (komet?.expiresAt != null)
                  l10n.iosInstallerExpires(
                    DateFormat.yMMMd(l10n.localeName).format(komet!.expiresAt!),
                  ),
              ].join(' · '),
            ),
            trailing: Wrap(
              spacing: 4,
              children: [
                IconButton(
                  tooltip: l10n.iosInstallerInstall,
                  onPressed: busy ? null : () => _install(installer, device),
                  icon: const Icon(Symbols.download),
                ),
                if (komet != null)
                  IconButton(
                    tooltip: l10n.iosInstallerRefreshProfile,
                    onPressed: busy
                        ? null
                        : () => _refreshProfiles(installer, device, komet),
                    icon: const Icon(Symbols.autorenew),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildState(IosInstaller installer, AppLocalizations l10n) {
    final device = installer.devices
        .where((item) => item.reachable)
        .firstOrNull;
    final state = device == null
        ? installer.signingState
        : installer.signingStateFor(device.udid);
    final certificate = installer.certificates
        .where((cert) => cert.ours)
        .firstOrNull;
    final session = state.sessionExpiresAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fact(
          l10n.iosInstallerAppleId,
          state.hasDeveloperSession
              ? l10n.iosInstallerSignedInAs(state.email)
              : l10n.iosInstallerNoSession,
        ),
        if (session != null)
          _fact(
            l10n.iosInstallerSession,
            DateFormat.yMMMd(l10n.localeName).add_Hm().format(session),
          ),
        if (certificate != null)
          _fact(
            l10n.iosInstallerCertificate,
            [
              certificate.name,
              if (certificate.expiresAt != null)
                DateFormat.yMMMd(l10n.localeName).format(certificate.expiresAt!),
            ].join(' · '),
          ),
        if (installer.apps.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Divider(
              height: 1,
              color: Theme.of(
                context,
              ).colorScheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: Text(
              l10n.iosInstallerApps.toUpperCase(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
                color: Theme.of(context).colorScheme.primary.withValues(
                  alpha: 0.72,
                ),
              ),
            ),
          ),
          for (final app in installer.apps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(
                    app.isKomet ? Symbols.verified : Symbols.apps,
                    size: 18,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          app.name.isEmpty ? app.bundleId : app.name,
                          style: const TextStyle(fontSize: 13),
                        ),
                        if (app.version.isNotEmpty)
                          Text(
                            app.version,
                            style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(context).colorScheme.onSurface
                                  .withValues(alpha: 0.65),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (app.expiresAt != null)
                    Text(
                      DateFormat.yMMMd(l10n.localeName).format(app.expiresAt!),
                      style: const TextStyle(fontSize: 12),
                    ),
                ],
              ),
            ),
        ],
        if (installer.availableRelease != null)
          _fact(
            l10n.iosInstallerRelease,
            installer.availableRelease!.version.isEmpty
                ? installer.availableRelease!.asset.name
                : installer.availableRelease!.version,
          ),
      ],
    );
  }

  Widget _fact(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAutomation(IosInstaller installer, AppLocalizations l10n) {
    final settings = installer.automation;
    final next = installer.nextAutomationRun;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: settings.enabled,
          onChanged: (value) => unawaited(_setAutomation(installer, value)),
          title: Text(l10n.iosInstallerAutomationEnabled),
          subtitle: Text(l10n.iosInstallerAutomationHint),
        ),
        if (settings.enabled) ...[
          const SizedBox(height: 8),
          _numberRow(
            label: l10n.iosInstallerInterval,
            value: settings.intervalHours,
            options: const [1, 3, 6, 12, 24, 48],
            onChanged: (value) => unawaited(
              installer.updateAutomation(
                settings.copyWith(intervalHours: value),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _numberRow(
            label: l10n.iosInstallerLead,
            value: settings.minProfileLeadHours,
            options: const [24, 48, 72, 120, 168],
            onChanged: (value) => unawaited(
              installer.updateAutomation(
                settings.copyWith(minProfileLeadHours: value),
              ),
            ),
          ),
          if (next != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l10n.iosInstallerNextRun(
                  DateFormat.yMMMd(l10n.localeName).add_Hm().format(next),
                ),
                style: const TextStyle(fontSize: 12),
              ),
            ),
        ],
      ],
    );
  }

  Widget _numberRow({
    required String label,
    required int value,
    required List<int> options,
    required ValueChanged<int> onChanged,
  }) {
    final effective = options.contains(value) ? value : options.first;
    return Row(
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
        DropdownButton<int>(
          value: effective,
          underline: const SizedBox.shrink(),
          items: [
            for (final option in options)
              DropdownMenuItem(value: option, child: Text('$option')),
          ],
          onChanged: (next) {
            if (next != null) onChanged(next);
          },
        ),
      ],
    );
  }

  Widget _buildDiagnostics(IosInstaller installer, AppLocalizations l10n) {
    final link = installer.link;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (link != null && link.running && installer.linkAddresses.isNotEmpty)
          _fact(
            l10n.iosInstallerAddress,
            installer.linkAddresses
                .map((address) => '$address:${link.port}')
                .join(', '),
          ),
        if (installer.retry.attempt > 0)
          _fact(
            l10n.iosInstallerRetry,
            '${installer.retry.lastCode} · ${installer.retry.attempt}',
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => _run(installer.refreshEnvironment),
              icon: const Icon(Symbols.refresh),
              label: Text(l10n.iosInstallerRefresh),
            ),
            OutlinedButton.icon(
              onPressed: () => _run(installer.checkForUpdate),
              icon: const Icon(Symbols.system_update),
              label: Text(l10n.iosInstallerCheckUpdate),
            ),
            OutlinedButton.icon(
              onPressed: () => _run(
                installer.clearIpaCache,
                success: l10n.iosInstallerCacheCleared,
              ),
              icon: const Icon(Symbols.delete_sweep),
              label: Text(l10n.iosInstallerClearCache),
            ),
            OutlinedButton.icon(
              onPressed: () {
                final report = {
                  'helper': installer.helperInfo?.version ?? '',
                  'anyIpa': installer.helperInfo?.anyIpa ?? false,
                  'linkPort': installer.link?.port ?? 0,
                  'linkRunning': installer.link?.running ?? false,
                  'devices': installer.devices.length,
                  'signedIn': installer.signingState.hasDeveloperSession,
                  'retry': installer.retry.toJson(),
                  'automation': installer.automation.toJson(),
                };
                unawaited(
                  Clipboard.setData(ClipboardData(text: jsonEncode(report))),
                );
                showCustomNotification(
                  context,
                  l10n.iosInstallerDiagnosticsCopied,
                );
              },
              icon: const Icon(Symbols.content_copy),
              label: Text(l10n.iosInstallerCopyDiagnostics),
            ),
          ],
        ),
      ],
    );
  }

  String _phaseLabel(IosOperationPhase phase, AppLocalizations l10n) {
    return switch (phase) {
      IosOperationPhase.idle => '',
      IosOperationPhase.running => l10n.iosInstallerRunning,
      IosOperationPhase.waitingForTwoFactor => l10n.iosInstallerTwoFactor,
      IosOperationPhase.waitingForCertificateChoice =>
        l10n.iosInstallerNoCertSlot,
      IosOperationPhase.succeeded => l10n.iosInstallerCompleted,
      IosOperationPhase.failed => l10n.iosInstallerFailed,
      IosOperationPhase.cancelled => l10n.iosInstallerCancelled,
    };
  }
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({
    required this.installer,
    required this.pairingKey,
    required this.onCopyPairing,
    required this.onRefresh,
    required this.onRegenerate,
  });

  final IosInstaller installer;
  final GlobalKey pairingKey;
  final VoidCallback onCopyPairing;
  final VoidCallback onRefresh;
  final VoidCallback onRegenerate;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final link = installer.link;
    final code = link?.pairingCode ?? '';
    return SettingsPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                installer.isReady ? Symbols.verified : Symbols.error,
                color: installer.isReady
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.error,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  installer.isReady
                      ? l10n.iosInstallerReady
                      : (installer.startupError ??
                            l10n.iosInstallerHelperMissing),
                ),
              ),
              IconButton(
                onPressed: onRefresh,
                icon: const Icon(Symbols.refresh),
              ),
            ],
          ),
          if (code.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: Text(l10n.iosInstallerPairingCode(code))),
                TextButton(
                  onPressed: onRegenerate,
                  child: Text(l10n.iosInstallerPairingRegenerate),
                ),
                TextButton(
                  onPressed: onCopyPairing,
                  child: Text(l10n.iosInstallerCopy),
                ),
              ],
            ),
            Container(
              key: pairingKey,
              width: 1,
              height: 1,
              color: Colors.transparent,
            ),
          ],
        ],
      ),
    );
  }
}

class _CollapsibleCard extends StatefulWidget {
  const _CollapsibleCard({
    required this.title,
    required this.child,
    this.summary,
  });

  final String title;
  final String? summary;
  final Widget child;

  @override
  State<_CollapsibleCard> createState() => _CollapsibleCardState();
}

class _CollapsibleCardState extends State<_CollapsibleCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SettingsPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (widget.summary != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              widget.summary!,
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurface.withValues(alpha: 0.65),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    _open ? Symbols.expand_less : Symbols.expand_more,
                    color: cs.onSurface.withValues(alpha: 0.65),
                  ),
                ],
              ),
            ),
          ),
          if (_open) ...[
            Divider(
              height: 20,
              color: cs.outlineVariant.withValues(alpha: 0.35),
            ),
            widget.child,
          ],
        ],
      ),
    );
  }
}
