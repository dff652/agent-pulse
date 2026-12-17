# AgentPulse

轻量级原生 macOS 菜单栏 + 桌面大盘与 CLI 工具，用于**实时只读监控本机全渠道 AI Coding Agent 真实生成速率（`tok/s`）、首字延迟（`TTFT`）、总负载（`TPM / 有效 TPM / RPM`）、Prompt Cache 效率、上下文水位与等效 API 成本**。

> 原名 `AGY Pulse`，自 `v0.3.0` 起更名为 **AgentPulse**（自动迁移旧版 `~/.config/agy-pulse/pricing.json`）。

## 支持的数据源（纯本地只读，零侵入、不改写任何数据库）

- **Antigravity App**：`~/.gemini/antigravity/brain`
- **Antigravity in Orca（隔离会话）**：`~/Library/Application Support/orca/agy-sessions/*/brain`
- **Antigravity CLI / IDE**：`~/.gemini/antigravity-cli/brain`、`~/.gemini/antigravity-ide/brain`
- **Claude Code**：`~/.claude/projects/**/*.jsonl`（按 `message.id` 去重多内容块记录并合并工具调用；自动识别原生端与 Orca 派发会话）
- **Codex**：`~/.codex/sessions/**/*.jsonl`（精确扣除 `cached_input_tokens` 并按 `total_token_usage` 去重；依据 `session_meta.originator` 精确区分 `Codex` 原生端与 `Codex Orca`）
- **Pi**：`~/.pi/agent/sessions/**/*.jsonl`（覆盖本机 CLI 与 Orca 内置 Pi 会话，原生解析 `durationMs` 生成速率、`models-store.json` 上下文窗口，并只读关联 Orca `agent-session-domain.db` 识别 `Pi Orca`）

## 核心特性

1. **Agent × 宿主（Host）双维度正交监控**：
   - 第一维按 **Agent 引擎**互斥划分：`全部` / `AGY` / `Claude` / `Codex` / `Pi`；第二维按 **启动入口/宿主**划分：`全入口` / `原生端` / `Orca`，支持任意交叉筛选（例如一键查看 Orca 下全部 4 家 Agent 汇总，或对比 `Codex` 原生端与 `Codex Orca`）。
   - 全端 Badge 统一规范命名（`AGY App` / `AGY Orca` / `AGY CLI` / `AGY IDE` / `Claude` / `Claude Orca` / `Codex` / `Codex Orca` / `Pi` / `Pi Orca`），消除裸 `App` / 裸 `Orca` 歧义。
2. **真实模型生成速率（`tok/s`）+ 首字延迟（`TTFT`）+ 负载 `TPM`**：
   - 基于 macOS `FSEvents` + 文件增量尾追 + 只读增量解析 Antigravity/Orca `conversations/*.db`（纳秒级请求起止与首字时间戳）、Codex/Claude 事件耗时与 Pi 原生 `durationMs`，1–2 秒实时刷新。
   - **主显真实模型输出速率**（`Σ output_tokens ÷ Σ 请求耗时`，单位 `tok/s`）与 **真实首字延迟 TTFT**（`s`），小号副行保留**总 TPM / 有效 TPM / RPM** 负载指标。
   - 菜单栏弹窗支持 Agent × 入口双维切换、原生/Orca 实时占比、15 分钟迷你脉冲图、3 色缓存健康条，关闭主窗口后自动常驻菜单栏。
3. **智能预警降噪（活跃 vs 历史）**：
   - 自动拆分**当前活跃预警**（默认仅统计近 30 分钟内仍在运行的会话，仅由活跃预警驱动顶部红点）与**历史预警归档**。
   - 支持单条预警一键「忽略 / 静音」与一键恢复，无工作区会话自动回退展示会话标题，并自动剥离 Orca 派发任务与历史续聊前缀。
4. **自定义日期区间 & 会话逐轮下钻**：
   - 内置日期区间选择器（支持起止日期与昨日/本周/上周/近 14 天/本月快捷预设）。
   - 点击任意会话或预警，展开逐轮上下文增长曲线与缓存命中率曲线（标出断崖轮次）及工具调用明细。
5. **图形化偏好设置 & 模型单价编辑器**：
   - 支持 **开机自动启动**（原生 `SMAppService.mainApp`）、自定义菜单栏显示模式（今日吞吐 / 等效费用 / 实时 TPM / 输出速率 / 仅图标）、预警阈值调整。
   - 内置可视化模型单价表（持久化至 `~/.config/agent-pulse/pricing.json`，保存即时重算费用与缓存节省），支持一键导出 UTF-8 CSV / JSON。

## 构建与安装（macOS 13+, Swift 5.10+）

```bash
# 运行单元测试
swift run agent-pulse-tests

# 构建并安装到 /Applications/AgentPulse.app 和 ~/.local/bin/agent-pulse
bash scripts/install.sh
```

## CLI 常用命令

```bash
agent-pulse                                       # 今日全渠道汇总
agent-pulse -r 7d                                 # 近 7 天汇总（支持 today / 7d / 30d / all）
agent-pulse --from 2026-12-01 --to 2026-12-16     # 自定义日期区间汇总
agent-pulse -s agy -H orca                        # 双维度筛选：Agent（all/agy/claude/codex/pi）× 宿主（all/native/orca）
agent-pulse -H orca                               # 查看 Orca 全部 Agent（AGY + Codex + Claude + Pi）汇总
agent-pulse live                                  # 终端 2 秒实时速率监控（真实 tok/s / TTFT / TPM / RPM）
agent-pulse drilldown <session-id>                # 查看单个会话逐轮上下文与缓存命中曲线
agent-pulse export-csv report.csv                 # 导出 UTF-8 CSV
agent-pulse open                                  # 打开 AgentPulse.app 桌面端
agent-pulse --version                             # 查看版本与仓库信息
```

> 说明：Antigravity（原生 App / Orca / CLI / IDE）与 Codex 均解析真实单次请求起止耗时与首字时间戳，计算真实输出速率（`tok/s`）与首字延迟（`TTFT`）；Pi 解析原生毫秒级 `durationMs` 计算真实输出速率（日志未记录首字时间戳故 TTFT 显示 `-`）；含缓存的总体吞吐量以 `TPM`（每分钟 Token）独立展示，不混淆两者口径。

## 项目文档

- [变更日志（CHANGELOG.md）](CHANGELOG.md) — `v0.1.0` 至 `v0.4.0` 版本演进记录
- [开发日志与踩坑复盘（docs/DEVLOG.md）](docs/DEVLOG.md) — 完整开发进展、架构决策、11 项核心踩坑与解决方案记录
