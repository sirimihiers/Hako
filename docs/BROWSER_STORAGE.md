# 浏览器与本地存储边界

## 浏览器缓存与清理

设置 → 内容来源 → 浏览器与缓存：图片内存、Hanime1 列表文件和本地收藏占用分列。WebView 缓存由系统 WebView / WebKit 管理，无法单独统计。

- **清缓存**：清理图片内存、Hanime1 列表缓存等；不会清 Cookie、原图文件、收藏或系统相册。
- **清 Cookie**：需要确认，并同步退出 Hako 保存的 Pixiv / X 登录，不影响系统浏览器；应用会尝试清理 WebView Cookie，失败时显示提示。
- **清网页存储**：按平台能力显示，清理 WebView 本地存储、会话存储、IndexedDB、WebSQL 等（具体由系统实现决定），不清 Cookie。
- **清浏览历史 / 搜索历史**：与 Cookie、缓存分开操作；无痕模式下不写入新的浏览历史、视频进度与近期搜索标签，已有记录保留。
- **空白页设置**：可设置内置网页打开为空白页；明确传入的登录链接和作品链接不受影响。
- **已加载媒体**：只显示当前页面已加载的资源记录，不拦截网络、不显示或复制原地址、不从此列表保存；换页后旧记录失效。
- **页面前进/后退与扫描结果**：不保存为浏览历史。

## 本地存储位置

- **应用支持目录**：`sources_prefs.json`、`sources_session_revocations.json`、`video_playback_progress.json`、`custom_blocked_tags.json`、`sensitive_blur_prefs.json`、`network_proxy.json` 等。
- **应用文档目录**：`saved.sqlite`、`saved_files/<sha256>`、可选 `.thumb`、`saved_tmp/`。
- **系统安全存储**：Pixiv / X 会话（Android Keystore + AES-GCM、iOS Keychain、Windows DPAPI）；公开配置不包含 Cookie。
- **系统相册 / 下载目录**：用户主动保存或导出的媒体文件；卸载应用不会自动删除。

更多数据流、备份与第三方请求说明见 [PRIVACY.md](../PRIVACY.md) 与 [ARCHITECTURE.md](ARCHITECTURE.md)。
