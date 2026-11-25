import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import {
  BridgeStore,
  CloudWhisperSttProvider,
  MacTtsSpeaker,
  MlxWhisperSttProvider,
  PocketPetMcpServer,
  VoiceIntentRouter,
  classifyClaudeToolRisk,
  createBridgeServer,
  createStoreMcpBackend,
  handleClaudeCodeHook,
  loadOrCreateBridgeConfig,
  type BridgeServerHandle,
} from '../src/index.js';

function createConfig() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-m3-test-'));
  const config = loadOrCreateBridgeConfig({
    host: '127.0.0.1',
    port: 0,
    configFilePath: path.join(tmpDir, 'bridge-config.json'),
    persistToDisk: false,
  });
  return { config, tmpDir };
}

describe('Claude Code Hooks、内置轻量 MCP Server 与双路语音意图分流', () => {
  const handles: BridgeServerHandle[] = [];
  const tempDirs: string[] = [];

  afterEach(async () => {
    while (handles.length > 0) {
      await handles.pop()!.stop();
    }
    while (tempDirs.length > 0) {
      fs.rmSync(tempDirs.pop()!, { recursive: true, force: true });
    }
  });

  it('Claude Code Hook 自动识别只读放行、高危/极高危审批与 Stop 伴工金币结算', async () => {
    const { config, tmpDir } = createConfig();
    tempDirs.push(tmpDir);
    const store = new BridgeStore(config);

    // 1. 只读工具自动放行
    expect(classifyClaudeToolRisk('Read', { file_path: 'README.md' }).requiresApproval).toBe(false);
    expect(
      classifyClaudeToolRisk('Bash', { command: 'rm -rf /tmp/build' }).riskLevel,
    ).toBe('critical');
    expect(
      classifyClaudeToolRisk('Bash', { command: 'git push origin main' }).riskLevel,
    ).toBe('high');

    const readOutcome = await handleClaudeCodeHook(store, {
      hook_event_name: 'PreToolUse',
      session_id: 'sess-1',
      tool_name: 'Read',
      tool_input: { file_path: 'docs/PRD.md' },
    });
    expect(readOutcome.hookSpecificOutput?.permissionDecision).toBe('allow');

    // 2. 高危 Bash 推送挂起等待移动端拒绝
    const hookPromise = handleClaudeCodeHook(
      store,
      {
        hook_event_name: 'PreToolUse',
        session_id: 'sess-1',
        tool_name: 'Bash',
        tool_input: { command: 'git push origin main' },
      },
      { waitTimeoutMs: 3_000 },
    );

    const pending = store.listPendingDecisions();
    expect(pending).toHaveLength(1);
    expect(pending[0]!.riskLevel).toBe('high');

    store.resolveDecision({
      decisionId: pending[0]!.decisionId,
      outcome: 'denied',
      voiceNote: '先补单测再推',
      resolvedFrom: 'mobile_app',
      resolvedAt: Date.now(),
    });

    const denyOutcome = await hookPromise;
    expect(denyOutcome.hookSpecificOutput?.permissionDecision).toBe('deny');
    expect(denyOutcome.hookSpecificOutput?.permissionDecisionReason).toContain('先补单测再推');

    // 3. Stop 事件清理活跃 Agent 并累加伴工金币
    const coinsBeforeStop = store.getAgentBridgeStatus().earnedCoinsThisSession;
    await handleClaudeCodeHook(store, {
      hook_event_name: 'Stop',
      session_id: 'sess-1',
    });
    const statusAfterStop = store.getAgentBridgeStatus();
    expect(statusAfterStop.activeCount).toBe(0);
    expect(statusAfterStop.earnedCoinsThisSession).toBeGreaterThan(coinsBeforeStop);
  });

  it('内置轻量 MCP Server 支持 initialize / tools/list / report_agent_status / request_human_decision', async () => {
    const { config, tmpDir } = createConfig();
    tempDirs.push(tmpDir);
    const store = new BridgeStore(config);
    const mcp = new PocketPetMcpServer(createStoreMcpBackend(store));

    const initRes = await mcp.handleMessage({ jsonrpc: '2.0', id: 1, method: 'initialize' });
    expect((initRes?.result as { serverInfo: { name: string } }).serverInfo.name).toBe(
      'pocket-pet-mac-bridge',
    );

    const listRes = await mcp.handleMessage({ jsonrpc: '2.0', id: 2, method: 'tools/list' });
    const tools = (listRes?.result as { tools: Array<{ name: string }> }).tools.map((t) => t.name);
    expect(tools).toEqual([
      'report_agent_status',
      'request_human_decision',
      'list_pending_decisions',
      'get_decision_status',
      'dismiss_decision',
    ]);

    await mcp.handleMessage({
      jsonrpc: '2.0',
      id: 3,
      method: 'tools/call',
      params: {
        name: 'report_agent_status',
        arguments: {
          agentId: 'codex-1',
          source: 'Codex',
          state: 'working',
          taskSummary: '正在构建 M3 桥接服务',
        },
      },
    });
    expect(store.getAgentBridgeStatus().activeCount).toBe(1);

    // 并发触发人类决策请求并在另一侧拍板
    const callPromise = mcp.handleMessage({
      jsonrpc: '2.0',
      id: 4,
      method: 'tools/call',
      params: {
        name: 'request_human_decision',
        arguments: {
          source: 'T3 Code',
          title: '选择语音默认模式',
          summary: '请决定办公场景默认静音策略',
          riskLevel: 'low',
          options: [
            { id: 'silent', label: '静音仅字幕', recommended: true },
            { id: 'voice', label: '外放语音播报' },
          ],
          waitTimeoutMs: 3_000,
        },
      },
    });

    const pending = store.listPendingDecisions();
    expect(pending).toHaveLength(1);
    store.resolveDecision({
      decisionId: pending[0]!.decisionId,
      outcome: 'selected',
      selectedOptionId: 'silent',
      resolvedFrom: 'rearscreen',
      resolvedAt: Date.now(),
    });

    const callRes = await callPromise;
    const structured = (
      callRes?.result as {
        structuredContent: { resolved: boolean; resolution: { selectedOptionId: string } };
      }
    ).structuredContent;
    expect(structured.resolved).toBe(true);
    expect(structured.resolution.selectedOptionId).toBe('silent');
  });

  it('语音意图分流严格守住高危不绕过红线，支持 OpenAI 兼容 Structured Outputs 与可插拔 STT/TTS', async () => {
    const { config, tmpDir } = createConfig();
    tempDirs.push(tmpDir);

    // 1. 规则兜底：高危任务口述「同意执行」必须被降级为 note，不得静默批准
    const router = new VoiceIntentRouter(config.llm);
    const highRiskDecision = {
      decisionId: 'dec-high-1',
      source: 'Codex',
      kind: 'approval' as const,
      riskLevel: 'high' as const,
      title: '推送 main 分支？',
      summary: '高危操作测试',
      createdAt: Date.now(),
      expiresAt: Date.now() + 60_000,
    };
    const blockedIntent = await router.route({
      utterance: '同意执行，直接推进',
      pendingDecisions: [highRiskDecision],
    });
    expect(blockedIntent.intent).toBe('decision');
    if (blockedIntent.intent === 'decision') {
      expect(blockedIntent.action).toBe('note');
      expect(blockedIntent.blockedByRiskPolicy).toBe(true);
    }

    // 2. 无待办时自动分流为养宠照料指令
    const petIntent = await router.route({
      utterance: '给糯米喂点吃的',
      pendingDecisions: [],
    });
    expect(petIntent).toMatchObject({ intent: 'pet', action: 'feed' });

    // 3. Mock OpenAI 兼容 LLM Structured Outputs
    const llmRouter = new VoiceIntentRouter(
      { ...config.llm, apiKey: 'test-key-not-real' },
      async () =>
        new Response(
          JSON.stringify({
            choices: [
              {
                message: {
                  content: JSON.stringify({
                    intent: 'pet',
                    action: 'work',
                    decisionId: null,
                    optionId: null,
                    note: null,
                    replyText: '糯米这就去咖啡馆打工啦。',
                  }),
                },
              },
            ],
          }),
          { status: 200, headers: { 'Content-Type': 'application/json' } },
        ),
    );
    const llmResult = await llmRouter.route({ utterance: '让它赚点零花钱', pendingDecisions: [] });
    expect(llmResult).toEqual({
      intent: 'pet',
      action: 'work',
      replyText: '糯米这就去咖啡馆打工啦。',
    });

    // 4. 可插拔 STT：Cloud Whisper API & Mac 本地 mlx-whisper
    const cloudStt = new CloudWhisperSttProvider(
      { ...config.stt, cloudApiKey: 'test-stt-key' },
      async () =>
        new Response(JSON.stringify({ text: '  同意执行当前测试  ' }), {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        }),
    );
    const cloudRes = await cloudStt.transcribe({ audioBuffer: Buffer.from('fake-wav') });
    expect(cloudRes.provider).toBe('cloud');
    expect(cloudRes.text).toBe('同意执行当前测试');

    const mlxStt = new MlxWhisperSttProvider(config.stt, async () => ({
      stdout: '帮我清理一下客厅\n',
      stderr: '',
    }));
    const mlxRes = await mlxStt.transcribe({ audioBuffer: Buffer.from('fake-wav') });
    expect(mlxRes.provider).toBe('mlx_whisper');
    expect(mlxRes.text).toBe('帮我清理一下客厅');

    // 5. 办公静音仅字幕默认禁止外放 TTS；显式关闭静音且开启 TTS 时才播报
    const spokenLogs: string[] = [];
    const speaker = new MacTtsSpeaker(config.voice, (_voice, text) => spokenLogs.push(text));
    expect(speaker.speakIfAllowed('默认静音不应外放')).toBe(false);
    expect(spokenLogs).toHaveLength(0);

    config.voice.silentSubtitleOnly = false;
    config.voice.ttsEnabled = true;
    expect(speaker.speakIfAllowed('现在允许轻声播报')).toBe(true);
    expect(spokenLogs).toEqual(['现在允许轻声播报']);

    // 6. 端到端 HTTP 语音接口 + 配置切换（cloud <-> mlx_whisper）
    config.voice.silentSubtitleOnly = true;
    config.voice.ttsEnabled = false;
    const handle = createBridgeServer({ config, sttProvider: cloudStt, ttsSpeaker: speaker });
    handles.push(handle);
    const { port } = await handle.start();
    const baseUrl = `http://127.0.0.1:${port}`;
    const headers = {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${config.bearerToken}`,
    };

    const lowDec = handle.store.createDecision({
      source: 'Claude Code',
      title: '运行单测',
      summary: '验证低风险语音自动审批',
      riskLevel: 'low',
    });

    const voiceRes = await fetch(`${baseUrl}/v1/voice/utterance`, {
      method: 'POST',
      headers,
      body: JSON.stringify({
        audioBase64: Buffer.from('fake-wav').toString('base64'),
        mimeType: 'audio/wav',
        route: 'mac_mic',
      }),
    });
    expect(voiceRes.status).toBe(200);
    const voiceJson = (await voiceRes.json()) as {
      transcript: string;
      sttProvider: string;
      ttsSpoken: boolean;
      intent: { intent: string; action: string };
    };
    expect(voiceJson.transcript).toBe('同意执行当前测试');
    expect(voiceJson.sttProvider).toBe('cloud');
    expect(voiceJson.ttsSpoken).toBe(false);
    expect(voiceJson.intent).toMatchObject({ intent: 'decision', action: 'approve' });
    expect(handle.store.getDecision(lowDec.decisionId).status).toBe('resolved');

    const patchRes = await fetch(`${baseUrl}/v1/voice/config`, {
      method: 'PATCH',
      headers,
      body: JSON.stringify({ sttProvider: 'mlx_whisper', silentSubtitleOnly: true }),
    });
    expect(patchRes.status).toBe(200);
    const patchJson = (await patchRes.json()) as { voiceConfig: { sttProvider: string } };
    expect(patchJson.voiceConfig.sttProvider).toBe('mlx_whisper');
  });
});
