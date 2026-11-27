# 安全策略（Security Policy）

Pocket Pet 涉及桌面端 AI Agent 审批回调、本地语音转写、局域网/Tailscale 通信及移动端原生硬件桥接，安全与防误触是本项目的核心设计红线。

---

## 一、安全架构与已知设计边界

在评估或上报问题前，请先了解以下**有意设计（By Design）的架构边界**：

1. **私网隔离与动态凭据（`apps/mac-bridge`）**
   - 桌面连接器默认仅放行回环地址（`127.0.0.1` / `::1`）、RFC1918 局域网与 Tailscale CGNAT（`100.64.0.0/10`）来源；除非用户显式设置 `POCKET_PET_ALLOW_PUBLIC=true`，否则拒绝公网来源请求。
   - 首次启动随机生成高强度 `Bearer Token` 并以 `0600` 权限落盘于 `~/.pocket-pet/bridge-config.json`；移动端保存在 Android 安全存储 / iOS & macOS Keychain，且支持在线轮换（`POST /v1/pairing/rotate` / `rotate-token` CLI）并立即踢出旧 WebSocket 会话。
   - Web 控制中心静态 HTML 严禁内联密钥；本机一键解锁端点（`/v1/local-session`）受 `LOOPBACK_ONLY` 守卫限制，仅响应严格本机回环请求。
2. **高危决策防误触与防重放**
   - 每条待决任务绑定唯一 `decisionId` 与 `expiresAt`，消费一次即失效（重放返回 `409`，超时返回 `410`）。
   - `riskLevel === "high"` 禁止单击批准（主屏与桌面控制中心须长按 1s 蓄力，背屏与手环须两段错位 4s 自动复位二次确认）。
   - `riskLevel === "critical"` 服务端硬性拦截来自背屏（`rearscreen`）与手环（`band`）的批准回执（返回 `403`），强制回主屏或桌面端审阅完整 Diff 后手动确认；语音与 LLM 意图分流同样无法直接批准 `high` / `critical` 任务。
3. **已知平台权衡（请知悉，非默认漏配）**
   - **Android `PocketPetContentProvider`（`android:exported="true"`）**：为使小米 17 Pro 妙享背屏系统级 MAML WebView 能在零第三方中间件、零冷启 Flutter Engine 下直读快照，该 `ContentProvider` 必须对系统进程导出。快照数据**严禁包含 Bearer Token、API Key 或敏感凭据**，且极高危决策在 `mac-bridge` 服务端仍受 `403` 硬拦截。
   - **Android 明文私网通信（`cleartextTrafficPermitted="true"`）与 macOS `NSAllowsLocalNetworking`**：用于局域网及 Tailscale 私网内连接本机 `mac-bridge`（`http://` / `ws://`）。**强烈不建议**将 `mac-bridge` 直接暴露至公网；跨外网使用请务必通过 Tailscale / WireGuard 等端到端加密私网隧道。
   - **macOS 桌面端非沙盒模式（`com.apple.security.app-sandbox = false`）**：用于读取本机 `~/.pocket-pet/bridge-config.json` 与桌面连接器本地联动；不面向 Mac App Store 沙盒分发。
4. **存档备份与日志脱敏**
   - 主屏 JSON 备份导出（`PetBackupCodec`）自动剥离所有 Token 与 AI API Key；诊断接口（`GET /v1/diagnostics`）与日志流均对密钥做掩码脱敏。

---

## 二、安全使用建议

- 请勿将 `POCKET_PET_ALLOW_PUBLIC=true` 用于无反向代理 TLS 保护的公网主机。
- 请勿将 `~/.pocket-pet/bridge-config.json`、`.env`、手环签名私钥（`apps/band/sign/`、`*.pem`）或个人 API Key 提交到任何代码仓库或公开截图。
- 如怀疑配对二维码或 Token 已泄露，请立即执行 `pnpm --filter @pocket-pet/mac-bridge start -- rotate-token` 或在主屏 App「连接管理」中触发一键密钥轮换。

---

## 三、报告安全漏洞

如果你发现了真实的安全漏洞（例如：鉴权绕过、高危/极高危决策拦截绕过、本机回环守卫绕过、凭据泄露、命令注入或路径遍历等），**请勿在公开 Issue 中直接披露利用细节**。

请通过以下方式私密上报：

1. **优先方式**：使用 GitHub 仓库的 **Security → Advisories → Report a vulnerability**（Private Vulnerability Reporting）提交私密报告。
2. **报告建议包含**：
   - 受影响的模块与版本号 / Commit SHA；
   - 漏洞类型、触发前提与最小复现步骤；
   - 潜在安全影响评估与（如有）修复建议。

维护团队将在收到报告后的 **7 个工作日内** 确认并跟进评估与修复，修复发布前请协助保持保密。
