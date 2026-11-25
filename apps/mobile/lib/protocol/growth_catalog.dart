import 'models.dart';

/// 单件 3D 服饰与微配饰目录元数据（成长档案、商场橱窗与试妆工坊共用唯一真相源）
class AccessoryCatalogItem {
  const AccessoryCatalogItem({
    required this.slot,
    required this.value,
    required this.name,
    required this.assetPath,
    required this.requiredTier,
  });

  /// 0 头部 / 1 面部 / 2 颈部与身饰
  final int slot;
  final int value;
  final String name;
  final String assetPath;
  final int requiredTier;

  String get unlockHint => switch (requiredTier) {
        1 => 'LV.15',
        2 => 'LV.20',
        3 => 'LV.30',
        _ => 'LV.1',
      };
}

// 窑变与阶位的 UI 文案及 3D 服饰/配饰资产索引真相源（主屏使用；跨端基础名称见 packages/protocol/types.ts）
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

  /// 3D 棚拍透明服饰与微配饰资源（12 件全覆盖，与主屏贴合层共用同一真相源）
  static const List<String?> headAccessoryAssets = [
    null,
    'assets/accessories/head_1_headphones.png',
    'assets/accessories/head_2_beret.png',
    'assets/accessories/head_3_bucket_hat.png',
    'assets/accessories/head_4_crown.png',
  ];
  static const List<String?> faceAccessoryAssets = [
    null,
    'assets/accessories/face_1_glasses.png',
    'assets/accessories/face_2_monocle.png',
    'assets/accessories/face_3_shades.png',
  ];
  static const List<String?> neckAccessoryAssets = [
    null,
    'assets/accessories/neck_1_scarf.png',
    'assets/accessories/neck_2_pendant.png',
    'assets/accessories/neck_3_bowtie.png',
    'assets/accessories/neck_4_cape.png',
    'assets/accessories/neck_5_bandana.png',
  ];

  static const List<String> headAccessoryNames = [
    '不佩戴',
    '钛金微耳机',
    '暖燕麦贝雷帽',
    '织纹渔夫帽',
    '窑金小冠冕',
  ];
  static const List<String> faceAccessoryNames = [
    '不佩戴',
    '香槟钛金细框圆镜',
    '钛金单片镜',
    '茶雾圆墨镜',
  ];
  static const List<String> neckAccessoryNames = [
    '不佩戴',
    '针织围巾 + 琥珀铃',
    '细绳琥珀坠',
    '迷你领结',
    '羊绒小披肩',
    '墨陶三角方巾',
  ];

  /// 全部 12 件 3D 服饰与微配饰完整目录（兼顾初成即可试戴与高阶荣耀解锁）
  static const List<AccessoryCatalogItem> accessoryCatalog = [
    // 原有 6 件保持原有顺序与门槛，确保旧有测试与用户心智完全连续
    AccessoryCatalogItem(
      slot: 0,
      value: 1,
      name: '钛金微耳机',
      assetPath: 'assets/accessories/head_1_headphones.png',
      requiredTier: 1,
    ),
    AccessoryCatalogItem(
      slot: 0,
      value: 2,
      name: '暖燕麦贝雷帽',
      assetPath: 'assets/accessories/head_2_beret.png',
      requiredTier: 2,
    ),
    AccessoryCatalogItem(
      slot: 0,
      value: 3,
      name: '织纹渔夫帽',
      assetPath: 'assets/accessories/head_3_bucket_hat.png',
      requiredTier: 0,
    ),
    AccessoryCatalogItem(
      slot: 0,
      value: 4,
      name: '窑金小冠冕',
      assetPath: 'assets/accessories/head_4_crown.png',
      requiredTier: 3,
    ),
    AccessoryCatalogItem(
      slot: 1,
      value: 1,
      name: '香槟钛金细框圆镜',
      assetPath: 'assets/accessories/face_1_glasses.png',
      requiredTier: 2,
    ),
    AccessoryCatalogItem(
      slot: 1,
      value: 2,
      name: '钛金单片镜',
      assetPath: 'assets/accessories/face_2_monocle.png',
      requiredTier: 1,
    ),
    AccessoryCatalogItem(
      slot: 1,
      value: 3,
      name: '茶雾圆墨镜',
      assetPath: 'assets/accessories/face_3_shades.png',
      requiredTier: 2,
    ),
    AccessoryCatalogItem(
      slot: 2,
      value: 1,
      name: '针织围巾 + 琥珀铃',
      assetPath: 'assets/accessories/neck_1_scarf.png',
      requiredTier: 1,
    ),
    AccessoryCatalogItem(
      slot: 2,
      value: 2,
      name: '细绳琥珀坠',
      assetPath: 'assets/accessories/neck_2_pendant.png',
      requiredTier: 2,
    ),
    AccessoryCatalogItem(
      slot: 2,
      value: 3,
      name: '迷你领结',
      assetPath: 'assets/accessories/neck_3_bowtie.png',
      requiredTier: 3,
    ),
    AccessoryCatalogItem(
      slot: 2,
      value: 4,
      name: '羊绒小披肩',
      assetPath: 'assets/accessories/neck_4_cape.png',
      requiredTier: 0,
    ),
    AccessoryCatalogItem(
      slot: 2,
      value: 5,
      name: '墨陶三角方巾',
      assetPath: 'assets/accessories/neck_5_bandana.png',
      requiredTier: 1,
    ),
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

  static int accessoryMaxForSlot(int slot) => switch (slot) {
        0 => accessoryHeadMax,
        1 => accessoryFaceMax,
        _ => accessoryNeckMax,
      };

  static int accessoryRequiredTier(int slot, int value) {
    if (value <= 0) return 0;
    for (final item in accessoryCatalog) {
      if (item.slot == slot && item.value == value) {
        return item.requiredTier;
      }
    }
    return 0;
  }

  static String accessoryName(int slot, int value) {
    final (names, max) = switch (slot) {
      0 => (headAccessoryNames, accessoryHeadMax),
      1 => (faceAccessoryNames, accessoryFaceMax),
      _ => (neckAccessoryNames, accessoryNeckMax),
    };
    return names[_clampIndex(value, max + 1)];
  }

  /// 槽位与序号对应的 3D 配饰 PNG；序号 0 表示不佩戴，返回 null
  static String? accessoryAsset(int slot, int value) {
    final (assets, max) = switch (slot) {
      0 => (headAccessoryAssets, accessoryHeadMax),
      1 => (faceAccessoryAssets, accessoryFaceMax),
      _ => (neckAccessoryAssets, accessoryNeckMax),
    };
    return assets[_clampIndex(value, max + 1)];
  }

  static String accessorySlotLabel(int slot) => switch (slot) {
        0 => '头部',
        1 => '面部',
        _ => '颈部与身饰',
      };

  static String evolutionPathLabel(PetStage stage, int path) =>
      stage == PetStage.adult ? pathName(path) : stageName(stage.riveIndex);
}
