import 'dart:async';

import '../config/build_profile.dart';
import 'ios_installer.dart';

void bootstrapIosInstaller() {
  if (BuildProfile.isAppStoreBuild) return;
  unawaited(IosInstaller.shared().then((installer) => installer.initialize()));
}
