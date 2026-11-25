# 项目协作规则

开工改代码前先读 [LESSONS.md](LESSONS.md)：修完又返工、不该合入、验证不足的记录，以及标为 Done right 的做法。它只记事实；与本文件或 `docs/` 下正式规范不一致时，以本文件和 `docs/` 为准。

## 核心规范真相源

不在本文件重复抄写产品与设计全文，涉及具体规则时直接核对以下文档：

- 产品与功能边界：[docs/PRD.md](docs/PRD.md)
- 三层架构与通信协议：[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
- 全链路技术栈与工程基线：[docs/TECH_STACK.md](docs/TECH_STACK.md)
- 方向 A 视觉与背屏人机规范：[docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md)
- 釉丸角色与 Rive 资产规范：[design/pet-concepts/youwan-rive-spec.md](design/pet-concepts/youwan-rive-spec.md)
- 里程碑与当前进度：[docs/ROADMAP.md](docs/ROADMAP.md)
- 跨端共享数据契约：[packages/protocol/types.ts](packages/protocol/types.ts)

## Git 工作规范

### 分支模型
- `main`：主分支，任何时刻都应可构建并通过 `pnpm verify`。后续若启用 `dev` 集成分支、远端 PR 流程或分支保护，以仓库实际配置为准；未核实远端保护设置前，不要声称已禁止直接推送或绕过。
- 功能分支：从最新基线切出，命名为 `<type>/<short-name>`，`type` 与提交类型一致，说明用小写短横线连接的英文短语，例如 `feat/mac-bridge-ws`、`fix/offline-clock-skew`、`refactor/rearscreen-hud`。
- `hotfix/*`：紧急修复分支，修复验证后同步回主分支与活跃开发分支，避免修复丢失。
- 并行开发使用 `git worktree`（例如 `.worktrees/<分支名>`），不要在同一工作区反复切换分支。

### 开发流程
1. 同步基线并确认工作区干净；存在未提交改动时另开 worktree，不把未提交改动混入独立任务。
2. 新建 `<type>/<short-name>` 分支，小步提交，每个提交围绕一个可独立验证、可撤回的目的。
3. 自测门禁：在最终待合并内容上运行 `pnpm verify`（依次运行 TS 侧测试、类型检查、背屏单文件构建，以及 `apps/mobile` 的 `flutter analyze` 与 `flutter test`；当前基线 Node ≥ 22、pnpm 10.30.x、Flutter 3.38+）。仅改动单端时可先用 `pnpm verify:ts` 或 `pnpm verify:mobile` 快速反馈，最终提交前跑完整 `pnpm verify`。
4. 合并保留特性边界：通过 PR 或 `--no-ff` merge commit 合入，合并提交写作 `merge(<中文范围>): <中文说明>`；合并后清理无用分支。
5. 默认不主动执行 `git commit` / `git push`，仅在用户明确要求时提交，且提交前核对 `git diff` 并移除自动附带的 `Co-Authored-By` 签名。

## Git 提交信息
- 提交标题统一为 `<type>(<中文范围>): <中文说明>`，例如 `feat(背屏): 支持高危决策长按确认`、`fix(状态机): 修正时钟回拨边界`。
- 语义类型限：`feat`（新功能）、`fix`（修复）、`refactor`（重构）、`test`（测试）、`docs`（文档）、`chore`（维护）、`perf`（性能）、`build`（构建）、`ci`（持续集成）、`style`（格式/样式）、`revert`（回滚）；不要把非功能改动统称为 `feat`。合并提交使用 `merge(<中文范围>): <中文说明>`。
- 范围与说明使用简体中文；技术名词、产品名和代码标识符可保留原文。标题简洁明确，末尾不加标点。
- 改写历史前先确认提交尚未推送；禁止对共享主分支执行 `git push --force`。

## 防返工与验证契约

### 1. 工作区基线与 Bug 回归证明
- 改动前先核对真实工作树与基线状态，不把尚未落盘或另一 checkout 的代码当作当前实现。
- 修 Bug 先补能在旧实现上失败的行为用例，再做最小修复；提交说明或验证记录中写清 RED / GREEN。补历史回归用例时也要确认样本能触发旧错误，不能只看新代码跑绿。
- 重构只搬实现、不夹带行为修改；功能扩展、纠错、性能优化拆开边界。不得为提速或省事删减跨语言 Golden Tests 或真实契约断言。

### 2. 跨端共享契约与 TS/Dart 双端状态机一致
- 凡改动 [packages/protocol/types.ts](packages/protocol/types.ts) 中的字段、枚举、动作或预设（`PocketPetSnapshot`、`PetAction`、`PendingDecision`、`VoiceState`、`RearScreenCalibration`、`RIVE_MOOD_INDEX`、`RIVE_STAGE_INDEX`），开工前先列出全部生产者与消费者，并同步更新 Dart 侧 [apps/mobile/lib/protocol/models.dart](apps/mobile/lib/protocol/models.dart)（含 `wireValue` 与 JSON 编解码）。
- 离线养宠状态机（[packages/engine/src/stateMachine.ts](packages/engine/src/stateMachine.ts) 与 [apps/mobile/lib/engine/pet_engine.dart](apps/mobile/lib/engine/pet_engine.dart)）的任意数值规则、阈值或动作逻辑变更，必须同步更新两套实现，并在 [packages/protocol/golden-cases.json](packages/protocol/golden-cases.json) 补充跨语言 Golden Case，确保 `vitest` 与 `flutter test` 双端 100% 数值一致。
- 数值运算统一按整数钳位取整（`clampInt`），禁止在跨语言路径上残留未取整浮点累积。

### 3. 离线时间戳结算红线
- HyperOS 深度息屏会挂起背屏 JS/MAML 刷新，严禁使用前端 `setInterval` 或常驻 `Timer` 累减饱食/清洁/心情/健康值。
- 任何状态读数或用户动作执行前必须先调用纯函数 `settleState(snapshot, nowMs)`，并守住四项不变量：时钟回拨保护（`deltaMs <= 0` 不做负向衰减）、虚弱保护底线（`health >= 15`，不设永久死亡）、过期决策清理（`expiresAt <= nowMs`）、入参快照不可变。

### 4. 小米 17 Pro 背屏渲染与人机约束（`apps/rearscreen`）
- 背屏前端严禁引入 React / Vue 等重型框架；生产构建必须维持 `vite-plugin-singlefile` 单文件内联产物（`apps/rearscreen/dist/index.html`）且在 MAML `useNetwork="false"` 下可完全离线运行。
- 桌面浏览器 1:1 模拟器（`SimulatorBridge`）通过，不代表小米 17 Pro 真机 MAML WebView（`MamlBridge`、`window.maml.doAction`、`__POCKET_PET_PUSH_SNAPSHOT__`、WASM 性能与内存）通过；报告验证结论时必须明确区分「桌面模拟器已验」与「待真机实测」。
- 守住背屏人机与防烧屏红线：底色纯黑 `#000000`；左侧双摄禁区（`mi17pro` `x: 0~282`、`mi17promax` `x: 0~296`）禁止放置文字或按钮；可点击触控热区不小于 `120 × 76 px`（逻辑像素）；AOD 模式仅渲染极细单色线稿，总亮像素 `< 8%` 且支持亮灭屏 `±6 px` 随机平移。

### 5. 零外部中间件与零引擎唤醒边界
- Android 背屏直读与回写必须经由自有 `ContentProvider`（`content://com.pocketpet.provider/state` 与 `/action`）读写 SQLite 预序列化快照表与动作队列，禁止引入第三方 `UriRoute`，禁止常态背屏刷新冷启 Flutter Engine。
- 免 Root 背屏部署必须同时保留默认兜底通道（导出至 `Download/PocketPet/rearscreen/` + 引导）与可选 Shizuku 一键覆写通道，不可强依赖 Root。

### 6. 方向 A 视觉与 Rive 状态机契约
- 严格遵循 [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md) Tokens：主屏瓷白 `#F7F6F2`、背屏纯黑 `#000000`、全局唯一暖琥珀强调色 `#D97736`、仅高危审批使用的克制朱红 `#D64545`；常态大留白、数值与操作按需浮现，不堆砌多色块或装饰元素。
- 宠物渲染与 `.riv` 资产严格遵守 `PetStage` / `PetStateMachine` Inputs 契约（`mood 0~8`、`stage 0~3`、`isDarkCanvas`、`isAod`、`tapTrigger`、`feedTrigger`、`lookX/lookY`），改动外观或光影时须在纯白主屏与纯黑背屏两种底色下分别确认轮廓清晰度。

### 7. 安全、高危防误触与语音边界
- 高危分级不可绕过：`riskLevel === "high"` 严禁单击批准；主屏采用长按 `1000ms` 蓄力确认，背屏因与小米 HyperOS 原生长按切壁纸冲突，统一采用「两段错位二次确认（4s 自动复位）」或引导回主屏审阅 Diff（背屏严禁使用原地长按手势）；`riskLevel === "critical"` 禁止背屏直接批准，仅提醒并跳转主屏或电脑端处理。
- `apps/mac-bridge` 默认仅监听局域网或 Tailscale 私网接口，强制校验动态配对的 `Bearer Token`；严禁在代码、测试 fixture 或日志中硬编码真实 Token、密钥或 LLM/STT API Key。
- 决策回执必须以唯一 `decisionId` 与 `expiresAt` 保证幂等和防重放；消费一次即失效。
- 双路语音默认遵守「办公静音仅字幕」；背屏 WebView 不直接调用浏览器麦克风采集音频。

## CodeGraph（代码知识图谱）

- 当前仓库尚未建立 `.codegraph/` 索引，按常规文件检索与读取工具定位代码即可。
- 若后续根目录生成 `.codegraph/` 索引，改动前优先使用 `codegraph_explore`（或命令行 `codegraph explore "<问题或符号名>"`）查询符号定义与调用影响面；索引属于其他 worktree 或提示未同步时，以当前工作区源码文件为准。
