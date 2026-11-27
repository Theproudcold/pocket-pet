> **提示**：本仓库不开放外部 Pull Request，仅限项目协作组（Collaborators）成员提交合入。外部反馈与建议请前往 Issues 提交，详见 [`CONTRIBUTING.md`](../CONTRIBUTING.md)。

## 变更说明
<!-- 简述本次改动的目的、范围与背景 -->

## 关联 Issue
<!-- 如 Closes #123 -->

## 验证范围（请如实勾选）
- [ ] 已在本地运行并全绿通过 `pnpm verify`（TS 测试 + 类型检查 + 构建 + Flutter analyze + Flutter test）
- [ ] 若改动 `packages/protocol` / `packages/engine` / `apps/mobile/lib/engine`，已同步双端并补齐跨语言 Golden Tests
- [ ] 若改动安全、鉴权或审批流程，已确认未绕过 `high` / `critical` 防误触与防重放红线
- [ ] 未包含任何 `.env`、真实 API Key / Token、签名私钥、`*.aar`、`*.rpk` 或非开源宣传大文件

## 模拟器与真机实测区分
- 桌面模拟器验证：<!-- 已验 / 不涉及 -->
- 真机实测（小米 17 Pro / iPhone / macOS / 小米手环）：<!-- 已实测机型与结果 / 待真机实测 / 不涉及 -->
