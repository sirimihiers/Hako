# Hako 发布手册

## 版本和渠道

`pubspec.yaml` 的 `version: 主.次.修订+构建号` 是版本来源。每次发布递增构建号；预发布可在版本号中使用 `-preview.1` 等后缀。`HAKO_CHANNEL` 支持 `dev`（默认）、`preview`、`release`；`HAKO_VERSION_LABEL` 可附加显示标签，不代替实际版本号。

```sh
make apk-preview
make apk HAKO_BUILD_FLAGS='--dart-define=HAKO_CHANNEL=release --dart-define=HAKO_VERSION_LABEL=1.0'
make release-check
```

`make apk` 和 `make apk-preview` 生成三个分架构包并逐一检查 `lib/` ABI。`make apk-universal` 仅在明确需要通用包时使用；分包的 versionCode 包含 ABI 偏移，换通用包可能触发降级限制。

## Android 签名和升级

没有提供签名配置时沿用本机 debug keystore，以保持现有同签名覆盖安装。release 签名需要全部提供 `HAKO_KEYSTORE_PATH`、`HAKO_KEYSTORE_PASSWORD`、`HAKO_KEY_ALIAS`、`HAKO_KEY_PASSWORD`，或在未入库的 `android/key.properties` 设置 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`。路径相对于 `android/` 或使用绝对路径；不完整的配置会中止构建。勿将密钥和密码写入仓库或 CI 日志。

使用 JDK 的 `keytool -genkeypair` 在离线安全环境创建专用 keystore，确认有效期、别名及算法符合目标分发要求；不要在命令行参数中直接写密码。将 keystore 和恢复信息加密后分开保存离线备份，验证备份可恢复并限制访问。丢失或更换签名密钥会影响升级。

Android 要求包名和签名证书匹配才能覆盖安装。debug 签名的现有测试版无法直接被不同正式签名覆盖；先在隔离测试设备演练备份、恢复与安装，确认数据安全再制定迁移方案。禁止为测试卸载现有魅族设备应用或清除数据。

## 发布检查

- 运行 `make release-check`，检查版本、日志、静态分析、全套测试和分包命令；实际构建后再核对 ABI 与签名证书。
- Android：同签名覆盖升级、数据库和备份恢复、系统相册、设备凭据及播放器。
- iOS：构建及签名、原生玻璃导航、WebView、媒体播放和系统相册；使用 `flutter test integration_test/liquid_glass_shell_test.dart -d <device>` 等集成测试。
- Windows：在 Windows 主机运行 `flutter build windows --release`，验证键鼠、侧栏、下载目录和系统凭据回退。
- 上述设备验收需单独执行，CI 的离线测试和 `make -n` 不证明设备或实际 APK 已通过。
