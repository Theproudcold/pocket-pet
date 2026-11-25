import 'package:flutter/material.dart';

import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'pet_ceramic_painter.dart';
import 'pet_stage_view.dart';

/// 3D 陶瓷形态、动作、表情与服饰试妆工坊（纯只读预览，不修改真实存档与成长进度）
class PetStudioPreviewSheet extends StatefulWidget {
  const PetStudioPreviewSheet({
    super.key,
    required this.initialPet,
    required this.initialExpression,
  });

  final PetProfile initialPet;
  final PetMoodExpression initialExpression;

  @override
  State<PetStudioPreviewSheet> createState() => _PetStudioPreviewSheetState();
}

class _StudioFormOption {
  const _StudioFormOption({
    required this.id,
    required this.label,
    required this.stage,
    this.evolutionPath = 0,
  });

  final String id;
  final String label;
  final PetStage stage;
  final int evolutionPath;
}

class _StudioMoodOption {
  const _StudioMoodOption(this.label, this.expression);

  final String label;
  final PetMoodExpression expression;
}

class _StudioEmoteOption {
  const _StudioEmoteOption({
    required this.id,
    required this.label,
    required this.reaction,
    required this.face,
    required this.fxKind,
    required this.caption,
  });

  final String id;
  final String label;
  final PetReactionKind reaction;
  final PetFaceOverride face;
  final PetFxKind fxKind;
  final String caption;
}

class _PetStudioPreviewSheetState extends State<PetStudioPreviewSheet> {
  static const List<_StudioFormOption> _forms = [
    _StudioFormOption(id: 'egg', label: '雏蛋', stage: PetStage.egg),
    _StudioFormOption(id: 'baby', label: '雏雀', stage: PetStage.baby),
    _StudioFormOption(id: 'teen', label: '少年', stage: PetStage.teen),
    _StudioFormOption(
      id: 'adult_0',
      label: '素釉晨雀',
      stage: PetStage.adult,
      evolutionPath: 0,
    ),
    _StudioFormOption(
      id: 'adult_1',
      label: '墨窑枭雀',
      stage: PetStage.adult,
      evolutionPath: 1,
    ),
    _StudioFormOption(
      id: 'adult_2',
      label: '金缮晴冠',
      stage: PetStage.adult,
      evolutionPath: 2,
    ),
    _StudioFormOption(
      id: 'adult_3',
      label: '云团静眠',
      stage: PetStage.adult,
      evolutionPath: 3,
    ),
  ];

  /// 完整覆盖 Rive PetStateMachine.mood 0~8 全部 9 种活体表情
  static const List<_StudioMoodOption> _moods = [
    _StudioMoodOption('常态', PetMoodExpression.idle),
    _StudioMoodOption('开心', PetMoodExpression.happy),
    _StudioMoodOption('饥饿', PetMoodExpression.hungry),
    _StudioMoodOption('困倦', PetMoodExpression.sleepy),
    _StudioMoodOption('虚弱', PetMoodExpression.sick),
    _StudioMoodOption('伴工', PetMoodExpression.working),
    _StudioMoodOption('待拍板', PetMoodExpression.waitingDecision),
    _StudioMoodOption('聆听', PetMoodExpression.listening),
    _StudioMoodOption('说话', PetMoodExpression.speaking),
  ];

  /// 互动动作与微表情一键演练清单
  static const List<_StudioEmoteOption> _emotes = [
    _StudioEmoteOption(
      id: 'dance_wink',
      label: '小舞步 · 眨眼',
      reaction: PetReactionKind.dance,
      face: PetFaceOverride.wink,
      fxKind: PetFxKind.comboTap,
      caption: '哒哒哒~',
    ),
    _StudioEmoteOption(
      id: 'stretch_drowsy',
      label: '伸懒腰 · 哈欠',
      reaction: PetReactionKind.stretch,
      face: PetFaceOverride.drowsy,
      fxKind: PetFxKind.syncPulse,
      caption: '伸个大懒腰~',
    ),
    _StudioEmoteOption(
      id: 'fluff_cozy',
      label: '抖羽毛 · 暖心',
      reaction: PetReactionKind.fluff,
      face: PetFaceOverride.cozy,
      fxKind: PetFxKind.clean,
      caption: '蓬松暖呼呼',
    ),
    _StudioEmoteOption(
      id: 'bow_proud',
      label: '礼貌鞠躬 · 得意',
      reaction: PetReactionKind.bow,
      face: PetFaceOverride.proud,
      fxKind: PetFxKind.dressUp,
      caption: '多谢款待~',
    ),
    _StudioEmoteOption(
      id: 'peek_sparkle',
      label: '好奇张望 · 星光',
      reaction: PetReactionKind.peek,
      face: PetFaceOverride.sparkle,
      fxKind: PetFxKind.dressUp,
      caption: '闪闪发亮!',
    ),
    _StudioEmoteOption(
      id: 'roll_dizzy',
      label: '俏皮打滚 · 晕乎',
      reaction: PetReactionKind.roll,
      face: PetFaceOverride.dizzy,
      fxKind: PetFxKind.comboTap,
      caption: '转晕啦~',
    ),
    _StudioEmoteOption(
      id: 'purr',
      label: '呼噜贴贴',
      reaction: PetReactionKind.purr,
      face: PetFaceOverride.purr,
      fxKind: PetFxKind.tap,
      caption: '呼噜呼噜~',
    ),
    _StudioEmoteOption(
      id: 'toss_wow',
      label: '轻抛起飞',
      reaction: PetReactionKind.toss,
      face: PetFaceOverride.wow,
      fxKind: PetFxKind.coinReward,
      caption: '起飞啦!',
    ),
  ];

  late PetStage _stage;
  late int _evolutionPath;
  late PetMoodExpression _expression;
  late PetAccessories _accessories;
  bool _isDarkCanvas = false;
  int _fxSeq = 0;
  PetFxTrigger? _fxTrigger;

  @override
  void initState() {
    super.initState();
    _stage = widget.initialPet.stage;
    _evolutionPath = widget.initialPet.evolutionPath.clamp(0, 3);
    _expression = widget.initialExpression;
    _accessories = widget.initialPet.accessories;
  }

  void _playEmote(_StudioEmoteOption emote) {
    setState(() {
      _fxSeq++;
      _fxTrigger = PetFxTrigger(
        kind: emote.fxKind,
        id: _fxSeq,
        caption: emote.caption,
        reaction: emote.reaction,
        faceOverride: emote.face,
        faceDurationMs: 1300,
      );
    });
  }

  /// 按方向 A 红线归一化试穿配饰（最多同时佩戴 2 件，优先保留新选中的槽位）
  void _toggleAccessory({int? head, int? face, int? neck}) {
    var nextHead = head ?? _accessories.head;
    var nextFace = face ?? _accessories.face;
    var nextNeck = neck ?? _accessories.neck;

    final activeCount =
        (nextHead > 0 ? 1 : 0) + (nextFace > 0 ? 1 : 0) + (nextNeck > 0 ? 1 : 0);
    if (activeCount > 2) {
      if (neck != null && neck > 0) {
        nextFace = 0;
      } else if (face != null && face > 0) {
        nextNeck = 0;
      } else if (head != null && head > 0) {
        nextNeck = 0;
      }
    }

    final equippedNew =
        (head != null && head > 0) ||
        (face != null && face > 0) ||
        (neck != null && neck > 0);

    setState(() {
      _accessories = PetAccessories(
        head: nextHead.clamp(0, accessoryHeadMax),
        face: nextFace.clamp(0, accessoryFaceMax),
        neck: nextNeck.clamp(0, accessoryNeckMax),
      );
      _fxSeq++;
      _fxTrigger = PetFxTrigger(
        kind: equippedNew ? PetFxKind.dressUp : PetFxKind.syncPulse,
        id: _fxSeq,
        reaction: equippedNew ? PetReactionKind.peek : PetReactionKind.headpat,
        faceOverride:
            equippedNew ? PetFaceOverride.sparkle : PetFaceOverride.happySquint,
        faceDurationMs: 1100,
      );
    });
  }

  bool _isItemSelected(AccessoryCatalogItem item) => switch (item.slot) {
        0 => _accessories.head == item.value,
        1 => _accessories.face == item.value,
        _ => _accessories.neck == item.value,
      };

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;
    final formTitle = _stage == PetStage.adult
        ? GrowthCatalog.pathName(_evolutionPath)
        : GrowthCatalog.stageName(_stage.riveIndex);

    return ConstrainedBox(
      key: const ValueKey('pet_studio_preview_sheet'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: ColoredBox(
          color: DirectionATokens.canvasPorcelain,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 16, 12),
                  child: Column(
                    children: [
                      Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: DirectionATokens.subtleLine,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '3D 釉丸试妆工坊',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    color: DirectionATokens.graphiteInk,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  '自由试演动作、9 态表情与 12 件高定服饰，不影响真实存档',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: DirectionATokens.mutedStone,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          _CanvasSwitchPill(
                            key: const ValueKey('studio_toggle_dark_canvas'),
                            isDark: _isDarkCanvas,
                            onTap: () =>
                                setState(() => _isDarkCanvas = !_isDarkCanvas),
                          ),
                        ],
                      ),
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
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 实时交互 3D 展示台（支持瓷白主屏 / 纯黑背屏一键切换）
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          decoration: BoxDecoration(
                            color: _isDarkCanvas
                                ? Colors.black
                                : Colors.white.withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(26),
                            border: Border.all(
                              color: _isDarkCanvas
                                  ? const Color(0xFF262422)
                                  : DirectionATokens.subtleLine,
                            ),
                          ),
                          child: Column(
                            children: [
                              PetStageView(
                                expression: _expression,
                                stage: _stage,
                                evolutionPath: _evolutionPath,
                                ascensionTier: _stage == PetStage.adult ? 2 : 0,
                                accessories: _accessories,
                                isDarkCanvas: _isDarkCanvas,
                                fxTrigger: _fxTrigger,
                                size: 204,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$formTitle · ${_isDarkCanvas ? '纯黑背屏光照' : '瓷白主屏光照'}',
                                key: const ValueKey('studio_stage_caption'),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: _isDarkCanvas
                                      ? const Color(0xFF9A948C)
                                      : DirectionATokens.mutedStone,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 7 态形态选择
                        const Text(
                          '成长与窑变形态',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: [
                            for (final form in _forms)
                              _StudioPill(
                                key: ValueKey('studio_form_${form.id}'),
                                label: form.label,
                                selected: _stage == form.stage &&
                                    (_stage != PetStage.adult ||
                                        _evolutionPath == form.evolutionPath),
                                onTap: () => setState(() {
                                  _stage = form.stage;
                                  _evolutionPath = form.evolutionPath;
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // 完整 9 种活体表情选择
                        const Text(
                          '活体表情状态（9 态全集）',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: [
                            for (final mood in _moods)
                              _StudioPill(
                                key: ValueKey(
                                  'studio_mood_${mood.expression.wireValue}',
                                ),
                                label: mood.label,
                                selected: _expression == mood.expression,
                                onTap: () =>
                                    setState(() => _expression = mood.expression),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // 互动动作与微表情一键演练
                        const Text(
                          '动作与微表情演练',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: [
                            for (final emote in _emotes)
                              _StudioPill(
                                key: ValueKey('studio_emote_${emote.id}'),
                                label: emote.label,
                                selected: false,
                                onTap: () => _playEmote(emote),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // 12 件 3D 服饰与微配饰自由试穿（遵循最多 2 件方向 A 红线）
                        Row(
                          children: [
                            const Text(
                              '3D 服饰与微配饰试穿',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.graphiteInk,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '已搭 ${_accessories.equippedCount}/2',
                              style: const TextStyle(
                                fontSize: 11,
                                color: DirectionATokens.mutedStone,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: [
                            _StudioPill(
                              key: const ValueKey('studio_acc_clear'),
                              label: '素身无饰',
                              selected: _accessories.equippedCount == 0,
                              onTap: () => setState(
                                () => _accessories = const PetAccessories(),
                              ),
                            ),
                            for (final item in GrowthCatalog.accessoryCatalog)
                              _StudioPill(
                                key: ValueKey(
                                  'studio_acc_${switch (item.slot) { 0 => 'head', 1 => 'face', _ => 'neck' }}_${item.value}',
                                ),
                                label: item.name,
                                selected: _isItemSelected(item),
                                onTap: () {
                                  final selected = _isItemSelected(item);
                                  final nextVal = selected ? 0 : item.value;
                                  switch (item.slot) {
                                    case 0:
                                      _toggleAccessory(head: nextVal);
                                    case 1:
                                      _toggleAccessory(face: nextVal);
                                    default:
                                      _toggleAccessory(neck: nextVal);
                                  }
                                },
                              ),
                          ],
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
}

class _CanvasSwitchPill extends StatelessWidget {
  const _CanvasSwitchPill({
    super.key,
    required this.isDark,
    required this.onTap,
  });

  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isDark ? DirectionATokens.graphiteInk : DirectionATokens.warmMist,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: isDark
                ? DirectionATokens.graphiteInk
                : DirectionATokens.subtleLine,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isDark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
              size: 13,
              color: isDark
                  ? DirectionATokens.warmAmber
                  : DirectionATokens.charcoalSub,
            ),
            const SizedBox(width: 4),
            Text(
              isDark ? '纯黑背屏' : '瓷白主屏',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : DirectionATokens.charcoalSub,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StudioPill extends StatelessWidget {
  const _StudioPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? DirectionATokens.warmAmberSoft
              : Colors.white.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected
                ? DirectionATokens.warmAmber.withValues(alpha: 0.55)
                : DirectionATokens.subtleLine,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? DirectionATokens.warmAmber
                : DirectionATokens.graphiteInk,
          ),
        ),
      ),
    );
  }
}
