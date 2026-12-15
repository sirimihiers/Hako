import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';

/// 单元测试里没有原生 WebView，所以用一个空白占位替换原生层。
///
/// 只让界面树能正常构建，用来测试页面切换等界面逻辑。
/// 网页的真实渲染、扫描和保存，要在真机上验证。
class FakeInAppWebViewPlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) {
    return _BlankWebViewWidget(params);
  }
}

class _BlankWebViewWidget extends PlatformInAppWebViewWidget {
  _BlankWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) {
    throw UnimplementedError('测试里没有原生 WebView，不应该取到控制器。');
  }

  @override
  void dispose() {}
}
