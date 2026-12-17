# AgentPulse 开发日志与踩坑复盘（v0.1.0 → v0.3.1）

本文档记录 **AgentPulse** 从零立项到 `v0.3.1` 稳定运行的完整开发进展、核心架构决策、关键踩坑过程与对应解决方案，供后续维护与二次开发参考。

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
| 命令行工具 (`agent-pulse`) | `Sources/AgentPulseCLI/` → `~/.local/bin/agent-pulse` | 已完成（汇总 / `live` / `drilldown` / `export-csv` / `open`） |
| 自动化测试 (`agent-pulse-tests`) | `Sources/AgentPulseTests/main.swift` | **72 passed, 0 failed** |
| 构建与安装脚本 | `scripts/build-app.sh`、`scripts/install.sh` | 已完成（含 CoreGraphics 动态生成 `.icns` 图标与旧版清理） |
| GitHub Actions CI | `.github/workflows/ci.yml` | 已通过（`macos-15` 全量 JS 校验 + 单测 + Release 编译，约 56s） |
| 公开仓库与版本标签 | `https://github.com/dff652/agent-pulse` | 已推送 `v0.3.0`、`v0.3.1` |

---

## 二、版本演进与核心架构

### 2.1 里程碑进展

| 版本 | 关键提交 | 核心里程碑 |
| :--- | :--- | :--- |
| `v0.1.0` | `3333b5a`、`4b3e1a9` | 完成多 Agent 只读解析引擎、`FSEvents` 实时监控、WKWebView 大盘、SwiftUI 菜单栏弹窗（渠道切换 + 15 分钟脉冲图 + 3 色缓存条）与 CLI |
| `v0.2.0` | `0551de6` | 修复菜单栏弹窗上下裁切；上线自定义日期区间浮层（快捷预设 + 起止日期自动互换）；补充版本与 GitHub 入口 |
| `v0.3.0` | `6bbb474` | 正式更名为 **AgentPulse**；拆分活跃预警与历史预警并支持静音；新增图形化设置页（`SMAppService` 开机自启、状态栏显示模式、阈值与单价编辑器）和 CI |
| `v0.3.1` | `8ce235f`、`aa570b4` | 接入 Antigravity/Orca `conversations/*.db` 纳秒级耗时 Protobuf 解码与 Codex/Claude 计时；全局切换真实模型生成速率 `tok/s` 与首字延迟 `TTFT`，小号字保留 `TPM/RPM` |

### 2.2 架构概览

```text
本地只读数据源
  ├── ~/.gemini/antigravity{,-cli,-ide}/{brain,conversations,conversation_summaries.db}
  ├── ~/Library/Application Support/orca/agy-sessions/*/{brain,conversations,conversation_summaries.db}
  ├── ~/.claude/projects/**/*.jsonl
  └── ~/.codex/sessions/**/*.jsonl
            │
            ▼ (FSEvents + 文件字节偏移尾追 + SQLite idx 增量读取)
   AgentPulseCore (TelemetryStore + LogParsers + PricingCatalog + SettingsStore)
            ├──► AgentPulseApp
            │      ├── NSStatusItem (可配置实时 tok/s / TPM / 费用 / 仅图标)
            │      ├── PopoverViewController (SwiftUI 416×576 实时卡片 + 15m 脉冲)
            │      └── WKWebView Dashboard (dashboard.html 交互大盘 + 下钻 + 设置页)
            └──► agent-pulse CLI (终端汇总 / 2s 实时监控 / 下钻 / CSV 导出)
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

---

## 四、验收与质量基准

- **单元测试**：`swift run agent-pulse-tests` → `72 passed, 0 failed`，覆盖 Antigravity 增量尾追、Claude 多块去重、Codex 缓存扣除与去重、Protobuf 耗时解码、SQLite 增量关联、设置与定价持久化、活跃/历史预警拆分与静音、自定义日期区间与 CSV 导出。
- **前端脚本校验**：CI 与本地均执行 `node` 解析验证 `dashboard.html` 内嵌 `<script>` 语法（`JS SYNTAX OK`）。
- **持续集成**：`.github/workflows/ci.yml` 在 `macos-15` 上执行三阶段校验（JS 语法检查 → 单元测试 → `swift build -c release`），当前 `main`（`v0.3.1`）已绿灯通过。

---

## 五、后续规划（Roadmap）

- [ ] **GitHub Releases 自动分发**：新增 tag 触发的 Release Workflow，自动打包 `AgentPulse.app.zip` 与 `agent-pulse` 二进制附件并补充 README 实拍截图。
- [ ] **菜单栏模式细化**：区分「单请求真实生成速度（`tok/s`）」与「多会话并发总输出速率（空闲归 `0 tok/s`）」。
- [ ] **macOS 原生通知提醒**：集成 `UNUserNotificationCenter`，当活跃会话突破高危上下文线或发生缓存断崖时带冷却防抖推送 `/compact` 建议。
- [ ] **预算 / 额度追踪与更多渠道**：支持日/月费用或吞吐上限进度条，并按需接入更多本地 AI Coding Agent 日志源。
