# apps/mac-bridge（跨平台桌面连接器 & 内置 Web 控制中心）

运行于电脑端（支持 **macOS / Windows / Linux**）的轻量 Node.js 22 / TypeScript 桌面连接器（可选组件，未连接时手机与桌面版均可独立离线养宠），基于 Fastify + `ws` 实现，直接复用 `@pocket-pet/protocol` 跨端共享契约。

## 核心能力与通信拓扑

- **内置方向 A Web 控制中心（`GET /` 或 `GET /console`）**：零外部前端框架与 CDN 依赖，静态 HTML 严禁内联密钥；本机回环（`127.0.0.1` / `::1`）支持受 `LOOPBACK_ONLY` 守卫的一键解锁，局域网设备输入配对码解锁。提供高清 SVG 扫码二维码、待拍板中心（高危 1s 长按蓄力 / 极高危二次解锁 / 忽略撤单）、7 大 AI 工具一键接入、跨平台开机常驻开关、釉丸实时快照镜像与脱敏运行日志流。
- **跨端宠物快照双向同步**：支持 `GET/PUT /v1/pet/snapshot` 与 WS `pet.sync_snapshot` / `pet.snapshot` 实时广播，内置时间戳单调防倒灌保护并落盘 `~/.pocket-pet/pet-snapshot.json`（`0600`），手机主屏与桌面版连线即双向同步进度。
- **安全私网配对与凭据轮换**：仅允许局域网（RFC1918）、回环与 Tailscale（`100.64.0.0/10`）私网访问；首次启动生成随机 `Bearer Token` 落盘 `~/.pocket-pet/bridge-config.json`（`0600`），终端与 Web 控制台均输出二维码与 `pocketpet://pair?...`。支持 `POST /v1/pairing/rotate` 或 `rotate-token` CLI 轮换 Token 并断开旧 WS。
- **多生态 AI 工具一键接入**：
  1. **通用 HTTP Webhook**：`POST /v1/decisions`（支持 `?wait=true` 长轮询）、`POST /v1/decisions/resolve`、`DELETE /v1/decisions/:id`、`POST /v1/agent-status`、`GET /v1/agents`、`GET /v1/state`、`GET /v1/decisions/history`。
  2. **Claude Code Hooks + MCP**：`POST /v1/hooks/claude-code` 与 [`bin/claude-code-hook.mjs`](./bin/claude-code-hook.mjs)，支持 `PreToolUse`、`Notification`、`Stop`。
  3. **内置轻量 MCP Server**：[`bin/mcp-server.mjs`](./bin/mcp-server.mjs)（JSON-RPC 2.0 over stdio），暴露 `report_agent_status`、`request_human_decision`、`list_pending_decisions`、`get_decision_status`、`dismiss_decision`，支持 **Claude Code / Codex CLI / Cursor / Windsurf / OpenCode / Antigravity / DeepSeek Harness (`dsh`)** 一键安全合并（自动生成 `.bak` 备份，零明文 Token）。
  4. **T3 Code 双向实时同步适配器（`T3CodeBridgeAdapter`）**：在 T3 Code 环境下检测到 `T3_ACP_MCP_NODE` 自动启用。
- **跨平台开机常驻守护与语音**：自动适配 macOS（`launchd` + `sox`/`ffmpeg avfoundation` + `say`）、Linux（`systemd --user` + `sox`/`ffmpeg pulse` + `spd-say`）与 Windows（Startup `.vbs` + `where`/`ffmpeg dshow` + PowerShell Speech）。
- **高危分级与防重放红线**：每条决策绑定唯一 `decisionId` 与 `expiresAt`，消费一次即失效（重放返回 `409`，超时返回 `410`）；`riskLevel === "critical"` 严禁来自背屏或手环（`rearscreen` / `band`）的 `approved` 回执（服务端返回 `403`）；语音口述同时拦截 `high` / `critical` 的 `approve` 与 `select`。

## 常用 CLI 命令

```bash
# 一键开箱（推荐）：自动初始化 0600 配置、仅接入本机已装 AI 工具、探测免 Key 本地模型并启动控制中心
pnpm quickstart

# 开发模式启动桌面连接器（自动打印控制中心 URL、二维码与配对链接）
pnpm dev:bridge

# 生产构建并启动（可追加 -- --open 自动打开浏览器 Web 控制中心）
pnpm start:bridge
pnpm console:bridge

# 智能仅接入本机已安装的 AI 工具（不污染未装目录）；或按需指定 --write-claude/codex/cursor/windsurf/opencode/antigravity/deepseek-harness/all
pnpm --filter @pocket-pet/mac-bridge start -- setup --write-detected
pnpm --filter @pocket-pet/mac-bridge start -- setup --write-all

# 本机跨平台环境体检（平台/网卡/Tailscale/采音工具/STT/LLM/开机守护/AI 工具接入）
pnpm --filter @pocket-pet/mac-bridge start -- setup --doctor

# 跨平台开机常驻守护管理（macOS launchd / Linux systemd / Windows Startup）
pnpm --filter @pocket-pet/mac-bridge start -- service status
pnpm --filter @pocket-pet/mac-bridge start -- service install
pnpm --filter @pocket-pet/mac-bridge start -- service uninstall

# 轮换 Bearer Token / 端到端安全冒烟自检
pnpm --filter @pocket-pet/mac-bridge start -- rotate-token
pnpm --filter @pocket-pet/mac-bridge start -- smoke
```

## 常用环境变量（按需配置，严禁提交密钥）

| 环境变量 | 说明 | 默认值 |
| :--- | :--- | :--- |
| `POCKET_PET_BRIDGE_HOST` / `PORT` | 监听主机与端口 | `0.0.0.0` / `18765` |
| `POCKET_PET_BRIDGE_CONFIG` | 本地配置文件路径 | `~/.pocket-pet/bridge-config.json` |
| `POCKET_PET_BRIDGE_TOKEN` | 覆盖本地随机 Bearer Token | 自动生成并落盘 |
| `POCKET_PET_ALLOW_PUBLIC` | 是否放行非私网 IP（`true`/`false`） | `false` |
| `POCKET_PET_LLM_BASE_URL` / `API_KEY` / `MODEL` | OpenAI 兼容 LLM 意图路由配置（缺省走离线规则） | `https://api.openai.com/v1` / 未设 / `gpt-4o-mini` |
| `POCKET_PET_STT_PROVIDER` | 默认 STT 引擎（`cloud` / `mlx_whisper`，可覆盖磁盘值） | `cloud` |
| `POCKET_PET_STT_BASE_URL` / `API_KEY` / `MODEL` | 云端 Whisper STT 配置 | 复用 LLM/OPENAI Key / `whisper-1` |
| `POCKET_PET_MLX_WHISPER_CMD` / `MODEL` | 本地 `mlx_whisper` 命令与模型 | `mlx_whisper` / `mlx-community/whisper-small-mlx` |
| `POCKET_PET_SILENT_SUBTITLE` / `TTS_ENABLED` / `TTS_VOICE` | 静音仅字幕与 macOS `say` 播报配置 | `true` / `false` / `Ting-Ting` |
| `POCKET_PET_DISABLE_T3_SYNC` | 设为 `true` 关闭 T3 Code 自动同步 | 未设置 |
| `POCKET_PET_BRIDGE_URL` / `HOOK_TIMEOUT_MS` | Hook 与 MCP 客户端连接地址与等待超时 | `http://127.0.0.1:18765` / `120000` |

## Claude Code Hooks 与 MCP Server 配置

推荐使用 `pnpm --filter @pocket-pet/mac-bridge start -- setup --write-claude` 自动安全合并（会自动备份原文件为 `.bak`），或手动将以下片段合并到 `~/.claude/settings.json`（先执行 `pnpm --filter @pocket-pet/mac-bridge build`）：

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash|Write|Edit",
        "hooks": [
          {
            "type": "command",
            "command": "node \"/ABS/PATH/TO/pocket-pet/apps/mac-bridge/bin/claude-code-hook.mjs\""
          }
        ]
      }
    ],
    "Notification": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "node \"/ABS/PATH/TO/pocket-pet/apps/mac-bridge/bin/claude-code-hook.mjs\""
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "node \"/ABS/PATH/TO/pocket-pet/apps/mac-bridge/bin/claude-code-hook.mjs\""
          }
        ]
      }
    ]
  },
  "mcpServers": {
    "pocket-pet-bridge": {
      "command": "node",
      "args": ["/ABS/PATH/TO/pocket-pet/apps/mac-bridge/bin/mcp-server.mjs"],
      "env": {
        "POCKET_PET_BRIDGE_URL": "http://127.0.0.1:18765",
        "POCKET_PET_BRIDGE_CONFIG": "~/.pocket-pet/bridge-config.json"
      }
    }
  }
}
```
