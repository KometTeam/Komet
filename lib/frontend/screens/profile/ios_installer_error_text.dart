import '../../../l10n/app_localizations.dart';

String iosSignerErrorMessage(
  AppLocalizations l10n,
  String code,
  String fallback,
) {
  return switch (code) {
    'USBMUXD_UNAVAILABLE' => l10n.iosInstallerErrorUsbmuxd,
    'DEVICE_NOT_FOUND' => l10n.iosInstallerErrorDevice,
    'AUTH_REQUIRED' => l10n.iosInstallerErrorAuth,
    'SESSION_EXPIRED' => l10n.iosInstallerErrorSession,
    'IPA_MISSING' => l10n.iosInstallerErrorIpa,
    'IPA_CORRUPT' => l10n.iosInstallerErrorIpa,
    'SIGNER_NOT_FOUND' => l10n.iosInstallerErrorHelper,
    'SIGNER_CRASHED' => l10n.iosInstallerErrorHelper,
    'SIGNER_UNSUPPORTED' => l10n.iosInstallerErrorHelper,
    'TIMEOUT' => l10n.iosInstallerErrorTimeout,
    'CANCELLED' => l10n.iosInstallerErrorCancelled,
    'NO_CERT_SLOT' => l10n.iosInstallerErrorCert,
    'BUSY' => l10n.iosInstallerErrorBusy,
    _ => fallback.isEmpty ? l10n.iosInstallerErrorGeneric : fallback,
  };
}
