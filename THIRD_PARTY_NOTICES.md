# 第三方依赖与素材说明

本文件由项目在 `0.4.0-beta.1+3` 源码快照上根据 `pubspec.lock`、`ios/Podfile.lock`、`ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` 及本地依赖缓存中的 `LICENSE` 文件整理，仅用于记录源码依赖的许可线索。项目自身源码以 **GPL-3.0-only** 发布，见 [LICENSE](LICENSE)；第三方组件继续适用其各自许可证，不因本项目的 GPL 声明而改变。原生 APK 许可另见 [NATIVE_APK_LICENSES.md](NATIVE_APK_LICENSES.md)，当前待验证。

> 本文件不是法律意见。公开发布二进制安装包前，必须按实际构建产物重新核对许可证文本、版权声明与源码提供义务。

## 直接依赖（Dart / Flutter）

以下许可证来自各包随附的 `LICENSE` 文件，仅用于源码依赖清点；**不能据此推断构建产物中的原生库许可**。

当前源码为离线适配工具直接引用 `meta`，沿用预览版锁定的 1.19.0。下表按当前依赖关系归类。

| 组件 | 版本 | 来源 | 许可证 |
| --- | --- | --- | --- |
| `build_runner` | 2.17.1 | pub.dev | BSD |
| `cronet_http` | 1.10.3 | pub.dev | BSD |
| `crypto` | 3.0.8 | pub.dev | BSD |
| `cupertino_native_better` | 2.20.1 | pub.dev | MIT |
| `drift` | 2.35.4 | pub.dev | MIT |
| `drift_dev` | 2.35.3 | pub.dev | MIT |
| `flutter` | 0.0.0 | Flutter SDK | BSD |
| `flutter_inappwebview` | 6.1.5 | pub.dev | Apache-2.0 |
| `flutter_lints` | 6.0.0 | pub.dev | BSD |
| `flutter_test` | 0.0.0 | Flutter SDK | Flutter SDK（BSD-3-Clause 及第三方通知） |
| `html` | 0.15.8 | pub.dev | MIT |
| `http` | 1.6.0 | pub.dev | BSD |
| `integration_test` | 0.0.0 | Flutter SDK | Flutter SDK（BSD-3-Clause 及第三方通知） |
| `material_ui` | 1.13.0 | pub.dev | BSD |
| `media_kit` | 1.2.6 | Git 固定提交 | MIT |
| `media_kit_libs_android_video` | 1.3.8 | Git 固定提交 | MIT（仅包内文件；原生库另列待核实） |
| `media_kit_libs_ios_video` | 1.1.5 | Git 固定提交 | MIT（仅包内文件；原生库另列待核实） |
| `media_kit_libs_windows_video` | 1.0.12 | Git 固定提交 | MIT（仅包内文件；原生库另列待核实） |
| `media_kit_video` | 2.0.1 | Git 固定提交 | MIT |
| `meta` | 1.19.0 | pub.dev | BSD |
| `package_info_plus` | 10.2.2 | pub.dev | BSD |
| `path` | 1.9.1 | pub.dev | BSD |
| `path_provider` | 2.1.6 | pub.dev | BSD |

`media_kit`、`media_kit_video`、`media_kit_libs_android_video`、`media_kit_libs_ios_video`、`media_kit_libs_windows_video` 固定自 `https://github.com/media-kit/media-kit.git` 提交 `16ea5564266ae7e6a53df62c6cff4ba69e9288d9`，对应包内 `LICENSE` 为 MIT。该 MIT 声明仅对应固定提交包内的代码与构建文件，**不能用于推断**构建阶段引入的原生媒体库许可；原生 APK 许可另见 [NATIVE_APK_LICENSES.md](NATIVE_APK_LICENSES.md)。

## 间接依赖（`pubspec.lock` 全量）

| 组件 | 版本 | 许可证 |
| --- | --- | --- |
| `_fe_analyzer_shared` | 111.0.0 | BSD |
| `analyzer` | 14.7.0 | BSD |
| `archive` | 4.7.1 | MIT |
| `args` | 2.7.0 | BSD |
| `async` | 2.13.1 | BSD |
| `boolean_selector` | 2.1.2 | BSD |
| `build` | 5.0.0 | BSD |
| `build_config` | 1.4.0 | BSD |
| `build_daemon` | 4.1.7 | BSD |
| `built_collection` | 6.0.0 | BSD |
| `built_value` | 8.13.1 | BSD |
| `characters` | 1.4.1 | BSD |
| `charcode` | 1.4.0 | BSD |
| `checked_yaml` | 2.0.4 | BSD |
| `cli_util` | 0.6.2 | BSD |
| `clock` | 1.1.3 | Apache-2.0 |
| `code_assets` | 2.2.0 | BSD |
| `collection` | 1.19.1 | BSD |
| `convert` | 3.1.2 | BSD |
| `csslib` | 1.0.2 | BSD |
| `cupertino_ui` | 1.1.8 | BSD |
| `dart_style` | 3.1.14 | BSD |
| `dbus` | 0.8.1 | MPL-2.0 |
| `fake_async` | 1.3.3 | Apache-2.0 |
| `ffi` | 2.2.0 | BSD |
| `ffi_leak_tracker` | 0.1.2 | BSD |
| `file` | 7.0.1 | BSD |
| `fixnum` | 1.1.1 | BSD |
| `flutter_driver` | 0.0.0 | Flutter SDK（BSD-3-Clause 及第三方通知） |
| `flutter_inappwebview_android` | 1.1.3 | Apache-2.0 |
| `flutter_inappwebview_internal_annotations` | 1.3.0 | Apache-2.0 |
| `flutter_inappwebview_ios` | 1.1.2 | Apache-2.0 |
| `flutter_inappwebview_macos` | 1.1.2 | Apache-2.0 |
| `flutter_inappwebview_platform_interface` | 1.3.0+1 | Apache-2.0 |
| `flutter_inappwebview_web` | 1.1.2 | Apache-2.0 |
| `flutter_inappwebview_windows` | 0.6.0 | Apache-2.0 |
| `flutter_localizations` | 0.0.0 | Flutter SDK（BSD-3-Clause 及第三方通知） |
| `flutter_web_plugins` | 0.0.0 | Flutter SDK（BSD-3-Clause 及第三方通知） |
| `fuchsia_remote_debug_protocol` | 0.0.0 | Flutter SDK（BSD-3-Clause 及第三方通知） |
| `glob` | 2.2.0 | BSD |
| `graphs` | 2.3.2 | BSD |
| `hooks` | 2.2.0 | BSD |
| `http_multi_server` | 3.2.3 | BSD |
| `http_parser` | 4.1.2 | BSD |
| `http_profile` | 0.1.0 | BSD |
| `image` | 4.13.1 | MIT |
| `intl` | 0.20.3 | BSD |
| `io` | 1.1.0 | BSD |
| `jni` | 1.2.1 | BSD |
| `jni_flutter` | 1.1.0 | BSD |
| `jni_util` | 1.0.0 | BSD |
| `json_annotation` | 4.12.0 | BSD |
| `leak_tracker` | 11.0.2 | BSD |
| `leak_tracker_flutter_testing` | 3.0.10 | BSD |
| `leak_tracker_testing` | 3.0.2 | BSD |
| `lints` | 6.1.0 | BSD |
| `listen` | 1.0.1 | BSD |
| `logging` | 1.3.0 | BSD |
| `matcher` | 0.12.20 | BSD |
| `material_color_utilities` | 0.13.0 | Apache-2.0 |
| `mime` | 2.1.0 | BSD |
| `native_toolchain_c` | 0.19.6 | BSD |
| `objective_c` | 9.6.4 | BSD |
| `package_config` | 3.0.0 | BSD |
| `package_info_plus_platform_interface` | 4.1.0 | BSD |
| `path_provider_android` | 2.3.1 | BSD |
| `path_provider_foundation` | 2.6.0 | BSD |
| `path_provider_linux` | 2.2.2 | BSD |
| `path_provider_platform_interface` | 2.1.3 | BSD |
| `path_provider_windows` | 2.3.0 | BSD |
| `petitparser` | 7.3.0 | MIT |
| `platform` | 3.2.0 | BSD |
| `plugin_platform_interface` | 2.1.8 | BSD |
| `pool` | 1.5.3 | BSD |
| `posix` | 6.5.4 | MIT |
| `process` | 5.0.6 | BSD |
| `pub_semver` | 2.2.1 | BSD |
| `pubspec_parse` | 1.7.0 | BSD |
| `recase` | 4.1.0 | BSD |
| `record_use` | 1.1.1 | BSD |
| `safe_local_storage` | 2.0.7 | MIT |
| `shelf` | 1.4.3 | BSD |
| `shelf_web_socket` | 3.0.0 | BSD |
| `sky_engine` | 0.0.0 | MIT |
| `source_gen` | 4.3.1 | BSD |
| `source_span` | 1.10.2 | BSD |
| `sqlite3` | 3.9.3 | MIT |
| `sqlparser` | 0.45.1 | MIT |
| `stack_trace` | 1.12.2 | BSD |
| `stream_channel` | 2.1.4 | BSD |
| `stream_transform` | 2.1.2 | BSD |
| `string_scanner` | 1.4.1 | BSD |
| `sync_http` | 0.3.2 | BSD |
| `synchronized` | 3.6.1+2 | MIT |
| `term_glyph` | 1.2.2 | BSD |
| `test_api` | 0.7.14 | BSD |
| `typed_data` | 1.4.0 | BSD |
| `universal_platform` | 1.1.0 | MIT |
| `uri_parser` | 3.0.2 | MIT |
| `uuid` | 4.6.0 | MIT |
| `vector_math` | 2.4.4 | BSD |
| `vm_service` | 15.4.0 | BSD |
| `wakelock_plus` | 1.8.2 | BSD |
| `wakelock_plus_platform_interface` | 1.7.0 | BSD |
| `watcher` | 1.2.1 | BSD |
| `web` | 1.1.2 | BSD |
| `web_socket` | 1.0.1 | BSD |
| `web_socket_channel` | 3.0.3 | BSD |
| `webdriver` | 3.2.0 | Apache-2.0 |
| `win32` | 6.4.0 | BSD |
| `xdg_directories` | 1.1.0 | BSD |
| `xml` | 7.2.0 | MIT |
| `yaml` | 3.1.4 | MIT |
| `yaml_edit` | 2.2.4 | BSD |

说明：`flutter`、`flutter_test`、`flutter_localizations`、`flutter_web_plugins`、`flutter_driver`、`fuchsia_remote_debug_protocol`、`integration_test` 来自 Flutter SDK；Flutter SDK 根目录 `LICENSE` 为 BSD-3-Clause 风格声明并附带其第三方组件通知。

## 原生与平台依赖（构建时获取，不在源码树中）

- **iOS CocoaPods**（`ios/Podfile.lock`）：`Flutter`、`flutter_inappwebview_ios`、`OrderedSet 6.0.3`。本地 CocoaPods 缓存只看到 `OrderedSet 6.0.3` 的 podspec 声明了 `LICENSE` 文件，未在本地核实其全文；`Flutter`、`flutter_inappwebview_ios` 的许可也未逐一核实全文。源码快照不包含 `Pods/`，正式分发前需按实际 Pod 源码核对。
- **iOS Swift Package**（`Package.resolved`）：`CocoaLumberjack 3.9.1`、`SVGKit 3.0.2`、`swift-log 1.17.2`。源码快照不包含这些包，本地未缓存其源码与许可证全文；正式分发前按各上游仓库随包文本核对。
- **Android / Gradle**：Android Gradle Plugin `9.3.1`、Kotlin `2.4.20`、Gradle Wrapper（版本见 `android/gradle/wrapper/gradle-wrapper.properties`）及 Flutter 插件生态；构建时从 Maven 仓库获取，源码快照不包含其二进制，其许可证未在源码快照中逐一核实。
- **Windows / CMake**：Flutter Windows 嵌入层与插件（见 `windows/flutter/generated_plugins.cmake`）；构建时由 Flutter 工具链引入，源码快照不包含其二进制与许可证全文。

### 原生媒体栈与原生 APK（另列，待验证）

- 源码快照不包含 APK、IPA、Windows 可执行文件或任何预编译媒体库，未执行 Android 打包构建。
- `media_kit_libs_*` 包内 `LICENSE` 为 MIT 仅覆盖该包仓库内代码与构建文件，**不能推断**构建阶段引入的 libmpv、FFmpeg 或其他原生库的许可证。
- Android APK 的原生库许可清单、对应源码/构建说明与核查步骤单独记录在 [NATIVE_APK_LICENSES.md](NATIVE_APK_LICENSES.md)，当前未完成；iOS/Windows 原生分发同样待核实。完成前不发布任何安装包。

## 项目素材与测试数据

| 对象 | 位置 | 来源与说明 |
| --- | --- | --- |
| Hako 应用图标 | `assets/icon/hako_icon.png` 及 `android/`、`ios/`、`windows/` 各平台图标版本 | 维护者提供的 Gemini 生成图标（AI 辅助生成），用于应用与各平台图标资源；PNG 无 EXIF 或文本块元数据。随项目以 GPL-3.0-only 发布；不宣称原创权。 |
| 跨语种标签同义词表 | `lib/features/discover/data/tag_synonyms.dart` | 维护者提供的项目内容（AI 辅助生成，具体工具与范围未逐一确认）；随项目以 GPL-3.0-only 发布。仓库内未附外部词表来源或许可声明。 |
| 测试截图基线 | `test/**/goldens/*.png` | 测试代码使用固定合成样例渲染；PNG 无 EXIF 或文本块元数据。 |
| 来源规则与解析样本 | `sources/*/fixtures/`、`sources/*/cases.json` | 项目内编写的合成 JSON、HTML 与预期结果。公开字段说明见 [Source Kit](sources/README.md)，不包含站点原始响应或用户媒体。 |
| 集成测试视频/图片夹具 | `integration_test/support/video_fixtures.dart`、`test/fixtures/bluesky_author_feed.json` | `video_fixtures.dart` 内嵌 base64 视频/图片，源码注释记录由 ffmpeg `testsrc` 生成；JSON 使用虚构域名与示例画师。 |

卡片底栏的来源标识以项目内编写的单色 SVG 源文件 `assets/images/source_emblem.svg` 为设计源，与 `MediaSourceBadge`（`MediaSourceBadgeGeometry`）使用相同几何参数；运行时由原生 Flutter `CustomPainter` 绘制，不加载或解析 SVG，不引入新依赖。仓库内不包含第三方游戏截图、第三方徽标或未授权媒体文件。项目其他部分内容可能使用 AI 辅助生成，具体工具与范围未逐一确认。若后续贡献引入第三方素材，必须在 PR 中注明来源与许可证，并在本文件补充署名。

## 许可证全文位置

- 项目许可证：`LICENSE`（GNU General Public License v3.0 only 标准全文）。
- 第三方 Dart 包许可证：随各包发布，安装依赖后可在 pub 缓存对应包目录的 `LICENSE` 查看。
- 原生依赖许可证：见各上游仓库与未来实际构建产物的许可清单；Android APK 单独见 [NATIVE_APK_LICENSES.md](NATIVE_APK_LICENSES.md)，**原生分发前必须完成核对**。
