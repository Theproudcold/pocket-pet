import '../protocol/models.dart';

/// 构造主屏首次开箱演示待拍板与实验室测试任务（与核心状态机纯函数引擎隔离）
PendingDecision createDemoDecision(String kind, int nowMs) {
  if (kind == 'choice') {
    return PendingDecision(
      decisionId: 'dec-choice-$nowMs',
      source: 'T3 Code',
      kind: DecisionKind.choice,
      riskLevel: DecisionRiskLevel.medium,
      title: '选择背屏状态刷新策略',
      summary: '亮屏瞬间拉取快照，请确认一种节能策略：',
      options: const [
        DecisionOption(
          id: 'opt-resume',
          label: '仅亮屏触发刷新',
          detail: '零后台轮询，息屏功耗最低',
          recommended: true,
        ),
        DecisionOption(
          id: 'opt-push',
          label: '决策到达时唤醒',
          detail: '有待办立刻推送，略有额外唤醒',
        ),
        DecisionOption(
          id: 'opt-manual',
          label: '仅手动轻触刷新',
          detail: '最保守策略，需点击背屏同步',
        ),
      ],
      createdAt: nowMs,
      expiresAt: nowMs + 3600000,
    );
  }

  if (kind == 'critical') {
    return PendingDecision(
      decisionId: 'dec-critical-$nowMs',
      source: 'Claude Code',
      kind: DecisionKind.approval,
      riskLevel: DecisionRiskLevel.critical,
      title: '重置生产数据库迁移锁？',
      summary: '不可逆极高危操作：背屏与小米手环禁止直接批准，须在主屏审阅 Diff 后确认。',
      commandPreview: 'prisma migrate resolve --rolled-back 20261125_prod_init',
      diffPreview:
          '@@ migrations/20261125_prod_init.sql @@\n'
          '- LOCK TABLE _prisma_migrations IN EXCLUSIVE MODE;\n'
          '+ DROP TABLE IF EXISTS _migration_guard;',
      createdAt: nowMs,
      expiresAt: nowMs + 3600000,
    );
  }

  return PendingDecision(
    decisionId: 'dec-diff-$nowMs',
    source: 'Codex',
    kind: DecisionKind.approval,
    riskLevel: DecisionRiskLevel.high,
    title: '推送 main 分支并触发构建？',
    summary: '包含 3 个已通过测试的提交，将同步发布背屏单文件包。',
    commandPreview:
        'git push origin main && pnpm --filter @pocket-pet/rearscreen build',
    diffPreview:
        '@@ apps/rearscreen/maml/manifest.template.xml @@\n'
        '- <Lockscreen frameRate="60">\n'
        '+ <Lockscreen frameRate="30">\n'
        '+   <ContentProviderBinder uri="content://com.pocketpet.provider/state" />',
    createdAt: nowMs,
    expiresAt: nowMs + 3600000,
  );
}
