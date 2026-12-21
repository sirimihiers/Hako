# 贡献指南

感谢你考虑为 Hako 做贡献。提交贡献即表示你同意以 **GPL-3.0-only** 授权你的贡献内容（与项目当前许可证一致；无需签署额外 CLA）。请保留作者署名，并在引入第三方代码、素材或依赖时注明其来源与许可证。

## 开始之前

- 阅读 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)、[docs/SOURCES.md](docs/SOURCES.md)、[docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md) 与 [docs/BUILD.md](docs/BUILD.md)。
- 项目定位为本地优先、**无分享功能**的客户端。当前开发版包含受限的本地插件运行时，在线插件仓库和自动更新仍未开放。计划中的云端备份支持 Google Drive 与夸克网盘，但只允许同步明确的本地备份内容，不上传登录凭据、Cookie、代理配置或播放历史。请勿提交绕过验证码/付费墙、分享功能或削弱内容保护的功能。
- 不得削弱永久黑名单（未成年人与真人标签）、默认 NSFW 隐藏/模糊、网页保存门禁，以及 YouTube / Bilibili / niconico 仅官方嵌入的约束。
- Hanime1 必须保持默认关闭、仅限成年人、仅在线观看与播放前资格复核。
- 不要在源码、测试、Issue、PR、截图或日志中放入真实凭据、Cookie、API 密钥、私钥、签名材料、私有地址、真实数据库、备份或真实账号截图。需要示例时使用虚构值、合成图片或合成视频。

## 开发环境

- Flutter 稳定版（Dart `^3.5.0`），CI 固定使用 Flutter 3.50.1；建议本地复用同一版本。
- Android 构建：Java 17、Android SDK（`compileSdk = 37`）。
- iOS 构建：macOS + Xcode。
- Windows 构建：Visual Studio「使用 C++ 的桌面开发」工作负载与 CMake。

```sh
flutter pub get --enforce-lockfile
flutter run --debug -t lib/dev/component_lab/main.dart   # 离线 Component Lab
```

## 提交前检查

```sh
flutter analyze --no-pub --fatal-infos
flutter test --no-pub
git diff --check
make -n apk
```

- 修改 `lib/features/saved/data/saved_database.dart` 后运行 `dart run build_runner build` 并提交生成文件与迁移逻辑。
- 新增在线来源时先看[接入清单](docs/SOURCES.md#5-新增数据源接入-checklist)。优先复用插件并补充规则回放测试。复杂站点新增内置适配器时，须实现 `FeedSource` 契约并在 `test/features/discover/feed_source_contract_test.dart` 注册用例。两种方式都要验证多源故障隔离。
- 涉及 UI 的改动请对照 [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md) 与 Component Lab；无法在当前设备验证的平台需在 PR 中如实标注。
- 涉及真实站点、原生播放器、WebView、相册或备份系统选择器的改动，请把自动化结果与实站/真机结果分开说明，不要用单测替代实机结论。
- 建议启用提交前密钥扫描钩子：`git config core.hooksPath .githooks`；自动化工作流、外部 Fork PR 只读边界与 `v*` / `android-v*` 发布分流见 [docs/AUTOMATION.md](docs/AUTOMATION.md)。

## 分支与提交

1. 从 `main` 创建主题分支（如 `fix/...`、`feat/...`、`docs/...`）。
2. 保持改动聚焦，不顺手重构无关模块；不提交构建产物、`.env`、密钥、签名文件、数据库、备份或日志。
3. 提交信息使用中文，格式：`<类型>: <简短描述>`；类型为 `feat` / `fix` / `refactor` / `docs` / `test` / `chore`。
4. 提交 PR 时填写模板，说明变更、验证命令与未验证范围，并确认没有包含敏感材料。

## 文档与许可证

- 行为、配置、数据源、构建或路线图变化时同步更新 `README.md`、`docs/*.md` 与 `CHANGELOG.md`。
- 新增第三方依赖或素材时更新 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)，确保许可证兼容 GPL-3.0-only 并保留署名。
- 贡献以本仓库源码为准。安装包以对应 Release 为准，未经维护者明确安排，不要在 PR 中发布安装包、签名产物或部署配置。

## 行为准则

请保持尊重、建设性与耐心：针对代码和问题讨论，不进行人身攻击、骚扰、歧视或泄露他人隐私。维护者可移除违反基本协作规范的内容。
