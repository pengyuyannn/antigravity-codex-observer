# Codex 观察窗

在 Mac 上查看 Antigravity 启动的 Codex CLI 会话。多个任务同时运行时，可以按 Antigravity 对话筛选，查看每个任务最近调用的工具、运行时长、Token 用量和最终回复。

**macOS 14+ · Apple 芯片 · 每 2 秒刷新 · 本地只读**

[下载应用压缩包](./CodexObserver-macOS-arm64.zip) · [从源码构建](#从源码构建) · [排查问题](#排查问题)

## 快速开始

1. 在上方压缩包页面点击 **Download raw file**，解压后将 `Codex 观察窗.app` 放入个人应用程序目录 `~/Applications/`。
2. 打开观察窗，照常在 Antigravity 中派一个 Codex CLI 任务。观察窗不会自行发起模型请求。
3. 点击 **活跃** 选择任务。在 **执行过程** 中查看最近的工具调用和进展，完成后切换到 **任务结果** 查看回复。

预编译应用使用本机临时签名，未经过 Apple 公证。如果 macOS 阻止打开，可以审阅源码后在本机构建。

### 从 Antigravity 唤起窗口

可选安装 [codex-observer 技能](./src/codex-observer/SKILL.md)。在仓库根目录执行以下命令，已有同名目录时会跳过复制。

```bash
mkdir -p "$HOME/.gemini/config/skills"
if [ ! -e "$HOME/.gemini/config/skills/codex-observer" ]; then
  cp -R src/codex-observer "$HOME/.gemini/config/skills/"
fi
```

在 Antigravity 新对话里说 **打开 Codex 观察窗**。这个技能只负责打开应用，原有派单脚本无需改动。

## 怎么看会话状态

| 状态 | 判断依据 |
| --- | --- |
| 运行中 | 已将 Antigravity 下的 Codex 进程与会话文件关联 |
| 刚有活动 | 近 12 秒有日志更新，尚未确认对应进程 |
| 已完成 | 收到成功回执，或日志记录本轮结束且未发现失败回执 |
| 失败 | 收到非零退出码或日志记录执行错误 |
| 已中止 | 日志记录本轮被中止 |
| 未确认 | 缺少结束记录，当前也无法确认进程仍在运行 |

**已完成只表示调用结束。** 例如 Codex 成功返回了“测试没有通过”，观察窗仍可能显示已完成。请查看最终回复判断任务结果。

- **定位任务**　用“全部对话”筛选来源，按 ⌘F 搜索完整派单内容、目录、模型、编号或会话 ID。
- **排查异常**　打开“需关注”，在“会话信息”查看退出码、复制 ID 或定位原始日志。
- **并排工作**　用顶栏切换置顶和窄窗。窄窗下按 Esc 返回列表。关闭窗口后点击菜单栏波形图标可重新打开，按 ⌘Q 退出。
- **共享屏幕**　隐藏内容后仍能看到用量、时间和部分标识符。分享原始日志前请先检查敏感信息。

## 数据与隐私

观察窗读取本机进程树、打开的文件路径、Antigravity 对话标题和任务日志，以及 Codex 会话索引与 JSONL 文件。应用不上传会话内容，不启动或终止 Codex 任务。

历史会话按 Antigravity 任务日志头部的 `session id` 匹配。列表显示最近 200 条匹配的任务记录，以及本次运行期间从进程识别的会话。没有任务日志的会话可能在重启后消失。

累计 Token 包含缓存输入。上下文估算为最近一次请求的总 Token 除以模型窗口大小，与任务完成进度无关。5 小时和 7 天额度来自最近一次可用的账户快照，悬停可查看重置时间。

## 排查问题

| 现象 | 建议 |
| --- | --- |
| 任务没有出现 | 确认 Codex 在这台 Mac 上运行。检查 `~/.gemini/antigravity/brain/` 和 `~/.codex/sessions/` 是否有新日志。远程独立进程、极短调用或脱离进程树且没有任务日志的调用可能漏检。 |
| 菜单栏显示问号 | 当前无法确认进程。日志仍可用于回看历史任务。 |
| 只看到部分内容 | “派单内容”展示完整的首条任务文本，支持复制全文。执行过程对长日志只读取开头和末尾，最多展示 200 条事件和 8 万字符的回复。可从“会话信息”定位完整日志。 |

日志格式依赖本机安装的 Antigravity 和 Codex CLI 版本，升级后可能需要调整解析逻辑。

## 从源码构建

需要 Xcode 命令行工具。在仓库根目录执行以下命令，应用会生成在仓库根目录。

```bash
./src/build.command
open "./Codex 观察窗.app"
```

运行模拟测试，无需登录 Codex 或消耗模型额度。

```bash
mkdir -p work/cache
swiftc -module-cache-path work/cache src/Monitor.swift src/Tests.swift -o work/tests
./work/tests
```

[监控与解析](./src/Monitor.swift) · [macOS 窗口与菜单栏](./src/main.swift) · [面板界面](./src/dashboard.html) · [模拟测试](./src/Tests.swift)

## 卸载

退出观察窗，移除 `~/Applications/Codex 观察窗.app`。如果安装过唤起技能，再移除 `~/.gemini/config/skills/codex-observer/`。保留原有派单技能和会话日志。
