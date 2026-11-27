import 'dart:math' as math;

import '../protocol/models.dart';
import '../widgets/pet_ceramic_painter.dart';
import '../widgets/pet_stage_view.dart';

/// 一次完整的宠物自主随机动作脚本（视觉动作 + 临时表情 + 轻浮文案 + 时长）
/// 严守离线时间戳红线：只驱动纯视觉表现，绝不修改任何四维状态或存档数值。
class PetAutonomousAction {
  const PetAutonomousAction({
    required this.id,
    required this.label,
    required this.reaction,
    required this.face,
    required this.caption,
    required this.whisper,
    this.fxKind = PetFxKind.tap,
    this.faceDurationMs = 1500,
    this.showFxOverlay = false,
  });

  final String id;
  final String label;
  final PetReactionKind reaction;
  final PetFaceOverride face;

  /// 客厅舞台上方轻飘短语（简洁克制，自动消散）
  final String caption;

  /// 桌面无边框浮宠顶部的轻语气泡文案
  final String whisper;

  final PetFxKind fxKind;
  final int faceDurationMs;

  /// 是否叠加舞台光环粒子（默认 false，保持常态温润克制）
  final bool showFxOverlay;
}

/// 跨端统一的宠物自主随机动作引擎（同时服务 Android / iOS 客厅与 macOS 工作台 / 自由桌宠）
abstract final class PetAutonomyEngine {
  /// 供桌面右键「互动表演」与主动触发复用的 12 组标准随机动作目录
  static const List<PetAutonomousAction> trickCatalog = [
    PetAutonomousAction(
      id: 'headpat',
      label: '摸摸头',
      reaction: PetReactionKind.headpat,
      face: PetFaceOverride.cozy,
      caption: '蹭蹭手心~',
      whisper: '摸摸头最舒服啦~',
      faceDurationMs: 1200,
    ),
    PetAutonomousAction(
      id: 'stretch',
      label: '伸大懒腰',
      reaction: PetReactionKind.stretch,
      face: PetFaceOverride.drowsy,
      caption: '伸个大懒腰~',
      whisper: '伸个大懒腰~ 记得活动下肩膀',
      faceDurationMs: 1450,
    ),
    PetAutonomousAction(
      id: 'yawn',
      label: '打大哈欠',
      reaction: PetReactionKind.yawn,
      face: PetFaceOverride.drowsy,
      caption: '哈欠~~',
      whisper: '唔啊…打了个圆圆的哈欠',
      faceDurationMs: 1650,
    ),
    PetAutonomousAction(
      id: 'doze',
      label: '打盹小憩',
      reaction: PetReactionKind.doze,
      face: PetFaceOverride.drowsy,
      caption: '小眯一会儿…',
      whisper: '点着脑袋打了个小盹…呀，没睡着！',
      faceDurationMs: 2100,
    ),
    PetAutonomousAction(
      id: 'sneeze',
      label: '小喷嚏',
      reaction: PetReactionKind.sneeze,
      face: PetFaceOverride.shy,
      caption: '啊啾~',
      whisper: '啊啾~ 是谁在想我呀',
      faceDurationMs: 1350,
    ),
    PetAutonomousAction(
      id: 'hum',
      label: '哼着小曲',
      reaction: PetReactionKind.hum,
      face: PetFaceOverride.happySquint,
      caption: '哼着小曲~',
      whisper: '啦啦啦~ 哼着小曲陪你',
      faceDurationMs: 1900,
    ),
    PetAutonomousAction(
      id: 'flutter',
      label: '扑棱小飞',
      reaction: PetReactionKind.flutter,
      face: PetFaceOverride.sparkle,
      caption: '扑棱扑棱~',
      whisper: '拍拍小翅膀原地起飞半厘米！',
      faceDurationMs: 1450,
    ),
    PetAutonomousAction(
      id: 'look_around',
      label: '东张西望',
      reaction: PetReactionKind.lookAround,
      face: PetFaceOverride.sparkle,
      caption: '左右看看…',
      whisper: '东张西望，看看附近有没有好吃的',
      faceDurationMs: 1950,
    ),
    PetAutonomousAction(
      id: 'wander',
      label: '原地踱步',
      reaction: PetReactionKind.wander,
      face: PetFaceOverride.happySquint,
      caption: '溜达一圈~',
      whisper: '哒哒哒，散步活动下小脚丫',
      faceDurationMs: 2450,
    ),
    PetAutonomousAction(
      id: 'ponder',
      label: '歪头沉思',
      reaction: PetReactionKind.ponder,
      face: PetFaceOverride.wink,
      caption: '嗯…我想想',
      whisper: '歪头思考鹅生…今天适合干点啥呢',
      faceDurationMs: 1750,
    ),
    PetAutonomousAction(
      id: 'nuzzle',
      label: '暖心撒娇',
      reaction: PetReactionKind.nuzzle,
      face: PetFaceOverride.cozy,
      caption: '贴贴~',
      whisper: '靠过来暖呼呼地贴贴~',
      faceDurationMs: 1550,
    ),
    PetAutonomousAction(
      id: 'dance',
      label: '跳小舞步',
      reaction: PetReactionKind.dance,
      face: PetFaceOverride.wink,
      caption: '哒哒哒~',
      whisper: '哒哒哒~ 给你跳支小舞步',
      fxKind: PetFxKind.dressUp,
      faceDurationMs: 1450,
      showFxOverlay: true,
    ),
    PetAutonomousAction(
      id: 'roll',
      label: '俏皮打滚',
      reaction: PetReactionKind.roll,
      face: PetFaceOverride.dizzy,
      caption: '打个小滚~',
      whisper: '骨碌骨碌，在原地打个小滚~',
      faceDurationMs: 1400,
    ),
    PetAutonomousAction(
      id: 'fluff',
      label: '蓬松抖羽',
      reaction: PetReactionKind.fluff,
      face: PetFaceOverride.cozy,
      caption: '蓬松暖呼呼',
      whisper: '抖抖瓷釉羽毛，变身圆团子',
      faceDurationMs: 1350,
    ),
    PetAutonomousAction(
      id: 'twirl',
      label: '旋风转圈',
      reaction: PetReactionKind.twirl,
      face: PetFaceOverride.proud,
      caption: '转个圈圈!',
      whisper: '优雅转一圈，釉面闪闪发光~',
      fxKind: PetFxKind.dressUp,
      faceDurationMs: 1400,
      showFxOverlay: true,
    ),
    PetAutonomousAction(
      id: 'bow',
      label: '礼貌鞠躬',
      reaction: PetReactionKind.bow,
      face: PetFaceOverride.proud,
      caption: '多谢款待~',
      whisper: '向主人行个礼，今天也要顺顺利利',
      faceDurationMs: 1350,
    ),
    PetAutonomousAction(
      id: 'peek',
      label: '探头张望',
      reaction: PetReactionKind.peek,
      face: PetFaceOverride.sparkle,
      caption: '偷瞄一眼~',
      whisper: '探出小脑袋看看你在忙什么呀？',
      faceDurationMs: 1350,
    ),
    PetAutonomousAction(
      id: 'toss',
      label: '开心蹦高',
      reaction: PetReactionKind.toss,
      face: PetFaceOverride.wow,
      caption: '起飞啦!',
      whisper: '咻一下蹦高高！',
      fxKind: PetFxKind.coinReward,
      faceDurationMs: 1250,
      showFxOverlay: true,
    ),
  ];

  /// 按动作 id 精确查找表演脚本（支持右键菜单与测试定向触发）
  static PetAutonomousAction? findById(String id) {
    for (final action in trickCatalog) {
      if (action.id == id) return action;
    }
    return null;
  }

  /// 依据当前宠物阶段、状态、伴工情况、时段与防重复窗口挑选下一次随机动作
  static PetAutonomousAction pickNext({
    required PocketPetSnapshot snapshot,
    required math.Random random,
    List<String> recentIds = const [],
    int? hourOfDay,
  }) {
    final name = snapshot.pet.name;

    // 1. 雏蛋阶段：仅执行符合瓷蛋物理形态的轻晃、微跳、小憩动作
    if (snapshot.pet.stage == PetStage.egg) {
      final eggPool = [
        const PetAutonomousAction(
          id: 'egg_wobble',
          label: '轻晃蛋壳',
          reaction: PetReactionKind.fluff,
          face: PetFaceOverride.cozy,
          caption: '蛋壳晃了晃~',
          whisper: '蛋壳微微晃了晃，里面暖呼呼的',
        ),
        const PetAutonomousAction(
          id: 'egg_hop',
          label: '轻蹦一下',
          reaction: PetReactionKind.hop,
          face: PetFaceOverride.sparkle,
          caption: '咚地一跳!',
          whisper: '小瓷蛋开心地轻蹦了一下',
        ),
        const PetAutonomousAction(
          id: 'egg_peek',
          label: '翻个小身',
          reaction: PetReactionKind.peek,
          face: PetFaceOverride.happySquint,
          caption: '翻个身~',
          whisper: '里面好像偷偷翻了个身',
        ),
        const PetAutonomousAction(
          id: 'egg_doze',
          label: '暖眠蓄力',
          reaction: PetReactionKind.doze,
          face: PetFaceOverride.drowsy,
          caption: '静静蓄力中…',
          whisper: '正在蛋壳里安稳打盹积攒暖意',
        ),
      ];
      return _pickAvoidingRecent(eggPool, recentIds, random);
    }

    // 2. 虚弱 / 生病态：克制轻柔的提醒动作，避免生病时过度欢脱
    if (snapshot.stats.isSick) {
      final sickPool = [
        PetAutonomousAction(
          id: 'sick_sneeze',
          label: '轻打喷嚏',
          reaction: PetReactionKind.sneeze,
          face: PetFaceOverride.drowsy,
          caption: '啊啾…有点冷',
          whisper: '$name打了声小喷嚏，喂颗药丸好不好…',
          faceDurationMs: 1500,
        ),
        PetAutonomousAction(
          id: 'sick_doze',
          label: '虚弱犯困',
          reaction: PetReactionKind.doze,
          face: PetFaceOverride.drowsy,
          caption: '没太有精神…',
          whisper: '$name有点虚弱，轻轻照料一下吧',
          faceDurationMs: 1900,
        ),
        PetAutonomousAction(
          id: 'sick_peek',
          label: '委屈抬头',
          reaction: PetReactionKind.peek,
          face: PetFaceOverride.shy,
          caption: '抱抱我…',
          whisper: '有点不舒服，想要主人摸摸头',
          faceDurationMs: 1450,
        ),
      ];
      return _pickAvoidingRecent(sickPool, recentIds, random);
    }

    // 3. 情境感知加权池（保留日常趣味动作的同时，按饥饿/清洁/伴工/日程/深夜自然倾斜）
    final weighted = <({PetAutonomousAction action, int weight})>[];

    if (snapshot.stats.hunger <= 35) {
      weighted.addAll([
        (
          action: const PetAutonomousAction(
            id: 'hungry_hop',
            label: '饿肚小跳',
            reaction: PetReactionKind.hop,
            face: PetFaceOverride.wow,
            caption: '肚子咕咕叫~',
            whisper: '肚子咕咕叫啦，想吃一顿热乎正餐',
          ),
          weight: 5,
        ),
        (
          action: const PetAutonomousAction(
            id: 'hungry_peek',
            label: '偷瞄饭碗',
            reaction: PetReactionKind.peek,
            face: PetFaceOverride.sparkle,
            caption: '开饭了吗?',
            whisper: '偷偷瞄一眼饭碗…现在能吃小零食吗',
          ),
          weight: 4,
        ),
        (
          action: const PetAutonomousAction(
            id: 'hungry_ponder',
            label: '馋嘴发呆',
            reaction: PetReactionKind.ponder,
            face: PetFaceOverride.drowsy,
            caption: '想吃暖粥…',
            whisper: '正在认真思考下一顿吃什么好',
          ),
          weight: 3,
        ),
      ]);
    }

    if (snapshot.events.poopCount > 0 || snapshot.stats.hygiene <= 40) {
      weighted.addAll([
        (
          action: const PetAutonomousAction(
            id: 'dirty_fluff',
            label: '抖抖灰尘',
            reaction: PetReactionKind.fluff,
            face: PetFaceOverride.shy,
            caption: '抖抖灰尘~',
            whisper: '身边有点小灰尘，帮我清理打理一下吧~',
          ),
          weight: 5,
        ),
        (
          action: const PetAutonomousAction(
            id: 'dirty_sneeze',
            label: '灰尘喷嚏',
            reaction: PetReactionKind.sneeze,
            face: PetFaceOverride.shy,
            caption: '啊啾~ 有点灰',
            whisper: '啊啾~ 清理一下客厅会更舒服喔',
          ),
          weight: 4,
        ),
      ]);
    }

    if (snapshot.agentBridge.connected && snapshot.agentBridge.activeCount > 0) {
      final summary = snapshot.agentBridge.currentTaskSummary?.trim();
      weighted.addAll([
        (
          action: PetAutonomousAction(
            id: 'agent_ponder',
            label: '伴工盯梢',
            reaction: PetReactionKind.ponder,
            face: PetFaceOverride.proud,
            caption: '盯梢中…',
            whisper: summary != null && summary.isNotEmpty
                ? '伴工盯梢中 · $summary'
                : '正在陪你盯 Agent 进度，安心写代码~',
            fxKind: PetFxKind.syncPulse,
          ),
          weight: 4,
        ),
        (
          action: const PetAutonomousAction(
            id: 'agent_look',
            label: '巡检进度',
            reaction: PetReactionKind.lookAround,
            face: PetFaceOverride.sparkle,
            caption: '巡检代码~',
            whisper: '左右巡检一下任务日志，一切稳稳的',
          ),
          weight: 3,
        ),
        (
          action: const PetAutonomousAction(
            id: 'agent_bow',
            label: '加油打气',
            reaction: PetReactionKind.bow,
            face: PetFaceOverride.happySquint,
            caption: '辛苦啦~',
            whisper: '写代码辛苦啦，喝口水歇一歇吧',
          ),
          weight: 3,
        ),
      ]);
    }

    if (snapshot.activity.type != PetActivityType.idle) {
      final label = snapshot.activity.label?.trim();
      weighted.add((
        action: PetAutonomousAction(
          id: 'activity_cheer',
          label: '日程活力',
          reaction: PetReactionKind.wander,
          face: PetFaceOverride.sparkle,
          caption: label != null && label.isNotEmpty ? label : '日程进行中~',
          whisper: label != null && label.isNotEmpty
              ? '$label，马上满载而归~'
              : '外出日程进展顺利，很快就回来啦',
        ),
        weight: 4,
      ));
    }

    final hour = hourOfDay ?? DateTime.now().hour;
    final isLateNight = hour >= 23 || hour < 6;

    // 常规全套灵动随机动作（按时段微调权重：深夜偏安静慵懒，白天偏灵动活泼）
    final normalEntries = <({String id, int weight})>[
      (id: 'stretch', weight: isLateNight ? 4 : 3),
      (id: 'yawn', weight: isLateNight ? 5 : 2),
      (id: 'doze', weight: isLateNight ? 6 : 2),
      (id: 'sneeze', weight: 2),
      (id: 'hum', weight: isLateNight ? 3 : 4),
      (id: 'flutter', weight: isLateNight ? 1 : 3),
      (id: 'look_around', weight: 4),
      (id: 'wander', weight: isLateNight ? 1 : 4),
      (id: 'ponder', weight: 3),
      (id: 'nuzzle', weight: isLateNight ? 4 : 3),
      (id: 'dance', weight: isLateNight ? 1 : 3),
      (id: 'roll', weight: isLateNight ? 1 : 2),
      (id: 'fluff', weight: 3),
      (id: 'twirl', weight: isLateNight ? 1 : 2),
      (id: 'bow', weight: 2),
      (id: 'peek', weight: 3),
    ];

    for (final entry in normalEntries) {
      final found = findById(entry.id);
      if (found != null) {
        weighted.add((action: found, weight: entry.weight));
      }
    }

    // 过滤最近已执行过的动作，杜绝连续撞车；若全被过滤则回退完整池
    final filtered = weighted
        .where((e) => !recentIds.contains(e.action.id))
        .toList(growable: false);
    final pool = filtered.isNotEmpty ? filtered : weighted;

    final totalWeight = pool.fold<int>(0, (sum, e) => sum + e.weight);
    var cursor = random.nextInt(math.max(1, totalWeight));
    for (final entry in pool) {
      cursor -= entry.weight;
      if (cursor < 0) return entry.action;
    }
    return pool.last.action;
  }

  /// 从标准表演目录随机挑一个（避开最近几次，供右键「随机表演一个」等主动触发使用）
  static PetAutonomousAction pickRandomTrick({
    required math.Random random,
    List<String> recentIds = const [],
  }) {
    return _pickAvoidingRecent(trickCatalog, recentIds, random);
  }

  static PetAutonomousAction _pickAvoidingRecent(
    List<PetAutonomousAction> pool,
    List<String> recentIds,
    math.Random random,
  ) {
    final fresh = pool
        .where((a) => !recentIds.contains(a.id))
        .toList(growable: false);
    final candidates = fresh.isNotEmpty ? fresh : pool;
    return candidates[random.nextInt(candidates.length)];
  }
}
