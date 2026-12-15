import type { PetMoodExpression } from '@pocket-pet/protocol';
import {
  buildRiveInputs,
  PlaceholderPetRenderer,
  type PetFaceOverride,
  type PetReactionKind,
  type PetStateMachineInputs,
} from './petCanvas.js';

export type RearRenderBackend = 'rive_wasm' | 'ceramic_vector';

/** 背屏宠物统一渲染器契约（Rive WASM 与陶瓷矢量降级共用同一接口） */
export interface RearPetRenderer {
  readonly backend: RearRenderBackend;
  update(
    expression: PetMoodExpression,
    inputs: PetStateMachineInputs,
    faceOverride?: PetFaceOverride,
  ): void;
  setLook(lookX: number, lookY: number): void;
  triggerReaction(kind: PetReactionKind): void;
  cancelReaction?(): void;
  dispose?(): void;
}

/** 轻量 Rive StateMachine Input 句柄抽象（解耦 @rive-app/canvas 运行时加载） */
export interface RiveStateMachineInputHandle {
  name: string;
  value: number | boolean;
  fire?: () => void;
}

export interface RiveRuntimeInstance {
  stateMachineInputs(name: string): RiveStateMachineInputHandle[] | undefined;
  cleanup?: () => void;
}

export interface RiveRuntimeLoader {
  load(params: {
    canvas: HTMLCanvasElement;
    src: string;
    artboard: 'PetStage';
    stateMachine: 'PetStateMachine';
  }): Promise<RiveRuntimeInstance>;
}

export interface CreateRearPetRendererOptions {
  container: HTMLElement;
  initialInputs?: PetStateMachineInputs;
  expression?: PetMoodExpression;
  faceOverride?: PetFaceOverride;
  /** 可选本地内联或相对路径 pet.riv 资产；未提供时直接使用陶瓷矢量渲染器 */
  rivAssetSrc?: string;
  /** 可选外部 Rive Runtime 加载器（如真机验证时注入 @rive-app/canvas） */
  riveLoader?: RiveRuntimeLoader;
  /** 强制使用陶瓷矢量降级（例如背屏 WebView 禁用 WASM 时） */
  forceVectorFallback?: boolean;
  /** 自定义 WASM 能力探测（供测试注入） */
  wasmDetector?: () => boolean;
}

const DEFAULT_INITIAL_INPUTS: PetStateMachineInputs = buildRiveInputs({
  expression: 'idle',
  stage: 'baby',
  isDarkCanvas: true,
  isAod: false,
});

/** 探测当前 WebView / 浏览器环境是否支持 WebAssembly */
export function detectWebAssemblySupport(): boolean {
  try {
    if (typeof WebAssembly !== 'object' || typeof WebAssembly.instantiate !== 'function') {
      return false;
    }
    const minimalModule = new Uint8Array([0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00]);
    return WebAssembly.validate(minimalModule);
  } catch {
    return false;
  }
}

/** 将标准 PetStateMachineInputs 同步写入 Rive Runtime 输入句柄 */
export function syncRiveInputs(
  handles: readonly RiveStateMachineInputHandle[],
  inputs: PetStateMachineInputs,
): void {
  const byName = new Map<string, RiveStateMachineInputHandle>();
  for (const h of handles) {
    byName.set(h.name, h);
  }
  const pairs: Array<[string, number | boolean]> = [
    ['mood', inputs.mood],
    ['stage', inputs.stage],
    ['isDarkCanvas', inputs.isDarkCanvas],
    ['isAod', inputs.isAod],
    ['lookX', inputs.lookX],
    ['lookY', inputs.lookY],
    ['evolutionPath', inputs.evolutionPath],
    ['ascensionTier', inputs.ascensionTier],
    ['accHead', inputs.accHead],
    ['accFace', inputs.accFace],
    ['accNeck', inputs.accNeck],
  ];
  for (const [name, value] of pairs) {
    const handle = byName.get(name);
    if (handle) {
      handle.value = value;
    }
  }
}

/** 陶瓷矢量降级渲染器适配器（包装现有釉丸高定矢量渲染器） */
export class CeramicVectorRendererAdapter implements RearPetRenderer {
  readonly backend: RearRenderBackend = 'ceramic_vector';
  private readonly inner: PlaceholderPetRenderer;

  constructor(
    container: HTMLElement,
    initial: PetStateMachineInputs = DEFAULT_INITIAL_INPUTS,
    expression: PetMoodExpression = 'idle',
    faceOverride: PetFaceOverride = null,
  ) {
    this.inner = new PlaceholderPetRenderer(container, initial, expression, faceOverride);
  }

  update(
    expression: PetMoodExpression,
    inputs: PetStateMachineInputs,
    faceOverride: PetFaceOverride = null,
  ): void {
    this.inner.update(expression, inputs, faceOverride);
  }

  setLook(lookX: number, lookY: number): void {
    this.inner.setLook(lookX, lookY);
  }

  triggerReaction(kind: PetReactionKind): void {
    this.inner.triggerReaction(kind);
  }

  cancelReaction(): void {
    this.inner.cancelReaction();
  }

  dispose(): void {
    this.inner.dispose();
  }
}

/**
 * Rive WASM 渲染器适配器（遵循 PetStage / PetStateMachine Inputs 契约）。
 * 若 `.riv` 加载失败或 WASM 受限，由外层工厂自动回退到陶瓷矢量渲染器，确保背屏零白屏。
 */
export class RiveWasmRendererAdapter implements RearPetRenderer {
  readonly backend: RearRenderBackend = 'rive_wasm';
  private readonly handles: RiveStateMachineInputHandle[];

  constructor(
    private readonly instance: RiveRuntimeInstance,
    private readonly canvas: HTMLCanvasElement,
    initialInputs: PetStateMachineInputs = DEFAULT_INITIAL_INPUTS,
  ) {
    this.handles = instance.stateMachineInputs('PetStateMachine') ?? [];
    syncRiveInputs(this.handles, initialInputs);
  }

  update(
    _expression: PetMoodExpression,
    inputs: PetStateMachineInputs,
    _faceOverride: PetFaceOverride = null,
  ): void {
    syncRiveInputs(this.handles, inputs);
  }

  setLook(lookX: number, lookY: number): void {
    for (const h of this.handles) {
      if (h.name === 'lookX') h.value = lookX;
      if (h.name === 'lookY') h.value = lookY;
    }
  }

  triggerReaction(kind: PetReactionKind): void {
    const targetName = kind === 'feed' ? 'feedTrigger' : 'tapTrigger';
    const trigger = this.handles.find((h) => h.name === targetName);
    trigger?.fire?.();
  }

  dispose(): void {
    this.instance.cleanup?.();
    this.canvas.remove();
  }
}

/**
 * 构建背屏宠物渲染器：
 * 1. 当环境支持 WASM 且提供了 rivAssetSrc 与 riveLoader 时优先尝试 Rive Runtime；
 * 2. 任一条件不满足或加载异常时，自动降级为陶瓷矢量渲染器（零报错、完全离线可用）。
 */
export async function createRearPetRenderer(
  options: CreateRearPetRendererOptions,
): Promise<RearPetRenderer> {
  const initialInputs = options.initialInputs ?? DEFAULT_INITIAL_INPUTS;
  const wasmOk = (options.wasmDetector ?? detectWebAssemblySupport)();
  if (
    !options.forceVectorFallback &&
    wasmOk &&
    options.rivAssetSrc &&
    options.riveLoader
  ) {
    const canvas = document.createElement('canvas');
    canvas.className = 'pet-rive-canvas';
    options.container.innerHTML = '';
    options.container.appendChild(canvas);
    try {
      const instance = await options.riveLoader.load({
        canvas,
        src: options.rivAssetSrc,
        artboard: 'PetStage',
        stateMachine: 'PetStateMachine',
      });
      return new RiveWasmRendererAdapter(instance, canvas, initialInputs);
    } catch {
      canvas.remove();
    }
  }
  return new CeramicVectorRendererAdapter(
    options.container,
    initialInputs,
    options.expression ?? 'idle',
    options.faceOverride ?? null,
  );
}
