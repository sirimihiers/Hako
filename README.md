<p align="center">
  <img src="docs/images/banner.svg" width="100%" alt="Hako · 白发龙娘在星空下展示两张山景插画">
</p>

<p align="center"><strong>跨站看图与视频，收藏留在本机。</strong></p>

<p align="center">
  <a href="https://github.com/sirimihiers/Hako/releases/tag/v0.4.0-beta.1"><img src="https://img.shields.io/badge/Preview-v0.4.0--beta.1-108579" alt="下载 v0.4.0-beta.1 预览版"></a>
  <a href="#下载"><img src="https://img.shields.io/badge/Android-7%2B-147568" alt="Android 7.0+"></a>
  <a href="#下载"><img src="https://img.shields.io/badge/iOS-15%2B-465875" alt="iOS 15.0+"></a>
</p>

## 下载

[**v0.4.0-beta.1**](https://github.com/sirimihiers/Hako/releases/tag/v0.4.0-beta.1) · [SHA-256](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/SHA256SUMS.txt)

| 平台 | 安装包 |
| --- | --- |
| Android（主流手机） | **[ARM64 APK](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/app-arm64-v8a-release.apk)** |
| Android（32 位 ARM） | [ARMv7 APK](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/app-armeabi-v7a-release.apk) |
| Android（x86_64 / 模拟器） | [x86_64 APK](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/app-x86_64-release.apk) |
| iOS / iPadOS 15+ | **[未签名 IPA](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-0.4.0-beta.1-ios-arm64-unsigned.ipa)** |

- Android 正式签名包不能直接覆盖调试版，升级前请先在 **设置 → 本地备份** 导出 `.hakobak`。
- iOS 包需自签（含内嵌框架）；Windows 请按 [构建说明](docs/BUILD.md) 从源码编译。

## 来源

外部来源默认关闭，在 **设置 → 发现页订阅源** 按需开启。详见 [数据源说明](docs/SOURCES.md)。

| 来源 | 说明 |
| --- | --- |
| Pixiv | 网页登录后查看关注动态、推荐、榜单、搜索与作者页 |
| Danbooru | 最新、标签搜索、排序、日/周/月榜与合规视频下载 |
| Yande.re / Konachan / Sakugabooru | 最新、近 24 小时热门与日/周/月榜 |
| 自定义 Booru / `.hakosource` | 支持 Moebooru、Danbooru、Gelbooru 及本地来源插件 |
| Bluesky / X / DeviantArt | 画师订阅与公开单帖预览（DeviantArt 需构建期注入凭据） |
| Hanime1 | 实验性，默认关闭，仅在线观看 |

## 开发与打包

环境要求：Flutter 3.50.1 · Java 17 · Android compileSdk 37。

```sh
flutter pub get --enforce-lockfile
flutter run                              # 运行应用
make check                               # 静态检查、全量测试与打包校验
dart run tool/source_kit.dart test       # 离线回放站点适配样本
make apk                                 # 生成并校验分架构 Release APK
```

离线组件预览：`flutter run --debug -t lib/dev/component_lab/main.dart`。本地密钥钩子：`git config core.hooksPath .githooks`。

## 文档与反馈

[架构](docs/ARCHITECTURE.md) · [设计系统](docs/DESIGN_SYSTEM.md) · [构建](docs/BUILD.md) · [发布](docs/RELEASE.md) · [隐私](PRIVACY.md) · [更新日志](CHANGELOG.md) · [贡献指南](CONTRIBUTING.md) · [Issues](https://github.com/sirimihiers/Hako/issues) · [安全策略](SECURITY.md)

## 许可

[GPL-3.0-only](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md) · [原生库核查清单](NATIVE_APK_LICENSES.md)

- Android：[原生许可](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-Android-0.4.0-beta.1-licenses.zip) · [第三方源码](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-Android-0.4.0-beta.1-ThirdParty-Sources.tar.gz)
- iOS：[原生许可](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-0.4.0-beta.1-ios-native-licenses.tar.gz) · [第三方源码](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-0.4.0-beta.1-ios-native-sources.tar.gz)

Copyright © 2026 sirimihiers
