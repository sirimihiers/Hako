# Hako 构建、测试与打包规范

本文档覆盖本地开发、代码生成、自动化测试及 Android / iOS / Windows 各端构建与发布规范。

## 1. 开发环境要求

- **Flutter / Dart**：Flutter 稳定版（`pubspec.yaml` 要求 Dart SDK `^3.5.0`）。
- **Android**：Android SDK（`compileSdk = 37`）、Java 17（`JavaVersion.VERSION_17`）、AGP `9.3.1`、Kotlin `2.4.20`。
- **iOS**：macOS + Xcode（最低部署目标 `IPHONEOS_DEPLOYMENT_TARGET = 15.0`；iOS 26+ 特性需对应 SDK/模拟器验证）。
- **Windows**：Visual Studio（「使用 C++ 的桌面开发」工作负载，CMake `>= 3.14`，C++17）。

## 2. 日常开发与代码生成

```sh
flutter pub get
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

## 3. 静态检查与测试验收

### 3.1 提交前必跑检查
```sh
flutter analyze
flutter test
```
- `flutter analyze` 使用根目录 `analysis_options.yaml`（基于 `package:flutter_lints/flutter_lints.yaml`，排除 `build/**`、`android/**`、`ios/**`、`windows/**`），必须保持 **0 issues**。
- `flutter test` 运行 `test/` 下全部单元测试与 Widget 测试（通过 `FakeInAppWebViewPlatform`、内存 Drift 数据库及依赖注入回调隔离原生层）。

持续集成配置位于 `.github/workflows/ci.yml`。推送和同仓库拉取请求在 macOS 上使用固定的 Flutter 3.50.1，执行 `flutter pub get --enforce-lockfile`、`flutter analyze --no-pub --fatal-infos`、`flutter test --no-pub` 和 `make -n apk`。最后一步只检查打包命令。验证实际 APK 中的原生库仍需执行 `make apk`。

联网检查独立于离线测试。运行 `flutter test tool/hanime_live_smoke_test.dart` 可请求公开目录及详情，检查内容规则和延迟解析。该检查不下载媒体，不能确认设备解码或原站 WebView 播放。

### 3.2 真机 / 模拟器集成测试（`integration_test/`）
以下集成测试依赖真实原生后端，需在已连接的模拟器或真机通过 `flutter test integration_test/<file>.dart` 运行：
- `integration_test/liquid_glass_shell_test.dart`：验证 iOS 26+ 原生 `CNTabBar` 液态玻璃底栏、高度留白及低版本回退。
- `integration_test/browser_save_test.dart`：启动本地 HTTP 服务验证真实 `InAppWebView` 页面加载、扫描与入库。
- `integration_test/video_playback_test.dart`：启动本地测试视频服务验证真实 `media_kit`（libmpv）对直链 MP4 与 HLS `.m3u8` 的流式播放。
- `integration_test/hanime_playback_test.dart` 使用本地样片验证延迟解析、真实解码与无下载按钮。运行 `flutter test integration_test/hanime_playback_test.dart -d <device>`。另需对真实站点和原站 WebView 手动验证。
- `integration_test/video_save_test.dart`：验证视频播放在线下载 HLS 拼接、写入收藏库及本地播放全链路。
- `integration_test/plugin_local_save_test.dart` 使用合成插件数据、独立临时库和真实播放器，核对所选原图、视频队列及停用插件后的本地播放。运行 `flutter test --no-pub integration_test/plugin_local_save_test.dart -d <device>`。默认不写系统相册。仅在需要验证相册写入时添加 `--dart-define=HAKO_TEST_PHOTOS=true`，会在测试设备相册中生成一张测试 PNG。

另需在测试设备上分别检查 Pixiv/X 旧配置迁移、重启读取、单站清除、设备锁定时的错误提示，以及移动端任务切换器中的背景遮盖。仅使用隔离的测试账号，避免在日志或截图中保留凭据。Windows 需单独验证当前用户的 DPAPI 读取及下载目录回退。

### 3.3 2026-12-12 复核结果

| 命令或检查 | 主工作区结果 |
| --- | --- |
| Hanime1 离线专项 | 48 项通过。核心测试入口位于 `test/features/discover/hanime_source_test.dart`、`test/features/discover/hanime_ui_test.dart`、`test/features/video/hanime_playback_test.dart` 和 `test/features/video/hanime_native_playback_test.dart`。 |
| `flutter analyze --no-pub` | 无问题。 |
| `git diff --check` | 通过。另行检查的相关未跟踪 Hanime 文件也没有空白问题。 |
| `flutter test --no-pub` | 未完成。`test/shell/app_privacy_cover_test.dart` 的 Android 和 iOS 变体各失败 1 项，均在第 38 行发现应用进入 `inactive` 后仍能找到「测试输入」语义节点。随后在 `test/features/settings/settings_page_test.dart` 的「本地收藏库入口显示只读文件检查结果」长时间停滞，运行被中止。 |
| `flutter devices` | 仅列出 macOS desktop 和 Chrome，当前没有可直接验收的 iPhone、Android 或 Windows 设备。 |

真实来源与在线搜索、Pixiv/X 登录会话、Hanime1 实站、WebView 和原生播放、官方嵌入、Android APK 安装升级及 Windows 导出仍待设备或网络验证。较早的组件化全套测试与 iOS 模拟器结果见[组件化 M1 历史记录](UI_COMPONENT_M1.md)。设备与网络验收需按发布目标单独复核。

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
- **`versionCode` 策略不可更改**：`defaultConfig.versionCode = flutter.versionCode`（来自 `pubspec.yaml` 的 `+build` 号）。分架构打包时 Flutter 自动叠加 ABI 偏移（`armeabi-v7a +1000`、`arm64-v8a +2000`、`x86_64 +4000`；`3` 为 x86 保留），通用包直接使用原 `versionCode`。从分架构包换装通用包会被系统视为降级，需先卸载旧包。
- **AGP 9 兼容配置（`android/gradle.properties`）**：
  - `org.gradle.jvmargs=-Xmx8G -XX:MaxMetaspaceSize=4G -XX:ReservedCodeCacheSize=512m -XX:+HeapDumpOnOutOfMemoryError`
  - `android.newDsl=false`、`android.builtInKotlin=false`
  - `android.r8.proguardAndroidTxt.disallowed=false`（兼容仍引用 `proguard-android.txt` 的旧插件，如 `flutter_inappwebview_android 1.1.3`）
- **仓库镜像（`android/settings.gradle.kts` / `android/build.gradle.kts`）**：已配置阿里云 Maven 镜像优先，其次回退 Google / MavenCentral / GradlePluginPortal；子项目统一配置 `compileSdk = 37`。
- **签名配置**：未配置时继续使用 debug 签名；正式签名可由环境变量或 `android/key.properties` 提供，配置不完整时构建失败。证书不同无法覆盖安装，详见 [发布手册](RELEASE.md)。
- **禁止行为**：禁止修改本机 Flutter SDK 或全局 `~/.gradle` 配置来绕过项目构建问题；Debug 与 iOS 构建保持原样。

## 5. iOS 与 Windows 构建说明

### 5.1 iOS
- **包标识与定位**：`PRODUCT_BUNDLE_IDENTIFIER = dev.hako.app`，仅用于侧载或 TestFlight 自用，不上架 App Store。
- **原生配置**：`ios/Runner/Info.plist` 已配置 `CFBundleDisplayName = Hako` 与 `NSPhotoLibraryAddUsageDescription`（相册保存权限）；原生通道实现在 `ios/Runner/AppDelegate.swift`（`hako/local_media_export`、`hako/network_proxy` 与 `hako/source_sessions`）。
- **`media_kit` Git 依赖说明**：因 pub.dev 发布版的 `media_kit` iOS 原生库包停留在 2023 年、尚未适配 Flutter 3.44+，`pubspec.yaml` 中暂时固定指向 `media-kit/media-kit` 主分支提交 `16ea5564266ae7e6a53df62c6cff4ba69e9288d9`，并通过 `dependency_overrides` 统一。待上游正式发布兼容新版后再换回 pub.dev 版本号。
- 构建示例：
  ```sh
  flutter build ios --release --no-codesign   # 本地编译检查；真机签名由 Xcode 管理
  ```

### 5.2 Windows
- 产物可执行文件名为 `hako.exe`（见 `windows/CMakeLists.txt` 与 `windows/runner/Runner.rc`）。
- Windows 端未实现系统相册与系统代理原生通道：`LocalMediaExporter` 会自动回退写入系统下载目录，网络代理支持界面手动输入或直连。
- 构建命令：
  ```sh
  flutter build windows --release
  ```

### GitHub Actions 的视觉基线

发现页、收藏／本地搜索和频道基础组件的截图在本地仍逐像素比较。GitHub
macOS runner 与本地系统复现出少数光栅化差异（7 张截图各差 4～47
像素，每个 RGB 通道最多差 7/255）。仅这三套用例在 GitHub macOS runner
允许最多 48 个像素且不超过画面 0.02% 的差异，尺寸、透明度或更大的色差
仍失败。失败时 Actions 保留对照图，便于定位，不更新截图来掩盖失败。
