import '../protocol/models.dart';
import 'mac_bridge_client.dart';

/// 移动端离线中文语音意图路由器（与 apps/mac-bridge/src/voice/intentRouter.ts 保持关键词与高危红线一致）
abstract final class LocalVoiceIntentRouter {
  static VoiceIntentOutcome route({
    required String utterance,
    required List<PendingDecision> pendingDecisions,
    String petName = '釉丸',
  }) {
    final text = utterance.trim();
    final lower = text.toLowerCase();
    if (text.isEmpty) {
      return const VoiceIntentOutcome(
        intent: 'pet',
        action: 'chat',
        replyText: '没有听清内容，再说一次吧。',
        transcript: '',
      );
    }

    if (RegExp(r'喂|吃点|吃饭|正餐').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'feed',
        replyText: '好的，这就给$petName准备一顿热饭。',
        transcript: text,
      );
    }
    if (RegExp(r'零食|点心|加餐').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'snack',
        replyText: '给$petName递上一颗小零食。',
        transcript: text,
      );
    }
    if (RegExp(r'清理|打扫|洗澡|干净').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'clean',
        replyText: '已经帮$petName收拾干净啦。',
        transcript: text,
      );
    }
    if (RegExp(r'吃药|用药|看病|治病').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'medicine',
        replyText: '已为$petName轻声服药休息。',
        transcript: text,
      );
    }
    if (RegExp(r'打工|赚钱|去上班').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'work',
        replyText: '已安排$petName开始 2 小时安静打工。',
        transcript: text,
      );
    }
    if (RegExp(r'学习|看书').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'study',
        replyText: '已安排$petName开始安静学习。',
        transcript: text,
      );
    }
    if (RegExp(r'出游|旅行|散步').hasMatch(text) || lower.contains('travel')) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'travel',
        replyText: '已送$petName出门小旅行，回来带明信片。',
        transcript: text,
      );
    }

    if (pendingDecisions.isNotEmpty) {
      final top = pendingDecisions.first;
      if (RegExp(r'拒绝|取消|不要|不行|停下|中止|deny|reject|cancel')
          .hasMatch(lower)) {
        return VoiceIntentOutcome(
          intent: 'decision',
          action: top.riskLevel == DecisionRiskLevel.critical ? 'note' : 'deny',
          blockedByRiskPolicy: top.riskLevel == DecisionRiskLevel.critical,
          decisionId: top.decisionId,
          note: text,
          replyText: top.riskLevel == DecisionRiskLevel.critical
              ? '请回主屏审阅此极高危任务。'
              : '已收到拒绝请求。',
          transcript: text,
        );
      }

      final isHighOrCritical = top.riskLevel == DecisionRiskLevel.high ||
          top.riskLevel == DecisionRiskLevel.critical;

      VoiceIntentOutcome blockedByRisk(String noteText) => VoiceIntentOutcome(
            intent: 'decision',
            action: 'note',
            decisionId: top.decisionId,
            note: noteText,
            blockedByRiskPolicy: true,
            replyText: top.riskLevel == DecisionRiskLevel.critical
                ? '极高危任务禁止语音直接批准，请在信箱审阅 Diff 后确认。'
                : '高危任务禁止语音直接批准，请在信箱长按 1 秒确认。',
            transcript: noteText,
          );

      if (top.kind == DecisionKind.choice &&
          top.options != null &&
          top.options!.isNotEmpty) {
        final matched = _matchChoiceOption(text, top.options!);
        if (matched != null) {
          if (isHighOrCritical) return blockedByRisk(text);
          return VoiceIntentOutcome(
            intent: 'decision',
            action: 'select',
            decisionId: top.decisionId,
            optionId: matched.id,
            note: text,
            replyText: '正在确认「${matched.label}」。',
            transcript: text,
          );
        }
      }

      if (RegExp(r'同意|批准|可以|通过|确认|继续|推进|执行|ok|yes|approve')
          .hasMatch(lower)) {
        // 高危与极高危严禁口述静默批准或静默选定
        if (isHighOrCritical) return blockedByRisk(text);

        if (top.kind == DecisionKind.choice &&
            top.options != null &&
            top.options!.isNotEmpty) {
          final preferred = top.options!.firstWhere(
            (o) => o.recommended ?? false,
            orElse: () => top.options!.first,
          );
          return VoiceIntentOutcome(
            intent: 'decision',
            action: 'select',
            decisionId: top.decisionId,
            optionId: preferred.id,
            note: text,
            replyText: '正在确认「${preferred.label}」。',
            transcript: text,
          );
        }

        return VoiceIntentOutcome(
          intent: 'decision',
          action: 'approve',
          decisionId: top.decisionId,
          note: text,
          replyText: '正在确认「${top.title}」。',
          transcript: text,
        );
      }

      return VoiceIntentOutcome(
        intent: 'decision',
        action: 'note',
        decisionId: top.decisionId,
        note: text,
        replyText: '已将你的口述意见附注到当前待办。',
        transcript: text,
      );
    }

    return VoiceIntentOutcome(
      intent: 'pet',
      action: 'chat',
      replyText: '$petName正安静陪着你。',
      transcript: text,
    );
  }

  /// 按序号、推荐标记或文案精确匹配多选方案（与 mac-bridge intentRouter 规则一致）
  static DecisionOption? _matchChoiceOption(
    String utterance,
    List<DecisionOption> options,
  ) {
    if (RegExp(r'第一个|第1个|方案一|方案1|选一|选1').hasMatch(utterance) &&
        options.isNotEmpty) {
      return options[0];
    }
    if (RegExp(r'第二个|第2个|方案二|方案2|选二|选2').hasMatch(utterance) &&
        options.length > 1) {
      return options[1];
    }
    if (RegExp(r'第三个|第3个|方案三|方案3|选三|选3').hasMatch(utterance) &&
        options.length > 2) {
      return options[2];
    }
    if (RegExp(r'推荐|默认').hasMatch(utterance)) {
      return options.firstWhere(
        (o) => o.recommended ?? false,
        orElse: () => options.first,
      );
    }
    for (final opt in options) {
      if (opt.label.isNotEmpty && utterance.contains(opt.label)) {
        return opt;
      }
    }
    return null;
  }
}
