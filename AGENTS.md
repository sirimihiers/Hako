# AGENTS.md

Hako 只维护 [sirimihiers/Hako](https://github.com/sirimihiers/Hako) 这一套开源代码。开发、测试、文档和发布准备共用本仓库及本文件。开始前核对仓库、分支和未提交改动。详细设计、架构与平台细则见 `docs/`。

## 1. 项目定位与不可越界红线

- **应用定位**：开源、本地优先（Local-First）的二次元图片与视频客户端，核心是**多站点资源整合**。用户可以跨站发现、搜索和收藏作品，也能按来源查看原站特色内容。**不含任何分享功能**。
- **平台优先级**：Android 优先开发和真机验收，保持 iOS 与 Windows 现有能力和平台回退。
- **功能边界**：当前开发版包含受限的本地插件运行时，不提供在线插件仓库或自动更新。云端备份计划支持 Google Drive 与夸克网盘，接入前仍以本地备份为准。
- **许可证**：项目以 **GPL-3.0-only** 发布；贡献者提交的代码按同一许可证授权，详见 [CONTRIBUTING.md](CONTRIBUTING.md)。
- **技术栈锁定**：Flutter（Dart `^3.5.0`）、`material_ui`、`cupertino_native_better`（iOS 26+ 原生液态玻璃）、Drift（本地 SQLite）、`flutter_inappwebview`、`media_kit`（暂锁定 Git commit，原因见 `pubspec.yaml`）。禁止擅自更换核心技术栈或引入重型状态管理框架。
- **内容安全底线**：未成年人与真人标签永久黑名单（`ContentRules.blockedTags`）在列表过滤与下载保存链路必须始终生效，**不得提供关闭开关**；敏感/NSFW 默认隐藏或模糊保护策略不可削弱。
- **流媒体合规底线**：YouTube、Bilibili、niconico（含短链）只能走官方嵌入播放器（`EmbedPlayerPage`），**严禁抓取地址、下载或保存**。Hanime1 默认关闭、仅在线观看，不提供保存入口。
- **凭据底线**：DeviantArt 凭据仅通过 `--dart-define` 注入；Pixiv / X 会话仅本地存储于应用支持目录或系统安全存储，严禁将任何密钥、Cookie、私有地址、真实数据库、备份或截图写入源码、Issue、PR、日志或提交进仓库。
- **任务范围约束**：未经明确要求，不擅自重构无关业务代码，不动工作区中与当前任务无关的未提交改动。

## 2. 文档索引（Single Source of Truth）

- 全局架构与模块边界：[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
- 功能进度与路线图（区分已实现 / 开发中 / 计划中）：[docs/ROADMAP.md](docs/ROADMAP.md)
- 频道视觉设计系统与跨平台 UI 规范：[docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md)
- 数据源接入、WebView 抓图与内容规则：[docs/SOURCES.md](docs/SOURCES.md)
- 网站适配与离线样本回放：[Source Kit](sources/README.md)
- 浏览器与本地缓存边界：[docs/BROWSER_STORAGE.md](docs/BROWSER_STORAGE.md)
- 本地运行、Android 分架构打包与多端构建：[docs/BUILD.md](docs/BUILD.md)
- 发布与签名：[docs/RELEASE.md](docs/RELEASE.md)
- 隐私、安全与贡献：[PRIVACY.md](PRIVACY.md)、[SECURITY.md](SECURITY.md)、[CONTRIBUTING.md](CONTRIBUTING.md)、[DISCLAIMER.md](DISCLAIMER.md)
- 第三方依赖与素材：[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)

## 3. 复杂任务执行流程

涉及跨模块改动、新增数据源、Schema 变更或公共 UI/Shell 调整时，**必须按以下顺序执行**：

1. **先读后改**：先阅读目标模块代码、`pubspec.yaml`、`git status`、近期相关 commit 与 `docs/` 对应文档。
2. **影响分析**：梳理上下游调用链、跨平台（iOS 26+ / 低版本 iOS / Android / Windows）分支、持久化兼容与现有测试影响面。
3. **制定有序计划**：列出分步改动清单、涉及文件与验收方式（需用户确认的复杂改造先汇报计划再动手）。
4. **最小改动实现**：严格遵守模块边界、复用 `lib/shared/` 公共组件，同步更新或补充单元测试。
5. **验收与文档同步**：跑通静态检查与测试，并同步更新 `docs/`、`ROADMAP.md` 与 `README.md`（若行为/配置/功能状态发生变化）。

## 4. 核心工程规范摘要

### 模块边界与状态管理
- `lib/features/saved` 仅可依赖 `discover/model/feed_item.dart` 等基础模型，禁止反向耦合 UI 或拉流适配器。
- UI 页面仅通过 `FeedSource` / `FeedController` / `SavedRepository` / `SourcesStore` 读写数据，不得在 Widget 内手写平台 API 解析或原生 SQL。
- 修改 `lib/features/saved/data/saved_database.dart` 后必须执行 `dart run build_runner build` 同步生成 `.g.dart`，并核查 `schemaVersion` 与 `migration`。
- 详情边界与数据流详见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

### UI 组件化与跨平台兼容
- UI 文件统一 `import 'package:material_ui/material_ui.dart';`，禁止散落引入未经主题统一的 Material 默认紫色样式（`surfaceTint`、`elevation` 等）。
- 卡片、详情弹窗、空状态、浮层气泡、全屏看图、顶栏与底栏优先复用 `lib/shared/channel_style.dart`、`glass_top_bar.dart`、`channel_filter_popup.dart`、`image_viewer_page.dart`。
- **设计层与复用**：延续冷灰青绿、工业频道感视觉；不引入第三方游戏截图或品牌标志。应用图标为维护者提供的 Gemini 生成图标，部分项目内容由 AI 辅助生成；卡片来源标识由可编辑 SVG `assets/images/source_emblem.svg` 与 `MediaSourceBadgeGeometry` 共享几何参数、运行时原生绘制，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。依赖方向为 `features → shared → design_system → tokens/theme`。UI 前先看组件索引、独立 Component Lab（`test/dev/component_lab_test.dart`）与设置页一致性验收规则，新增组件不得复制现成卡片、滤镜或颜色规范。目录细则见 [设计系统](docs/DESIGN_SYSTEM.md)。
- **视觉验收**：组件化先用相同数据、主题、尺寸比较前后截图，再进行视觉精修。无法验证的设备、入口、原生能力需要单独标记，不以 Widget 测试代替。
- **iOS 26+ 适配铁律**：只能使用 `PlatformVersion.isIOS26OrLater` 判断液态玻璃（禁用 `shouldUseNativeGlass`）；`extendBody` / `extendBodyBehindAppBar` 启用时，滚动列表必须保留顶部与底栏高度留白；Apple 平台禁用墨水涟漪并使用自适应弹窗。
- **桌面端回退**：Windows 等桌面平台没有 `hako/local_media_export` 与 `hako/network_proxy` 原生通道实现，Dart 侧必须保持下载目录回退与手动代理/直连兜底。
- 细节规范详见 [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md)。

### 数据源与抓图适配
- 开发或修复指定站点的图源、视频源及 `.hakosource` 时，使用项目级 `$hako-source-adapter`。未自动加载时读取 [SKILL.md](.agents/skills/hako-source-adapter/SKILL.md)。先查现有站点和 [Source Kit](sources/README.md)，只做用户指定的站点、媒体和阶段。普通使用咨询和无关 UI 调整无需触发。
- **适配目标**：以 Hentai-Park 的站点覆盖广度和单站功能完整度为参考。按站点实际能力核对浏览、搜索、筛选、分页、榜单、作者页、详情、看图或播放、收藏与允许的下载。只完成列表解析时标明部分适配。
- **插件优先，复杂站点内置**：优先复用 `PluginFeedSource`。当插件无法安全处理登录会话、特殊交互或媒体流程时，再用内置 Dart 适配器。两种方式均须遵守内容、凭据和保存限制。
- 所有来源遵守 `FeedSource` 契约（唯一 `FeedSource.key`、8 维 `SourceCapabilities` 声明、`displayName`、格式异常脱敏兜底与 `FeedItem` 规范化输出），接入 `source_filter.dart`、`sources_store.dart` 与内容规则校验。新建内置适配器在 `test/features/discover/feed_source_contract_test.dart` 注册契约用例，插件补充规则回放测试。两者均须验证多源故障隔离。
- Pixiv API 优先走 `PixivHttpBridge`（真机 Headless WebView 同源 fetch + `http.Client` 回退），媒体请求使用 `networkMediaHeaders`（自动携带浏览器 UA 与 `Referer`）。
- 网页抓图必须经过 `decideSave` 门禁（无标签禁止保存、黑名单禁止保存、流媒体三站禁止保存）。
- 细节规范详见 [docs/SOURCES.md](docs/SOURCES.md)。

## 5. Android 构建与多端发布约束

- **默认打包命令**：使用根目录 `Makefile` 的 `make apk`，按 ABI 分架构生成 `arm64-v8a`、`armeabi-v7a`、`x86_64` 三个独立 Release APK，并自动清旧包及校验每个包的 `lib/*` 仅含对应 ABI。
- **通用单包**：仅在明确需要单包时使用 `make apk-universal`，不得设为默认发布产物。产物统一输出在 `build/app/outputs/flutter-apk/`。
- **不可破坏的配置**：
  - 保留 `android/app/build.gradle.kts` 中的 `useLegacyPackaging = true`、R8 与资源压缩、现有签名配置；禁止为减小体积删除原生库或功能。
  - 不要改动 `versionCode` 策略：分架构包由 Flutter 自动叠加 ABI 偏移（1000 × ABI_VERSION），通用包使用 `pubspec.yaml` 的 `versionCode`。
  - 禁止通过修改 Flutter SDK 或全局 Gradle 配置来实现构建调整；Debug 构建与 iOS 构建保持原样。
- 原生安装包分发前须核对第三方与原生媒体栈许可义务；详见 [docs/BUILD.md](docs/BUILD.md)、[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 [NATIVE_APK_LICENSES.md](NATIVE_APK_LICENSES.md)。

## 6. 验收、回归与文档同步

### 提交前必过检查
- `flutter analyze --no-pub --fatal-infos`（必须零错误零告警零 info）
- `flutter test --no-pub`（必须全部通过，含 `test/dev/component_lab_test.dart` 等视觉与组件回归；禁止跳过断言或用空壳测例伪造通过）
- `git diff --check`（必须无多余空白与冲突标记）
- 涉及页面与设置改动须符合 [设计系统](docs/DESIGN_SYSTEM.md) 一致性规则（含组件复用、只读展示与可交互边界）。
- 若修改构建脚本或 Android 打包配置，至少验证 `make -n apk` 或实际执行 `make apk` 校验产物 ABI。
- 若涉及 `integration_test/` 覆盖的原生能力（iOS 液态玻璃、`flutter_inappwebview` 抓图、`media_kit` 播放与下载），需明确说明需在模拟器/真机运行的集成测试命令与未运行范围。

### 真机验收矩阵
- **设备与安装约束**：使用隔离的 Android 测试设备，仅使用同包名同签名覆盖安装；严禁卸载、清数据、修改代理或内容安全黑名单。
- **记录分离原则**：真实站点实测、合成数据、自动化测试与未测项必须分开标注，不得混用热缓存或单测替代冷路径实测。
- **核心验收项**：
  - 冷路径图片过渡：在原图未就绪时验证展开过渡、下拉回弹与落定后再取原图；
  - SAF 日志导出：通过系统文件选择器导出 UTF-8 TXT 并校验仅含许可字段（无网址、搜索词或 Cookie）；
  - 内置浏览器登录与会话清理：验证 Pixiv 官方登录入口回跳同步，以及缓存、网页存储、Cookie 分项清理；
  - Hanime1 现网验证：核对真实站点榜单/分类解析、失败细分提示与实际播放链路。

### 文档同步要求
- 以公开仓库现有的 `README.md` 为底稿增量更新。保留项目横幅、下载与校验入口、快速上手、反馈和许可说明，不用其他版本的开发文档整份覆盖。安装包说明以对应 Release 为准，主分支尚未发布的功能单独列出。
- **严格区分状态**：`docs/ROADMAP.md` 与 `README.md` 必须如实区分**已实现**、**开发中**、**计划中**，严禁将占位入口（如 `Google Drive / 夸克网盘云同步`）或计划中功能写成已完成。
- 每次新增数据源、调整导航/UI 规范、变更构建参数或完成里程碑后，同步更新对应 `docs/*.md` 与 `README.md`。
- 提交信息使用中文，格式：`<类型>: <简短描述>`（类型：`feat` / `fix` / `refactor` / `docs` / `test` / `chore`）。

## 协作与交付

- 移植外部改动时逐项检查差异、隐私和许可，保留本仓库的协作规范与自动化检查。Agent 仅在用户明确授权的范围内提交、推送、合并或发布。
- 独立工作按模块边界清晰拆分推进；保持改动隔离，保留用户未提交的工作。
- 有可用真机就验证并区分真机、合成数据和自动化结果。仅明确要求才制作交付包；只做真机测试时不上传、不发包。
- 保留现版 A 的设计；错误提示用实际原因，无法确认时如实说明，不泄露私有地址或异常内容。
- 安全问题请按 [SECURITY.md](SECURITY.md) 私下报告，不要在公开 Issue 中粘贴凭据、Cookie、私有地址或真实日志。
- 自动化与发布边界见 [docs/AUTOMATION.md](docs/AUTOMATION.md)：外部 Fork PR 只读无 Secrets；`v*` 为源码发布标签，`android-v*` 仅构建校验，正式发布需手动审批。
