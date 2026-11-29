import '../../../l10n/app_localizations.dart';

String iosStageLabel(AppLocalizations l10n, String stage) {
  return switch (stage) {
    'session' => l10n.iosStageSession,
    'signin' => l10n.iosStageSignin,
    'signedin' => l10n.iosStageSignedin,
    'register' => l10n.iosStageRegister,
    'revoke' => l10n.iosStageRevoke,
    'cert' => l10n.iosStageCert,
    'appid' => l10n.iosStageAppid,
    'profile' => l10n.iosStageProfile,
    'installprofile' => l10n.iosStageInstallProfile,
    'cached' => l10n.iosStageCached,
    'download' => l10n.iosStageDownload,
    'sign' => l10n.iosStageSign,
    'install' => l10n.iosStageInstall,
    _ => stage,
  };
}
