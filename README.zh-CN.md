# FocalWisp

[English](README.md) | 简体中文

**面向 macOS 的原生本地 AI 会话悬浮球与速览面板。**

FocalWisp 将分散在多个终端与桌面应用中的并行 AI 会话汇聚到一颗半透明的圆形悬浮球中——让你一眼看清哪些任务在等待审批、哪些刚刚完成、哪些仍在运行，并支持一键精准回到原分屏或原对话。

<p>
  <img src="https://github.com/b0zhang24/focalwisp/actions/workflows/ci.yml/badge.svg" alt="CI" height="20">
  <img src="https://img.shields.io/badge/License-MIT-blue?style=flat" alt="License: MIT" height="20">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat&amp;logo=apple" alt="macOS 14.0+" height="20">
  <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20%7C%20Intel-4c8bf5?style=flat" alt="Universal 2" height="20">
  <img src="https://img.shields.io/badge/Sessions-Local-2ea44f?style=flat" alt="Local session data" height="20">
</p>

<p>
  <img src="assets/preview-zh.png" alt="FocalWisp 速览面板、菜单栏弹层与圆形悬浮球预览" width="860">
</p>

---

## 为什么做 FocalWisp

当你同时在多个终端分屏和桌面窗口里运行 **Claude Code**、**Codex**、**Antigravity** 等 AI 编程代理时，很容易陷入反复切窗检查的割裂感：不知道哪一条正在等你审批权限、哪一条已经跑完可以验收、哪一条还在后台执行。

**FocalWisp** 用一颗安静、本地优先的桌面悬浮球让你保持专注：
- **平时不打扰**：轻巧悬浮在桌面一角，通过三色角标一眼看清全局状态；
- **不错过任何待办与完成**：待审批与待回答最优先提示，已完成的任务逐条跟踪，不误清未读；
- **点击直达现场**：点击任意会话卡片即可聚焦回对应的终端分屏、标签页或桌面应用。

---

## 核心特性

### 1. 圆形悬浮球与三色角标
- **高优状态角标**：
  - **橙色**：等待审批或回答的会话（最高优先级）。
  - **绿色**：已完成但尚未查看的会话。
  - **蓝色**：正在运行的会话（无待处理任务时显示在顶部）。
- **圆形光学与软弹手感**：静置为正圆形态，具备底部焦散月牙光与双高光视差；悬停时表面软倾跟随、按压铺开并荡起涟漪、拖动拉伸、松手 Q 弹回颤。
- **低功耗帧率调度**：静置流光按约 6 fps 运行，悬停/按压/拖动切至 60 fps，松手离开 650 ms 后回落；窗口被遮挡或开启 macOS「减少动态效果」时自动暂停动画。
- **多屏自由摆放**：可拖动至任意显示器的可用区域并按比例记住位置；速览面板自动在空间充足的一侧贴边展开。

### 2. 三种视图入口，各司其职
- **速览浮窗（点击悬浮球）**：无边框透明浮窗，支持四角缩放、空白区拖动并记住位置；按「需要你处理 → 已完成 · 未查看 → 进行中 → 状态未知 → 已查看」分组（已查看默认展示最近 10 条，支持展开/收起）；针对纯白与纯黑背景优化高对比度，并锁定原生 overlay 滚动条。
- **菜单栏摘要弹层（左键点击菜单栏图标）**：独立的 `340×384` 固定弹层，按优先级展示最多 3 条重点会话与汇总统计，不影响悬浮球速览的位置、尺寸与未读状态；右键菜单栏图标打开快捷菜单。
- **桌面内会话中心（速览右上角放大）**：提供全文搜索、来源与状态筛选、宽窄自适应项目列（同名目录自动补充父目录消歧）与近期活动时间线；保持在当前桌面内展开，不强制进入系统全屏。

### 3. 克制、精准的会话状态管理
- **待处理提醒**　成功跳回原会话或右键选择「标记已查看」会收起当前提醒。「需要你处理」旁的「一键已读」收起当前筛选范围内各会话的待审批和待回答提醒。已读不会代你批准请求或提交回答。误操作可点「恢复待处理提醒」，新请求会再次提醒。
- **完成未读**　成功跳回原会话、右键「标记已查看」或在完成分组点击「一键已读」可清除完成提醒。完成分组的「一键已读」适用于所有来源，包含更早的未读。
- **首次启动基线**：首次使用时仅接入正在运行的会话，启动前的历史记录不会涌入未查看计数；后续完成或开启新一轮时正常纳入。
- **进行中稳定排序**：按首次出现顺序排列（新发现置顶），活动时间更新不会导致卡片跳动。
- **用户提问摘要**：卡片优先显示最新一条用户真实提问（自动过滤环境上下文与助手回复，并兼容带图超长日志提取文字）。
- **状态未知可清理**：支持单条右键移除或分组「移除全部」（不关闭对应应用或终端），底部可随时恢复，收到明确状态事件后自动重新显示。

---

## 快速开始

### 系统要求
- **macOS 14.0+**（Universal 2 双架构，原生支持 Apple Silicon 与 Intel Mac）
- **运行依赖**：本机 **Python 3.9+（包含 `sqlite3`）**（当前应用未内置独立 Python 运行时）。内置的 `focalwisp` 启动器会自动探测 Homebrew Python（`brew install python`，支持 Apple Silicon 与 Intel）及兼容的 Xcode Command Line Tools Python，也支持通过环境变量 `FOCALWISP_PYTHON` 手动指定。
- **源码构建**：包含 macOS 14+ SDK 的 Xcode Command Line Tools（未安装可执行 `xcode-select --install`）

### 通过 Homebrew 安装

```sh
brew install --cask b0zhang24/tap/focalwisp
```

后续升级（无需移除 hooks）：

```sh
brew upgrade --cask focalwisp
```

也可以直接从 [GitHub Releases](https://github.com/b0zhang24/focalwisp/releases) 下载 Universal 2 `.dmg` 安装包。

### 源码构建与启动

```sh
git clone https://github.com/b0zhang24/focalwisp.git
cd focalwisp
./scripts/build.sh
open build/FocalWisp.app
```

`./scripts/build.sh` 默认构建并本地 ad hoc 签名 Universal 2（`arm64` + `x86_64`）应用包 `build/FocalWisp.app`。

### 构建 DMG 安装包

```sh
./scripts/package-dmg.sh
```

脚本会在独立临时目录中构建、校验签名与架构，最终生成：
- `dist/FocalWisp-<version>-universal.dmg`
- `dist/FocalWisp-<version>-universal.dmg.sha256`

打开 DMG 后将 `FocalWisp.app` 拖入 **Applications（应用程序）** 并从应用程序目录启动即可。

> **关于签名与公证**：本地脚本生成的安装包为 ad hoc 签名，尚未经过 Apple 公证。如需对外公开分发并通过标准 Gatekeeper 检查，请使用 Developer ID Application 证书签名并提交 Apple 公证（详见 [Apple 公证文档](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)）。

### 软件更新

速览面板中 FocalWisp 右侧显示当前运行的版本号。应用启动时检查 GitHub Releases，之后每天检查一次。发现新版本后，点击「更新并重启」，应用会下载并校验 Universal 2 安装包，在原路径替换应用并自动重启。下载期间可以取消。选择「稍后」后，仍可在「设置 → 软件更新」安装、手动检查或关闭自动检查。

如果新版启动失败，FocalWisp 会尝试恢复旧版。从只读位置运行，或从 0.1.8 等尚不支持原地更新的版本升级时，需要先手动安装一次新版本到可写的「应用程序」目录。保持原安装路径即可沿用现有 Hook 连接。

### 卸载与移除 Hooks

升级覆盖安装**无需**移除 hooks，偏好、会话记录和已有连接都会保留。如需彻底删除应用，请先在「管理连接」中点击对应客户端的 **移除 hooks**，或在终端执行：

```sh
/bin/sh /Applications/FocalWisp.app/Contents/Resources/focalwisp disconnect all
```

该操作仅移除 FocalWisp 写入的 hooks，保留其他工具配置和本机会话记录。

---

## 支持的客户端与终端

### AI 编程客户端

| 客户端 | 接入方式 | 状态采集与定位 |
| :--- | :--- | :--- |
| **Claude Code** | 在「管理连接」点击 **连接**（合并写入 `~/.claude/settings.json`） | 实时接收审批、待回答、进行中与完成事件；精确回跳原终端分屏后自动标已查看 |
| **Codex CLI** | 在「管理连接」点击 **连接**（合并写入 `~/.codex/hooks.json`） | 实时接收生命周期 hooks；如 Codex 提示信任 hooks，在客户端中确认即可 |
| **Codex App** | 零配置自动发现 | 只读读取近 72 小时最多 28 条本地对话与增量日志，通过 `codex://threads/<id>` 精准直达原对话 |
| **Antigravity App** | 零配置自动发现；亦可在「管理连接」一键接入 `~/.gemini/config/hooks.json` | 只读读取本地对话索引与增量日志（自动过滤子 Agent）；hooks 仅写入独立 `"focalwisp"` 块并保留其他工具配置。点击打开应用后保留未读。右键该会话并选择「标记已查看」可清除提醒。 |
| **Pi** | 在「管理连接」中点击「连接」 | 本地扩展报告运行和整轮结束（Pi 0.80.4+）。0.84.4+ 还支持扩展对话框的待回答提醒。 |
| **OpenCode** | V1 的 SQLite 会话自动发现，实时事件需点击「连接」 | V1 和 V2 插件均支持运行、结束、待审批和待回答。跨大版本升级后需重新连接。共享服务的事件无法确定发起请求的终端分屏。 |
| **GitHub Copilot CLI / Gemini CLI / Cursor** | 在「管理连接」中连接对应客户端 | Copilot 支持轮次、审批和提问，Gemini 支持轮次和工具审批，Cursor 支持提交提问和本轮结束。 |
| **T3 Code** | 自动发现本机 V1/V2 线程 | 读取当前格式的本地数据库。V2 用本机环境 ID 打开线程链接，打开后可手动标记已查看。 |
| **DeepSeek Harness（dsh）** | 自动发现本地会话 | 读取主会话 JSONL 和 Zstandard 日志，按已记录事件展示轮次、审批和提问。压缩日志使用 Python 自带的 zstd、已有的 zstd 命令或兼容的 Node 运行时解码。 |
| **Cline** | 自动读取 CLI 会话索引和本地任务记录 | 展示来源已记录的状态。VS Code 和 Cursor 的任务记录支持打开对应编辑器。 |
| **Aider** | 通过 `focalwisp run Aider aider` 启动 | 登记终端并接收 Aider 完成通知。已配置的自定义通知命令优先保留。 |
| **Antigravity CLI** | 自动进程发现、全局 hooks，或通过 `focalwisp run` 包裹启动 | 使用以下命令包裹启动即可登记所在终端分屏： |

```sh
/bin/sh /Applications/FocalWisp.app/Contents/Resources/focalwisp run "Antigravity CLI" agy
```

> **提示**：建议先将 `FocalWisp.app` 安装到 `/Applications` 后再点击「连接」，让 hooks 指向固定路径；重新连接会自动替换旧路径，不会重复添加回调，也可随时点击「移除 hooks」安全清理。

### 终端回跳能力

终端无需单独连接，接入上述客户端 hooks 后即可自动记录所在终端与分屏信息：

| 终端 | 定位方式与说明 |
| :--- | :--- |
| **cmux** | 记录 surface UUID，通过 cmux AppleScript focus 精准切回（首次需 macOS 自动化权限）；允许外部读取 socket 时同步显示未读通知 |
| **iTerm2** | 通过 session GUID 或控制 TTY 精准定位标签页与分屏（首次需 macOS 自动化权限） |
| **Terminal.app** | 按 TTY 选中对应窗口与标签页（首次需 macOS 自动化权限） |
| **Ghostty** | Ghostty 1.4+ 通过 AppleScript + TTY 定位标签页及分屏；旧版本回退为激活应用 |
| **WezTerm** | 通过 `WEZTERM_PANE` 与 `WEZTERM_UNIX_SOCKET` 核对 TTY 并调用 `wezterm cli activate-pane`（多窗口抬升不保证，保留未查看，可右键标已查看） |
| **kitty** | 通过 `KITTY_WINDOW_ID` 与 `KITTY_LISTEN_ON` 本地 Unix socket 定位分屏（需自行开启本地远程控制） |
| **Warp** | 支持激活应用窗口；不自动消除未查看状态，可右键「标记已查看」 |

> 跳转成功定位到具体会话时，才会自动清除该会话的未读提醒。运行在 `tmux`、`screen`、`zellij` 或 SSH 内的会话仅激活外层终端窗口，不承诺定位内部嵌套分屏。

已查看会话在本轮结束满 72 小时后移出列表。状态未知的会话连续 72 小时没有活动且原进程已退出时移出。满 7 天的未读完成记录存入本地 SQLite，展开「更早的未读」可每页查看 20 条，也可以整组标为已读。同一会话开始新一轮时会重新出现。

---

## 外观、液态玻璃与无障碍

- **主题与语言**：支持跟随系统 / 浅色 / 深色主题，以及简体中文 / English 即时切换（任务标题、提问与命令保持原语言）。
- **入口定制**：设置中可分别隐藏桌面悬浮球或菜单栏图标（至少保留一个入口）。
- **材质自适应与降级**：

| 运行环境 | 悬浮球与面板表现 |
| :--- | :--- |
| macOS 26+ 且构建 SDK 支持 Liquid Glass | 悬浮球默认采用原生液态玻璃；「设置 → 外观」提供独立的「液态玻璃」开关（默认关闭），开启后会话面板和菜单栏弹层启用 `glassEffect(.clear.tint(...), in:)` |
| macOS 14 / 15，或旧 SDK 构建 | 自动降级为磨砂材质并隐藏液态玻璃开关，完整保留交互与动效 |
| 系统开启「减少透明度」 | 切换为高对比实色底，确保文字与角标清晰可读 |
| 系统开启「减少动态效果」 | 停止悬浮球形变、涟漪与流光，面板改用简短淡入淡出 |

---

## 隐私与本地架构

FocalWisp 采用**零第三方依赖、会话数据完全本地处理**设计：

- **无服务端、无遥测、无网络上传**：全部会话采集、日志解析与持久化均在本机完成。软件更新检查向 GitHub 匿名请求公开发行信息。
- **只读与非侵入写入**：
  - 所有外部桌面索引数据库均以只读模式（`?mode=ro`）访问；
  - 写入客户端 hooks 时使用文件锁 + 原子替换，自动备份原文件至 `~/Library/Application Support/FocalWisp/` 并保留用户已有配置；
  - Hook 回调通过 `Resources/focalwisp` 启动器执行（隔离外部 `PYTHONHOME`/`PYTHONPATH`、限时探测运行时、异常始终安全退出 0），绝不阻断宿主的权限审批流程。
- **目录职责**：
  - `Sources/`（Swift 5 + AppKit + SwiftUI）：悬浮球、速览浮窗、菜单栏弹层、会话中心、设置、终端定位与软件更新检查；
  - `Resources/`（POSIX Shell 启动器 + Python 3.9+ 标准库 + JavaScript/TypeScript 观察插件 + AppleScript）：`focalwisp`（Python 运行时探测与零阻断 hook 封装）、`bridge.py`（5 秒增量 NDJSON 采集、hooks 安装/卸载/回调、增量日志解析）、`discovery.py`（进程/TTY 发现）、`terminals.py`（终端聚焦与校验）、`agent_hooks.py` / `agent_sessions.py` / `session_cache.py` / `zstd_reader.py`（各客户端 hooks 安装、本地会话读取、快照缓存与 Zstandard 解码）以及受管观察插件（`observer.js`、`opencode.js`、`opencode-v2.js`、`pi.ts`）；
  - 本地数据目录：`~/Library/Application Support/FocalWisp`（可通过环境变量 `FOCALWISP_DATA_DIR` 指定）。

---

## 开发与测试

建议先启用仓库内置 Git 钩子（拦截直接向 `main` 提交/推送，并阻止本地 `docs/` 误入暂存区）：

```sh
git config --local core.hooksPath .githooks
```

### 运行全量测试

```sh
# 1. Python 采集器、终端定位、回归与双语本地化强校验
/usr/bin/python3 -B -m unittest discover -s Tests -v

# 2. Swift 单元测试
swiftc Sources/OrbPlacement.swift Tests/OrbPlacementTests.swift -o /tmp/focalwisp-orb-tests && /tmp/focalwisp-orb-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/WindowResize.swift Tests/WindowResizeTests.swift -o /tmp/focalwisp-resize-tests && /tmp/focalwisp-resize-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Tests/CompletionTrackerTests.swift -o /tmp/focalwisp-completion-tests && /tmp/focalwisp-completion-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Tests/SessionPresentationTests.swift -o /tmp/focalwisp-presentation-tests && /tmp/focalwisp-presentation-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/OrbMotion.swift Tests/OrbMotionTests.swift -o /tmp/focalwisp-motion-tests && /tmp/focalwisp-motion-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Sources/TerminalNavigation.swift Tests/TerminalTargetTests.swift -o /tmp/focalwisp-terminal-tests && /tmp/focalwisp-terminal-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/UpdateChecker.swift Tests/UpdateCheckerTests.swift -o /tmp/focalwisp-updates-tests && /tmp/focalwisp-updates-tests

# 3. 真实窗口生命周期、拖动、缩放与滚动条回归
./scripts/test-windows.sh
```

### 验证磨砂降级构建

可在 macOS 26+ 机器上通过环境变量验证非 Liquid Glass 的磨砂降级路径（验证完后重新运行常规 `./scripts/build.sh` 恢复自动探测）：

```sh
FOCALWISP_DISABLE_LIQUID_GLASS=1 ./scripts/test-windows.sh
FOCALWISP_DISABLE_LIQUID_GLASS=1 ./scripts/build.sh
lipo -archs build/FocalWisp.app/Contents/MacOS/FocalWisp
xcrun vtool -show-build build/FocalWisp.app/Contents/MacOS/FocalWisp
```

---

## 参与贡献

欢迎提交 Issue 与 Pull Request！开发协作流程、架构约束和测试规范请参考 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [AGENTS.md](AGENTS.md)。安全边界与漏洞上报见 [SECURITY.md](SECURITY.md)，版本变更记录见 [CHANGELOG.md](CHANGELOG.md)。

---

## 许可证

本项目基于 [MIT License](LICENSE) 开源。Copyright © 2026 b0zhang24.
