import 'package:flutter/material.dart';

import '../../services/mac_bridge/approval_rule_guard.dart';
import '../../services/mac_bridge/mac_bridge_models.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

/// 弹出低/中危免打扰白名单规则编辑弹窗（UI 层仅开放 low / medium 两档，严禁高危选项）
Future<BridgeApprovalRuleMutationResult?> showApprovalRuleEditorDialog(
  BuildContext context, {
  ApprovalRuleDraft? initialDraft,
  required Future<BridgeApprovalRuleMutationResult> Function(
    ApprovalRuleDraft draft,
  ) onSubmit,
  String title = '新增免打扰规则',
  String submitLabel = '添加规则',
}) {
  return showDialog<BridgeApprovalRuleMutationResult>(
    context: context,
    builder: (_) => _ApprovalRuleEditorDialog(
      initialDraft: initialDraft,
      onSubmit: onSubmit,
      title: title,
      submitLabel: submitLabel,
    ),
  );
}

class _ApprovalRuleEditorDialog extends StatefulWidget {
  const _ApprovalRuleEditorDialog({
    required this.initialDraft,
    required this.onSubmit,
    required this.title,
    required this.submitLabel,
  });

  final ApprovalRuleDraft? initialDraft;
  final Future<BridgeApprovalRuleMutationResult> Function(
    ApprovalRuleDraft draft,
  ) onSubmit;
  final String title;
  final String submitLabel;

  @override
  State<_ApprovalRuleEditorDialog> createState() =>
      _ApprovalRuleEditorDialogState();
}

class _ApprovalRuleEditorDialogState extends State<_ApprovalRuleEditorDialog> {
  late final TextEditingController _cmdCtrl;
  late final TextEditingController _labelCtrl;
  late final TextEditingController _sourceCtrl;
  late final TextEditingController _cwdCtrl;
  late String _riskLevel;
  bool _submitting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _cmdCtrl = TextEditingController(
      text: widget.initialDraft?.commandPrefix ?? '',
    );
    _labelCtrl = TextEditingController(text: widget.initialDraft?.label ?? '');
    _sourceCtrl = TextEditingController(
      text: widget.initialDraft?.source ?? '',
    );
    _cwdCtrl = TextEditingController(
      text: widget.initialDraft?.cwdPrefix ?? '',
    );
    _riskLevel = widget.initialDraft?.maxRiskLevel == 'low' ? 'low' : 'medium';
  }

  @override
  void dispose() {
    _cmdCtrl.dispose();
    _labelCtrl.dispose();
    _sourceCtrl.dispose();
    _cwdCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    if (_submitting) return;
    final draft = ApprovalRuleDraft(
      commandPrefix: _cmdCtrl.text,
      label: _labelCtrl.text,
      maxRiskLevel: _riskLevel,
      source: _sourceCtrl.text,
      cwdPrefix: _cwdCtrl.text,
    );
    final localError = validateApprovalRuleDraft(draft);
    if (localError != null) {
      setState(() => _errorText = localError);
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final res = await widget.onSubmit(draft);
    if (!mounted) return;
    if (res.ok) {
      Navigator.of(context).pop(res);
    } else {
      setState(() {
        _submitting = false;
        _errorText = res.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: DirectionATokens.canvasPorcelain,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      title: Text(
        widget.title,
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: DirectionATokens.graphiteInk,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('approval_rule_command_input'),
              controller: _cmdCtrl,
              decoration: _fieldDecoration(
                labelText: '命令前缀（必填）',
                hintText: '例如 pnpm test 或 git status',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('approval_rule_label_input'),
              controller: _labelCtrl,
              maxLength: 48,
              decoration: _fieldDecoration(
                labelText: '规则备注（可选）',
                hintText: '留空将按命令前缀自动命名',
              ).copyWith(counterText: ''),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('approval_rule_source_input'),
                    controller: _sourceCtrl,
                    decoration: _fieldDecoration(
                      labelText: '限定来源（可选）',
                      hintText: '如 Claude Code',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const ValueKey('approval_rule_cwd_input'),
                    controller: _cwdCtrl,
                    decoration: _fieldDecoration(
                      labelText: '目录前缀（可选）',
                      hintText: '/Users/me/repo',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              '最高放行风险',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: DirectionATokens.charcoalSub,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _RiskScopeChip(
                    key: const ValueKey('approval_rule_risk_low'),
                    label: '仅低危',
                    selected: _riskLevel == 'low',
                    onTap: _submitting
                        ? null
                        : () => setState(() => _riskLevel = 'low'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _RiskScopeChip(
                    key: const ValueKey('approval_rule_risk_medium'),
                    label: '中危及以下',
                    selected: _riskLevel == 'medium',
                    onTap: _submitting
                        ? null
                        : () => setState(() => _riskLevel = 'medium'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              '高危、极高危及含管道/串联符的命令始终需要手动确认。',
              style: TextStyle(
                fontSize: 11,
                color: DirectionATokens.mutedStone,
                height: 1.4,
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                key: const ValueKey('approval_rule_error_text'),
                style: const TextStyle(
                  fontSize: 11.5,
                  color: DirectionATokens.dangerCrimson,
                  height: 1.35,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed:
              _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text(
            '取消',
            style: TextStyle(color: DirectionATokens.mutedStone),
          ),
        ),
        FilledButton(
          key: const ValueKey('approval_rule_submit_btn'),
          onPressed: _submitting ? null : _handleSubmit,
          style: FilledButton.styleFrom(
            backgroundColor: DirectionATokens.graphiteInk,
            shape: const StadiumBorder(),
          ),
          child: Text(_submitting ? '提交中…' : widget.submitLabel),
        ),
      ],
    );
  }
}

InputDecoration _fieldDecoration({
  required String labelText,
  required String hintText,
}) =>
    InputDecoration(
      labelText: labelText,
      hintText: hintText,
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      labelStyle: const TextStyle(
        fontSize: 12,
        color: DirectionATokens.mutedStone,
      ),
      hintStyle: const TextStyle(
        fontSize: 12,
        color: DirectionATokens.mutedStone,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: DirectionATokens.subtleLine),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: DirectionATokens.subtleLine),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: DirectionATokens.graphiteInk),
      ),
    );

class _RiskScopeChip extends StatelessWidget {
  const _RiskScopeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? DirectionATokens.graphiteInk : Colors.white,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected
                ? DirectionATokens.graphiteInk
                : DirectionATokens.subtleLine,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : DirectionATokens.charcoalSub,
          ),
        ),
      ),
    );
  }
}

/// 设置页「低/中危白名单减噪」管理卡片（读取、启停、增删与免打扰次数透视）
class ApprovalRulesSection extends StatefulWidget {
  const ApprovalRulesSection({
    super.key,
    required this.bridgeConnected,
    required this.onFetchRules,
    this.onCreateRule,
    this.onToggleRule,
    this.onDeleteRule,
  });

  final bool bridgeConnected;
  final Future<List<BridgeApprovalRule>?> Function() onFetchRules;
  final Future<BridgeApprovalRuleMutationResult> Function(
    ApprovalRuleDraft draft,
  )? onCreateRule;
  final Future<BridgeApprovalRuleMutationResult> Function(
    String ruleId,
    bool enabled,
  )? onToggleRule;
  final Future<BridgeApprovalRuleMutationResult> Function(String ruleId)?
      onDeleteRule;

  @override
  State<ApprovalRulesSection> createState() => _ApprovalRulesSectionState();
}

class _ApprovalRulesSectionState extends State<ApprovalRulesSection> {
  List<BridgeApprovalRule>? _rules;
  bool _loading = false;
  bool _mutating = false;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    if (widget.bridgeConnected) {
      _loadRules();
    }
  }

  @override
  void didUpdateWidget(covariant ApprovalRulesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.bridgeConnected && widget.bridgeConnected) {
      _loadRules();
    } else if (oldWidget.bridgeConnected && !widget.bridgeConnected) {
      setState(() {
        _rules = null;
        _feedback = null;
      });
    }
  }

  Future<void> _loadRules() async {
    if (_loading) return;
    setState(() => _loading = true);
    final list = await widget.onFetchRules();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _rules = list;
    });
  }

  Future<void> _openCreateDialog() async {
    final creator = widget.onCreateRule;
    if (creator == null) return;
    final res = await showApprovalRuleEditorDialog(
      context,
      onSubmit: creator,
    );
    if (!mounted || res == null || !res.ok) return;
    setState(() {
      _rules = res.rules.isNotEmpty || res.rule == null
          ? res.rules
          : [res.rule!, ...?_rules];
      _feedback = '已新增规则「${res.rule?.commandPrefix ?? ''}」';
    });
  }

  Future<void> _handleToggle(BridgeApprovalRule rule, bool enabled) async {
    final toggler = widget.onToggleRule;
    if (toggler == null || _mutating) return;
    setState(() {
      _mutating = true;
      _feedback = null;
    });
    final res = await toggler(rule.id, enabled);
    if (!mounted) return;
    setState(() {
      _mutating = false;
      if (res.ok) {
        _rules = res.rules.isNotEmpty
            ? res.rules
            : _rules
                ?.map((r) => r.id == rule.id ? r.copyWith(enabled: enabled) : r)
                .toList(growable: false);
        _feedback = enabled
            ? '已启用「${rule.commandPrefix}」'
            : '已停用「${rule.commandPrefix}」';
      } else {
        _feedback = res.message;
      }
    });
  }

  Future<void> _handleDelete(BridgeApprovalRule rule) async {
    final deleter = widget.onDeleteRule;
    if (deleter == null || _mutating) return;
    setState(() {
      _mutating = true;
      _feedback = null;
    });
    final res = await deleter(rule.id);
    if (!mounted) return;
    setState(() {
      _mutating = false;
      if (res.ok) {
        _rules = res.rules;
        _feedback = '已删除规则「${rule.commandPrefix}」';
      } else {
        _feedback = res.message;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final rules = _rules ?? const <BridgeApprovalRule>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        Row(
          children: [
            const Expanded(child: SettingsGroupHeader('低/中危白名单减噪')),
            if (widget.bridgeConnected && widget.onCreateRule != null)
              TextButton(
                key: const ValueKey('approval_rules_add_btn'),
                onPressed: _mutating ? null : _openCreateDialog,
                style: TextButton.styleFrom(
                  foregroundColor: DirectionATokens.warmAmber,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  '+ 新增规则',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SettingsCard(
          key: const ValueKey('mac_bridge_approval_rules_card'),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.bridgeConnected)
                const Text(
                  '连上桌面连接器后即可管理低/中危自动放行规则；高危与极高危始终强制手动确认。',
                  style: TextStyle(
                    fontSize: 12,
                    color: DirectionATokens.mutedStone,
                    height: 1.45,
                  ),
                )
              else if (_loading && _rules == null)
                const Text(
                  '正在拉取白名单规则…',
                  style: TextStyle(
                    fontSize: 12,
                    color: DirectionATokens.mutedStone,
                  ),
                )
              else if (_rules == null)
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '暂未获取到白名单规则列表',
                        style: TextStyle(
                          fontSize: 12,
                          color: DirectionATokens.mutedStone,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _loadRules,
                      child: const Text('重试'),
                    ),
                  ],
                )
              else if (rules.isEmpty)
                const Text(
                  '暂无白名单规则；可在决策信箱点击低/中危任务的「批准并加白」，或点击右上角新增。',
                  style: TextStyle(
                    fontSize: 12,
                    color: DirectionATokens.mutedStone,
                    height: 1.45,
                  ),
                )
              else
                for (var i = 0; i < rules.length; i++) ...[
                  if (i > 0) const SettingsDivider(height: 8),
                  _buildRuleRow(rules[i]),
                ],
              if (_feedback != null) ...[
                const SizedBox(height: 8),
                Text(
                  _feedback!,
                  key: const ValueKey('approval_rules_feedback'),
                  style: const TextStyle(
                    fontSize: 11,
                    color: DirectionATokens.charcoalSub,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRuleRow(BridgeApprovalRule rule) {
    final details = <String>[
      if (rule.source != null) '来源 ${rule.source}',
      if (rule.cwdPrefix != null) '目录 ${rule.cwdPrefix}',
      '已免打扰 ${rule.hitCount} 次',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: DirectionATokens.warmMist.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        rule.commandPrefix,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.graphiteInk,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: DirectionATokens.warmAmber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        rule.riskLabel,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.warmAmber,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  details.join(' · '),
                  style: const TextStyle(
                    fontSize: 11,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            key: ValueKey('approval_rule_toggle_${rule.id}'),
            value: rule.enabled,
            activeTrackColor: DirectionATokens.warmAmber,
            onChanged: _mutating
                ? null
                : (next) => _handleToggle(rule, next),
          ),
          IconButton(
            key: ValueKey('approval_rule_delete_${rule.id}'),
            tooltip: '删除规则',
            visualDensity: VisualDensity.compact,
            onPressed: _mutating ? null : () => _handleDelete(rule),
            icon: const Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: DirectionATokens.mutedStone,
            ),
          ),
        ],
      ),
    );
  }
}
