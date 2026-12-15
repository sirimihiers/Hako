# Hako 构建、测试与打包规范

本文档覆盖本地开发、代码生成、自动化测试及 Android / iOS / Windows 各端构建与发布规范。

## 1. 开发环境要求

- **Flutter / Dart**：Flutter 稳定版（`pubspec.yaml` 要求 Dart SDK `^3.5.0`）；CI 固定使用 Flutter 3.50.1，建议本地复用同一版本。
- **Android**：Android SDK（`compileSdk = 37`）、Java 17（`JavaVersion.VERSION_17`）、AGP `9.3.1`、Kotlin `2.4.20`。
- **iOS**：macOS + Xcode（最低部署目标 `IPHONEOS_DEPLOYMENT_TARGET = 15.0`；iOS 26+ 特性需对应 SDK/模拟器验证）。
- **Windows**：Visual Studio（「使用 C++ 的桌面开发」工作负载，CMake `>= 3.14`，C++17）。

## 2. 日常开发与代码生成

```sh
flutter pub get --enforce-lockfile
```

### Drift 数据库代码生成
修改 `lib/features/saved/data/saved_database.dart` 的表结构或查询后，必须重新生成 `saved_database.g.dart`：

```sh
dart run build_runner build
```

若生成产物冲突，可执行：

```sh
dart run build_runner build --delete-conflicting-outputs
```

### 运行时注入参数（DeviantArt）
DeviantArt 适配器通过编译时常量 `--dart-define` 读取凭据，严禁写入源码或提交进仓库：

```sh
flutter run \
  --dart-define=DEVIANTART_CLIENT_ID=xxx \
  --dart-define=DEVIANTART_CLIENT_SECRET=yyy
```

未提供凭据时该来源报 `notConfigured`，不影响其他来源。

## 3. 静态检查与测试验收

### 3.1 提交前必跑检查
```sh
flutter analyze --no-pub --fatal-infos
flutter test --no-pub
git diff --check
make -n apk
```
- `flutter analyze` 使用根目录 `analysis_options.yaml`（基于 `package:flutter_lints/flutter_lints.yaml`，排除 `build/**`、`android/**`、`ios/**`、`windows/**`），必须保持 **0 issues**。
- `flutter test` 运行 `test/` 下全部单元测试与 Widget 测试（通过 `FakeInAppWebViewPlatform`、内存 Drift 数据库及依赖注入回调隔离原生层）。

自动化工作流与安全边界见 [AUTOMATION.md](AUTOMATION.md)：`ci.yml` 对 push、PR 与手动运行执行只读检查（`contents: read`），外部 Fork PR 使用普通 `pull_request` 且不引用 Secrets；`android-tag-build.yml` 仅响应 `android-v*` 标签，只构建与校验、不上传产物或创建 Release；`android-release.yml` 仅支持 `workflow_dispatch` 并受 `android-release` 环境保护审批；普通源码 `v*` 标签不会触发 Android 打包或发布。本地检查与托管 CI 结果应分别记录；公开仓库的托管运行与真实外部 Fork PR 结果需以 Actions 记录为准，未验证前不声称已通过。

联网检查独立于离线测试。运行 `flutter test tool/hanime_live_smoke_test.dart` 可请求公开目录及详情，检查内容规则和延迟解析。该检查不下载媒体，不能确认设备解码或原站 WebView 播放。

### 3.2 真机 / 模拟器集成测试（`integration_test/`）
仓库包含 5 个依赖真实原生后端的集成测试，需在已连接的模拟器或真机通过 `flutter test integration_test/<file>.dart -d <device>` 运行：
- `integration_test/liquid_glass_shell_test.dart`：验证 iOS 26+ 原生 `CNTabBar` 液态玻璃底栏、高度留白及低版本回退。
- `integration_test/browser_save_test.dart`：启动本地 HTTP 服务验证真实 `InAppWebView` 页面加载、扫描与入库。
- `integration_test/video_playback_test.dart`：启动本地测试视频服务验证真实 `media_kit`（libmpv）对直链 MP4 与 HLS `.m3u8` 的流式播放。
- `integration_test/hanime_playback_test.dart` 使用本地样片验证延迟解析、真实解码与无下载按钮；另需对真实站点和原站 WebView 手动验证。
- `integration_test/video_save_test.dart`：验证视频播放在线下载 HLS 拼接、写入收藏库及本地播放全链路。

另需在测试设备上分别检查 Pixiv/X 旧配置迁移、重启读取、单站清除、设备锁定时的错误提示，以及移动端任务切换器中的背景遮盖。仅使用隔离的测试账号，避免在日志或截图中保留凭据。Windows 需单独验证当前用户的 DPAPI 读取及下载目录回退。

### 3.3 验证边界

- 合成测试夹具、离线单元测试与真实站点/设备验收必须分开记录。
- 本源码快照不包含构建产物，也不在文档中宣称未执行的编译或真机测试已通过。
- 真实来源与在线搜索、Pixiv/X 登录会话、Hanime1 实站、WebView 和原生播放、官方嵌入、Android APK 安装升级及 Windows 导出仍待设备或网络验证。
- 任何发布前验收都应使用隔离设备与测试账号，保留用户数据，不把单测结果替代现网结论。

## 4. Android 构建与 Release 分架构打包

### 4.1 `Makefile` 打包入口（唯一推荐入口）

```sh
make apk            # 默认目标：按 ABI 分架构生成 3 个独立 Release APK
make apk-universal  # 仅需单包分发时使用：三套 ABI 打在同一 APK 中（约 3 倍体积）
make apk-preview    # 预览渠道，仍执行分架构与 ABI 校验
make release-check  # 检查版本、更新日志、静态检查和全套测试
```

产物输出目录：`build/app/outputs/flutter-apk/`：
- `app-arm64-v8a-release.apk`（现代真机首选）
- `app-armeabi-v7a-release.apk`
- `app-x86_64-release.apk`（模拟器）
- （仅 `make apk-universal`）`app-release.apk`

`make apk` 执行流程：
1. 清理 `build/app/outputs/flutter-apk/*.apk` 与 `.apk.sha1`；
2. 执行 `flutter build apk --release --split-per-abi`；
3. 使用 `unzip -Z1` 逐个校验每个 APK 的 `lib/*` 目录只包含其目标 ABI 的原生库；
4. 打印最终文件大小列表。

### 4.2 关键构建配置约束（`android/app/build.gradle.kts` & `android/gradle.properties`）
- **保留 `useLegacyPackaging = true`**：位于 `android.packaging.jniLibs`，让 `.so` 原生库按 deflate 压缩打包进 APK（APK 体积约减半，运行时正常加载 `media_kit` / Flutter 等原生库，不影响播放能力）。
- **保留 R8 与资源压缩**：不通过删除原生库或裁剪业务功能来换取体积。
- **`versionCode` 策略不可更改**：`defaultConfig.versionCode = flutter.versionCode`（来自 `pubspec.yaml` 的 `+build` 号）。分架构打包时 Flutter 自动叠加 ABI 偏移（`armeabi-v7a +1000`、`arm64-v8a +2000`、`x86_64 +4000`；`3` 为 x86 保留），通用包直接使用原 `versionCode`。从分架构包换装通用包会被系统视为降级，需先备份并核对签名。
- **AGP 9 兼容配置（`android/gradle.properties`）**：
  - `org.gradle.jvmargs=-Xmx8G -XX:MaxMetaspaceSize=4G -XX:ReservedCodeCacheSize=512m -XX:+HeapDumpOnOutOfMemoryError`
  - `android.newDsl=false`、`android.builtInKotlin=false`
  - `android.r8.proguardAndroidTxt.disallowed=false`（兼容仍引用 `proguard-android.txt` 的旧插件，如 `flutter_inappwebview_android 1.1.3`）
- **仓库镜像（`android/settings.gradle.kts` / `android/build.gradle.kts`）**：已配置阿里云 Maven 镜像优先，其次回退 Google / MavenCentral / GradlePluginPortal；子项目统一配置 `compileSdk = 37`。
- **签名配置**：未配置时继续使用 debug 签名；正式签名可由环境变量或 `android/key.properties` 提供，配置不完整时构建失败。证书不同无法覆盖安装，详见 [发布手册](RELEASE.md)。任何 keystore、密码与签名材料都不得入库。
- **禁止行为**：禁止修改本机 Flutter SDK 或全局 `~/.gradle` 配置来绕过项目构建问题；Debug 与 iOS 构建保持原样。

## 5. iOS 与 Windows 构建说明

### 5.1 iOS
- **包标识**：`PRODUCT_BUNDLE_IDENTIFIER = dev.hako.app`，用于本地构建、侧载或 TestFlight 自测。
- **原生配置**：`ios/Runner/Info.plist` 已配置 `CFBundleDisplayName = Hako` 与 `NSPhotoLibraryAddUsageDescription`（相册保存权限）；原生通道实现在 `ios/Runner/AppDelegate.swift`（`hako/local_media_export`、`hako/network_proxy` 与 `hako/source_sessions`）。
- **`media_kit` Git 依赖说明**：因 pub.dev 发布版的 `media_kit` iOS 原生库包停留在 2023 年、尚未适配 Flutter 3.44+，`pubspec.yaml` 中暂时固定指向 `media-kit/media-kit` 主分支提交 `16ea5564266ae7e6a53df62c6cff4ba69e9288d9`，并通过 `dependency_overrides` 统一。待上游正式发布兼容新版后再换回 pub.dev 版本号。
- 构建示例：
  ```sh
  flutter build ios --release --no-codesign   # 本地编译检查；真机签名由 Xcode 管理
  ```
- 未签名构建不等同于已交付 IPA；原生分发前需完成签名、设备与第三方许可核验。

### 5.2 Windows
- 产物可执行文件名为 `hako.exe`（见 `windows/CMakeLists.txt` 与 `windows/runner/Runner.rc`）。
- Windows 端未实现系统相册与系统代理原生通道：`LocalMediaExporter` 会自动回退写入系统下载目录，网络代理支持界面手动输入或直连。
- 构建命令：
  ```sh
  flutter build windows --release
  ```
- Windows 原生构建、启动、键鼠交互与下载目录回退仍需在 Windows 主机单独验证。

## 6. GitHub Actions 的视觉基线

发现页、收藏／本地搜索和频道基础组件的截图在本地仍逐像素比较。GitHub
macOS runner 与本地系统可能复现少量光栅化差异；仅三套用例在 GitHub macOS runner
使用有界容差（最多 48 个像素、不超过画面 0.02%、RGB 单通道差不超过 7、透明度一致），
尺寸、透明度或更大的色差仍失败。失败时 Actions 保留对照图，便于定位，不更新截图来掩盖失败。
基线更新必须展示前后差异并经过审查，不得通过增大容差或跳过断言伪造通过。

## 7. 原生分发待验证

- 当前公开版本仅发布源码，不包含 APK、IPA、Windows 可执行文件或预编译媒体二进制。
- 构建时会引入 `media_kit` 原生库以及平台依赖；实际二进制版本、构建选项、许可证与对应源码提供义务尚未逐项核对，且不得凭 Dart 缓存推断原生库许可。Android APK 清单另见 [NATIVE_APK_LICENSES.md](../NATIVE_APK_LICENSES.md)，源码依赖说明见 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)。
- 在完成原生许可清单、第三方声明、签名配置与隔离设备验收前，不发布安装包。
