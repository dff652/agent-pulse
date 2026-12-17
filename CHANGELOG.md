# Changelog

All notable changes to **AgentPulse** are documented in this file.

## [v0.3.1] - 2026-12-16 (`aa570b4`)

### Added
- **真实模型输出速率（`tok/s`）与首字延迟（`TTFT`）**：
  - 新增零依赖 Swift Protobuf 线格式解析器，只读增量读取 Antigravity 与 Orca `conversations/<id>.db` 中 `steps.metadata` 的纳秒级时间戳（请求发起 `f1`、首字到达 `f6`、生成完成 `f7`）。
  - 为 Codex 与 Claude Code 日志新增请求起止边界与 `item_completed.started_at_ms` 计时解析。
  - 在 `BucketStats`（总览 / 分渠道 / 分模型 / 分工程）与 `TurnDetailRow`（会话逐轮下钻）中新增 `avg_output_tok_per_sec`、`avg_ttft_sec` 与 `timed_reqs`。
- **单测扩展**：新增 Protobuf 耗时解码、SQLite 增量关联、Codex 计时/TTFT 断言，单元测试增至 **72 项全通过**。

### Changed
- **指标语义统一**：顶部状态栏、菜单栏弹窗与主大盘突出显示真实模型输出速率（`Σ output_tokens ÷ Σ 请求耗时`，单位 `tok/s`）与首字延迟（`TTFT`）；小号副行保留含缓存总吞吐 `TPM`、`有效 TPM` 与 `RPM`，彻底消除缓存读导致的虚高 `tok/s` 误导。
- **状态栏展示优化**（含 `8ce235f`）：活跃状态默认展示 `tok/s · 活跃会话数`，并在设置中支持切换「智能速率 / 常显真实生成速率 / 实时 TPM / 等效费用 / 仅图标」；提升弹窗底部活跃预警徽章对比度。

## [v0.3.0] - 2026-12-16 (`6bbb474`)

### Added
- **全面更名为 AgentPulse**：仓库、Swift 模块、App Bundle（`io.agentpulse.desktop`）、CLI（`agent-pulse`）与配置目录（`~/.config/agent-pulse/`）统一更名，并自动兼容迁移旧版 `~/.config/agy-pulse/pricing.json`。
- **预警降噪体系**：按可配置活跃窗口（默认 30 分钟）拆分「活跃预警」（仅由此驱动红标）与「历史预警归档」，新增单条静音/恢复与无工作区 `displayLabel` 标题回退。
- **原生设置页 & 可视化单价编辑器**：支持 `SMAppService.mainApp` 开机自启、菜单栏显示模式、上下文预警/高危阈值与缓存断崖跌幅配置，以及大盘内直接编辑模型单价实时重算。
- **GitHub Actions CI**：新增 `.github/workflows/ci.yml`（`macos-15` 自动运行 JS 语法检查、单元测试与 Release 构建）。

## [v0.2.0] - 2026-12-16 (`0551de6`)

### Added
- **自定义日期区间查询**：替换单日日期框为区间选择浮层，支持起止日期（倒序自动互换）与「昨天 / 本周 / 上周 / 近 14 天 / 本月」快捷预设，单日自动切换 24h 分时图、跨日切换按日柱图。
- **版本与仓库信息**：大盘与菜单栏集成版本号与 GitHub 仓库入口；CLI 增加 `--from` / `--to` / `--version`。

### Fixed
- **菜单栏弹窗上下裁切问题**：将弹窗重构为 `416×576` 顶部对齐布局，固定头尾高度并将活跃会话列表包裹在内部 `ScrollView` 中。

## [v0.1.0] - 2026-12-15 (`3333b5a` ~ `4b3e1a9`)

### Added
- 首个原生 macOS 多 Agent 只读遥测桌面端 + 菜单栏 + CLI 工具（原名 `AGY Pulse`）：
  - 支持 Antigravity（App / Orca 隔离会话 / CLI / IDE）、Claude Code、Codex 全渠道只读增量扫描。
  - 基于 macOS `FSEvents` + 文件字节偏移尾追的 1–2 秒实时刷新。
  - SwiftUI 菜单栏弹窗（渠道切换、15 分钟迷你脉冲图、3 色缓存健康条、活跃会话水位）与 WKWebView 主大盘（分时/分日图表、渠道/模型/工程明细、逐轮下钻曲线、UTF-8 CSV / JSON 导出）。
