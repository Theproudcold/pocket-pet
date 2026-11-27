# 参与指南与协作规范（Contributing）

感谢你关注 **Pocket Pet**！

## 外部贡献与 PR 政策（请先阅读）

> **本仓库当前不开放外部 Pull Request（External PRs Closed），代码合入仅限项目协作组（Collaborators）成员。**

这是为了保障跨端（TypeScript / Dart / Kotlin / Swift / Xiaomi MAML / Vela）协议契约、离线状态机数值一致性与高危审批安全红线的整体质量与审阅节奏。未加入协作组的外部 PR 将由自动化工作流或维护者直接关闭，但非常欢迎以下参与方式：

1. **提交 Issue 反馈**：欢迎提交 Bug 报告、功能建议，以及小米 17 Pro 妙享背屏 / 小米手环 / Android / iOS / macOS 机型兼容性反馈（请使用仓库内置 Issue 模板）。
2. **自由 Fork 与二次开发**：你可以在遵守本仓库**双协议**的前提下自由 Fork、学习、修改与发布自己的衍生版本：
   - 源代码、脚本与文档遵循 [Apache License 2.0](./LICENSE)；
   - 原创角色「釉丸 / Youwan」及视觉/音效资产遵循 [CC BY-NC-SA 4.0](./ASSETS_LICENSE.md)（非商业使用；若用于商业产品须替换掉受保护资产）。
3. **申请加入协作组**：如果你对某端硬件适配（如 Xiaomi MAML / Vela、iOS WidgetKit、跨平台桌面端）有持续投入意愿，可先通过 Issue 讨论方向，经维护者确认后受邀加入协作组。

---

## 协作组成员开发流程

以下规范适用于已加入仓库协作组（Collaborators）的成员：

### 1. 环境基线
- **Node.js**：`>= 22.0.0`
- **pnpm**：`10.30.x`（推荐通过 `corepack enable` 或官方安装）
- **Flutter**：`>= 3.38.0`（Dart SDK `>= 3.10.7`）
- **Python 3**（可选）：仅在运行背屏部署、音频合成或素材处理脚本时需要

```bash
# 安装 TS/JS 侧依赖
pnpm install

# 安装 Flutter 依赖
cd apps/mobile && flutter pub get && cd ../..
```

### 2. 分支与提交规范
- 从最新 `main` 切出功能或修复分支，命名格式 `<type>/<short-name>`（如 `feat/ios-live-activity`、`fix/band-dedupe`）。
- 提交标题格式统一为 `<type>(<中文范围>): <中文说明>`，例如 `fix(状态机): 修正时钟回拨边界`。
- 语义类型限：`feat`、`fix`、`refactor`、`test`、`docs`、`chore`、`perf`、`build`、`ci`、`style`、`revert`。
- 禁止向受保护主分支执行 `git push --force`。

### 3. 架构红线与跨端一致性
改动前请先核对 [AGENTS.md](./AGENTS.md)、[LESSONS.md](./LESSONS.md) 与 `docs/` 规范文档：

1. **TS / Dart 双端状态机一致**：修改 [packages/protocol/types.ts](./packages/protocol/types.ts)、[packages/engine/src/stateMachine.ts](./packages/engine/src/stateMachine.ts) 或 [apps/mobile/lib/engine/pet_engine.dart](./apps/mobile/lib/engine/pet_engine.dart) 时，必须双端同步并在 [packages/protocol/golden-cases.json](./packages/protocol/golden-cases.json) / [packages/protocol/band-golden-cases.json](./packages/protocol/band-golden-cases.json) 补充跨语言 Golden Tests。
2. **离线时间戳结算**：禁止用前端常驻 `setInterval` / `Timer` 累减状态，必须以纯函数 `settleState(snapshot, nowMs)` 结算。
3. **高危审批防误触**：严禁绕过 `high` / `critical` 分级校验；背屏与手环严禁直接批准 `critical` 决策，语音意图路由严禁直接批准高危/极高危任务。
4. **验证范围诚实标注**：桌面浏览器 1:1 模拟器通过不等于小米 17 Pro / 小米手环真机实测通过，PR 说明中必须明确区分「桌面模拟器已验」与「真机实测情况」。
5. **严禁提交闭源二进制与私钥**：不得提交 `.env`、`*.pem`、`*.keystore`、`*.jks`、`*.rpk`、小米闭源 `xms-wearable-lib*.aar` 或未脱敏的真实 API Key / Token。

### 4. 提交前必跑自测门禁

```bash
# 完整双端门禁（TS 测试 + 类型检查 + 构建 + Flutter analyze + Flutter test）
pnpm verify

# 单端快速反馈
pnpm verify:ts
pnpm verify:mobile
```

PR 合并前须保证全部自动化检查（GitHub Actions CI）通过且包含必要的行为回归测试。

### 5. 贡献许可条款
协作组成员向本仓库提交的代码、脚本与文档贡献默认依据 [Apache License 2.0](./LICENSE) 第 5 条授权；若提交内容包含新的角色视觉或音频资产，须在 PR 中明示其适用 [CC BY-NC-SA 4.0](./ASSETS_LICENSE.md) 且确保不含未授权的第三方版权素材。
