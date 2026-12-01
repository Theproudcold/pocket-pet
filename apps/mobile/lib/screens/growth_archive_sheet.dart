import 'package:flutter/material.dart';

import '../engine/achievements.dart';
import '../engine/pet_engine.dart';
import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../services/mac_bridge_client.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/glaze_coin_icon.dart';
import '../widgets/level_crest_badge.dart';
import '../widgets/pet_3d_body_layer.dart';
import '../widgets/pet_studio_preview_sheet.dart';
import '../widgets/postcard_card.dart';

// 成长与窑变档案：7 节点时间线、4 条窑变图鉴、模块化微配饰换装与晋升演出回放
class GrowthArchiveSheet extends StatelessWidget {
  const GrowthArchiveSheet({
    super.key,
    required this.snapshot,
    required this.onEquipAccessories,
    required this.onSwitchEvolutionPath,
    required this.onReplayCeremony,
    this.onEarlySwitchEvolutionPath,
    this.companionSummary,
  });

  final PocketPetSnapshot snapshot;

  /// 槽位传 null 表示保持原样，传 0 表示卸下
  final void Function(int? head, int? face, int? neck) onEquipAccessories;

  final ValueChanged<int> onSwitchEvolutionPath;

  /// 成年 LV.10~19 消耗青釉窑晶提前窑变重塑回调
  final ValueChanged<int>? onEarlySwitchEvolutionPath;
  final VoidCallback onReplayCeremony;

  /// 桌面连接器伴工复盘摘要（仅连线且存在记录时展示）
  final CompanionSummary? companionSummary;

  static const int _evolutionSwitchMinTier = 2;

  @override
  Widget build(BuildContext context) {
    final pet = snapshot.pet;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;
    final currentNode = _currentTimelineIndex(pet);
    final nextMilestone = _nextMilestone(pet);

    return ConstrainedBox(
      key: const ValueKey('growth_archive_sheet'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: ColoredBox(
          color: DirectionATokens.canvasPorcelain,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 固定顶部抓手与标题栏，避免内容滚动时直接顶到圆角上沿被硬切
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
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
                      _buildHeader(context, pet),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 0.6,
                  color: DirectionATokens.subtleLine.withValues(alpha: 0.75),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildTimeline(context, pet, currentNode, nextMilestone),
                        const SizedBox(height: 22),
                        _buildPaths(context, pet),
                        const SizedBox(height: 22),
                        _buildAccessories(context, pet),
                        const SizedBox(height: 22),
                        _buildCompanionSummary(context, pet),
                        if (companionSummary != null &&
                            companionSummary!.hasActivity) ...[
                          const SizedBox(height: 12),
                          _buildCompanionRecap(context, companionSummary!),
                        ],
                        const SizedBox(height: 22),
                        _buildPostcardAlbum(context),
                        const SizedBox(height: 22),
                        _buildAchievements(context, pet),
                        const SizedBox(height: 22),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton(
                            key: const ValueKey('growth_replay_button'),
                            onPressed: onReplayCeremony,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                              side: BorderSide(
                                color: DirectionATokens.warmAmber
                                    .withValues(alpha: 0.4),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                            child: const Text(
                              '重温晋升演出',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.warmAmber,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, PetProfile pet) {
    final pathLabel = pet.stage == PetStage.adult
        ? GrowthCatalog.pathName(pet.evolutionPath)
        : GrowthCatalog.stageName(pet.stage.riveIndex);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: LevelCrestBadge(
            stage: pet.stage,
            evolutionPath: pet.evolutionPath,
            ascensionTier: pet.ascensionTier,
            size: 40,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '成长档案',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontSize: 23,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                '$pathLabel · ${GrowthCatalog.tierName(pet.ascensionTier)}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: DirectionATokens.mutedStone,
                ),
              ),
              // 历史最高连击：仅有纪录时浮现，保持常态大留白
              if (pet.maxTapCombo > 0) ...[
                const SizedBox(height: 4),
                Text(
                  '最高连击 ×${pet.maxTapCombo}',
                  key: const ValueKey('archive_max_tap_combo'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.warmAmber,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: DirectionATokens.warmAmberSoft,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                'LV.${pet.level.toString().padLeft(2, '0')}',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: DirectionATokens.warmAmber,
                ),
              ),
            ),
            const SizedBox(height: 6),
            GestureDetector(
              key: const ValueKey('growth_open_studio_preview'),
              onTap: () => _openStudioPreview(context),
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: DirectionATokens.subtleLine),
                ),
                child: const Text(
                  '3D 试妆',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.charcoalSub,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _openStudioPreview(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PetStudioPreviewSheet(
        initialPet: snapshot.pet,
        initialExpression: snapshot.expression,
      ),
    );
  }

  Widget _buildTimeline(
    BuildContext context,
    PetProfile pet,
    int currentNode,
    _Milestone nextMilestone,
  ) {
    final progress = nextMilestone.progress(pet.level);
    final expProg = resolveProgression(pet.exp);
    final vitalityPct = resolveExpMultiplierPercent(snapshot.stats);
    final vitalityText = switch (vitalityPct) {
      >= 125 => '温润元气 ×1.25',
      <= 50 => '虚弱减缓 ×0.5',
      < 100 => '略疲惫 ×0.85',
      _ => '元气平稳 ×1.0',
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: DirectionATokens.subtleLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '成长时间线',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.graphiteInk,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  nextMilestone.isMax
                      ? '已抵达传世'
                      : '距 LV.${nextMilestone.level} 还差 ${nextMilestone.level - pet.level} 级',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontSize: 11,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: Text(
                  '本级经验 ${expProg.levelExp}/${expProg.nextLevelExp}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: DirectionATokens.mutedStone,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Text(
                vitalityText,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: vitalityPct >= 125
                      ? DirectionATokens.warmAmber
                      : (vitalityPct <= 50
                          ? DirectionATokens.dangerCrimson
                          : DirectionATokens.mutedStone),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 46,
            child: ListView.separated(
              key: const ValueKey('growth_timeline'),
              scrollDirection: Axis.horizontal,
              itemCount: GrowthCatalog.timelineNodes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final reached = index <= currentNode;
                final isCurrent = index == currentNode;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: reached
                            ? DirectionATokens.warmAmber
                            : DirectionATokens.subtleLine,
                        border: isCurrent
                            ? Border.all(
                                color: DirectionATokens.warmAmber.withValues(alpha: 0.35),
                                width: 4,
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      GrowthCatalog.timelineNodes[index],
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                        color: reached
                            ? DirectionATokens.graphiteInk
                            : DirectionATokens.mutedStone,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              key: const ValueKey('growth_next_milestone_progress'),
              value: progress,
              minHeight: 5,
              backgroundColor: DirectionATokens.warmMist,
              valueColor: const AlwaysStoppedAnimation<Color>(
                DirectionATokens.warmAmber,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 陪伴与伴工总览（纯快照实时统计，方向 A 克制四格数据卡）
  Widget _buildCompanionSummary(BuildContext context, PetProfile pet) {
    final badges = evaluateAchievements(snapshot);
    final unlockedCount = badges.where((b) => b.unlocked).length;
    final uniqueCards = snapshot.postcards.map((e) => e.destinationId).toSet().length;

    return Container(
      key: const ValueKey('growth_companion_summary'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: DirectionATokens.subtleLine),
      ),
      child: Row(
        children: [
          _SummaryMetric(
            label: '累计照料',
            value: '${pet.growthTraits.careCount}',
          ),
          _SummaryMetric(
            label: '伴工拍板',
            value: '${pet.growthTraits.workCount}',
          ),
          _SummaryMetric(
            label: '旅途明信片',
            value: '$uniqueCards/${travelPostcardCatalog.length}',
          ),
          _SummaryMetric(
            label: '轻成就',
            value: '$unlockedCount/${badges.length}',
          ),
        ],
      ),
    );
  }

  /// 跨 Agent 伴工复盘轻卡片（连线桌面连接器且存在记录时按需浮现）
  Widget _buildCompanionRecap(BuildContext context, CompanionSummary recap) {
    final agents = recap.last7Days.byAgent.isNotEmpty
        ? recap.last7Days.byAgent.take(4).toList(growable: false)
        : recap.today.byAgent.take(4).toList(growable: false);
    final recent = recap.recentTimeline.take(3).toList(growable: false);

    return Container(
      key: const ValueKey('growth_companion_recap_card'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: DirectionATokens.subtleLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '伴工复盘',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.graphiteInk,
                ),
              ),
              const Spacer(),
              Text(
                '今日 ${recap.today.formattedDuration} · 近7日 ${recap.last7Days.formattedDuration}',
                style: const TextStyle(
                  fontSize: 10.5,
                  color: DirectionATokens.warmAmber,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _SummaryMetric(
                label: '今日伴工',
                value: recap.today.formattedDuration,
              ),
              _SummaryMetric(
                label: '近7日拍板',
                value: '${recap.last7Days.manualDecisions}',
              ),
              _SummaryMetric(
                label: '白名单免打扰',
                value: '${recap.last7Days.autoApprovedDecisions}',
              ),
            ],
          ),
          if (agents.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final agent in agents)
                  _Tag(
                    text: '${agent.source} · ${agent.formattedDuration}',
                    highlight: true,
                  ),
              ],
            ),
          ],
          if (recent.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (var i = 0; i < recent.length; i++) ...[
              _buildCompanionTimelineRow(recent[i]),
              if (i != recent.length - 1) const SizedBox(height: 6),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildCompanionTimelineRow(CompanionTimelineEntry item) {
    final badgeText = switch (item.kind) {
      'decision_auto_approved' => '自动放行',
      'decision_resolved' => '已拍板',
      'session_error' => '异常中断',
      _ => item.durationSeconds != null && item.durationSeconds! > 0
          ? formatCompanionDuration(item.durationSeconds!)
          : '已完成',
    };
    return Row(
      children: [
        _Tag(text: item.source),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              color: DirectionATokens.graphiteInk,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          badgeText,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: item.kind == 'session_error'
                ? DirectionATokens.dangerCrimson
                : DirectionATokens.mutedStone,
          ),
        ),
      ],
    );
  }

  Widget _buildPaths(BuildContext context, PetProfile pet) {
    final canFreeSwitch = pet.ascensionTier >= _evolutionSwitchMinTier;
    final canShardSwitch = !canFreeSwitch &&
        pet.stage == PetStage.adult &&
        onEarlySwitchEvolutionPath != null;
    final hasEnoughShards = pet.kilnShards >= earlyEvolutionSwitchShards;
    final headerHint = canFreeSwitch
        ? '轻触卡片即可免费重塑'
        : canShardSwitch
            ? '$earlyEvolutionSwitchShards 窑晶可提前重塑 · LV.20 免费'
            : 'LV.20 器灵后可窑变重塑';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              '窑变图鉴',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: DirectionATokens.graphiteInk,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                headerHint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 10.5,
                  color: canFreeSwitch
                      ? DirectionATokens.warmAmber
                      : (canShardSwitch
                          ? kKilnShardCeladonInk
                          : DirectionATokens.mutedStone),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (var path = 0; path < 4; path++) ...[
          _PathCard(
            path: path,
            isCurrent: pet.evolutionPath == path,
            unlocked: canFreeSwitch || pet.unlockedPaths.contains(path),
            isReached: pet.unlockedPaths.contains(path),
            earlyShardTag: canShardSwitch && pet.evolutionPath != path
                ? (hasEnoughShards
                    ? '$earlyEvolutionSwitchShards 窑晶重塑'
                    : '差 ${earlyEvolutionSwitchShards - pet.kilnShards} 窑晶')
                : null,
            earlyShardReady: hasEnoughShards,
            onTap: canFreeSwitch
                ? () => onSwitchEvolutionPath(path)
                : (canShardSwitch && pet.evolutionPath != path
                    ? () => onEarlySwitchEvolutionPath!(path)
                    : null),
          ),
          if (path != 3) const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildAccessories(BuildContext context, PetProfile pet) {
    final equipped = pet.accessories;
    final tier = pet.ascensionTier;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              '模块化微配饰',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: DirectionATokens.graphiteInk,
              ),
            ),
            const Spacer(),
            Text(
              '已佩戴 ${equipped.equippedCount} / 2',
              style: const TextStyle(
                fontSize: 10.5,
                color: DirectionATokens.mutedStone,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          '方向 A 红线：同时最多佩戴 2 件；越界时按头部 → 面部 → 颈部顺序保留前两件。',
          style: TextStyle(
            fontSize: 10.5,
            height: 1.5,
            color: DirectionATokens.mutedStone,
          ),
        ),
        const SizedBox(height: 10),
        for (var slot = 0; slot < 3; slot++) ...[
          _buildAccessorySlot(context, pet, slot, equipped, tier),
          if (slot != 2) const SizedBox(height: 10),
        ],
        if (tier < 3) ...[
          const SizedBox(height: 10),
          Text(
            '更多配饰将在 LV.15 釉华 / LV.20 器灵 / LV.30 传世免费开放，也可在商场用釉币提前购入。',
            style: TextStyle(
              fontSize: 10.5,
              color: DirectionATokens.warmAmber.withValues(alpha: 0.9),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildAccessorySlot(
    BuildContext context,
    PetProfile pet,
    int slot,
    PetAccessories equipped,
    int tier,
  ) {
    final current = switch (slot) {
      0 => equipped.head,
      1 => equipped.face,
      _ => equipped.neck,
    };
    final maxValue = GrowthCatalog.accessoryMaxForSlot(slot);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          GrowthCatalog.accessorySlotLabel(slot),
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: DirectionATokens.charcoalSub,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (var value = 0; value <= maxValue; value++)
              _AccessoryChip(
                key: ValueKey('growth_accessory_${slot}_$value'),
                label: GrowthCatalog.accessoryName(slot, value),
                assetPath: GrowthCatalog.accessoryAsset(slot, value),
                selected: current == value,
                unlocked: pet.isAccessoryUnlocked(slot, value),
                requiredTier: GrowthCatalog.accessoryRequiredTier(slot, value),
                onTap: () {
                  switch (slot) {
                    case 0:
                      onEquipAccessories(value, null, null);
                    case 1:
                      onEquipAccessories(null, value, null);
                    default:
                      onEquipAccessories(null, null, value);
                  }
                },
              ),
          ],
        ),
      ],
    );
  }

  /// 按等级与 [GrowthCatalog.timelineNodeLevels] 对齐，保证时间线高亮与节点顺序一致
  static int _currentTimelineIndex(PetProfile pet) {
    var index = 0;
    for (var i = 0; i < GrowthCatalog.timelineNodeLevels.length; i++) {
      if (pet.level >= GrowthCatalog.timelineNodeLevels[i]) {
        index = i;
      } else {
        break;
      }
    }
    return index;
  }

  static _Milestone _nextMilestone(PetProfile pet) {
    const milestones = [2, 5, 10, 15, 20, 30];
    for (final level in milestones) {
      if (pet.level < level) {
        final previous = milestones
            .where((m) => m < level)
            .fold<int>(1, (maxValue, m) => m > maxValue ? m : maxValue);
        return _Milestone(level: level, previous: previous);
      }
    }
    return const _Milestone(level: 30, previous: 30, isMax: true);
  }

  /// 旅途明信片相册：12 处目的地全图鉴（已收集展示微缩陶瓷宣纸画片 + 骑缝邮戳，轻触大图 3D 翻面）
  Widget _buildPostcardAlbum(BuildContext context) {
    final cards = snapshot.postcards;
    final latestByDest = <String, TravelPostcard>{};
    final countByDest = <String, int>{};
    for (final card in cards) {
      latestByDest[card.destinationId] = card;
      countByDest[card.destinationId] =
          (countByDest[card.destinationId] ?? 0) + 1;
    }
    final uniqueDestinations = latestByDest.length;

    return Column(
      key: const ValueKey('growth_postcard_album'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                '旅途明信片相册',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.graphiteInk,
                ),
              ),
            ),
            Text(
              '已收集 $uniqueDestinations/${travelPostcardCatalog.length}',
              key: const ValueKey('postcard_album_progress'),
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: DirectionATokens.mutedStone,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          cards.isEmpty
              ? '前往「商场 -> 外出日程」安排 4h 标准出游（常规 6 地）或 6h 深度出游（稀有 6 地），归来即赠纪念明信片与邮戳。'
              : '轻触已收集明信片查看高清画片，并可翻面阅读寄语与骑缝邮戳。',
          style: const TextStyle(
            fontSize: 10.5,
            height: 1.45,
            color: DirectionATokens.mutedStone,
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 10.0;
            final tileWidth = (constraints.maxWidth - gap) / 2;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final tpl in travelPostcardCatalog)
                  SizedBox(
                    width: tileWidth,
                    child: latestByDest[tpl.destinationId] != null
                        ? PostcardAlbumTile(
                            key: ValueKey('postcard_item_${tpl.destinationId}'),
                            card: latestByDest[tpl.destinationId]!,
                            collectedCount: countByDest[tpl.destinationId] ?? 1,
                            onTap: () => PostcardViewerDialog.show(
                              context,
                              card: latestByDest[tpl.destinationId]!,
                              petName: snapshot.pet.name,
                            ),
                          )
                        : PostcardLockedTile(
                            key: ValueKey(
                              'postcard_locked_${tpl.destinationId}',
                            ),
                            destinationId: tpl.destinationId,
                            title: tpl.title,
                            minHours: tpl.minHours,
                          ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  /// 日常轻成就徽章（复用 achievements.dart 唯一真相源）
  Widget _buildAchievements(BuildContext context, PetProfile pet) {
    final badges = evaluateAchievements(snapshot);
    final unlockedCount = badges.where((b) => b.unlocked).length;

    return Column(
      key: const ValueKey('growth_achievements'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                '日常轻成就',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.graphiteInk,
                ),
              ),
            ),
            Text(
              '$unlockedCount/${badges.length}',
              style: const TextStyle(
                fontSize: 11.5,
                color: DirectionATokens.mutedStone,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final badge in badges)
              Container(
                key: ValueKey('achievement_${badge.id}'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: badge.unlocked
                      ? DirectionATokens.warmAmberSoft
                      : DirectionATokens.warmMist.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(
                    color: badge.unlocked
                        ? DirectionATokens.warmAmber.withValues(alpha: 0.45)
                        : DirectionATokens.subtleLine,
                  ),
                ),
                child: Text(
                  badge.unlocked ? '● ${badge.title}' : '○ ${badge.title}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight:
                        badge.unlocked ? FontWeight.w600 : FontWeight.w400,
                    color: badge.unlocked
                        ? DirectionATokens.warmAmber
                        : DirectionATokens.mutedStone,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: DirectionATokens.graphiteInk,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              color: DirectionATokens.mutedStone,
            ),
          ),
        ],
      ),
    );
  }
}

class _Milestone {
  const _Milestone({
    required this.level,
    required this.previous,
    this.isMax = false,
  });

  final int level;
  final int previous;
  final bool isMax;

  double progress(int currentLevel) {
    if (isMax) return 1;
    final span = level - previous;
    if (span <= 0) return 1;
    final within = currentLevel - previous;
    return (within / span).clamp(0.0, 1.0);
  }
}

class _PathCard extends StatelessWidget {
  const _PathCard({
    required this.path,
    required this.isCurrent,
    required this.unlocked,
    required this.isReached,
    this.earlyShardTag,
    this.earlyShardReady = false,
    this.onTap,
  });

  final int path;
  final bool isCurrent;
  final bool unlocked;
  final bool isReached;
  final String? earlyShardTag;
  final bool earlyShardReady;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final spec = Pet3dBodySpec.of(stage: PetStage.adult, evolutionPath: path);
    return GestureDetector(
      key: ValueKey('growth_path_card_$path'),
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 11, 14, 11),
        decoration: BoxDecoration(
          color: isCurrent
              ? DirectionATokens.warmAmberSoft
              : Colors.white.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isCurrent
                ? DirectionATokens.warmAmber.withValues(alpha: 0.45)
                : DirectionATokens.subtleLine,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 46,
              height: 46,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: isCurrent
                    ? Colors.white.withValues(alpha: 0.88)
                    : DirectionATokens.warmMist.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isCurrent
                      ? DirectionATokens.warmAmber.withValues(alpha: 0.3)
                      : DirectionATokens.subtleLine.withValues(alpha: 0.6),
                ),
              ),
              child: Opacity(
                opacity: unlocked || isCurrent ? 1.0 : 0.48,
                child: Image.asset(
                  spec.asset,
                  key: ValueKey('growth_path_thumb_$path'),
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      // 窄屏大字号下按比例压缩标题与触发条件，避免 RenderFlex 溢出
                      Flexible(
                        flex: 3,
                        child: Text(
                          GrowthCatalog.pathName(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (isCurrent)
                        const _Tag(text: '当前', highlight: true)
                      else if (earlyShardTag != null)
                        _Tag(
                          text: earlyShardTag!,
                          celadon: earlyShardReady,
                        )
                      else if (isReached)
                        const _Tag(text: '已解锁')
                      else if (!unlocked)
                        const _Tag(text: '待解锁'),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: Text(
                          GrowthCatalog.pathTrigger(path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: const TextStyle(
                            fontSize: 9.5,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    GrowthCatalog.pathDescription(path),
                    style: const TextStyle(
                      fontSize: 10.5,
                      height: 1.45,
                      color: DirectionATokens.mutedStone,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({
    required this.text,
    this.highlight = false,
    this.celadon = false,
  });

  final String text;
  final bool highlight;
  final bool celadon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlight
            ? DirectionATokens.warmAmber.withValues(alpha: 0.16)
            : (celadon ? kKilnShardCeladonSoft : DirectionATokens.warmMist),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: highlight
              ? DirectionATokens.warmAmber
              : (celadon ? kKilnShardCeladonInk : DirectionATokens.mutedStone),
        ),
      ),
    );
  }
}

class _AccessoryChip extends StatelessWidget {
  const _AccessoryChip({
    super.key,
    required this.label,
    required this.assetPath,
    required this.selected,
    required this.unlocked,
    required this.requiredTier,
    required this.onTap,
  });

  final String label;

  /// 3D 棚拍配饰缩略图；null 表示「不佩戴」
  final String? assetPath;
  final bool selected;
  final bool unlocked;
  final int requiredTier;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final locked = !unlocked;
    return GestureDetector(
      onTap: locked ? null : onTap,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: locked ? 0.45 : 1,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? DirectionATokens.warmAmberSoft
                : Colors.white.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: selected
                  ? DirectionATokens.warmAmber.withValues(alpha: 0.5)
                  : DirectionATokens.subtleLine,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (assetPath != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: ColoredBox(
                    color: DirectionATokens.warmMist.withValues(alpha: 0.7),
                    child: Image.asset(
                      assetPath!,
                      key: ValueKey('growth_accessory_thumb_$assetPath'),
                      width: 32,
                      height: 32,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                      gaplessPlayback: true,
                      errorBuilder: (context, error, stackTrace) =>
                          const SizedBox.square(dimension: 32),
                    ),
                  ),
                ),
                const SizedBox(width: 7),
              ],
              if (locked) ...[
                const Icon(
                  Icons.lock_outline_rounded,
                  size: 11,
                  color: DirectionATokens.mutedStone,
                ),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected
                      ? DirectionATokens.warmAmber
                      : DirectionATokens.charcoalSub,
                ),
              ),
              if (locked) ...[
                const SizedBox(width: 4),
                Text(
                  'LV.${_lockLevel(requiredTier)}',
                  style: const TextStyle(
                    fontSize: 9,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static int _lockLevel(int tier) => switch (tier) {
        1 => 15,
        2 => 20,
        _ => 30,
      };
}
