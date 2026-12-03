import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/config/windows_performance_policy.dart';

void main() {
  test('applies reduced runtime budgets only to native Windows', () {
    expect(
      WindowsPerformancePolicy.isActiveFor(
        platform: TargetPlatform.windows,
        isWeb: false,
      ),
      isTrue,
    );
    expect(
      WindowsPerformancePolicy.snowFpsFor(
        platform: TargetPlatform.windows,
        isWeb: false,
        defaultFps: 24,
      ),
      12,
    );
    expect(
      WindowsPerformancePolicy.messageCacheExtentFor(
        platform: TargetPlatform.windows,
        isWeb: false,
        configured: 3000,
      ),
      700,
    );
    expect(
      WindowsPerformancePolicy.mediaAutoplayLimitFor(
        platform: TargetPlatform.windows,
        isWeb: false,
        configured: 4,
      ),
      1,
    );
    expect(
      WindowsPerformancePolicy.verboseNetworkLoggingFor(
        platform: TargetPlatform.windows,
        isWeb: false,
        debugRequested: false,
      ),
      isFalse,
    );
    expect(
      WindowsPerformancePolicy.deferNonCriticalStartupFor(
        platform: TargetPlatform.windows,
        isWeb: false,
      ),
      isTrue,
    );
  });

  test('leaves every non-Windows platform unchanged', () {
    for (final platform in TargetPlatform.values) {
      if (platform == TargetPlatform.windows) continue;
      expect(
        WindowsPerformancePolicy.isActiveFor(
          platform: platform,
          isWeb: false,
        ),
        isFalse,
      );
      expect(
        WindowsPerformancePolicy.snowFpsFor(
          platform: platform,
          isWeb: false,
          defaultFps: 24,
        ),
        24,
      );
      expect(
        WindowsPerformancePolicy.messageCacheExtentFor(
          platform: platform,
          isWeb: false,
          configured: 3000,
        ),
        3000,
      );
      expect(
        WindowsPerformancePolicy.mediaAutoplayLimitFor(
          platform: platform,
          isWeb: false,
          configured: 4,
        ),
        4,
      );
      expect(
        WindowsPerformancePolicy.verboseNetworkLoggingFor(
          platform: platform,
          isWeb: false,
          debugRequested: false,
        ),
        isTrue,
      );
      expect(
        WindowsPerformancePolicy.deferNonCriticalStartupFor(
          platform: platform,
          isWeb: false,
        ),
        isFalse,
      );
    }
  });

  test('does not apply native Windows policy to web builds', () {
    expect(
      WindowsPerformancePolicy.isActiveFor(
        platform: TargetPlatform.windows,
        isWeb: true,
      ),
      isFalse,
    );
    expect(
      WindowsPerformancePolicy.messageCacheExtentFor(
        platform: TargetPlatform.windows,
        isWeb: true,
        configured: 3000,
      ),
      3000,
    );
    expect(
      WindowsPerformancePolicy.verboseNetworkLoggingFor(
        platform: TargetPlatform.windows,
        isWeb: true,
        debugRequested: false,
      ),
      isTrue,
    );
    expect(
      WindowsPerformancePolicy.deferNonCriticalStartupFor(
        platform: TargetPlatform.windows,
        isWeb: true,
      ),
      isFalse,
    );
  });

  test('keeps verbose Windows network logs available in explicit debug mode', () {
    expect(
      WindowsPerformancePolicy.verboseNetworkLoggingFor(
        platform: TargetPlatform.windows,
        isWeb: false,
        debugRequested: true,
      ),
      isTrue,
    );
  });
}
