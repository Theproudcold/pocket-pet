# apps/mac-bridge（Mac 协同桥接守护进程）

运行于电脑端的轻量 Node/TypeScript 守护服务（可选组件，未连接时手机端独立离线养宠），负责：
- 统一采集本地 AI 工具运行态与待决策事件（通用 Webhook + T3 Code / Codex / Claude Code 适配器）；
- 私网 WebSocket / HTTP 通信（强制 Bearer Token 鉴权与一次性 `decisionId` 防重放）；
- 桌边优先语音采集（Mac 麦克风 STT）与本地 TTS 播报。
