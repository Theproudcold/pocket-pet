# 音效设计规范（方向 A · 温润窑瓷微声）

> 本文档定义 Pocket Pet 跨端听觉系统（**Warm Ceramic Acoustic System**）的美学基调、19 组语义音色表、触觉—听觉同步契约、办公静默与免打扰边界，以及多端零重型依赖的工程落地方案。
> 与 [`docs/DESIGN_SYSTEM.md`](./DESIGN_SYSTEM.md)、[`docs/PRD.md`](./PRD.md)、[`docs/NOTIFICATIONS_DESIGN.md`](./NOTIFICATIONS_DESIGN.md) 及 [`design/pet-concepts/youwan-rive-spec.md`](../design/pet-concepts/youwan-rive-spec.md) 保持一致。

---

## 1. 听觉审美基调

Pocket Pet 的主角「釉丸」是日系窑变白瓷 / 黑陶手办级银喉团雀，视觉遵循方向 A 温润极简（瓷白 `#F7F6F2` + 纯黑 `#000000` + 唯一暖琥珀 `#D97736` + 仅高危朱红 `#D64545`）。听觉系统同样摒弃嘈杂电子游戏音效、8-bit 尖锐脉冲与常驻背景音乐，确立四条核心原则：

1. **材质真实感（Porcelain, Wood & Amber Bell）**：
   - 全部微声源于三种与角色世界观一致的物理共鸣体：
     - **哑光白瓷模态**（泛音比 `1 : 2.756 : 5.404`）：用于轻触抚摸与连击攀升，清脆圆润不刺耳；
     - **暖琥珀陶铃谐波**（泛音比 `1 : 2.000 : 3.012 : 4.180`）：用于金币、待拍板提醒、跨端握手与成长晋级；
     - **温润木石叩击**（泛音比 `1 : 1.585 : 2.910`）：用于喂食、高危蓄力刻度、确认锁定与拒绝顿挫。
2. **五声音阶零不协和（Pentatonic Harmony）**：
   - 全部有音高交互音落在 **C 大调五声音阶（C5 / D5 / E5 / G5 / A5 / C6 / D6 / E6）**，高速连戳或连续照料叠加时天然和谐，绝不出现尖锐半音冲突。
3. **声学安全与克制响度**：
   - 单条音效时长控制在 **`95ms ~ 820ms`**；
   - 峰值统一归一化至 **`-6.0 dBFS`**（柔和且清晰，不盖过人声或系统通知）；
   - 起音平滑包络 `>= 1.8ms` + 收尾余弦淡出 `14ms`，严格消除爆音（Click/Pop）；
   - `120Hz` 一阶高通滤波，保护手机微型扬声器中高频通透不浑浊。
4. **办公友好与系统尊重**：
   - **默认遵循系统静音键 / 震动模式**（`respectSilentMode = true`）：iOS 使用 `AVAudioSession.Category.ambient` + `.mixWithOthers`（静音拨片开启即静音，且不打断用户正在播放的音乐/播客）；Android `SoundPool` 使用 `USAGE_GAME` + `CONTENT_TYPE_SONIFICATION` 走媒体音量流（不抢占音频焦点，同时避免 HyperOS 震动/勿扰模式下强制静音 `STREAM_SYSTEM` 导致关闭开关或设置页试听仍无声），在 `respectSilentMode = true` 时按 `AudioManager.ringerMode` 静默跳过，设置页主动试听（`preview`）始终绕过响铃静音键以方便调音；
   - **默认遵循夜间免打扰区间**（`followQuietHours = true`）：复用通知偏好中的免打扰时段（默认 `23:00 – 08:00`），仅当用户明确开启「免打扰穿透高危」时允许高危待拍板声提示；
   - **不干扰双路语音收音**：手机本机语音识别或录音进行时，原生层自动让渡音频会话，不抢占麦克风路由。

---

## 2. 19 组语义音色与触觉协同总表

每一条音效与 `PetHapticPattern` / `RearHapticKind` 共享统一语义键，确保视觉动画、线性马达触觉与窑瓷音效在 `< 10ms` 窗口内合拍发声：

| 语义键（`wireKey`） | 中文名 | 分类 | 音高 / 材质配方 | 时长 | 对应触觉 | 触发场景 |
| :--- | :--- | :--- | :--- | :---: | :--- | :--- |
| `pet_tap` | 轻触瓷音 | `interaction` | C5 白瓷轻叩 + 极轻指腹瞬态 | `130ms` | `petTap` | 轻触抚摸宠物、切换茶托 |
| `combo_tick_t2` | 连击升温 | `interaction` | D5 白瓷清叩（节流 ≥55ms） | `130ms` | `comboTickT2` | 连击 10+ 档单点 |
| `combo_tick_t3` | 琥珀连击 | `interaction` | E5 白瓷清叩 | `140ms` | `comboTickT3` | 连击 25+ 档单点 |
| `combo_tick_t4` | 窑火连击 | `interaction` | G5 双叩 + 暖陶铃泛音 | `160ms` | `comboTickT4` | 连击 50+ 档单点 |
| `combo_tick_t5` | 满格清响 | `interaction` | A5 双叩 + 五度星芒泛音 | `190ms` | `comboTickT5` | 连击 99+ 满格脉冲 |
| `pet_combo` | 连戳撒娇 | `interaction` | E5 → A5 双音雀鸣瓷铃 | `250ms` | `petCombo` | 连击里程碑 / 开心撒娇 |
| `care_feed` | 喂食满足 | `interaction` | A4 木石轻碗 + D5 → E5 满足收音 | `290ms` | `careFeed` | 喂食正餐、零食、用药、窑茶 |
| `care_clean` | 水釉清洁 | `interaction` | G5 → C6 → E6 上滑水釉泛音 | `320ms` | `careClean` | 清洁打理、导出成功反馈 |
| `coin_drop` | 金币落袋 | `celebration` | G5 → B5 → D6 三连釉币清响 | `340ms` | `coinDrop` | 领取金币、签到、兑换、明信片 |
| `hold_tick_light` | 蓄力刻度·轻 | `decision` | F4 轻木石棘轮刻度 | `95ms` | `holdTickLight` | 主屏高危长按起按 / 25% 刻度 |
| `hold_tick_medium` | 蓄力刻度·中 | `decision` | A4 中木石棘轮刻度 | `95ms` | `holdTickMedium` | 主屏高危长按 50% / 背屏预备 |
| `hold_tick_strong` | 蓄力刻度·强 | `decision` | C5 实木石棘轮刻度 | `95ms` | `holdTickStrong` | 主屏高危长按 75% 临界刻度 |
| `hold_confirm` | 高危确认锁定 | `decision` | C4 木石锚点 + C5/G5 笃定合鸣 | `340ms` | `holdConfirm` | 高危长按 1s 锁定 / 背屏二次确认 |
| `decision_arrive` | 待拍板轻唤 | `decision` | C5 → G5 柔和暖琥珀双音 | `380ms` | `petTap` | 常规 / 中风险 Agent 待拍板到达 |
| `decision_high_risk` | 高危双叩警示 | `decision` | E4 → B3 低沉克制双叩 | `360ms` | `holdTickStrong` | `high / critical` 待拍板到达 |
| `decision_deny` | 拒绝与取消 | `decision` | D4 → A3 下沉木石轻顿 | `220ms` | `decisionDeny` | 拒绝决策、蓄力中止、库存不足 |
| `sick_shiver` | 虚弱轻颤 | `interaction` | A3 → G#3 轻柔空灵微鸣 | `270ms` | `sickShiver` | 虚弱状态轻触提醒 |
| `level_up` | 成长晋级清响 | `celebration` | C5-E5-G5-A5-C6 五声窑瓷琶音 | `820ms` | `levelUp` | 升级、跨阶晋升、成就与周匣 |
| `sync_pulse` | 跨端连线握手 | `decision` | G5 → C6 极简晶体双音 | `250ms` | `petTap` | Mac 协同桥接连线成功 |

---

## 3. 多端工程实现与边界约束

### 3.1 音频资产生成管线（零第三方 DSP 依赖）

- 脚本：[`scripts/build-sound-assets.py`](../scripts/build-sound-assets.py)（`pnpm build:sounds`）
- 产物：`apps/mobile/assets/sounds/sfx_<wireKey>.wav`（44.1 kHz / 16-bit / 单声道 PCM）+ `manifest.json`
- 全套 19 条音效合计约 **440 KB**，确定性可复现，直接由 Flutter 资产管线统一打包给 Android 与 iOS，无重复拷贝。

### 3.2 主屏 App（`apps/mobile` · 零新增重型三方插件）

- **偏好存储（不污染跨端快照协议）**：
  - `SoundPreferences` 属于手机端本机设置，以 `sound_preferences` 键存入既有 `pocket_pet.db` 的 `app_preferences` 表，**不修改 `packages/protocol/types.ts` 与 `golden-cases.json`**。
- **Dart 编排层**：
  - `lib/services/sound_models.dart`：定义 `PetSoundCue`、`PetSoundCategory`、`SoundPreferences` 与连击音高映射函数 `comboTapSoundFor()`；
  - `lib/services/sound_director.dart`：全局 `SoundDirector.instance`，统一处理总开关、分类开关、音量增益、免打扰判断、`55ms` 连击防粘连节流、里程碑抢占以及设置页试听（`preview()`）。
- **Android 极薄原生层**：
  - `CeramicSoundPlayer.kt`：基于 `android.media.SoundPool`（`maxStreams = 6`，`USAGE_ASSISTANCE_SONIFICATION`），通过 `assets.openFd("flutter_assets/assets/sounds/sfx_<key>.wav")` 懒加载与缓存，支持 `AudioManager.ringerMode` 静音检测；
  - 经既有 `MethodChannel('com.pocketpet/native_bridge')` 暴露 `playSoundCue` / `preloadSoundCues`。
- **iOS 极薄原生层**：
  - `AppDelegate.swift` 内置轻量 `AVAudioPlayer` 池，通过 `FlutterDartProject.lookupKey(forAsset:)` 解析 Flutter 资产路径；
  - 播放前按 `AVAudioSession.Category.ambient` + `.mixWithOthers` 配置，天然遵循物理静音键且不打断音乐，且在 `voiceCaptureActive == true` 时自动让渡不抢占录音通道。

### 3.3 小米 17 Pro 背屏（`apps/rearscreen`）

- 严守单文件离线与低体积红线：**不向 `apps/rearscreen/dist/index.html` 内联任何 Base64 WAV**。
- 在 `apps/rearscreen/src/sound.ts` 使用极简纯 **Web Audio API 物理模态合成器**（< 4 KB），复刻同一套五声白瓷与暖琥珀陶铃配方：
  - **桌面 1:1 模拟器**：默认开启（首次点击手势自动解锁 `AudioContext`），并在右侧控制台提供「窑瓷音效」一键开关与音色遥测；
  - **小米 17 Pro 真机 MAML 运行时**：默认静音（遵循副屏安静陪伴与低功耗原则，待真机实测确认音频路由策略后再决定是否开放配置）。

### 3.4 交互式音效设计展板

- [`design/sound-lab.html`](../design/sound-lab.html)：纯单页方向 A 声学设计实验室，支持浏览器直接试听全部 19 组窑瓷音色、切换瓷白/纯黑双画布视角、对比触觉时间轴与模态频谱参数。
