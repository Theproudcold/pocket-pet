import 'models.dart';

// 窑变与阶位的 UI 文案真相源（主屏使用；背屏 growthCatalog.ts 保持同一套命名）
abstract final class GrowthCatalog {
  static const List<String> stageNames = ['暖釉瓷蛋', '初生雏雀', '少年团雀', '成年窑变'];

  static const List<String> pathNames = [
    '素釉 · 晨雀',
    '墨窑 · 守夜枭雀',
    '金缮 · 晴冠雀',
    '云团 · 静眠雀',
  ];

  static const List<String> pathTriggers = [
    '均衡陪伴 · 默认线',
    '高频伴工 / 深夜拍板',
    '高频喂养 / 语音聊宠',
    '佛系挂机 / 低打扰',
  ];

  static const List<String> pathDescriptions = [
    '标准白瓷双簇羽冠 + 暖琥珀胸扣微珠。作息与喂养、伴工均衡时自然成型，最温润纯净。',
    '耳簇化作雕塑小枭耳，翼尾覆深石墨窑变釉，自带琥珀星环微珠。适合高频连 Mac 伴工与夜猫子开发者。',
    '暖米玉温润釉面、舒展三瓣冠羽与腹际一道极细琥珀金缮细纹。常抚摸、按时投喂与语音对话时解锁。',
    '更圆扁软糯的云朵轮廓、蓬松云领与柔卷呆毛。适合安静挂在背屏少打扰、主打低功耗陪伴的风格。',
  ];

  static const List<String> tierNames = ['初成', '釉华', '器灵', '传世'];
  static const List<String> tierLevelHints = [
    'LV.1 · 初成',
    'LV.15 · 釉华',
    'LV.20 · 器灵',
    'LV.30 · 传世',
  ];

  static const List<String> headAccessoryNames = ['不佩戴', '钛金微耳机', '暖燕麦贝雷帽'];
  static const List<String> faceAccessoryNames = ['不佩戴', '香槟钛金细框圆镜'];
  static const List<String> neckAccessoryNames = [
    '不佩戴',
    '针织围巾 + 琥珀铃',
    '细绳琥珀坠',
    '迷你领结',
  ];

  /// 七个成长节点（按等级严格递增）：蛋、雏雀、少年、成年窑变、釉华、器灵、传世
  static const List<String> timelineNodes = [
    '暖釉瓷蛋',
    '初生雏雀',
    '少年团雀',
    '成年窑变 LV.10',
    '釉华 LV.15',
    '器灵 LV.20',
    '传世 LV.30',
  ];

  /// 与 [timelineNodes] 一一对应的解锁等级，供时间线高亮与进度判断
  static const List<int> timelineNodeLevels = [1, 2, 5, 10, 15, 20, 30];

  static int _clampIndex(int value, int length) {
    if (value < 0) return 0;
    if (value >= length) return length - 1;
    return value;
  }

  static String stageName(int riveIndex) =>
      stageNames[_clampIndex(riveIndex, stageNames.length)];

  static String pathName(int path) {
    final index = _clampIndex(path, pathNames.length);
    return pathNames[index];
  }

  static String pathTrigger(int path) {
    final index = _clampIndex(path, pathTriggers.length);
    return pathTriggers[index];
  }

  static String pathDescription(int path) {
    final index = _clampIndex(path, pathDescriptions.length);
    return pathDescriptions[index];
  }

  static String tierName(int tier) {
    final index = _clampIndex(tier, tierNames.length);
    return tierNames[index];
  }

  static String accessoryName(int slot, int value) {
    final (names, max) = switch (slot) {
      0 => (headAccessoryNames, 2),
      1 => (faceAccessoryNames, 1),
      _ => (neckAccessoryNames, 3),
    };
    return names[_clampIndex(value, max + 1)];
  }

  static String accessorySlotLabel(int slot) => switch (slot) {
        0 => '头部',
        1 => '面部',
        _ => '颈部',
      };

  static String evolutionPathLabel(PetStage stage, int path) =>
      stage == PetStage.adult ? pathName(path) : stageName(stage.riveIndex);
}
