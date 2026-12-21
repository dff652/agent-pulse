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
- **Gemini CLI**：`~/.gemini/tmp/*/chats/session-*.{json,jsonl}`（解析 `tokens.cached` 扣除、`tokens.thoughts` 思考推理拆分、`toolCalls` 与 `~/.gemini/projects.json` 工程映射）
- **OpenCode**：`~/.local/share/opencode/opencode.db`（支持 `$XDG_DATA_HOME/opencode` 与旧版 `storage/message/**/*.json`，统一 `dedupKey` 迁移零重复，解析独立 `reasoning` 与 `time.completed - time.created` 耗时）
- **Cline**：`~/Library/Application Support/{Code,Code - Insiders,Cursor,Windsurf,Antigravity}/User/globalStorage/saoudrizwan.claude-dev/tasks/*/` 与 `~/.cline/data/tasks/*/`（解析 `ui_messages.json`、`task_metadata.json` 按时间戳匹配模型切换与工具调用）
- **Gemini Task Bridge（伴侣调度监控，可选自动探测）**：`~/.local/share/gemini-task-bridge`（兼容 `t3-gemini-bridge`，含 `.usage_quota.json`）与 `~/Library/Caches/com.google.GeminiMacOS/Logs/diagnostic*.log`（零额外 TCC 权限；监控守护进程健康、并发槽位、Gemini.app 用量限额、确认卡片 `needs_attention`、任务吞吐与回复正文、客户端工具调用，并通过本机 CLI 提供安全轻控制）

## 核心特性

1. **Agent × 宿主（Host）双维度正交监控**：
   - 第一维按 **Agent 引擎**互斥划分：`全部` / `AGY` / `Claude` / `Codex` / `Pi` / `Gemini CLI` / `OpenCode` / `Cline`（菜单栏弹窗默认展示 5 项，检测到 Gemini/OpenCode/Cline 活跃时自动动态展开）；第二维按 **启动入口/宿主**划分：`全入口` / `原生端` / `Orca`，支持任意交叉筛选。
   - 全端 Badge 统一规范命名（`AGY App` / `AGY Orca` / `AGY CLI` / `AGY IDE` / `Claude` / `Claude Orca` / `Codex` / `Codex Orca` / `Pi` / `Pi Orca` / `Gemini CLI` / `OpenCode` / `Cline`）。
2. **5h / 7d 滚动计费窗口（Rolling Billing Blocks）**：
   - 锚定当前时间 `now` 独立计算 **近 5 小时** 与 **近 7 天** 滚动吞吐、请求数、缓存命中率、等效成本、逐小时/逐日迷你趋势条，以及窗口内最早记录滑出回落倒计时（`Xh Ym` / `Xd Yh`）。
   - 支持 CLI `-r 5h` 与主大盘 `近 5 小时` 快捷切换，菜单栏弹窗内置紧凑双栏 5h/7d 滚动窗。
3. **思考 / 推理 Token 精细拆分（Thinking / Reasoning Tokens）**：
   - 统一保持 `outputTokens = visible + reasoning` 口径（`totalTokens` 与费用零重复计算）：零依赖解码 Antigravity/Orca `conversations/*.db` Protobuf `9.9` 字段，解析 Codex `reasoning_output_tokens`、Claude `output_tokens_details.thinking_tokens`、Pi `usage.reasoning`、Gemini CLI `tokens.thoughts` 与 OpenCode `tokens.reasoning`。
   - 全端展示思考量与占总输出比例（主大盘 KPI / 折线指标胶囊 / 工程·模型·会话明细表 / 逐轮下钻 / 菜单栏弹窗 4 色缓存与思考条 / CSV `reasoning_tokens` 列 / CLI）。
4. **GitHub 风格近 16 周每日消耗热力图**：
   - 按自然周（周一至周日）对齐最近 16 周每日消耗，自动按四分位 / 幂次映射 0–4 级强度色阶（适配明暗双主题），展示活跃天数、当前连续/最长连续天数与单日峰值；点击任意日期方块直接下钻当日 24 小时分时视图。
5. **真实模型生成速率（`tok/s`）+ 首字延迟（`TTFT`）+ 负载 `TPM`**：
   - 基于 macOS `FSEvents` + 文件增量尾追 + 只读增量解析 Antigravity/Orca `conversations/*.db`（纳秒级请求起止与首字时间戳）、Codex/Claude 事件耗时、Pi `durationMs` 与 OpenCode 请求耗时，1–2 秒实时刷新。
   - **主显真实模型输出速率**（`Σ output_tokens ÷ Σ 请求耗时`，单位 `tok/s`）与 **真实首字延迟 TTFT**（`s`），小号副行保留**总 TPM / 有效 TPM / RPM** 负载指标。
6. **智能预警降噪、自定义日期区间 & 可视化设置**：
   - 拆分**活跃预警**（默认近 30 分钟，仅由此驱动红点）与**历史预警归档**，支持单条静音与恢复；内置自定义日期区间选择、会话逐轮上下文/缓存断崖下钻、`SMAppService` 开机自启、可视化模型单价编辑器与 UTF-8 CSV / JSON 导出。
7. **Gemini Task Bridge 伴侣监控、用量限额与一键集成（v0.6.0–v0.7.0）**：
   - 检测到本机安装 `gemini-task-bridge` 时自动激活菜单栏紧凑状态条（含当前用量百分比）与主大盘 **`Gemini Bridge`** 专属 Tab（未安装用户零打扰），完全不申请 macOS 辅助功能权限。
   - 实时监测 LaunchAgent 心跳、并发槽位、Pair 配额与任务流水（支持回复正文抽屉），展示 **Gemini.app 当前用量 % / 每周限额 % 双进度条与重置倒计时**，并只读解析 `diagnostic*.log` 展示流式耗时/首包延迟、云端 RPC 延迟、客户端自主工具调用 Top 排行与配额超限告警；`needs_attention` 确认卡片与窗口卡死自动汇入预警中心和状态栏 `⚠` 提醒。
   - 支持一键唤起 `Gemini.app`、重启 LaunchAgent、运行 Doctor 体检、按需刷新额度、切换全局模式与安全热修改并发/节流参数（严格遵循 `.config.lock` + `0o600` 原子替换）。
   - 内置 **3 步引导安装/升级向导**（含远端 `CHANGELOG.md` 版本对比与一键升级）、**分 AI 工具（Antigravity / Claude Code / Codex）`MCP + Skill` 双状态检测与备份写入**，以及支持 Markdown 预览/源码编辑/自动备份还原的 **`SKILL.md` 编辑器抽屉**。
8. **原生 macOS 极简桌面控制台与状态栏交互（v0.7.0–v0.9.0）**：
   - 单行 50px 居中胶囊主导航（`总览` / `明细分析` / `预警` / `模型验真` / `Gemini Bridge` / `设置`）+ 合并导出下拉；严格按视图作用域显示筛选条与实时脉冲条，切入 `预警` / `模型验真` / `Gemini Bridge` / `设置` 零无关信息干扰。
   - `明细分析` 收口为 `会话流水 | 项目详情 | 模型详情` 二级分段；`设置` 重构为 `常规偏好 | 模型单价 | Gemini Bridge 集成 | 模型验真集成 | 关于与更新` 五段式视图，配备原生质感 Toggle 开关与整宽单价表。
   - **原生可交互系统通知与状态栏快捷操作**：基于 `UNUserNotificationCenter` 的状态跃迁与冷却引擎（冷启动静默基线、支持 `needs_attention` 确认卡片直达 `Gemini.app` 与防旧版双弹窗联动）；状态栏支持左键弹窗、右键/`Ctrl+左键` 原生快捷菜单、`⌥+左键` 零延迟直达总览、多行悬停摘要以及内置单一真源 `CHANGELOG.md` 更新记录抽屉。
9. **模型指纹验真（Dubias `lmfpd` 集成，v0.9.0）**：
   - 松耦合调用 `fpd` / `lmfpd`（自动回退 `bunx` / `npx`），同时支持 **第三方 HTTP API**（`responses` / `chatcompletion` / `message` / `gemini`，可选 Tokenizer 与 Image 模式）与 **本机 4 大 Agent CLI**（`codex`、`pi`、`claude`、`agy` 隔离无工具采集，模型候选列表与默认值随所选 Agent 自动联动本地配置与分源历史）。
   - 提供 **5 态判定**（一致 / 存疑 / 疑似偏移 / 未收录参考库 / 失败）、**macOS Keychain API Key 托管**（绝不明文落盘）、**自动排除自发探针会话**（不污染吞吐/热力图/账单）。
   - 采用与 `Gemini Bridge` 对齐的双区拆分：主大盘 `模型验真` 专注 4 卡统计 KPI + 5 色占比条 + 精简发起条 + 全局时间轴 / 目标偏移轨迹双视图 + Top-5 候选指纹抽屉；低频配置统一收口至 **`设置 → 模型验真集成`**（一键安装/更新 `lmfpd`、探测策略/轮数/超时与顶栏 Tab 显隐开关、macOS Keychain API 密钥库）。

## 下载与安装（macOS 13+）

### 方式一：直接下载安装包（推荐）
前往 [GitHub Releases](https://github.com/dff652/agent-pulse/releases/latest) 下载：
- **`AgentPulse-vX.Y.Z-macos-universal.dmg`**（Apple Silicon + Intel 通用，双击拖入 `Applications` 即可）
- **`AgentPulse-vX.Y.Z-macos-universal.zip`**（内含 `AgentPulse.app` 与 `agent-pulse` 命令行工具）

> 首次打开提示「无法验证开发者 / 已损坏」（开源 ad-hoc 签名未公证）时，执行一次放行命令即可正常打开：
> ```bash
> xattr -cr /Applications/AgentPulse.app
> ```

### 方式二：从源码构建（Swift 5.10+）

```bash
# 运行单元测试
swift run agent-pulse-tests

# 构建并安装到 /Applications/AgentPulse.app 和 ~/.local/bin/agent-pulse
bash scripts/install.sh
```

## CLI 常用命令

```bash
agent-pulse                                       # 今日全渠道汇总（含 5h/7d 滚动窗与思考占比）
agent-pulse -r 5h                                 # 近 5 小时滚动计费窗口汇总（支持 5h / today / 7d / 30d / all）
agent-pulse --from 2026-12-01 --to 2026-12-17     # 自定义日期区间汇总
agent-pulse -s agy -H orca                        # 双维度筛选：Agent（all/agy/claude/codex/pi/gemini-cli/opencode/cline）× 宿主（all/native/orca）
agent-pulse -H orca                               # 查看 Orca 全部 Agent（AGY + Codex + Claude + Pi）汇总
agent-pulse live                                  # 终端 2 秒实时速率监控（真实 tok/s / TTFT / TPM / RPM）
agent-pulse drilldown <session-id>                # 查看单个会话逐轮上下文与缓存命中曲线
agent-pulse bridge [--json]                       # 查看 Gemini Task Bridge 守护状态、槽位、用量限额、吞吐与客户端遥测
agent-pulse verify env [--json]                   # 检测 Dubias (lmfpd/npx/bunx) 与本机 Agent CLI 验真环境
agent-pulse verify --agent codex -m gpt-6.2-astra # 验真本机 Agent CLI（支持 codex / pi / claude / agy）
agent-pulse verify -b https://api.example.com/v1 -m claude-opus-5 --format message --tokenizer  # 验真第三方 HTTP API（API_KEY 走环境变量）
agent-pulse verify history [--limit 20] [--json]  # 查看模型验真历史记录与统计汇总
agent-pulse export-csv report.csv                 # 导出 UTF-8 CSV
agent-pulse open                                  # 打开 AgentPulse.app 桌面端
agent-pulse --version                             # 查看版本与仓库信息
```

> 说明：Antigravity（原生 App / Orca / CLI / IDE）与 Codex 均解析真实单次请求起止耗时与首字时间戳，计算真实输出速率（`tok/s`）与首字延迟（`TTFT`）；Pi 解析原生毫秒级 `durationMs` 计算真实输出速率（日志未记录首字时间戳故 TTFT 显示 `-`）；含缓存的总体吞吐量以 `TPM`（每分钟 Token）独立展示，不混淆两者口径。

## 项目文档

- [变更日志（CHANGELOG.md）](CHANGELOG.md) — `v0.1.0` 至 `v0.9.0` 版本演进记录
- [开发日志与踩坑复盘（docs/DEVLOG.md）](docs/DEVLOG.md) — 完整开发进展、架构决策、核心踩坑与解决方案记录
- [规划与插件路线图（docs/TODO.md）](docs/TODO.md) — 竞品调研结论、`token-monitor` 插件化演进与后续待办
