import type { PendingDecision } from '@pocket-pet/protocol';
import { isLlmConfigReady } from '../config.js';
import type { LlmProviderConfig, VoiceIntentResult } from '../types.js';

/** 语音意图分流上下文 */
export interface VoiceRoutingContext {
  utterance: string;
  pendingDecisions: PendingDecision[];
  petName?: string;
}

/** OpenAI 兼容 Structured Outputs JSON Schema */
const VOICE_INTENT_JSON_SCHEMA = {
  name: 'pocket_pet_voice_intent',
  strict: true,
  schema: {
    type: 'object',
    additionalProperties: false,
    properties: {
      intent: { type: 'string', enum: ['decision', 'pet'] },
      action: { type: 'string' },
      decisionId: { type: ['string', 'null'] },
      optionId: { type: ['string', 'null'] },
      note: { type: ['string', 'null'] },
      replyText: { type: 'string' },
    },
    required: ['intent', 'action', 'decisionId', 'optionId', 'note', 'replyText'],
  },
};

/**
 * 语音意图分流器：
 * - 若配置了 OpenAI 兼容 LLM API Key，优先调用 Structured Outputs 完成语义理解；
 * - 若离线、未配 Key 或上游异常，自动平滑回落至确定性中文规则分流器；
 * - 始终执行高危/极高危安全守卫：禁止语音绕过 high/critical 确认红线。
 */
export class VoiceIntentRouter {
  constructor(
    private readonly config: LlmProviderConfig,
    private readonly fetchImpl: typeof fetch = fetch,
    private readonly onFallback?: (reason: string) => void,
  ) {}

  async route(ctx: VoiceRoutingContext): Promise<VoiceIntentResult> {
    const cleaned = ctx.utterance.trim();
    if (!cleaned) {
      return {
        intent: 'pet',
        action: 'chat',
        replyText: '没有听清内容，再说一次吧。',
      };
    }

    let rawResult: VoiceIntentResult | null = null;
    if (isLlmConfigReady(this.config)) {
      let fallbackReported = false;
      rawResult = await this.tryOpenAiCompatibleRouting(cleaned, ctx).catch((err) => {
        fallbackReported = true;
        this.onFallback?.(err instanceof Error ? err.message : String(err));
        return null;
      });
      if (!rawResult && !fallbackReported) {
        this.onFallback?.('LLM 返回空或非预期格式，已回落本地规则');
      }
    }

    const result = rawResult ?? routeByDeterministicRules(cleaned, ctx);
    return enforceDecisionRiskPolicy(result, ctx.pendingDecisions);
  }

  private async tryOpenAiCompatibleRouting(
    utterance: string,
    ctx: VoiceRoutingContext,
  ): Promise<VoiceIntentResult | null> {
    const topDecision = ctx.pendingDecisions[0];
    const systemPrompt = [
      `你是桌面陪伴宠物「${ctx.petName ?? '糯米'}」的意图分流器。`,
      '请把用户口述内容分流为两类之一，并严格返回合法 JSON 对象（字段：intent, action, decisionId, optionId, note, replyText）：',
      '1) 当存在 pendingDecisions 且用户在回应当前任务时，返回 intent="decision"，action 取 approve/deny/select/note 之一；',
      '2) 否则返回 intent="pet"，action 取 feed/snack/clean/medicine/work/study/travel/chat 之一。',
      'replyText 必须简洁温润（不超过 36 个汉字），禁止编造不存在的 optionId。',
    ].join('\n');

    const userPrompt = JSON.stringify({
      utterance,
      topDecision: topDecision
        ? {
            decisionId: topDecision.decisionId,
            title: topDecision.title,
            kind: topDecision.kind,
            riskLevel: topDecision.riskLevel,
            options: topDecision.options?.map((o) => ({ id: o.id, label: o.label })),
          }
        : null,
    });

    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
    };
    const apiKey = this.config.apiKey?.trim();
    if (apiKey) {
      headers.Authorization = `Bearer ${apiKey}`;
    }

    const basePayload = {
      model: this.config.model,
      temperature: 0.1,
      messages: [
        { role: 'system', content: systemPrompt },
        { role: 'user', content: userPrompt },
      ],
    };

    let response = await this.fetchImpl(`${this.config.baseUrl}/chat/completions`, {
      method: 'POST',
      headers,
      body: JSON.stringify({
        ...basePayload,
        response_format: {
          type: 'json_schema',
          json_schema: VOICE_INTENT_JSON_SCHEMA,
        },
      }),
      signal: AbortSignal.timeout(this.config.timeoutMs),
    });

    // 兼容 DeepSeek / Ollama / 部分中转站不支持 strict json_schema 的情况，回退普通 JSON 对话格式
    if (response.status === 400 || response.status === 422) {
      response = await this.fetchImpl(`${this.config.baseUrl}/chat/completions`, {
        method: 'POST',
        headers,
        body: JSON.stringify(basePayload),
        signal: AbortSignal.timeout(this.config.timeoutMs),
      });
    }

    if (!response.ok) return null;
    const data = (await response.json()) as {
      choices?: Array<{ message?: { content?: string } }>;
    };
    const content = data.choices?.[0]?.message?.content;
    if (!content) return null;
    return parseStructuredIntent(content, ctx.pendingDecisions);
  }
}

/** 从模型输出中提取纯 JSON 片段（自动剥离 markdown 代码块围栏） */
function extractJsonObject(raw: string): string {
  const trimmed = raw.trim();
  const fenced = trimmed.match(/```(?:json)?\s*([\s\S]*?)```/i);
  if (fenced && fenced[1]) {
    return fenced[1].trim();
  }
  const firstBrace = trimmed.indexOf('{');
  const lastBrace = trimmed.lastIndexOf('}');
  if (firstBrace >= 0 && lastBrace > firstBrace) {
    return trimmed.slice(firstBrace, lastBrace + 1);
  }
  return trimmed;
}

/** 校验并规范化 LLM 输出的结构化 JSON */
function parseStructuredIntent(
  rawJson: string,
  pendingDecisions: PendingDecision[],
): VoiceIntentResult | null {
  try {
    const parsed = JSON.parse(extractJsonObject(rawJson)) as Record<string, unknown>;
    const replyText =
      typeof parsed.replyText === 'string' && parsed.replyText.trim()
        ? parsed.replyText.trim()
        : '收到，已经为你处理。';

    if (parsed.intent === 'decision' && pendingDecisions.length > 0) {
      const target =
        pendingDecisions.find((d) => d.decisionId === parsed.decisionId) ?? pendingDecisions[0]!;
      const action = parsed.action;
      if (action === 'approve' || action === 'deny' || action === 'select' || action === 'note') {
        const optionId =
          typeof parsed.optionId === 'string' &&
          target.options?.some((o) => o.id === parsed.optionId)
            ? parsed.optionId
            : undefined;
        return {
          intent: 'decision',
          action: action === 'select' && !optionId ? 'note' : action,
          decisionId: target.decisionId,
          ...(optionId ? { optionId } : {}),
          ...(typeof parsed.note === 'string' && parsed.note.trim() ? { note: parsed.note.trim() } : {}),
          replyText,
        };
      }
    }

    const petActions = new Set([
      'feed',
      'snack',
      'clean',
      'medicine',
      'work',
      'study',
      'travel',
      'chat',
    ]);
    const petAction =
      typeof parsed.action === 'string' && petActions.has(parsed.action)
        ? (parsed.action as Extract<VoiceIntentResult, { intent: 'pet' }>['action'])
        : 'chat';

    return {
      intent: 'pet',
      action: petAction,
      replyText,
    };
  } catch {
    return null;
  }
}

/** 零配置 / 离线场景下的确定性中文规则分流器 */
export function routeByDeterministicRules(
  utterance: string,
  ctx: VoiceRoutingContext,
): VoiceIntentResult {
  const lower = utterance.toLowerCase();
  const petName = ctx.petName ?? '糯米';

  // 先识别明确的养宠照料口令，避免有待办时想喂食却被误判为决策附注
  const careMatch = matchPetCareCommand(utterance, lower, petName);
  if (careMatch) {
    return careMatch;
  }

  const topDecision = ctx.pendingDecisions[0];
  if (topDecision) {
    return routeDecisionUtterance(utterance, lower, topDecision);
  }

  return {
    intent: 'pet',
    action: 'chat',
    replyText: `${petName}听到了：「${utterance.slice(0, 18)}${utterance.length > 18 ? '…' : ''}」，正安静陪着你。`,
  };
}

function matchPetCareCommand(
  utterance: string,
  lower: string,
  petName: string,
): VoiceIntentResult | null {
  if (/喂|吃点|吃饭|正餐|加餐/.test(utterance)) {
    return { intent: 'pet', action: 'feed', replyText: `好的，这就给${petName}准备一顿热饭。` };
  }
  if (/零食|点心/.test(utterance)) {
    return { intent: 'pet', action: 'snack', replyText: `给${petName}递上一颗小零食。` };
  }
  if (/清理|打扫|洗澡|干净/.test(utterance)) {
    return { intent: 'pet', action: 'clean', replyText: `客厅已经帮${petName}收拾干净啦。` };
  }
  if (/吃药|用药|看病|治病/.test(utterance)) {
    return { intent: 'pet', action: 'medicine', replyText: `已为${petName}轻声服药休息。` };
  }
  if (/打工|赚钱|去上班/.test(utterance)) {
    return { intent: 'pet', action: 'work', replyText: `已安排${petName}开始 2 小时安静打工。` };
  }
  if (/学习|看书/.test(utterance)) {
    return { intent: 'pet', action: 'study', replyText: `已安排${petName}开始安静学习。` };
  }
  if (/出游|旅行|散步/.test(utterance) || lower.includes('travel')) {
    return { intent: 'pet', action: 'travel', replyText: `已送${petName}出门小旅行，回来带明信片。` };
  }
  return null;
}

function routeDecisionUtterance(
  utterance: string,
  lower: string,
  decision: PendingDecision,
): VoiceIntentResult {
  if (/(拒绝|取消|不要|不行|停下|中止|deny|reject|cancel)/.test(lower)) {
    return {
      intent: 'decision',
      action: 'deny',
      decisionId: decision.decisionId,
      note: utterance,
      replyText: `已拒绝「${decision.title}」并同步回传电脑端。`,
    };
  }

  if (decision.kind === 'choice' && decision.options && decision.options.length > 0) {
    const matched = matchChoiceOption(utterance, decision);
    if (matched) {
      return {
        intent: 'decision',
        action: 'select',
        decisionId: decision.decisionId,
        optionId: matched.id,
        note: utterance,
        replyText: `已为你选定「${matched.label}」。`,
      };
    }
  }

  if (/(同意|批准|可以|通过|确认|继续|推进|执行|ok|yes|approve)/.test(lower)) {
    if (decision.kind === 'choice' && decision.options && decision.options.length > 0) {
      const recommended = decision.options.find((o) => o.recommended) ?? decision.options[0]!;
      return {
        intent: 'decision',
        action: 'select',
        decisionId: decision.decisionId,
        optionId: recommended.id,
        note: utterance,
        replyText: `已按推荐选定「${recommended.label}」。`,
      };
    }
    return {
      intent: 'decision',
      action: 'approve',
      decisionId: decision.decisionId,
      note: utterance,
      replyText: `已批准「${decision.title}」并通知电脑端继续。`,
    };
  }

  return {
    intent: 'decision',
    action: 'note',
    decisionId: decision.decisionId,
    note: utterance,
    replyText: '已将你的口述意见附注到当前待拍板任务。',
  };
}

function matchChoiceOption(utterance: string, decision: PendingDecision) {
  const options = decision.options ?? [];
  if (/(第一个|第1个|方案一|方案1|选一|选1)/.test(utterance)) return options[0];
  if (/(第二个|第2个|方案二|方案2|选二|选2)/.test(utterance)) return options[1];
  if (/(第三个|第3个|方案三|方案3|选三|选3)/.test(utterance)) return options[2];
  if (/(推荐|默认)/.test(utterance)) return options.find((o) => o.recommended) ?? options[0];
  return options.find((o) => utterance.includes(o.label));
}

/**
 * 安全守卫：高危（high）与极高危（critical）任务不允许通过口述直接自动批准或自动拍板多选，
 * 统一降级为附注并引导用户在主屏长按 1s 或背屏二次错位确认。
 */
function enforceDecisionRiskPolicy(
  result: VoiceIntentResult,
  pendingDecisions: PendingDecision[],
): VoiceIntentResult {
  if (
    result.intent !== 'decision' ||
    (result.action !== 'approve' && result.action !== 'select' && result.action !== 'deny')
  ) {
    return result;
  }
  const target = pendingDecisions.find((d) => d.decisionId === result.decisionId);
  if (!target) return result;

  if ((target.riskLevel === 'high' && result.action !== 'deny') || target.riskLevel === 'critical') {
    const guidance =
      target.riskLevel === 'critical'
        ? '该操作属于极高危任务，已记录语音备注，请回到主屏审阅完整 Diff 后手动确认。'
        : target.kind === 'choice'
          ? '请回主屏审阅完整选项并长按 1 秒确认。'
          : '该操作属于高危任务，已记录语音备注，请在主屏长按 1 秒或背屏二次确认批准。';
    return {
      ...result,
      action: 'note',
      blockedByRiskPolicy: true,
      replyText: guidance,
    };
  }
  return result;
}
