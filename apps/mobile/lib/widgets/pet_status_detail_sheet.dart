import 'package:flutter/material.dart';

import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'pet_3d_body_layer.dart';

/// 客厅按需展开的「状态与成长倾向」微抽屉（守住方向 A 常态大留白，轻触状态轻语呼出）
class PetStatusDetailSheet extends StatelessWidget {
  const PetStatusDetailSheet({
    super.key,
    required this.snapshot,
    required this.onRecallActivity,
    required this.onOpenShop,
    required this.onOpenGrowthArchive,
  });

  final PocketPetSnapshot snapshot;
  final VoidCallback onRecallActivity;
  final VoidCallback onOpenShop;
  final VoidCallback onOpenGrowthArchive;

  /// 根据当前行为倾向预估成年（LV.10）窑变分支（与状态机阈值同源）
  static ({int path, String reason}) predictTendency(PetProfile pet) {
    final t = pet.growthTraits;
    if (pet.stage == PetStage.adult) {
      return (
        path: pet.evolutionPath,
        reason: '当前已成年定型，LV.20 器灵后可在成长档案自由窑变重塑',
      );
    }
    if (t.workCount >= 6 && t.workCount >= t.careCount) {
      return (
        path: 1,
        reason: '伴工权重领先（${t.workCount} 次），成年倾向窑变为墨窑守夜枭雀',
      );
    }
    if (t.careCount >= 8 && t.careCount > t.workCount) {
      return (
        path: 2,
        reason: '照料权重领先（${t.careCount} 次），成年倾向窑变为金缮晴冠雀',
      );
    }
    if (t.idleHours >= 24) {
      return (
        path: 3,
        reason: '挂机静养达 ${t.idleHours} 小时，成年倾向窑变为云团静眠雀',
      );
    }
    return (
      path: 0,
      reason: '均衡成长中（照料 ${t.careCount} / 伴工 ${t.workCount} / 静养 ${t.idleHours}h），默认朝素釉晨雀发育',
    );
  }

  @override
  Widget build(BuildContext context) {
    final pet = snapshot.pet;
    final stats = snapshot.stats;
    final activity = snapshot.activity;
    final tendency = predictTendency(pet);
    final bodySpec = Pet3dBodySpec.of(
      stage: pet.stage,
      evolutionPath: pet.evolutionPath,
    );

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final hasActivity = activity.type != PetActivityType.idle;
    final totalMs = hasActivity ? (activity.endsAt - activity.startedAt).clamp(1, 1 << 31) : 1;
    final remainingMs = hasActivity ? (activity.endsAt - nowMs).clamp(0, totalMs) : 0;
    final progress = hasActivity ? (1.0 - remainingMs / totalMs).clamp(0.0, 1.0) : 0.0;
    final remMin = (remainingMs / 60000).ceil();
    final remText = remainingMs <= 0
        ? '即将结算'
        : remMin >= 60
            ? '剩余 ${remMin ~/ 60}h ${remMin % 60}m'
            : '剩余 $remMin 分钟';

    return ClipRRect(
      key: const ValueKey('pet_status_detail_sheet'),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: ColoredBox(
        color: DirectionATokens.canvasPorcelain,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: DirectionATokens.subtleLine,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(color: DirectionATokens.subtleLine),
                      ),
                      child: Image.asset(
                        bodySpec.asset,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${pet.name} · 状态与成长倾向',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'LV.${pet.level.toString().padLeft(2, '0')} · ${GrowthCatalog.evolutionPathLabel(pet.stage, pet.evolutionPath)} · ${pet.coins} 金币',
                            style: const TextStyle(
                              fontSize: 12,
                              color: DirectionATokens.mutedStone,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // 四维瓷釉进度条
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: DirectionATokens.subtleLine),
                  ),
                  child: Column(
                    children: [
                      _StatBarRow(label: '饱食', value: stats.hunger, warnBelow: 35),
                      const SizedBox(height: 8),
                      _StatBarRow(label: '清洁', value: stats.hygiene, warnBelow: 40),
                      const SizedBox(height: 8),
                      _StatBarRow(label: '心情', value: stats.mood, warnBelow: 35),
                      const SizedBox(height: 8),
                      _StatBarRow(
                        label: stats.isSick ? '健康 · 虚弱' : '健康',
                        value: stats.health,
                        warnBelow: 50,
                        forceDanger: stats.isSick,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // 窑变成长倾向卡
                Container(
                  key: const ValueKey('status_sheet_tendency_card'),
                  padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: DirectionATokens.subtleLine),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '窑变倾向 · ${GrowthCatalog.pathName(tendency.path)}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.graphiteInk,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              tendency.reason,
                              style: const TextStyle(
                                fontSize: 11,
                                height: 1.4,
                                color: DirectionATokens.mutedStone,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          onOpenGrowthArchive();
                        },
                        child: const Text('档案'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // 当前外出日程卡（有日程展示倒计时+召回，空闲则一键跳商场安排）
                Container(
                  key: const ValueKey('status_sheet_activity_card'),
                  padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: DirectionATokens.subtleLine),
                  ),
                  child: hasActivity
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        activity.label ?? '外出日程进行中',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: DirectionATokens.graphiteInk,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        remText,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: DirectionATokens.warmAmber,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TextButton(
                                  key: const ValueKey('status_sheet_recall_button'),
                                  onPressed: () {
                                    Navigator.of(context).pop();
                                    onRecallActivity();
                                  },
                                  child: const Text('提前召回'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 4.5,
                                backgroundColor: DirectionATokens.warmMist,
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                  DirectionATokens.warmAmber,
                                ),
                              ),
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '当前在客厅陪伴',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: DirectionATokens.graphiteInk,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    '可在商场安排打工、阅读或 4 小时出游收集明信片',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: DirectionATokens.mutedStone,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              key: const ValueKey('status_sheet_shop_button'),
                              onPressed: () {
                                Navigator.of(context).pop();
                                onOpenShop();
                              },
                              child: const Text('去安排'),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatBarRow extends StatelessWidget {
  const _StatBarRow({
    required this.label,
    required this.value,
    required this.warnBelow,
    this.forceDanger = false,
  });

  final String label;
  final int value;
  final int warnBelow;
  final bool forceDanger;

  @override
  Widget build(BuildContext context) {
    final isLow = forceDanger || value < warnBelow;
    final barColor = forceDanger
        ? DirectionATokens.dangerCrimson
        : isLow
            ? DirectionATokens.warmAmber
            : DirectionATokens.charcoalSub.withValues(alpha: 0.72);
    return Row(
      children: [
        SizedBox(
          width: 68,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: isLow ? FontWeight.w600 : FontWeight.w500,
              color: isLow
                  ? (forceDanger
                      ? DirectionATokens.dangerCrimson
                      : DirectionATokens.warmAmber)
                  : DirectionATokens.charcoalSub,
            ),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: (value / 100.0).clamp(0.0, 1.0),
              minHeight: 5.5,
              backgroundColor: DirectionATokens.warmMist,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 30,
          child: Text(
            '$value',
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: DirectionATokens.graphiteInk,
            ),
          ),
        ),
      ],
    );
  }
}
