import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Runtime budgets for the native Windows client.
///
/// Every policy method takes an explicit platform/web pair for deterministic
/// tests. The convenience getters use the current Flutter target. Non-Windows
/// targets and web builds always receive the caller's original value.
abstract final class WindowsPerformancePolicy {
  static const int _snowFps = 12;
  static const double _messageCacheExtent = 700;
  static const int _messageSessionCacheLimit = 150;
  static const int _mediaAutoplayLimit = 1;

  static bool get active => isActiveFor(
    platform: defaultTargetPlatform,
    isWeb: kIsWeb,
  );

  static bool isActiveFor({
    required TargetPlatform platform,
    required bool isWeb,
  }) =>
      !isWeb && platform == TargetPlatform.windows;

  static int snowFps(int defaultFps) => snowFpsFor(
    platform: defaultTargetPlatform,
    isWeb: kIsWeb,
    defaultFps: defaultFps,
  );

  static int snowFpsFor({
    required TargetPlatform platform,
    required bool isWeb,
    required int defaultFps,
  }) {
    if (!isActiveFor(platform: platform, isWeb: isWeb)) return defaultFps;
    return math.min(defaultFps, _snowFps);
  }

  static double messageCacheExtent(double configured) =>
      messageCacheExtentFor(
        platform: defaultTargetPlatform,
        isWeb: kIsWeb,
        configured: configured,
      );

  static double messageCacheExtentFor({
    required TargetPlatform platform,
    required bool isWeb,
    required double configured,
  }) {
    if (!isActiveFor(platform: platform, isWeb: isWeb)) return configured;
    return math.min(configured, _messageCacheExtent);
  }

  static int messageSessionCacheLimit(int configured) {
    if (!active) return configured;
    return math.min(configured, _messageSessionCacheLimit);
  }

  static int mediaAutoplayLimit(int configured) => mediaAutoplayLimitFor(
    platform: defaultTargetPlatform,
    isWeb: kIsWeb,
    configured: configured,
  );

  static int mediaAutoplayLimitFor({
    required TargetPlatform platform,
    required bool isWeb,
    required int configured,
  }) {
    if (!isActiveFor(platform: platform, isWeb: isWeb)) return configured;
    return math.min(configured, _mediaAutoplayLimit);
  }

  static bool verboseNetworkLogging({required bool debugRequested}) =>
      verboseNetworkLoggingFor(
        platform: defaultTargetPlatform,
        isWeb: kIsWeb,
        debugRequested: debugRequested,
      );

  static bool verboseNetworkLoggingFor({
    required TargetPlatform platform,
    required bool isWeb,
    required bool debugRequested,
  }) {
    if (debugRequested) return true;
    return !isActiveFor(platform: platform, isWeb: isWeb);
  }

  static bool get deferNonCriticalStartup => deferNonCriticalStartupFor(
    platform: defaultTargetPlatform,
    isWeb: kIsWeb,
  );

  static bool deferNonCriticalStartupFor({
    required TargetPlatform platform,
    required bool isWeb,
  }) =>
      isActiveFor(platform: platform, isWeb: isWeb);
}
