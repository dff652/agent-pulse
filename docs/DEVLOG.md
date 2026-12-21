# AgentPulse 开发日志与踩坑复盘（v0.1.0 → v0.9.0）

本文档记录 **AgentPulse** 从零立项到 `v0.9.0` 稳定运行的完整开发进展、核心架构决策、关键踩坑过程与对应解决方案，供后续维护与二次开发参考。

---

## 一、项目背景与本次完成情况

### 1.1 起源背景
日常多 Agent 协作开发中同时使用 **Antigravity App**、**Orca 编排下的隔离 Antigravity 会话**、**Claude Code** 与 **Codex**。排查现有监控工具时发现：
- Orca 启动 `agy` 时通过 `--app-data-dir` 将会话数据写入独立的 `~/Library/Application Support/orca/agy-sessions/<hash>/`，导致仅扫描 `~/.gemini/antigravity` 的工具漏统计超过一半的吞吐数据。
- 缺少一个**纯本地只读、零侵入、低开销**的原生 macOS 菜单栏与桌面端工具，用于统一观测多 Agent 的实时生成速率、首字延迟、Prompt Cache 效率、上下文水位与等效 API 费用。

### 1.2 交付清单（已完成并验证）

| 交付项 | 路径 / 位置 | 状态 |
| :--- | :--- | :--- |
| 核心遥测引擎 (`AgentPulseCore`) | `Sources/AgentPulseCore/` | 已完成（只读增量扫描 + Protobuf/SQLite 解析 + 设置/定价持久化） |
| 原生菜单栏 + 桌面端 (`AgentPulseApp`) | `Sources/AgentPulseApp/` → `/Applications/AgentPulse.app` | 已完成（SwiftUI Popover + WKWebView 大盘 + `SMAppService` 自启） |
| 命令行工具 (`agent-pulse`) | `Sources/AgentPulseCLI/` → `~/.local/bin/agent-pulse` | 已完成（汇总 / `live` / `drilldown` / `bridge` / `verify` / `export-csv` / `open`） |
| 自动化测试 (`agent-pulse-tests`) | `Sources/AgentPulseTests/main.swift` | **319 passed, 0 failed** |
| 构建与安装脚本 | `scripts/build-app.sh`、`scripts/install.sh`、`scripts/package-release.sh` | 已完成（含 Universal DMG/ZIP 打包、CoreGraphics `.icns` 图标与旧版清理） |
| 规划与路线图文档 | `docs/TODO.md` | 已记录（`token-monitor` 调研结论与插件化规划） |
| GitHub Actions CI | `.github/workflows/ci.yml` | 已通过（`macos-15` 全量 JS 校验 + 单测 + Release 编译，约 56s） |
| 公开仓库与版本标签 | `https://github.com/dff652/agent-pulse` | `v0.3.0` ~ `v0.8.0` → 当前 `v0.9.0` |

---

## 二、版本演进与核心架构

### 2.1 里程碑进展

| 版本 | 关键提交 | 核心里程碑 |
| :--- | :--- | :--- |
| `v0.1.0` | `3333b5a`、`4b3e1a9` | 完成多 Agent 只读解析引擎、`FSEvents` 实时监控、WKWebView 大盘、SwiftUI 菜单栏弹窗（渠道切换 + 15 分钟脉冲图 + 3 色缓存条）与 CLI |
| `v0.2.0` | `0551de6` | 修复菜单栏弹窗上下裁切；上线自定义日期区间浮层（快捷预设 + 起止日期自动互换）；补充版本与 GitHub 入口 |
| `v0.3.0` | `6bbb474` | 正式更名为 **AgentPulse**；拆分活跃预警与历史预警并支持静音；新增图形化设置页（`SMAppService` 开机自启、状态栏显示模式、阈值与单价编辑器）和 CI |
| `v0.3.1` | `8ce235f`、`aa570b4` | 接入 Antigravity/Orca `conversations/*.db` 纳秒级耗时 Protobuf 解码与 Codex/Claude 计时；全局切换真实模型生成速率 `tok/s` 与首字延迟 `TTFT`，小号字保留 `TPM/RPM` |
| `v0.4.0` | `a95397d` | 接入 **Pi**（`~/.pi/agent/sessions` + `models-store.json` + 原生 `durationMs`）；重构为 **Agent × 宿主（原生端 / Orca）双维度正交筛选**，实现 AGY/Claude/Codex/Pi 四家 Orca 只读归因与全端统一 Badge 命名 |
| `v0.5.0` | 历史里程碑 | 新增 **5h / 7d 滚动计费窗口**、**全渠道思考/推理 Token 拆分**（含 Antigravity Protobuf `9.9`）、**近 16 周 GitHub 风格每日热力图**，并接入 **Gemini CLI / OpenCode / Cline** 三大新本地数据源与扩展模型定价库 |
| `v0.6.0` | `90d7f07`、`bcec98e` | 新增解耦伴侣模块 `BridgeStore`：实时只读监控 `gemini-task-bridge` 守护进程、并发槽位、任务流水与 `Gemini.app` `diagnostic*.log` 遥测；接入 **Gemini.app 用量限额双进度条**、预警中心联动、安全轻控制、`agent-pulse bridge` CLI 与 **3 步引导安装向导** |
| `v0.7.0` | `f55f2b8` | 全局极简 macOS 控制台重构（单行 50px 胶囊顶栏、按作用域显隐筛选/脉冲条、`明细分析` 与 4 段式 `设置` 二级分段、原生 Toggle 与整宽单价表）；新增 **Bridge 远端版本检测与一键升级**、**分 AI 宿主 `MCP + Skill` 双配置**、**内置 `SKILL.md` 预览/编辑抽屉**与 `docs/TODO.md` 插件路线图 |
| `v0.8.0` | `561216b` | 新增原生可交互 macOS 系统通知（`NotificationEngine` 状态跃迁与冷却引擎、Gemini.app 确认直达按钮与防双弹窗联动）、独立「仅同步 Skill」操作与旧实体目录自动迁移、Universal macOS DMG/ZIP 自动发布流水线 |
| `v0.9.0` | 当前版本 | 集成 **Ikaleio/dubias (`lmfpd`) 模型指纹验真（方案 A+）**：支持第三方 HTTP API（macOS Keychain 密钥库 + Tokenizer/Image 模式）与本机 4 大 Agent CLI（`codex`/`pi`/`claude`/`agy` 无工具隔离采集与按 Agent 联动模型候选）、5 态判定引擎、自发探针会话自动排除、主大盘 `模型验真` 统计面板 + 双视图时间轴、`设置 → 模型验真集成` 三卡片配置中心（含一键安装 `lmfpd` 与策略配置）及 `agent-pulse verify` CLI；同步上线状态栏右键快捷菜单、`⌥+左键` 直达与内置 `CHANGELOG.md` 更新记录；单测增至 319 项全通过 |

### 2.2 架构概览

```text
本地只读数据源
  ├── ~/.gemini/antigravity{,-cli,-ide}/{brain,conversations,conversation_summaries.db}
  ├── ~/Library/Application Support/orca/agy-sessions/*/{brain,conversations,conversation_summaries.db}
  ├── ~/Library/Application Support/orca/agent-session-domain.db (只读 Orca Pi 归因索引)
  ├── ~/.claude/projects/**/*.jsonl (原生 Claude Code / Orca Claude)
  ├── ~/.codex/sessions/**/*.jsonl (originator 区分原生 Codex / Orca Codex)
  ├── ~/.pi/agent/{sessions/**/*.jsonl, models-store.json} (原生 Pi / Orca Pi)
  ├── ~/.gemini/tmp/*/chats/session-*.{json,jsonl} (Gemini CLI + projects.json)
  ├── ~/.local/share/opencode/{opencode.db, storage/message/**} (OpenCode SQLite + 旧版 JSON)
  ├── ~/Library/Application Support/{Code,Cursor,Windsurf,Antigravity}/.../saoudrizwan.claude-dev/tasks/* (Cline)
  └── ~/.local/share/gemini-task-bridge/* + ~/Library/Caches/com.google.GeminiMacOS/Logs/diagnostic*.log (可选伴侣监控)
            │
            ▼ (FSEvents + 文件字节偏移尾追 + mtime/size 缓存 + SQLite 增量只读 + Agent×Host 双维归因)
   AgentPulseCore (TelemetryStore + BridgeStore + VerifyStore/ModelVerifyRunner + NotificationEngine + UpdateEngine + LogParsers + PricingCatalog + SettingsStore)
            ├──► AgentPulseApp
            │      ├── NSStatusItem (可配置实时 tok/s / TPM / 费用 / 仅图标 + Bridge ⚠ 联动)
            │      ├── PopoverViewController (SwiftUI 416×668 动态 Agent×入口 + 5h/7d 滚动窗 + 4 色条 + Bridge 紧凑条)
            │      └── WKWebView Dashboard (50px 单行顶栏 + 作用域筛选 + 总览/明细分析/预警/Gemini Bridge/4段设置 + SKILL.md 抽屉)
            └──► agent-pulse CLI (终端汇总 -r 5h / -s / -H / live / drilldown / bridge / export-csv / open)
```

---

## 三、踩坑过程与解决方案

### 坑 1：Orca 隔离会话导致第三方工具统计归零 / 严重偏低
- **现象**：在 Orca 中调度 Antigravity 执行大量任务，但仅读取 `~/.gemini/antigravity` 的监控工具显示 `0` 或仅统计到原生 App 部分。
- **根因**：Orca 启动 `agy acp` 时传入 `--app-data-dir`，将 `brain`、`conversations` 与 `conversation_summaries.db` 隔离在 `~/Library/Application Support/orca/agy-sessions/<hash>/`。
- **方案**：在 `TelemetryPaths` 中统一发现并监听标准 Antigravity 根目录（App / CLI / IDE）与 Orca 全量 `agy-sessions/*` 目录；按渠道标记为 `agy-app` / `agy-orca` 等。经全量原始日志交叉审计，原生 App 与 Orca 之间会话重叠数为 `0`，实现全渠道零遗漏、零重复汇总。

### 坑 2：不同 Agent 日志格式差异导致 Token 翻倍或缓存重复计费
- **现象**：初期解析 Claude Code 与 Codex 日志时，同一轮对话的 Token 出现成倍虚增，或输入 Token 远超实际。
- **根因**：
  1. **Claude Code**：单个 API 响应的 `thinking`、`text`、`tool_use` 会拆分为多行 JSONL，每行共享同一个 `message.id` 并重复携带完整 `usage`。
  2. **Codex**：`last_token_usage.input_tokens` **已经包含** `cached_input_tokens`；且相邻 `token_count` 事件可能重复上报完全相同的 `total_token_usage` 快照。
- **方案**：
  1. Claude Code 按 `message.id` 聚合去重（用量取单次最大值，工具调用列表跨块合并）。
  2. Codex 严格执行 `uncached_input = max(0, input_tokens - cached_input_tokens)`，并通过 `CodexTotals` 对比跳过连续重复快照。
  3. Antigravity 按 `agy:<conversation_id>:<step_index>` 幂等去重。

### 坑 3：SQLite WAL 并发只读锁错误与「读不到最新几十秒数据」的取舍
- **现象**：
  - 初期直接只读打开运行中 Antigravity 的 `conversation_summaries.db` 报错 `unable to open database file`。
  - 后来为避锁全部加上 `?mode=ro&immutable=1`，但在读取 `conversations/<id>.db` 实时耗时时发现最新活跃步骤滞后（缺失最近 5~10 条未 checkpoint 的步骤）。
- **根因**：SQLite 的 `immutable=1` 会显式忽略 `-wal` 日志文件，只读主 `.db` 文件中的已检查点页。
- **方案**：
  - 对会话摘要元数据（`conversation_summaries.db`）继续使用 URI 编码 + `?mode=ro&immutable=1` 保稳。
  - 对单会话耗时库（`conversations/<id>.db`），采用**双策略只读打开**：优先使用 `?mode=ro` 配合 `sqlite3_busy_timeout(120ms)` 实时读取 WAL 最新行，仅当打开/查询失败（如无 `-shm` 场景）时无感回退 `?mode=ro&immutable=1`；同时监听 `.db` 与 `.db-wal` 两者 `mtime` 取较大值，并以 `WHERE idx > lastIdx` 增量拉取，确保毫秒级开销与零写入保证。

### 坑 4：`tok/s` 出现 `5K~29K tok/s` 的口径误导，与主流工具 `~92 t/s` 差距巨大
- **现象**：早期版本仅解析 `transcript.jsonl`（只有秒级 `created_at`，无单次请求耗时），直接把近 1 分钟总吞吐（如 `302.7K TPM`）除以 60 得到 `5.0K tok/s`，与主流开源监控工具显示的 `92 t/s`、`首字延迟 5.9s` 存在量级偏差。
- **根因**：
  1. 长上下文 Agent 请求中 **95%+ 是 Prompt Cache 复用读**，把总吞吐除以 60 反映的是「含缓存的上下文总流量」，而非模型生成吐字速度。
  2. 真实的单次请求耗时与首字到达时间藏在每会话独立的 SQLite 数据库 `conversations/<id>.db` 的 `steps.metadata` Protobuf 二进制字段中（`f1` = 请求发起、`f6` = 首字到达、`f7` = 请求完成，纳秒精度），且 `steps.idx` 与 `transcript.jsonl` 的 `step_index` **100% 精确一一对应**。
- **方案**：
  1. 在 `Parsers.swift` 中编写零依赖、带越界保护的 Swift Protobuf 线格式解码器（`parseAntigravityStepMetadataTiming`），同时提取 Antigravity App 与 Orca 全部会话的 `durationSec`、`ttftSec`、`decodeSec`。
  2. 为 Codex 解析 `task_started` / `tool_call_output` → `item_completed.started_at_ms` → `token_count` 的请求耗时与 TTFT；为 Claude Code 解析 `user` → `assistant` 边界耗时。
  3. 统一所有 `tok/s` 口径为加权真实模型输出速率 `Σ output_tokens ÷ Σ durationSec`，经实机对账与开源工具在原生 App 渠道上完全对齐（均速 `92~93 t/s`、TTFT `5.9s`、缓存命中率 `95.2%`），并扩展覆盖 Orca 与 Codex；同时以小号等宽字保留 `TPM / 有效 TPM / RPM` 承载含缓存总负载。

### 坑 5：冷启动扫描全量历史日志耗时过长（~7s）
- **现象**：CLI 执行单日查询或桌面端刚启动时，若扫描全部历史数百个 JSONL 文件，首屏等待约 7 秒。
- **方案**：为 `TelemetryStore.refreshIncremental(minMtime:)` 增加文件 `mtime` 预过滤——CLI 仅扫描目标时间窗内修改过的文件；桌面端采用两阶段启动（先秒级加载今日数据立即展示菜单栏与大盘，后台异步补扫历史文件）。

### 坑 6：菜单栏弹窗上下裁切与磨砂背景对比度偏低
- **现象**：`v0.1.0` 弹窗固定高度 `528pt` 无法容纳 `~556pt` 的 `VStack`，导致顶部标题栏与底部退出栏被上下裁切；底部橙色预警胶囊在半透明磨砂背景上对比度偏弱。
- **方案**：重构 `PopoverViewController` 为 `416×576` 顶部对齐布局，固定头部 `26pt` 与底部 `24pt`，将活跃会话列表放入 `maxHeight: 205` 的内部 `ScrollView`；底部预警胶囊区分高危红标与深橙色高对比配色。

### 坑 7：WKWebView 原生 `<input type="date">` 无法满足区间查询
- **现象**：原生日期控件只能选单日，在 macOS WebView 中弹出定位易遮挡下方 KPI 卡片。
- **方案**：替换为右对齐自定义日期区间浮层（`.date-popover`），支持开始/结束日期（自动纠正倒序选择）及「昨天 / 本周 / 上周 / 近 14 天 / 本月」一键预设；后端自动按单日返回 24 小时分时桶、按多日返回连续日期桶。

### 坑 8：历史旧会话预警淹没红标 & `(无工作区)` 标签缺乏辨识度
- **现象**：已完成的历史长会话持续触发高上下文预警，导致顶栏常年挂着 `预警 30+`，失去告警意义；未绑定目录的会话在活跃标签中全部显示 `(无工作区)`。
- **方案**：引入 `active_alert_window_minutes`（默认 30 分钟），将预警拆分为**当前活跃预警**（仅由此驱动红标，噪音下降约 90%）与**历史预警归档**，并支持单条静音与一键恢复；数据模型增加 `displayLabel`，无工作区时自动回退显示会话标题。

### 坑 9：Swift 6.4 严格并发模式与 C API 回调摩擦
- **现象**：使用 `swift-tools-version: 6.0` 编译 C 级 `FSEvents` 回调与 `sqlite3` 指针易触发大量 `Sendable` / 并发隔离报错。
- **方案**：在 `Package.swift` 中使用 `// swift-tools-version: 5.10`，配合内部 `NSLock` 显式保护共享状态，在本地 Swift 6.4.2 与 GitHub Actions `macos-15` 环境均实现零业务警告编译。

### 坑 10：渠道栏父子混排与裸名歧义（`AGY` / `App` / `Orca` 概念重叠）
- **现象**：接入 Pi 后渠道栏同时出现 `AGY`、`Orca`、`App`、`Claude`、`Codex`、`Pi`，其中 `AGY` 是父级而 `App` / `Orca` 仅是 AGY 的子集；且 Orca 实际同时调度 AGY、Codex、Claude 和 Pi，裸写 `Orca` 或 `App` 造成严重语义混淆。
- **根因**：把「Agent 引擎（谁在干活）」与「启动宿主（从哪启动）」两个正交维度压扁成了一排平铺按钮。
- **方案**：重构为 **Agent × 宿主（Host）双维度正交模型**——一级筛选收口为互斥 5 项（`全部` / `AGY` / `Claude` / `Codex` / `Pi`），二级筛选独立控制入口（`全入口` / `原生端` / `Orca`）；全端 Badge 统一显式带前缀（`AGY App` / `AGY Orca` / `Codex Orca` / `Pi Orca` / `Claude Orca` 等）。对于 Codex，优先信任 `session_meta.originator`（`orca_desktop` vs `Codex Desktop`），避免独立客户端打开 Orca worktree 目录时被误判为 Orca 会话。

### 坑 11：macOS `/var` 符号链接导致 Orca 数据库路径匹配失效 & 派发提示词污染标题
- **现象**：
  1. 单测在 `temporaryDirectory`（`/var/folders/...`）构造 Orca `agent-session-domain.db` 映射时，`FileManager.enumerator` 返回 `/private/var/folders/...` 导致精确字符串查找未命中。
  2. Orca 派发给 Pi / Codex / Claude 的首条用户消息包含长达 60+ 行的编排前置模板（以 `---` 和 `=== TASK ===` 分隔），直接截取首行会使会话标题全变成 `You are working inside Orca...` 或 `=== TASK ===`。
- **方案**：
  1. 在 `TelemetryStore` 读入 `providerHandleChain.nativeId` 及校验文件路径时统一使用 `URL(fileURLWithPath:).resolvingSymlinksInPath().path` 归一化，彻底兼容符号链接。
  2. 在 `LogParsers.cleanPiPromptTitle` 中识别 `You are working inside Orca`（优先定位 `=== TASK ===` 之后正文并去除 `#` 标题符）与 `The saved chat history below provides context`（定位 `Use the current user message for instructions.` 之后正文），并在 Pi / Claude / Codex 三个解析器复用。

### 坑 12：Gemini.app 不落盘精确 Token / 额度，且监控端不宜直接索取 AX 权限
- **现象**：接入 `gemini-task-bridge` 监控后，需要呈现 Gemini.app 的运行负载与「当前用量 / 每周限额」进度条；但 `Gemini.app` 本地不落盘云端精确 Token、推理强度或上下文窗口，且额度数据仅驻留在客户端内存 UI 中。若让 AgentPulse 直接申请 macOS 辅助功能（Accessibility）权限去抓取界面，会破坏纯只读监控工具的最小权限边界。
- **方案**：
  1. **只读解析诊断日志**：在 `BridgeStore` 中解析 `~/Library/Caches/com.google.GeminiMacOS/Logs/diagnostic*.log`，提取真实的 `[ClientTools]` 自主调用排行、`[Stream]` 流式耗时/首包延迟（`RECV#1`）/帧数、云端 RPC 延迟与 `over quota` 告警；回复字符数的表观估算与主大盘精确账单严格隔离。
  2. **复用已授权 Bridge 进程采集额度**：由已获 TCC 授权的 `gemini-task-bridge` 守护进程（`v2.4.0`）在设置页已打开时被动抓取，或通过控制面按需刷新（带 30s 冷却与前台/在途让路保护），写入 `0o600` 的 `.usage_quota.json`；AgentPulse 仅只读展示双进度条与重置倒计时，全程零额外 TCC 权限。

### 坑 13：多行顶栏与跨页常驻筛选栏/脉冲条造成视觉割裂与口径混淆
- **现象**：`v0.6.0` 中顶部叠放了「标题栏 + 7 项主导航 + 渠道/入口/时间筛选栏 + 实时速率脉冲条」共 4 层横条，切入 `设置` 或 `Gemini Bridge` 时仍常驻主大盘的 Token 筛选条与 AGY 实时速率，导致信息噪音高且设置页下方单价表过于拥挤。
- **方案**：在 `v0.7.0` 借鉴原生 macOS 控制台设计完成信息架构重构——顶部收口为单行 50px 统一栏（左侧极简品牌、居中 5 项圆角胶囊主导航、右侧紧凑状态/合并导出/主题）；严格绑定控件作用域（筛选条仅在 `总览` / `明细分析` 可见，实时脉冲条仅在 `总览` 可见）；将 `会话流水` / `项目详情` / `模型详情` 收口进 `明细分析` 二级分段，将 `设置` 拆分为 `常规偏好 | 模型单价 | Gemini Bridge 集成 | 存储与关于` 四段式视图并换用原生 Toggle 开关与整宽单价表。

### 坑 14：与开源 `token-monitor` 的定位边界及插件化评估
- **现象**：调研 `Javis603/token-monitor` 后发现其在主流 CLI 用量聚合与社区生态上非常成熟，同时提供 `tmApi: 1` 插件机制，需明确 AgentPulse 后续是继续独立演进还是转为插件。
- **方案**：经技术评估（详见 `docs/TODO.md`），保留 AgentPulse 原生 Swift 桌面端作为主形态（承载 Orca 隔离会话实时 `tok/s`/`TTFT`、Protobuf 毫秒耗时解析、状态栏脉冲监控与 Gemini Task Bridge 轻控制/Skill 编辑等插件机制无法替代的核心能力），同时规划将 Orca 与 Gemini Bridge 监控能力按契约沉淀为可共享逻辑，后续择机衍生轻量同名 `token-monitor` 插件。

---

## 四、验收与质量基准

- **单元测试**：`swift run agent-pulse-tests` → `246 passed, 0 failed`，覆盖 Antigravity 增量尾追、Claude 多块去重、Codex 缓存扣除与去重、Pi JSONL 与 `durationMs` / `models-store.json` 解析、四家 Agent 的 Orca 归因与 `Agent × 宿主` 正交筛选、5h/7d 滚动计费窗口、全渠道思考/推理 Token（含 Protobuf `9.9` 解码）、16 周贡献热力图、Gemini CLI / OpenCode（SQLite + 旧版 JSON 零重复）/ Cline 解析与扩展定价规则、自定义日期区间、CSV 导出，以及 `BridgeStore` 全链路（目录探测、预警联动、`diagnostic*.log` 遥测、`.usage_quota.json` 解析、`.config.lock` 原子写回、版本对比、MCP+Skill 双配置与 `SKILL.md` 备份读写）。
- **前端脚本校验**：CI 与本地均执行 `node` 解析验证 `dashboard.html` 内嵌 `<script>` 语法（`JS SYNTAX OK`）。
- **持续集成**：`.github/workflows/ci.yml` 在 `macos-15` 上执行三阶段校验（JS 语法检查 → 单元测试 → `swift build -c release`）。

---

## 五、后续规划（Roadmap）

完整插件化与演进待办已集中维护于 [docs/TODO.md](TODO.md)，核心方向包括：

- [ ] **GitHub Releases 自动分发**：新增 tag 触发的 Release Workflow，自动打包 `AgentPulse.app.zip` 与 `agent-pulse` 二进制附件并补充 README 实拍截图。
- [ ] **菜单栏模式细化**：区分「单请求真实生成速度（`tok/s`）」与「多会话并发总输出速率（空闲归 `0 tok/s`）」。
- [ ] **macOS 原生通知提醒**：集成 `UNUserNotificationCenter`，当活跃会话突破高危上下文线、发生缓存断崖或 Bridge 出现 `needs_attention` 时带冷却防抖推送原生通知。
- [ ] **`token-monitor` 同名轻量插件（`tmApi: 1`）**：基于统一只读解析口径输出 Orca 隔离会话与 Gemini Task Bridge 状态面板插件，与 AgentPulse 主应用协同演进。
