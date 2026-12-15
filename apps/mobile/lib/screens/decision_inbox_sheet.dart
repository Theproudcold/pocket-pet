import 'package:flutter/material.dart';

import '../protocol/decision_history.dart';
import '../protocol/models.dart';
import '../services/mac_bridge/approval_rule_guard.dart';
import '../services/mac_bridge_client.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/frosted_surface.dart';
import '../widgets/glaze_coin_icon.dart';
import 'settings/approval_rules_section.dart';

export '../protocol/decision_history.dart';

// 完整决策与审批中心（支持嵌入一级 Tab 页或作为抽屉弹出：多 Agent 透视、命令预览、Diff 增删行、附注拍板与历史归档）
class DecisionInboxSheet extends StatefulWidget {
  const DecisionInboxSheet({
    super.key,
    required this.pendingDecisions,
    required this.history,
    required this.onResolve,
    required this.onInjectDemo,
    this.onDismiss,
    this.onApproveAndWhitelist,
    this.activeAgents = const [],
    this.embedded = false,
    this.resolvedFromSource = 'mobile_app',
  });

  final List<PendingDecision> pendingDecisions;
  final List<DecisionHistoryEntry> history;
  final List<ActiveAgentInfo> activeAgents;
  final void Function(PendingDecision decision, DecisionResolution resolution)
      onResolve;
  final ValueChanged<PendingDecision>? onDismiss;
  final Future<BridgeApprovalRuleMutationResult> Function(
    PendingDecision decision,
    DecisionResolution resolution,
    ApprovalRuleDraft draft,
  )? onApproveAndWhitelist;
  final void Function(String kind) onInjectDemo;
  final bool embedded;
  final String resolvedFromSource;

  @override
  State<DecisionInboxSheet> createState() => _DecisionInboxSheetState();
}

class _DecisionInboxSheetState extends State<DecisionInboxSheet> {
  int _tabIndex = 0;
  String _historyFilter = 'all';
  final Map<String, bool> _criticalUnlocked = {};
  final Map<String, bool> _noteExpanded = {};
  final Map<String, TextEditingController> _noteControllers = {};

  static const List<String> _quickNotes = [
    '先跑测试再合入',
    '保留备份再执行',
    '完成后通知我',
  ];

  @override
  void dispose() {
    for (final ctrl in _noteControllers.values) {
      ctrl.dispose();
    }
    _noteControllers.clear();
    super.dispose();
  }

  TextEditingController _controllerForNote(String decisionId) =>
      _noteControllers.putIfAbsent(decisionId, TextEditingController.new);

  String? _trimmedNoteFor(String decisionId) {
    final text = _noteControllers[decisionId]?.text.trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }

  void _maybeClose() {
    if (!widget.embedded) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openApproveAndWhitelist(PendingDecision decision) async {
    final handler = widget.onApproveAndWhitelist;
    if (handler == null || !isDecisionEligibleForWhitelist(decision)) return;
    final command = decision.commandPreview ?? '';
    final initialDraft = ApprovalRuleDraft(
      commandPrefix: suggestCommandPrefix(command),
      maxRiskLevel:
          decision.riskLevel == DecisionRiskLevel.low ? 'low' : 'medium',
      source: decision.source,
    );
    final res = await showApprovalRuleEditorDialog(
      context,
      initialDraft: initialDraft,
      title: '批准并加为免打扰规则',
      submitLabel: '批准并保存',
      onSubmit: (draft) {
        final resolution = DecisionResolution(
          decisionId: decision.decisionId,
          outcome: 'approved',
          voiceNote: _trimmedNoteFor(decision.decisionId),
          resolvedFrom: widget.resolvedFromSource,
          resolvedAt: DateTime.now().millisecondsSinceEpoch,
        );
        return handler(decision, resolution, draft);
      },
    );
    if (!mounted || res == null || !res.ok) return;
    _maybeClose();
  }

  String _expiryLabel(int expiresAtMs) {
    final remainingMs = expiresAtMs - DateTime.now().millisecondsSinceEpoch;
    if (remainingMs <= 0) return '已超时';
    final minutes = (remainingMs / 60000).ceil();
    if (minutes <= 1) return '不足 1 分钟';
    if (minutes < 60) return '剩余 $minutes 分钟';
    final hours = minutes ~/ 60;
    final remMin = minutes % 60;
    return remMin == 0 ? '剩余 ${hours}h' : '剩余 ${hours}h ${remMin}m';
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
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: _SegmentedToggle(
                selectedIndex: _tabIndex,
                labels: [
                  '待拍板 (${widget.pendingDecisions.length})',
                  '已归档 (${widget.history.length})',
                ],
                onChanged: (idx) => setState(() => _tabIndex = idx),
              ),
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

  Widget _buildActiveAgentsSection() {
    if (widget.activeAgents.isEmpty) return const SizedBox.shrink();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: FrostedSurface(
        key: const ValueKey('inbox_active_agents_card'),
        borderRadius: 22,
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
        opacity: 0.9,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: DirectionATokens.warmAmber,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '正在伴工的 Agent (${widget.activeAgents.length})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.graphiteInk,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < widget.activeAgents.length; i++) ...[
              if (i > 0)
                const Divider(color: DirectionATokens.subtleLine, height: 12),
              Builder(
                builder: (context) {
                  final agent = widget.activeAgents[i];
                  final elapsedMin = agent.startedAt > 0
                      ? ((nowMs - agent.startedAt) ~/ 60000).clamp(0, 999)
                      : 0;
                  final elapsedLabel =
                      elapsedMin <= 0 ? '刚刚启动' : '伴工 $elapsedMin 分钟';
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              agent.source,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.graphiteInk,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              agent.taskSummary?.trim().isNotEmpty == true
                                  ? agent.taskSummary!
                                  : '正在安静执行任务',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: DirectionATokens.mutedStone,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        elapsedLabel,
                        style: const TextStyle(
                          fontSize: 11,
                          color: DirectionATokens.warmAmber,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPendingList(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildActiveAgentsSection(),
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
        useBackdropBlur: false,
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
                      const SizedBox(width: 6),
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
                const SizedBox(width: 6),
                Flexible(
                  flex: 0,
                  child: Text(
                    _expiryLabel(decision.expiresAt),
                    key: ValueKey('decision_expiry_${decision.decisionId}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: DirectionATokens.mutedStone,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  flex: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: riskColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      _riskLabel(decision.riskLevel),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: riskColor,
                      ),
                    ),
                  ),
                ),
                if (widget.onDismiss != null) ...[
                  const SizedBox(width: 4),
                  GestureDetector(
                    key: ValueKey('decision_dismiss_${decision.decisionId}'),
                    onTap: () => widget.onDismiss?.call(decision),
                    behavior: HitTestBehavior.opaque,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: DirectionATokens.mutedStone,
                      ),
                    ),
                  ),
                ],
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
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    key: ValueKey(
                      'decision_note_toggle_${decision.decisionId}',
                    ),
                    onTap: () => setState(() {
                      _noteExpanded[decision.decisionId] =
                          !(_noteExpanded[decision.decisionId] ?? false);
                    }),
                    child: Text(
                      (_noteExpanded[decision.decisionId] ?? false)
                          ? '收起附注'
                          : '+ 附注一句给 Agent（可选）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: DirectionATokens.mutedStone,
                      ),
                    ),
                  ),
                ),
                if (widget.onApproveAndWhitelist != null &&
                    isDecisionEligibleForWhitelist(decision)) ...[
                  const SizedBox(width: 10),
                  GestureDetector(
                    key: ValueKey('decision_whitelist_${decision.decisionId}'),
                    onTap: () => _openApproveAndWhitelist(decision),
                    child: const Text(
                      '批准并加白',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: DirectionATokens.warmAmber,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (_noteExpanded[decision.decisionId] ?? false) ...[
              const SizedBox(height: 8),
              TextField(
                key: ValueKey('decision_note_input_${decision.decisionId}'),
                controller: _controllerForNote(decision.decisionId),
                maxLines: 2,
                minLines: 1,
                maxLength: 120,
                decoration: InputDecoration(
                  hintText: '补充要求或拒绝原因，将随回执同步回传…',
                  hintStyle: const TextStyle(
                    fontSize: 12,
                    color: DirectionATokens.mutedStone,
                  ),
                  counterText: '',
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(
                      color: DirectionATokens.subtleLine,
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(
                      color: DirectionATokens.subtleLine,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final preset in _quickNotes)
                    GestureDetector(
                      key: ValueKey(
                        'decision_quick_note_${decision.decisionId}_$preset',
                      ),
                      onTap: () {
                        final ctrl = _controllerForNote(decision.decisionId);
                        ctrl.text = preset;
                        ctrl.selection = TextSelection.collapsed(
                          offset: preset.length,
                        );
                        setState(() {});
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmMist.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: DirectionATokens.subtleLine),
                        ),
                        child: Text(
                          preset,
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: DirectionATokens.charcoalSub,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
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
            if (decision.kind == DecisionKind.choice &&
                decision.options != null &&
                decision.options!.isNotEmpty)
              _buildChoiceOptions(decision)
            else ...[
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
                              voiceNote: _trimmedNoteFor(decision.decisionId),
                              resolvedFrom: widget.resolvedFromSource,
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
                                      voiceNote:
                                          _trimmedNoteFor(decision.decisionId),
                                      resolvedFrom: widget.resolvedFromSource,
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
                                    voiceNote:
                                        _trimmedNoteFor(decision.decisionId),
                                    resolvedFrom: widget.resolvedFromSource,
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
        final hold = decision.riskLevel == DecisionRiskLevel.high ||
            decision.riskLevel == DecisionRiskLevel.critical;
        final locked = decision.riskLevel == DecisionRiskLevel.critical &&
            !(_criticalUnlocked[decision.decisionId] ?? false);
        void select() {
          if (locked) return;
          widget.onResolve(
            decision,
            DecisionResolution(
              decisionId: decision.decisionId,
              outcome: 'selected',
              selectedOptionId: opt.id,
              voiceNote: _trimmedNoteFor(decision.decisionId),
              resolvedFrom: widget.resolvedFromSource,
              resolvedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
          _maybeClose();
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: hold ? null : select,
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
                  if (hold) ...[
                    const SizedBox(height: 8),
                    IgnorePointer(
                      ignoring: locked,
                      child: Opacity(
                        opacity: locked ? 0.4 : 1,
                        child: HoldToConfirmButton(
                          key: ValueKey((decision.decisionId, opt.id)),
                          label: '长按 1s 选定此方案',
                          onConfirmed: select,
                        ),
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

    const filters = [
      ('all', '全部'),
      ('approved', '已批准'),
      ('denied', '已拒绝'),
      ('selected', '已选方案'),
    ];
    final filtered = _historyFilter == 'all'
        ? widget.history
        : widget.history.where((e) => e.outcome == _historyFilter).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            key: const ValueKey('inbox_history_filters'),
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final (code, label) in filters)
                GestureDetector(
                  key: ValueKey('inbox_history_filter_$code'),
                  onTap: () => setState(() => _historyFilter = code),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: _historyFilter == code
                          ? DirectionATokens.warmAmberSoft
                          : Colors.white.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: _historyFilter == code
                            ? DirectionATokens.warmAmber.withValues(alpha: 0.48)
                            : DirectionATokens.subtleLine,
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: _historyFilter == code
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: _historyFilter == code
                            ? DirectionATokens.warmAmber
                            : DirectionATokens.charcoalSub,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text(
                '该筛选下暂无归档记录',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          ...filtered.map((item) {
        final outcomeText = switch (item.outcome) {
          'pending' => '待回传',
          'invalid' => '回执失效',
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
            useBackdropBlur: false,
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
                        [
                          item.decision.source,
                          outcomeText,
                          if (item.sourceDeviceLabel.isNotEmpty)
                            item.sourceDeviceLabel,
                        ].join(' · '),
                        style: const TextStyle(
                          fontSize: 12,
                          color: DirectionATokens.mutedStone,
                        ),
                      ),
                      if (item.voiceNote != null &&
                          item.voiceNote!.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          '附注：${item.voiceNote!.trim()}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.charcoalSub,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (const {'approved', 'denied', 'selected'}.contains(item.outcome)) ...[
                  const SizedBox(width: 10),
                  const GlazeCoinAmount(
                    label: '+20 金币',
                    iconSize: 13,
                    spacing: 4,
                    textStyle: TextStyle(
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
        );
      }),
      ],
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
