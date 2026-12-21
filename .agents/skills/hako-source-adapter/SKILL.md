---
name: hako-source-adapter
description: "为 Hako 开发、更新和排查网站图源或视频源。用户说适配某网站、添加站点、制作 .hakosource、修复某站解析、搜索、翻页、播放或保存时使用。支持 Source Kit 规则和原生 Dart FeedSource。普通使用咨询、单次浏览和通用界面调整不触发。"
---

# Hako 网站适配

从仓库根目录运行命令。遵循 [AGENTS.md](../../../AGENTS.md) 的范围、先读后改、验收和交付约定。

## 确定目标

- 「适配某站」默认推进到 Hako 可以使用该来源。用户只要评估、方案、解析样例、规则文件或某一项修复时，按指定范围结束。不要为开发调试添加用户界面。
- 先在 `sources/`、`lib/features/discover/data/` 和测试中按站名及主机名查重。确认站点身份、媒体类型和已有能力，能从项目和公开站点确认的直接处理。仅在同名站、目标域名或范围确实影响实现且无法判断时询问。
- 读 [Source Kit 指南](../../../sources/README.md) 和 [来源契约](../../../docs/SOURCES.md)。对照公开接口说明、允许访问的响应或用户提供的脱敏样本，核对作品 ID、原文标签、内容分级、预览与原文件、翻页终止、搜索条件和详情身份。区分站点评分与内容分级。
- 需要登录或人工验证时走站点正常流程。区分登录失效、拒绝、限流、结构变化与真实空页。在线受阻时继续能做的离线工作，记清未核验环节。原始响应、凭据和临时签名地址留在仓库外，不输出到日志或报告。

## 选择最小实现

| 已确认的站点结构 | 开发路径 |
| --- | --- |
| Danbooru、Moebooru、Gelbooru 协议 | 复用 `booru` 模板，根据响应核准协议、分页起点和媒体域。 |
| 公开 JSON 或服务器返回的静态 HTML | 参照 [JSON 图集](../../../sources/example-gallery/source.json) 或 [HTML 视频](../../../sources/example-video/source.json) 写 `source.json`。每份清单只声明一种媒体。图、视频同时接入时使用独立目录和稳定 ID。 |
| 分级需转换、结构有条件分支、依赖会话或专用播放器 | 先用 Dart 解析器验证数据，再按需求实现原生 `FeedSource`。检查 [Iwara](../../../sources/iwara/adapter.dart) 和 [ExHentai](../../../sources/exhentai/adapter.dart) 的现有进度。仅在 [工具注册表](../../../tool/source_kit/parsers.dart) 注册的解析器不能打包或直接供应用使用。 |

已有站点先用新样本复现故障，保留旧样本、稳定 ID 和频道键。变更已发布规则时递增版本，核对更新及回退。新站按实际协议选一条创建命令，替换示例目录和主机名。

```sh
dart run tool/source_kit.dart create sources/my-art json image gallery.example
dart run tool/source_kit.dart create sources/my-clips html video video.example
dart run tool/source_kit.dart create sources/my-board booru image board.example
dart run tool/source_kit.dart create sources/my-site dart
```

## 开发与接入

1. 将最小脱敏样本放进站点的 `fixtures/`，在 `cases.json` 独立写出期望值。先用 `inspect` 看字段，再调整映射或 `adapter.dart`。Dart 模板按命令输出注册。不要执行外部清单提供的代码。
2. 覆盖实际支持的首屏、搜索请求、续页和末页、详情原图或视频档位。补充结构缺失、标签拦截、权限不足等反例。规则型用例可断言 `request`、`detailRequest`、`next` 和 `save`。Dart 解析用例中的 `request` 仅提供输入路径。

```sh
site=sources/my-art
dart run tool/source_kit.dart inspect "$site/fixtures/list.json"
dart run tool/source_kit.dart validate "$site"
dart run tool/source_kit.dart test "$site"
```

3. **规则型来源**复用 `PluginFeedSource`。接入验收用临时目录执行 `dart run tool/source_kit.dart pack "$site" "$output"`，其中 `output` 由 `mktemp -d` 创建。用 `SourcesStore` 预览、安装并从发现和在线搜索实际构建来源。仅在要求交付插件文件时保留交付副本。
4. **原生来源**复用 [FeedSource](../../../lib/features/discover/data/feed_source.dart)、`FeedItem` 与 `SourceCapabilities`。按需接入 `source_registry.dart`、`sources_store.dart`、`source_filter.dart`。沿用 `FeedController` 的调度、取消、去重、标签证据与故障隔离。不要在 Widget 中解析站点或在应用中引入 `tool/`。按项目要求注册契约和故障隔离测试。
5. **核准媒体权限**。列表和保存均执行永久黑名单、用户屏蔽和分级保护。插件不得自行授予登录、跨域或下载权限。图片核对所选原图，视频分开验证播放与站方提供的下载文件。详情、入队和落盘按对应路径复核。三大嵌入站及其短链遵循项目红线，Hanime1 仅在线观看。

## 验收与汇报

- 修改公共规则引擎时回放 `dart run tool/source_kit.dart test sources/`。按影响运行 `flutter test --no-pub test/tool/source_kit_test.dart test/features/discover/plugins/` 或 `flutter test --no-pub test/features/discover/feed_source_contract_test.dart test/features/discover/feed_source_isolation_test.dart`，完成项目要求的检查和文档同步。
- 验证应用接入时检查单站选择、多站合并、实际请求与渲染结果、停用后撤销访问、其他来源独立重试。涉及保存时验证允许和拒绝两条路径，确认保存的文件在停用后仍可读取。离线回放中的 `save` 只表示候选资格。
- 设备验收优先使用已连接的安卓真机，默认不启动 iOS 模拟器。先核对包名、签名与覆盖安装方式，避免会卸载或清数据的命令。参考 [设备测试说明](../../../docs/BUILD.md) 区分合成来源与真实站点。
- 按站点和媒体类型说明改动入口、可用能力、未完成项及具体原因。分别列出离线回放、应用自动化、真实站点、真机结果。仅通过样本解析时明确写「仅离线解析」，不据此宣称站点已接入。
