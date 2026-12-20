import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    show
        InAppWebView,
        InAppWebViewController,
        InAppWebViewSettings,
        NavigationActionPolicy,
        URLRequest,
        WebUri;
import 'package:material_ui/material_ui.dart';

import '../../design_system/platform/adaptive_dialog.dart';
import '../../design_system/platform/platform_interaction.dart';
import '../../design_system/primitives/hako_button.dart';
import '../../design_system/tokens/hako_colors.dart';
import '../../design_system/tokens/hako_interaction.dart';
import '../../design_system/tokens/hako_radius.dart';
import '../../design_system/tokens/hako_typography.dart';
import '../../shared/media_headers.dart';
import 'data/hanime_parser.dart';

typedef HanimeVerificationRunner = Future<bool> Function(BuildContext context);

const String postVerificationRefusalMessage = '验证后 Hako 仍无法读取，请稍后重试';

enum _HanimeVerificationPromptAction { openPage, retry, cancel }

/// 判断 URL 是否允许在受限手动验证 WebView 中加载。
///
/// 仅放行 Hanime1 主站（禁止任何帧打开未核验的 `/watch` 播放页）与 Cloudflare 验证组件域名。
bool isAllowedHanimeVerificationUri(
  Uri? uri, {
  bool isMainFrame = true,
}) {
  if (uri == null) return false;
  if (!isMainFrame && uri.toString() == 'about:blank') return true;
  if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) return false;
  if (uri.hasPort && uri.port != 443) return false;
  final host = uri.host.toLowerCase();
  final isHanime = host == hanimeHost || host.endsWith('.$hanimeHost');
  final isCloudflare = host == 'challenges.cloudflare.com' ||
      host.endsWith('.challenges.cloudflare.com');
  if (!isHanime && !isCloudflare) return false;
  if (isHanime && uri.path.toLowerCase().startsWith('/watch')) return false;
  return true;
}

/// 打开受限的站方手动验证页。返回 `true` 表示用户确认「验证完成，重新加载」。
Future<bool> openHanimeVerification(BuildContext context) async {
  final action = await showDialog<_HanimeVerificationPromptAction>(
    context: context,
    builder: (dialogContext) {
      final brightness = Theme.of(dialogContext).brightness;
      return AlertDialog.adaptive(
        backgroundColor: channelCardColor(brightness),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HakoRadius.dialog),
          side: BorderSide(color: channelCardBorder(brightness)),
        ),
        title: Row(
          children: [
            const ExcludeSemantics(
              child: Icon(Icons.verified_user_outlined, color: channelAccent),
            ),
            const SizedBox(width: 8),
            const Expanded(child: Text('Hanime1 需要手动验证')),
          ],
        ),
        content: const Text(
          '站点返回了需要人工处理的验证页。你可以打开站方验证页完成验证，或直接继续重试。Hako 不会绕过 CAPTCHA，也不会同步系统浏览器中的验证状态。',
        ),
        actions: [
          buildAdaptiveDialogAction(
            dialogContext,
            label: '取消',
            onPressed: () => Navigator.of(dialogContext)
                .pop(_HanimeVerificationPromptAction.cancel),
          ),
          buildAdaptiveDialogAction(
            dialogContext,
            label: '继续重试',
            onPressed: () => Navigator.of(dialogContext)
                .pop(_HanimeVerificationPromptAction.retry),
          ),
          buildAdaptiveDialogAction(
            dialogContext,
            label: '打开验证页',
            isDefault: true,
            onPressed: () => Navigator.of(dialogContext)
                .pop(_HanimeVerificationPromptAction.openPage),
          ),
        ],
      );
    },
  );
  if (!context.mounted ||
      action == null ||
      action == _HanimeVerificationPromptAction.cancel) {
    return false;
  }
  if (action == _HanimeVerificationPromptAction.retry) return true;

  final result = await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => const HanimeVerificationPage(),
    ),
  );
  return result == true;
}

/// 受限的 App 内站方手动验证页：不提供抓图、下载或自动点击脚本。
class HanimeVerificationPage extends StatefulWidget {
  const HanimeVerificationPage({super.key});

  @override
  State<HanimeVerificationPage> createState() => _HanimeVerificationPageState();
}

class _HanimeVerificationPageState extends State<HanimeVerificationPage> {
  static final Uri _entryUri = Uri.https(hanimeHost, '/search');

  double _progress = 0;
  bool _connectionError = false;
  bool _closing = false;
  DateTime? _lastRecoveryAt;
  int _rapidRecoveries = 0;

  void _pop(bool result) {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.of(context).pop(result);
  }

  bool _enforceAllowedNavigation(
    InAppWebViewController controller,
    WebUri? url,
  ) {
    if (url == null || isAllowedHanimeVerificationUri(url)) {
      return true;
    }
    unawaited(_abortDisallowedNavigation(controller));
    return false;
  }

  Future<void> _abortDisallowedNavigation(
    InAppWebViewController controller,
  ) async {
    try {
      await controller.stopLoading();
    } on UnimplementedError {
      // 测试替身未实现 stopLoading 时仅忽略平台未实现异常。
    }
    if (!mounted) return;
    final now = DateTime.now();
    if (_lastRecoveryAt == null ||
        now.difference(_lastRecoveryAt!) > const Duration(seconds: 2)) {
      _rapidRecoveries = 0;
    }
    _lastRecoveryAt = now;
    if (_rapidRecoveries < 4) {
      _rapidRecoveries++;
      try {
        await controller.loadUrl(
          urlRequest: URLRequest(url: WebUri(_entryUri.toString())),
        );
        return;
      } on UnimplementedError {
        // 测试替身只实现了 stopLoading 时不抛出未捕获异步异常。
      }
    }
    if (mounted && !_connectionError) {
      setState(() => _connectionError = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final isCupertino = isCupertinoPlatform(context);

    return Scaffold(
      backgroundColor: channelBackground(brightness),
      appBar: AppBar(
        backgroundColor: channelCardColor(brightness),
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: '取消验证',
          style: IconButton.styleFrom(
            splashFactory: isCupertino ? NoSplash.splashFactory : null,
          ),
          onPressed: () => _pop(false),
          icon: const Icon(Icons.close_rounded),
        ),
        title: const Text(
          'Hanime1 · 手动验证',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        bottom: _progress > 0 && _progress < 1
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(
                  value: _progress,
                  color: channelAccent,
                  backgroundColor: channelCardBorder(brightness),
                ),
              )
            : PreferredSize(
                preferredSize: const Size.fromHeight(0.75),
                child: Divider(
                  height: 0.75,
                  thickness: 0.75,
                  color: channelCardBorder(brightness),
                ),
              ),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: channelCardColor(brightness),
              border: Border(
                bottom: BorderSide(
                  color: channelCardBorder(brightness),
                  width: 0.75,
                ),
              ),
            ),
            child: Text(
              _connectionError
                  ? '验证页加载失败，请检查网络或代理后重试。系统浏览器中的验证不会同步到 Hako。'
                  : '请在下方手动完成站方验证，完成后点「验证完成，重新加载」。系统浏览器中的验证不会同步到 Hako。',
              style: channelMono(
                context,
                size: 11,
                color: _connectionError
                    ? channelDanger
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(_entryUri.toString())),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                userAgent: hakoBrowserUserAgent,
                allowsInlineMediaPlayback: false,
                mediaPlaybackRequiresUserGesture: true,
                javaScriptCanOpenWindowsAutomatically: false,
                useShouldOverrideUrlLoading: true,
                isInspectable: false,
              ),
              shouldOverrideUrlLoading: (_, action) async =>
                  isAllowedHanimeVerificationUri(
                action.request.url,
                isMainFrame: action.isForMainFrame,
              )
                      ? NavigationActionPolicy.ALLOW
                      : NavigationActionPolicy.CANCEL,
              onCreateWindow: (_, __) async => false,
              onProgressChanged: (_, progress) {
                if (!mounted) return;
                setState(() => _progress = progress / 100);
              },
              onLoadStart: (controller, url) {
                if (!_enforceAllowedNavigation(controller, url)) return;
                if (!mounted || !_connectionError) return;
                setState(() => _connectionError = false);
              },
              onUpdateVisitedHistory: (controller, url, _) {
                _enforceAllowedNavigation(controller, url);
              },
              onReceivedError: (_, request, __) {
                if (!mounted || request.isForMainFrame != true) return;
                setState(() => _connectionError = true);
              },
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: channelCardColor(brightness),
              border: Border(
                top: BorderSide(
                  color: channelCardBorder(brightness),
                  width: 0.75,
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final textScale = MediaQuery.textScalerOf(context).scale(1);
                    final stacked =
                        constraints.maxWidth < 340 || textScale > 1.25;
                    final cancelButton = OutlinedButton(
                      style: channelSecondaryButtonStyle(context).copyWith(
                        minimumSize: const WidgetStatePropertyAll(
                          Size(84, HakoInteraction.minTapTarget),
                        ),
                      ),
                      onPressed: () => _pop(false),
                      child: const Text('取消'),
                    );
                    final confirmButton = FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: channelAccent,
                        foregroundColor: channelBackground(Brightness.dark),
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        minimumSize:
                            const Size(120, HakoInteraction.minTapTarget),
                        splashFactory:
                            isCupertino ? NoSplash.splashFactory : null,
                      ),
                      onPressed: () => _pop(true),
                      child: const Text(
                        '验证完成，重新加载',
                        textAlign: TextAlign.center,
                      ),
                    );
                    if (stacked) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          confirmButton,
                          const SizedBox(height: 8),
                          cancelButton,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        cancelButton,
                        const SizedBox(width: 12),
                        Expanded(child: confirmButton),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
