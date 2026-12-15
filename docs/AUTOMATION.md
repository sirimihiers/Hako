# Hako 自动化与发布安全说明

本文档覆盖仓库内的敏感信息检查、Pull Request 检查、Android tag 构建与人工批准后的发布流程。所有自动化只使用源码、GitHub 内置令牌和仓库维护者配置的 Android 签名材料，不引入第三方扫描服务，也不上传私人 API 凭据。

## 1. 敏感信息检查

### 本地提交前钩子

在仓库根目录执行一次即可启用：

```sh
git config core.hooksPath .githooks
```

取消启用：

```sh
git config --unset core.hooksPath
```

`.githooks/pre-commit` 调用 `python3 tool/secret_scan.py --staged`，只读取 Git **暂存区快照**中的新增、复制、修改、重命名文件：

- 不读取未暂存修改、未跟踪文件或工作区内容；
- 只读取暂存 blob，不会因为工作区临时内容误报；
- 不访问网络，不调用第三方服务，不打印命中的密钥值；失败时只输出 `路径:行号: 规则名`；
- 需要本机有 `python3`（Python 3.9+ 标准库）与 `sh`；
- `git commit --no-verify` 可以绕过本地钩子，但 CI 仍会扫描已提交快照。

规则包含：

- 常见服务令牌与访问密钥（GitHub、AWS、Google、Slack、Stripe、OpenAI、Anthropic、npm、PyPI、SendGrid、Telegram）；
- PEM/OpenSSH/PGP 私钥块、DeviantArt 客户端凭据赋值，以及高置信度的 `client_secret` / `api_key` / `password` 等硬编码赋值（常见示例占位符会被忽略）；
- 敏感文件名：`key.properties`、`.env` / `.env.*`（`.env.example`、`.env.sample`、`.env.template` 除外）、`*.jks`、`*.keystore`、`*.p12`、`*.pfx`、`*.p8`、`*.mobileprovision`、`*.provisionprofile`、`*.ppk`、`id_rsa` 等。

CI 在每次运行中执行 `python3 tool/secret_scan.py --tree HEAD`，扫描当前提交的完整树快照；同样不打印命中值、不联网。`tool/secret_scan_test.py` 使用运行时拼接的虚构密钥验证正反例、仅暂存快照语义、钩子阻断、无外传和无打印；测试文件本身不包含可被扫描器命中的字面密钥。

本地自检：

```sh
python3 -m unittest discover -s tool -p '*_test.py'
python3 tool/secret_scan.py --tree HEAD
```

## 2. CI 检查与权限矩阵

`.github/workflows/ci.yml` 保留固定版本依赖与全量检查：

- Flutter 固定为 `3.50.1`，并校验提交 `ae9b586f34a8443573f82ef57c3bf914a908cbf7`；
- Action 固定到完整提交 SHA：`actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1`（v7.0.1）、`actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02`（v4.6.2）；
- 依次执行脱敏密钥扫描、自动化工具测试、`flutter pub get --enforce-lockfile`、`git diff --check`、`flutter analyze --no-pub --fatal-infos`、`flutter test --no-pub`、`make -n apk`；手动触发时额外执行 `make -n apk-preview`；
- 所有 job 均为 `contents: read`，检出设置 `persist-credentials: false`，CI 工作流不引用任何 `secrets`。

| 事件 | 来源 | 令牌权限 | 密钥 | 行为 |
| --- | --- | --- | --- | --- |
| `push` | 同仓库分支或标签（含源码发布标签） | `contents: read` | 无 | 全量只读检查与测试；不打包、不签名、不发布 |
| `pull_request` | 同仓库 PR | `contents: read` | 无 | 全量只读检查与测试 |
| `pull_request` | 外部 Fork PR | 只读，无仓库写权限 | 无 | 全量只读检查与测试；不受信代码不在特权上下文运行 |
| `workflow_dispatch` | 维护者手动运行 | `contents: read` | 无 | 同 `push`，并额外检查 `make -n apk-preview` |

外部 Fork PR 使用普通 `pull_request` 事件而不是 `pull_request_target`，不会获得仓库写令牌或任何密钥，检出也不保留凭据。首次贡献者的 Fork PR 可能仍需维护者批准后才能运行工作流，这是 GitHub 的默认保护。

测试失败时仅上传 `test/**/failures/*.png`（测试生成的合成 golden 差异图），保留 3 天，不包含密钥或真实数据。

### Hosted macOS 视觉基线说明

仓库为 GitHub 托管 macOS 上的搜索页保留独立基线 `test/features/saved/goldens/search_local_offline_github_macos.png`，仅在 `Platform.isMacOS && GITHUB_ACTIONS == 'true'` 时选用；本地仍与 `search_local_offline.png` 逐像素比较。`test/support/hosted_mac_golden.dart` 的允许范围保持原值：最多 48 个像素、不超过画面 0.02%、RGB 单通道差不超过 7、透明度必须一致，未放宽断言。不要覆盖基线或增大容差；如未来出现新的 hosted 差异，先下载失败附件区分布局回归、未稳定帧与渲染差异，再决定修复或申请重录。

## 3. Android tag 构建与人工批准发布

### 标签与触发边界

- Android 产物标签格式：`android-v<主>.<次>.<修订>[-预发布]`，例如 `android-v0.4.0`、`android-v0.4.0-beta.1`。
- `.github/workflows/android-tag-build.yml` 只监听 `push` 标签 `android-v*`，仅构建与验证，**不上传 Actions artifact、不创建 Release**。公开仓库的 Actions artifact 可能在批准前被下载，因此不在批准前保留构建产物。
- 只做源码的发布使用普通 `v*` 标签（或其他非 `android-v*` 标签）：不会触发 Android 打包、签名或发布工作流；`ci.yml` 的 `push` 只会执行只读测试与 `make -n apk` 干跑检查，不产生 APK、不使用签名密钥、不发布 Release。
- `.github/workflows/android-release.yml` 只支持 `workflow_dispatch`，没有任何 `push` / 标签 / PR 自动触发路径；未经过人工触发、显式确认和环境批准，不会上传到 Release 或产生公开下载。

### 签名构建与校验

`tool/build_signed_apks.sh` 由两个 Android 工作流调用，按 `Makefile` 现有约定执行：

1. 先检查全部签名配置与预期证书指纹存在且格式合法；缺失时在构建前失败；
2. 拒绝检出目录中存在 `android/key.properties`，避免文件配置与 CI 环境变量混用；
3. 使用 `umask 077` 把 `HAKO_KEYSTORE_BASE64` 解码到 `$RUNNER_TEMP` 下的临时文件，退出时用 `trap` 删除；脚本不启用 xtrace，不打印密钥、密码或 base64 内容；
4. 只以 `HAKO_CHANNEL=release` 运行 `make apk HAKO_BUILD_FLAGS="--dart-define=HAKO_CHANNEL=release"`，生成 `arm64-v8a`、`armeabi-v7a`、`x86_64` 三个独立 Release APK；构建前清除 `DEVIANTART_CLIENT_ID` / `DEVIANTART_CLIENT_SECRET` 环境变量，不传递任何私人 API 凭据；
5. 逐个复核 `lib/*` 仅含目标 ABI；使用 Android SDK 的 `apksigner verify --print-certs` 验证签名，要求恰好一个签名证书、证书 DN 不含 `Android Debug`、证书 SHA-256 指纹（去除冒号、忽略大小写）与固定预期值完全一致；无配置或 Debug 签名必然阻断；
6. 仅在三包全部通过后，在 `build/app/outputs/flutter-apk/SHA256SUMS.txt` 写入三包 SHA-256 校验值。

构建脚本失败时只输出缺失变量名、ABI 或证书校验错误，不输出任何密钥值。

### 人工批准发布流程

`.github/workflows/android-release.yml` 的 `preflight` job 先执行 `python3 tool/android_release.py preflight`：

- 必须由 `workflow_dispatch` 触发且来源为 `refs/heads/main`；
- 输入 `tag` 必须符合 `android-v*` 严格格式，`tag_sha` 必须是 40 位小写十六进制提交 SHA；
- 输入 `confirm` 必须严格等于 `RELEASE <tag> <tag_sha>`；
- 通过 GitHub API 解析标签（兼容轻量标签与附注标签），要求解析出的提交 SHA 与 `tag_sha` 完全一致；
- 通过 GitHub API 检查环境 `android-release`：必须已存在、包含至少一个非空 `required_reviewers` 保护规则，且部署分支策略受限（受保护分支，或自定义策略明确允许 `main`）。环境不存在、没有审批人、没有分支限制都会直接失败，**不会因为环境未配置而自动放行**。

`release` job 依赖 `preflight`、引用 `environment: android-release`，在 GitHub 要求维护者批准环境部署后才开始：

- 再次校验工作流事件与 `refs/heads/main`；
- 按已校验的标签检出，并校验 `HEAD` 等于 `tag_sha`，防止标签在批准前后被移动；
- 批准后再次调用 `python3 tool/android_release.py check-environment` 复核环境仍受保护；
- 重新执行 `tool/build_signed_apks.sh` 构建并验证三个 APK（批准前没有任何产物可下载）；
- 用内置 `GITHUB_TOKEN`（`contents: write`）先创建草稿 Release，上传三个 APK 与 `SHA256SUMS.txt`，再发布；若同名 Release 已存在则失败，不覆盖历史发布。

### 首次配置清单（由维护者手工完成）

1. **仓库 Secrets**（不要写入源码、日志或提交）：
   - `HAKO_KEYSTORE_BASE64`：正式 release keystore 的 Base64 单行内容（例如离线执行 `base64 -w0 <keystore> | tr -d '\n'`，不要回显到终端历史或日志）；
   - `HAKO_KEYSTORE_PASSWORD`：keystore 密码；
   - `HAKO_KEY_ALIAS`：密钥别名；
   - `HAKO_KEY_PASSWORD`：密钥密码。

   两个 Android 工作流都需要读取这些 Secret，请配置为仓库（或组织）级 Secrets；不要只放在受保护环境里，否则自动 tag 构建无法读取。限制仓库写入与标签创建权限。

2. **仓库变量** `HAKO_ANDROID_CERT_SHA256`：固定预期正式签名证书的 SHA-256 指纹（64 位十六进制，可带冒号，脚本会规范化）。可在离线环境对已签名包执行 `apksigner verify --print-certs build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`，或对 keystore 执行 `keytool -list -v -keystore <keystore> -alias <alias>` 获取（不要将密码直接写在命令行参数中）。变量缺失或格式错误时构建直接失败。

3. **环境** `android-release`（Settings → Environments → New environment）：
   - Required reviewers：至少添加一名维护者（建议同时开启 Prevent self-review，除非只有一名维护者）；
   - 建议取消 Allow administrators to bypass configured protection rules；
   - Deployment branches and tags：选择 Selected branches and tags 并添加 Branch 规则 `main`（或启用 Protected branches 且 `main` 已受保护）；
   - Wait timer 可选。环境保护规则与私有仓库可用性受 GitHub 套餐限制，公开仓库免费计划即可使用。

4. **分支与标签保护**：
   - 保护 `main`（要求 PR、限制强推与直接推送），并用 `CODEOWNERS` 覆盖 `.github/workflows/`；
   - 为 `android-v*` 标签设置规则，只允许维护者创建/移动/删除标签；
   - 限制可以批准 `android-release` 环境部署的人员；定期审计 Secrets 并在疑似泄露时立即轮换。

5. **发布操作**：
   - 推送 `android-vX.Y.Z` 标签，确认 `Android tag build` 成功（该工作流只验证，不发布）；
   - 在 Actions 中于 `main` 分支手动运行 `Android release (manual)`，填写标签、`git rev-parse <tag>^{commit}` 得到的完整提交 SHA，以及完全一致的确认短语 `RELEASE <tag> <sha>`；
   - `preflight` 通过后，指定维护者在 `android-release` 环境审批部署；
   - 审批通过后工作流重新构建、校验签名并发布 GitHub Release，核对三个 ABI 的 APK 与 `SHA256SUMS.txt`。

### 验证范围

本地可验证项（不需要远端操作或真实密钥）：

- `tool/secret_scan.py` 的虚构密钥正反例、仅暂存快照语义、钩子阻断、无打印无网络与树快照扫描；
- `tool/android_release.py` 的分发校验、标签 SHA 绑定、附注标签解析、环境/审批人/分支策略 fail-closed、签名输出与 Debug/多签名者/指纹不匹配拒绝；
- `tool/build_signed_apks.sh` 的语法、缺失配置与非法 Base64 在构建前阻断、不打印敏感值、无 xtrace、不传私人 API 凭据；
- 三个工作流的 YAML 语法与静态策略测试（Action 全部 40 位 SHA 固定、无 `pull_request_target`/`workflow_run`、Fork PR 只读无 Secrets、Android 工作流无 artifact 上传、发布仅 `workflow_dispatch` 且绑定受保护环境）。

托管与分发边界（需仓库启用或维护者配置后确认）：

- 远端推送、标签创建、`workflow_dispatch`、环境审批、GitHub Release 与真实发包均未执行，也未接触真实签名密钥或凭据；
- 公开仓库的托管 macOS CI 结果尚未验证，hosted 基线需在真实 GitHub Actions 上确认；
- Android tag 构建与人工发布工作流尚未在托管 Ubuntu runner 上实际运行，Android SDK 37 / build-tools 安装、Gradle 构建耗时、`apksigner` 路径、`gh release` 命令与真实 GitHub API 环境权限仍需实际演练；
- 真实签名证书指纹比对、正式签名 APK 的安装/覆盖升级/备份恢复与真机行为未验证；
- Windows、iOS 构建与设备测试不在上述自动化范围内。
