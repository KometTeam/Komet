import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../backend/modules/webapp.dart';
import '../../../core/links/external_callback.dart';
import '../../../core/storage/spoofing_service.dart';
import '../../../core/utils/link_opener.dart';
import '../../../core/utils/logger.dart';
import '../../../l10n/app_localizations.dart';
import '../../../main.dart' show api;
import '../../widgets/confirm_dialog.dart';
import '../../widgets/connection_status.dart';
import '../../widgets/error_view.dart';
import '../../widgets/small_spinner.dart';
import '../../widgets/webview_permission_prompt.dart';
import 'web_app_bridge.dart';
import 'web_app_origin_policy.dart';
import '../../../core/storage/token_storage.dart';

class WebAppScreen extends StatefulWidget {
  final String title;
  final Future<WebAppLaunch> Function() loader;
  final String entryPoint;
  final bool privateChannel;
  final WebAppMobileIdVerifier? mobileIdVerifier;
  final List<UserScript>? extraUserScripts;
  final void Function(InAppWebViewController controller)? onWebViewCreated;
  final void Function(
    InAppWebViewController controller,
    ConsoleMessage consoleMessage,
  )?
  onConsoleMessage;
  final void Function(InAppWebViewController controller, WebUri? url)?
  onLoadStart;
  final Future<WebAppLaunch> Function(String url)? onExternalCallback;
  final bool closeAfterExternalCallback;
  final bool preferSystemUserAgent;
  final Future<NavigationActionPolicy?> Function(
    InAppWebViewController controller,
    NavigationAction navigationAction,
    String? currentUrl,
  )?
  shouldOverrideUrlLoading;

  const WebAppScreen({
    super.key,
    required this.title,
    required this.loader,
    this.entryPoint = WebAppEntryPoint.webApp,
    this.privateChannel = false,
    this.mobileIdVerifier,
    this.extraUserScripts,
    this.onWebViewCreated,
    this.onConsoleMessage,
    this.onLoadStart,
    this.onExternalCallback,
    this.closeAfterExternalCallback = false,
    this.preferSystemUserAgent = false,
    this.shouldOverrideUrlLoading,
  });

  @override
  State<WebAppScreen> createState() => _WebAppScreenState();
}

class _WebAppScreenState extends State<WebAppScreen> {
  InAppWebViewController? _controller;
  WebAppBridge? _bridge;
  WebAppLaunch? _launch;
  String? _loadError;
  String _userAgent = '';
  double _progress = 0;
  Size _viewport = Size.zero;

  @override
  void initState() {
    super.initState();
    if (WebAppBridge.isSupported) _load();
  }

  @override
  void dispose() {
    _bridge?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loadError = null;
      _launch = null;
      _bridge?.dispose();
      _bridge = null;
    });
    try {
      // Тот же UA, что уходит в sessionInit (из handshake-устройства ядра),
      // чтобы веб-аппы видели нативный клиент; фолбэк — браузерный UA спуфа.
      // Для веб-аппов с внешней авторизацией (Госуслуги/ЕСИА) клиентский UA
      // ядра отбраковывается антифродом — там нужен UA настоящего WebView.
      _userAgent = '';
      if (widget.preferSystemUserAgent) {
        try {
          _userAgent = await InAppWebViewController.getDefaultUserAgent();
        } catch (_) {}
      }
      if (_userAgent.isEmpty) {
        _userAgent =
            api.session?.userAgent() ??
            await SpoofingService.getWebViewUserAgent() ??
            '';
      }
      final accountId = await TokenStorage.getActiveAccountId();
      if (accountId == null) throw StateError('No active account');
      final launch = await widget.loader();
      if (accountId != await TokenStorage.getActiveAccountId()) {
        throw StateError('Account changed');
      }
      if (!mounted) return;
      final bridge = _createBridge(launch, accountId);
      setState(() {
        _launch = launch;
        _bridge = bridge;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = e.toString());
    }
  }

  WebAppBridge _createBridge(WebAppLaunch launch, int? accountId) =>
      WebAppBridge(
        botId: launch.botId,
        accountId: accountId,
        originPolicy: WebAppOriginPolicy(launch.url),
        entryPoint: widget.entryPoint,
        privateChannel: widget.privateChannel,
        mobileIdVerifier: widget.mobileIdVerifier,
        contextResolver: () => mounted ? context : null,
        viewportResolver: () => _viewport,
        onClose: _closeFromWebApp,
        onRestart: _restartFromWebApp,
      );

  void _closeFromWebApp() {
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _restartFromWebApp() {
    if (!mounted) return;
    _load();
  }

  Future<void> _closeByUser() async {
    final bridge = _bridge;
    if (bridge != null && bridge.needsCloseConfirmation) {
      final l10n = AppLocalizations.of(context)!;
      final confirmed = await showConfirmDialog(
        context,
        title: widget.title,
        message: l10n.webAppScreenCloseConfirm,
        confirmLabel: l10n.videoViewerClose,
      );
      if (!confirmed || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  Future<bool> _handleBack() async {
    final bridge = _bridge;
    if (bridge != null && bridge.handlesBackButton) {
      bridge.notifyBackPressed();
      return false;
    }
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
      return false;
    }
    if (bridge != null && bridge.needsCloseConfirmation && mounted) {
      final l10n = AppLocalizations.of(context)!;
      return showConfirmDialog(
        context,
        title: widget.title,
        message: l10n.webAppScreenCloseConfirm,
        confirmLabel: l10n.videoViewerClose,
      );
    }
    return true;
  }

  Future<NavigationActionPolicy?> _handleNavigation(
    InAppWebViewController controller,
    NavigationAction action,
  ) async {
    final uri = action.request.url;
    final callback = widget.onExternalCallback;
    if (callback != null &&
        action.isForMainFrame != false &&
        uri != null &&
        isMaxExternalCallback(Uri.parse(uri.toString()))) {
      try {
        final accountId = await TokenStorage.getActiveAccountId();
        if (accountId == null || accountId != _bridge?.accountId) {
          throw StateError('Account changed');
        }
        final launch = await callback(uri.toString());
        if (accountId != await TokenStorage.getActiveAccountId()) {
          throw StateError('Account changed');
        }
        if (!mounted) return NavigationActionPolicy.CANCEL;
        if (widget.closeAfterExternalCallback) {
          Navigator.of(context).pop(launch);
          return NavigationActionPolicy.CANCEL;
        }
        if (!mounted) return NavigationActionPolicy.CANCEL;
        final bridge = _createBridge(launch, accountId);
        setState(() {
          _bridge?.dispose();
          _launch = launch;
          _bridge = bridge;
          _loadError = null;
        });
      } catch (e) {
        if (mounted) setState(() => _loadError = e.toString());
      }
      return NavigationActionPolicy.CANCEL;
    }
    final leavesOrigin =
        action.isForMainFrame == true &&
        (uri == null ||
            _bridge?.originPolicy?.accepts(Uri.parse(uri.toString())) != true);
    final handler = widget.shouldOverrideUrlLoading;
    if (handler != null) {
      final policy = await handler(controller, action, _launch?.url);
      if (leavesOrigin && policy != NavigationActionPolicy.CANCEL) {
        _bridge?.documentStarted(null);
      }
      return policy;
    }
    if (leavesOrigin) {
      if (uri != null && mounted) {
        await openExternalUrl(context, uri.toString(), fromWebContent: true);
      }
      return NavigationActionPolicy.CANCEL;
    }

    if (uri != null && leavesWebView(uri.scheme)) {
      if (mounted) {
        await openExternalUrl(context, uri.toString(), fromWebContent: true);
      }
      return NavigationActionPolicy.CANCEL;
    }
    return NavigationActionPolicy.ALLOW;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (await _handleBack()) navigator.pop();
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
        floatingActionButton: const ConnectionSpinner(),
        appBar: AppBar(
          backgroundColor: cs.surface,
          surfaceTintColor: Colors.transparent,
          title: Text(widget.title),
          leading: IconButton(
            icon: const Icon(Symbols.close),
            onPressed: _closeByUser,
          ),
          actions: [
            IconButton(
              icon: const Icon(Symbols.refresh),
              onPressed: _launch == null ? null : () => _controller?.reload(),
            ),
          ],
          bottom: _progress > 0 && _progress < 1
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    value: _progress,
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                  ),
                )
              : null,
        ),
        body: _buildBody(cs),
      ),
    );
  }

  Widget _buildBody(ColorScheme cs) {
    if (!WebAppBridge.isSupported) return const _UnsupportedPlatformView();
    if (_loadError != null) {
      return ErrorView(message: _loadError!, onRetry: _load);
    }
    final launch = _launch;
    final bridge = _bridge;
    if (launch == null || bridge == null) {
      return const Center(child: SmallSpinner(size: 36));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = Size(constraints.maxWidth, constraints.maxHeight);
        return Listener(
          onPointerDown: (_) => bridge.registerGesture(),
          child: _buildWebView(launch, bridge),
        );
      },
    );
  }

  Widget _buildWebView(WebAppLaunch launch, WebAppBridge bridge) {
    return InAppWebView(
      key: ValueKey(bridge),
      initialUserScripts: UnmodifiableListView<UserScript>([
        bridge.userScript,
        ...?widget.extraUserScripts,
      ]),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        javaScriptHandlersForMainFrameOnly: true,
        javaScriptHandlersOriginAllowList: bridge.originPolicy!.patterns,
        domStorageEnabled: true,
        thirdPartyCookiesEnabled: true,
        supportZoom: false,
        transparentBackground: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        sharedCookiesEnabled: true,
        allowsBackForwardNavigationGestures: true,
        useHybridComposition: true,
        supportMultipleWindows: true,
        allowFileAccess: false,
        useShouldOverrideUrlLoading: true,
        userAgent: _userAgent,
      ),
      onWebViewCreated: (controller) async {
        _controller = controller;
        try {
          await bridge.attach(controller);
          if (!mounted || !identical(bridge, _bridge)) return;
          bridge.documentStarted(Uri.parse(launch.url));
          widget.onWebViewCreated?.call(controller);
          await controller.loadUrl(
            urlRequest: URLRequest(url: WebUri(launch.url)),
          );
        } catch (error) {
          bridge.dispose();
          if (mounted) setState(() => _loadError = error.toString());
        }
      },
      onPermissionRequest: (controller, request) =>
          askWebViewPermission(context, request),
      onCreateWindow: (controller, action) async {
        final url = action.request.url?.toString();
        if (url != null && url.isNotEmpty && mounted) {
          await openExternalUrl(context, url, fromWebContent: true);
        }
        return false;
      },
      onConsoleMessage: widget.onConsoleMessage,
      onLoadStart: (controller, url) {
        bridge.documentStarted(url == null ? null : Uri.parse(url.toString()));
        widget.onLoadStart?.call(controller, url);
      },
      shouldOverrideUrlLoading: _handleNavigation,
      onProgressChanged: (controller, progress) {
        if (!mounted) return;
        setState(() => _progress = progress / 100);
      },
      onReceivedError: (controller, request, error) {
        final host = request.url.host;
        logger.w(
          'WebView ${widget.title}: ${error.type} ${error.description} '
          '($host${request.isForMainFrame ?? false ? ', главный фрейм' : ''})',
        );
        if (!mounted) return;
        if (request.isForMainFrame ?? false) {
          setState(() => _loadError = error.description);
        }
      },
    );
  }
}

class _UnsupportedPlatformView extends StatelessWidget {
  const _UnsupportedPlatformView();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Symbols.web_asset_off, size: 48, color: cs.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(
              AppLocalizations.of(context)!.webAppUnsupportedPlatform,
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
