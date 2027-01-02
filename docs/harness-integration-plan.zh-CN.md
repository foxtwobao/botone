# BotONE 云端 Pi 与 This Device

| 用户选择 | 推理和 Agent 循环 | 工具执行 |
| --- | --- | --- |
| 内置（Built-in） | API 或 Worker 中的上游 Pi | BotONE 按工具权限调用平台服务或机器人绑定的电脑 |
| This Device · Local workspace | 桌面端本机的 Codex CLI | 本机账户和用户确认的工作目录，平台操作经 BotONE 授权 |
| This Device · Computer | 桌面端本机的 Codex CLI | 命令、文件和附件操作由 BotONE 转交给机器人绑定的云电脑 |

## 云端

Web、移动端、鸿蒙端和未选择本机代理的桌面端走普通会话入口。群聊、例程和后台任务沿用服务端流程。云端使用既有模型选择、记忆、工具、审批和恢复机制。配置了 [BotONE 模型账户](self-host-model-account.md) 的用户继续使用自己的模型连接和 Key，网关按账户计费。

API 和 Worker 通过 [运行执行器](../packages/adapters/src/runs/executor/executor.ts) 进入上游模型流程。Supervisor 只需提供普通电脑能力，无需在云电脑安装代理 CLI 或为其准备单独的镜像。上游单人自托管的 Personal CLI 能力保留原有的主机、人数和计费限制。

## 桌面端

1. 在客户端电脑安装并登录兼容的 Codex CLI。在个人机器人的 Agent 设置中选择 Codex · This device。
2. 选择 Local workspace 时，通过原生目录选择器确认工作目录和本机权限。该目录是工作起点，进程使用本机账户权限。
3. 选择 Computer 时，桌面端验证本机只读、禁用网络和原生执行工具的策略。云电脑命令、写入和发布附件需要逐次审批。切换工作目标不会把模型登录交给云电脑。
4. 在设置或输入框选择本机模型。主对话和侧聊均支持文本。发送附件、引用、提及或例程时切回 Built-in。

[桌面主进程](../apps/desktop/src/main/host-harness.ts) 校验窗口和来源，[本机调度](../packages/adapters/src/native-harness/host-desktop.ts) 校验账号、空间、机器人及本次启动授权。登录、工作区路径和本机模型选择留在设备上。设备退出、断线或本机启动失败时，服务端不会接管推理。重新连接只核对日志和续传事件，避免重复执行。

[服务端](../packages/adapters/src/native-harness/host-execution.ts) 保存聊天、运行记录和已确认输出。只有发起任务的桌面会话可以答复设备审批。Web 和移动端可查看记录或停止运行。[云电脑工具](../packages/adapters/src/native-harness/host-computer.ts) 和[平台工具](../packages/adapters/src/native-harness/host-platform.ts) 每次调用都重新校验授权。Worker 的持久任务只负责核对本机运行终态及回收过期资源。

## 从旧版云端 CLI 升级

- 先让旧版已启动的云端 CLI 任务结束或停止，再更新 API、Worker 和 Supervisor。移除旧的 `docker-compose.execution.yml` 叠加配置，使用常规电脑镜像。已有云电脑按正常的电脑更新流程切换镜像。
- 已保存的云端代理选择不再影响新任务。旧版已派发的任务被新进程接手时会结束并关闭待处理审批。先检查之前的操作结果，再决定是否重新发起。
- 为兼容滚动升级，保留旧的执行连接、机器人配置和派发记录。升级不删除用户目录或历史聊天。旧版托管启动脚本依赖的模型授权端点已移除。清理旧电脑时只处理带有 `# managed-computer-model-connection-v1` 标记的启动脚本和对应的托管配置，保留用户自行安装的 CLI。
