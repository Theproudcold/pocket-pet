import '../protocol/models.dart';

/// 釉丸 3D 棚拍陶瓷主体的单源几何锚点规范（共用 172 单位坐标系）
///
/// 由 `scripts/build-pet-3d-sprites.py` 产出的 7 组 512×512 透明底 3D 陶瓷分件
/// 与动态五官（黑曜石玻璃瞳 / 暖琥珀雕塑喙）及 3D 配饰层统一参照此表对齐。
/// 独立为无绘制依赖的纯规格模块，避免 pet_3d_body_layer 与 pet_ceramic_painter 循环引用。
class Pet3dBodySpec {
  const Pet3dBodySpec({
    required this.asset,
    required this.stageScale,
    required this.spriteSizeUnits,
    required this.spriteOffsetYUnits,
    required this.faceCenterYUnits,
    required this.eyeSpacingUnits,
    required this.eyeRadiusUnits,
    required this.headTopYUnits,
    required this.neckYUnits,
  });

  final String asset;
  final double stageScale;
  final double spriteSizeUnits;
  final double spriteOffsetYUnits;
  final double faceCenterYUnits;
  final double eyeSpacingUnits;
  final double eyeRadiusUnits;
  final double headTopYUnits;
  final double neckYUnits;

  static const Pet3dBodySpec egg = Pet3dBodySpec(
    asset: 'assets/pet/body_egg.png',
    stageScale: 1.0,
    spriteSizeUnits: 128,
    spriteOffsetYUnits: 2,
    faceCenterYUnits: -18,
    eyeSpacingUnits: 17,
    eyeRadiusUnits: 7.4,
    headTopYUnits: -56,
    neckYUnits: 10,
  );

  static const Pet3dBodySpec baby = Pet3dBodySpec(
    asset: 'assets/pet/body_baby.png',
    stageScale: 0.88,
    spriteSizeUnits: 146,
    spriteOffsetYUnits: 2,
    faceCenterYUnits: -24,
    eyeSpacingUnits: 17.5,
    eyeRadiusUnits: 7.6,
    headTopYUnits: -50,
    neckYUnits: 8,
  );

  static const Pet3dBodySpec teen = Pet3dBodySpec(
    asset: 'assets/pet/body_teen.png',
    stageScale: 0.94,
    spriteSizeUnits: 158,
    spriteOffsetYUnits: -6,
    faceCenterYUnits: -20,
    eyeSpacingUnits: 15.5,
    eyeRadiusUnits: 6.8,
    headTopYUnits: -50,
    neckYUnits: 6,
  );

  static const Pet3dBodySpec adultPlain = Pet3dBodySpec(
    asset: 'assets/pet/body_adult_plain.png',
    stageScale: 1.0,
    spriteSizeUnits: 158,
    spriteOffsetYUnits: -4,
    faceCenterYUnits: -22,
    eyeSpacingUnits: 16.0,
    eyeRadiusUnits: 6.8,
    headTopYUnits: -48,
    neckYUnits: 6,
  );

  static const Pet3dBodySpec adultInk = Pet3dBodySpec(
    asset: 'assets/pet/body_adult_ink.png',
    stageScale: 1.0,
    spriteSizeUnits: 152,
    spriteOffsetYUnits: -2,
    faceCenterYUnits: -24,
    eyeSpacingUnits: 17.0,
    eyeRadiusUnits: 7.0,
    headTopYUnits: -50,
    neckYUnits: 6,
  );

  static const Pet3dBodySpec adultKintsugi = Pet3dBodySpec(
    asset: 'assets/pet/body_adult_kintsugi.png',
    stageScale: 1.0,
    spriteSizeUnits: 158,
    spriteOffsetYUnits: -5,
    faceCenterYUnits: -22,
    eyeSpacingUnits: 15.5,
    eyeRadiusUnits: 6.8,
    headTopYUnits: -50,
    neckYUnits: 6,
  );

  static const Pet3dBodySpec adultCloud = Pet3dBodySpec(
    asset: 'assets/pet/body_adult_cloud.png',
    stageScale: 1.0,
    spriteSizeUnits: 156,
    spriteOffsetYUnits: -5,
    faceCenterYUnits: -28,
    eyeSpacingUnits: 15.5,
    eyeRadiusUnits: 6.8,
    headTopYUnits: -52,
    neckYUnits: -2,
  );

  static Pet3dBodySpec of({
    required PetStage stage,
    int evolutionPath = 0,
  }) {
    switch (stage) {
      case PetStage.egg:
        return egg;
      case PetStage.baby:
        return baby;
      case PetStage.teen:
        return teen;
      case PetStage.adult:
        return switch (evolutionPath) {
          1 => adultInk,
          2 => adultKintsugi,
          3 => adultCloud,
          _ => adultPlain,
        };
    }
  }

  /// 所有 7 组 3D 陶瓷主体资产路径（用于测试校验与预热）
  static const List<String> allAssetPaths = [
    'assets/pet/body_egg.png',
    'assets/pet/body_baby.png',
    'assets/pet/body_teen.png',
    'assets/pet/body_adult_plain.png',
    'assets/pet/body_adult_ink.png',
    'assets/pet/body_adult_kintsugi.png',
    'assets/pet/body_adult_cloud.png',
  ];
}
