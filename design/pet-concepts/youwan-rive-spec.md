# 釉丸（Youwan）· M1 宠物形象与 Rive 资产交付规范

> 定稿方案：**01 釉丸（瓷釉银喉团雀）+ 03 润石协同态暖琥珀微珠**  
> 可视化规范板：[`youwan-spec-v1.html`](./youwan-spec-v1.html)  
> 契约对齐基准：[`docs/DESIGN_SYSTEM.md`](../../docs/DESIGN_SYSTEM.md)、[`docs/TECH_STACK.md`](../../docs/TECH_STACK.md)

---

## 1. 角色设计定调

- **中文名 / 代号**：釉丸（`Youwan` / `Porcelain Wren`）
- **核心气质**：温润极简的日系窑变白瓷银喉团雀，兼具活物陪伴治愈感与高端消费电子桌面摆件气质。
- **材质规范（无硬描边）**：
  - 严禁使用黑色外轮廓硬描边（AOD 极细息屏线稿模式除外）。
  - 依靠「左上 35° 定向漫反射主高光 + 暖灰体积过渡 + 底部桌面暖色环境反射 + 黑曜石玻璃双高光瞳孔」构建 3D 磨砂软胶/陶瓷微立体质感。
- **单一强调色法则（`#D97736`）**：
  - 日常态：仅由**暖琥珀圆润小喙**（以及成年态极简胸扣微珠）承担视觉焦点；
  - Agent 协同态（`working / waiting_decision / listening`）：浮现**头顶/侧上方悬浮暖琥珀微珠或极简声波**，让用户在办公桌反扣手机时无需读字即可扫一眼感知 Agent 状态。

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
│   │   └── Beak_Amber_Group   # 0.85× 跟随（闭合 / 开心微张 / 饥饿圆口 / 说话开合）
│   └── Adult_Chest_Bead       # stage == 3 专属胸口暖琥珀微珠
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
