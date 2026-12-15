import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../shared/webview_cookie_reset.dart';
import '../discover/data/pixiv_webview_fetcher.dart';
import '../discover/sources_store.dart';

class BrowserPrivacyResult {
  const BrowserPrivacyResult(this.success, this.message);

  final bool success;
  final String message;
}

/// Native operations are independent and scoped to Hako's WebView profiles.
/// No Hako library, files, or system-browser profiles are changed here.
class BrowserPrivacyActions {
  BrowserPrivacyActions({
    TargetPlatform? platform,
    bool? isWeb,
    Future<void> Function()? clearNativeCache,
    Future<bool> Function()? clearNativeCookies,
    Future<void> Function()? clearNativeStorage,
    Future<void> Function()? stopPixivWebView,
  })  : _platform = platform ?? defaultTargetPlatform,
        _isWeb = isWeb ?? kIsWeb,
        _clearNativeCache = clearNativeCache ?? _dropCache,
        _clearNativeCookies = clearNativeCookies ?? _dropCookies,
        _clearNativeStorage = clearNativeStorage,
        _stopPixivWebView = stopPixivWebView ?? _stopHeadlessPixiv;

  final TargetPlatform _platform;
  final bool _isWeb;
  final Future<void> Function() _clearNativeCache;
  final Future<bool> Function() _clearNativeCookies;
  final Future<void> Function()? _clearNativeStorage;
  final Future<void> Function() _stopPixivWebView;

  bool get _usesAppleWebKit =>
      _platform == TargetPlatform.iOS || _platform == TargetPlatform.macOS;

  // In the pinned plugin the Windows controller has a Dart cache method,
  // but the corresponding native static channel does not implement it.
  bool get supportsCache =>
      !_isWeb && (_platform == TargetPlatform.android || _usesAppleWebKit);
  bool get supportsCookies =>
      !_isWeb &&
      (_platform == TargetPlatform.android ||
          _usesAppleWebKit ||
          _platform == TargetPlatform.windows);
  bool get supportsWebsiteStorage => supportsCache;

  Future<BrowserPrivacyResult> clearCache() async {
    if (!supportsCache) {
      return const BrowserPrivacyResult(false, '当前平台不支持清除内置网页缓存。');
    }
    try {
      await _clearNativeCache();
      return const BrowserPrivacyResult(true, '已清除内置网页缓存。');
    } catch (_) {
      return const BrowserPrivacyResult(false, '未能清除内置网页缓存，请重试。');
    }
  }

  Future<BrowserPrivacyResult> clearCookies(SourcesStore store) async {
    if (!supportsCookies) {
      return const BrowserPrivacyResult(false, '当前平台不支持清除内置网页 Cookie。');
    }
    if (!WebViewCookieReset.tryBegin()) {
      return const BrowserPrivacyResult(false, '正在清除 Cookie，请稍候。');
    }
    try {
      var appCleared = false;
      var stopped = false;
      var nativeCleared = false;
      var deletionUnconfirmed = false;

      // Revoke both generations as the same store operation. In-flight
      // BrowserPage synchronizations holding the previous generations lose.
      try {
        await store.clearAllSessions();
        appCleared = store.sessionStorageError == null &&
            store.prefs.pixivCookie.isEmpty &&
            store.prefs.xCookie.isEmpty;
      } catch (_) {
        // Report partial results without exposing storage paths or cookies.
      }
      try {
        await _stopPixivWebView();
        stopped = true;
      } catch (_) {
        // Still attempt native deletion even if closing the adapter failed.
      }
      try {
        nativeCleared = await _clearNativeCookies();
        // Android reports whether any Cookie was removed, not whether this
        // app profile is now empty. A false result may mean there was none.
        deletionUnconfirmed =
            _platform == TargetPlatform.android && !nativeCleared;
      } catch (_) {
        // A plugin error is not an empty WebView profile.
      }
      if (appCleared && nativeCleared && stopped) {
        return const BrowserPrivacyResult(
            true, '已清除内置网页 Cookie 和同步到 Hako 的登录态。');
      }
      return BrowserPrivacyResult(
          false,
          [
            if (deletionUnconfirmed) '没有可删除的 Cookie，或系统未确认清除。',
            if (!nativeCleared && !deletionUnconfirmed) '未能确认内置网页 Cookie 已清除。',
            if (nativeCleared && !stopped) '网页会话仍可能在运行，请重试。',
            if (!appCleared) '未能清除 Hako 保存的 Pixiv / X 登录态，请重试。',
            if (appCleared) 'Hako 保存的 Pixiv / X 登录态已清除。',
          ].join());
    } finally {
      WebViewCookieReset.end();
    }
  }

  Future<BrowserPrivacyResult> clearWebsiteStorage() async {
    if (!supportsWebsiteStorage) {
      return const BrowserPrivacyResult(false, '当前平台不支持清除内置网页存储。');
    }
    try {
      await (_clearNativeStorage ?? _dropWebsiteStorage)();
      return const BrowserPrivacyResult(true, '已清除内置网页存储。');
    } catch (_) {
      return const BrowserPrivacyResult(false, '未能清除内置网页存储，请重试。');
    }
  }

  static Future<void> _dropCache() =>
      InAppWebViewController.clearAllCache(includeDiskFiles: true);

  static Future<bool> _dropCookies() =>
      CookieManager.instance().deleteAllCookies();

  static Future<void> _stopHeadlessPixiv() =>
      PixivWebViewSession.instance.dispose();

  Future<void> _dropWebsiteStorage() {
    final storage = WebStorageManager.instance();
    if (_platform == TargetPlatform.android) return storage.deleteAllData();
    return storage.removeDataModifiedSince(
      dataTypes: {
        WebsiteDataType.WKWebsiteDataTypeLocalStorage,
        WebsiteDataType.WKWebsiteDataTypeSessionStorage,
        WebsiteDataType.WKWebsiteDataTypeIndexedDBDatabases,
        WebsiteDataType.WKWebsiteDataTypeWebSQLDatabases,
      },
      date: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}
