import 'dart:async';

import 'package:flutter/material.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/protocol/packet.dart';
import '../../../core/utils/logger.dart';
import '../../../core/webpush/max_web_socket.dart';
import '../../../core/webpush/web_push_service.dart';
import '../../../main.dart';
import '../../widgets/qr_code_view.dart';
import '../../widgets/small_spinner.dart';
import 'verified_login_flow.dart';

// #***! вход по QR. Сервер выдаёт QR (288) только веб-клиенту — для ANDROID
// отвечает "qr login disabled". Поэтому QR берём веб-сокетом как web.max.ru
// (тот же путь, что у привязки вебпушей), получаем токен и входим им в
// обычную сессию Komet через loginWithToken.
class QrLoginScreen extends StatefulWidget {
  const QrLoginScreen({super.key});

  @override
  State<QrLoginScreen> createState() => _QrLoginScreenState();
}

enum _QrPhase { loading, showing, signingIn, failed }

class _QrLoginScreenState extends State<QrLoginScreen>
    with VerifiedLoginFlow<QrLoginScreen> {
  final WebPushService _web = WebPushService.instance;

  _QrPhase _phase = _QrPhase.loading;
  WebPushQrTrack? _track;
  DateTime? _expiresAt;
  String? _error;

  // #***! поколение: любой refresh/dispose гасит старое ожидание
  int _generation = 0;
  Timer? _ticker;

  @override
  String get verifiedPhoneNumber => '';

  @override
  void showVerificationError(String message) => _fail(message);

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _phase == _QrPhase.showing) setState(() {});
    });
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _generation++;
    _ticker?.cancel();
    unawaited(_web.cancelAuth());
    super.dispose();
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _QrPhase.failed;
      _error = message;
    });
  }

  Future<void> _refresh() async {
    final gen = ++_generation;
    setState(() {
      _phase = _QrPhase.loading;
      _error = null;
    });

    final WebPushQrTrack track;
    try {
      track = await _web.startQrAuth();
    } catch (e, st) {
      logger.d('QR-вход: не удалось получить QR: $e\n$st');
      if (!mounted || gen != _generation) return;
      _fail(_describe(e));
      return;
    }
    if (!mounted || gen != _generation) return;
    setState(() {
      _track = track;
      _expiresAt = DateTime.now().add(track.lifetime);
      _phase = _QrPhase.showing;
    });

    String? token;
    try {
      var step = await _web.awaitApproval(track);
      if (!mounted || gen != _generation) return;
      setState(() => _phase = _QrPhase.signingIn);

      String? passwordError;
      while (step.needsPassword) {
        if (!mounted || gen != _generation) return;
        final challenge = step.passwordChallenge!;
        final password = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (_) =>
              _QrPasswordDialog(hint: challenge.hint, error: passwordError),
        );
        if (!mounted || gen != _generation) return;
        if (password == null) {
          // #***! отменили ввод пароля — начинаем с новым кодом
          unawaited(_refresh());
          return;
        }
        try {
          step = await _web.submitPassword(challenge.trackId, password);
        } catch (e) {
          logger.d('QR-вход: пароль не принят: $e');
          if (!mounted || gen != _generation) return;
          if (!_isWrongPassword(e)) rethrow;
          passwordError = AppLocalizations.of(
            context,
          )!.passwordEntryWrongPassword;
        }
      }
      token = step.loginToken;
    } catch (e, st) {
      if (!mounted || gen != _generation) return;
      logger.d('QR-вход: ожидание подтверждения прервано: $e\n$st');
      // #***! код истёк — просто показываем новый
      final expires = _expiresAt;
      final expired =
          expires != null &&
          !DateTime.now().isBefore(
            expires.subtract(const Duration(seconds: 2)),
          );
      if (e is MaxWebException && _phase == _QrPhase.showing && expired) {
        unawaited(_refresh());
        return;
      }
      _fail(_describe(e));
      return;
    } finally {
      // #***! чужой (новый) сокет не трогаем
      if (gen == _generation) await _web.cancelAuth();
    }

    if (!mounted || gen != _generation) return;
    if (token == null || token.isEmpty) {
      _fail(AppLocalizations.of(context)!.qrLoginFailed);
      return;
    }

    _generation++;
    try {
      // #***! вход QR-аккаунта: вся сессия идёт через web-транспорт
      final device = await _web.device();
      final result = await accountModule.loginWithWebToken(token, device);
      if (!mounted) return;
      await completeLogin(result.profile.baseUrl);
    } catch (e, st) {
      logger.d('QR-вход: web-login не удался: $e\n$st');
      if (!mounted) return;
      _fail(_describe(e));
    }
  }

  bool _isWrongPassword(Object e) {
    final text = e.toString().toLowerCase();
    return text.contains('password') || text.contains('парол');
  }

  String _describe(Object e) {
    final l10n = AppLocalizations.of(context)!;
    if (isSessionStateError(e)) return l10n.loginScreenOfflineRetry;
    if (e is PacketError) return e.serverText ?? e.message;
    if (e is MaxWebException) return e.message;
    return e.toString();
  }

  String _remaining() {
    final expires = _expiresAt;
    if (expires == null) return '';
    var left = expires.difference(DateTime.now());
    if (left.isNegative) left = Duration.zero;
    final m = left.inMinutes;
    final s = (left.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final busy = _phase == _QrPhase.signingIn;

    return PopScope(
      canPop: !busy,
      child: Scaffold(
        backgroundColor: cs.surface,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: Icon(Symbols.arrow_back, color: cs.onSurfaceVariant),
            onPressed: busy ? null : () => Navigator.pop(context),
          ),
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final qrSize = (constraints.maxWidth - 96).clamp(160.0, 280.0);
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                child: Column(
                  children: [
                    Text(
                      l10n.qrLoginTitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l10n.qrLoginInstructions,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 15,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 28),
                    _buildQrBox(qrSize.toDouble()),
                    const SizedBox(height: 20),
                    _buildStatus(cs, l10n),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildQrBox(double size) {
    final track = (_phase == _QrPhase.showing || _phase == _QrPhase.signingIn)
        ? _track
        : null;

    // #***! QR всегда чёрным по белому — так его читают любые сканеры
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
      ),
      child: SizedBox.square(
        dimension: size,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: track != null
              ? Opacity(
                  key: ValueKey(track.trackId),
                  opacity: _phase == _QrPhase.signingIn ? 0.25 : 1,
                  child: QrCodeView(
                    data: track.qrLink,
                    size: size,
                    moduleColor: Colors.black,
                  ),
                )
              : Center(
                  key: const ValueKey('placeholder'),
                  child: _phase == _QrPhase.failed
                      ? Icon(
                          Symbols.qr_code_2,
                          size: size * 0.4,
                          color: Colors.black26,
                        )
                      : const SmallSpinner(size: 28),
                ),
        ),
      ),
    );
  }

  Widget _buildStatus(ColorScheme cs, AppLocalizations l10n) {
    switch (_phase) {
      case _QrPhase.loading:
        return Text(
          l10n.qrLoginLoading,
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
        );
      case _QrPhase.showing:
        return Column(
          children: [
            Text(
              l10n.qrLoginExpiresIn(_remaining()),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _refresh,
              icon: const Icon(Symbols.refresh),
              label: Text(l10n.qrLoginRefresh),
            ),
          ],
        );
      case _QrPhase.signingIn:
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SmallSpinner(size: 18),
            const SizedBox(width: 10),
            Text(
              l10n.qrLoginSigningIn,
              style: TextStyle(color: cs.onSurface, fontSize: 15),
            ),
          ],
        );
      case _QrPhase.failed:
        return Column(
          children: [
            Text(
              _error ?? l10n.qrLoginFailed,
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.error, fontSize: 14),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _refresh,
              icon: const Icon(Symbols.refresh),
              label: Text(l10n.qrLoginRefresh),
            ),
          ],
        );
    }
  }
}

// #***! диалог пароля 2FA; контроллер живёт в своём State и освобождается
// только после закрытия диалога (иначе в debug мелькает красный экран)
class _QrPasswordDialog extends StatefulWidget {
  final String? hint;
  final String? error;

  const _QrPasswordDialog({this.hint, this.error});

  @override
  State<_QrPasswordDialog> createState() => _QrPasswordDialogState();
}

class _QrPasswordDialogState extends State<_QrPasswordDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _visible = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text;
    if (value.isNotEmpty) Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final hint = widget.hint;
    return AlertDialog(
      title: Text(l10n.securityPasswordTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.passwordEntry2faSubtitle),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            obscureText: !_visible,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: l10n.passwordEntryGenericPasswordHint,
              helperText: hint == null
                  ? null
                  : l10n.passwordEntryHintPrefix(hint),
              errorText: widget.error,
              suffixIcon: IconButton(
                icon: Icon(
                  _visible ? Symbols.visibility_off : Symbols.visibility,
                ),
                onPressed: () => setState(() => _visible = !_visible),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(l10n.passwordEntryContinue),
        ),
      ],
    );
  }
}
