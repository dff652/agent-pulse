# AgentPulse Roadmap & Plugin Evaluation TODO

Last updated: 2026-12-21

---

## 1. 竞品调研结论：`AgentPulse` vs `Javis603/token-monitor`

已调研 `https://github.com/Javis603/token-monitor`（`v0.111.0`，4.8k+ ★，Electron + React + Node，支持 57+ AI 工具及实验性 `tmApi: 1` 插件机制）：

- **定位对比**：
  - `token-monitor` 在广度（57+ 工具、多设备同步、Notch 刘海屏、Edge Dock、订阅账单、多账号切换）已高度成熟，但为 Electron 应用（常驻约 250–400MB），暂不支持本机 Orca 隔离会话目录（`~/Library/Application Support/orca/agy-sessions/*/brain`、`agent-session-domain.db`），且其 Gemini 额度需手动填写 Cookie。
  - `AgentPulse` 定位为 **极轻量原生 macOS 工作台（~40MB Swift）+ Orca 双维度归因 + `gemini-task-bridge` 伴侣调度与 AX 额度控制台**。
- **`tmApi: 1` 插件能力边界结论**：
  - ✅ **非常适合插件化**：`gemini-task-bridge` 监控与轻控制（独立 `page` / `home` / `notch` / `edgeDock` / `trayMenu` / `settings` 视图 + 本地 `backend.cjs`）、以及将 `.usage_quota.json` 注册为宿主 **原生 `limits` 额度模块**（无需手填 Cookie，直接原生渲染进 Limits/菜单栏/Notch）。
  - ⚠️ **不适合双栈重写**：`tmApi: 1` 目前无向宿主主数据库注入自定义 Token 数据源的写接口，且 Electron utility process 不宜依赖原生 C++ SQLite addon。**严禁**在 Node 中重写 Swift 的 Protobuf `9.9` / SQLite `TelemetryStore` 解析逻辑，否则维护成本翻倍且口径必然漂移。

---

## 2. `token-monitor` 插件化演进规划（待执行）

### 推荐架构：单一仓库分层复用（`agent-pulse/token-monitor-plugin/`）

- [ ] **插件命名与定位**：`id: "agent-pulse"`，展示名 **`AgentPulse (Gemini Bridge & Orca)`**，避免在 `token-monitor` 中显得与宿主功能重复。
- [ ] **模块 A · Gemini Task Bridge（纯 Node 零依赖，对所有 `token-monitor` 用户开箱即用）**：
  - [ ] `manifest.json`（`tmApi: 1`）：声明 `page`、`home`、`notch`、`settings` 视图 + 原生 `limits` 模块（`capabilities: ["cli"]`）。
  - [ ] `backend.cjs`：只读解析 `~/.local/share/gemini-task-bridge`（`.daemon_health.json`、`bridge_config.json`、`pairs.json`、`ledger.json`、`.usage_quota.json`、`control/*`、`sent/payloads/*`、`logs/bridge.log`）与 `diagnostic*.log` 客户端遥测；写操作调用 `~/.local/bin/gemini-task-bridge` CLI 与 `.config.lock` 原子写回。
  - [ ] 原生 `limits` 适配器：把 `.usage_quota.json` 映射为 `token-monitor` 原生 5h/周额度窗口，支持无 Cookie 自动刷新。
  - [ ] 3 步安装/升级向导 + 分宿主（Antigravity / Claude Code / Codex）MCP + Skill 配置 + `SKILL.md` 预览/编辑抽屉。
- [ ] **模块 B · Orca 隔离会话补充视图（零重复解析）**：
  - [ ] **短期过渡**：在插件 `backend.cjs` 检测 `~/.local/bin/agent-pulse` 存在时，直接调用 `agent-pulse -H orca --json` 渲染 Orca 隔离会话、真实 TTFT 与缓存断崖视图（100% 复用 Swift `AgentPulseCore`，零重复解析代码）。
  - [ ] **长期治本**：向 `Javis603/token-monitor`（或底层 `tokscale`）提交上游 PR，原生增加 Orca 隔离目录扫描与归因，合并后 Orca 自动融入主大盘总吞吐、热力图与多设备同步。
- [ ] **前端模块化复用**：抽取 Bridge 监控卡片与 `SKILL.md` 预览编辑器为共享 ES Module，供独立版 `AgentPulse`（`WKWebView`）与 `token-monitor` 插件版共用同一套 UI 源码与 JSON Schema。
- [ ] **打包与分发**：使用 `token-monitor` 官方 `scripts/build-plugin-package.js` 打包为 `.tmplugin` 验证安装、启用与卸载生命周期。

---

## 3. AgentPulse 独立桌面端当前与后续任务

- [x] `v0.6.0`：接入 Gemini Task Bridge 实时监控、轻控制、`diagnostic*.log` 客户端遥测、AX 用量限额双进度条与 3 步引导向导。
- [x] `v0.7.0`：全局极简控制台重构（单行顶栏 + 二级分段 + 原生 Toggle）、Bridge 远端版本检测与一键升级、分宿主 `MCP + Skill` 双配置与内置 `SKILL.md` 编辑器抽屉。
- [x] `v0.8.0`：原生可交互 macOS 系统通知（`NotificationEngine` 跃迁与冷却引擎 + Gemini.app 确认直达 + 防双弹窗联动）、独立「仅同步 Skill」操作、Universal macOS DMG/ZIP 自动发布流水线。
- [x] `v0.9.0`：集成 **Ikaleio/dubias (`lmfpd`) 模型指纹验真（方案 A+）**（第三方 HTTP API + macOS Keychain 密钥库 + 本机 4 大 CLI 无工具隔离采集 + 按 Agent 联动模型候选 + 5 态判定 + 自发探针自动排除 + 统计面板与全局时间轴/漂移轨双视图 + `设置 → 模型验真集成` 三卡片配置中心 + `agent-pulse verify` CLI），以及状态栏右键快捷菜单、`⌥+左键` 直达与内置 `CHANGELOG.md` 更新记录。
- [ ] 后续可选增强：
  - [ ] 读取 `Gemini.app` `app-settings.store` 只读校验推荐任务开关（`ZENABLEADVANCEDBACKUPS` / `ZPREVENTSLEEPDURINGTASKS`）并在 Bridge 面板提示。
  - [ ] 如用户需要，由 `gemini-task-bridge` 在派发时顺手采集 UI 模型档位名（`Fast` / `Thinking` / `Pro`）写入 `ledger.json`。
