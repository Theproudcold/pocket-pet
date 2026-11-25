# 釉丸（Youwan）· M1 宠物形象与 Rive 资产交付规范

> **状态**：**M1 已定稿（Signed Off）**  
> **定稿方案**：**釉丸 Pro（瓷釉银喉团雀）+ 墨窑 · 守夜枭雀窑变线 + 模块化高定微配饰**  
> **3D 棚拍精修定稿**：[`high-craft-v2.html`](./high-craft-v2.html) · [`youwan-accessories-v3.html`](./youwan-accessories-v3.html)  
> **9 表情与成长总表**：[`youwan-spec-v1.html`](./youwan-spec-v1.html) · [`evolution-paths-v1.html`](./evolution-paths-v1.html)  
> **契约对齐基准**：[`docs/DESIGN_SYSTEM.md`](../../docs/DESIGN_SYSTEM.md)、[`docs/TECH_STACK.md`](../../docs/TECH_STACK.md)

---

## 1. 角色设计定调与高定 3D→Rive 制作管线

- **中文名 / 代号**：釉丸（`Youwan` / `Porcelain Wren`）
- **核心气质**：日系窑变白瓷 / 黑陶手办级银喉团雀，茶碗般沉稳微梨形体态（非扁平几何圆球），带内凹眼窝柔影、蛋壳磨砂瓷微颗粒与柔光箱黑曜石玻璃瞳。
- **高定渲染落地管线（已升级）**：
  - 放弃纯手写扁平矢量，采用 **Blender Cycles 3D 棚拍分件渲染（头身 / 双翼 / 羽冠或枭耳 / 翘尾 / 眼瞳 / 琥珀喙 / 配饰独立 PNG/WebP 透明分件）→ 导入 Rive 进行 2D Mesh 网格变形与骨骼绑定**；
  - 既保留真正 ¥499 级陶瓷手办的次表面散射、环境遮蔽（AO）与微磨砂质感，又维持 `.riv` 轻量体积与 60fps 交互。
- **单一强调色法则（`#D97736`）**：
  - 日常态：仅由**暖琥珀高亮釉瓷小喙**及颈部铃铛/领结承担主焦点；
  - Agent 协同态（`working / waiting_decision / listening`）：浮现**头顶悬浮暖琥珀微珠（墨窑分支带星环）或耳机暖琥珀 LED 呼吸灯环**，远看即可一眼感知 Agent 状态。

---

## 1.5 窑变成长路径与模块化微型配饰扩展（预留契约）

为增强长期养成羁绊同时实现 **9 种表情动画 100% 共享复用**，建议在主线程协议扩展时预留以下可选数值槽位（默认均为 `0`，完全向后兼容 M1 基线）：

| 扩展 Input | 类型 / 取值 | 说明（与基础团雀共享同一骨架与 9 表情动画） |
| :--- | :--- | :--- |
| `evolutionPath` | Number (`0~3`) | `0` 素釉晨雀（默认白瓷双簇羽冠） / `1` 墨窑守夜枭雀（高频伴工/深夜拍板：黑陶双耳簇+黑陶翼尾+星环微珠） / `2` 金缮晴冠雀（高频喂养/聊宠：暖米玉釉+腹际金缮纹） / `3` 云团静眠雀（佛系挂机） |
| `accHead` | Number (`0~4`) | `0` 无 / `1` 极简拉丝钛金头戴微耳机（带琥珀灯环） / `2` 暖燕麦羊绒贝雷帽（顶缀琥珀蒂珠） / `3` 暖燕麦织纹渔夫帽（初成可用，缀琥珀陶扣） / `4` 拉丝香槟钛金三峰窑金小冠冕（传世专属，顶缀琥珀圆珠） |
| `accFace` | Number (`0~3`) | `0` 无 / `1` 香槟拉丝钛金极细圆框眼镜 / `2` 拉丝香槟钛金链式单片镜（右眼框+细链琥珀珠） / `3` 深石墨黑陶圆框茶雾墨镜（半透暖茶琥珀镜片） |
| `accNeck` | Number (`0~5`) | `0` 无 / `1` 暖燕麦罗纹微围巾+琥珀陶铃 / `2` 米白细绳+琥珀陶珠坠 / `3` 暖琥珀与墨陶双色迷你领结 / `4` 暖燕麦羊绒圆肩小披肩（初成可用，缀琥珀牛角扣） / `5` 深石墨黑陶针织三角方巾（暖燕麦滚边+琥珀小铃） |

> **方向 A 极简配饰红线**：任意时刻仅允许同时佩戴 **1~2 件**微型配饰；材质严格限定于**拉丝香槟钛金、暖燕麦针织/毛毡、深石墨黑陶、暖琥珀釉瓷 `#D97736`**，不引入高饱和多色杂饰。

---

## 2. 双画布光影 Tokens（`isDarkCanvas` 切换规范）

| 图层/角色 | `isDarkCanvas = false`（主屏瓷白 `#F7F6F2`） | `isDarkCanvas = true`（小米背屏纯黑 `#000000`） |
| :--- | :--- | :--- |
| **主身径向渐变** | `#FFFFFF (0%) → #F8F5EF (46%) → #E4DCD0 (80%) → #C8BDB0 (100%)` | `#FFFFFF (0%) → #EFEAE1 (44%) → #BEB5A8 (78%) → #746B60 (100%)` |
| **生病态渐变（`mood=4`）** | `#F5F4F2 → #E7E5E1 → #D3D0CB → #B8B4AE` | `#EFEFED → #D4D2CE → #9F9D98 → #64625E` |
| **短翼径向渐变** | `#FAF8F4 → #EAE2D6 → #CEC3B3` | `#F4EFE6 → #C8BFB2 → #7D7469` |
| **短尾径向渐变** | `#E5DDD1 → #BCAE9D` | `#C8BFB2 → #696158` |
| **轮廓光弧（`RimLight`）** | 隐藏（`opacity: 0`） | 显露（`#FFF6EA`，`opacity: 0.36~0.38`，柔边宽 `2px`） |
| **背景氛围光晕（`Aura`）** | 极柔白光晕（`#FFFFFF 0.55 → 0`） | 棚拍暖氛围晕（`#F2D2B0 0.15 → #D97736 0.04 → 0`） |
| **底部投影/反光（`Floor`）** | 暖灰接地阴影（`#8B7E6F 0.28 → 0`） | 暖琥珀漫反射光斑（`#E39D63 0.24 → 0`） |
| **暖琥珀点睛（喙/微珠）** | `#F9C98E (0%) → #D97736 (52%) → #9A4B19 (100%)` | 保持一致，微珠外圈加 `#E58B42 (0.44 → 0)` 柔光晕 |

---

## 3. Rive 工程结构与 Artboard 规范

- **输出文件名**：`pet.riv`
- **Artboard 名称**：`PetStage`
- **画布基准尺寸**：`512 × 512 px`（透明背景，宠物重心锚点位于 `(256, 392)`，便于底部挤压形变不漂移）
- **State Machine 名称**：`PetStateMachine`

### 3.1 推荐图层与骨骼层级

```text
PetStage (512×512)
├── Aura_DarkCanvas            # isDarkCanvas=true 时淡入（200ms）
├── Floor_Shadow_Or_Glow       # 随 isDarkCanvas 切换阴影 / 暖反光
├── Stage_Egg_Group            # stage == 0 专属瓷蛋与暖光裂纹
├── Pet_Root (Anchor: 256,392) # 整体呼吸与 tapTrigger 果冻挤压
│   ├── Amber_Signal_Orb       # mood ∈ {5,6,7} 淡入的协同态暖琥珀微珠/声波
│   ├── Tail_Pivot             # 1 节骨骼，开心/轻触高频摆动
│   ├── Feet_Group             # 微露小爪（贴地约束）
│   ├── Tuft_Spring            # 1 节弹簧骨骼（stage=1 隐藏，stage=2 单缕，stage=3 双簇）
│   ├── Body_Ceramic (Mesh)    # 2D 网格形变主球体（支持饥饿/困倦扁圆态）
│   ├── RimLight_DarkCanvas    # isDarkCanvas=true 顶弧轮廓光
│   ├── Wing_L_Pivot           # 左侧短翼（支持拍板微抬/开心展翼/生病内收）
│   ├── Wing_R_Pivot           # 右侧短翼
│   ├── Face_LookRig           # 受 lookX/lookY 约束的 2.5D 球面视差组
│   │   ├── Blush_L / Blush_R # 0.7× 视差跟随
│   │   ├── Eyes_Group         # 1.0× 跟随（含自然随机眨眼层 + 9 态眼型切换）
│   │   ├── Beak_Amber_Group   # 0.85× 跟随（闭合 / 开心微张 / 饥饿圆口 / 说话开合）
│   │   └── Acc_Face_Slot      # accFace: 0 无 / 1 香槟钛金细框圆镜（跟随 Face_LookRig）
│   ├── Acc_Head_Slot          # accHead: 0 无 / 1 钛金头戴微耳机 / 2 暖燕麦贝雷帽
│   ├── Acc_Neck_Slot          # accNeck: 0 无 / 1 针织微围巾+琥珀铃 / 2 细绳琥珀坠 / 3 迷你领结
│   └── Adult_Chest_Bead       # stage == 3 且 accNeck == 0 时默认显示
└── AOD_Wireframe_Group        # isAod == true 独占层（其余所有层强制 opacity=0）
```

---

## 4. `PetStateMachine` Inputs 与状态切换细则

| Input | 类型 | 取值 | 状态机层与过渡规则 |
| :--- | :--- | :--- | :--- |
| `mood` | Number | `0 ~ 8` | `MoodLayer` 主状态机，任意状态间 `220ms` `Cubic(0.22, 1, 0.36, 1)` 平滑混合 |
| `stage` | Number | `0 ~ 3` | `StageLayer` 叠加层：`0` 切瓷蛋；`1` 缩放 `0.78` 无冠无尾；`2` 缩放 `0.90` 单缕呆毛；`3` 缩放 `1.00` 双簇羽冠+胸扣微珠 |
| `isDarkCanvas` | Boolean | `false / true` | `CanvasThemeLayer`：`180ms` 淡入淡出切换棚拍材质、`RimLight`、`Aura` 与 `Floor` |
| `isAod` | Boolean | `false / true` | `AodOverrideLayer` 最高优先级：`true` 时 `150ms` 淡出所有 3D 层并切至 1.4px 睡姿线稿 |
| `tapTrigger` | Trigger | 脉冲 | `InteractionLayer` 叠加动画：`420ms` 软胶挤压（`1.08×0.90 → 0.95×1.06 → 1.0`）+ 呆毛滞后 2 次回摆 + 短暂弯月眼 |
| `feedTrigger` | Trigger | 脉冲 | `InteractionLayer` 叠加动画：`1.1s` 3 连轻啄咀嚼 + 腮红加深 + 过渡至开心满足微跳 |
| `lookX` | Number | `-100 ~ 100` | Blend 1D 控制 `Face_LookRig.x`（`-8px ~ +8px`），带 `120ms` 阻尼插值 |
| `lookY` | Number | `-100 ~ 100` | Blend 1D 控制 `Face_LookRig.y`（`-5px ~ +5px`），带 `120ms` 阻尼插值 |

### 4.1 9 种 `mood` 枚举与动画节奏清单

| `mood` | 枚举名 | 循环节拍 | 关键动态特征 | 协同琥珀光 |
| :---: | :--- | :--- | :--- | :--- |
| `0` | `idle` | `4.0s` 慢呼吸 | 每 `3.5~6.5s` 随机自然眨眼，呆毛微颤 | 关闭 |
| `1` | `happy` | `1.4s` 轻快弹跳 | 弯月笑眼、双翼轻扑、尾羽高频轻摇 | 关闭 |
| `2` | `hungry` | `3.2s` 缓沉叹气 | 身体微扁、水润双眸微晃、小喙微张 | 关闭 |
| `3` | `sleepy` | `5.0s` 深慢呼吸 | 身体扁圆窝团、轻闭下弧眼、偶发微晃点盹 | 关闭 |
| `4` | `sick` | `4.6s` 轻颤 | 釉面降饱和偏雾灰、双翼内拢抱紧、呆毛耷拉 | 关闭 |
| `5` | `working` | `3.0s` 稳定节拍 | 微凝眉专注、偶发轻微扫视（模拟盯代码进度） | 头顶慢呼吸微珠 |
| `6` | `waiting_decision` | `2.6s` 轻歪头保持 | 歪头 `+11°`、右翼微抬轻问、视线锁向右上方 | 升起+扩散脉冲环 |
| `7` | `listening` | `1.8s` 声波律动 | 侧头 `-7°` 倾听、呆毛机警竖起 | 侧上方 3 弧微声波 |
| `8` | `speaking` | `0.8s` 语音韵律 | 琥珀小喙有节奏开合、右翼轻扬示意 | 侧上方极简三点微符 |

---

## 5. 小米 17 Pro 背屏安全区与降级交付预案

1. **背屏摆放锚点（基于 `904 × 572` 逻辑坐标）**：
   - 左侧双摄禁区：`x: 0 ~ 282`（纯黑 `#000000` 全隐摄）。
   - 釉丸主舞台中心建议点：`(474, 326)`，渲染显示尺寸 `300 × 300 px`（协同态微珠顶部最高点约 `y = 148`，远离上圆角内缩线 `y = 34`）。
   - 右上大时钟与下方按需决策胶囊占据 `x: 612 ~ 868`，与紧凑型釉丸形成自然视觉平衡，无重叠遮挡。
2. **AOD 息屏防烧屏核验**：
   - `isAod = true` 状态下仅渲染 `1.4px` 暖石单色闭合线条 + 暖琥珀小喙轮廓，实测亮像素面积约 **4.2%**（严格低于 `< 8%` 红线）。
   - 背屏宿主每次亮/灭屏对整个 `AOD_Wireframe_Group` 叠加 `±6 px` 随机 XY 偏移。
3. **M2 真机 WASM 降级导出规范（仅当背屏 WebView 禁用 WASM 时启用）**：
   - 从同一份 `.riv` 工程按 `320 × 320 px`、`15 fps`、透明底导出 6 组循环轻量 WebP（`idle / happy / hungry / sleepy / working / waiting_decision`）+ 1 张静态 `aod.png`（`< 8 KB`）；
   - 单文件目标 `< 45 KB`，全套降级资源总计 `< 280 KB`，由 `apps/rearscreen` 叠合 CSS 轻触弹性层与 `isDarkCanvas` 棚拍阴影无缝兜底。

---

## 6. M1 定稿资产清单与交接摘要

### 6.1 本目录产出清单（`design/pet-concepts/`）

| 文件 | 定位 |
| :--- | :--- |
| [`youwan-rive-spec.md`](./youwan-rive-spec.md) | **唯一真相源规范文档**：角色定调、3D→Rive 管线、双底光影 Tokens、`PetStateMachine` 契约与扩展槽位 |
| [`high-craft-v2.html`](./high-craft-v2.html) | **3D 雕塑定稿展板**：可交互 WebGL2 PBR 棚拍对照（釉丸 Pro 瓷白/纯黑 + 墨窑守夜枭雀） |
| [`youwan-accessories-v3.html`](./youwan-accessories-v3.html) | **高定微配饰定稿展板**：可交互 3D 配饰 4 套方案（针织围巾+琥珀铃、钛金微耳机、细框圆镜、羊绒贝雷帽+领结） |
| [`youwan-spec-v1.html`](./youwan-spec-v1.html) | **MVP 9 表情与 4 成长阶段总表**：含 `mood 0~8` 双底切换校验、`stage 0~3` 与 AOD 息屏线稿规范 |
| [`evolution-paths-v1.html`](./evolution-paths-v1.html) | **4 条窑变成长路径概念表**：素釉晨雀 / 墨窑守夜枭雀 / 金缮晴冠雀 / 云团静眠雀 |
| [`concepts-v1.html`](./concepts-v1.html) | 初轮 4 物种概念横评归档 |

### 6.2 给主线程工程侧的对接建议（不阻塞 M1，按需排期）

1. **M1 基线零破坏**：Rive 资产继续严格遵守现有 `PetStage` / `PetStateMachine` 8 项标准 Inputs（`mood / stage / isDarkCanvas / isAod / tapTrigger / feedTrigger / lookX / lookY`）。
2. **协议预留扩展**：若主线程在后续版本中引入窑变分支与配饰系统，建议在 `PocketPetState` / `PocketPetSnapshot` 中以可选数值字段扩展 `evolutionPath?: 0 | 1 | 2 | 3` 与 `accessories?: { head: number; face: number; neck: number }`（缺省按 `0` 处理，完全兼容现有 Golden Tests）。
3. **3D 资产分件清单（Blender → Rive）**：按 2×（`1024×1024`）透明底分件导出 `body_{white,ink,jade}.webp`、`wing_{l,r}_{white,ink}.webp`、`tuft_white.webp`、`ear_ink_{l,r}.webp`、`tail_{white,ink}.webp`、`eyes_obsidian.webp`、`beak_amber_{closed,open,round}.webp`、`orb_amber.webp`、`acc_{scarf_bell,headphone,glasses,beret,bow}.webp`，进入 Rive 搭建 2D Mesh 与骨骼约束。
