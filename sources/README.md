# 给 Hako 适配一个站点

从工程根目录运行。首次使用先执行 `flutter pub get --enforce-lockfile`。日常调试只需要 Dart 和脱敏的本地响应，不启动应用、模拟器或站点会话。

## 从现有站点开始

| 想验证的部分 | 修改位置 | 命令 |
| --- | --- | --- |
| Iwara 图集和视频列表的嵌套 JSON、标签、作者、时长、翻页 | [adapter.dart](iwara/adapter.dart) · [用例](iwara/cases.json) | `dart run tool/source_kit.dart test sources/iwara` |
| ExHentai 单个画廊的 HTML、分类、标签、登录页识别 | [adapter.dart](exhentai/adapter.dart) · [用例](exhentai/cases.json) | `dart run tool/source_kit.dart test sources/exhentai` |
| JSON 列表、搜索、游标、跨域图片和多图详情 | [规则](example-gallery/source.json) · [用例](example-gallery/cases.json) | `dart run tool/source_kit.dart test sources/example-gallery` |
| 静态 HTML 视频列表、播放链接与文件下载条件 | [规则](example-video/source.json) · [用例](example-video/cases.json) | `dart run tool/source_kit.dart test sources/example-video` |

前两项是**开发中的元数据解析器**，只有合成响应回放。没有接入真实登录、媒体解析、播放或保存。Iwara 样例按[公开的元数据结构说明](https://huggingface.co/datasets/KaggleWebui/iwara_metadata/blob/main/README.md)设计，忽略私有作品，文件描述和播放器入口不产生下载授权。ExHentai 样例按[画廊地址与标签约定](https://ehwiki.org/wiki/API)构造假路径，读取详情标签，评分星级不作为内容分级。真实站点返回结构还需要在有访问权限的环境核对。

后两项是可以打包的完整规则示例，使用 `.example` 合成域名。每份规则对应一种媒体类型，正式使用前要替换域名、接口和样本。

## 新建普通站点

先看接口返回了哪些字段。以下命令只打印 JSON 路径与类型或 HTML 元素与属性名。JSON 数组取首个成员，输出最多 100 行。

```sh
dart run tool/source_kit.dart inspect sources/iwara/fixtures/list.json
dart run tool/source_kit.dart inspect sources/exhentai/fixtures/gallery.html
```

新建时选择一种模板。最后一项只写主机名。省略主机名会生成合成域名，已有目录不会被覆盖。

```sh
dart run tool/source_kit.dart create sources/my-art json image gallery.example
dart run tool/source_kit.dart create sources/my-clips html video video.example
dart run tool/source_kit.dart create sources/my-board booru image board.example
```

1. 修改 `source.json`。确定稳定的 `id`、`baseUrl` 和精确的 `mediaHosts`。Booru 模板可选 `danbooru`、`moebooru`、`gelbooru`。
2. 将最小脱敏响应放入 `fixtures/`，按原站协议保留字段类型。在 `cases.json` 写出人工核对的期望结果。原始响应放在仓库外，不保留会话、个人资料、签名地址和私有内容。
3. 运行单站回放，修复失败的字段或路径。也可以传入临时响应替换第 1 条用例的列表输入，原测试文件保持不变。
4. 全部通过后按需打包。站点结构变化时，先用新样本复现问题，再改规则、递增版本并重新跑用例。

```sh
dart run tool/source_kit.dart validate sources/my-art
dart run tool/source_kit.dart inspect sources/my-art
dart run tool/source_kit.dart inspect sources/my-art sources/my-art/fixtures/list.json 1
dart run tool/source_kit.dart test sources/my-art
dart run tool/source_kit.dart pack sources/my-art
```

`validate` 可单独检查清单文件。指定目录时也检查用例格式和样本路径。`inspect` 显示解析结果的字段名、条数、翻页和候选保存状态，不比较断言。`test` 复用应用的 `PluginFeedSource`、请求构造、域名检查、内容规则和详情复核，传输层只提供样本，不发网络请求。测试错误定位到用例序号和字段，例如 `my-art #1 · expect.items[0].title 不匹配。`

`pack` 先运行回放，只有清单会进入 `build/sources/<id>-<version>.hakosource`。同版本内容不同会拒绝覆盖。该命令不打包代码、测试数据或凭据。用 `dart run tool/source_kit.dart test sources/` 或 `pack sources/` 处理整个目录的直接子目录。批量打包跳过仅解析的站点，单独尝试打包仅解析的站点会失败。

### 配置与断言速查

- `rules.browse`、`rules.search` 是同站路径。搜索包含 `{query}`。页码从 1 开始，偏移从 0 开始，游标首次为空。分页选 `none`、`page`、`offset`、`cursor` 或静态 HTML 的 `link`，按模式使用 `{page}`、`{offset}`、`{cursor}`、`{limit}` 和 `next`。
- `rules.items` 定位列表。JSON 的 `$` 指根，字段路径从每条记录开始，例如 `user.name`、`tags.*.id`。HTML 从每个条目内取后代元素，`.tag` 取文本，`.file@href` 取属性。`fields` 至少映射 `id`、`rating`、`tags` 和 `media` 或 `images`。详情按 `detail` 中的 `{id}` 请求，使用 `detailFields`。
- 每个用例的 `file` 和 `detailFile` 只写 `fixtures/` 下的文件名。用 `channel` 指定多频道中的一个，`query` 填远端查询，`cursor` 填该页的输入游标。`request`、`detailRequest` 校验请求路径和已编码参数。详情样本只配一件列表作品。视频详情用例校验站方是否确认了同一下载文件。
- `expect.items` 按顺序和数量比较，每件作品仅比较写出的字段。可检查 `id`、`kind`、`title`、`creator`、`tags`、`rating`、`page`、`media`、`preview`、`images`、`detailTags`、`save` 等。`save` 表示当前候选资格，实际写盘仍受应用复核。分页检查 `next`，明确的空页写 `"items": []`。部分失败要明确写 `"incomplete": true`，预期解析失败可写 `"expect": {"failure": "parseError"}`。每站至少要有一个成功返回作品的用例。

## 需要写 Dart 的站点

遇到分级枚举转换、条件分支、嵌套结构不固定等情况，先单独调试解析函数。

```sh
dart run tool/source_kit.dart create sources/my-site dart
```

按命令输出，在 [parsers.dart](../tool/source_kit/parsers.dart) 增加一行导入和一行注册，然后编辑站点目录中的 `adapter.dart`。每次改完执行 `dart run tool/source_kit.dart test sources/my-site`。

入口为 `RuleResult parse(PluginResponse response)`，返回 [PluginRow](../lib/features/discover/data/plugins/normalize/plugin_row.dart) 列表和可选的下一页游标。用例里的 `request` 此时提供合成响应的路径。仅解析阶段验证 ID、标签和分级，不能证明网络、文件地址或保存权限可用。工具只编译显式注册的代码，清单无法加载脚本。需要登录或专用播放器的来源仍要按[原生来源契约](../docs/SOURCES.md#7-新来源适配器模板)接入并单独验收。
