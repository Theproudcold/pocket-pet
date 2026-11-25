# apps/mac-bridge（Mac 协同桥接守护进程）

运行于电脑端的轻量 Node.js 22 / TypeScript 守护服务（可选组件，未连接时手机端独立离线养宠），基于 Fastify + `ws` 实现，直接复用 `@pocket-pet/protocol` 跨端共享契约。

## 核心能力

- **安全私网配对**：仅允许局域网（RFC1918）、回环与 Tailscale（`100.64.0.0/10`）私网访问；首次启动自动生成高强度随机 `Bearer Token` 并落盘至 `~/.pocket-pet/bridge-config.json`（权限 `0600`），终端输出二维码与 `pocketpet://pair?...` 配对链接。
- **三合一 Agent 接入**：
  1. **通用 HTTP Webhook**：`POST /v1/decisions`（支持 `?wait=true` 长轮询与 `callbackUrl`）、`POST /v1/decisions/resolve`（兼容主屏与 Android `PocketPetContentProvider` 息屏直回）、`POST /v1/agent-status`、`GET /v1/state`。
  2. **Claude Code Hooks 适配器**：`POST /v1/hooks/claude-code` 与独立脚本 [`bin/claude-code-hook.mjs`](./bin/claude-code-hook.mjs)，支持 `PreToolUse` 风险分级拦截、`Notification` 与 `Stop` 伴工结算。
  3. **内置轻量 MCP Server**：[`bin/mcp-server.mjs`](./bin/mcp-server.mjs)（JSON-RPC 2.0 over stdio），暴露 `report_agent_status`、`request_human_decision`、`list_pending_decisions`，直接兼容 T3 Code、Codex 与 Claude Code。
- **高危分级与防重放红线**：每条决策绑定唯一 `decisionId` 与 `expiresAt`，消费一次即失效（重放返回 `409`）；`riskLevel === "critical"` 严禁来自背屏的 `approved` 回执（服务端直接返回 `403`）；语音口述同样不绕过 `high` / `critical` 确认。
- **双路语音与 OpenAI 兼容意图分流**：
  - 默认遵守「办公静音仅字幕」（`silentSubtitleOnly = true`）；
  - 可插拔 STT：默认云端 OpenAI 兼容 Whisper API，可在手机设置页一键切换为 Mac 本地 `mlx-whisper`；
  - OpenAI 兼容 LLM Structured Outputs 意图分流（无 API Key 或离线时自动落回确定性中文规则分流器）。

## 快速启动

```bash
# 开发模式启动（终端自动打印配对二维码与 pocketpet://pair 链接）
pnpm dev:bridge

# 生产构建并启动
pnpm start:bridge
```

## 常用环境变量（按需配置，严禁提交密钥）

| 环境变量 | 说明 | 默认值 |
| :--- | :--- | :--- |
| `POCKET_PET_BRIDGE_PORT` | 监听端口 | `18765` |
| `POCKET_PET_LLM_BASE_URL` | OpenAI 兼容 LLM 接口地址 | `https://api.openai.com/v1` |
| `POCKET_PET_LLM_API_KEY` | LLM API Key（缺省走离线规则分流） | 未设置 |
| `POCKET_PET_LLM_MODEL` | 意图分流模型名 | `gpt-4o-mini` |
| `POCKET_PET_STT_PROVIDER` | 默认 STT 引擎（`cloud` / `mlx_whisper`） | `cloud` |
| `POCKET_PET_STT_API_KEY` | 云端 Whisper API Key | 复用 LLM/OPENAI Key |
| `POCKET_PET_MLX_WHISPER_CMD` | Mac 本地 `mlx_whisper` 命令路径 | `mlx_whisper` |

## Claude Code Hooks 配置示例

在 `~/.claude/settings.json` 中挂载（将路径替换为仓库绝对路径）：

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash|Write|Edit",
        "hooks": [
          {
            "type": "command",
            "command": "node /ABS/PATH/TO/pocket-pet/apps/mac-bridge/bin/claude-code-hook.mjs"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "node /ABS/PATH/TO/pocket-pet/apps/mac-bridge/bin/claude-code-hook.mjs"
          }
        ]
      }
    ]
  }
}
```

## MCP Server 挂载示例（T3 Code / Codex / Claude Code）

先执行 `pnpm --filter @pocket-pet/mac-bridge build`，再配置 stdio MCP Server：

```json
{
  "mcpServers": {
    "pocket-pet": {
      "command": "node",
      "args": ["/ABS/PATH/TO/pocket-pet/apps/mac-bridge/bin/mcp-server.mjs"]
    }
  }
}
```
