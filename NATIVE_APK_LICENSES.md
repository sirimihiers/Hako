# 原生 APK 许可清单（待验证）

更新日期：2026-12-15

状态：**未完成**。当前公开快照仅发布源码，不包含 APK、IPA、Windows 可执行文件或任何预编译原生媒体二进制。本文件仅用于 Android APK 分发前的原生库许可核查，与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 中的源码依赖说明分开维护。

> **不得凭 Dart 包缓存中的 `LICENSE` 推断 APK 内原生库的许可证。** 以下内容只记录当前可证实事实与待核查项，尚未得出任何原生库许可结论。

## 当前可证实的范围

- `pubspec.yaml` / `pubspec.lock` 将 `media_kit`、`media_kit_video`、`media_kit_libs_android_video`、`media_kit_libs_ios_video`、`media_kit_libs_windows_video` 固定到 `https://github.com/media-kit/media-kit.git` 提交 `16ea5564266ae7e6a53df62c6cff4ba69e9288d9`。
- 该固定提交中这些包仓库随附的 `LICENSE` 文件为 MIT；这只能证明包仓库内 Dart/Flutter 代码与构建文件的许可声明，**不能证明**构建阶段下载或生成的原生库（如 `libmpv.so`、FFmpeg 及相关组件）的许可证、版本或构建选项。
- `media_kit_libs_android_video 1.3.8` 的构建流程会引入 Android 播放器原生库；具体二进制来源、版本、编译选项与许可证未在源码快照中体现，当前未核实。
- `flutter_inappwebview_android`、`jni`、Flutter 引擎等也会向 APK 提供原生库；需从实际 APK 的 `lib/*` 逐项清点。
- 未执行 Android Gradle/打包构建，源码快照内没有任何 APK 或预编译原生媒体二进制。

## 发布 APK 前必须完成的核查（当前全部未完成）

1. 在隔离环境构建目标 APK，记录源码提交、版本、构建命令与 APK SHA-256，并保存实际产物供核查。
2. 解包 APK，列出 `lib/*` 全部 `.so` 及 ABI、文件哈希；确认每个媒体相关库的上游项目、精确版本/提交、编译选项与链接的编解码/依赖库。
3. 单独确认 libmpv / mpv、FFmpeg 及其关联依赖的许可证与分发义务（例如适用 LGPL/GPL 时的许可文本、版权声明、对应源码与构建说明、可替换/重链接等要求）；不得以 Dart 包 MIT 声明或应用内“第三方许可”页面替代二进制核查。
4. 清点 Flutter 引擎、Android Gradle 依赖与插件的原生库及通知文本，补齐随 APK 分发的许可材料与第三方声明。
5. 由复核人确认许可清单与 APK 哈希一致后，方可申请安装包分发授权；在此之前不发布 APK。

## 参考链接

- FFmpeg 许可与法律说明：<https://www.ffmpeg.org/legal.html>
- media_kit 项目：<https://github.com/media-kit/media-kit>
