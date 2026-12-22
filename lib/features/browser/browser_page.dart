import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show Clipboard, TextInputFormatter;
import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    show
        CookieManager,
        CreateWindowAction,
        InAppWebView,
        InAppWebViewSettings,
        InAppWebViewController,
        NavigationAction,
        NavigationActionPolicy,
        URLRequest,
        WebResourceError,
        WebUri;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../design_system/design_system.dart'
    show
        ChannelSheetHandle,
        HakoInteraction,
        HakoRadius,
        channelAccent,
        channelCardColor,
        channelTonalButtonStyle;
import '../discover/data/content_rules.dart';
import '../discover/data/pixiv_http_bridge.dart';
import '../discover/data/pixiv_session_check.dart';
import '../discover/data/pixiv_webview_fetcher.dart';
import '../discover/sources_store.dart';
import '../saved/data/saved_repository.dart';
import '../video/embed_player_page.dart';
import '../video/video_player_page.dart';
import '../../shared/glass_top_bar.dart';
import '../../shared/media_headers.dart';
import '../../shared/states/channel_empty_state.dart';
import '../../shared/webview_cookie_reset.dart';
import '../video/video_link.dart';
import 'browser_address.dart';
import 'browser_start_preference.dart';
import 'candidate_saver.dart';
import 'loaded_media_sheet.dart';
import 'loaded_media_snapshot.dart';
import 'page_scan.dart';
import 'pixiv_scan.dart';
import 'pixiv_work_picker.dart';
import 'save_rules.dart';
import 'x_public_post_preview.dart';
import 'x_public_preview_dialog.dart';
import 'x_public_preview_entry.dart';
import '../settings/widgets/x_public_links_section.dart';

enum _BrowserAction {
  back,
  forward,
  reload,
  stop,
  pixivLogin,
  sync,
  loadedMedia,
  xLinks,
}

enum _XLinkAction { currentPost, pastePost, openInX }

const _homeUrl = browserDefaultHome;

/// 内置浏览器，按标签规则扫描和保存当前页面的图片与视频。
class BrowserPage extends StatefulWidget {
  const BrowserPage({
    super.key,
    this.sourcesStore,
    this.initialUrl,
    this.startBlank = false,
    this.customBlockedTagsStore,
    this.xPublicPreviewLoader,
  });

  /// 可选订阅源存储；在网页里登录 X / Pixiv 后会自动同步登录态 Cookie 供关注画师拉流。
  final SourcesStore? sourcesStore;

  /// 可选初始打开网址；留空则打开 Pixiv 首页。
  final String? initialUrl;
  final bool startBlank;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final Future<XPublicPostPreview> Function(XPublicPostLink)?
  xPublicPreviewLoader;

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> with WidgetsBindingObserver {
  late final Uri _initialPage = browserStartPage(
    initialUrl: widget.initialUrl,
    startBlank: widget.startBlank,
  );
  late Uri _visiblePage = _initialPage;
  late final TextEditingController _addressController = TextEditingController(
    text: _visiblePage.host,
  );
  final FocusNode _addressFocus = FocusNode();
  final _loadedMedia = LoadedMediaCapture();
  bool _editingAddress = false;
  bool _addressExpanded = false;
  bool _expandedSawKeyboard = false;
  final _addressFieldKey = GlobalKey();
  final _expandedAddressScroll = ScrollController();
  static final _lineBreak = RegExp(r'[\r\n\u2028\u2029]');
  String _editingBaseline = '';
  int _addressEditRevision = 0;
  int _historyRevision = 0;
  late final _customBlockedTagsStore =
      widget.customBlockedTagsStore ?? createDefaultCustomBlockedTagsStore();
  InAppWebViewController? _webView;
  WebUri? _lastVisitedUrl;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _scanning = false;
  bool _downloading = false;
  bool _loading = false;
  double _progress = 0;
  String? _loadFailure;
  _PendingPixivScan? _pendingPixivScan;
  bool _checkingPixivSession = false;
  bool _openedPixivLogin = false;
  String? _verifiedPixivSession;
  DateTime? _lastPixivSyncAt;

  /// SPA 站内跳转不会触发 onLoadStop，靠节流避免每次切换都验证登录态。
  static const _pixivSyncThrottle = Duration(seconds: 10);

  @override
  void initState() {
    super.initState();
    _addressFocus.addListener(_onAddressFocusChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    if (widget.customBlockedTagsStore == null) {
      _customBlockedTagsStore.dispose();
    }
    _finishPendingPixivScan(null);
    WidgetsBinding.instance.removeObserver(this);
    _addressFocus.removeListener(_onAddressFocusChanged);
    _addressFocus.dispose();
    _addressController.dispose();
    _expandedAddressScroll.dispose();
    _loadedMedia.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    // Android's first system Back may be consumed by the IME without popping
    // the route. Its disappearance still contracts the expanded editor.
    if (!mounted ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !_addressExpanded) {
      return;
    }
    final isShowing = View.of(context).viewInsets.bottom > 0;
    if (isShowing) {
      _expandedSawKeyboard = true;
    } else if (_expandedSawKeyboard &&
        ModalRoute.of(context)?.isCurrent == true) {
      _toggleAddressExpansion();
    }
  }

  void _onAddressFocusChanged() {
    if (!mounted) return;
    setState(() {
      _editingAddress = _addressFocus.hasFocus;
      _addressEditRevision++;
      if (_editingAddress) {
        _editingBaseline = _visiblePage.host.isEmpty
            ? ''
            : _visiblePage.toString();
        _addressController.value = TextEditingValue(
          text: _editingBaseline,
          selection: TextSelection(
            baseOffset: 0,
            extentOffset: _editingBaseline.length,
          ),
        );
      } else {
        _addressExpanded = false;
        _addressController.text = _visiblePage.host;
      }
    });
  }

  Future<void> _pasteAddress() async {
    final revision = _addressEditRevision;
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on Exception {
      if (mounted && revision == _addressEditRevision) {
        _showMessage('无法读取剪贴板，可长按地址栏粘贴。');
      }
      return;
    }
    if (!mounted || !_editingAddress || revision != _addressEditRevision) {
      return;
    }
    if (text == null || text.trim().isEmpty) {
      _showMessage('剪贴板没有网址文本。');
      return;
    }
    final value = text.trim();
    if (_lineBreak.hasMatch(value)) {
      _showMessage('请粘贴一个完整的网址，不要包含换行。');
      return;
    }
    _addressController.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  Future<void> _load(String input) async {
    final url = parseBrowserAddress(input);
    if (url == null) {
      _showMessage('请输入有效的 HTTP 或 HTTPS 网址。');
      return;
    }
    // YouTube、Bilibili、niconico 的视频链接仍走官方嵌入播放器。
    final embed = videoEmbedFor(url);
    if (embed != null) {
      _addressFocus.unfocus();
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => EmbedPlayerPage(embed: embed),
        ),
      );
      return;
    }
    _finishPendingPixivScan(null);
    final controller = _webView;
    if (controller == null) {
      _showMessage('浏览器正在初始化，请稍后再试。');
      return;
    }
    final revision = _addressEditRevision;
    try {
      await controller.loadUrl(
        urlRequest: URLRequest(url: WebUri(url.toString())),
      );
      if (mounted && revision == _addressEditRevision) _addressFocus.unfocus();
    } on Exception {
      if (mounted) _showMessage('无法打开网址，请稍后再试。');
    }
  }

  void _observePage(WebUri url) {
    _lastVisitedUrl = url;
    final isBlankPage = url.toString() == 'about:blank';
    if (!isBlankPage && url.scheme != 'http' && url.scheme != 'https') return;
    final page = Uri.tryParse(url.toString());
    if (page == null ||
        (!isBlankPage && page.host.isEmpty) ||
        page == _visiblePage) {
      return;
    }
    setState(() {
      _visiblePage = page;
      if (!_editingAddress) {
        _addressController.text = page.host;
      }
    });
  }

  Future<void> _updateNavigation(
    InAppWebViewController controller,
    int revision,
  ) async {
    final back = await controller.canGoBack();
    final forward = await controller.canGoForward();
    if (!mounted || revision != _historyRevision) return;
    setState(() {
      _canGoBack = back;
      _canGoForward = forward;
    });
  }

  Future<void> _onPageLoaded(
    InAppWebViewController controller,
    WebUri? url,
  ) async {
    if (!mounted) return;
    final revision = ++_historyRevision;
    if (url != null) {
      _observePage(url);
      _checkPendingPixivScan(url);
    }
    await _updateNavigation(controller, revision);
    if (mounted && url != null && _lastVisitedUrl == url) {
      await _syncSessionCookieIfNeeded(url);
    }
  }

  void _onVisitedHistory(
    InAppWebViewController controller,
    WebUri? url,
    bool? isReload,
  ) {
    if (!mounted || url == null) return;
    _loadedMedia.invalidate();
    _observePage(url);
    unawaited(_updateNavigation(controller, ++_historyRevision));
    if (!_isPixivHost(url.host)) {
      unawaited(_syncSessionCookieIfNeeded(url));
      return;
    }
    // Pixiv 是 SPA：站内切换只更新历史记录，不再触发 onLoadStop，
    // 登录完成后返回首页时也不会自动同步。这里按节流补一次验证。
    if (url.host != 'www.pixiv.net') return;
    final now = DateTime.now();
    final last = _lastPixivSyncAt;
    if (last != null && now.difference(last) < _pixivSyncThrottle) return;
    _lastPixivSyncAt = now;
    unawaited(_syncSessionCookieIfNeeded(url));
  }

  void _openPixivLogin() {
    _openedPixivLogin = true;
    unawaited(_load(pixivLoginUrl));
  }

  SnackBarAction _pixivLoginAction() =>
      SnackBarAction(label: '去登录 Pixiv', onPressed: _openPixivLogin);

  /// 手动「同步登录态」入口：不想等页面跳转时，登录完点一下立刻确认。
  Future<void> _manualSync() async {
    final last = _lastVisitedUrl;
    if (last == null) {
      _showMessage('请先打开 Pixiv 页面并完成登录。');
      return;
    }
    await _syncSessionCookieIfNeeded(last, manual: true);
  }

  Future<void> _syncSessionCookieIfNeeded(
    WebUri url, {
    bool manual = false,
  }) async {
    if (!mounted) return;
    if (WebViewCookieReset.inProgress) {
      if (manual) _showMessage('正在清除 Cookie，请稍候。');
      return;
    }
    final store = widget.sourcesStore;
    if (store == null) {
      if (manual) {
        _showMessage('当前页面没有接入订阅源配置，无法同步登录态。');
      }
      return;
    }

    final host = url.host.toLowerCase();
    if (_isPixivHost(host)) {
      await _verifyAndSyncPixiv(url, store, manual: manual);
      return;
    }
    if (!_isXHost(host)) {
      if (manual) {
        _showMessage('当前页面不是 Pixiv / X，未找到可同步的登录态。');
      }
      return;
    }

    final generation = store.sessionClearGeneration(SourceSessionSite.x);
    try {
      final header = await _readCookieHeader([WebUri('https://x.com/'), url]);
      if (!mounted ||
          WebViewCookieReset.inProgress ||
          !identical(widget.sourcesStore, store) ||
          !_isXHost(_lastVisitedUrl?.host ?? host) ||
          generation != store.sessionClearGeneration(SourceSessionSite.x)) {
        return;
      }
      if (extractCookieValue(header, 'auth_token') == null ||
          extractCookieValue(header, 'ct0') == null) {
        if (manual) {
          _showMessage('未检测到 X 登录态，请先在网页里完成登录。');
        }
        return;
      }
      final changed = await applyXCookie(
        store,
        header,
        expectedClearGeneration: generation,
      );
      if (WebViewCookieReset.inProgress ||
          generation != store.sessionClearGeneration(SourceSessionSite.x)) {
        return;
      }
      if (store.sessionStorageError case final error?) {
        _showMessage(error);
      } else if (changed || manual) {
        _showMessage(changed ? '已同步 X 登录态。' : 'X 登录态已是最新，无需重复同步。');
      }
    } catch (_) {
      // 测试环境或平台未挂载 CookieManager 时静默忽略。
      if (manual) {
        _showMessage('同步失败：无法读取内置浏览器的 Cookie。');
      }
    }
  }

  Future<void> _verifyAndSyncPixiv(
    WebUri url,
    SourcesStore store, {
    required bool manual,
  }) async {
    if (url.scheme != 'https' || url.host != 'www.pixiv.net') {
      if (manual) _showMessage('请先完成 Pixiv 登录，等网页返回 Pixiv 后再同步。');
      return;
    }
    if (_checkingPixivSession) {
      if (manual) _showMessage('正在验证 Pixiv 登录，请稍等。');
      return;
    }

    final reportResult =
        manual || _openedPixivLogin || widget.initialUrl == pixivLoginUrl;
    final generation = store.sessionClearGeneration(SourceSessionSite.pixiv);
    _checkingPixivSession = true;
    PixivHttpBridge? bridge;
    var verified = false;
    try {
      // 只复制将随 www.pixiv.net 请求发送的 Cookie，不合并账号站 Cookie。
      final header = await _readCookieHeader([WebUri(_homeUrl)]);
      if (!mounted ||
          WebViewCookieReset.inProgress ||
          generation != store.sessionClearGeneration(SourceSessionSite.pixiv)) {
        return;
      }
      final session = extractCookieValue(header, 'phpsessid');
      if (session == null) {
        if (manual) {
          _showMessage('未检测到 Pixiv 登录。', action: _pixivLoginAction());
        }
        return;
      }
      if (!manual &&
          session == _verifiedPixivSession &&
          header == store.prefs.pixivCookie) {
        return;
      }
      bridge = PixivHttpBridge(defaultWebViewFetch: defaultPixivWebFetch);
      final response = await bridge.get(pixivSessionCheckPath, cookie: header);
      if (!mounted ||
          WebViewCookieReset.inProgress ||
          generation != store.sessionClearGeneration(SourceSessionSite.pixiv)) {
        return;
      }
      final status = checkPixivSessionResponse(response);
      _openedPixivLogin = false;
      if (status != PixivSessionCheck.verified) {
        _verifiedPixivSession = null;
        if (reportResult) {
          _showMessage(
            status == PixivSessionCheck.rejected
                ? 'Pixiv 未确认登录，请登录后再同步。'
                : response.statusCode > 0 && !response.isOk
                ? 'Pixiv 拒绝访问（HTTP ${response.statusCode}），没有同步会话。'
                : '未能验证 Pixiv 登录，没有同步会话。',
          );
        }
        return;
      }
      // 若验证期间账号已切换，不保存已过时的 Cookie。
      if (!mounted || _lastVisitedUrl?.host != 'www.pixiv.net') return;
      if (header != await _readCookieHeader([WebUri(_homeUrl)]) ||
          !mounted ||
          WebViewCookieReset.inProgress ||
          !identical(widget.sourcesStore, store) ||
          _lastVisitedUrl?.host != 'www.pixiv.net' ||
          generation != store.sessionClearGeneration(SourceSessionSite.pixiv)) {
        return;
      }
      final changed = await applyPixivCookie(
        store,
        header,
        expectedClearGeneration: generation,
      );
      if (WebViewCookieReset.inProgress ||
          generation != store.sessionClearGeneration(SourceSessionSite.pixiv)) {
        return;
      }
      if (store.sessionStorageError case final error?) {
        _showMessage(error);
        return;
      }
      _verifiedPixivSession = session;
      verified = true;
      if (changed || reportResult) {
        _showMessage('Pixiv 登录已验证，已同步到发现页。');
      }
    } catch (_) {
      if (reportResult) {
        _showMessage('无法验证 Pixiv 登录，请确认 Pixiv 可访问后重试。');
      }
    } finally {
      bridge?.close();
      _checkingPixivSession = false;
      // 失败后重置「刚点过登录」的标记：下一次站内跳转重新验证并允许提示，
      // 否则该标记会一直为 true，后续每次导航都会弹同一条提示。
      if (!verified) _openedPixivLogin = false;
    }
  }

  Future<String> _readCookieHeader(List<WebUri> urls) async {
    final values = <String, String>{};
    for (final uri in urls) {
      final cookies = await CookieManager.instance().getCookies(url: uri);
      for (final cookie in cookies) {
        final name = cookie.name.trim();
        final value = cookie.value?.trim() ?? '';
        if (name.isEmpty || value.isEmpty) continue;
        // 先查主域，再查当前页；同名 Cookie 以主域为准。
        values.putIfAbsent(name, () => value);
      }
    }
    return values.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  void _finishPendingPixivScan(Uri? target) {
    final pending = _pendingPixivScan;
    _pendingPixivScan = null;
    pending?.completion.complete(target);
  }

  void _checkPendingPixivScan(WebUri url) {
    final pending = _pendingPixivScan;
    if (pending == null) return;
    final page = Uri.tryParse(url.toString());
    if (page == null || page == pending.from) return;
    _finishPendingPixivScan(
      isPixivArtworkSite(page) && pixivArtworkId(page) == pending.id
          ? page
          : null,
    );
  }

  static const _scanOperationLimit = Duration(seconds: 15);

  Future<Uri?> _scanUrl(InAppWebViewController controller) async {
    final url = await controller.getUrl().timeout(_scanOperationLimit);
    return url == null ? null : Uri.tryParse(url.toString());
  }

  Future<Uri?> _choosePixivArtwork(
    InAppWebViewController controller,
    Uri listing,
  ) async {
    final raw = await controller
        .evaluateJavascript(source: visiblePixivWorksScript)
        .timeout(_scanOperationLimit);
    if (!mounted) return null;
    final sourceAfterReading = await _scanUrl(controller);
    if (!mounted || sourceAfterReading != listing) return null;
    final works = parseVisiblePixivWorks(raw, listing);
    if (works == null) {
      _showMessage('暂时无法读取 Pixiv 的可见作品，请刷新后重试。');
      return null;
    }
    if (works.status == PixivWorkListStatus.restricted) {
      _showMessage('请先在网页里完成 Pixiv 登录或验证，再扫描。');
      return null;
    }
    if (works.ids.isEmpty) {
      _showMessage('当前页面还没有可扫描的 Pixiv 作品。可向下滚动等作品加载，或打开一个作品再扫描。');
      return null;
    }
    // Do not surface listing thumbnails or titles before checking work tags.
    final id = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('选择要扫描的作品'),
              subtitle: Text('选择后打开作品页，再检查该作品的标签与媒体。'),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: works.ids.length,
                itemBuilder: (context, index) {
                  final id = works.ids[index];
                  return ListTile(
                    title: Text('作品 $id'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).pop(id),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (id == null || !mounted || !works.ids.contains(id)) return null;
    final current = await _scanUrl(controller);
    if (!mounted || current != listing) return null;

    final pending = _PendingPixivScan(from: listing, id: id);
    _pendingPixivScan = pending;
    final target = Uri.https(listing.host, '/artworks/$id');
    try {
      await controller
          .loadUrl(urlRequest: URLRequest(url: WebUri(target.toString())))
          .timeout(_scanOperationLimit);
      final loaded = await pending.completion.future.timeout(
        _scanOperationLimit,
        onTimeout: () => null,
      );
      if (!mounted) return null;
      final latest = await _scanUrl(controller);
      if (!mounted) return null;
      if (loaded == null ||
          latest == null ||
          !isPixivArtworkSite(latest) ||
          pixivArtworkId(latest) != id) {
        _showMessage(
          isPixivLoginSite(latest ?? listing)
              ? '请先完成 Pixiv 登录或验证，再扫描这件作品。'
              : '未能确认已打开所选作品，请在作品加载后重新扫描。',
        );
        return null;
      }
      return latest;
    } finally {
      if (identical(_pendingPixivScan, pending)) _finishPendingPixivScan(null);
    }
  }

  bool _canReadLoadedMedia(PageScan scan) =>
      supportsLoadedMediaSnapshot(scan.pageUrl) &&
      _customBlockedTagsStore.loaded &&
      !scan.tags.any(
        (tag) =>
            ContentRules.isBlockedTag(tag) ||
            _customBlockedTagsStore.blocksTag(tag),
      );

  /// Observe response timing in the currently open top-level document only.
  /// No requests, payloads or headers are intercepted.
  Future<void> _openLoadedMedia({Uri? expectedPage}) async {
    final controller = _webView;
    if (controller == null) {
      _showMessage('浏览器正在初始化，请稍后再试。');
      return;
    }
    final ticket = _loadedMedia.startCapture();
    bool live() =>
        mounted &&
        identical(controller, _webView) &&
        _loadedMedia.isCurrent(ticket);
    try {
      final before = await _scanUrl(controller);
      if (!live()) return;
      final script = before == null
          ? null
          : loadedMediaSnapshotScriptFor(before);
      if (script == null || (expectedPage != null && before != expectedPage)) {
        _showMessage('当前网页不可读取已加载媒体，或网页已经切换。');
        return;
      }

      // Recheck on every open. The read-only list can work without tags, but
      // never displays resources from a page that has already been blocked.
      final review = await controller
          .evaluateJavascript(source: scanPageScript)
          .timeout(_scanOperationLimit);
      if (!live() || await _scanUrl(controller) != before || !live()) return;
      final decoded = decodeBrowserScanObject(review);
      if (decoded == null) {
        _showMessage('无法核对当前网页，请加载完成后再试。');
        return;
      }
      final page = PageScan.fromJson(decoded, pageUrl: before!);
      await _customBlockedTagsStore.load();
      if (!live()) return;
      if (!_canReadLoadedMedia(page)) {
        _showMessage('当前网页不显示已加载媒体。');
        return;
      }

      final raw = await controller
          .evaluateJavascript(source: script)
          .timeout(_scanOperationLimit);
      if (!live()) return;
      final after = await _scanUrl(controller);
      if (!live()) return;
      final snapshot = _loadedMedia.accept(
        ticket,
        before: before,
        after: after,
        payload: raw,
      );
      if (snapshot == null) {
        _showMessage('暂时没有可读取的资源记录，请稍后重试。');
        return;
      }
      if (!mounted || !live()) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => LoadedMediaSheet(
          capture: _loadedMedia,
          ticket: ticket,
          snapshot: snapshot,
        ),
      );
    } on Exception {
      if (live()) _showMessage('已加载媒体读取超时或失败，请稍后重试。');
    }
  }

  Future<void> _scanPage() async {
    final controller = _webView;
    if (controller == null || _scanning) return;
    setState(() => _scanning = true);
    try {
      var pageUrl = await _scanUrl(controller);
      if (!mounted) return;
      if (pageUrl == null) {
        _showMessage('读取页面失败，请等页面加载完再试。');
        return;
      }
      if (isStreamingOnlySite(pageUrl)) {
        _showMessage(streamingOnlyMessage);
        return;
      }
      if (isPixivLoginSite(pageUrl)) {
        _showMessage('请先在网页里完成 Pixiv 登录或验证，再扫描。');
        return;
      }
      if (isPixivArtworkSite(pageUrl) && pixivArtworkId(pageUrl) == null) {
        pageUrl = await _choosePixivArtwork(controller, pageUrl);
        if (!mounted || pageUrl == null) return;
      }
      final artworkId = isPixivArtworkSite(pageUrl)
          ? pixivArtworkId(pageUrl)
          : null;
      if (artworkId == null) {
        // 通用扫描可能赶在懒加载/前端渲染之前执行：结果为空时等一小段时间再扫一次。
        var scanJson = decodeBrowserScanObject(
          await controller
              .evaluateJavascript(source: scanPageScript)
              .timeout(_scanOperationLimit),
        );
        if (!mounted) return;
        if (scanJson != null && _isEmptyScanResult(scanJson)) {
          await Future<void>.delayed(const Duration(milliseconds: 700));
          if (!mounted) return;
          final retried = decodeBrowserScanObject(
            await controller
                .evaluateJavascript(source: scanPageScript)
                .timeout(_scanOperationLimit),
          );
          if (retried != null) scanJson = retried;
        }
        if (scanJson == null) {
          _showMessage('读取页面失败，请等页面加载完再试。');
          return;
        }
        if (_isEmptyScanResult(scanJson)) {
          _showMessage('页面可能仍在加载，暂未找到可保存的媒体，可稍后再试。');
          return;
        }
        await _saveScanJson(scanJson, pageUrl, artworkId: null);
        return;
      }
      final result = await controller
          .callAsyncJavaScript(
            functionBody: pixivScanFunctionBody,
            arguments: {'id': artworkId},
          )
          .timeout(_scanOperationLimit);
      final Object? raw = result?.error == null ? result?.value : null;
      final latest = await _scanUrl(controller);
      if (!mounted) return;
      if (latest != pageUrl) {
        _showMessage('网页已经切换，请在当前作品页重新扫描。');
        return;
      }
      final json = decodeBrowserScanObject(raw);
      if (json == null) {
        _showMessage('读取页面失败，请等页面加载完再试。');
        return;
      }
      await _saveScanJson(json, pageUrl, artworkId: artworkId);
    } on Exception {
      _showMessage('扫描失败，请等页面加载完再试。');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  /// 扫描结果没有任何图片或视频：可能是页面还没渲染完。
  static bool _isEmptyScanResult(Map<String, Object?> json) {
    final images = json['images'];
    final videos = json['videos'];
    return (images is! List || images.isEmpty) &&
        (videos is! List || videos.isEmpty);
  }

  /// 把扫描到的 JSON 交给保存规则，并展示勾选面板。
  Future<void> _saveScanJson(
    Map<String, Object?> json,
    Uri pageUrl, {
    required String? artworkId,
  }) async {
    final controller = _webView;
    if (controller == null) return;
    if (json['needsLogin'] == true) {
      _showMessage('请先完成 Pixiv 登录，再返回作品页。', action: _pixivLoginAction());
      return;
    }
    if (json['error'] case final String error) {
      final message = switch (error) {
        'artwork_not_visible' => '还没看到作品图片。等图片显示后再扫描。',
        'http_401' => 'Pixiv 要求登录（HTTP 401）。',
        'http_403' => 'Pixiv 拒绝读取作品（HTTP 403）。未绕过站点限制。',
        'http_429' => 'Pixiv 请求太频繁（HTTP 429），请稍后重试。',
        'wrong_document' => '网页已经切换，请在当前作品页扫描。',
        _ => '读取 Pixiv 作品失败，请稍后重试。',
      };
      _showMessage(
        message,
        action: error == 'http_401' ? _pixivLoginAction() : null,
      );
      return;
    }
    final scan = PageScan.fromJson(json, pageUrl: pageUrl);
    await _customBlockedTagsStore.load();
    if (!mounted) return;
    if (artworkId != null && await _scanUrl(controller) != pageUrl) {
      return;
    }
    if (!mounted) return;
    switch (decideSave(scan, customBlockedTagsStore: _customBlockedTagsStore)) {
      case SaveBlocked(:final reason):
        _showMessage(
          reason,
          action: _canReadLoadedMedia(scan)
              ? SnackBarAction(
                  label: '已加载媒体',
                  onPressed: () => _openLoadedMedia(expectedPage: scan.pageUrl),
                )
              : null,
        );
      case SaveAllowed(:final candidates, :final videos):
        await _chooseAndSave(scan, candidates, videos);
    }
  }

  Future<void> _chooseAndSave(
    PageScan scan,
    List<ImageCandidate> candidates,
    List<VideoCandidate> videos,
  ) async {
    if (_downloading) {
      _showMessage('上一批媒体还在下载，请稍候。');
      return;
    }
    final selected = await showModalBottomSheet<_SelectedMedia>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _CandidateSheet(
        candidates: candidates,
        videos: videos,
        pageUrl: scan.pageUrl,
        onOpenedMedia: _canReadLoadedMedia(scan)
            ? () => _openLoadedMedia(expectedPage: scan.pageUrl)
            : null,
        onPreviewVideo: (video) {
          if (!_canSavePage(scan)) return;
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => VideoPlayerPage(
                url: video.url.toString(),
                title: scan.authorName ?? video.url.host,
                customBlockedTagsStore: _customBlockedTagsStore,
              ),
            ),
          );
        },
      ),
    );
    if (!mounted ||
        selected == null ||
        selected.isEmpty ||
        !_canSavePage(scan)) {
      return;
    }

    final total = selected.images.length + selected.videos.length;
    _showMessage(
      selected.videos.isEmpty ? '正在下载 $total 张…' : '正在下载 $total 项媒体…',
    );
    setState(() => _downloading = true);
    final client = http.Client();
    try {
      final repository = await defaultSavedRepository();
      final report =
          await CandidateSaver(
            repository: repository,
            client: client,
            customBlockedTagsStore: _customBlockedTagsStore,
          ).saveSelected(
            scan: scan,
            images: selected.images,
            videos: selected.videos,
          );
      _showMessage(report.summary);
    } on Exception catch (error) {
      _showMessage('下载失败：$error');
    } finally {
      client.close();
      if (mounted) setState(() => _downloading = false);
    }
  }

  bool _canSavePage(PageScan scan) {
    final restriction = pageSaveRestriction(
      scan,
      customBlockedTagsStore: _customBlockedTagsStore,
    );
    if (restriction == null) return true;
    _showMessage(restriction.reason);
    return false;
  }

  void _showMessage(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), action: action));
  }

  static const _addressShape = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(HakoRadius.control)),
    borderSide: BorderSide.none,
  );

  Widget _scanAction(BuildContext context, double bottomInset) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = colors.onSurface;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Tooltip(
        message: '扫描当前网页中的图片和视频',
        child: TextButton(
          onPressed: _scanning || _downloading || _webView == null
              ? null
              : _scanPage,
          style: TextButton.styleFrom(
            minimumSize: const Size(108, HakoInteraction.comfortableTapTarget),
            padding: EdgeInsets.zero,
            foregroundColor: color,
            disabledForegroundColor: color.withValues(alpha: 0.55),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                color.withValues(alpha: 0.06),
                channelCardColor(theme.brightness),
              ),
              borderRadius: BorderRadius.circular(HakoRadius.control),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_scanning)
                    SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        color: color,
                        strokeWidth: 1.5,
                      ),
                    )
                  else if (_downloading)
                    SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        color: color,
                        strokeWidth: 1.5,
                      ),
                    )
                  else
                    const Icon(Icons.image_search_outlined, size: 16),
                  const SizedBox(width: 5),
                  Text(
                    _scanning
                        ? '扫描中…'
                        : _downloading
                        ? '下载中…'
                        : '扫描媒体',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _scanning || _downloading || _webView == null
                          ? color.withValues(alpha: 0.55)
                          : color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _addressButton(
    IconData icon,
    String tooltip,
    VoidCallback onPressed,
  ) => IconButton(
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(
      width: 40,
      height: HakoInteraction.minTapTarget,
    ),
    iconSize: 18,
    icon: Icon(icon),
    tooltip: tooltip,
    onPressed: onPressed,
  );

  void _toggleAddressExpansion() {
    setState(() => _addressExpanded = !_addressExpanded);
    if (_addressExpanded) {
      _expandedSawKeyboard = View.of(context).viewInsets.bottom > 0;
      final current = _addressController.value;
      _addressController.value = current.copyWith(
        selection: TextSelection(
          baseOffset: current.text.length,
          extentOffset: 0,
        ),
        composing: TextRange.empty,
      );
      // A compact address may already be scrolled far to the right.
      // Give the multiline view its own vertical origin on every expansion.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _addressExpanded && _expandedAddressScroll.hasClients) {
          _expandedAddressScroll.jumpTo(0);
        }
      });
    }
    if (!_addressFocus.hasFocus) _addressFocus.requestFocus();
  }

  Widget _addressField(BuildContext context, {bool expanded = false}) {
    final colors = Theme.of(context).colorScheme;
    return TextField(
      key: _addressFieldKey,
      controller: _addressController,
      focusNode: _addressFocus,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.go,
      maxLines: expanded ? null : 1,
      expands: expanded,
      scrollController: expanded ? _expandedAddressScroll : null,
      textDirection: TextDirection.ltr,
      textAlignVertical: expanded
          ? TextAlignVertical.top
          : TextAlignVertical.center,
      autocorrect: false,
      enableSuggestions: false,
      inputFormatters: [
        TextInputFormatter.withFunction(
          (previous, next) => _lineBreak.hasMatch(next.text) ? previous : next,
        ),
      ],
      onTapOutside: (_) {
        if (!_addressExpanded) _addressFocus.unfocus();
      },
      onEditingComplete: () {},
      onSubmitted: _load,
      onChanged: (_) => _addressEditRevision++,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: _editingAddress ? colors.onSurface : colors.onSurfaceVariant,
        height: expanded ? 1.45 : null,
      ),
      decoration: InputDecoration(
        hintText: '输入网址',
        filled: _editingAddress && !expanded,
        fillColor: colors.onSurface.withValues(alpha: 0.075),
        prefixIcon: _editingAddress
            ? null
            : Icon(Icons.search, size: 16, color: colors.onSurfaceVariant),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 32,
          minHeight: 44,
        ),
        isDense: true,
        constraints: expanded ? null : const BoxConstraints(minHeight: 44),
        contentPadding: expanded
            ? const EdgeInsets.fromLTRB(16, 16, 16, 8)
            : const EdgeInsets.symmetric(horizontal: 10),
        border: _addressShape,
        enabledBorder: _addressShape,
        focusedBorder: _addressShape,
        suffixIconConstraints: const BoxConstraints(minHeight: 44),
        suffixIcon: _editingAddress && !expanded
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _addressController,
                    builder: (context, value, _) {
                      if (value.text.isEmpty ||
                          value.text == _editingBaseline) {
                        return _addressButton(
                          Icons.content_paste,
                          '粘贴网址',
                          _pasteAddress,
                        );
                      }
                      return _addressButton(Icons.close, '清空网址', () {
                        _addressEditRevision++;
                        _addressController.clear();
                      });
                    },
                  ),
                  _addressButton(
                    Icons.open_in_full,
                    '展开网址',
                    _toggleAddressExpansion,
                  ),
                  _addressButton(Icons.arrow_forward, '前往', () {
                    _load(_addressController.text);
                  }),
                ],
              )
            : null,
      ),
    );
  }

  Widget _expandedAddressPanel(BuildContext context) => Positioned.fill(
    child: Material(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        child: TextFieldTapRegion(
          child: Column(
            children: [
              Expanded(child: _addressField(context, expanded: true)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      onPressed: _toggleAddressExpansion,
                      tooltip: '收起网址',
                      icon: const Icon(Icons.close_fullscreen),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: _pasteAddress,
                          tooltip: '粘贴网址',
                          icon: const Icon(Icons.content_paste),
                        ),
                        IconButton(
                          onPressed: () => _load(_addressController.text),
                          tooltip: '前往',
                          icon: const Icon(Icons.arrow_forward),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> _openXLinks() async {
    final current = XPublicPostLink.parse(_visiblePage.toString());
    final mobileExternal = const [
      TargetPlatform.android,
      TargetPlatform.iOS,
    ].contains(Theme.of(context).platform);
    final action = await showDialog<_XLinkAction>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('X 链接'),
        children: [
          if (current != null)
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_XLinkAction.currentPost),
              child: const Text('预览当前帖子'),
            ),
          SimpleDialogOption(
            onPressed: () =>
                Navigator.of(dialogContext).pop(_XLinkAction.pastePost),
            child: const Text('粘贴公开帖子链接'),
          ),
          if (mobileExternal)
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_XLinkAction.openInX),
              child: const Text('在 X 打开作者或列表'),
            ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _XLinkAction.currentPost:
        if (current == null ||
            XPublicPostLink.parse(_visiblePage.toString())?.id != current.id) {
          return;
        }
        await _openXPublicPreview(current);
      case _XLinkAction.pastePost:
        await showXPublicPreviewEntry(
          context,
          load: widget.xPublicPreviewLoader,
        );
      case _XLinkAction.openInX:
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('在 X 打开公开内容'),
            scrollable: true,
            content: const XPublicLinksSection(),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('关闭'),
              ),
            ],
          ),
        );
    }
  }

  Future<void> _openXPublicPreview(XPublicPostLink post) async {
    final client = widget.xPublicPreviewLoader == null ? http.Client() : null;
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => XPublicPreviewDialog(
          post: post,
          load:
              widget.xPublicPreviewLoader ??
              XPublicPostPreviewClient(client!).fetch,
        ),
      );
    } finally {
      client?.close();
    }
  }

  void _runBrowserAction(_BrowserAction action) {
    if (action != _BrowserAction.sync && action != _BrowserAction.loadedMedia) {
      _finishPendingPixivScan(null);
    }
    switch (action) {
      case _BrowserAction.back:
        _webView?.goBack();
      case _BrowserAction.forward:
        _webView?.goForward();
      case _BrowserAction.reload:
        _webView?.reload();
      case _BrowserAction.stop:
        _webView?.stopLoading();
        if (mounted) setState(() => _loading = false);
      case _BrowserAction.pixivLogin:
        _openPixivLogin();
      case _BrowserAction.sync:
        _manualSync();
      case _BrowserAction.loadedMedia:
        _openLoadedMedia();
      case _BrowserAction.xLinks:
        unawaited(_openXLinks());
    }
  }

  /// 只放行网页协议：intent://、market://、tel: 之类的链接交给系统会让 WebView
  /// 停在 ERR_UNKNOWN_URL_SCHEME，这里直接拦下并提示。
  Future<NavigationActionPolicy> _shouldOverrideUrlLoading(
    NavigationAction action,
  ) async {
    final url = action.request.url;
    if (url == null) return NavigationActionPolicy.ALLOW;
    if (_isWebUrl(url)) return NavigationActionPolicy.ALLOW;
    if (action.isForMainFrame) {
      _showMessage('这个链接需要用外部应用打开，已取消。');
    }
    return NavigationActionPolicy.CANCEL;
  }

  /// 登录 / OAuth 弹窗在当前实例打开，不额外创建 WebView。
  Future<bool> _createWindow(
    InAppWebViewController controller,
    CreateWindowAction action,
  ) async {
    final url = action.request.url;
    if (url == null || !_isWebUrl(url)) {
      _showMessage('新窗口地址不受支持，已忽略。');
      return false;
    }
    await controller.loadUrl(urlRequest: URLRequest(url: url));
    return false;
  }

  void _handleMainFrameError(WebResourceError error) {
    final type = error.type.toString();
    // 用户主动停止加载或页面被新的导航取代时不算加载失败。
    if (type == 'CANCELLED') return;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _progress = 0;
      _loadFailure = _loadFailureReason(error);
    });
  }

  @override
  Widget build(BuildContext context) {
    // 原生标签栏浮在页面下方：网页和悬浮按钮都让到它上面，不被盖住。
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return PopScope(
      // 有网页历史时先退网页；只有地址栏未编辑且无法后退才允许退出页面。
      canPop: !_editingAddress && !_canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_addressExpanded) {
          _toggleAddressExpansion();
          return;
        }
        if (_editingAddress) {
          _addressFocus.unfocus();
          return;
        }
        if (_canGoBack) _webView?.goBack();
      },
      child: Scaffold(
        appBar: _addressExpanded
            ? null
            : glassAwareAppBar(
                context,
                titleSpacing: _editingAddress ? 2 : 8,
                title: _addressField(context),
                actions: [
                  if (!_editingAddress)
                    PopupMenuButton<_BrowserAction>(
                      tooltip: '网页操作',
                      onSelected: _runBrowserAction,
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: _BrowserAction.back,
                          enabled: _canGoBack,
                          child: const Text('网页后退'),
                        ),
                        PopupMenuItem(
                          value: _BrowserAction.forward,
                          enabled: _canGoForward,
                          child: const Text('网页前进'),
                        ),
                        PopupMenuItem(
                          value: _BrowserAction.reload,
                          enabled: _webView != null,
                          child: const Text('刷新网页'),
                        ),
                        if (_loading)
                          PopupMenuItem(
                            value: _BrowserAction.stop,
                            enabled: _webView != null,
                            child: const Text('停止加载'),
                          ),
                        const PopupMenuItem(
                          value: _BrowserAction.xLinks,
                          child: Text('X 链接'),
                        ),
                        if (supportsLoadedMediaSnapshot(_visiblePage))
                          const PopupMenuItem(
                            value: _BrowserAction.loadedMedia,
                            child: Text('已加载媒体'),
                          ),
                        if (widget.sourcesStore != null &&
                            !isPixivLoginSite(_visiblePage))
                          const PopupMenuItem(
                            value: _BrowserAction.pixivLogin,
                            child: Text('登录 Pixiv'),
                          ),
                        if (widget.sourcesStore != null &&
                            (_visiblePage.host == 'www.pixiv.net' ||
                                _isXHost(_visiblePage.host)))
                          const PopupMenuItem(
                            value: _BrowserAction.sync,
                            child: Text('同步网页登录'),
                          ),
                      ],
                    ),
                ],
              ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeSemantics(
              excluding: _addressExpanded,
              child: Padding(
                // Keep native app bars and bottom safe areas clear of page content.
                padding: EdgeInsets.only(
                  top: useGlassTopBar ? 10 : 0,
                  bottom: bottomInset,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    InAppWebView(
                      initialUrlRequest: URLRequest(
                        url: WebUri(_initialPage.toString()),
                      ),
                      initialSettings: InAppWebViewSettings(
                        useShouldOverrideUrlLoading: true,
                        supportMultipleWindows: true,
                        javaScriptEnabled: true,
                        mediaPlaybackRequiresUserGesture: true,
                      ),
                      onWebViewCreated: (controller) {
                        if (mounted) {
                          _loadedMedia.invalidate();
                          setState(() => _webView = controller);
                        }
                      },
                      onLoadStart: (_, __) {
                        _loadedMedia.invalidate();
                        if (!mounted) return;
                        setState(() {
                          _loading = true;
                          _progress = 0;
                          _loadFailure = null;
                        });
                      },
                      onLoadStop: (controller, url) async {
                        if (mounted) {
                          setState(() {
                            _loading = false;
                            _progress = 1;
                          });
                        }
                        await _onPageLoaded(controller, url);
                      },
                      onProgressChanged: (_, progress) {
                        if (!mounted) return;
                        setState(() {
                          _loading = progress < 100;
                          _progress = progress / 100;
                        });
                      },
                      shouldOverrideUrlLoading: (_, action) =>
                          _shouldOverrideUrlLoading(action),
                      onCreateWindow: (controller, action) =>
                          _createWindow(controller, action),
                      onReceivedError: (_, request, error) {
                        if (request.isForMainFrame == true) {
                          _finishPendingPixivScan(null);
                          _handleMainFrameError(error);
                        }
                      },
                      onReceivedHttpError: (_, request, __) {
                        if (request.isForMainFrame == true) {
                          _finishPendingPixivScan(null);
                        }
                      },
                      onUpdateVisitedHistory: _onVisitedHistory,
                    ),
                    if (_loading && _progress > 0)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: LinearProgressIndicator(
                          value: _progress,
                          minHeight: 2,
                          color: channelAccent,
                          backgroundColor: channelAccent.withValues(
                            alpha: 0.16,
                          ),
                        ),
                      ),
                    if (_loadFailure case final message?)
                      _LoadFailureOverlay(
                        message: message,
                        onRetry: () {
                          setState(() => _loadFailure = null);
                          _webView?.reload();
                        },
                      ),
                  ],
                ),
              ),
            ),
            if (_addressExpanded) _expandedAddressPanel(context),
          ],
        ),
        floatingActionButton: _addressExpanded
            ? null
            : _scanAction(context, bottomInset),
      ),
    );
  }
}

class _PendingPixivScan {
  _PendingPixivScan({required this.from, required this.id});

  final Uri from;
  final String id;
  final completion = Completer<Uri?>();
}

bool _isPixivHost(String host) =>
    host == 'pixiv.net' || host.endsWith('.pixiv.net');

/// 只有 http / https 和空白页能在内置浏览器里打开。
bool _isWebUrl(WebUri url) {
  final scheme = url.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https' || scheme == 'about';
}

/// 加载失败的原因：固定文案，不包含网址或站点返回内容。
String _loadFailureReason(WebResourceError error) =>
    switch (error.type.toString()) {
      'HOST_LOOKUP' => '无法解析网站域名，请检查网络或代理设置。',
      'CANNOT_CONNECT_TO_HOST' => '无法连接到网站，请检查网络或代理设置。',
      'NOT_CONNECTED_TO_INTERNET' => '设备当前没有联网，请检查网络设置。',
      'TIMEOUT' => '网站响应超时，请稍后重试。',
      'PROXY_AUTHENTICATION' ||
      'VALID_PROXY_AUTHENTICATION_REQUIRED' => '代理需要认证，请检查代理设置。',
      'FAILED_SSL_HANDSHAKE' ||
      'SECURE_CONNECTION_FAILED' ||
      'SERVER_CERTIFICATE_HAS_BAD_DATE' ||
      'SERVER_CERTIFICATE_UNTRUSTED' ||
      'SERVER_CERTIFICATE_HAS_UNKNOWN_ROOT' ||
      'SERVER_CERTIFICATE_NOT_YET_VALID' => '安全连接建立失败，请检查网络或代理设置。',
      _ => '网页加载失败，请检查网络后重试。',
    };

/// 主帧加载失败时覆盖在网页上的提示，避免用户只看到 WebView 自带的错误页。
class _LoadFailureOverlay extends StatelessWidget {
  const _LoadFailureOverlay({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surface,
      child: ChannelEmptyCard(
        code: 'Web // ERROR',
        message: message,
        action: FilledButton.tonal(
          style: channelTonalButtonStyle(context),
          onPressed: onRetry,
          child: const Text('重试'),
        ),
      ),
    );
  }
}

bool _isXHost(String host) =>
    host == 'x.com' ||
    host.endsWith('.x.com') ||
    host == 'twitter.com' ||
    host.endsWith('.twitter.com');

class _SelectedMedia {
  const _SelectedMedia({required this.images, required this.videos});

  final List<ImageCandidate> images;
  final List<VideoCandidate> videos;

  bool get isEmpty => images.isEmpty && videos.isEmpty;
}

/// 扫描结果的勾选面板（同时支持视频和图片）。默认都不勾选，避免误存图标或广告图。
class _CandidateSheet extends StatefulWidget {
  const _CandidateSheet({
    required this.candidates,
    required this.videos,
    required this.pageUrl,
    required this.onPreviewVideo,
    this.onOpenedMedia,
  });

  final List<ImageCandidate> candidates;
  final List<VideoCandidate> videos;

  /// 生成缩略图请求头时参考的页面地址（按网页媒体隐私策略计算 Referer）。
  final Uri pageUrl;
  final ValueChanged<VideoCandidate> onPreviewVideo;
  final VoidCallback? onOpenedMedia;

  @override
  State<_CandidateSheet> createState() => _CandidateSheetState();
}

class _CandidateSheetState extends State<_CandidateSheet> {
  final Set<int> _checkedImages = {};
  final Set<int> _checkedVideos = {};

  int get _totalCount => widget.candidates.length + widget.videos.length;
  int get _checkedCount => _checkedImages.length + _checkedVideos.length;

  /// 48×48 缩略图：请求头与下载一致，加载失败时显示占位。
  Widget _thumbnail(ImageCandidate image) {
    final url = image.url.toString();
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox.square(
          dimension: 48,
          child: Image.network(
            url,
            headers: browserPreviewHeaders(
              mediaUrl: url,
              pageUrl: widget.pageUrl.toString(),
            ),
            fit: BoxFit.cover,
            // ListView 只构建可见行：滚动到哪才发起哪一张图的请求。
            loadingBuilder: (context, child, progress) =>
                progress == null ? child : const _ThumbnailPlaceholder(),
            errorBuilder: (_, __, ___) => const _ThumbnailPlaceholder(),
          ),
        ),
      ),
    );
  }

  void _toggleAll() {
    setState(() {
      if (_checkedCount == _totalCount) {
        _checkedImages.clear();
        _checkedVideos.clear();
      } else {
        _checkedImages.addAll(
          List.generate(widget.candidates.length, (i) => i),
        );
        _checkedVideos.addAll(List.generate(widget.videos.length, (i) => i));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final candidates = widget.candidates;
    final videos = widget.videos;
    final allChecked = _checkedCount == _totalCount;
    final headerTitle = videos.isEmpty
        ? '找到 ${candidates.length} 张图片'
        : candidates.isEmpty
        ? '找到 ${videos.length} 个视频'
        : '找到 $_totalCount 项媒体（${candidates.length} 图 · ${videos.length} 视频）';
    final saveLabel = videos.isEmpty
        ? '下载所选（$_checkedCount 张）'
        : '下载所选（$_checkedCount 项）';

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Column(
          children: [
            const ChannelSheetHandle(),
            ListTile(
              title: Text(headerTitle),
              trailing: TextButton(
                onPressed: _toggleAll,
                child: Text(allChecked ? '取消全选' : '全选'),
              ),
            ),
            if (widget.onOpenedMedia case final openMedia?)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextButton(
                    onPressed: openMedia,
                    child: const Text('已加载媒体'),
                  ),
                ),
              ),
            Expanded(
              child: ListView(
                children: [
                  for (var i = 0; i < videos.length; i++)
                    CheckboxListTile(
                      value: _checkedVideos.contains(i),
                      onChanged: (checked) {
                        setState(() {
                          if (checked == true) {
                            _checkedVideos.add(i);
                          } else {
                            _checkedVideos.remove(i);
                          }
                        });
                      },
                      secondary: IconButton(
                        tooltip: '在线预览',
                        icon: const Icon(Icons.play_circle_outline),
                        onPressed: () => widget.onPreviewVideo(videos[i]),
                      ),
                      title: Text('视频 ${i + 1}'),
                      subtitle: Text(_describeVideo(videos[i])),
                    ),
                  for (var i = 0; i < candidates.length; i++)
                    CheckboxListTile(
                      value: _checkedImages.contains(i),
                      onChanged: (checked) {
                        setState(() {
                          if (checked == true) {
                            _checkedImages.add(i);
                          } else {
                            _checkedImages.remove(i);
                          }
                        });
                      },
                      secondary: _thumbnail(candidates[i]),
                      title: Text('图片 ${i + 1}'),
                      subtitle: Text(_describe(candidates[i])),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                onPressed: _checkedCount == 0
                    ? null
                    : () {
                        final imgIdx = _checkedImages.toList()..sort();
                        final vidIdx = _checkedVideos.toList()..sort();
                        Navigator.of(context).pop(
                          _SelectedMedia(
                            images: [for (final i in imgIdx) candidates[i]],
                            videos: [for (final i in vidIdx) videos[i]],
                          ),
                        );
                      },
                child: Text(saveLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _describe(ImageCandidate image) {
  final size = image.width != null && image.height != null
      ? '${image.width}×${image.height} · '
      : '';
  return '$size${image.url.host}';
}

String _describeVideo(VideoCandidate video) {
  final size = video.width != null && video.height != null
      ? '${video.width}×${video.height} · '
      : '';
  final isHls = video.url.path.toLowerCase().endsWith('.m3u8');
  final kind = isHls ? 'HLS · ' : '';
  return '$size$kind${video.url.host}';
}

/// 缩略图加载中 / 加载失败时的占位块。
class _ThumbnailPlaceholder extends StatelessWidget {
  const _ThumbnailPlaceholder();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.onSurface.withValues(alpha: 0.06),
      child: Icon(
        Icons.image_outlined,
        size: 18,
        color: colors.onSurfaceVariant,
      ),
    );
  }
}
