# apps/mac-bridge（Mac 协同桥接守护进程）

运行于电脑端的轻量 Node.js 22 / TypeScript 守护服务（可选组件，未连接时手机端独立离线养宠），基于 Fastify + `ws` 实现，直接复用 `@pocket-pet/protocol` 跨端共享契约。

## 核心能力与通信拓扑

- **安全私网配对与凭据轮换**：仅允许局域网（RFC1918）、回环与 Tailscale（`100.64.0.0/10`）私网访问；首次启动生成随机 `Bearer Token` 落盘 `~/.pocket-pet/bridge-config.json`（`0600`），终端输出二维码与 `pocketpet://pair?...`。支持 `POST /v1/pairing/rotate` 或 `rotate-token` CLI 轮换 Token 并断开旧 WS。
- **四种 Agent 接入形态**：
  1. **通用 HTTP Webhook**：`POST /v1/decisions`（支持 `?wait=true` 长轮询）、`POST /v1/decisions/resolve`（兼容主屏 App 与 Android `HardwareActionDispatcher` 息屏直回）、`POST /v1/agent-status`、`GET /v1/agents`、`GET /v1/state`、`GET /v1/decisions/history`。
  2. **Claude Code Hooks 适配器**：`POST /v1/hooks/claude-code` 与独立脚本 [`bin/claude-code-hook.mjs`](./bin/claude-code-hook.mjs)，支持 `PreToolUse`（`Bash|Write|Edit` 风险分级）、`Notification` 与 `Stop`。
  3. **内置轻量 MCP Server**：[`bin/mcp-server.mjs`](./bin/mcp-server.mjs)（JSON-RPC 2.0 over stdio），暴露 `report_agent_status`、`request_human_decision`、`list_pending_decisions`，请求前动态读取配置文件中的最新 Token（兼容运行期 Token 轮换）。
  4. **T3 Code 双向实时同步适配器（`T3CodeBridgeAdapter`）**：当守护进程运行于 T3 Code 环境且存在 `T3_ACP_MCP_NODE` 环境变量（且未设 `POCKET_PET_DISABLE_T3_SYNC=true`）时自动启用，同步运行中线程伴工态与 `t3_pending_request` 待决问题并在手机/背屏拍板后反向 `respond`；普通终端手动启动时自动休眠。
- **WebSocket 双向协议（`/ws`）**：原生客户端可通过 `Authorization: Bearer <token>` 预鉴权；浏览器客户端（如桌面背屏模拟器）可在建连后 5 秒内发送首帧 `{ "type": "auth", "token": "..." }` 完成鉴权。
- **高危分级与防重放红线**：每条决策绑定唯一 `decisionId` 与 `expiresAt`，消费一次即失效（重放返回 `409`，超时返回 `410`）；`riskLevel === "critical"` 严禁来自背屏或手环（`rearscreen` / `band`）的 `approved` 回执（服务端返回 `403`）；语音口述同时拦截 `high` / `critical` 的 `approve` 与 `select`。
- **双路语音管线（`src/voice/pipeline.ts`）**：支持 `POST /v1/voice/utterance`、`POST /v1/voice/capture-mac`（自动探测 `sox` `rec` 或 `ffmpeg`）、`GET/PATCH /v1/voice/config`、`GET /v1/diagnostics`，默认「办公静音仅字幕」。

## 常用 CLI 命令

```bash
# 开发模式启动守护进程（打印二维码与配对链接）
pnpm dev:bridge

# 生产构建并启动
pnpm start:bridge

# 打印 Claude Code Hooks & MCP 配置片段 / 自动安全合并到 ~/.claude/settings.json
pnpm --filter @pocket-pet/mac-bridge start -- setup
pnpm --filter @pocket-pet/mac-bridge start -- setup --write-claude

# 本机环境体检（网卡/Tailscale/采音工具/STT/LLM/T3 ACP）
pnpm --filter @pocket-pet/mac-bridge start -- setup --doctor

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
