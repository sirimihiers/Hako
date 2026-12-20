# Hako UI 等效组件化：验收记录

## 基线与迁移

- 起点：`feat/artist-profile-follow`，提交 `644e6b7`，并包含执行开始时的本地修改。基线分析无问题；原有 244 项 Flutter 测试通过。
- 依赖方向：页面保留自己的查询、滚动、来源和保存状态，调用 `shared/` 展示组件；后者复用 `design_system/` 的原主题、交互与令牌。旧导入路径只是重新导出，不维护两套代码。
- 发现／筛选／已保存共用页面骨架、媒体卡片和瀑布流。在线与本地继续沿用各自的缩略图、请求头、比例、排序、分页以及详情、播放、保存回调。
- 发现和筛选复用标签与来源树。发现来源菜单现在先编辑草稿，点“完成”才应用、点外面或关闭则取消；标签包含、排除、OR 与原生滚动逻辑未改。
- 未接入新视频源、Pinterest、OneDrive 或改动数据库。未更换 iOS 原生液态玻璃判断、底栏实现或 Android 打包配置。

## 验证入口

```sh
flutter analyze
flutter test
flutter test test/shared/hako_foundation_golden_test.dart test/features/discover/discover_page_golden_test.dart
flutter run --debug -t lib/dev/component_lab/main.dart
flutter test test/features/saved/library_pages_golden_test.dart
flutter test -d <iOS模拟器ID> integration_test/liquid_glass_shell_test.dart
flutter test -d <iOS模拟器ID> integration_test/video_playback_test.dart
```

同一 Flutter 渲染器、固定 450×550 尺寸、离线素材和浅／深色的基线位于
[`test/shared/goldens`](../test/shared/goldens)，覆盖终端背景、图片／视频卡、筛选球和标签。
实际发现页另用模拟订阅源和合成缩略图，在 430×790 的固定 Flutter 界面比较了页面和已打开的来源浮层，基线位于 [发现页与菜单 Golden](../test/features/discover/goldens)。另外用假收藏库和合成媒体，对收藏页、图片详情及本地搜索结果进行了比较，见 [收藏与搜索 Golden](../test/features/saved/goldens)。所有基准都由改造前工作树生成，改造后通过逐像素对照。

这些不是原生 iOS 玻璃、生产页面全套截图或性能测量。不要用更新 golden 忽略差异。

## 结果

| 验证 | 结果 |
| --- | --- |
| Flutter 依赖 | 隔离副本 `flutter pub get --offline` 成功，无依赖变更 |
| 静态分析 | `flutter analyze --no-pub` 无问题 |
| 测试 | 完整套件 265 项通过；额外的发现页／来源弹窗及收藏／搜索／详情测试各通过 1 项，共 5 张对照图 |
| 视觉比对 | 浅／深组件、发现页／来源弹窗、收藏页／图片详情／本地搜索，共 7 个固定画面通过逐像素比对 |
| 调试入口 | Component Lab 3 项交互测试通过，生产入口和导航没有引用 Lab |
| iOS | 同一 iPhone 17 / iOS 27.2 模拟器：改造前后各通过 3 项原生导航集成测试，含 Liquid Glass 底栏／留白、低版本分支和发现页进入浏览器。发现页加载态真实截图前后文件一致。视频重试在同一 iPhone 17 / iOS 27.2 模拟器通过 4 项：MP4 进度、HLS 分段、失败提示、发现→详情→真实播放。仅用测试夹具的本地服务与素材。另用隔离采集用例保存媒体详情和实际解码的截图。 |
| Android／Windows | Android ARM64 Flutter Release AOT 与原生资源 assemble 已通过。完整 Gradle 编译重试已越过官方 Maven 的 TLS 错误，但在下载 59.72 MB 的 Kotlin 编译器依赖时达到时限，没有运行到应用 Kotlin 编译；无 Android 设备／虚拟设备烟测，Windows 未实跑。 |

## 下一道门槛

视觉精修（M2）只在 M1 的同设备、同数据截图和可用平台流程通过后开始。
依次检查发现、筛选、收藏、来源弹窗、媒体详情和视频播放；记录没有设备或工具链的部分。

## M2 背景对照（仅在独立 Lab 测试，未改变正式界面）

- 鹰角[官方活动预告](https://ak.hypergryph.com/news/4913.html)第六节及其[罗德岛动态频道配图](https://web.hycdn.cn/upload/image/20261124/25fcb7c80f9bbeeb6af25e3ad237ab9c.png)已核对。并找到[官方微博的功能介绍](https://sina.cn/news/detail/5371360495799918.html)。宣传配图不当作完整页面或动效规范。
- 第一轮只在 Lab 比较背景：保留冷灰、透视消失点和青绿色卡片层级，让网格中段降低对比度，保留边缘透视感。使用同一组素材对照浅色／深色和窄屏；不复制游戏图片、文字或标志，也不在审核前替换主界面。

- 结果：A 保持原样；B 只减弱地面网格中央，背景色、边缘、透视几何和其它装饰未变。浅／深两组 430×790 截图已保存。8 项定向测试通过（含 A/B 切换、局部像素断言、原有 Lab 测试及原版默认 Golden）。A/B 补丁保留为独立候选，未应用到原项目。

## M2 媒体卡片对照（保留 A）

- 背景评审选择 A（现版），不再应用淡网格候选。
- 卡片 A 为默认现版；卡片 B 收紧标头，减少作者浮层和来源行的视觉重量，强调标题；保持原媒体比例、播放入口与内容遮盖。用同一对合成封面，分别渲染浅色和深色的 430 dp A/B 对照。
- [官方功能介绍](https://sina.cn/news/detail/5371360495799918.html)作为内容层级参考，不复用官方素材。15 项定向测试通过，覆盖预览切换、浅／深色、160% 文字、遮盖与语义，以及原版 Golden；静态分析无问题。预览和候选补丁保存在下载目录的 `Hako-M2-卡片对照`，没有应用到提交或正式页面。
- 卡片评审选择 A（现版）。B 仅保留为候选，不进入正式页面。

## M2 连续预览：筛选与宽屏

背景和媒体卡片保留正式界面的 A 版。另完成五组相互独立的 Lab 候选：筛选球选中态、来源菜单层级／草稿、顶栏下的标签／重置分区、播放进度触控区，以及收藏／画师的宽屏布局。所有候选仍是预览，未应用到正式界面。

下载目录 `Hako-M2-连续预览` 中有完整截图、单项补丁和测试说明。筛选与顶栏沿用原有逻辑和原生 iOS 玻璃；播放对照只验证控件显示与回调；宽屏仍须接入真实数据、保持缩放前滚动位置，并验证 Windows 键鼠行为。Android 完整 Gradle 状态未变。
