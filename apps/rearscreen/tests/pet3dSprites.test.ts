import { describe, expect, it } from 'vitest';
import { createRearPetRenderer } from '../src/petRenderer.js';
import { buildRiveInputs } from '../src/petCanvas.js';
import {
  REAR_PET_3D_SPRITE_STATS,
  REAR_PET_ACCESSORY_SPRITES,
  REAR_PET_BODY_SPRITES,
} from '../src/assets/petSprites3d.generated.js';

function createContainer() {
  return {
    innerHTML: '',
    querySelector: () => null,
    querySelectorAll: () => [],
  } as unknown as HTMLElement;
}

describe('背屏 3D 棚拍陶瓷主体、12 件微配饰与眼窝 AO 渲染', () => {
  it('图集统计包含 7 组主体与 12 件配饰并全部内联为 WebP Data URI', () => {
    expect(REAR_PET_3D_SPRITE_STATS.bodyCount).toBe(7);
    expect(REAR_PET_3D_SPRITE_STATS.accessoryCount).toBe(12);
    expect(Object.keys(REAR_PET_BODY_SPRITES)).toHaveLength(7);
    expect(Object.keys(REAR_PET_ACCESSORY_SPRITES)).toHaveLength(12);

    for (const uri of Object.values(REAR_PET_BODY_SPRITES)) {
      expect(uri.startsWith('data:image/webp;base64,')).toBe(true);
    }
    for (const uri of Object.values(REAR_PET_ACCESSORY_SPRITES)) {
      expect(uri.startsWith('data:image/webp;base64,')).toBe(true);
    }
  });

  it('7 组成长阶段与成年窑变分支分别渲染对应 3D 主体及自适应宽高比', async () => {
    const container = createContainer();
    const matrix = [
      { stage: 'egg' as const, path: 0, spriteKey: 'egg' as const },
      { stage: 'baby' as const, path: 0, spriteKey: 'baby' as const },
      { stage: 'teen' as const, path: 0, spriteKey: 'teen' as const },
      { stage: 'adult' as const, path: 0, spriteKey: 'adultPlain' as const },
      { stage: 'adult' as const, path: 1, spriteKey: 'adultInk' as const },
      { stage: 'adult' as const, path: 2, spriteKey: 'adultKintsugi' as const },
      { stage: 'adult' as const, path: 3, spriteKey: 'adultCloud' as const },
    ];

    const renderer = await createRearPetRenderer({
      container,
      initialInputs: buildRiveInputs({
        expression: 'idle',
        stage: 'egg',
        isDarkCanvas: true,
        isAod: false,
      }),
      expression: 'idle',
      forceVectorFallback: true,
    });

    for (const item of matrix) {
      renderer.update(
        'idle',
        buildRiveInputs({
          expression: 'idle',
          stage: item.stage,
          evolutionPath: item.path,
          isDarkCanvas: true,
          isAod: false,
        }),
        null,
      );
      expect(container.innerHTML).toContain('width="100%" height="100%"');
      expect(container.innerHTML).toContain('class="pet-3d-body');
      expect(container.innerHTML).toContain(REAR_PET_BODY_SPRITES[item.spriteKey]);
      if (item.stage !== 'egg') {
        expect(container.innerHTML).toContain('url(#ywEyeAo)');
        expect(container.innerHTML).toContain('url(#ywBeakAo)');
      }
    }
  });

  it('12 件 3D 配饰均准确渲染且面部眼镜嵌套在 #petEyes 视差组内，生病态附加 is-sick', async () => {
    const container = createContainer();
    const renderer = await createRearPetRenderer({
      container,
      initialInputs: buildRiveInputs({
        expression: 'idle',
        stage: 'adult',
        isDarkCanvas: true,
        isAod: false,
      }),
      expression: 'idle',
      forceVectorFallback: true,
    });

    for (const head of [1, 2, 3, 4]) {
      renderer.update(
        'idle',
        buildRiveInputs({
          expression: 'idle',
          stage: 'adult',
          isDarkCanvas: true,
          isAod: false,
          accessories: { head },
        }),
        null,
      );
      expect(container.innerHTML).toContain(`data-acc="head_${head}"`);
      expect(container.innerHTML).toContain(
        REAR_PET_ACCESSORY_SPRITES[`head_${head}` as keyof typeof REAR_PET_ACCESSORY_SPRITES],
      );
    }

    for (const neck of [1, 2, 3, 4, 5]) {
      renderer.update(
        'idle',
        buildRiveInputs({
          expression: 'idle',
          stage: 'adult',
          isDarkCanvas: true,
          isAod: false,
          accessories: { neck },
        }),
        null,
      );
      expect(container.innerHTML).toContain(`data-acc="neck_${neck}"`);
      expect(container.innerHTML).toContain(
        REAR_PET_ACCESSORY_SPRITES[`neck_${neck}` as keyof typeof REAR_PET_ACCESSORY_SPRITES],
      );
    }

    for (const face of [1, 2, 3]) {
      renderer.update(
        'idle',
        buildRiveInputs({
          expression: 'idle',
          stage: 'adult',
          isDarkCanvas: true,
          isAod: false,
          accessories: { face },
        }),
        null,
      );
      const eyesStart = container.innerHTML.indexOf('id="petEyes"');
      const faceAccStart = container.innerHTML.indexOf(`data-acc="face_${face}"`);
      expect(eyesStart).toBeGreaterThan(-1);
      expect(faceAccStart).toBeGreaterThan(eyesStart);
    }

    renderer.update(
      'sick',
      buildRiveInputs({
        expression: 'sick',
        stage: 'adult',
        isDarkCanvas: true,
        isAod: false,
      }),
      null,
    );
    expect(container.innerHTML).toContain('pet-3d-body is-sick');
  });

  it('AOD 息屏模式严守无位图红线，仅输出轻量单色休眠线稿', async () => {
    const container = createContainer();
    const renderer = await createRearPetRenderer({
      container,
      initialInputs: buildRiveInputs({
        expression: 'idle',
        stage: 'adult',
        evolutionPath: 1,
        isDarkCanvas: true,
        isAod: true,
        accessories: { head: 2, face: 1, neck: 1 },
      }),
      expression: 'idle',
      forceVectorFallback: true,
    });
    expect(container.innerHTML).toContain('aod-art');
    expect(container.innerHTML).toContain('viewBox="-96 -108 192 192"');
    expect(container.innerHTML).not.toContain('<image');
    expect(container.innerHTML).not.toContain('data:image/webp');
  });

  it('AOD 息屏模式同步区分 7 组形态线稿与 12 件极细配饰轮廓并保持同源视口', async () => {
    const container = createContainer();
    const forms = [
      { stage: 'egg' as const, path: 0, form: 'egg' },
      { stage: 'baby' as const, path: 0, form: 'baby' },
      { stage: 'teen' as const, path: 0, form: 'teen' },
      { stage: 'adult' as const, path: 0, form: 'adultPlain' },
      { stage: 'adult' as const, path: 1, form: 'adultInk' },
      { stage: 'adult' as const, path: 2, form: 'adultKintsugi' },
      { stage: 'adult' as const, path: 3, form: 'adultCloud' },
    ];

    const renderer = await createRearPetRenderer({
      container,
      initialInputs: buildRiveInputs({
        expression: 'idle',
        stage: 'egg',
        isDarkCanvas: true,
        isAod: true,
      }),
      expression: 'idle',
      forceVectorFallback: true,
    });

    for (const item of forms) {
      renderer.update(
        'idle',
        buildRiveInputs({
          expression: 'idle',
          stage: item.stage,
          evolutionPath: item.path,
          isDarkCanvas: true,
          isAod: true,
        }),
        null,
      );
      expect(container.innerHTML).toContain('viewBox="-96 -108 192 192"');
      expect(container.innerHTML).toContain(`data-aod-form="${item.form}"`);
      expect(container.innerHTML).toContain('aodRimStroke');
      expect(container.innerHTML).not.toContain('aodAmberStroke');
      expect(new Set(container.innerHTML.match(/#[0-9a-f]{6}/gi))).toEqual(new Set(['#909090']));
      expect(container.innerHTML).not.toContain('<image');
      expect(container.innerHTML).not.toContain('data:image/webp');
    }

    for (const head of [1, 2, 3, 4]) {
      renderer.update(
        'idle',
        buildRiveInputs({
          expression: 'idle',
          stage: 'adult',
          isDarkCanvas: true,
          isAod: true,
          accessories: { head },
        }),
        null,
      );
      expect(container.innerHTML).toContain('class="aod-acc-head"');
      expect(container.innerHTML).not.toContain('<image');
    }

    for (const face of [1, 2, 3]) {
      renderer.update(
        'idle',
        buildRiveInputs({
          expression: 'idle',
          stage: 'adult',
          isDarkCanvas: true,
          isAod: true,
          accessories: { face },
        }),
        null,
      );
      expect(container.innerHTML).toContain('class="aod-acc-face"');
      expect(container.innerHTML).not.toContain('<image');
    }

    for (const neck of [1, 2, 3, 4, 5]) {
      renderer.update(
        'idle',
        buildRiveInputs({
          expression: 'idle',
          stage: 'adult',
          isDarkCanvas: true,
          isAod: true,
          accessories: { neck },
        }),
        null,
      );
      expect(container.innerHTML).toContain('class="aod-acc-neck"');
      expect(container.innerHTML).not.toContain('<image');
    }

    renderer.update(
      'working',
      buildRiveInputs({
        expression: 'working',
        stage: 'adult',
        isDarkCanvas: true,
        isAod: true,
      }),
      null,
    );
    expect(container.innerHTML).not.toContain('class="aod-signal-ring"');

    // adultInk 始终保留形态星环，不能通过线稿推断工作状态
    renderer.update(
      'idle',
      buildRiveInputs({
        expression: 'idle',
        stage: 'adult',
        evolutionPath: 1,
        isDarkCanvas: true,
        isAod: true,
      }),
      null,
    );
    expect(container.innerHTML).toContain('r="8.5"');
    expect(container.innerHTML).not.toContain('class="aod-signal-ring"');

    renderer.update(
      'working',
      buildRiveInputs({
        expression: 'working',
        stage: 'adult',
        evolutionPath: 1,
        isDarkCanvas: true,
        isAod: true,
      }),
      null,
    );
    expect(container.innerHTML).not.toContain('class="aod-signal-ring"');
    expect(container.innerHTML).toContain('r="8.5"');
  });
});
