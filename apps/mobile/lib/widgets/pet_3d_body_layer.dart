import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'pet_body_spec.dart';
import 'pet_ceramic_painter.dart';

export 'pet_body_spec.dart';

/// 釉丸 3D 磨砂陶瓷棚拍主体图层
///
/// 负责渲染对应成长阶段与窑变分支的透明底 3D 陶瓷雕塑体、落地柔影、
/// 虚弱态雾灰去饱和滤镜与协同态顶部暖微光；当资产缺失时自动回退至矢量绘制器。
class Pet3dBodyLayer extends StatelessWidget {
  const Pet3dBodyLayer({
    super.key,
    required this.stage,
    required this.expression,
    required this.size,
    this.evolutionPath = 0,
    this.isDarkCanvas = false,
    this.showGroundShadow = true,
  });

  final PetStage stage;
  final PetMoodExpression expression;
  final double size;
  final int evolutionPath;
  final bool isDarkCanvas;

  /// 是否在主体内部绘制接地柔影（拖拽悬空期间由舞台外层改绘脱离底面柔影）
  final bool showGroundShadow;

  // 生病态釉面降饱和偏雾灰矩阵（对齐 youwan-rive-spec.md §2）
  static const ColorFilter _sickDesaturateFilter = ColorFilter.matrix(<double>[
    0.58, 0.28, 0.14, 0, -8,
    0.26, 0.58, 0.16, 0, -8,
    0.22, 0.28, 0.50, 0, -6,
    0, 0, 0, 1, 0,
  ]);

  bool get _isAgentActive =>
      expression == PetMoodExpression.working ||
      expression == PetMoodExpression.waitingDecision ||
      expression == PetMoodExpression.listening ||
      expression == PetMoodExpression.speaking;

  @override
  Widget build(BuildContext context) {
    final spec = Pet3dBodySpec.of(stage: stage, evolutionPath: evolutionPath);
    final unit = size / 172.0;
    final center = Offset(size / 2, size / 2 + size * 0.04);
    final scaledUnit = unit * spec.stageScale;
    final spriteDim = spec.spriteSizeUnits * scaledUnit;
    final spriteLeft = center.dx - spriteDim / 2;
    final spriteTop = center.dy + spec.spriteOffsetYUnits * scaledUnit - spriteDim / 2;

    final shadowWidth = (stage == PetStage.egg ? 82.0 : 106.0) * scaledUnit;
    final shadowHeight = (stage == PetStage.egg ? 18.0 : 21.0) * unit;
    final shadowTop =
        center.dy + (stage == PetStage.egg ? 57.0 : 56.0) * unit - shadowHeight / 2;

    Widget bodyImage = Image.asset(
      spec.asset,
      key: ValueKey('pet_3d_body_${spec.asset}'),
      width: spriteDim,
      height: spriteDim,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => CustomPaint(
        size: Size.square(size),
        painter: MatteCeramicPetPainter(
          expression: expression,
          stage: stage,
          isDarkCanvas: isDarkCanvas,
          isBlinking: false,
          pulsePhase: 0,
          evolutionPath: evolutionPath,
          // 降级兜底仅绘主体与翅膀，五官仍由外层 faceOnly 绘制，避免叠出双脸
          layer: CeramicPetPaintLayer.staticBodyOnly,
        ),
      ),
    );

    if (expression == PetMoodExpression.sick && stage != PetStage.egg) {
      bodyImage = ColorFiltered(
        colorFilter: _sickDesaturateFilter,
        child: bodyImage,
      );
    }

    return IgnorePointer(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 1. 柔和落地影（浅色画布暖灰接地影 / 纯黑背屏暖琥珀漫反射光斑）
          if (showGroundShadow)
            Positioned(
              left: center.dx - shadowWidth / 2,
              top: shadowTop,
              width: shadowWidth,
              height: shadowHeight,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: isDarkCanvas
                        ? const [
                            Color(0x3DE39D63),
                            Color(0x12D97736),
                            Color(0x00000000),
                          ]
                        : const [
                            Color(0x428B7E6F),
                            Color(0x148B7E6F),
                            Color(0x008B7E6F),
                          ],
                    stops: const [0.0, 0.65, 1.0],
                  ),
                ),
              ),
            ),

          // 2. 3D 棚拍透明底磨砂陶瓷主体
          Positioned(
            left: spriteLeft,
            top: spriteTop,
            width: spriteDim,
            height: spriteDim,
            child: bodyImage,
          ),

          // 3. Agent 协同态头顶暖琥珀微光漫反射
          if (_isAgentActive && stage != PetStage.egg)
            Positioned(
              left: center.dx - 28 * scaledUnit,
              top: center.dy + (spec.headTopYUnits - 4) * scaledUnit,
              width: 56 * scaledUnit,
              height: 22 * scaledUnit,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      DirectionATokens.warmAmber.withValues(
                        alpha: isDarkCanvas ? 0.34 : 0.22,
                      ),
                      DirectionATokens.warmAmber.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
