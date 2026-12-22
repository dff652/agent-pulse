<p align="right">
  <strong>简体中文</strong> · <a href="./README.en.md">English</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/hero-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="./assets/readme/hero-light.svg">
    <img src="./assets/readme/hero-light.svg" width="100%" alt="AgentPulse — 原生 macOS 多 Agent AI 编程实时遥测控制台，支持真实 tok/s、首字延迟 TTFT、缓存效率、滚动额度与模型验真">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/dff652/agent-pulse/releases/latest"><img src="https://img.shields.io/github/v/release/dff652/agent-pulse?style=flat-square&color=2563EB" alt="Latest Release"></a>
  <a href="https://github.com/dff652/agent-pulse/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/dff652/agent-pulse/ci.yml?branch=main&style=flat-square" alt="CI Status"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B%20Universal-0F172A?style=flat-square&logo=apple&logoColor=white" alt="macOS 13+ Universal">
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-059669?style=flat-square" alt="MIT License"></a>
</p>

**AgentPulse** 是一款轻量级原生 macOS 菜单栏、桌面控制台与 CLI 工具，用于**纯本地只读监控**本机多款 AI Coding Agent 的真实生成速率（`tok/s`）、首字延迟（`TTFT`）、Prompt Cache 命中率、5h / 7d 滚动消耗与官方本地额度、上下文水位及模型指纹验真。

---

## 快速安装（macOS 13+）

### 方式一：直接下载安装包（推荐）

前往 [GitHub Releases](https://github.com/dff652/agent-pulse/releases/latest) 下载 Apple Silicon & Intel 通用包：

- **`AgentPulse-vX.Y.Z-macos-universal.dmg`** — 双击打开，将 `AgentPulse.app` 拖入 `Applications` 即可运行。
- **`AgentPulse-vX.Y.Z-macos-universal.zip`** — 同时包含 `AgentPulse.app` 与 `agent-pulse` 命令行工具。

> 开源版本采用 ad-hoc 签名（未付费公证），首次打开如遇系统拦截，在终端执行一次放行命令即可：
> ```bash
> xattr -cr /Applications/AgentPulse.app
> ```

### 方式二：从源码一键构建安装（Swift 5.10+）

```bash
git clone https://github.com/dff652/agent-pulse.git
cd agent-pulse
bash scripts/install.sh
```

安装完成后可从顶部菜单栏随时呼出 **Popover 速览**（左键）、**原生快捷菜单**（右键 / `Ctrl+左键`）或 **零延迟直达总览**（`⌥+左键`）。

---

## 核心能力

| 能力模块 | 解决什么问题 |
| :--- | :--- |
| **真实速率与首字延迟** | 区分真实模型输出速率（`tok/s`）、首字延迟（`TTFT`）与含缓存总负载（`TPM / RPM`），`FSEvents` 1–2 秒实时跳动 |
| **Agent × 宿主双维筛选** | 统一聚合 Antigravity、Claude Code、Codex、Pi、Gemini CLI、OpenCode、Cline，并按 `原生端 / Orca` 宿主正交交叉筛选 |
| **零风险额度与滚动窗口** | 内置 `5h / 7d` 滚动计费窗口与回落倒计时；零联网直读 **Codex 本地官方 `rate_limits`**，支持 **离线每日/每月预算上限（USD）** 与可选 **Gemini.app 额度** |
| **实时流向画布与上下文水位** | 首屏可视化呈现 `工作区 → 会话` 实时拓扑、16 周每日消耗热力图、Token 构成（含思考/推理拆分）与按窗口占比着色的上下文水位条 |
| **模型指纹验真（可选扩展）** | 松耦合集成 [Dubias (`lmfpd`)](https://github.com/Ikaleio/dubias)，支持本机 4 大 CLI（Codex / Pi / Claude / AGY）与第三方 HTTP API（macOS Keychain 托管密钥），识别模型偏移并自动剔除探针会话 |
| **原生体验与配置闭环** | 浅/深色 + `活力原生 / 极简单色` 双主题风格、中英双语免重启切换、内置应用更新中心（SHA256 校验）、原生可交互通知与 JSON 配置备份恢复 |

---

## 零侵入本地架构

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/architecture-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="./assets/readme/architecture-light.svg">
    <img src="./assets/readme/architecture-light.svg" width="100%" alt="AgentPulse 三段式纯本地架构：只读本机各 AI 工具日志，经 Swift FSEvents 增量引擎聚合后输出到状态栏 Popover、macOS 桌面控制台与 CLI，零云端上传、零额外权限">
  </picture>
</p>

<details>
<summary>查看全部支持的数据源与本地只读路径</summary>

- **Antigravity App / CLI / IDE**：`~/.gemini/antigravity/brain`、`~/.gemini/antigravity-cli/brain`、`~/.gemini/antigravity-ide/brain`（同步只读解析 `conversations/*.db` 纳秒级耗时与思考 Token）
- **Orca 隔离会话**：`~/Library/Application Support/orca/agy-sessions/*/brain` 及 Orca 派发的 Claude / Codex / Pi 会话
- **Claude Code**：`~/.claude/projects/**/*.jsonl`（按 `message.id` 去重并合并工具调用）
- **Codex**：`~/.codex/sessions/**/*.jsonl`（精确扣除缓存输入、原生解析官方 5h/7d `rate_limits`）
- **Pi**：`~/.pi/agent/sessions/**/*.jsonl`（原生 `durationMs` 速率与 `models-store.json` 上下文窗口）
- **Gemini CLI**：`~/.gemini/tmp/*/chats/session-*.{json,jsonl}`（解析缓存扣除与 `thoughts` 思考推理）
- **OpenCode**：`~/.local/share/opencode/opencode.db`（严格 `?mode=ro` 只读，兼容旧版 JSON 存储）
- **Cline**：VS Code / Cursor / Windsurf / Antigravity `saoudrizwan.claude-dev/tasks/*/` 与 `~/.cline/data/tasks/*/`
- **Gemini Task Bridge（可选伴侣扩展）**：`~/.local/share/gemini-task-bridge` 与 `Gemini.app` 诊断日志（默认可在「设置 → 扩展功能」一键启停）

</details>

---

## 安全与隐私边界

| 维度 | AgentPulse 策略 |
| :--- | :--- |
| **核心监控** | 纯本地只读日志文件，**不读取对话正文与代码**，不注入进程、不拦截网络、零云端上报 |
| **系统权限** | **零额外 macOS TCC 权限**（不申请辅助功能、录屏或完全磁盘访问权限） |
| **额度采集** | 绝不读取浏览器 Cookie 或私密登录凭据调厂商内部接口；仅解析本地原生日志（Codex）与离线预算 |
| **密钥与更新** | 模型验真第三方 API Key 存入 **macOS Keychain**（仅本机可读）；应用更新包强制执行 `CryptoKit SHA256` 校验 |

---

## CLI 常用命令

```bash
agent-pulse                                       # 今日全渠道汇总（含 5h/7d 滚动窗与思考占比）
agent-pulse -r 5h                                 # 近 5 小时滚动窗口汇总（支持 5h / today / 7d / 30d / all）
agent-pulse -s agy -H orca                        # 双维度筛选：Agent × 宿主（native / orca）
agent-pulse live                                  # 终端 2 秒实时速率监控（tok/s · TTFT · TPM · RPM）
agent-pulse drilldown <session-id>                # 查看单会话逐轮上下文与缓存命中曲线
agent-pulse verify --agent codex -m gpt-6.3-astra # 发起本机 CLI 模型指纹验真（支持 codex / pi / claude / agy）
agent-pulse bridge [--json]                       # 查看可选 Gemini Task Bridge 状态与额度
agent-pulse export-csv report.csv                 # 导出 UTF-8 报表
agent-pulse open                                  # 唤起 AgentPulse.app 桌面控制台
```

---

## 项目文档与开源协议

- [更新记录（CHANGELOG.md）](./CHANGELOG.md) — `v0.1.0` 至 `v0.9.0` 完整版本演进
- [开发日志（docs/DEVLOG.md）](./docs/DEVLOG.md) — 架构决策、性能调优与踩坑复盘
- [演进路线（docs/TODO.md）](./docs/TODO.md) — 竞品调研与后续插件化规划
- 开源协议：[MIT License](./LICENSE)
