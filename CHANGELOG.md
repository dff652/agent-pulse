# Changelog

All notable changes to **AgentPulse** are documented in this file.

## [v0.9.0] - 2026-12-21

### Added
- **模型指纹验真集成（基于 [Ikaleio/dubias](https://github.com/Ikaleio/dubias) `lmfpd` 松耦合方案 A+）**：
  - **统一执行器（`ModelVerifyRunner`）**：自动按优先级探测本机全局 `fpd` / `lmfpd`、回退 `bunx --bun lmfpd@latest` 或 `npx -y lmfpd@latest`；同时支持 **第三方 HTTP API**（`responses` / `chatcompletion` / `message` / `gemini`，可选 `--tokenizer` 分词器交叉验证与 `--image` 图像模式）以及 **4 个本机 Agent CLI 隔离探针**（`codex` 直走 Dubias `--codex-cli`；`pi` / `claude` / `agy` 以无工具/无落盘隔离模式采集 3 轮样本后交由 `lmfpd --input --json` 离线打分，支持运行中实时进度推送与手动取消）。
  - **5 态判定引擎与模型名规范化（`VerifyVerdictEngine`）**：自动剥离路由商前缀、思考强度后缀（`-xhigh` / `:high`）及日期/连字符差异；区分 **`matched`（一致）**、**`uncertain`（存疑）**、**`mismatch`（疑似偏移）**、**`out_of_bank`（未收录参考库，避免新模型误报）** 与 **`error`（执行失败）** 五种状态。
  - **安全隔离与遥测零污染**：已保存的第三方 API Key 写入 **macOS Keychain**（`Security.framework`，`io.agentpulse.verify.apikey`），绝不落盘明文 JSON，并通过 `API_KEY` 环境变量注入子进程（不出现在 CLI 参数中）；`verify-history.json`（上限 500 条）与 `verify-profiles.json` 严格采用 `0o600` 权限；`TelemetryStore` 默认自动排除 AgentPulse 自发验真探针会话（`excludeVerifyProbeSessions = true`，可随时在界面切换）。
  - **主大盘 `🔍 模型验真` 工作台 + `⚙ 设置 → 模型验真集成` 双区拆分（对齐 Gemini Bridge 架构）**：
    - **主 Tab `🔍 模型验真`（高频工作台）**：聚焦 4 卡 KPI 统计面板 + 5 色状态占比条、精简发起条（含紧凑引擎就绪徽章与 `⚙ 验真设置` 直达入口；按 Agent 联动模型候选与默认档位；API 模式一键点选 Keychain 密钥库配置）以及「🌐 全局时间轴 / 📈 按目标偏移轨迹」双视图与 Top-5 候选指纹抽屉。
    - **`⚙ 设置 → 模型验真集成`（低频配置三卡片）**：Step 1 Dubias 引擎体检与一键 `npm install -g lmfpd@latest`（含实时日志）；Step 2 探测策略与隔离（探针剔除开关、顶栏 Tab 显隐开关、默认样本轮数 1–3、单轮超时 30–300s、API 默认 Tokenizer/Image 开关、历史导出与清空）；Step 3 macOS Keychain 第三方 API 密钥库集中管理。
  - **CLI 扩展**：新增 `agent-pulse verify [env|history|--agent <codex|pi|claude|agy> -m <model>|-b <url> -m <model> --format ... [--tokenizer] [--image] [--json]]` 子命令。
  - **状态栏右键快捷菜单、悬停摘要与 `⌥ + 左键` 直达**：支持左键弹窗、右键/`Ctrl + 左键` 动态原生 `NSMenu`（直达各页、`Gemini Bridge` 整合子菜单、菜单栏显示模式盲切、系统通知/登录自启快捷开关、检查更新、更新记录与退出）、`⌥ + 左键` 零延迟直达总览，以及多行悬停摘要（Tooltip，开启「仅图标」模式亦可读）。
  - **应用内软件更新中心与内置更新记录（`UpdateEngine` + 单一真源 `CHANGELOG.md`）**：
    - 新增 `UpdateEngine`（`AgentPulseCore`）：直连 GitHub Releases API（`ETag` 缓存零限流损耗），支持 `稳定版 / 尝鲜版 (Pre-release)` 渠道、`1/6/24 小时` 定期自动检查、可选后台自动下载、自定义 HTTPS 下载镜像源、`CryptoKit` `SHA256SUMS.txt` 完整性校验，以及原子替换 `/Applications/AgentPulse.app` 与 `~/.local/bin/agent-pulse` 后自动重启。
    - `scripts/build-app.sh` 自动将根目录 `CHANGELOG.md` 打包进 `AgentPulse.app`，在 `设置 → 关于与更新`、状态栏右键菜单、系统应用菜单与页脚提供按版本折叠的时间线与全局更新记录抽屉（支持「更新前 / 更新后 / 关闭」显示时机与顶栏更新胶囊开关）。
  - **全端中英双语切换（`跟随系统` / `简体中文` / `English`）**：新增 `L10n` 原生多语言层与前端 `I18N` 引擎，在 `设置 → 常规偏好` 一键切换即可免重启实时同步主大盘、菜单栏弹窗、状态栏右键菜单、系统应用菜单与悬停摘要。
  - **页脚 GitHub Star 实时入口**：将页脚项目链接升级为 `★ Star` 胶囊按钮，后台异步缓存展示仓库实时 Star 计数并一键跳转 GitHub。
  - **供应商真实图标与筛选栏布局优化**：新增 `AppIconResolver` 自动提取本机已装 `.app`（`Antigravity.app` / `Orca.app` / `Gemini.app` / `Claude.app` / `Codex.app`）原生图标（100% 匹配 Dock 真实图标），纯 CLI 工具回退标准官方品牌矢量 SVG；筛选栏升级为“核心/有数据引擎平铺 + 溢出 `更多 ▾` 收口 + 非 Orca 引擎智能隐藏入口分段 + 紧凑时间胶囊”，1280px 与英文模式下均稳稳单行不折行。
  - **扩展功能模块启停开关与界面去技术化**：在 `设置 → 扩展功能`（整合 `Gemini Bridge` 与 `模型验真`）为两大扩展模块提供原生 `启用 / 禁用` 总开关，关闭后同步隐藏顶栏 Tab、状态栏右键菜单与 Popover 条并暂停对应预警与通知；全界面清理底层实现术语泄露，采用 150ms 即时 `ⓘ` 信息气泡与默认折叠的「数据存储与监控路径（高级）」实现渐进式披露。
  - **总览实时流向画布、额度融合卡与上下文水位可视化**：
    - 首屏升级为 **「工作区 → 会话」实时流向画布 + 「额度与滚动窗口」融合卡**，节点直显真实图标、运行呼吸灯、消耗与高水位/额度预警；趋势图右侧整合 **`分布排行`（渠道 / 工程 / 模型 / 工具）**，消除底部重复排行长瀑布。
    - 将 16 周热力图右侧留白重构为对称双卡：**左 48% 每日热力图 + 右 52%「上下文水位与 Token 构成」可视化卡**（100% Token 构成堆叠条 + Top 5 活跃会话水平水位刻度条 + 默认折叠的「会话诊断建议」），并移除独立「预警」一级主 Tab 消除告警疲劳。
  - **双外观模式与双界面风格主题（Style A + Style B）**：支持 `跟随系统 / 浅色 / 深色` 外观模式，以及 **`活力原生`**（本机真实 `.app` 图标 + 官方品牌色，Codex 修正为官方单色黑/白）与 **`极简单色`**（全套 `currentColor` 单色剪影与克制灰阶）双风格实时免重启切换，同步作用于主大盘与 Popover。
  - **高频/低频布局治理与配置备份闭环**：顶栏版本号胶囊拆分为纯图标 `↻` 刷新；全局 `⤓ 导出` 下沉至 `明细分析` 二级栏右侧；`设置 → 关于与更新` 新增成对 **「配置备份与恢复（导出 / 导入 JSON）」**；页脚版本号可直接点击打开更新记录抽屉。
  - **模型验真交互与 AGY CLI 探针修复**：修复 `agy` CLI 探针 `-p` 参数顺序导致吞掉 `--output-format` 报错的问题（改为 `--output-format json ... -p=<prompt>`）；将原生 `<datalist>` 升级为自定义全量下拉 Combobox，并自动归一化去重 `AGY CLI` 模型候选后缀（左侧选基础模型、右侧选思考档位，彻底消除重复与冲突）；优化 Dubias 边际证据不足时的 `弱置信` 说明文案，并修复「目标偏移轨」将弱置信恢复误标为红框漂移的问题、统一「偏移」术语。
  - **顶栏品牌视觉与交互筛选体验收口**：顶栏 Logo 升级为与菜单栏同源的极简矢量脉冲波形并新增可点击 `v0.9.0` 版本胶囊，精简原生窗口标题栏为 `AgentPulse`；额度卡片严格按所选渠道联动（`Codex` / `Gemini.app` / 无本地额度渠道说明）并动态更新 KPI 渠道标题；独立高优先级查询队列 `queryQueue` 使渠道与时间筛选毫秒级即时响应、不被后台全量扫描阻塞。
  - **菜单栏 Popover、品牌图标与零风险多渠道额度体系**：
    - `AppIconResolver` 补齐原生矢量品牌图标（Claude 珊瑚星芒、Codex 官方单色花瓣、Pi 几何 P、Gemini 四角星、OpenCode、Cline），菜单栏 Popover 与主大盘实现 100% 同款品牌图标与极简风联动，彻底告别字母占位块并同步清理主界面残留文件数指标。
    - 新增 **Codex 官方本地只读额度解析**（直接读取 `~/.codex/sessions` 原生 `rate_limits` 的 5h/7d 已用百分比、重置倒计时、套餐与 Credits，零联网、零凭据、零风险）与 **可选离线每日/每月费用预算上限（USD）**，全面覆盖主界面「额度与滚动窗口」卡与 Popover。
    - 补全 `ap-probe-*` 模型验真临时工作区兜底过滤；右键菜单移除低频 `更新记录…` 保持高频精炼。
  - **单测扩展**：新增 `ModelVerify`、`ModelVerifyRunner`（含 AGY `-p=` 参数防回归断言）、`VerifyModelCatalog`、`VerifyStrategyConfig`、`VerifyStore`、`TelemetryStore` 探针会话排除、`ConfigBackupPayload` 往返与 `UpdateEngine` 端到端测试，单元测试扩展至 **330 项全通过**。

### Changed
- **全端界面与文案精简统一**：顶栏主导航与设置二级分段统一为纯文字极简风格（移除混用的 Emoji 与符号）；总览卡片精简为 `5 小时滚动窗口` / `7 天滚动窗口` / `等效费用` 并去除无信息量英文尾标；全面对齐主界面、弹窗、顶部应用菜单与状态栏右键菜单术语（`打开总览` / `菜单栏显示` / `系统通知` / `登录时打开` / `设置…`）。

## [v0.8.0] - 2026-12-21

### Added
- **原生可交互 macOS 系统通知（`UNUserNotificationCenter`）**：
  - 新增纯 Swift 状态跃迁与冷却引擎 `NotificationEngine`：冷启动静默建立基线（绝不轰炸历史告警），仅对新发生的异常推送通知，并支持按异常类型去重与可配置冷却窗口（默认 15 分钟）。
  - **Gemini.app 确认直达交互**：`needs_attention` 确认卡片与窗口卡死通知附带 `唤起 Gemini.app` / `打开 Bridge 面板` 快捷按钮，直接点击通知本体即切到 `Gemini.app` 前台；任务超时/失败通知点击直达 `Gemini Bridge` 并展开该任务详情抽屉；同步覆盖守护进程失联、AX 权限缺失、`over quota` 配额超限及 AgentPulse 自身上下文高危/缓存断崖预警。
  - **设置项与防双弹窗联动**：在 `设置 → 常规偏好` 新增通知总开关、`🔔 测试通知`、Bridge/Token 分项开关、提示音与冷却时间配置；当检测到 `bridge_config.json` 仍开启旧版 `osascript` 通知时，自动展示一键「关闭旧版重复通知」提示条（在 `.config.lock` 下原子写入 `notifications: false`）。
- **独立「仅同步 Skill」按钮与旧实体目录迁移**：
  - `设置 → Gemini Bridge 集成 → Step 3` 支持按单个宿主或一键同步全部已检测 AI 工具的 Skill 软链（不改写 MCP 配置），并自动备份迁移旧机器 `~/.agents/skills/gemini-task-bridge` 实体目录。
- **GitHub Releases 自动化安装包分发（Universal macOS DMG + ZIP）**：
  - 升级 `scripts/build-app.sh` 支持 `BUILD_ARCH=universal`（Apple Silicon `arm64` + Intel `x86_64` 通用二进制），新增 `scripts/package-release.sh`（自动打包 `.dmg`、`.zip` 与 `SHA256SUMS.txt`）及 `.github/workflows/release.yml`（推送 `v*` 标签自动测试、打包并发布 GitHub Release）。

## [v0.7.0] - 2026-12-21

### Changed
- **全局桌面端极简架构重构（对标原生 macOS 控制台质感）**：
  - 合并顶部多行 Chrome 为单行 50px 统一顶栏：左侧极简品牌、居中 5 项圆角胶囊主导航（`总览` / `明细分析` / `预警` / `Gemini Bridge` / `设置`）、右侧状态刷新胶囊 + 合并后的 `⤓ 导出`（CSV/JSON 下拉）+ 主题切换。
  - 严格绑定控件作用域：Token 筛选条（Agent × 入口 × 时间区间）仅在 `总览` 与 `明细分析` 显示；实时速率脉冲条仅在 `总览` 显示，切入 `预警` / `Gemini Bridge` / `设置` 彻底零无关信息干扰。
  - 将 `会话流水` / `项目详情` / `模型详情` 收口进 `明细分析` 二级分段胶囊（完全兼容菜单栏弹窗直达跳转）。
  - 重构 `⚙ 设置` 页为 4 项二级分段（`常规偏好` / `模型单价` / `Gemini Bridge 集成` / `存储与关于`），引入 macOS 原生质感 Toggle 开关与整宽模型单价表。

### Added
- **Bridge 版本对比、远端更新日志与一键升级**：
  - 自动识别本机已有 `gemini-task-bridge` 源码目录与 Git 远端地址，一键拉取远端 `CHANGELOG.md` 对比语义化版本、展示更新摘要并提供一键升级。
- **分 AI 工具 `MCP + Skill` 双状态检测与同步接入**：
  - 针对 Antigravity / Claude Code / Codex 分别检测并展示 `MCP` 与 `Skill` 两枚状态徽章，点击接入时在自动备份原配置的前提下同步完成 MCP 注册与共享 Skill 单一真源软链。
- **内置 `SKILL.md` 预览 / 在线编辑抽屉**：
  - 支持从 `Gemini Bridge` 监控页与 `设置 → Bridge 集成` 打开，提供 Markdown 渲染预览、源码编辑、保存前自动 `.bak` 备份以及从 Git/备份一键还原。
- **规划文档**：新增 `docs/TODO.md`，记录与 `token-monitor` 的调研对比及后续插件化演进路线；单元测试扩展至 **246 项全通过**。

## [v0.6.0] - 2026-12-21

### Added
- **Gemini Task Bridge 实时监控与轻控制（解耦伴侣集成，零额外权限）**：
  - 新增 `BridgeStore`（`AgentPulseCore`）：自动探测 `~/.local/share/gemini-task-bridge`（兼容 `t3-gemini-bridge` 与 `GEMINI_TASK_BRIDGE_ROOT`），接入 `FSEvents` 实时监听，只读解析 `.daemon_health.json`、`bridge_config.json`、`pairs.json`、`ledger.json`、`control/*`、`sent/payloads/*` 与 `logs/bridge.log`。
  - **统一预警与菜单栏状态条**：自动将 `needs_attention`（等待人工确认卡）、`gemini_not_responding`（窗口卡死）、Daemon 心跳超时、AX 权限缺失、锁屏暂停与配额超限（`over quota`）并入 AgentPulse 活跃预警与状态栏 `⚠` 提示；Popover 底部新增紧凑 **Gemini Bridge** 状态条（支持一键唤起 `Gemini.app`）。
  - **主大盘 `Gemini Bridge` 专属 Tab**：切入该 Tab 时自动隐藏全局 Token 筛选栏与实时速率横幅，避免口径混淆；提供健康状态 KPI、任务吞吐与回复表观估算（不混入主大盘精确账单）、进行中/排队任务、任务流水与回复正文抽屉、Pair 配额与解绑、控制面队列和实时日志。
  - **Gemini.app 客户端诊断日志遥测（只读 `diagnostic*.log`）**：统计 `[ClientTools]` 自主调用本地工具 Top 排行（`view_file`、`run_command`、`grep_search` 等）、`[Stream]` 流式完成轮数/耗时/首包延迟（`RECV#1`）/帧数、云端 RPC 平均延迟以及 `over quota` 配额超限状态。
  - **安全轻控制 & CLI**：支持唤起 `Gemini.app`、通过本机 `gemini-task-bridge` CLI 执行服务重启 / Doctor 体检 / 模式切换 / Pair 解绑，并在 `.config.lock`（`flock(LOCK_EX)`）下原子写回 `bridge_config.json` 热加载并发与探测节流参数；CLI 新增 `agent-pulse bridge [--json]` 子命令。
  - **Gemini.app 用量限额进度条 & 3 步安装引导向导**：
    - 读取 `~/.local/share/gemini-task-bridge/.usage_quota.json`（由已授权 Bridge 静默被动采集或按需刷新），在 `Gemini Bridge` Tab 展示 **当前用量 % + 每周限额 % 双进度条、重置时间与 AI 剩余点数**，并在菜单栏弹窗紧凑展示当前用量百分比。
    - 在 **`⚙ 设置`** Tab 新增透明可控的 **3 步 Gemini Task Bridge 伴侣安装/升级与宿主接入向导**：Step 1 仓库源选择与安装日志实时输出；Step 2 一键打开辅助功能设置定位 `Python.app` + 5 阶段自动轮询绿灯体检；Step 3 按宿主（Antigravity / Claude Code / Codex）自主复制命令或先备份原配置后安全写入。
  - **单测扩展**：新增 `BridgeStore` 全链路断言（含目录探测、预警联动、额度解析、回复读取防路径穿越、锁保护配置更新、中英混合估算、`diagnostic*.log` 解析、安全 GitHub URL 校验与 Antigravity 配置备份合并），单元测试增至 **239 项全通过**。

## [v0.5.0] - 2026-12-17

### Added
- **5h / 7d 滚动计费窗口（Rolling Billing Blocks）**：
  - 在 `DashboardPayload` 新增独立于日历区间的 `billing_windows`（`window_5h` 与 `window_7d`），按当前 `sourceFilter` × `hostFilter` 实时统计吞吐、请求、缓存命中、等效成本、最早记录时间 `oldest_turn_at`、配额滑出回落倒计时 `resets_in_sec` 以及 5 小时 / 7 天迷你趋势桶。
  - 新增 `TimeRange.fiveHours = "5h"`，支持 CLI `-r 5h` 与主大盘 `近 5 小时` 切换；菜单栏弹窗新增紧凑双栏 5h/7d 滚动窗（高度升级至 `416×668` 零裁切）；主大盘总览新增双列 Billing Block 卡片；CLI 默认汇总新增 `滚动窗: 5h ... | 7d ...` 一行摘要。
- **思考 / 推理 Token 拆分（Thinking / Reasoning Tokens）**：
  - 在 `TurnRecord` 新增 `reasoningTokens`（严格保持 `outputTokens = visible + reasoning`，`totalTokens` 与费用零重复计算），在 `BucketStats` 新增 `reasoning` / `reasoning_pct`，在 `SessionSummaryRow` / `TurnDetailRow` 新增 `reasoning`，并在 CSV 导出新增 `reasoning_tokens` 列。
  - 扩展零依赖 Protobuf 解析器解码 Antigravity/Orca `steps.metadata` 字段 `9.9`（`thinking_tokens`），同步接入 Codex `reasoning_output_tokens`（兼容 `last_usage_includes_reasoning`）、Claude Code `output_tokens_details.thinking_tokens`（多块 `max` 合并）与 Pi `usage.reasoning`。
  - 主大盘总览 KPI、Billing Block、分时/分日图表指标胶囊（`思考推理`）、工程/模型/会话明细表、逐轮下钻、菜单栏弹窗 4 色进度条/图例以及 CLI 汇总/下钻全面展示思考量与占比。
- **GitHub 风格近 16 周每日消耗热力图**：
  - 在 `DashboardPayload` 新增自然周（周一至周日）对齐的 `heatmap`（`days`、`active_days`、`current_streak_days`、`longest_streak_days`、`peak_date`、`peak_total`、`total_tokens`），按四分位 / 幂次映射 0–4 级强度。
  - 主大盘总览新增支持明暗双主题的「每日消耗热力图（近 16 周）」卡片，支持悬停提示（日期、吞吐、请求、思考、等效成本）与点击任意日期直达当日 24 小时分时视图。
- **新增 3 个本地 Agent 数据源（Gemini CLI、OpenCode、Cline）与定价规则扩展**：
  - **Gemini CLI**（`gemini-cli`）：增量解析 `~/.gemini/tmp/*/chats/session-*.{json,jsonl}` 与 `~/.gemini/projects.json` 映射，精确扣除 `tokens.cached` 并归入 `tokens.thoughts` 思考推理。
  - **OpenCode**（`opencode`）：纯只读支持 `~/.local/share/opencode/opencode.db`（尊重 `$XDG_DATA_HOME`，WAL 实时读取）与旧版 `storage/message/**/*.json`，以统一 `opencode:<sessionId>:<msgId>` 保证迁移前后零重复。
  - **Cline**（`cline`）：覆盖 VS Code / Insiders / Cursor / Windsurf / Antigravity 及 `~/.cline` 任务目录，解析 `ui_messages.json` + `task_metadata.json`（按时间戳匹配模型切换、提取工具与 CWD 工程名）。
  - `PricingCatalog` 扩展多路由商前缀规范化（`openrouter/`、`x-ai/`、`deepseek/`、`qwen/`、`google-vertex/`、`amazon-bedrock/`、`github-copilot/`）并内置 `gemini-2.5-flash-lite`、`gemini-2.0-flash`、`claude-haiku-4-5`、`gpt-4.1(-mini)`、`gpt-4o`、`deepseek-r1/chat/v3`、`qwen`、`grok` 默认单价。
  - 菜单栏弹窗默认保持 5 项 Agent 标签，仅当检测到 `Gemini` / `OpenCode` / `Cline` 活跃时动态追加，避免 416px 弹窗拥挤。
- **单测扩展**：单元测试从 106 项扩展至 **208 项全通过**（覆盖 5h/7d 滚动窗、全渠道思考 Token 与 Protobuf `9.9`、16 周热力图、Gemini CLI / OpenCode SQLite+JSON 去重 / Cline 解析与新定价规则）。

## [v0.4.0] - 2026-12-17

### Added
- **Pi Agent 全量接入**：
  - 支持只读增量扫描与 `FSEvents` 实时监听 `~/.pi/agent/sessions/**/*.jsonl`（同时覆盖本机 Pi CLI 与 Orca 内置 Pi 会话）。
  - 自动读取 `~/.pi/agent/models-store.json` 映射各模型真实上下文窗口（如 Gemini 4 系列 1M），精准解析 `input` / `cacheRead` / `cacheWrite` / `output`（不重复计算内嵌 `reasoning`）、跳过 0-token 错误轮次、提取 `toolCall` 工具调用与原生毫秒级 `durationMs` 真实输出速率。
  - 规范化 `google-ai-ultra/` 等 provider 前缀并补充 `gemini-3.5-flash-lite` 默认定价规则，支持订阅账号等效 API 成本与缓存节省估算。
- **Agent × 宿主（Host）双维度正交筛选体系**：
  - 引入 `AgentHost`（`native` 原生端 / `orca` 编排宿主）及 `claude-orca`、`codex-orca`、`pi-orca` 具体渠道，在 `DashboardPayload` 中新增 `host_filter` 与 `by_host` 聚合分布。
  - 实现四家 Agent 的纯只读 Orca 归因：AGY 按隔离目录区分；Codex 优先依据 `session_meta.originator`（`orca_desktop` vs `Codex Desktop`）；Pi 只读关联 Orca `agent-session-domain.db`（`providerHandleChain.nativeId`）并结合工作区/派发特征；Claude Code 结合 `/orca/workspaces/` 与提示词标记。
  - CLI 新增 `-H / --host <all|native|orca>` 参数（支持 `-s <agent> -H <host>` 任意交叉及 `[按宿主入口分布]` 输出）。
- **单测扩展**：补充 Pi 解析、Orca 提示词标题提取、四家 Agent 宿主归因及 `Agent × 宿主` 正交组合断言，单元测试增至 **106 项全通过**。

### Changed
- **全端渠道栏与 Badge 规范化**：
  - 菜单栏弹窗（调整为 `416×604`）与主大盘顶层渠道收口为互斥的 5 项 **Agent**（`全部` / `AGY` / `Claude` / `Codex` / `Pi`），新增独立 **入口** 筛选条（`全入口` / `原生端` / `Orca`），并在弹窗实时展示当前 Agent 的 `原生 xx% · Orca xx%` 占比；点击渠道占比胶囊可直接联动切换 `(Agent, 入口)`。
  - 全端 Badge 统一明确归属前缀（`AGY App` / `AGY Orca` / `AGY CLI` / `AGY IDE` / `Claude` / `Claude Orca` / `Codex` / `Codex Orca` / `Pi` / `Pi Orca`），消除此前父子混排与裸 `App` / 裸 `Orca` 歧义。

### Fixed
- **Orca 派发任务与历史续聊标题提取**：自动剥离 `You are working inside Orca ... === TASK ===` 与 `The saved chat history below provides context ...` 模板前缀，恢复可读的真实任务标题。
- **macOS `/var` 符号链接路径匹配**：在只读匹配 Orca `agent-session-domain.db` 中的 Pi 会话路径时统一通过 `resolvingSymlinksInPath()` 归一化，避免符号链接导致的归因漏判。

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
