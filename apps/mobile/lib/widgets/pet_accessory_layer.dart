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
        // 拉丝香槟钛金头戴微耳机（正面穿戴态）：内侧黑皮耳垫按 headWidthUnits 紧扣头侧太阳穴，
        // 宽弧头梁优雅越过头顶，绝不压额头或挡双眼
        1 => () {
            final targetWidth = spec.headWidthUnits / 0.695;
            final targetHeight = targetWidth / 1.618;
            // 耳罩中心精准对齐眼线/太阳穴高度，头梁顺滑拱过头顶不压眉冠
            final earCenterY = spec.faceCenterYUnits;
            return _AccessoryPlacement(
              asset: 'assets/accessories/head_1_headphones.png',
              center: Offset(0, earCenterY - targetHeight * 0.26),
              targetSize: Size(targetWidth, targetHeight),
              bbox: const Rect.fromLTRB(0.035, 0.213, 0.965, 0.787),
            );
          }(),
        // 暖燕麦斜戴羊绒贝雷帽：按 crownWidthUnits 自适应头围并去除空洞底口，轻扣额顶配柔接触影
        2 => () {
            final targetWidth = (spec.crownWidthUnits * 1.12).clamp(72.0, 92.0);
            final targetHeight = targetWidth / 1.472;
            return _AccessoryPlacement(
              asset: 'assets/accessories/head_2_beret.png',
              center: Offset(-2.0, spec.headTopYUnits - 9.0),
              targetSize: Size(targetWidth, targetHeight),
              bbox: const Rect.fromLTRB(0.035, 0.184, 0.965, 0.814),
              contactShadow: true,
              shadowDy: 0.42,
              shadowWidth: 0.86,
            );
          }(),
        // 暖燕麦粗纺棉麻渔夫帽：按 crownWidthUnits 紧扣额顶且帽檐高于眼线，自然包裹头穹
        3 => () {
            final targetWidth = (spec.crownWidthUnits * 1.18).clamp(78.0, 98.0);
            final targetHeight = targetWidth / 1.472;
            return _AccessoryPlacement(
              asset: 'assets/accessories/head_3_bucket_hat.png',
              center: Offset(0, spec.headTopYUnits - 10.5),
              targetSize: Size(targetWidth, targetHeight),
              bbox: const Rect.fromLTRB(0.035, 0.184, 0.965, 0.814),
              contactShadow: true,
              shadowDy: 0.44,
              shadowWidth: 0.88,
            );
          }(),
        // 拉丝香槟钛金三峰窑金小冠冕：按头围居中稳落顶心，顶缀暖琥珀圆珠
        _ => () {
            final targetWidth = (spec.crownWidthUnits * 0.68).clamp(44.0, 56.0);
            final targetHeight = targetWidth / 1.257;
            return _AccessoryPlacement(
              asset: 'assets/accessories/head_4_crown.png',
              center: Offset(0, spec.headTopYUnits - 12.0),
              targetSize: Size(targetWidth, targetHeight),
              bbox: const Rect.fromLTRB(0.035, 0.129, 0.965, 0.869),
              contactShadow: true,
              shadowDy: 0.48,
              shadowWidth: 0.74,
            );
          }(),
      };

  static _AccessoryPlacement _facePlacement(int face, Pet3dBodySpec spec) =>
      switch (face) {
        // 香槟钛金极细圆框眼镜（正视完全对称版）：双镜心精准锁住左右眼中心，无悬空长镜腿
        1 => () {
            // 双镜心距内容中心各 0.2706 * targetWidth，严格按眼距等比锁定
            final targetWidth = spec.eyeSpacingUnits / 0.2706;
            final targetHeight = targetWidth / 2.485;
            return _AccessoryPlacement(
              asset: 'assets/accessories/face_1_glasses.png',
              center: Offset(0, spec.faceCenterYUnits),
              targetSize: Size(targetWidth, targetHeight),
              bbox: const Rect.fromLTRB(0.035, 0.312, 0.965, 0.688),
              parallax: const Offset(1, 1),
            );
          }(),
        // 拉丝香槟钛金链式单片镜：按镜环实测中心（相对 bbox 上偏 0.247*h）精准锁右眼
        2 => () {
            const targetWidth = 31.0;
            final targetHeight = targetWidth / 0.596;
            return _AccessoryPlacement(
              asset: 'assets/accessories/face_2_monocle.png',
              center: Offset(
                spec.eyeSpacingUnits,
                spec.faceCenterYUnits + targetHeight * 0.247,
              ),
              targetSize: Size(targetWidth, targetHeight),
              bbox: const Rect.fromLTRB(0.223, 0.035, 0.777, 0.965),
              parallax: const Offset(1, 1),
            );
          }(),
        // 深石墨黑陶圆框茶雾墨镜（镜片已清折叠腿）：按眼距精准居中锁定双眸
        _ => () {
            // 双镜心距内容中心各 0.2237 * targetWidth
            final targetWidth = spec.eyeSpacingUnits / 0.2237;
            final targetHeight = targetWidth / 2.944;
            return _AccessoryPlacement(
              asset: 'assets/accessories/face_3_shades.png',
              center: Offset(0, spec.faceCenterYUnits),
              targetSize: Size(targetWidth, targetHeight),
              bbox: const Rect.fromLTRB(0.035, 0.342, 0.965, 0.658),
              parallax: const Offset(1, 1),
            );
          }(),
      };

  static _AccessoryPlacement _neckPlacement(int neck, Pet3dBodySpec spec) {
    // 真实喉颈起点：圆喙底尖下方约 4 单位（faceCenterYUnits + 16），确保饰品绕颈而非浮在肚皮中央
    final throatY = spec.faceCenterYUnits + 16.0;
    return switch (neck) {
      // 暖燕麦针织微围巾 + 琥珀铃（去后圈前包版）：按 neckWidthUnits 完整包覆颈部左右轮廓且垂尾不压爪
      1 => () {
          final targetWidth = spec.neckWidthUnits * 1.00;
          final targetHeight = targetWidth / 1.321;
          return _AccessoryPlacement(
            asset: 'assets/accessories/neck_1_scarf.png',
            center: Offset(0, throatY - 7.5 + targetHeight * 0.44),
            targetSize: Size(targetWidth, targetHeight),
            bbox: const Rect.fromLTRB(0.035, 0.148, 0.965, 0.852),
            contactShadow: true,
            shadowDy: 0.26,
            shadowWidth: 0.88,
          );
        }(),
      // 米白编织细绳 + 琥珀坠（去顶扣敞口 U 弧版）：绳端精准落于颈部左右边沿，琥珀珠垂于上胸
      2 => () {
          final targetWidth = spec.neckWidthUnits * 0.94;
          final targetHeight = targetWidth / 2.119;
          return _AccessoryPlacement(
            asset: 'assets/accessories/neck_2_pendant.png',
            center: Offset(0, throatY - 6.0 + targetHeight * 0.50),
            targetSize: Size(targetWidth, targetHeight),
            bbox: const Rect.fromLTRB(0.035, 0.279, 0.965, 0.719),
            contactShadow: true,
            shadowDy: 0.44,
            shadowWidth: 0.34,
          );
        }(),
      // 黑陶 / 暖琥珀双色立体领结：居中紧贴圆喙正下方喉位，配克制接触柔影
      3 => () {
          final targetWidth = (spec.neckWidthUnits * 0.42).clamp(38.0, 46.0);
          final targetHeight = targetWidth / 1.702;
          return _AccessoryPlacement(
            asset: 'assets/accessories/neck_3_bowtie.png',
            center: Offset(0, throatY + 10.0),
            targetSize: Size(targetWidth, targetHeight),
            bbox: const Rect.fromLTRB(0.035, 0.227, 0.965, 0.773),
            contactShadow: true,
            shadowDy: 0.50,
            shadowWidth: 1.06,
          );
        }(),
      // 暖燕麦羊绒圆肩小披肩（敞口折领去后壁版）：按 shoulderWidthUnits 完整披覆双肩与翅根
      4 => () {
          final targetWidth = spec.shoulderWidthUnits * 1.05;
          final targetHeight = targetWidth / 1.941;
          return _AccessoryPlacement(
            asset: 'assets/accessories/neck_4_cape.png',
            center: Offset(0, throatY - 5.5 + targetHeight * 0.50),
            targetSize: Size(targetWidth, targetHeight),
            bbox: const Rect.fromLTRB(0.035, 0.260, 0.965, 0.738),
            contactShadow: true,
            shadowDy: 0.42,
            shadowWidth: 0.92,
          );
        }(),
      // 深石墨黑陶针织三角方巾（平滑敞口 U 领版）：按 neckWidthUnits 绕颈贴合，铃铛垂落腹上不压爪
      _ => () {
          final targetWidth = spec.neckWidthUnits * 1.01;
          final targetHeight = targetWidth / 1.575;
          return _AccessoryPlacement(
            asset: 'assets/accessories/neck_5_bandana.png',
            center: Offset(0, throatY - 4.5 + targetHeight * 0.48),
            targetSize: Size(targetWidth, targetHeight),
            bbox: const Rect.fromLTRB(0.035, 0.205, 0.965, 0.795),
            contactShadow: true,
            shadowDy: 0.36,
            shadowWidth: 0.74,
          );
        }(),
    };
  }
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
