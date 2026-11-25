# apps/rearscreen（小米 17 Pro 妙享背屏模块）

面向小米 17 Pro（`904 × 572`）与 17 Pro Max（`976 × 596`）的免 Root MAML + 本地 WebView 背屏前端包，同时提供浏览器 1:1 模拟器用于桌面开发调试。

## 核心职责与约束

- **纯黑 OLED 画布与安全区**：底色 `#000000`，避让左侧物理双摄禁区（`--cutout-width`：`282px` / `296px`），所有可点击热区不小于 `120 × 76 px`（逻辑像素）；
- **按需浮层与高危防误触**：常态大留白（宠物 + 大时钟 + 极简四维状态条），按需浮出单层毛玻璃照料栏、语音字幕条与轻决策卡片；高危审批采用**两段错位二次确认（4 秒自动复位）**以避开 HyperOS 长按切壁纸冲突，`critical` 极高危强制回主屏处理；
- **AOD 防烧屏**：息屏仅渲染极细单色线稿（亮像素 `< 8%`）并在每次进入 AOD 时随机 `±6px` 平移；
- **零外部中间件双向通信**：通过 `window.maml`（`mamlBridge.ts`）与主屏 App 自有 `ContentProvider` 读写快照与动作队列。

## 生产与模拟器双入口隔离

- `src/entry-prod.ts`（`vite build` 生产构建入口）：仅包含真机 `MamlBridge` 与舞台核心，打包为单文件离线产物 `dist/index.html`（通过 `pnpm sync:rearscreen-assets` 同步至 `apps/mobile/assets/rearscreen/`），彻底不包含桌面模拟器侧栏、WebSocket LiveBridge 客户端或调试 CSS；
- `src/entry-sim.ts`（`pnpm dev:rearscreen` 开发入口）：在桌面浏览器加载 1:1 调试模拟器（`src/simulator/panel.ts` + `simulator.css`），在真机 USB 热重载（`pnpm deploy:rearscreen:dev`）中仍自动检测 `window.maml` 切换为 `MamlBridge`。
