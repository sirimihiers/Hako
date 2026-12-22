# Hako 设计系统与 UI 规范

本文档沉淀 Hako 的视觉风格 Token、共享 UI 组件库、交互约束与跨平台适配红线。所有页面与二级弹窗必须复用共享样式，严禁各自造轮子或退回 Material 3 默认紫色。

## 1. 设计语言与基础原则

- **视觉风格**：冷灰景深频道风（参考动态信息流频道的冷灰渐变底板、几何透视网格、白色/深炭大圆角卡片、`Pic.` / `Vid.` 等宽小标签、单一青绿强调色）。
- **去 MD3 紫偏（`lib/app.dart`）**：
  - 全项目 UI 文件统一 `import 'package:material_ui/material_ui.dart';`；
  - `HakoApp.buildTheme` 将 `surfaceTint`、`shadowColor`、`elevation` 清零，以中性冷灰阶替换 `ColorScheme.fromSeed` 带来的紫色偏色，并将 `cupertinoOverrideTheme` 与 `channelAccent` 对齐。
- **单一强调色**：仅使用青绿主色与危险红作为语义高亮，不引入多余品牌色。

## 2. 视觉 Token（定义于 `lib/design_system/tokens/`）

### 2.1 核心色板

| Token | 浅色模式 | 深色模式 | 用途 |
| --- | --- | --- | --- |
| `channelAccent` | `#26C6B9` | `#26C6B9` | 主强调色、主按钮、筛选气泡激活态、选定标签、开关激活轨道 |
| `HakoColors.onAccent` | `#101417` | `#101417` | `channelAccent`（`#26C6B9`）实底上的高对比前景色（8.69:1 AAA，亦用于主按钮、选中 Chip、Checkbox 与 Switch 滑块） |
| `HakoColors.accentText` | `#0B7A71` | `#66E6DA` | 青绿文字/图标前景色（浅底 `#FFFFFF` 5.20:1、16% 青绿指示底 4.59:1；深卡 `#22252B` 10.16:1、22% 指示底 6.59:1） |
| `channelDanger` / `HakoColors.dangerFill` / `HakoColors.dangerText` | `#D93B58`（描边/浅着色底）/ `#C9324E`（白字实底）/ `#B82642`（文字） | `#D93B58`（描边/浅着色底）/ `#C9324E`（白字实底）/ `#F5768C`（文字） | 危险确认按钮（白字叠 `#C9324E` 5.19:1）、NSFW 胶囊（`#C9324E` @ 92% 叠白底 4.62:1）、排除标签与状态文本（亮卡 `#FFFFFF` 及 14% 红底 ≥ 5.09:1；暗卡 `#22252B` 及 22% 红底 ≥ 4.69:1） |
| `channelBackground` | `#C8CCCF` | `#14161A` | 页面底层底色与非玻璃端 AppBar 背景色 |
| `channelBackgroundGradient` | `#BEC3C7 -> #D5D9DC -> #E3E5E7` | `#101215 -> #171A1F -> #1F2329` | `ChannelBackdrop` 景深渐变 |
| `channelCardColor` | `Colors.white` (`#FFFFFF`) | `#22252B` | 卡片、弹窗、底部表单、筛选面板底色 |
| `channelCardBorder` | `Colors.black` @ 6% | `Colors.white` @ 8% | 卡片/输入栏/顶栏/底栏极细 `0.75` 线框描边 |

### 2.2 字体与排版
- **等宽字体（`channelMono`）**：优先 `Menlo`，回退 `['Courier New', 'monospace']`，字距 `0.4`，用于 `Pic.` / `Vid.` 标头、`// sourceLabel`、`#tag` 胶囊、计数、终端副标题与网址展示。
- **iOS 大标题尺寸校准（`LargeTitleSliver`）**：中文字形视觉略小于同等标称字号，大标题采用 `fontSize: 32`、`height: 41 / 32`、`FontWeight.w700`，对齐系统 34pt 原生导航大标题。

### 2.3 交互尺寸与状态（`HakoInteraction`）
- **最小热区**：`minTapTarget = 44`，用于弹窗操作、清晰度菜单、播放器重试等自定义可点区域；`comfortableTapTarget = 48` 用于扫描等主要浮动操作。
- **状态图标**：`statusIcon = 16`、`actionIcon = 18`、`mediaIcon = 22`，避免各页散落 14/20/24 等无规则尺寸。
- **禁用透明度**：`disabledOpacity = 0.56`，只读行、禁用按钮与等待中操作统一使用，不另造 `Opacity` 数值。
- 新增自定义可点组件时优先复用这些常量，并在 Component Lab 的紧凑宽度与大字号档位检查热区不被裁切。

## 3. 共享组件清单与复用规范

开发新页面或新弹窗时，先查下表并在 Component Lab 预览，优先复用已有组件。

依赖方向为：`features → shared → design_system → tokens/theme`。主题由 `HakoTheme` 集中提供，保留 `HakoApp.buildTheme` 兼容调用；`design_system` 不读网络、数据库或 feature 状态。旧三条频道导入路径暂保留为 export，新的代码应从具体模块导入，不并存第二套实现。

| 组件 / 辅助函数 | 所在文件 | 职责与规范约束 |
| --- | --- | --- |
| `ChannelBackdrop` | `lib/design_system/backgrounds/channel_backdrop.dart` | 固定底层装饰：冷灰渐变 + 透视网格 + 双排星号分叉线 + 斜线列 + 3D 描边文字（如 `HAKO` / `ARCHIVE` / `TRASH`）+ 左下角等宽终端状态字幕，不随内容滚动 |
| `ChannelMediaCard` | `lib/shared/media/channel_media_card.dart` | 瀑布流媒体卡片：顶部 `Pic./Vid.` 与角标、`clampChannelAspectRatio`（`0.62 ~ 1.55`）限制极端长图/扁图高度、左上角 `ChannelAvatar` 浮层、底边羽化、`MediaSourceBadge`（`MediaSourceBadgeGeometry` + `CustomPainter` 矢量绘制）来源底栏、自动监听 `sensitiveBlurEnabled` 施加 `ImageFilter.blur(sigmaX: 16, sigmaY: 16)` |
| `ChannelFilterBubble` | `lib/shared/channel/channel_filter_bubble.dart` | 左下角悬浮 2x2 立体圆球簇 + 弧形支架 + 右上角胶囊标签，在「全部 / 图片 / 视频」间循环切换 |
| `showChannelDetailSheet` | `lib/shared/media/channel_detail_sheet.dart` | 统一详情 BottomSheet：固定顶栏（`Pic./Vid.` + `// sourceLabel` + 敏感徽章 + 关闭按钮）、可滚动内容区（图片按原比例铺满宽度，视频封面限高 240pt + 居中播放按钮、作者/来源信息卡、`#tag` 芯片、可选文本原址框、播放与 `extraActions` 槽位） |
| `ChannelEmptyCard` | `lib/shared/states/channel_empty_state.dart` | 悬浮白卡空状态（等宽 code 头 + 居中说明 + 可选 CTA） |
| `ChannelNsfwBanner` & `nsfwTopBarAction` | `lib/shared/states/channel_nsfw_banner.dart` | 顶栏三态 NSFW 切换按钮（`eye.slash` / `eye` / `flame.fill`）及非隐藏模式下的顶部轻提示条（含「恢复隐藏」快捷重置） |
| `ChannelSheetHandle`、`channelSecondaryButtonStyle`、`channelTonalButtonStyle`、`showChannelConfirmDialog`、`buildAdaptiveDialogAction` | `lib/design_system/primitives/ 与 platform/` | 统一底部弹窗短手柄（36x4）、次要描边按钮、冷青灰 tonal 次级填充按钮、跨平台自适应确认弹窗 |
| `ChannelImageViewerPage` | `lib/shared/image_viewer_page.dart` | 黑色沉浸式全屏大图预览：双指缩放 `1.0x~4.5x`、双击 `2.5x` 平滑放大/还原、单击切换浮层显隐、右上角「保存到相册／导出到本地」及可选收藏按钮 |
| `showChannelFilterPopup` & `ChannelFilterPanel` | `lib/shared/filters/channel_filter_popup.dart` | 锚点跟随弹出浮层：`_AnchorPosition` 动态跟踪锚点位置、16px 高斯模糊半透明背景、统一标题/关闭/滚动体/底部操作区 |
| `ChannelSourceMenu` / `SourcePicker` | `lib/features/discover/channel_source_menu.dart` / `lib/shared/filters/source_picker.dart` | 业务提供来源树及回调，通用组件只显示层级、选中状态与计数。发现页与在线筛选均在确认后才应用草稿。 |
| `SaveImageAction` | `lib/features/discover/save_image_action.dart` | 「收藏图片」与「保存到相册／导出到本地」并排操作按钮组，统一处理加载态、已收藏状态与错误反馈 |

| `ChannelScaffold` | `lib/shared/channel/channel_scaffold.dart` | 发现、筛选、收藏共用背景、顶栏和页面外壳；滚动、过滤栏、浮层及 SafeArea 仍在页面控制。 |
| `TagChip` | `lib/shared/filters/tag_chip.dart` | 发现和筛选复用标签组件，保留各自的明暗填充、点按包含与长按排除；查询规则独立在 `discover_tag_query.dart`。 |
| `MediaCardData`、`MediaThumbnail`、`MediaMasonryGrid` | `lib/shared/media/` | 分离卡片显示数据、媒体加载/失败回退和自适应布局。按 Sliver 可用宽度计算列数，小于 600 逻辑像素为双列，达到 600、800、1000、1200 时依次为 3、4、5、6 列。各页提供高度估计、请求头、保存和播放回调。`MediaMasonryGrid` 在相同条目与列数下复用分列结果，并为每张卡片包 `RepaintBoundary`；滚动与父级重建不重复估算全部高度。 |
| `MediaRevealController`、`SensitiveRevealBuilder` | `lib/shared/media/sensitive_reveal.dart` | 敏感卡片“点击揭开”的局部状态：页面只更新控制器，不触发整页 `setState`；单卡订阅自身 ID，揭开时仅重建目标卡片。分级收紧或条目消失时使用 `revokeSilently`，在构建期间撤销揭示且不触发额外通知。 |
| `SettingsCard`、`SettingsRow`、`SettingsReadout`、`SettingsRowDivider`、`SettingsSwitchRow`、`SettingsSubpage` | `lib/features/settings/widgets/settings_components.dart` | 设置主页与二级页统一壳、分组卡片、可交互行、只读读数、分隔线与开关行。二级页优先使用 `SettingsSubpage`（含 `ChannelBackdrop`、`TopScrollEdge` 与安全区留白），不再各自复制 `Scaffold`/`ListView` 外壳。 |

### 作品浏览与详情

- 发现、搜索和作者页复用 `FeedChannelCard` 和 `MediaMasonryGrid`。视频时长使用右上角 `metaRight`，未知留空，卡片不叠加播放三角。多图计数、敏感保护和详情播放动作保留。
- 作者作品页使用二级频道顶栏与独立滚动控制器。详情中有稳定身份时，头像和名称共用入口，箭头提示可进入。来源右侧仅在有可信发布日期时追加分隔符及日期。Pixiv 关系只读，本地标记单独操作，窄屏或大字号时另起一行。
- 详情翻译控件跟随正文，服务未启用时隐藏。标签译文按原始索引映射。下载入口由可核验的下载档位驱动，单档直接入队，多档使用自适应弹窗。

## Component Lab

在项目根目录运行：

```sh
flutter run --debug -t lib/dev/component_lab/main.dart
flutter test test/dev/component_lab_test.dart
```

发现和在线筛选使用 `FeedSourceFailures` 的圆角卡片展示来源名、脱敏状态和单独重试入口；空状态内嵌时取消外边距，多个来源以细线分隔。检查窄屏长来源名和放大字体，以及横竖屏切换后的滚动与触控。

Lab 现包含：Token 色板、媒体卡片与状态、来源选择草稿、`SettingsCard`/`SettingsRow`/`SettingsReadout`/`SettingsSwitchRow`、`DiscoverTagBar` 标签栏、`ChannelMediaDetail` 主/次/破坏性/禁用动作，以及 401/403 登录恢复与重试的 `FeedSourceFailures` 离线夹具。新增组件先进入 Lab，再在 320dp 紧凑宽度、160% 字号与亮暗主题下确认无溢出、裁剪或热区丢失。

用合成示例检查主题、宽度、文字缩放、图／视频、来源选择和加载／空／失败／遮盖状态。Lab 是独立 debug 入口，不读取账号、真实收藏或线上素材，也不加入生产导航。Widget／golden 结果不能替代 iOS 模拟器的原生玻璃或真机性能验收。

## 4. 顶栏、底栏与跨平台交互规则

### 4.1 iOS 26+ 原生液态玻璃适配（`lib/shared/channel/glass_top_bar.dart` & `lib/shell/home_shell.dart`）
- **版本判断唯一入口**：只能通过 `PlatformVersion.isIOS26OrLater`（即 `useGlassTopBar`）判断，**禁止调用 `shouldUseNativeGlass`**（后者在 macOS 26+ 也会返回 `true`，会导致 Mac 上运行 `flutter test` 时误渲染原生视图）。
- **顶栏规范**：
  - 发现页双击顶栏标题或空白区域可回到列表顶部，不触发刷新或应用待更新内容；标题的无障碍操作也提供「回到顶部」。
  - 启用玻璃顶栏的页面必须在 `Scaffold` 设置 `extendBodyBehindAppBar: useGlassTopBar`，并将主体包在 `TopScrollEdge(controller: _scroll, showAfter: largeTitleHeight, child: ...)` 中（二级页若无大标题则 `showAfter: 0`）。
  - 使用 `NotifyingScrollController`（在滚视图 `attach`/`detach` 帧后触发刷新），配合 `LargeTitleSliver` 与 `topBarTitle`，使标题在滚动 `20%~100%` 区间从左下方平滑过渡到顶栏居中位置；无滚视图的加载/空状态自动保持居中标题。
  - 顶栏右侧使用 `TopBarAction`（44x44pt，右侧 16pt 边距，17pt SF Symbol）或 `TopBarActionGroup`（多个按钮使用 `CNGlassButtonGroup` + `glassEffectUnionId: 'top_bar_action_group'` 融合为一体胶囊，每按钮预留 `46.0` 宽度、`2.0` 间距）。
- **底栏规范**：
  - `HomeShell` 在 `PlatformVersion.isIOS26OrLater` 时设 `extendBody: true` 并使用 `CNTabBar`（`iconSize: 18` 匹配系统图标比例，防止包默认 `24pt` 压文字）；`HakoApp` 必须挂载 `CNTabBarRouteObserver()` 保证二级页与弹窗正确避让。
  - 其余平台（Android、Windows、低版本 iOS）使用 `_buildChannelNavigationBar`，采用 `channelCardColor` 背景、顶部 `0.75` 线框与 `channelAccent` 指示器，不延伸到底栏下方。
- 非 iOS 26+ 宽度达到 768 时使用左侧导航栏；详情弹窗宽度达到 720 时媒体与信息分栏，手机维持原布局。实际设备视觉验收仍需执行。
- **底部安全留白**：在 `extendBody` 模式下，所有可滚动列表、瀑布流网格与悬浮气泡（如 `ChannelFilterBubble`）必须读取 `MediaQuery.paddingOf(context).bottom` 预留足够底部内边距（参考 `test/shell/bottom_inset_test.dart` 验证要求）。

### 4.2 Apple 平台 vs Android / 桌面交互差异

频道顶栏保留 iOS 26+ 原生液态玻璃路径。非玻璃端一级与二级频道页（含设置与收藏管理页）采用全宽毛玻璃顶栏（`extendBodyBehindAppBar: true`、`BackdropFilter` + 半透明频道底色 + 底部 `0.75` 细线；禁用动效时降级为不透明底色），取消标题与操作区的白色胶囊包裹，直接于最顶栏呈现粗体左对齐标题、返回键与右侧图标按钮。自定义编辑栏（如内置浏览器地址栏）继续用传统模式。主题支持跟随系统、浅色、深色。

`ChannelMediaFilterBar` 由页面提供选中状态，经 `ChannelMediaFilterSliver` 排布在列表顶部随内容正常滚走，反向轻滑不再浮出；当顶部筛选条滚出可视区域后，由 `ChannelFilterBubbleOverlay` 在左下角平滑浮现 `ChannelFilterBubble`（禁用动效时直接显隐），滚回顶部时自动收起。`ChannelMediaViewport` 只消费横向安全区，非玻璃端首项通过 `channelTopInset` 避让毛玻璃顶栏，保留列表在顶栏下方滚动。Component Lab 07 可单独验证整组交互。

- **无水波纹（Apple 端）**：`HakoApp.buildTheme` 在 `TargetPlatform.iOS` 下将 `splashFactory` 设为 `NoSplash.splashFactory`，并清空 `splashColor` / `highlightColor` / `hoverColor`。自定义组件内部按钮应通过 `isCupertinoPlatform(context)` 保持同等克制，并优先使用 `CircularProgressIndicator.adaptive` 与 `Switch.adaptive`。
- **键盘收起规范**：搜索框与设置表单页提交时应主动 `FocusManager.instance.primaryFocus?.unfocus()`，列表配置 `keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag`，避免弹窗或滚动时键盘遮挡内容。
- **触控无障碍**：自定义可点击组件（如 `SourcePicker`、`ChannelFilterBubble`、图片预览入口）应补充清晰的 `Semantics` 与 `Tooltip`。

媒体文案按目标区分：写入 Hako 用「收藏图片／收藏视频」「已收藏」；另存系统文件在手机叫「保存到相册」，桌面叫「导出到本地」。书签与设置保存不改称收藏。

### 4.3 设置页一致性验收

- **保留现版 A 的卡片标题。** 如「Browser. 内置浏览器」，左侧青色英文、右侧中文及原字号、字重、间距保持不变；只优化卡片内部信息与操作，不额外增加设置首页入口。
- 原地可恢复的缓存操作与会删除持久数据／退出登录的危险操作区分轻重，不以同一警示样式表示；破坏性操作明确说明后果并保留确认。
- 新增设置前先和同级页面对照：沿用设置页壳、分组卡片、行、分隔线、同一套开关与箭头。导航行、开关行、只读占用行和危险操作行各用对应样式。箭头只表示可进入，开关只用于当场可变更的选项，只读信息不提供可点外观。未实现或当前平台不支持的入口不做占位；等待中的暂不可用操作标明原因。
- 危险操作保留确认和后果说明；未能统计的容量不能显示为 0。排版调整不改变数据保留、清理或诊断语义。
- 交付前从「设置」实际进入新增页面，核对浅色、深色、窄屏与较大字号；有安卓真机时，至少实走一级入口、二级返回、开关和确认弹窗取消，不以功能测试替代视觉验收。

### 4.4 图片卡片与详情过渡

Android 与桌面端的发现、在线搜索和收藏卡片统一使用淡入详情容器，详情顶部手柄负责下拉关闭，正文仍独立滚动。已渲染且当前未模糊遮盖的图片与视频封面可借用卡片缓存帧飞入详情并缩回，不因过渡额外取图；仍模糊遮盖或尚未解码的卡片只淡入容器，不显示清晰飞行帧。开启减少动态效果以及 iOS/macOS 沿用平台原有弹层行为。返回不重置瀑布流位置。详情原图在异步解码后与预览交叉淡入，图片高度变化平滑展开。

### 页面切换节奏

- 同级底栏保留各页状态与滚动位置，不用整屏横滑表示切换。先反馈选中状态，过渡舒缓、不猛闪；不是以越快越好为目标。
- 子页进入与返回区分层级，不接管系统返回手势，不强行套用另一平台的转场；开启减少动态效果后去掉装饰位移。触发至页面出现之前的 I/O 等待与动画分开量。
- 刷新只在一个高层状态反馈。浏览中不把刷新结果插进视口；待更新提示不能改变列表可视高度或遮挡既有操作。

### 4.5 敏感卡片揭开与瀑布流局部重建

- 发现、在线搜索、收藏库与本地搜索的敏感卡片统一由 `MediaRevealController` + `SensitiveRevealBuilder` 管理揭示状态；点击揭开只更新目标卡片，不调用页面级 `setState`，不重跑 `projectFeed`、不重新分列 `MediaMasonryGrid`、不重建相邻卡片。
- 分级收紧或条目消失导致的撤销在投影阶段通过 `revokeSilently` 完成，避免构建期间触发监听者 `setState`；下一次父级重建时卡片读取新集合。
- `MediaMasonryGrid` 缓存相同条目/列数的分列结果，并在每张卡片外增加 `RepaintBoundary`；新增测试必须同时覆盖“单卡揭开相邻卡片 build 次数不增加”和“相同条目重建不重复估算高度”。
