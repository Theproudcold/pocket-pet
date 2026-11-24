import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/frosted_surface.dart';

// 已归档决策历史记录
class DecisionHistoryEntry {
  const DecisionHistoryEntry({
    required this.decision,
    required this.outcome,
    required this.resolvedAt,
    this.selectedOptionLabel,
  });

  final PendingDecision decision;
  final String outcome;
  final int resolvedAt;
  final String? selectedOptionLabel;
}

// 完整决策与审批中心（支持嵌入一级 Tab 页或作为抽屉弹出：命令预览、Diff 增删行、多方案对比与历史归档）
class DecisionInboxSheet extends StatefulWidget {
  const DecisionInboxSheet({
    super.key,
    required this.pendingDecisions,
    required this.history,
    required this.onResolve,
    required this.onInjectDemo,
    this.embedded = false,
  });

  final List<PendingDecision> pendingDecisions;
  final List<DecisionHistoryEntry> history;
  final void Function(PendingDecision decision, DecisionResolution resolution)
      onResolve;
  final void Function(String kind) onInjectDemo;
  final bool embedded;

  @override
  State<DecisionInboxSheet> createState() => _DecisionInboxSheetState();
}

class _DecisionInboxSheetState extends State<DecisionInboxSheet> {
  int _tabIndex = 0;
  final Map<String, bool> _criticalUnlocked = {};

  void _maybeClose() {
    if (!widget.embedded) {
      Navigator.of(context).pop();
    }
  }

  String _riskLabel(DecisionRiskLevel risk) => switch (risk) {
        DecisionRiskLevel.low => '常规确认',
        DecisionRiskLevel.medium => '中风险',
        DecisionRiskLevel.high => '高危 · 长按 1s',
        DecisionRiskLevel.critical => '极高危 · 强制二次确认',
      };

  Color _riskColor(DecisionRiskLevel risk) => switch (risk) {
        DecisionRiskLevel.high ||
        DecisionRiskLevel.critical =>
          DirectionATokens.dangerCrimson,
        _ => DirectionATokens.warmAmber,
      };

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final header = Padding(
      padding: EdgeInsets.fromLTRB(22, widget.embedded ? 14 : 18, 22, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '决策信箱',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontSize: widget.embedded ? 24 : 21,
                  ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 0,
            child: _SegmentedToggle(
              selectedIndex: _tabIndex,
              labels: [
                '待拍板 (${widget.pendingDecisions.length})',
                '已归档 (${widget.history.length})',
              ],
              onChanged: (idx) => setState(() => _tabIndex = idx),
            ),
          ),
        ],
      ),
    );

    final scrollBody = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        widget.embedded ? 108 + bottomInset : 28 + bottomInset,
      ),
      child: _tabIndex == 0
          ? _buildPendingList(context)
          : _buildHistoryList(context),
    );

    if (widget.embedded) {
      return SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(child: scrollBody),
          ],
        ),
      );
    }

    final maxHeight = MediaQuery.of(context).size.height * 0.86;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: DirectionATokens.canvasPorcelain,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: DirectionATokens.subtleLine,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          header,
          Flexible(child: scrollBody),
        ],
      ),
    );
  }

  Widget _buildPendingList(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.pendingDecisions.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 36),
            child: Column(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: const BoxDecoration(
                    color: DirectionATokens.warmMist,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  '暂无待拍板任务',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: DirectionATokens.graphiteInk,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.embedded
                      ? '电脑端 Agent 需要确认时会同步到这里，也可在「设置 · 本地演练」中模拟推送'
                      : '你可以用下方按钮模拟 Mac 端 Agent 推来一条审批或方案多选',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          )
        else
          ...widget.pendingDecisions.map(_buildDecisionCard),

        if (!widget.embedded) ...[
          const SizedBox(height: 12),
          // 联调模拟区（嵌入 Tab 后已统一收口至「设置 · 本地演练」）
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: DirectionATokens.warmMist.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '本地演练 · 模拟 Mac Agent 推送',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          widget.onInjectDemo('high_diff');
                          _maybeClose();
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: DirectionATokens.graphiteInk,
                          side: const BorderSide(
                            color: DirectionATokens.subtleLine,
                          ),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          minimumSize: const Size(0, 40),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '高危 Diff 审批',
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          widget.onInjectDemo('choice');
                          _maybeClose();
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: DirectionATokens.graphiteInk,
                          side: const BorderSide(
                            color: DirectionATokens.subtleLine,
                          ),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                          minimumSize: const Size(0, 40),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '3 选 1 方案',
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildDecisionCard(PendingDecision decision) {
    final riskColor = _riskColor(decision.riskLevel);
    final unlocked = _criticalUnlocked[decision.decisionId] ?? false;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: FrostedSurface(
        borderRadius: 24,
        padding: const EdgeInsets.all(18),
        opacity: 0.94,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: riskColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          decision.source,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: riskColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    _riskLabel(decision.riskLevel),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: riskColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              decision.title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: DirectionATokens.graphiteInk,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              decision.summary,
              style: const TextStyle(
                fontSize: 13.5,
                color: DirectionATokens.mutedStone,
                height: 1.45,
              ),
            ),
            if (decision.commandPreview != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: DirectionATokens.graphiteInk,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '\$ ${decision.commandPreview}',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: Color(0xFFF3EFE8),
                    height: 1.4,
                  ),
                ),
              ),
            ],
            if (decision.diffPreview != null) ...[
              const SizedBox(height: 10),
              _DiffBlock(diffText: decision.diffPreview!),
            ],
            const SizedBox(height: 14),
            if (decision.kind == DecisionKind.choice &&
                decision.options != null &&
                decision.options!.isNotEmpty)
              _buildChoiceOptions(decision)
            else ...[
              if (decision.riskLevel == DecisionRiskLevel.critical)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() {
                      _criticalUnlocked[decision.decisionId] = !unlocked;
                    }),
                    child: Row(
                      children: [
                        Checkbox(
                          value: unlocked,
                          activeColor: DirectionATokens.dangerCrimson,
                          onChanged: (v) => setState(() {
                            _criticalUnlocked[decision.decisionId] = v ?? false;
                          }),
                        ),
                        const Expanded(
                          child: Text(
                            '我已完整审阅变更并确认执行该极高危操作',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: DirectionATokens.charcoalSub,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton(
                        onPressed: () {
                          widget.onResolve(
                            decision,
                            DecisionResolution(
                              decisionId: decision.decisionId,
                              outcome: 'denied',
                              resolvedFrom: 'mobile_app',
                              resolvedAt: DateTime.now().millisecondsSinceEpoch,
                            ),
                          );
                          _maybeClose();
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: DirectionATokens.charcoalSub,
                          side: const BorderSide(color: DirectionATokens.subtleLine),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text('拒绝'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: decision.riskLevel == DecisionRiskLevel.high ||
                            decision.riskLevel == DecisionRiskLevel.critical
                        ? Opacity(
                            opacity: decision.riskLevel == DecisionRiskLevel.critical &&
                                    !unlocked
                                ? 0.4
                                : 1.0,
                            child: IgnorePointer(
                              ignoring:
                                  decision.riskLevel == DecisionRiskLevel.critical &&
                                      !unlocked,
                              child: HoldToConfirmButton(
                                label: '长按 1s 批准',
                                onConfirmed: () {
                                  widget.onResolve(
                                    decision,
                                    DecisionResolution(
                                      decisionId: decision.decisionId,
                                      outcome: 'approved',
                                      resolvedFrom: 'mobile_app',
                                      resolvedAt:
                                          DateTime.now().millisecondsSinceEpoch,
                                    ),
                                  );
                                  _maybeClose();
                                },
                              ),
                            ),
                          )
                        : SizedBox(
                            height: 48,
                            child: FilledButton(
                              onPressed: () {
                                widget.onResolve(
                                  decision,
                                  DecisionResolution(
                                    decisionId: decision.decisionId,
                                    outcome: 'approved',
                                    resolvedFrom: 'mobile_app',
                                    resolvedAt:
                                        DateTime.now().millisecondsSinceEpoch,
                                  ),
                                );
                                _maybeClose();
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: DirectionATokens.graphiteInk,
                                shape: const StadiumBorder(),
                              ),
                              child: const Text('确认执行'),
                            ),
                          ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildChoiceOptions(PendingDecision decision) {
    return Column(
      children: decision.options!.map((opt) {
        final recommended = opt.recommended ?? false;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () {
              widget.onResolve(
                decision,
                DecisionResolution(
                  decisionId: decision.decisionId,
                  outcome: 'selected',
                  selectedOptionId: opt.id,
                  resolvedFrom: 'mobile_app',
                  resolvedAt: DateTime.now().millisecondsSinceEpoch,
                ),
              );
              _maybeClose();
            },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              decoration: BoxDecoration(
                color: recommended
                    ? DirectionATokens.warmAmberSoft
                    : DirectionATokens.canvasPorcelain,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: recommended
                      ? DirectionATokens.warmAmber.withValues(alpha: 0.45)
                      : DirectionATokens.subtleLine,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          opt.label,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                      ),
                      if (recommended) ...[
                        const SizedBox(width: 8),
                        const Text(
                          '推荐',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.warmAmber,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (opt.detail != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      opt.detail!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.mutedStone,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildHistoryList(BuildContext context) {
    if (widget.history.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Text(
            '还没有已拍板的归档记录',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }

    return Column(
      children: widget.history.map((item) {
        final outcomeText = switch (item.outcome) {
          'approved' => '已批准',
          'denied' => '已拒绝',
          'selected' => '已选：${item.selectedOptionLabel ?? ''}',
          _ => '已延后',
        };
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: FrostedSurface(
            borderRadius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            opacity: 0.85,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.decision.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.graphiteInk,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${item.decision.source} · $outcomeText',
                        style: const TextStyle(
                          fontSize: 12,
                          color: DirectionATokens.mutedStone,
                        ),
                      ),
                    ],
                  ),
                ),
                if (item.outcome != 'deferred') ...[
                  const SizedBox(width: 10),
                  const Text(
                    '+20 金币',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.warmAmber,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _DiffBlock extends StatelessWidget {
  const _DiffBlock({required this.diffText});

  final String diffText;

  @override
  Widget build(BuildContext context) {
    final lines = diffText.split('\n');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: DirectionATokens.canvasPorcelain,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: DirectionATokens.subtleLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: lines.map((line) {
          final isAdd = line.startsWith('+');
          final isDel = line.startsWith('-');
          return Container(
            color: isAdd
                ? DirectionATokens.diffAddBg
                : isDel
                    ? DirectionATokens.diffDelBg
                    : Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2.5),
            child: Text(
              line,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                color: isAdd
                    ? DirectionATokens.diffAddInk
                    : isDel
                        ? DirectionATokens.diffDelInk
                        : DirectionATokens.mutedStone,
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _SegmentedToggle extends StatelessWidget {
  const _SegmentedToggle({
    required this.selectedIndex,
    required this.labels,
    required this.onChanged,
  });

  final int selectedIndex;
  final List<String> labels;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: DirectionATokens.warmMist,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(labels.length, (i) {
          final active = i == selectedIndex;
          return GestureDetector(
            onTap: () => onChanged(i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: active ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                labels[i],
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active
                      ? DirectionATokens.graphiteInk
                      : DirectionATokens.mutedStone,
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}
