import 'models.dart';

enum InstallRunPhase {
  idle,
  running,
  waitingForTwoFactor,
  waitingForCertificate,
  done,
  failed,
  cancelled,
}

class InstallRunState {
  const InstallRunState({
    this.phase = InstallRunPhase.idle,
    this.stage = '',
    this.steps = const [],
    this.percent = 0,
    this.error,
    this.installedAt,
    this.expiresAt,
  });

  static const idle = InstallRunState();

  final InstallRunPhase phase;
  final String stage;
  final List<String> steps;
  final int percent;
  final IosInstallerException? error;
  final DateTime? installedAt;
  final DateTime? expiresAt;

  bool get needsSignIn =>
      error?.code == 'AUTH_REQUIRED' || error?.code == 'SESSION_EXPIRED';

  bool get finished =>
      phase == InstallRunPhase.done ||
      phase == InstallRunPhase.failed ||
      phase == InstallRunPhase.cancelled;

  InstallRunState reduce(Map<String, Object?> event) {
    switch (event['ev']) {
      case 'step':
        final step = '${event['step'] ?? ''}';
        return _copy(
          phase: InstallRunPhase.running,
          stage: step,
          steps: step.isEmpty || steps.contains(step)
              ? steps
              : [...steps, step],
        );
      case 'progress':
        final value = event['percent'];
        return _copy(
          phase: InstallRunPhase.running,
          stage: event['step'] is String ? event['step'] as String : stage,
          percent: value is int ? value.clamp(0, 100) : percent,
        );
      case 'need2fa':
        return _copy(phase: InstallRunPhase.waitingForTwoFactor);
      case 'needcert':
        return _copy(phase: InstallRunPhase.waitingForCertificate);
      case 'done':
        if (phase == InstallRunPhase.done) return this;
        return InstallRunState(
          phase: InstallRunPhase.done,
          stage: stage,
          steps: steps.contains('install') ? steps : [...steps, 'install'],
          percent: 100,
          installedAt: DateTime.now(),
          expiresAt: parseSeconds(event['expires']),
        );
      case 'error':
        return _copy(phase: InstallRunPhase.failed, error: helperError(event));
      default:
        return this;
    }
  }

  InstallRunState cancelled() => _copy(phase: InstallRunPhase.cancelled);

  InstallRunState failedWith(IosInstallerException failure) =>
      _copy(phase: InstallRunPhase.failed, error: failure);

  InstallRunState _copy({
    InstallRunPhase? phase,
    String? stage,
    List<String>? steps,
    int? percent,
    IosInstallerException? error,
    DateTime? installedAt,
    DateTime? expiresAt,
  }) {
    return InstallRunState(
      phase: phase ?? this.phase,
      stage: stage ?? this.stage,
      steps: steps ?? this.steps,
      percent: percent ?? this.percent,
      error: error ?? this.error,
      installedAt: installedAt ?? this.installedAt,
      expiresAt: expiresAt ?? this.expiresAt,
    );
  }
}
