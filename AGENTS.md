# FocalWisp — AGENTS.md

面向在本仓库协作开发的 AI Agent 与工程师的项目指南。

## 1. 项目概览与架构

FocalWisp 是一款原生 macOS（macOS 14.0+，Universal 2 `arm64` + `x86_64`）本地 AI 会话悬浮球与速览面板，采用 **零第三方依赖、会话完全本地处理（可选的软件更新检查访问 GitHub Releases）** 架构：

- **前端宿主（Swift 5 + AppKit + SwiftUI）**：`Sources/*.swift` 编译为无 Dock 图标的代理应用（`LSUIElement = true`），管理桌面悬浮球 `Orb`、透明无边框速览浮窗 `QuickPanel`、桌面内会话中心 `Dashboard`、设置窗口及菜单栏入口。
- **采集与桥接层（POSIX Shell 启动器 + Python 3.9+ 标准库）**：`Resources/focalwisp` 自动探测可用 Python 3.9+（含 `sqlite3`，支持 Homebrew / Xcode CLT / `FOCALWISP_PYTHON`）并拉起 `Resources/bridge.py`（`watch` 每 5 秒增量输出 NDJSON `Feed`；支持 `hook` / `connect` / `disconnect` / `run` / `snapshot` / `focus-terminal` / `python-info`）。
- **本地状态存储**：
  - 采集端 SQLite：`~/Library/Application Support/FocalWisp/sessions.sqlite3`（以及原 hooks 备份 `backup-*.json`）。
  - 客户端偏好与已读记录：`UserDefaults`（`io.github.b0zhang24.focalwisp`，首次启动兼容迁移旧版 `local.focalwisp.app`），含位置、尺寸、主题、语言、首次启动基线、运行中顺序、已完成未读状态和已隐藏未知会话。

---

## 2. 目录结构与模块职责

| 路径 | 职责 |
| :--- | :--- |
| `Sources/main.swift` | `Controller` 应用生命周期、窗口（`orb` / `quick` / `menuPanel` / `dashboard` / `settings`）、菜单栏、全局/本地点击收起、主题切换与目标应用/终端回跳（`openTarget`）。 |
| `Sources/Model.swift` | 核心数据模型（`Phase`、`Target`、`Session`、`SessionBucket`、`Feed`）、`Store` 状态管理、首次启动过滤与项目名消歧、`Palette` 深浅色自适应高对比度配色。 |
| `Sources/CompletionTracker.swift` | 已完成未查看（绿色角标）逐条确认状态机与持久化，保证临时采集缺失、重复轮询或切换窗口不误清未读。 |
| `Sources/Views.swift` | `QuickPanel`（含 `QuickPanelBackdrop` / `QuickPanelBorder`）、`SessionRow`、`PhaseBadge`、`IconButton`、`Dashboard`、`ConnectionView`（含连接与移除 hooks）、`SettingsView`、`DetailView`。 |
| `Sources/MenuBarPanel.swift` | 固定尺寸、不可拖动的菜单栏轻量弹层，最多显示 3 条重点会话。 |
| `Sources/PanelSurface.swift` | 会话面板及菜单栏弹层的官方 Liquid Glass 材质（`.glassEffect(.clear.tint(...))`）与原有深浅色降级。 |
| `Sources/TerminalNavigation.swift` | 终端分屏定位桥接、错误分类与已读确认策略。 |
| `Sources/SessionList.swift` | 分组会话列表、`SessionTableRow`、`SessionSummary`、`DismissedSessionsNotice`、`OverlayScrollStyle`（强制速览面板使用 `.overlay` 滚动条）。 |
| `Sources/Orb.swift` | 悬浮球圆润水珠渲染（`DropletShape`、底部焦散、水波涟漪、macOS 26+ Liquid Glass / macOS 14-15 磨砂 / 减少透明度降级）、角标与遮挡暂停。 |
| `Sources/OrbMotion.swift` | 水珠软弹果冻物理（悬停软倾、按压铺开、涟漪与多谐波余震）、静置 6fps / 交互 60fps 帧率调度、`QuickMotion` 与 `LiquidPanel` 展开过渡动画。 |
| `Sources/OrbPlacement.swift` | 跨屏比例定位、速览面板贴边展开与可视区边界约束。 |
| `Sources/WindowDrag.swift` | `windowDraggable(onDrop:)` + `.windowDragExcluded()` 空白区拖动与交互控件命中排斥机制。 |
| `Sources/WindowResize.swift` | `QuickPanel` 四角缩放计算与 `ResizeCornerView`。 |
| `Sources/Localization.swift` | 中英文即时切换（`AppLanguage`、`L10n.text` / `format` / `generated`、`LanguageRoot`）。 |
| `Resources/focalwisp` | POSIX Shell 启动器：限时探测 Homebrew/CLT Python 3.9+（含 `sqlite3`）、隔离 `PYTHONHOME`/`PYTHONPATH`，保障 hook 零阻断退出与统一路由。 |
| `Resources/bridge.py` | 会话聚合主入口：Hook 安装/卸载与回调处理、Codex App / Antigravity 增量日志解析与 SQLite 只读索引读取、cmux 通知采集。 |
| `Resources/discovery.py` | 本机终端与桌面进程巡检（`ps` / `lsof`）、TTY 归属绑定与未知状态兜底发现。 |
| `Resources/terminals.py` | Terminal / Ghostty / WezTerm / kitty 分屏与 TTY 聚焦校验脚本。 |
| `Resources/*.applescript` | `focus-cmux.applescript`、`focus-iterm.applescript`、`focus-terminal.applescript`、`focus-ghostty.applescript`。 |
| `Resources/{zh-Hans,en}.lproj/` | 中英文 `Localizable.strings` 与 `InfoPlist.strings`。 |
| `scripts/swift-options.sh` | 统一 Swift 编译参数（`-swift-version 5`、`LSMinimumSystemVersion`）与 Liquid Glass SDK 探测（定义 `-D FOCALWISP_LIQUID_GLASS`）。 |
| `scripts/build.sh` | 构建 Universal 2（`arm64` + `x86_64`）`build/FocalWisp.app` 并执行 ad hoc 签名校验。 |
| `scripts/package-dmg.sh` | 在独立临时目录构建并校验 `dist/FocalWisp-<version>-universal.dmg` 及 `.sha256` 校验文件。 |
| `scripts/test-windows.sh` | 编译并运行 `Tests/WindowLifecycleTests.swift` 真实窗口生命周期回归测试。 |
| `Tests/` | Python 单元测试（`test_bridge.py`、`test_runtime.py`、`test_terminals.py`、`test_localization.py`、`test_review_regressions.py`）与 7 个 Swift 回归测试。 |

---

## 3. 会话数据源与接入约定

| 来源 | 采集方式 | 目标路由与已读确认 |
| :--- | :--- | :--- |
| **Claude Code** | `~/.claude/settings.json` 生命周期 Hooks（`bridge.py connect "Claude Code"`） | `cmux` / `iterm` / `warp`；精确定位时跳转自动标已查看 |
| **Codex CLI / App** | `~/.codex/hooks.json` + 只读 `~/.codex/state_*.sqlite` 与增量 `TranscriptReader`（近 72 小时最多 28 条） | `codex://threads/<uuid>` 或终端分屏；跳转自动标已查看 |
| **Antigravity App / CLI** | 只读 `~/.gemini/antigravity{,-ide,-cli}/conversation_summaries.db` + 增量 `AntigravityTranscriptReader`（过滤子 Agent）+ `~/.gemini/config/hooks.json` 独立 `"focalwisp"` 块（保留 `cmux` 等已有块） | App 激活 `com.google.antigravity` 后保留未读，右键「标记已查看」可手动确认；已有真实会话时隐藏通用「Antigravity 工作区」占位项 |
| **cmux** | AppleScript 聚焦 + 可选 `cmux list-notifications`（socket 允许外部访问时） | `cmux` / `cmuxNotice`；通知不触发待审批角标 |
| **iTerm2 / Terminal / Ghostty / WezTerm / kitty / Warp** | 终端环境变量或 `discovery.py` 进程/TTY 巡检；支持 `bridge.py run <Agent> <cmd...>` 包裹登记 | 精确定位终端跳转成功后标已查看；`warp` 或仅切换未抬升窗口不自动标已查看 |

---

## 4. 关键开发约束与不变量（修改代码必读）

### 4.1 Git 分支与钩子（`.githooks/`）
- 日常开发基于 **`main`** 开分支进行（`main` 不直接提交或推送，只接受合并）；本地已配置 `core.hooksPath = .githooks`：
  - `pre-commit` 会拦截在 `main` 上直接提交，并拦截任何层级 `**/docs/**` 进入暂存区（`docs/` 仅供本地使用，已写入 `.gitignore`）。
  - `pre-push` 会拦截直接推送 `main`。
- 切勿在 `~/Documents/` 等 Spotlight 索引目录中保留多份 `FocalWisp.app` 构建产物，否则会在启动台与聚焦搜索中产生重复图标。

### 4.2 双语本地化强校验（`Tests/test_localization.py`）
- 凡是在 `Sources/*.swift` 中使用 `L10n.text("...")` / `L10n.format("...")` 的文案键，以及在 `Resources/bridge.py`、`Resources/discovery.py` 中出现的**任何中文字符串常量**（仅 `"拒绝"` 例外），都**必须同时添加到** `Resources/zh-Hans.lproj/Localizable.strings` 和 `Resources/en.lproj/Localizable.strings`。
- 中英文 key 集合必须完全一致、`%d`/`%@` 占位符数量顺序一致，且 `en.lproj` 的翻译值中**不能包含任何中文字符**。
- `bridge.py` 新增带前缀的 collector 报错（如 `"Antigravity · "`）时，需同步加入 `Sources/Localization.swift` 的 `L10n.generated` 前缀列表。

### 4.3 Hook 观察者安全契约（`Resources/bridge.py`）
- Hook 回调必须是**纯观察者、低延迟、永不阻断宿主**：存储或解析异常必须捕获并正常退出（exit 0）。
- **Antigravity Hooks 特别注意**：
  - `hooks.json` 采用顶层命名块结构（`"focalwisp": {...}`），安装时必须保留用户已有其他块（如 `"cmux"`），带文件锁、原文件备份和原子替换。
  - `SessionStart` / `PreInvocation` / `Stop` 为扁平 handler 列表；`PostToolUse` 为 `{"matcher": "*", "hooks": [...]}` 分组结构。
  - 每次 `bridge.py hook Antigravity` 退出前**必须在 stdout 输出合法 JSON `{}`**。
  - **不要挂拦截型的 `PreToolUse`**（Antigravity 的 `PreToolUse` 要求返回权限决策 `decision`，会干扰原有工具审批策略）；等待回答状态优先从 `transcript.jsonl` 解析。
  - 必须忽略含 `parentConversationId` / `agent_id` / `subagent_id` 的子 Agent 回调。

### 4.4 透明浮窗渲染、纯白背景可读性与滚动条
- `QuickPanel` 位于 `isOpaque = false`、`backgroundColor = .clear` 的无边框 `OverlayPanel` 中：
  - 底材使用 `.ultraThickMaterial` + 深浅色自适应高遮蔽遮罩（`QuickPanelBackdrop`）与连续圆角双层边框（`QuickPanelBorder`），避免背后纯白窗口把深色毛玻璃漂白成中灰或让浅色面板融底；同时必须保留 `accessibilityReduceTransparency` 实底降级。
  - `Palette` 语义色（`green`、`amber`、`blue`、`link`、`lilac`）需保证在深浅色面板叠加纯白背景时仍满足 WCAG AA（>= 4.5:1）；悬浮球深底白字角标使用独立的 `greenBadge` / `blueBadge`。
  - 速览列表中的 `ScrollView` 必须保留 `OverlayScrollStyle`，通过 KVO + 通知锁定 `scrollerStyle = .overlay` 与对应 `scrollerKnobStyle`（深色 `.light`、浅色 `.dark`），防止外接鼠标时 AppKit `.legacy` 滚动条在透明浮窗里渲染出 17pt 纯黑轨道槽。
- `Orb` 需在纯白与纯黑背景上均保持轮廓与 `FocalWispMark` 清晰，静置流光维持低帧率（6fps），窗口遮挡或开启「减少动态效果」时停止动画。

### 4.5 面板空白区拖动排斥（`Sources/WindowDrag.swift`）
- `QuickPanel` 与 `Dashboard` 启用了全局 `.windowDraggable(...)`；任何新增的可点击/可滚动/可输入区域（按钮、菜单、输入框、列表内容区等）都应按需标记 `.windowDragExcluded()`，防止点击被拖动层拦截。

- 菜单栏左键使用独立 `menuPanel`，不得复用或改动浮球 `quick` 的位置、尺寸、拖动和缩放状态。
- Liquid Glass 开关与主题独立持久化；不支持系统或 SDK 时不渲染该控件，不能用置灰替代隐藏。关闭时保留既有材质，并遵循「减少透明度」。

### 4.6 状态与排序不变量
- **首次启动基线**：首次使用时仅接入正在运行的会话，不把启动前已存在历史记录涌入未查看计数；历史会话开启新一轮或运行中会话后续完成时正常纳入。
- **进行中稳定排序**：`running` 分组按首次出现顺序排列（新增置顶），活动时间刷新不能导致卡片跳动。
- **摘要优先级**：主摘要优先展示最新用户真实提问，过滤自动注入的系统/环境上下文与助手回复；带截图的超长 JSONL 行通过前缀提取保留文字。
- **macOS 14 兼容性**：所有 Swift 代码必须通过 `-target arm64-apple-macos14.0` 与 `x86_64-apple-macos14.0` 编译；macOS 26+ 特性（如 `.glassEffect`）必须同时受 `#if FOCALWISP_LIQUID_GLASS` 和 `if #available(macOS 26.0, *)` 保护。

---

## 5. 常用构建与验证命令

### 全量测试（改动后必跑）

```sh
# 1. Python 采集器、回归与双语本地化测试
/usr/bin/python3 -B -m unittest discover -s Tests -v

# 2. 窗口生命周期、拖动、缩放、语言切换与 overlay 滚动条回归
./scripts/test-windows.sh

# 3. 全部 Swift 单元测试
swiftc Sources/OrbPlacement.swift Tests/OrbPlacementTests.swift -o /tmp/focalwisp-orb-tests && /tmp/focalwisp-orb-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/WindowResize.swift Tests/WindowResizeTests.swift -o /tmp/focalwisp-resize-tests && /tmp/focalwisp-resize-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Tests/CompletionTrackerTests.swift -o /tmp/focalwisp-completion-tests && /tmp/focalwisp-completion-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Tests/SessionPresentationTests.swift -o /tmp/focalwisp-presentation-tests && /tmp/focalwisp-presentation-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/OrbMotion.swift Tests/OrbMotionTests.swift -o /tmp/focalwisp-motion-tests && /tmp/focalwisp-motion-tests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/Localization.swift Sources/Model.swift Sources/CompletionTracker.swift Sources/TerminalNavigation.swift Tests/TerminalTargetTests.swift -o /tmp/focalwisp-terminal-tests && /tmp/focalwisp-terminal-tests
```

### 打包、降级验证与重启

```sh
# 常规 Universal 2 构建（含 Liquid Glass 自动探测与 ad hoc 签名）
./scripts/build.sh

# 打包带校验的 Universal 2 DMG（产出到 dist/）
./scripts/package-dmg.sh

# 磨砂降级构建与窗口回归验证（验证完后需重新运行常规 ./scripts/build.sh）
FOCALWISP_DISABLE_LIQUID_GLASS=1 ./scripts/test-windows.sh
FOCALWISP_DISABLE_LIQUID_GLASS=1 ./scripts/build.sh
lipo -archs build/FocalWisp.app/Contents/MacOS/FocalWisp

# 重启运行中的新包（避免旧进程继续驻留内存）
pkill -x FocalWisp; open build/FocalWisp.app
```

---

## 6. 改动自检清单

- **改 `Sources/` UI 或交互**：检查深浅色在纯白/纯黑背景下的对比度、`.windowDragExcluded()` 命中区域、macOS 14 编译兼容性以及 `FOCALWISP_DISABLE_LIQUID_GLASS=1` 降级路径。
- **改 `Resources/bridge.py` 或 `discovery.py`**：补充 `Tests/test_bridge.py` / `Tests/test_review_regressions.py`，并用 `python3 -B Resources/bridge.py snapshot` 做一次本机实测。
- **新增或修改任何中文提示/UI 文案**：同步更新 `Resources/zh-Hans.lproj/Localizable.strings` 和 `Resources/en.lproj/Localizable.strings`，确保 `test_localization.py` 通过。
- **新增 `Feed` JSON 字段**：Swift `Feed` 解码必须保持向后兼容（`decodeIfPresent` 默认值），避免破坏旧测试构造器或旧版桥接输出。
