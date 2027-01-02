# Workflow 开关与手动镜像构建

保留上游 workflow 文件，通过 GitHub **Actions → 对应 workflow → 菜单 → Disable workflow** 暂停不使用的服务。禁用设置保存在 GitHub，不出现在 Git diff 中；恢复时选择 **Enable workflow**。禁用不删除历史记录，也不取消已经开始的运行。

## 暂停的可选流程

| Workflow 文件 | 暂停原因 |
| --- | --- |
| `preview-build.yml`、`preview-deploy.yml`、`preview-cleanup.yml` | 暂不使用 PR 临时预览站，避免额外构建预览镜像；以后恢复预览前先配置服务和清理流程 |
| `issue-triage.yml` | 暂不使用 AI Issue 分类 |
| `release-mobile.yml`、`release-google-play.yml`、`release-android-apk.yml`、`release-desktop.yml` | 尚未接入自己的正式签名、商店及发布配置，测试包使用单独的手动流程 |
| `publish-playwright-report.yml` | 暂不使用外部截图报告发布；CI 的测试及截图 Artifact 保留 |
| `weekly-dependencies.yml`、`model-catalog-bump.yml` | 暂不使用自动依赖更新 |
| `nightly-verification.yml` | 暂不运行每日扩展验证 |
| `review-bot.yml` | 暂不使用评审机器人的切换逻辑；不控制独立安装的 GitHub App |

以上共 13 个 workflow。恢复前同时核对所需凭据和 Repository variables；workflow 的启用状态与 `*_ENABLED` 变量是不同的开关。不要为恢复一项服务开启所有发布变量。

## 保留的检查和工具

保留 `ci.yml`、`playwright.yml`、`computer-replay.yml` 和 `publish-server-image.yml`。其中 `publish-server-image.yml` 在相关 PR 上验证镜像，不应因名称包含 publish 就关闭；它的 GHCR 正式发布继续受 `GHCR_PUBLISH_ENABLED` 限制。上游 release workflow（release-desktop、release-mobile 等）必须保持禁用：tag 指向上游 commit 时，GitHub 在收到 push 的本仓库运行 workflow，读的也是本仓库的变量，但那个 commit 上不存在 fork 新增的编排器和变量门，能挡住上游发布流程的只有这里的禁用状态。

保留翻译目录同步及手动 macOS 截图、Android 截图、拓扑验证。`pr-screenshots.yml` 是被调用的流程，没有独立自动触发入口。

核心 CI 仍可编译应用、构建用于验证的容器并保留诊断产物。

## 手动发布镜像

在 Actions 中选择 **Publish Docker Hub amd64**，点击 **Run workflow** 并选择 `main`。检查通过后，`publish-dockerhub.yml` 会发布带有 `sha-<commit>` 和 `latest` 标签的 `linux/amd64` 应用镜像。发布镜像不会自动部署服务器。

四端客户端的发布入口见 `docs/github-client-releases.zh-CN.md`：手动构建照旧，另外 `publish-server-image.yml` 仍监听 `v*` tag，稳定 `vX.Y.Z` tag 也会触发「BotONE release on tag」一次发布四端客户端。

命令行示例，先替换 `OWNER/REPO`：

```sh
gh workflow run publish-dockerhub.yml --repo OWNER/REPO --ref main
```

该命令会实际构建并推送镜像，只在准备发布时执行。使用已有的 `DOCKERHUB_USERNAME`、`DOCKERHUB_TOKEN` Secrets 和可选的 `DOCKERHUB_IMAGE` variable，不把真实值写入仓库。
