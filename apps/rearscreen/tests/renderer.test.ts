import { describe, expect, it, vi } from 'vitest';
import { buildRiveInputs } from '../src/petCanvas.js';
import {
  createRearPetRenderer,
  detectWebAssemblySupport,
  syncRiveInputs,
  type RiveStateMachineInputHandle,
} from '../src/petRenderer.js';

function createFakeContainer() {
  const children: unknown[] = [];
  const fakeDoc = {
    createElement: () => ({
      className: '',
      remove: vi.fn(),
    }),
  };
  return {
    fakeDoc,
    container: {
      innerHTML: '',
      appendChild: (node: unknown) => {
        children.push(node);
      },
      querySelector: () => null,
      querySelectorAll: () => [],
    } as unknown as HTMLElement,
  };
}

describe('背屏 Rive 渲染管线与 WASM 自动降级', () => {
  it('detectWebAssemblySupport 在标准 Node/现代浏览器中返回 true', () => {
    expect(detectWebAssemblySupport()).toBe(true);
  });

  it('syncRiveInputs 完整映射全部 11 项 PetStateMachine 标准 Inputs', () => {
    const names = [
      'mood',
      'stage',
      'isDarkCanvas',
      'isAod',
      'lookX',
      'lookY',
      'evolutionPath',
      'ascensionTier',
      'accHead',
      'accFace',
      'accNeck',
    ];
    const handles: RiveStateMachineInputHandle[] = names.map((name) => ({
      name,
      value: 0,
    }));

    const inputs = buildRiveInputs({
      expression: 'waiting_decision',
      stage: 'adult',
      isDarkCanvas: true,
      isAod: false,
      lookX: 24,
      lookY: -12,
      evolutionPath: 2,
      ascensionTier: 3,
      accessories: { head: 1, face: 1, neck: 0 },
    });

    syncRiveInputs(handles, inputs);
    const result = Object.fromEntries(handles.map((h) => [h.name, h.value]));
    expect(result).toEqual({
      mood: 6,
      stage: 3,
      isDarkCanvas: true,
      isAod: false,
      lookX: 24,
      lookY: -12,
      evolutionPath: 2,
      ascensionTier: 3,
      accHead: 1,
      accFace: 1,
      accNeck: 0,
    });
  });

  it('WASM 可用且加载成功时使用 rive_wasm 并正确触发 tapTrigger / feedTrigger', async () => {
    const { container, fakeDoc } = createFakeContainer();
    const prevDoc = globalThis.document;
    globalThis.document = fakeDoc as unknown as Document;

    const tapFire = vi.fn();
    const feedFire = vi.fn();
    const moodHandle: RiveStateMachineInputHandle = { name: 'mood', value: 0 };

    try {
      const renderer = await createRearPetRenderer({
        container,
        rivAssetSrc: './pet.riv',
        wasmDetector: () => true,
        riveLoader: {
          async load(params) {
            expect(params.artboard).toBe('PetStage');
            expect(params.stateMachine).toBe('PetStateMachine');
            return {
              stateMachineInputs: () => [
                moodHandle,
                { name: 'tapTrigger', value: 0, fire: tapFire },
                { name: 'feedTrigger', value: 0, fire: feedFire },
              ],
            };
          },
        },
      });

      expect(renderer.backend).toBe('rive_wasm');
      renderer.update(
        'happy',
        buildRiveInputs({
          expression: 'happy',
          stage: 'baby',
          isDarkCanvas: true,
          isAod: false,
        }),
      );
      expect(moodHandle.value).toBe(1);

      renderer.triggerReaction('headpat');
      renderer.triggerReaction('feed');
      expect(tapFire).toHaveBeenCalledTimes(1);
      expect(feedFire).toHaveBeenCalledTimes(1);
    } finally {
      globalThis.document = prevDoc;
    }
  });

  it('WASM 不可用或 .riv 加载失败时自动降级到 ceramic_vector 零白屏', async () => {
    const { container, fakeDoc } = createFakeContainer();
    const prevDoc = globalThis.document;
    globalThis.document = fakeDoc as unknown as Document;

    try {
      const fallbackByWasm = await createRearPetRenderer({
        container,
        rivAssetSrc: './pet.riv',
        wasmDetector: () => false,
        riveLoader: {
          async load() {
            throw new Error('should not load when wasm disabled');
          },
        },
      });
      expect(fallbackByWasm.backend).toBe('ceramic_vector');

      const fallbackByError = await createRearPetRenderer({
        container,
        rivAssetSrc: './missing.riv',
        wasmDetector: () => true,
        riveLoader: {
          async load() {
            throw new Error('404 asset missing');
          },
        },
      });
      expect(fallbackByError.backend).toBe('ceramic_vector');
    } finally {
      globalThis.document = prevDoc;
    }
  });

  it('PlaceholderPetRenderer 视觉输入未变时跳过 innerHTML 重建，仅 look 变化时原地更新视差', async () => {
    let innerHtmlWrites = 0;
    let lastEyesTransform = '';
    const fakeEyes = {
      setAttribute: (name: string, value: string) => {
        if (name === 'transform') lastEyesTransform = value;
      },
    };
    let htmlValue = '';
    const container = {
      get innerHTML() {
        return htmlValue;
      },
      set innerHTML(v: string) {
        innerHtmlWrites += 1;
        htmlValue = v;
      },
      querySelector: (sel: string) => (sel === '#petEyes' ? fakeEyes : null),
      querySelectorAll: () => [],
    } as unknown as HTMLElement;

    const baseInputs = buildRiveInputs({
      expression: 'idle',
      stage: 'adult',
      isDarkCanvas: true,
      isAod: false,
      lookX: 0,
      lookY: 0,
      evolutionPath: 1,
      ascensionTier: 2,
    });
    const renderer = await createRearPetRenderer({
      container,
      initialInputs: baseInputs,
      expression: 'idle',
      forceVectorFallback: true,
    });
    expect(innerHtmlWrites).toBe(1);

    // 相同视觉输入（例如时钟走字/照料栏开关）：0 次 innerHTML 重建
    renderer.update('idle', { ...baseInputs }, null);
    expect(innerHtmlWrites).toBe(1);

    // 仅 lookX/lookY 变化：原地更新 #petEyes transform，仍不重建整棵 SVG
    renderer.update('idle', { ...baseInputs, lookX: 40, lookY: -20 }, null);
    expect(innerHtmlWrites).toBe(1);
    expect(lastEyesTransform).toBe('translate(2.8, -0.9)');

    // 表情真正变化时才重建 SVG
    renderer.update('happy', { ...baseInputs, mood: 1 }, null);
    expect(innerHtmlWrites).toBe(2);
  });

  it('扩展服饰槽位（head 0~4 / face 0~3 / neck 0~5）与新微表情、新动作在背屏正常渲染', async () => {
    const { container } = createFakeContainer();
    const clamped = buildRiveInputs({
      expression: 'listening',
      stage: 'baby',
      isDarkCanvas: true,
      isAod: false,
      accessories: { head: 9, face: 9, neck: 9 },
    });
    expect(clamped.accHead).toBe(4);
    expect(clamped.accFace).toBe(3);
    expect(clamped.accNeck).toBe(5);

    const renderer = await createRearPetRenderer({
      container,
      initialInputs: buildRiveInputs({
        expression: 'listening',
        stage: 'baby',
        isDarkCanvas: true,
        isAod: false,
        accessories: { head: 3, face: 0, neck: 4 },
      }),
      expression: 'listening',
      faceOverride: 'sparkle',
      forceVectorFallback: true,
    });
    // 雏雀阶段（stage=1）可佩戴并渲染新服饰 + 聆听微声波 + 星光眼
    expect(container.innerHTML).toContain('pet-acc-head');
    expect(container.innerHTML).toContain('pet-acc-neck');
    expect(container.innerHTML).toContain('pet-voice-wave');
    expect(container.innerHTML).toContain('#FFF8EE');

    // 切换至冠冕 + 单片镜 + 墨陶方巾与新增微表情（wink / proud / dizzy / drowsy / cozy）
    for (const [acc, face] of [
      [{ head: 4, face: 2, neck: 0 }, 'wink'],
      [{ head: 0, face: 3, neck: 5 }, 'proud'],
      [{ head: 3, face: 0, neck: 4 }, 'dizzy'],
      [{ head: 0, face: 0, neck: 4 }, 'drowsy'],
      [{ head: 0, face: 2, neck: 5 }, 'cozy'],
    ] as const) {
      renderer.update(
        'idle',
        buildRiveInputs({
          expression: 'idle',
          stage: 'adult',
          isDarkCanvas: true,
          isAod: false,
          accessories: acc,
        }),
        face,
      );
      expect(container.innerHTML).toContain('<svg');
    }
  });
});
