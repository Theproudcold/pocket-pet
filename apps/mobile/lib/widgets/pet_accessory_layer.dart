import 'package:flutter/material.dart';

import '../protocol/models.dart';
import 'pet_3d_body_layer.dart';

/// 3D 棚拍透明微配饰贴合层
///
/// 与 [Pet3dBodyLayer] 及 [MatteCeramicPetPainter] 共用 172 单位坐标系：图层由
/// PetStageView 放在与宠物本体同一棵变换树内，因此呼吸、缩放、果冻挤压、头部微倾与
/// lookOffset 视差都会自动同步，不需要逐帧手工计算配饰位置。
class PetAccessoryLayer extends StatelessWidget {
  const PetAccessoryLayer({
    super.key,
    required this.accessories,
    required this.stage,
    required this.size,
    this.evolutionPath = 0,
    this.lookOffset = Offset.zero,
    this.isDarkCanvas = false,
  });

  final PetAccessories accessories;
  final PetStage stage;

  /// 与宠物 CustomPaint 完全一致的画布边长
  final double size;

  /// 成年窑变分支 0~3，用于按不同 3D 雕塑头顶与眼线锚点精确贴合配饰
  final int evolutionPath;

  /// 与绘制器同源的注视偏移（单位坐标）
  final Offset lookOffset;

  final bool isDarkCanvas;

  /// 与 Pet3dBodySpec 的阶段缩放保持一致
  static double stageScaleFor(PetStage stage) =>
      Pet3dBodySpec.of(stage: stage).stageScale;

  @override
  Widget build(BuildContext context) {
    if (stage == PetStage.egg) return const SizedBox.shrink();

    final spec = Pet3dBodySpec.of(stage: stage, evolutionPath: evolutionPath);
    final unit = size / 172;
    final scale = spec.stageScale;
    final center = Offset(size / 2, size / 2 + size * 0.04);

    final placements = <_AccessoryPlacement>[
      if (accessories.neck > 0) _neckPlacement(accessories.neck, spec),
      if (accessories.head > 0) _headPlacement(accessories.head, spec),
      if (accessories.face > 0) _facePlacement(accessories.face, spec),
    ];

    return IgnorePointer(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final placement in placements)
            _positionedPiece(placement, unit, scale, center, isDarkCanvas),
        ],
      ),
    );
  }

  Widget _positionedPiece(
    _AccessoryPlacement placement,
    double unit,
    double scale,
    Offset center,
    bool isDarkCanvas,
  ) {
    final bbox = placement.bbox;
    final contentWidth = bbox.width;
    final contentHeight = bbox.height;
    if (contentWidth <= 0 || contentHeight <= 0) {
      return const SizedBox.shrink();
    }

    final targetWidth = placement.targetSize.width * unit * scale;
    final targetHeight = placement.targetSize.height * unit * scale;
    final imageWidth = targetWidth / contentWidth;
    final imageHeight = targetHeight / contentHeight;

    final targetCenter = center +
        Offset(
          (placement.center.dx + lookOffset.dx * placement.parallax.dx) *
              unit *
              scale,
          (placement.center.dy + lookOffset.dy * placement.parallax.dy) *
              unit *
              scale,
        );

    final left =
        targetCenter.dx - (bbox.left + contentWidth / 2) * imageWidth;
    final top =
        targetCenter.dy - (bbox.top + contentHeight / 2) * imageHeight;

    final pieces = <Widget>[
      if (placement.contactShadow) ...[
        Positioned(
          left: targetCenter.dx - targetWidth * placement.shadowWidth / 2,
          top: targetCenter.dy +
              targetHeight * placement.shadowDy -
              targetHeight * 0.16,
          width: targetWidth * placement.shadowWidth,
          height: targetHeight * 0.32,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  const Color(0xFF1C1B1A)
                      .withValues(alpha: isDarkCanvas ? 0.28 : 0.16),
                  const Color(0xFF1C1B1A).withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),
      ],
      Positioned(
        left: left,
        top: top,
        width: imageWidth,
        height: imageHeight,
        child: Image.asset(
          placement.asset,
          key: ValueKey('pet_accessory_${placement.asset}'),
          fit: BoxFit.fill,
          filterQuality: FilterQuality.high,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
        ),
      ),
    ];

    return Stack(clipBehavior: Clip.none, children: pieces);
  }

  static _AccessoryPlacement _headPlacement(int head, Pet3dBodySpec spec) =>
      switch (head) {
        // 拉丝香槟钛金头戴微耳机：去底影居中贴合头顶弧度，保持自然立体比例且不压眼睛
        1 => _AccessoryPlacement(
            asset: 'assets/accessories/head_1_headphones.png',
            center: Offset(0, spec.headTopYUnits - 12),
            targetSize: const Size(72, 60),
            bbox: const Rect.fromLTRB(0.105, 0.035, 0.893, 0.965),
          ),
        // 暖燕麦斜戴羊绒贝雷帽：还原自然高宽比向左上微倾，帽口下方留一层极柔接触投影
        2 => _AccessoryPlacement(
            asset: 'assets/accessories/head_2_beret.png',
            center: Offset(-2.5, spec.headTopYUnits - 10),
            targetSize: const Size(74, 50),
            bbox: const Rect.fromLTRB(0.035, 0.168, 0.965, 0.836),
            contactShadow: true,
            shadowDy: 0.42,
            shadowWidth: 0.9,
          ),
        // 暖燕麦粗纺棉麻渔夫帽：微扣额顶且帽檐高于眼线，保持自然帽筒比例
        3 => _AccessoryPlacement(
            asset: 'assets/accessories/head_3_bucket_hat.png',
            center: Offset(0, spec.headTopYUnits - 12),
            targetSize: const Size(84, 54),
            bbox: const Rect.fromLTRB(0.035, 0.186, 0.965, 0.814),
            contactShadow: true,
            shadowDy: 0.44,
            shadowWidth: 0.92,
          ),
        // 拉丝香槟钛金三峰窑金小冠冕：居中轻落顶心，顶缀暖琥珀圆珠
        _ => _AccessoryPlacement(
            asset: 'assets/accessories/head_4_crown.png',
            center: Offset(0, spec.headTopYUnits - 13),
            targetSize: const Size(48, 38),
            bbox: const Rect.fromLTRB(0.035, 0.129, 0.965, 0.869),
            contactShadow: true,
            shadowDy: 0.48,
            shadowWidth: 0.78,
          ),
      };

  static _AccessoryPlacement _facePlacement(int face, Pet3dBodySpec spec) =>
      switch (face) {
        // 香槟钛金极细圆框眼镜：按双镜片真实几何中心补偿右侧镜腿偏移，精准锁住双眼并同步视差
        1 => () {
            final targetWidth = spec.eyeSpacingUnits * 4.84;
            final targetHeight = targetWidth / 2.795;
            return _AccessoryPlacement(
              asset: 'assets/accessories/face_1_glasses.png',
              center: Offset(targetWidth * 0.127, spec.faceCenterYUnits + 0.3),
              targetSize: Size(targetWidth, targetHeight),
              bbox: const Rect.fromLTRB(0.035, 0.334, 0.965, 0.666),
              parallax: const Offset(1, 1),
            );
          }(),
        // 拉丝香槟钛金链式单片镜：按圆形镜框实测中心对准右眼，极细链条顺脸颊垂落琥珀珠
        2 => _AccessoryPlacement(
            asset: 'assets/accessories/face_2_monocle.png',
            center: Offset(spec.eyeSpacingUnits - 1.7, spec.faceCenterYUnits + 10.0),
            targetSize: const Size(32, 54),
            bbox: const Rect.fromLTRB(0.223, 0.035, 0.775, 0.965),
            parallax: const Offset(1, 1),
          ),
        // 深石墨黑陶圆框茶雾墨镜：贴合双眼中心，透出极柔琥珀茶影
        _ => _AccessoryPlacement(
            asset: 'assets/accessories/face_3_shades.png',
            center: Offset(0, spec.faceCenterYUnits),
            targetSize: const Size(76, 26),
            bbox: const Rect.fromLTRB(0.035, 0.34, 0.965, 0.658),
            parallax: const Offset(1, 1),
          ),
      };

  static _AccessoryPlacement _neckPlacement(int neck, Pet3dBodySpec spec) =>
      switch (neck) {
        // 暖燕麦针织微围巾 + 高光琥珀铃：还原针织立体垂感，不压扁圆铃铛
        1 => _AccessoryPlacement(
            asset: 'assets/accessories/neck_1_scarf.png',
            center: Offset(0, spec.neckYUnits + 16),
            targetSize: const Size(68, 66),
            bbox: const Rect.fromLTRB(0.121, 0.035, 0.879, 0.965),
            contactShadow: true,
            shadowDy: 0.34,
            shadowWidth: 0.94,
          ),
        // 米白编织细绳 + 琥珀坠：去底影并下移避让圆喙
        2 => _AccessoryPlacement(
            asset: 'assets/accessories/neck_2_pendant.png',
            center: Offset(0, spec.neckYUnits + 18),
            targetSize: const Size(58, 60),
            bbox: const Rect.fromLTRB(0.055, 0.035, 0.945, 0.965),
            contactShadow: true,
            shadowDy: 0.46,
            shadowWidth: 0.52,
          ),
        // 黑陶 / 暖琥珀双色立体领结：去底影居中垂于喙下
        3 => _AccessoryPlacement(
            asset: 'assets/accessories/neck_3_bowtie.png',
            center: Offset(0, spec.neckYUnits + 6),
            targetSize: const Size(40, 23),
            bbox: const Rect.fromLTRB(0.035, 0.211, 0.965, 0.787),
            contactShadow: true,
            shadowDy: 0.56,
            shadowWidth: 1.18,
          ),
        // 暖燕麦羊绒圆肩小披肩：去底影并还原自然肩垂弧度
        4 => _AccessoryPlacement(
            asset: 'assets/accessories/neck_4_cape.png',
            center: Offset(0, spec.neckYUnits + 18),
            targetSize: const Size(94, 62),
            bbox: const Rect.fromLTRB(0.035, 0.18, 0.965, 0.818),
            contactShadow: true,
            shadowDy: 0.42,
            shadowWidth: 0.96,
          ),
        // 深石墨黑陶针织三角方巾 + 暖燕麦滚边 + 琥珀小铃铛：保持自然三角垂坠
        _ => _AccessoryPlacement(
            asset: 'assets/accessories/neck_5_bandana.png',
            center: Offset(0, spec.neckYUnits + 16),
            targetSize: const Size(72, 60),
            bbox: const Rect.fromLTRB(0.035, 0.066, 0.965, 0.934),
            contactShadow: true,
            shadowDy: 0.42,
            shadowWidth: 0.76,
          ),
      };
}

/// 单件配饰的目标贴合参数（单位坐标 / 归一化原图包围盒）
class _AccessoryPlacement {
  const _AccessoryPlacement({
    required this.asset,
    required this.center,
    required this.targetSize,
    required this.bbox,
    this.parallax = Offset.zero,
    this.contactShadow = false,
    this.shadowDy = 0.4,
    this.shadowWidth = 0.9,
  });

  final String asset;
  final Offset center;
  final Size targetSize;

  /// 已裁切 PNG 的内容包围盒（0~1 归一化），用于把内容中心精确对准贴合点
  final Rect bbox;

  /// 需要跟随注视偏移的配饰（目前仅眼镜）使用单位坐标视差
  final Offset parallax;

  final bool contactShadow;

  /// 接触投影相对目标内容中心的纵向偏移（以目标高度为单位）
  final double shadowDy;

  /// 接触投影相对目标宽度的比例
  final double shadowWidth;
}
