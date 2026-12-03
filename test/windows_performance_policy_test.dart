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
  });
}
