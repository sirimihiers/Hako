/// Coordinates cookie reset with asynchronous WebView reads. This is a
/// transient process flag, not a setting or a place to store credentials.
abstract final class WebViewCookieReset {
  static bool _inProgress = false;
  static bool get inProgress => _inProgress;

  static bool tryBegin() {
    if (_inProgress) return false;
    _inProgress = true;
    return true;
  }

  static void end() => _inProgress = false;
}
