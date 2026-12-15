import {
  ASCENSION_TIER_LABELS,
  EVOLUTION_PATH_LABELS,
  REAR_SCREEN_STYLE_LABELS,
  REAR_SCREEN_STYLE_MODES,
  type EvolutionPath,
  type PetStage,
  type PocketPetSnapshot,
} from '@pocket-pet/protocol';
import type { SimulatorBridge } from '../bridge.js';
import type { RearHapticTelemetry } from '../haptics.js';
import { parseRearPairingInput } from '../liveBridge.js';
import type {
  buildRiveInputs,
  PetFaceOverride,
  PetReactionKind,
} from '../petCanvas.js';
import type { RearPetRenderer } from '../petRenderer.js';
import { REAR_RIV_ASSET_MANIFEST } from '../rivAssetManifest.js';
import {
  getLastRearSoundTelemetry,
  isRearSoundEnabled,
  setRearSoundEnabled,
  triggerRearSound,
} from '../sound.js';
import { resolveRearStyleMode } from '../stage/styleModes.js';

const STAGE_LABELS: Record<PetStage, string> = {
  egg: '暖釉瓷蛋',
  baby: '初生雏雀',
  teen: '少年团雀',
  adult: '成年窑变',
};

const SIM_ACCESSORY_ITEMS: ReadonlyArray<{
  slot: 'head' | 'face' | 'neck';
  value: number;
  label: string;
}> = [
  { slot: 'head', value: 1, label: '钛金耳机' },
  { slot: 'head', value: 2, label: '贝雷帽' },
  { slot: 'head', value: 3, label: '渔夫帽' },
  { slot: 'head', value: 4, label: '小冠冕' },
  { slot: 'face', value: 1, label: '细框圆镜' },
  { slot: 'face', value: 2, label: '单片镜' },
  { slot: 'face', value: 3, label: '茶雾墨镜' },
  { slot: 'neck', value: 1, label: '针织围巾' },
  { slot: 'neck', value: 2, label: '琥珀坠' },
  { slot: 'neck', value: 3, label: '迷你领结' },
  { slot: 'neck', value: 4, label: '羊绒披肩' },
  { slot: 'neck', value: 5, label: '三角方巾' },
];

const SIM_EMOTE_ITEMS: ReadonlyArray<{
  id: string;
  label: string;
  reaction: PetReactionKind;
  face: PetFaceOverride;
  note: string;
}> = [
  { id: 'dance', label: '小舞步·眨眼', reaction: 'dance', face: 'wink', note: '哒哒哒~' },
  { id: 'stretch', label: '伸懒腰·哈欠', reaction: 'stretch', face: 'drowsy', note: '伸个大懒腰~' },
  { id: 'fluff', label: '抖羽毛·暖心', reaction: 'fluff', face: 'cozy', note: '蓬松暖呼呼' },
  { id: 'bow', label: '鞠躬·得意', reaction: 'bow', face: 'proud', note: '多谢款待~' },
  { id: 'peek', label: '探头·星光', reaction: 'peek', face: 'sparkle', note: '闪闪发亮!' },
  { id: 'roll', label: '打滚·晕乎', reaction: 'roll', face: 'dizzy', note: '转晕啦~' },
];

export interface SimulatorUiHooks {
  getShowCutout(): boolean;
  setShowCutout(value: boolean): void;
  getShowSafeZone(): boolean;
  setShowSafeZone(value: boolean): void;
  getAodMode(): boolean;
  setAodMode(entering: boolean, randomizeShift?: boolean): void;
  getEditMode(): boolean;
  setEditMode(entering: boolean): void;
  getForceVectorFallback(): boolean;
  toggleForceVectorFallback(): void;
  openDecision(): void;
  resetUiState(): void;
  requestRender(): void;
  getRenderer(): RearPetRenderer | null;
  getLastHaptic(): RearHapticTelemetry | null;
  isWasmSupported(): boolean;
  playEmote(reaction: PetReactionKind, face: PetFaceOverride, note: string): void;
}

export interface SimulatorSidebarController {
  isEditingInput(): boolean;
  renderSidebar(
    snapshot: PocketPetSnapshot,
    riveInputs: ReturnType<typeof buildRiveInputs>,
  ): string;
  bindSidebarEvents(sidebarMount: HTMLElement, getSnapshot: () => PocketPetSnapshot): void;
}

function escapeHtmlAttr(raw: string): string {
  return raw
    .replace(/&/g, '&amp;')
    .replace(/"/g, '&quot;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

/** 创建桌面 1:1 背屏调试控制台（仅开发环境入口加载，不进入真机单文件 bundle） */
export function createSimulatorSidebarController(
  simBridge: SimulatorBridge,
  hooks: SimulatorUiHooks,
): SimulatorSidebarController {
  let livePairDraft = '';
  let livePairFeedback = '';

  const renderLiveBridgeSection = (): string => {
    const status = simBridge.getLiveBridgeStatus();
    const stateLabel =
      status.state === 'connected'
        ? `已连线 · ${status.bridgeId ?? status.baseUrl ?? 'Mac'}`
        : status.state === 'connecting'
          ? '连接中…'
          : status.state === 'error'
            ? `异常 · ${status.error ?? '连接失败'}`
            : '未连接（纯本地模拟模式）';

    return `
      <div class="live-bridge-box">
        <div class="live-bridge-status ${status.state}">${escapeHtmlAttr(stateLabel)}</div>
        <input
          class="sim-input"
          id="livePairInput"
          type="text"
          value="${escapeHtmlAttr(livePairDraft)}"
          placeholder="粘贴 pocketpet://pair?... 或配对 JSON"
        />
        <div class="btn-grid" style="margin-top:8px">
          <button class="sim-btn ${status.state === 'connected' ? 'active' : ''}" data-sim="live-connect">
            ${status.state === 'connected' ? '重新连线' : '连线 Mac 桥接'}
          </button>
          <button class="sim-btn" data-sim="live-disconnect">断开联调</button>
        </div>
        ${livePairFeedback ? `<div class="live-bridge-hint">${escapeHtmlAttr(livePairFeedback)}</div>` : ''}
      </div>
    `;
  };

  const renderSidebar = (
    snapshot: PocketPetSnapshot,
    riveInputs: ReturnType<typeof buildRiveInputs>,
  ): string => {
    const lastHaptic = hooks.getLastHaptic();
    const renderer = hooks.getRenderer();
    const wasmSupported = hooks.isWasmSupported();

    return `
      <aside class="sim-sidebar">
        <div class="sim-section">
          <h3>画布、样式与机型预设</h3>
          <div class="btn-grid">
            ${REAR_SCREEN_STYLE_MODES.map(
              (mode) =>
                `<button class="sim-btn ${resolveRearStyleMode(snapshot.calibration.styleMode) === mode ? 'active' : ''}" data-sim="style-${mode}">${REAR_SCREEN_STYLE_LABELS[mode]}</button>`,
            ).join('')}
            <button class="sim-btn ${snapshot.calibration.preset === 'mi17pro' ? 'active' : ''}" data-sim="preset-17pro">17 Pro (904×572)</button>
            <button class="sim-btn ${snapshot.calibration.preset === 'mi17promax' ? 'active' : ''}" data-sim="preset-17promax">17 Pro Max (976×596)</button>
            <button class="sim-btn ${hooks.getShowCutout() ? 'active' : ''}" data-sim="toggle-cutout">双摄遮罩</button>
            <button class="sim-btn ${hooks.getShowSafeZone() ? 'active' : ''}" data-sim="toggle-safe">安全区标尺</button>
            <button class="sim-btn ${hooks.getAodMode() ? 'active' : ''}" data-sim="toggle-aod">AOD 息屏模式</button>
            <button class="sim-btn" data-sim="aod-shift">模拟 ±6px 防烧屏偏移</button>
            <button class="sim-btn ${hooks.getForceVectorFallback() ? 'active' : ''}" data-sim="toggle-vector-fallback">强制矢量降级</button>
            <button class="sim-btn ${isRearSoundEnabled(false) ? 'active' : ''}" data-sim="toggle-sound">窑瓷音效 · ${isRearSoundEnabled(false) ? '开' : '关'}</button>
          </div>
        </div>

        <div class="sim-section">
          <h3>离线时间戳快进（settleState）</h3>
          <div class="btn-grid">
            <button class="sim-btn" data-sim="ff-1">+1 小时</button>
            <button class="sim-btn" data-sim="ff-4">+4 小时</button>
            <button class="sim-btn" data-sim="ff-12">+12 小时</button>
            <button class="sim-btn" data-sim="ff-48">+48 小时（虚弱）</button>
          </div>
        </div>

        <div class="sim-section">
          <h3>AI 协同与决策事件注入</h3>
          <div class="btn-grid">
            <button class="sim-btn" data-sim="dec-low">普通审批（单击）</button>
            <button class="sim-btn" data-sim="dec-high">高危审批（错位二次确认）</button>
            <button class="sim-btn" data-sim="dec-critical">极高危（拦截）</button>
            <button class="sim-btn" data-sim="dec-choice">多选决策（3 选 1）</button>
            <button class="sim-btn ${snapshot.agentBridge.activeCount > 0 ? 'active' : ''}" data-sim="toggle-agent">切换伴工态</button>
            <button class="sim-btn ${hooks.getEditMode() ? 'active' : ''}" data-sim="toggle-edit">模拟壁纸编辑态</button>
            <button class="sim-btn" data-sim="work-completed">任务完成</button>
            <button class="sim-btn" data-sim="work-error">任务失败</button>
            <button class="sim-btn" data-sim="auto-companion">自动看板 · ${snapshot.calibration.autoCompanion ? '开' : '关'}</button>
            <button class="sim-btn" data-sim="ambient-motion">待机动作 · ${snapshot.calibration.ambientMotion === false ? '关' : '开'}</button>
            <button class="sim-btn" data-sim="toggle-voice">模拟静音字幕</button>
            <button class="sim-btn" data-sim="reset">重置初始状态</button>
          </div>
        </div>

        <div class="sim-section">
          <h3>成长阶段 · 窑变 · 阶位</h3>
          <div class="btn-grid">
            ${(['egg', 'baby', 'teen', 'adult'] as PetStage[])
              .map(
                (stage) =>
                  `<button class="sim-btn ${snapshot.pet.stage === stage ? 'active' : ''}" data-sim="stage-${stage}">${STAGE_LABELS[stage]}</button>`,
              )
              .join('')}
          </div>
          <div class="btn-grid" style="margin-top:8px">
            ${([0, 1, 2, 3] as EvolutionPath[])
              .map(
                (path) =>
                  `<button class="sim-btn ${snapshot.pet.evolutionPath === path ? 'active' : ''}" data-sim="path-${path}">${EVOLUTION_PATH_LABELS[path]}</button>`,
              )
              .join('')}
          </div>
          <div class="btn-grid" style="margin-top:8px">
            ${ASCENSION_TIER_LABELS.map(
              (label, tier) =>
                `<button class="sim-btn ${snapshot.pet.ascensionTier === tier ? 'active' : ''}" data-sim="tier-${tier}">${label} LV.${[1, 15, 20, 30][tier]}</button>`,
            ).join('')}
            <button class="sim-btn" data-sim="trigger-promotion">触发晋升演出</button>
          </div>
        </div>

        <div class="sim-section">
          <h3>服饰与微配饰试穿（最多 2 件）</h3>
          <div class="btn-grid">
            <button class="sim-btn ${(snapshot.pet.accessories?.head ?? 0) === 0 && (snapshot.pet.accessories?.face ?? 0) === 0 && (snapshot.pet.accessories?.neck ?? 0) === 0 ? 'active' : ''}" data-sim="acc-clear">素身无饰</button>
            ${SIM_ACCESSORY_ITEMS.map((item) => {
              const active = (snapshot.pet.accessories?.[item.slot] ?? 0) === item.value;
              return `<button class="sim-btn ${active ? 'active' : ''}" data-sim="acc-${item.slot}-${item.value}">${item.label}</button>`;
            }).join('')}
          </div>
        </div>

        <div class="sim-section">
          <h3>动作与微表情演练</h3>
          <div class="btn-grid">
            ${SIM_EMOTE_ITEMS.map(
              (item) => `<button class="sim-btn" data-sim="emote-${item.id}">${item.label}</button>`,
            ).join('')}
          </div>
        </div>

        <div class="sim-section">
          <h3>直连 Mac 协同桥接（真实联调）</h3>
          ${renderLiveBridgeSection()}
        </div>

        <div class="sim-section">
          <h3>状态机 & Rive Inputs 监视</h3>
          <dl class="kv-table">
            <dt>终稿 pet.riv</dt><dd>${REAR_RIV_ASSET_MANIFEST.hasRivAsset ? `已导入 (${(REAR_RIV_ASSET_MANIFEST.sizeBytes / 1024).toFixed(1)} KB)` : '待导入 (pnpm import:riv)'}</dd>
            <dt>渲染管线</dt><dd id="renderBackendValue">${renderer?.backend ?? 'ceramic_vector'} · WASM ${wasmSupported ? 'ON' : 'OFF'}</dd>
            <dt>LV / 阶段</dt><dd>LV.${snapshot.pet.level} (${snapshot.pet.stage})</dd>
            <dt>窑变 / 阶位</dt><dd>${EVOLUTION_PATH_LABELS[snapshot.pet.evolutionPath ?? 0]} · ${ASCENSION_TIER_LABELS[snapshot.pet.ascensionTier ?? 0] ?? '初成'}</dd>
            <dt>配饰</dt><dd>头 ${snapshot.pet.accessories?.head ?? 0} · 脸 ${snapshot.pet.accessories?.face ?? 0} · 颈 ${snapshot.pet.accessories?.neck ?? 0}</dd>
            <dt>经验 / 金币</dt><dd>${snapshot.pet.exp} EXP / ${snapshot.pet.coins}</dd>
            <dt>最高连击</dt><dd>×${snapshot.pet.maxTapCombo ?? 0}</dd>
            <dt>四维数值</dt><dd>饱 ${snapshot.stats.hunger} · 洁 ${snapshot.stats.hygiene} · 乐 ${snapshot.stats.mood} · 健 ${snapshot.stats.health}</dd>
            <dt>expression</dt><dd>${snapshot.expression}</dd>
            <dt>Rive.mood</dt><dd>${riveInputs.mood}</dd>
            <dt>Rive.stage</dt><dd>${riveInputs.stage}</dd>
            <dt>Rive.isAod</dt><dd>${String(riveInputs.isAod)}</dd>
            <dt>Rive.evolutionPath</dt><dd>${riveInputs.evolutionPath}</dd>
            <dt>Rive.ascensionTier</dt><dd>${riveInputs.ascensionTier}</dd>
            <dt>触觉马达波形</dt><dd id="hapticTelemetry">${lastHaptic ? `${lastHaptic.label} [${lastHaptic.timelineMs.join(', ')}ms]` : '待触发'}</dd>
            <dt>窑瓷微声引擎</dt><dd id="soundTelemetry">${(() => {
              const s = getLastRearSoundTelemetry();
              if (!isRearSoundEnabled(false)) return '已静音';
              return s && s.played ? `${s.label} (${s.cue})` : 'Web Audio 就绪';
            })()}</dd>
          </dl>
        </div>
      </aside>
    `;
  };

  const handleButtonClick = (
    sim: string | undefined,
    snapshot: PocketPetSnapshot,
  ): void => {
    switch (sim) {
      case 'live-connect': {
        const parsed = parseRearPairingInput(livePairDraft);
        if (!parsed) {
          livePairFeedback = '配对码格式无效，请粘贴 pnpm dev:bridge 输出的 pocketpet://pair?...';
          hooks.requestRender();
          break;
        }
        livePairFeedback = '';
        simBridge.connectLiveBridge(parsed);
        break;
      }
      case 'live-disconnect':
        livePairFeedback = '';
        simBridge.disconnectLiveBridge();
        break;
      case 'preset-17pro':
        simBridge.setDevicePreset('mi17pro');
        break;
      case 'preset-17promax':
        simBridge.setDevicePreset('mi17promax');
        break;
      case 'style-editorial':
      case 'style-zen':
      case 'style-companion':
      case 'style-flip':
        simBridge.setStyleMode(resolveRearStyleMode(sim.replace('style-', '')));
        break;
      case 'toggle-cutout':
        hooks.setShowCutout(!hooks.getShowCutout());
        break;
      case 'toggle-safe':
        hooks.setShowSafeZone(!hooks.getShowSafeZone());
        break;
      case 'toggle-aod':
        hooks.setAodMode(!hooks.getAodMode(), false);
        break;
      case 'aod-shift':
        hooks.setAodMode(true, true);
        break;
      case 'toggle-vector-fallback':
        hooks.toggleForceVectorFallback();
        break;
      case 'toggle-sound': {
        const next = !isRearSoundEnabled(false);
        setRearSoundEnabled(next, false);
        if (next) {
          triggerRearSound('pet_tap', false);
        }
        hooks.requestRender();
        break;
      }
      case 'ff-1':
        simBridge.fastForwardHours(1);
        break;
      case 'ff-4':
        simBridge.fastForwardHours(4);
        break;
      case 'ff-12':
        simBridge.fastForwardHours(12);
        break;
      case 'ff-48':
        simBridge.fastForwardHours(48);
        break;
      case 'dec-low':
        simBridge.injectDecision({
          decisionId: `dec-low-${Date.now()}`,
          source: 'Claude Code',
          kind: 'approval',
          riskLevel: 'low',
          title: '运行单元测试套件？',
          summary: '执行 pnpm test 验证离线状态机全部用例。',
        });
        hooks.openDecision();
        break;
      case 'dec-high':
        simBridge.injectDecision({
          decisionId: `dec-high-${Date.now()}`,
          source: 'Codex',
          kind: 'approval',
          riskLevel: 'high',
          title: '推送 main 分支并构建？',
          summary: '即将推送 3 个提交并触发生产构建流水线。',
        });
        hooks.openDecision();
        break;
      case 'dec-critical':
        simBridge.injectDecision({
          decisionId: `dec-crit-${Date.now()}`,
          source: 'T3 Code',
          kind: 'approval',
          riskLevel: 'critical',
          title: '删除生产数据库快照？',
          summary: '不可逆高风险操作，背屏仅提醒并禁止直接批准。',
        });
        hooks.openDecision();
        break;
      case 'dec-choice':
        simBridge.injectDecision({
          decisionId: `dec-choice-${Date.now()}`,
          source: 'T3 Code',
          kind: 'choice',
          riskLevel: 'medium',
          title: '选择缓存失效策略',
          summary: '当前接口响应偏慢，请拍板一种落地策略：',
          options: [
            { id: 'opt-ttl', label: '短 TTL 5 分钟', recommended: true },
            { id: 'opt-event', label: '写操作主动清缓存' },
            { id: 'opt-none', label: '暂不加缓存' },
          ],
        });
        hooks.openDecision();
        break;
      case 'auto-companion':
        simBridge.toggleCompanionSetting('autoCompanion');
        break;
      case 'ambient-motion':
        simBridge.toggleCompanionSetting('ambientMotion');
        break;
      case 'work-completed':
      case 'work-error':
        simBridge.finishAgent(sim === 'work-completed' ? 'completed' : 'error');
        break;
      case 'toggle-agent':
        simBridge.toggleAgentWorking();
        break;
      case 'toggle-edit':
        hooks.setEditMode(!hooks.getEditMode());
        break;
      case 'stage-egg':
      case 'stage-baby':
      case 'stage-teen':
      case 'stage-adult':
        simBridge.setGrowthPreview({ stage: sim.replace('stage-', '') as PetStage });
        break;
      case 'path-0':
      case 'path-1':
      case 'path-2':
      case 'path-3':
        simBridge.setGrowthPreview({
          evolutionPath: Number(sim.replace('path-', '')) as EvolutionPath,
        });
        break;
      case 'tier-0':
      case 'tier-1':
      case 'tier-2':
      case 'tier-3':
        simBridge.setGrowthPreview({ ascensionTier: Number(sim.replace('tier-', '')) });
        break;
      case 'trigger-promotion':
        simBridge.triggerPromotionPreview();
        break;
      case 'toggle-voice':
        if (snapshot.voice.status === 'idle') {
          simBridge.setVoicePreview({
            status: 'listening',
            route: 'mac_mic',
            silentSubtitleOnly: true,
            transcript: `「帮我通过第一个方案，顺便给${snapshot.pet.name}喂点吃的」`,
          });
        } else {
          simBridge.setVoicePreview({
            status: 'idle',
            transcript: undefined,
            replyText: undefined,
          });
        }
        break;
      case 'reset':
        hooks.resetUiState();
        simBridge.reset();
        break;
      case 'acc-clear':
        simBridge.dispatch({ type: 'equip_accessories', head: 0, face: 0, neck: 0 });
        break;
      default: {
        if (sim?.startsWith('acc-')) {
          const [, slot, rawVal] = sim.split('-');
          const value = Number(rawVal);
          if ((slot === 'head' || slot === 'face' || slot === 'neck') && Number.isFinite(value)) {
            const current = snapshot.pet.accessories?.[slot] ?? 0;
            const nextVal = current === value ? 0 : value;
            simBridge.dispatch({ type: 'equip_accessories', [slot]: nextVal });
            if (nextVal > 0) {
              hooks.playEmote('peek', 'sparkle', '新穿搭亮眼!');
            }
          }
          break;
        }
        if (sim?.startsWith('emote-')) {
          const id = sim.replace('emote-', '');
          const found = SIM_EMOTE_ITEMS.find((item) => item.id === id);
          if (found) {
            hooks.playEmote(found.reaction, found.face, found.note);
          }
        }
        break;
      }
    }
  };

  return {
    isEditingInput: () => document.activeElement?.id === 'livePairInput',
    renderSidebar,
    bindSidebarEvents(sidebarMount, getSnapshot) {
      sidebarMount.addEventListener('input', (e) => {
        const target = e.target as HTMLElement | null;
        if (target instanceof HTMLInputElement && target.id === 'livePairInput') {
          livePairDraft = target.value;
        }
      });

      sidebarMount.addEventListener('click', (e) => {
        const btn = (e.target as HTMLElement | null)?.closest<HTMLButtonElement>('[data-sim]');
        if (!btn) return;
        handleButtonClick(btn.dataset.sim, getSnapshot());
      });
    },
  };
}
