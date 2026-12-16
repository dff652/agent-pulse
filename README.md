# AGY Pulse

轻量级原生 macOS 菜单栏 + 桌面大盘与 CLI 工具，用于**实时只读监控本机全渠道 AI Coding Agent 吞吐、缓存效率、上下文水位与等效 API 成本**。

## 支持的数据源（纯本地只读，零侵入、不改写任何数据库）

- **Antigravity App**：`~/.gemini/antigravity/brain`
- **Antigravity in Orca（隔离会话）**：`~/Library/Application Support/orca/agy-sessions/*/brain`
- **Antigravity CLI / IDE**：`~/.gemini/antigravity-cli/brain`、`~/.gemini/antigravity-ide/brain`
- **Claude Code**：`~/.claude/projects/**/*.jsonl`（按 `message.id` 去重多内容块记录并合并工具调用）
- **Codex**：`~/.codex/sessions/**/*.jsonl`（精确扣除 `cached_input_tokens` 并按 `total_token_usage` 去重）

## 核心特性

1. **实时吞吐与菜单栏常驻**：基于 macOS `FSEvents` + 文件字节偏移增量尾追，1–2 秒实时刷新近 1 分钟 / 5 分钟吞吐速率与活跃会话，关闭主窗口后自动常驻菜单栏。
2. **上下文水位 & 缓存掉崖预警**：自动捕捉高上下文会话（`≥150K` 预警、`≥250K` 高危建议 `/compact`）与 Prompt Cache 命中率断崖下跌。
3. **会话逐轮下钻曲线**：点击任意会话或预警，展开逐轮上下文增长曲线与缓存命中率曲线（标出断崖轮次）及完整明细。
4. **等效 API 费用估算与导出**：支持自定义单价配置 `~/.config/agy-pulse/pricing.json`，一键原生导出 UTF-8 CSV / JSON。

## 构建与安装（macOS 13+, Swift 5.10+）

```bash
# 运行单元测试
swift run agy-pulse-tests

# 构建并安装到 /Applications/AGY Pulse.app 和 ~/.local/bin/agy-pulse
bash scripts/install.sh
```

## CLI 常用命令

```bash
agy-pulse                          # 今日全渠道汇总
agy-pulse -r 7d                    # 近 7 天汇总（支持 today / 7d / 30d / all）
agy-pulse -s orca                  # 按渠道筛选（all / agy / orca / app / claude / codex）
agy-pulse live                     # 终端 2 秒实时速率监控
agy-pulse drilldown <session-id>   # 查看单个会话逐轮上下文与缓存命中曲线
agy-pulse export-csv report.csv    # 导出 UTF-8 CSV
agy-pulse open                     # 打开 AGY Pulse.app 桌面端
```

> 说明：本地日志仅含秒级时间戳（不含流式首包/尾包耗时），因此实时速率以滑动窗口吞吐（`tok/m`、`tok/s`）精确统计，不虚构毫秒级 TTFT。
