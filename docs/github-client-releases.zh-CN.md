# GitHub 四端正式构建

四个独立入口均在 Actions 中手动点击 **Run workflow**，选择构建分支。这些入口不监听 push、PR，也不自动提交商店审核；稳定 `vX.Y.Z` tag 另由「BotONE release on tag」一次触发四端发布（见下文「按 tag 发布」）。原有上游发布流程继续关闭；测试包仍使用 `BotONE client test builds`。

| Actions 名称 | 产物 | 保存位置 |
| --- | --- | --- |
| BotONE Android release | 正式密钥签名 APK、AAB | APK 上传独立 GitHub Release；APK/AAB 保留在 Actions 7 天 |
| BotONE iOS release | App Store Connect 分发签名 IPA | Actions 保留 30 天，并上传 App Store Connect；不上传 GitHub Releases |
| BotONE macOS release | Developer ID 签名、公证的 Universal DMG、ZIP | 独立 GitHub Release；Actions 7 天 |
| BotONE Windows release | 暂未签名的 x64 EXE | 独立 GitHub Release；Actions 7 天 |

iOS 的 `build_number` 可留空，默认使用该 workflow 的运行编号。更新已有商店构建时填写比已上传版本更大的编号。App Store 分发 IPA 不能直接安装到普通 iPhone；上传并经 Apple 处理后，通过 TestFlight 安装。

每个桌面端及 Android 使用独立 Release 标签，重试同一次运行会更新其下载文件。不会修改 GitHub 的 Latest 标记，也不接入上游自动更新源；后续更新手动下载安装。

## Repository Variables

在 Settings → Secrets and variables → Actions → Variables 中配置：

| 名称 | 用途 |
| --- | --- |
| EXPO_PUBLIC_API_URL | 默认服务器 HTTPS 根地址；兼容同名 Repository Secret |
| BOTONE_MOBILE_APP_ID | Android/iOS 应用 ID，例如 `work.example.bot` |
| BOTONE_DESKTOP_APP_ID | 桌面应用 ID，例如 `work.example.bot.desktop` |
| CLIENTS_PUBLISH_ENABLED | 设为 `true` 才允许按 tag 自动发布四端客户端；不设或为其他值时 tag 流程的 validate 直接失败 |

## 按 tag 发布

推送稳定的 `vX.Y.Z` tag（例如 `v0.16.5`）会触发一次「BotONE release on tag」，校验通过后同时构建四个客户端。规则：

- `CLIENTS_PUBLISH_ENABLED` 变量必须为 `true`，否则 validate 直接失败，什么都不发布。
- tag 指向的 commit 必须已经在 `main` 上。
- tag 名必须等于根目录 `botone-release.json` 的 `version`，例如 `"version": "0.16.4"` 时只能推 `v0.16.4`。

只按名字推单个轻量 tag：

```sh
git tag v0.16.5 <commit>
git push origin refs/tags/v0.16.5
```

一次 push 超过 3 个 tag 不产生 tag 事件，逐个推。推 tag 会同时出现「BotONE release on tag」和 publish-server-image 两个 run，后者会为同一 commit 生成镜像 `latest`。

iOS 构建号在 tag 流程固定为 major × 1000000 + minor × 1000 + patch，不使用运行编号；同版本手动重传时要填更大的编号。

失败恢复：

- validate 红：什么都没发。开关（`CLIENTS_PUBLISH_ENABLED`）或仓库变量类的原因修好后，在原 run 选 **Re-run failed jobs** 重跑 validate；重推同一 tag 不会产生新的 push 事件。涉及 commit 或版本修正时，删除本地与远端 tag 后在正确的 commit 上重打重推（一次只推这一个 tag）。
- 某个平台构建失败：只允许在原 run **Re-run failed jobs**；任何 **Re-run all** 都会因同名 artifact 已存在而失败。自托管 runner 离线时，取消该 run，手动跑对应平台并选 `runner: hosted`。
- 镜像同步失败：在原 run 重跑失败 job，或手动跑 **Mirror BotONE release to GitCode** 并选 `self-hosted`。
- iOS 上传失败：在原 run **Re-run failed jobs**。构建号已被 Apple 记录且有问题时，手动跑 iOS workflow 填更大的 `build_number`。
- 安装包内容有误需要修正时：版本号随来源独立递增——桌面（macOS/Windows）升 `botone-release.json` 的 `version`，移动端（Android/iOS）升 `apps/mobile/app.json` 的 `expo.version`，互不连带。GitCode 清单在版本号相同时会拒绝内容变化（提示 "already published"），新建同版本 GitHub Release 无法恢复清单，只会让清单继续指向旧包。

构建只修改 runner 的临时 checkout，不将应用 ID、服务器地址或签名资料写回 Git。移动端不连接上游 OTA 或推送项目；既有登录回调协议保持不变。

## 版本号来源

- 桌面端（macOS、Windows）的版本仍来自根目录 `botone-release.json` 的 `version`。
- Android 使用 `apps/mobile/app.json` 的 `expo.version`。BotONE iOS 发布优先使用 `botone-release.json` 的 `iosVersion`，未配置时使用 `expo.version`。
- Android 的 versionCode 由 `expo.version` 按 major × 1000000 + minor × 1000 + patch 推导（例如 `1.0.25` → `1000025`），发布时校验 APK 的实际 versionCode 和 versionName 与该推导一致，不一致则构建失败。
- 每次四端 tag 都会重建 Android；若 `expo.version` 未变，versionCode 相同，清单会拒绝同码的重复发布（防止用同码安装包偷换内容）。因此每次推 tag 发版前必须先递增 `expo.version`。
- iOS 的 `buildNumber` 仍由 workflow 的 `BUILD_NUMBER`（默认运行编号）或 tag 流程的服务端版本推导值决定，与 versionCode 无关。

## Repository Secrets

### iOS

- `APPLE_TEAM_ID`
- `IOS_DISTRIBUTION_P12_BASE64`
- `IOS_DISTRIBUTION_P12_PASSWORD`
- `IOS_MAIN_PROFILE_BASE64`
- `IOS_WIDGET_PROFILE_BASE64`
- `IOS_SHARE_PROFILE_BASE64`
- `IOS_NOTIFICATION_PROFILE_BASE64`
- `APP_STORE_CONNECT_API_KEY_BASE64`：完整 App Store Connect 团队 API `.p8` 文件的 Base64
- `APP_STORE_CONNECT_KEY_ID`：Key ID 原文
- `APP_STORE_CONNECT_ISSUER_ID`：Issuer ID 原文

四个描述文件均使用 App Store Connect 分发类型，分别对应主应用、`.widgets`、`.expo-sharing-extension`、`.notifications`。需要与同一个分发证书和 Team 匹配，并启用原生项目使用的能力。`.widgets` 与分享扩展的 App Group 均为 `group.<BOTONE_MOBILE_APP_ID>`，对应描述文件都需要启用该 App Group。构建校验描述文件有效期、应用 ID、Team 和证书；临时钥匙串和导入文件在结束时清理。

先在 App Store Connect 创建对应 Bundle ID 的 App，并确认协议已接受、API 密钥具有该 App 的上传权限（如 App Manager）。上传使用 Xcode 自带的 `altool`，不需要 Expo 账户或 `ASC_APP_ID`；可以复用 macOS 的同名 API Secrets，但密钥必须具备上传权限。临时 `.p8` 文件只允许当前用户读写，并在上传结束或失败时清理。

#### 上传与复用已有 IPA

在 **BotONE iOS release → Run workflow** 中选择分支：

- `source_run_id` 留空：构建、保留 IPA，然后上传 App Store Connect。
- `source_run_id` 填成功构建的 Actions **run ID**：跳过构建，上传那次运行的 IPA。ID 是运行详情 URL 中 `/actions/runs/` 后的数字，不是 `#6` 这样的运行编号。来源必须是当前仓库、所选分支中本 iOS 工作流成功完成的手动运行，且产物尚未过期。此模式忽略 `build_number`。

上传失败时可只重跑失败的 upload job，或填写原成功构建的 run ID。Apple 不接受重复的版本/构建编号；上传超时或网络中断后，先检查 App Store Connect 的构建列表，再决定是否重试。需要生成新 IPA 时增加 `build_number`。

上传成功后等待 Apple 处理，在 App Store Connect → TestFlight 补充出口合规信息并分配内部测试员；iPhone 使用 TestFlight 接受邀请安装。上传流程不分配测试员、不提交 App Review，也不会自动上架；截图和商店资料准备好后再手动提交审核。

### macOS

- `MACOS_DEVELOPER_ID_P12_BASE64`：带私钥的 Developer ID Application P12
- `MACOS_DEVELOPER_ID_P12_PASSWORD`：P12 密码原文
- `APP_STORE_CONNECT_API_KEY_BASE64`：公证 API `.p8` 文件的 Base64
- `APP_STORE_CONNECT_KEY_ID`：Key ID 原文
- `APP_STORE_CONNECT_ISSUER_ID`：Issuer ID 原文

兼容已配置的上游名称 `DESKTOP_MAC_CSC_LINK`、`DESKTOP_MAC_CSC_KEY_PASSWORD`、`APPLE_API_KEY_ID`、`APPLE_API_ISSUER`，优先使用上面的名称。

### Android

- `ANDROID_KEYSTORE_BASE64`：JKS/keystore 文件 Base64
- `ANDROID_KEYSTORE_PASSWORD`：keystore 密码原文
- `ANDROID_KEY_ALIAS`：密钥别名
- `ANDROID_KEY_PASSWORD`：密钥密码原文

已发布的应用必须继续使用匹配的签名密钥；首次发布才创建新密钥。不会使用测试 keystore 代替缺失的正式签名。

### Windows

当前暂不签名，仅需配置通用的 `EXPO_PUBLIC_API_URL` 和 `BOTONE_DESKTOP_APP_ID`，无需 Azure 签名参数或 `desktop-release` environment。生成的 EXE 上传独立 GitHub Release，并注明未签名；Windows 可能显示未知发布者或 SmartScreen 提示。

这些流程不需要 `EXPO_TOKEN`、`DESKTOP_PUBLISH_ENABLED` 或 `MOBILE_PUBLISH_ENABLED`。

## GitCode 下载镜像

GitHub 上发布的 Android APK、macOS DMG 和 ZIP、Windows EXE 会原样同步到 GitCode。同步使用同一个 tag，并在完成后从 GitCode 匿名下载附件，核对文件大小和 GitHub 记录的 SHA-256。

1. 确认 [GitCode 的 BotONE 项目](https://gitcode.com/foxtwobao/botone) 是公开、可写的普通仓库。若尚无 `main`，创建一个初始分支即可，例如添加 README。用于同步的账号需要能推送 `botone-*` tag、创建 Release、上传附件，以及更新 `main` 中的 `latest.json`。
2. 在 [GitCode 的访问令牌设置](https://docs.gitcode.com/docs/help/home/user_center/security_management/user_pat/) 生成有项目写权限的个人访问令牌。
3. 在 [GitHub Actions 设置](https://github.com/foxtwobao/botone/settings/secrets/actions) 创建 Repository secret `GITCODE_TOKEN`，并在 Variables 页创建 `GITCODE_USERNAME`，填令牌所属的 GitCode 用户名。

配置后，三个平台的新发布会自动同步。macOS 的同步任务使用托管 macOS runner，Android 和 Windows 使用托管 Linux runner。也可以在 Actions 手动运行 **Mirror BotONE release to GitCode**，填入已发布的单平台 GitHub tag，补传或重试无需重新打包。手动运行时可选 `hosted`、`hosted-macos` 或 `self-hosted`。已存在的同名附件会重新校验。若字节不一致，请用新的 GitHub Release 发布修正后的安装包。

## BotONE 应用内更新

Android 和 macOS 发包默认仍使用自托管 runner。它们离线时，手动运行发包流程并选 `runner: hosted` 可继续打包。

GitCode 安装包通过完整校验后，发布任务才更新 GitCode `main` 分支根目录的 [latest.json](https://raw.gitcode.com/foxtwobao/botone/raw/main/latest.json?preview=0)。三端共用这份 JSON，各自读取 `android`、`macos`、`windows` 字段。发布单个平台时，其他平台的版本和下载地址会保留。发布任务只提交 `latest.json`，独立于 GitHub 源码。只有带更新元数据的构建能推进清单。
Android 正式包版本来自 `apps/mobile/app.json` 的 `expo.version`（独立于桌面/服务端的 `botone-release.json`）；清单按 Android 的 `versionCode`（major × 1000000 + minor × 1000 + patch）推进更新。macOS 和 Windows 版本仍来自 `botone-release.json` 的 `version`。每个平台用 `url`、`size`、`format`、`sha256` 描述更新包，用 `downloadUrl`、`downloadSize`、`downloadFormat`、`downloadSha256` 描述安装包。签名方式在 `verification.kind` 声明。

客户端遇到直读地址不可用时，会尝试通过 GitCode API 读取同一份清单。

- **Android**：启动及回到前台时检查新版，按实际 APK 的 `versionCode` 比较。用户确认后下载 APK，再由系统确认安装。更新必须沿用安装包的包名和签名证书。
- **macOS**：`macos.url` 指向客户端更新使用的签名、公证通用 ZIP。`macos.downloadUrl` 和 `macos.downloadSize` 提供首次安装的通用 DMG 地址和字节数。单架构构建也读取通用频道，只有通用版发包能推进清单。
- **Windows**：在应用内下载并验证更新包签名。发布任务用 Actions Secret `BOTONE_WINDOWS_UPDATE_SIGNING_KEY` 签名，应用用内置公钥核验。这个签名供 BotONE 更新器验证，Windows 系统仍可能提示未知发布者。

启用前用发行构建连续验证两个递增版本。已有用户需手动覆盖安装一次带更新源的构建。Windows 更新私钥应保留在发布环境中，并在轮换前先把新公钥随受旧公钥信任的版本发给用户。
