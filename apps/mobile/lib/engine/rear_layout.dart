import 'dart:math' as math;

import '../protocol/models.dart';

/// 看板只临时覆盖显示样式，用户本轮手选后保持到下一轮伴工。
RearScreenStyleMode rearDisplayStyle(PocketPetSnapshot snapshot) {
  final cal = snapshot.calibration;
  final agent = snapshot.agentBridge;
  final start = agent.workStartedAt ?? 0;
  return cal.autoCompanion &&
          agent.connected &&
          agent.activeCount > 0 &&
          start > 0 &&
          start != cal.manualWorkStartedAt
      ? RearScreenStyleMode.companion
      : cal.styleMode;
}

typedef RearLayout = ({
  int left,
  int top,
  int width,
  int height,
  int petSize,
  double petLeft,
  int clockWidth,
  int clockRight,
  int clockInset,
  int careLeft,
  int careTop,
  double careWidth,
  int approvalLeft,
  int approvalTop,
  double approvalWidth,
});

/// 与 apps/rearscreen/src/stage/layout.ts 共用逻辑像素和两机型边界样例。
RearLayout rearLayout(RearScreenCalibration cal, RearScreenStyleMode style) {
  final cutout = math.max(
    cal.cutoutWidth,
    cal.preset == 'mi17promax' ? 296 : 282,
  );
  final dy = cal.offsetY.clamp(-16, 16).toInt();
  final radius = cal.cornerRadius;
  // 审批框上下各内缩 10px，横向偏移也受最近的圆角限制。
  final distance = math.max(0, radius - (44 - dy.abs()));
  final inset = (radius - math.sqrt(radius * radius - distance * distance))
      .ceil();
  final dx = math.max(-15, math.min(46 - inset, math.min(16, cal.offsetX)));
  final width = cal.canvasWidth - cutout - 52;
  final height = cal.canvasHeight - 68;
  final left = cutout + 16 + dx;
  final top = 34 + dy;
  final petSize = switch (style) {
    RearScreenStyleMode.editorial => 288,
    RearScreenStyleMode.zen => 338,
    RearScreenStyleMode.companion => 248,
    RearScreenStyleMode.flip => 228,
  };
  final petLeft = style == RearScreenStyleMode.zen
      ? (width - petSize) / 2 - 22
      : style == RearScreenStyleMode.companion
      ? 4.0
      : 6.0;
  final clockRight = switch (style) {
    RearScreenStyleMode.zen => 6,
    RearScreenStyleMode.editorial => 10,
    _ => 8,
  };
  final gap = style == RearScreenStyleMode.editorial ? 18 : 16;
  final clockWidth = style == RearScreenStyleMode.zen
      ? 212
      : width - petLeft.toInt() - petSize - gap - clockRight;
  return (
    left: left,
    top: top,
    width: width,
    height: height,
    petSize: petSize,
    petLeft: petLeft,
    clockWidth: clockWidth,
    clockRight: clockRight,
    clockInset: style == RearScreenStyleMode.zen ? 14 : 0,
    careLeft: left + 23,
    careTop: top + height - 101,
    careWidth: (width - 76) / 4,
    approvalLeft: left + 39,
    approvalTop: top + height - 117,
    approvalWidth: (width - 92) / 2,
  );
}
