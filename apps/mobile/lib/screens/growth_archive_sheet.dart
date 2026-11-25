import 'package:flutter/material.dart';

import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/level_crest_badge.dart';

// 成长与窑变档案：7 节点时间线、4 条窑变图鉴、模块化微配饰换装与晋升演出回放
class GrowthArchiveSheet extends StatelessWidget {
  const GrowthArchiveSheet({
    super.key,
    required this.snapshot,
    required this.onEquipAccessories,
    required this.onSwitchEvolutionPath,
    required this.onReplayCeremony,
  });

  final PocketPetSnapshot snapshot;

  /// 槽位传 null 表示保持原样，传 0 表示卸下
  final void Function(int? head, int? face, int? neck) onEquipAccessories;

  final ValueChanged<int> onSwitchEvolutionPath;
  final VoidCallback onReplayCeremony;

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
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: DirectionATokens.canvasPorcelain,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
            child: Column(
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
                const SizedBox(height: 16),
                _buildHeader(context, pet),
                const SizedBox(height: 20),
                _buildTimeline(context, pet, currentNode, nextMilestone),
                const SizedBox(height: 22),
                _buildPaths(context, pet),
                const SizedBox(height: 22),
                _buildAccessories(context, pet),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    key: const ValueKey('growth_replay_button'),
                    onPressed: onReplayCeremony,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      side: BorderSide(
                        color: DirectionATokens.warmAmber.withValues(alpha: 0.4),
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
            size: 34,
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
      ],
    );
  }

  Widget _buildTimeline(
    BuildContext context,
    PetProfile pet,
    int currentNode,
    _Milestone nextMilestone,
  ) {
    final progress = nextMilestone.progress(pet.level);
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
              const Spacer(),
              Text(
                nextMilestone.isMax
                    ? '已抵达传世'
                    : '距 LV.${nextMilestone.level} 还差 ${nextMilestone.level - pet.level} 级',
                style: const TextStyle(
                  fontSize: 11,
                  color: DirectionATokens.mutedStone,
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

  Widget _buildPaths(BuildContext context, PetProfile pet) {
    final canSwitch = pet.ascensionTier >= _evolutionSwitchMinTier;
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
            const Spacer(),
            Text(
              canSwitch ? '轻触卡片即可窑变重塑' : 'LV.20 器灵后可窑变重塑',
              style: TextStyle(
                fontSize: 10.5,
                color: canSwitch
                    ? DirectionATokens.warmAmber
                    : DirectionATokens.mutedStone,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (var path = 0; path < 4; path++) ...[
          _PathCard(
            path: path,
            isCurrent: pet.evolutionPath == path,
            unlocked: canSwitch || pet.unlockedPaths.contains(path),
            isReached: pet.unlockedPaths.contains(path),
            onTap: canSwitch ? () => onSwitchEvolutionPath(path) : null,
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
            '更多配饰将在 LV.15 釉华 / LV.20 器灵 / LV.30 传世后逐步开放。',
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
    final maxValue = switch (slot) {
      0 => 2,
      1 => 1,
      _ => 3,
    };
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
                selected: current == value,
                requiredTier: _requiredTierFor(slot, value),
                currentTier: tier,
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

  static int _requiredTierFor(int slot, int value) {
    if (value == 0) return 0;
    return switch (slot) {
      0 => value == 1 ? 1 : 2,
      1 => 2,
      _ => value,
    };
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
    this.onTap,
  });

  final int path;
  final bool isCurrent;
  final bool unlocked;
  final bool isReached;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: ValueKey('growth_path_card_$path'),
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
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
                const SizedBox(width: 8),
                if (isCurrent)
                  const _Tag(text: '当前', highlight: true)
                else if (isReached)
                  const _Tag(text: '已解锁')
                else if (!unlocked)
                  const _Tag(text: '待解锁'),
                const SizedBox(width: 8),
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
            const SizedBox(height: 5),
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
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, this.highlight = false});

  final String text;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlight
            ? DirectionATokens.warmAmber.withValues(alpha: 0.16)
            : DirectionATokens.warmMist,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: highlight
              ? DirectionATokens.warmAmber
              : DirectionATokens.mutedStone,
        ),
      ),
    );
  }
}

class _AccessoryChip extends StatelessWidget {
  const _AccessoryChip({
    super.key,
    required this.label,
    required this.selected,
    required this.requiredTier,
    required this.currentTier,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final int requiredTier;
  final int currentTier;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final locked = currentTier < requiredTier;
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
