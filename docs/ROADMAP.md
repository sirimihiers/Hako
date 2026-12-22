# Hako 功能进度与路线图

本文档严格按当前代码库真实状态维护，区分**已实现**、**待跨端验证**与**计划中**，不将未开放或未验收项标为已完成。

## 1. 已实现（`v1.0.0`）

### 应用骨架、视觉与性能
- **四主标签导航（`HomeShell`）**：发现｜搜索｜收藏库｜设置，使用 `GlobalKey` 保护 `IndexedStack` 与详情预览，横竖屏切换不销毁页面状态与播放器。
- **频道风设计系统与 WCAG 对比度基线**：冷灰景深主题、矢量来源徽章（`MediaSourceBadge`）、明暗与渐变底对比度校验、宽屏 2～6 列自适应瀑布流、单卡 `SensitiveRevealBuilder` 局部揭开、Android 最高刷新率（120Hz）适配与列表缩略图有界解码。
- **iOS 26+ 原生液态玻璃适配**：`CNTabBar` 底栏、`LargeTitleSliver`、`TopScrollEdge` 与 `TopBarActionGroup`（待 iOS 真机验收）。

### 数据源、发现与搜索
- **内置与自定义来源**：Pixiv（关注、推荐、榜单、全站搜索、作者页与多图画廊）、Danbooru、Sakugabooru、自定义 Booru（Moebooru / Danbooru / Gelbooru）、Bluesky（画师聚合与单作者分页）、X（公开单帖预览与画师动态）、DeviantArt（构建期注入凭据）、Hanime1（实验性，默认关闭，仅在线观看）。
- **本地来源插件与 Source Kit**：支持 `.hakosource` 导入、公开 Booru 探测、启停、回退与卸载，配套 [Source Kit](../sources/README.md) 离线样本回放；在线插件仓库与自动更新未开放。
- **刷新与检索**：发现页默认流（Danbooru / Sakugabooru / 自定义 Booru / 插件 / Hanime1 非榜单）支持 `BooruRefreshPager` 刷新页码轮转与空筛选自动补拉；搜索支持在线多源检索与本地收藏库 `#tag` / `-#tag` 筛选。
- **内容安全与隐私**：默认隐藏成人内容、敏感缩略图模糊、永久黑名单（未成年人与真人标签）、自定义屏蔽词、无痕浏览、应用锁（PIN + Android 系统凭据）与多任务预览遮罩；Pixiv / X 会话通过系统安全存储保存。

### 视频播放、收藏库与备份
- **全屏播放器体验**：基于 `media_kit` 播放直链 MP4/WebM 与 HLS，支持倍速、续播、播放失败诊断、Danbooru 与插件合规视频下载；移动端全屏支持左侧滑调亮度、右侧滑调音量、左右滑进度、双击快进退、长按 2.0x 倍速与左上角返回键（通过 `hako/player_controls` 原生桥接亮度与媒体音量，退出全屏恢复系统亮度）。YouTube / Bilibili / niconico 仅官方嵌入。
- **本地收藏库与 Android 备份**：Drift `schemaVersion = 6`（含关键索引与原子迁移事务）、收藏夹批量管理、回收站撤销/恢复、下载队列、浏览历史、按需翻译及 Android `.hakobak` 本地备份导入导出（支持恢复前摘要、三种冲突策略与 SHA-256 校验）。

## 2. 待跨端验证

- **iOS**：真机自签安装、`AppDelegate.swift` 亮度调节与恢复、iOS 26+ 原生液态玻璃与相册导出。
- **Windows**：原生 Release 打包、键鼠交互、下载目录回退与 DPAPI 会话存储。
- **云端 CI**：GitHub Actions `android-release` 正式签名发布流水线与托管 macOS runner 实跑。

## 3. 计划中（未开放）

1. **Google Drive / 夸克网盘云同步**：仅同步明确收藏与偏好，排除登录凭据、代理与播放历史；当前未接入，无 UI 入口。
2. **在线插件仓库与自动更新**：当前仅支持本地文件导入与公开 Booru 探测。
3. **跨平台本地备份入口**：目前 `.hakobak` 导入导出文件选择器仅在 Android 提供，iOS 与 Windows 待补齐。
4. **Bluesky 聚合动态多页游标**：当前单作者页支持游标翻页，聚合动态仅取每位画师第一页。
5. **复杂 HLS 保存扩展**：当前仅支持直链与非加密普通 TS 点播拼接，不处理加密流、分段 MP4 或独立音轨。
