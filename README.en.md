<p align="right">
  <a href="./README.md">简体中文</a> · <strong>English</strong>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/hero-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="./assets/readme/hero-light.svg">
    <img src="./assets/readme/hero-light.svg" width="100%" alt="AgentPulse — Native macOS Multi-Agent AI Telemetry Console for real-time tok/s, TTFT, cache efficiency, local quotas, and model verification">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/dff652/agent-pulse/releases/latest"><img src="https://img.shields.io/github/v/release/dff652/agent-pulse?style=flat-square&color=2563EB" alt="Latest Release"></a>
  <a href="https://github.com/dff652/agent-pulse/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/dff652/agent-pulse/ci.yml?branch=main&style=flat-square" alt="CI Status"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B%20Universal-0F172A?style=flat-square&logo=apple&logoColor=white" alt="macOS 13+ Universal">
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-059669?style=flat-square" alt="MIT License"></a>
</p>

**AgentPulse** is a lightweight native macOS menu bar app, desktop telemetry console, and CLI for **100% local, read-only monitoring** of multi-agent AI coding tools — tracking real output speed (`tok/s`), time-to-first-token (`TTFT`), prompt cache hit rate, `5h / 7d` rolling usage & local quotas, context waterlines, and model fingerprint verification.

---

## Quick Install (macOS 13+)

### Option 1: Prebuilt Universal Release (Recommended)

Download the latest Apple Silicon + Intel universal build from [GitHub Releases](https://github.com/dff652/agent-pulse/releases/latest):

- **`AgentPulse-vX.Y.Z-macos-universal.dmg`** — drag `AgentPulse.app` into `/Applications`.
- **`AgentPulse-vX.Y.Z-macos-universal.zip`** — bundles both `AgentPulse.app` and the `agent-pulse` CLI.

> Open-source builds are ad-hoc signed (not notarized). If macOS Gatekeeper blocks the first launch, clear the quarantine attribute once:
> ```bash
> xattr -cr /Applications/AgentPulse.app
> ```

### Option 2: Build from Source (Swift 5.10+)

```bash
git clone https://github.com/dff652/agent-pulse.git
cd agent-pulse
bash scripts/install.sh
```

Once running, click the menu bar icon for the **live Popover**, right-click (`Ctrl+Click`) for the **native context menu**, or press **`⌥+Click`** to jump directly to the desktop Overview.

---

## Core Capabilities

| Area | What You Get |
| :--- | :--- |
| **True Speed & TTFT** | Separates genuine model decode speed (`tok/s`) and first-token latency (`TTFT`) from total cached throughput (`TPM / RPM`), updating every 1–2s via macOS `FSEvents` |
| **Agent × Host Filtering** | Unified telemetry for Antigravity, Claude Code, Codex, Pi, Gemini CLI, OpenCode, and Cline with orthogonal `Native / Orca` host filtering |
| **Zero-Risk Quotas & Rolling Windows** | Live `5h / 7d` rolling billing blocks with reset countdowns, read-only **Codex official local `rate_limits`**, optional **offline daily/monthly USD budget caps**, and optional **Gemini.app quota** |
| **Flow Canvas & Context Waterline** | `Workspace → Session` live topology, 16-week daily consumption heatmap, token composition (with reasoning/thinking split), and window-percentage context waterlines |
| **Model Fingerprint Verify (Optional)** | Loose-coupled [Dubias (`lmfpd`)](https://github.com/Ikaleio/dubias) integration for 4 local CLIs (Codex / Pi / Claude / AGY) and third-party HTTP APIs (Keychain-backed secrets, probe sessions auto-excluded) |
| **Native Polish & Backup** | Light/Dark + `Native / Minimal` themes, live Chinese/English switching, in-app SHA256-verified updater, interactive macOS notifications, and JSON config export/import |

---

## Local-Only Read-Only Architecture

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/architecture-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="./assets/readme/architecture-light.svg">
    <img src="./assets/readme/architecture-light.svg" width="100%" alt="AgentPulse three-stage local architecture: read-only local AI logs feed AgentPulseCore via FSEvents with zero cloud uploads or extra permissions, rendering to the Menu Bar Popover, macOS Desktop Console, and CLI">
  </picture>
</p>

<details>
<summary>Supported local log sources (strictly read-only)</summary>

- **Antigravity App / CLI / IDE**: `~/.gemini/antigravity/brain`, `~/.gemini/antigravity-cli/brain`, `~/.gemini/antigravity-ide/brain`
- **Orca Isolated Sessions**: `~/Library/Application Support/orca/agy-sessions/*/brain` plus Orca-hosted Claude / Codex / Pi sessions
- **Claude Code**: `~/.claude/projects/**/*.jsonl`
- **Codex**: `~/.codex/sessions/**/*.jsonl` (including native `rate_limits` 5h/7d quota snapshots)
- **Pi**: `~/.pi/agent/sessions/**/*.jsonl`
- **Gemini CLI**: `~/.gemini/tmp/*/chats/session-*.{json,jsonl}`
- **OpenCode**: `~/.local/share/opencode/opencode.db` (`?mode=ro` strictly read-only)
- **Cline**: IDE `saoudrizwan.claude-dev/tasks/*/` & `~/.cline/data/tasks/*/`
- **Gemini Task Bridge (Optional Extension)**: `~/.local/share/gemini-task-bridge` & `Gemini.app` diagnostics (toggleable in `Settings → Extensions`)

</details>

---

## Privacy & Security Boundaries

| Boundary | Policy |
| :--- | :--- |
| **Core Telemetry** | Strictly local read-only log parsing — **never reads chat bodies or source code**, zero cloud uploads |
| **macOS Permissions** | **Zero extra TCC permissions** (no Accessibility, Screen Recording, or Full Disk Access required) |
| **Quota Tracking** | Never scrapes browser cookies or private OAuth tokens; uses only native local log fields (Codex) and offline user budgets |
| **Secrets & Updates** | Model Verify API keys live in **macOS Keychain** (this device only); app updates enforce `CryptoKit SHA256` verification |

---

## CLI Essentials

```bash
agent-pulse                                       # Today's summary across all local agents
agent-pulse -r 5h                                 # Rolling 5-hour billing window (5h / today / 7d / 30d / all)
agent-pulse -s agy -H orca                        # Filter by Agent × Host (native / orca)
agent-pulse live                                  # 2-second live terminal telemetry (tok/s, TTFT, TPM, RPM)
agent-pulse drilldown <session-id>                # Per-turn context & cache curve for one session
agent-pulse verify --agent codex -m gpt-6.3-astra # Run isolated local CLI model verification
agent-pulse export-csv report.csv                 # Export UTF-8 CSV report
agent-pulse open                                  # Launch AgentPulse.app
```

---

## Documentation & License

- [Changelog](./CHANGELOG.md) · [Development Log](./docs/DEVLOG.md) · [Roadmap](./docs/TODO.md)
- Released under the [MIT License](./LICENSE).
