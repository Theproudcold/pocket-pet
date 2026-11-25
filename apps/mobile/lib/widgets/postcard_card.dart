import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import 'glaze_coin_icon.dart';

/// 单张明信片的视觉元数据（资源路径、邮戳英文地标、编号与兜底渐变色）
class PostcardVisualMeta {
  const PostcardVisualMeta({
    required this.destinationId,
    required this.serial,
    required this.postmarkCity,
    required this.postmarkCode,
    required this.shortName,
    required this.assetPath,
    required this.isRare,
    required this.fallbackColors,
  });

  final String destinationId;
  final String serial;
  final String postmarkCity;
  final String postmarkCode;
  final String shortName;
  final String assetPath;
  final bool isRare;
  final List<Color> fallbackColors;
}

/// 全部 12 处目的地的明信片视觉映射表（常规 6 地 + 稀有 6 地）
const Map<String, PostcardVisualMeta> postcardVisualCatalog = {
  'jingdezhen_kiln': PostcardVisualMeta(
    destinationId: 'jingdezhen_kiln',
    serial: 'NO.01',
    postmarkCity: 'JINGDEZHEN',
    postmarkCode: 'JDZ · CN',
    shortName: '景德镇',
    assetPath: 'assets/postcards/jingdezhen_kiln.webp',
    isRare: false,
    fallbackColors: [Color(0xFFDCE7E4), Color(0xFFE9DFD3)],
  ),
  'arashiyama_tea': PostcardVisualMeta(
    destinationId: 'arashiyama_tea',
    serial: 'NO.02',
    postmarkCity: 'ARASHIYAMA',
    postmarkCode: 'KYOTO',
    shortName: '岚山茶寮',
    assetPath: 'assets/postcards/arashiyama_tea.webp',
    isRare: false,
    fallbackColors: [Color(0xFFD9E6DF), Color(0xFFEDE6D9)],
  ),
  'hakone_mist': PostcardVisualMeta(
    destinationId: 'hakone_mist',
    serial: 'NO.03',
    postmarkCity: 'HAKONE',
    postmarkCode: 'HAKONE',
    shortName: '箱根汤泉',
    assetPath: 'assets/postcards/hakone_mist.webp',
    isRare: false,
    fallbackColors: [Color(0xFFD7DFE2), Color(0xFFEAE5DD)],
  ),
  'kamakura_tram': PostcardVisualMeta(
    destinationId: 'kamakura_tram',
    serial: 'NO.04',
    postmarkCity: 'KAMAKURA',
    postmarkCode: 'KAMAKURA',
    shortName: '镰仓电车',
    assetPath: 'assets/postcards/kamakura_tram.webp',
    isRare: false,
    fallbackColors: [Color(0xFFD8E4EA), Color(0xFFF0E4D2)],
  ),
  'chiangmai_clay': PostcardVisualMeta(
    destinationId: 'chiangmai_clay',
    serial: 'NO.05',
    postmarkCity: 'CHIANG MAI',
    postmarkCode: 'CNX · TH',
    shortName: '清迈陶集',
    assetPath: 'assets/postcards/chiangmai_clay.webp',
    isRare: false,
    fallbackColors: [Color(0xFFEDE0D3), Color(0xFFE1D5C6)],
  ),
  'hokkaido_snow': PostcardVisualMeta(
    destinationId: 'hokkaido_snow',
    serial: 'NO.06',
    postmarkCity: 'OTARU',
    postmarkCode: 'OTARU',
    shortName: '小樽初雪',
    assetPath: 'assets/postcards/hokkaido_snow.webp',
    isRare: false,
    fallbackColors: [Color(0xFFDCE3EA), Color(0xFFECE7E0)],
  ),
  'longquan_celadon': PostcardVisualMeta(
    destinationId: 'longquan_celadon',
    serial: 'NO.07',
    postmarkCity: 'LONGQUAN',
    postmarkCode: 'LQ · CN',
    shortName: '龙泉古窑',
    assetPath: 'assets/postcards/longquan_celadon.webp',
    isRare: true,
    fallbackColors: [Color(0xFFCAE0DC), Color(0xFFE3EAE7)],
  ),
  'kyoto_moss': PostcardVisualMeta(
    destinationId: 'kyoto_moss',
    serial: 'NO.08',
    postmarkCity: 'KYOTO',
    postmarkCode: 'KYOTO',
    shortName: '京都苔寺',
    assetPath: 'assets/postcards/kyoto_moss.webp',
    isRare: true,
    fallbackColors: [Color(0xFFCFDCD3), Color(0xFFE3E4DC)],
  ),
  'yixing_teapot': PostcardVisualMeta(
    destinationId: 'yixing_teapot',
    serial: 'NO.09',
    postmarkCity: 'YIXING',
    postmarkCode: 'YIXING',
    shortName: '宜兴老巷',
    assetPath: 'assets/postcards/yixing_teapot.webp',
    isRare: true,
    fallbackColors: [Color(0xFFE5DBD2), Color(0xFFD6C7BA)],
  ),
  'dunhuang_dune': PostcardVisualMeta(
    destinationId: 'dunhuang_dune',
    serial: 'NO.10',
    postmarkCity: 'DUNHUANG',
    postmarkCode: 'DH · CN',
    shortName: '敦煌鸣沙',
    assetPath: 'assets/postcards/dunhuang_dune.webp',
    isRare: true,
    fallbackColors: [Color(0xFFF0DFCA), Color(0xFFE2C3A4)],
  ),
  'hallstatt_lake': PostcardVisualMeta(
    destinationId: 'hallstatt_lake',
    serial: 'NO.11',
    postmarkCity: 'HALLSTATT',
    postmarkCode: 'H.STATT',
    shortName: '哈尔施塔特',
    assetPath: 'assets/postcards/hallstatt_lake.webp',
    isRare: true,
    fallbackColors: [Color(0xFFD6E2E5), Color(0xFFEAE5DC)],
  ),
  'reykjavik_aurora': PostcardVisualMeta(
    destinationId: 'reykjavik_aurora',
    serial: 'NO.12',
    postmarkCity: 'REYKJAVIK',
    postmarkCode: 'RKV · IS',
    shortName: '雷克雅未克',
    assetPath: 'assets/postcards/reykjavik_aurora.webp',
    isRare: true,
    fallbackColors: [Color(0xFF283742), Color(0xFF3E5660)],
  ),
};

PostcardVisualMeta postcardMetaFor(String destinationId) =>
    postcardVisualCatalog[destinationId] ??
    PostcardVisualMeta(
      destinationId: destinationId,
      serial: 'NO.00',
      postmarkCity: 'POCKET PET',
      postmarkCode: 'KILN',
      shortName: destinationId,
      assetPath: 'assets/postcards/jingdezhen_kiln.webp',
      isRare: false,
      fallbackColors: const [Color(0xFFE6E1D9), Color(0xFFF4EFE7)],
    );

String _formatPostcardDate(int timestampMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
  final y = dt.year.toString();
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y.$m.$d';
}

String _formatShortDate(int timestampMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$m.$d';
}

/// 客厅新明信片到达横幅使用的微缩宣纸缩略图（48×32）
class PostcardMiniThumbnail extends StatelessWidget {
  const PostcardMiniThumbnail({
    super.key,
    required this.destinationId,
    this.width = 48,
    this.height = 32,
  });

  final String destinationId;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final meta = postcardMetaFor(destinationId);
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF7F1),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: const Color(0xFFE2D9CC), width: 0.9),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF3B352E).withValues(alpha: 0.1),
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Image.asset(
          meta.assetPath,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: meta.fallbackColors),
            ),
          ),
        ),
      ),
    );
  }
}

/// 成长档案 12 格图鉴中「已收集」宣纸明信片卡片（轻触可打开大图翻面）
class PostcardAlbumTile extends StatelessWidget {
  const PostcardAlbumTile({
    super.key,
    required this.card,
    required this.collectedCount,
    required this.onTap,
  });

  final TravelPostcard card;
  final int collectedCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final meta = postcardMetaFor(card.destinationId);
    final shortDate = _formatShortDate(card.collectedAt);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFFAF7F1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: meta.isRare
                ? DirectionATokens.warmAmber.withValues(alpha: 0.36)
                : const Color(0xFFE4DDD2),
            width: 0.95,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF3B352E).withValues(alpha: 0.06),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 16:10 画幅 + 骑缝小邮戳（画片本身保持干净不遮挡釉丸）
            Stack(
              clipBehavior: Clip.none,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 10,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.asset(
                          meta.assetPath,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.medium,
                          errorBuilder: (_, _, _) => DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: meta.fallbackColors,
                              ),
                            ),
                          ),
                        ),
                        if (meta.isRare)
                          Positioned(
                            top: 5,
                            left: 5,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFAF7F1)
                                    .withValues(alpha: 0.92),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(
                                  color: DirectionATokens.warmAmber
                                      .withValues(alpha: 0.45),
                                  width: 0.7,
                                ),
                              ),
                              child: const Text(
                                '稀有',
                                style: TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w700,
                                  color: DirectionATokens.warmAmber,
                                ),
                              ),
                            ),
                          ),
                        if (collectedCount > 1)
                          Positioned(
                            top: 5,
                            right: 5,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1F1E1C)
                                    .withValues(alpha: 0.62),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                '×$collectedCount',
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFFAF7F1),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                // 右下角骑缝印章（跨越画幅底边与宣纸留白，还原真实盖戳手感）
                Positioned(
                  right: 2,
                  bottom: -11,
                  child: IgnorePointer(
                    child: Transform.rotate(
                      angle: -0.14,
                      child: _CircularPostmark(
                        city: meta.postmarkCode,
                        date: shortDate,
                        color: kTravelStampInk.withValues(alpha: 0.64),
                        size: 30,
                        showWaves: false,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 2, right: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    card.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.graphiteInk,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${meta.serial} · ${card.durationHours}h · $shortDate',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9,
                      color: DirectionATokens.mutedStone,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 成长档案 12 格图鉴中「未收集」的克制陶纸占位格
class PostcardLockedTile extends StatelessWidget {
  const PostcardLockedTile({
    super.key,
    required this.destinationId,
    required this.title,
    required this.minHours,
  });

  final String destinationId;
  final String title;
  final int minHours;

  @override
  Widget build(BuildContext context) {
    final meta = postcardMetaFor(destinationId);
    final isRare = minHours >= 6;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.56),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: DirectionATokens.subtleLine.withValues(alpha: 0.9),
          width: 0.9,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: CustomPaint(
              painter: _DashedPaperFramePainter(
                borderColor: DirectionATokens.subtleLine,
                fillColor: DirectionATokens.warmMist.withValues(alpha: 0.42),
                radius: 8,
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Opacity(
                      opacity: 0.36,
                      child: const TravelStampIcon(size: 18),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      meta.serial,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                        color:
                            DirectionATokens.mutedStone.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  meta.shortName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.charcoalSub,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isRare ? '6h 深度出游 · 稀有' : '4h 标准出游解锁',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: isRare ? FontWeight.w600 : FontWeight.w400,
                    color: isRare
                        ? DirectionATokens.warmAmber.withValues(alpha: 0.88)
                        : DirectionATokens.mutedStone,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedPaperFramePainter extends CustomPainter {
  const _DashedPaperFramePainter({
    required this.borderColor,
    required this.fillColor,
    required this.radius,
  });

  final Color borderColor;
  final Color fillColor;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    canvas.drawRRect(rrect, Paint()..color = fillColor);

    final path = Path()..addRRect(rrect.deflate(0.8));
    final paint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;
    const dashLen = 4.5;
    const gapLen = 3.5;
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist = next + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedPaperFramePainter oldDelegate) =>
      oldDelegate.borderColor != borderColor ||
      oldDelegate.fillColor != fillColor ||
      oldDelegate.radius != radius;
}

/// 实体宣纸明信片正面（干净画片 + 宽宣纸白边 + 骑缝圆形纪念邮戳与波浪消印线 + 留白签条）
class PostcardFrontFace extends StatelessWidget {
  const PostcardFrontFace({
    super.key,
    required this.card,
    this.showFlipHint = false,
  });

  final TravelPostcard card;
  final bool showFlipHint;

  @override
  Widget build(BuildContext context) {
    final meta = postcardMetaFor(card.destinationId);
    final dateText = _formatPostcardDate(card.collectedAt);

    return Container(
      key: const ValueKey('postcard_front_face'),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF7F1),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFE4DDD2),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF3B352E).withValues(alpha: 0.14),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部极细宣纸页眉（编号 + 稀有/常规小印章，把视觉噪音移出画幅）
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${meta.serial} · ${meta.postmarkCity}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: DirectionATokens.mutedStone
                              .withValues(alpha: 0.88),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _PerforatedStampBadge(
                      label: meta.isRare ? '深度稀有' : '旅途纪念',
                      accent: meta.isRare
                          ? DirectionATokens.warmAmber
                          : kTravelStampInk,
                    ),
                  ],
                ),
              ),
              // 干净无遮挡的 16:10 微缩陶瓷画幅
              AspectRatio(
                aspectRatio: 16 / 10,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0xFFE6DFD4),
                      width: 0.8,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9.5),
                    child: Image.asset(
                      meta.assetPath,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, _, _) => DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: meta.fallbackColors,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // 底部明信片宣纸签条（为右侧骑缝邮戳留出呼吸空间）
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 86, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: DirectionATokens.graphiteInk,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '出游 ${card.durationHours}h · $dateText 寄达',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: DirectionATokens.mutedStone,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              if (showFlipHint) ...[
                const SizedBox(height: 10),
                Divider(
                  height: 1,
                  thickness: 0.6,
                  color: DirectionATokens.subtleLine.withValues(alpha: 0.75),
                ),
                const SizedBox(height: 7),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'POCKET PET POSTAL ARCHIVE',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 8,
                          letterSpacing: 0.8,
                          color: DirectionATokens.mutedStone
                              .withValues(alpha: 0.72),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.flip_rounded,
                      size: 12,
                      color: DirectionATokens.warmAmber.withValues(alpha: 0.9),
                    ),
                    const SizedBox(width: 4),
                    const Text(
                      '翻面看寄语与邮票',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: DirectionATokens.warmAmber,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          // 骑缝盖章：跨越画幅右下角与底部宣纸签条的陶褐双环纪念邮戳 + 三道波浪消印线
          Positioned(
            right: -2,
            bottom: showFlipHint ? 22 : -2,
            child: IgnorePointer(
              child: Transform.rotate(
                angle: -0.15,
                child: _CircularPostmark(
                  city: meta.postmarkCode,
                  date: dateText,
                  color: kTravelStampInk.withValues(alpha: 0.76),
                  size: 54,
                  showWaves: true,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 实体宣纸明信片背面（经典左右分栏：左侧横线信纸寄语 + 右侧锯齿邮票/骑缝波浪邮戳/收寄栏）
class PostcardBackFace extends StatelessWidget {
  const PostcardBackFace({
    super.key,
    required this.card,
    required this.petName,
  });

  final TravelPostcard card;
  final String petName;

  @override
  Widget build(BuildContext context) {
    final meta = postcardMetaFor(card.destinationId);
    final dateText = _formatPostcardDate(card.collectedAt);

    return Container(
      key: const ValueKey('postcard_back_face'),
      decoration: BoxDecoration(
        color: const Color(0xFFFBF8F2),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFE4DDD2),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF3B352E).withValues(alpha: 0.14),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部航空明信片细字抬头 + 编号
          Row(
            children: [
              Expanded(
                child: Text(
                  'POST CARD · POCKET PET',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.9,
                    color: DirectionATokens.mutedStone.withValues(alpha: 0.88),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'AIR MAIL · ${meta.serial}',
                maxLines: 1,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 8.5,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.warmAmber.withValues(alpha: 0.92),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Divider(
            height: 1,
            thickness: 0.6,
            color: DirectionATokens.subtleLine.withValues(alpha: 0.85),
          ),
          const SizedBox(height: 12),
          // 经典实体明信片左右双栏结构
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 左栏：信纸横线感手写寄语 + 宠物落款
                Expanded(
                  flex: 12,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '亲爱的主人：',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.charcoalSub
                              .withValues(alpha: 0.88),
                        ),
                      ),
                      const SizedBox(height: 6),
                      CustomPaint(
                        painter: _StationeryRulePainter(
                          lineColor: DirectionATokens.subtleLine
                              .withValues(alpha: 0.6),
                          lineStep: 21,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            card.note,
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.75,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          '—— $petName · ${meta.shortName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.warmAmber,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // 中间竖向分割线
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: VerticalDivider(
                    width: 1,
                    thickness: 0.7,
                    color: DirectionATokens.subtleLine.withValues(alpha: 0.9),
                  ),
                ),
                // 右栏：齿孔纪念邮票 + 骑缝波浪圆邮戳（波浪线直接扫过邮票面）+ 收寄横线
                Expanded(
                  flex: 10,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 64,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned(
                              top: 0,
                              right: 0,
                              child: _PerforatedPostageStamp(
                                isRare: meta.isRare,
                                label: meta.isRare ? '稀有' : '采风',
                                tintColors: meta.fallbackColors,
                              ),
                            ),
                            Positioned(
                              right: 4,
                              bottom: 0,
                              child: IgnorePointer(
                                child: Transform.rotate(
                                  angle: -0.14,
                                  child: _CircularPostmark(
                                    city: meta.postmarkCode,
                                    date: dateText,
                                    color: kTravelStampInk
                                        .withValues(alpha: 0.76),
                                    size: 46,
                                    showWaves: true,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      const _AddressLine(label: 'TO', value: '客厅主人'),
                      const SizedBox(height: 7),
                      _AddressLine(label: 'FROM', value: meta.shortName),
                      const SizedBox(height: 7),
                      _AddressLine(
                        label: 'DATE',
                        value: '$dateText · ${card.durationHours}h',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Divider(
            height: 1,
            thickness: 0.6,
            color: DirectionATokens.subtleLine.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: Text(
                  meta.isRare ? 'DEEP JOURNEY · 6H RARE' : 'STANDARD · 4H',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 7.5,
                    letterSpacing: 0.6,
                    color: DirectionATokens.mutedStone.withValues(alpha: 0.75),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '轻触翻回正面画片',
                maxLines: 1,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w500,
                  color: DirectionATokens.mutedStone.withValues(alpha: 0.88),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StationeryRulePainter extends CustomPainter {
  const _StationeryRulePainter({
    required this.lineColor,
    required this.lineStep,
  });

  final Color lineColor;
  final double lineStep;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = lineColor
      ..strokeWidth = 0.6;
    for (double y = lineStep; y <= size.height; y += lineStep) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StationeryRulePainter oldDelegate) =>
      oldDelegate.lineColor != lineColor || oldDelegate.lineStep != lineStep;
}

class _AddressLine extends StatelessWidget {
  const _AddressLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(bottom: 3),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: DirectionATokens.subtleLine.withValues(alpha: 0.9),
            width: 0.7,
          ),
        ),
      ),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 7.5,
              fontWeight: FontWeight.w700,
              color: DirectionATokens.mutedStone.withValues(alpha: 0.82),
            ),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w500,
                color: DirectionATokens.charcoalSub,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 正面宣纸页眉轻量齿孔贴标
class _PerforatedStampBadge extends StatelessWidget {
  const _PerforatedStampBadge({required this.label, required this.accent});

  final String label;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: accent.withValues(alpha: 0.42),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const TravelStampIcon(size: 10),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

/// 背面右上角实体齿孔邮票（带四周半圆锯齿孔 + 目的地色块底纹 + 邮戳图标 + 邮资字样）
class _PerforatedPostageStamp extends StatelessWidget {
  const _PerforatedPostageStamp({
    required this.isRare,
    required this.label,
    required this.tintColors,
  });

  final bool isRare;
  final String label;
  final List<Color> tintColors;

  @override
  Widget build(BuildContext context) {
    final accent = isRare ? DirectionATokens.warmAmber : kTravelStampInk;
    return CustomPaint(
      painter: _StampPerforationPainter(
        fillColor: const Color(0xFFFDFBF6),
        innerFillColor: Color.lerp(tintColors.first, Colors.white, 0.58)!,
        borderColor: accent.withValues(alpha: 0.5),
      ),
      child: SizedBox(
        width: 46,
        height: 54,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const TravelStampIcon(size: 18),
              const SizedBox(height: 2.5),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
              Text(
                isRare ? '06H' : '04H',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 7,
                  color: accent.withValues(alpha: 0.85),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StampPerforationPainter extends CustomPainter {
  const _StampPerforationPainter({
    required this.fillColor,
    required this.innerFillColor,
    required this.borderColor,
  });

  final Color fillColor;
  final Color innerFillColor;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final path = Path()..addRect(rect);
    const holeR = 2.3;
    const step = 6.8;

    // 四周冲切半圆锯齿孔
    for (double x = step / 2; x < size.width; x += step) {
      path.addOval(Rect.fromCircle(center: Offset(x, 0), radius: holeR));
      path.addOval(
        Rect.fromCircle(center: Offset(x, size.height), radius: holeR),
      );
    }
    for (double y = step / 2; y < size.height; y += step) {
      path.addOval(Rect.fromCircle(center: Offset(0, y), radius: holeR));
      path.addOval(
        Rect.fromCircle(center: Offset(size.width, y), radius: holeR),
      );
    }
    path.fillType = PathFillType.evenOdd;
    canvas.drawPath(path, Paint()..color = fillColor);

    // 邮票内框与柔和底色
    final inner = rect.deflate(4.2);
    canvas.drawRect(inner, Paint()..color = innerFillColor);
    canvas.drawRect(
      inner,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
  }

  @override
  bool shouldRepaint(covariant _StampPerforationPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor ||
      oldDelegate.innerFillColor != innerFillColor ||
      oldDelegate.borderColor != borderColor;
}

/// 真实圆形双环邮戳 + 三道波浪消印线（用于正面画片骑缝盖章 & 背面骑缝销票）
class _CircularPostmark extends StatelessWidget {
  const _CircularPostmark({
    required this.city,
    required this.date,
    required this.color,
    this.size = 54,
    this.showWaves = true,
  });

  final String city;
  final String date;
  final Color color;
  final double size;
  final bool showWaves;

  @override
  Widget build(BuildContext context) {
    final totalWidth = showWaves ? size * 1.56 : size;
    return SizedBox(
      width: totalWidth,
      height: size,
      child: CustomPaint(
        painter: _CircularPostmarkPainter(
          city: city,
          date: date,
          color: color,
          ringSize: size,
          showWaves: showWaves,
        ),
      ),
    );
  }
}

class _CircularPostmarkPainter extends CustomPainter {
  const _CircularPostmarkPainter({
    required this.city,
    required this.date,
    required this.color,
    required this.ringSize,
    required this.showWaves,
  });

  final String city;
  final String date;
  final Color color;
  final double ringSize;
  final bool showWaves;

  @override
  void paint(Canvas canvas, Size size) {
    final r = ringSize * 0.45;
    final c = Offset(ringSize / 2, size.height / 2);

    final outerStroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringSize >= 44 ? 1.2 : 0.95;

    // 1. 双环圆形邮戳框 + 左右细星点
    canvas.drawCircle(c, r, outerStroke);
    canvas.drawCircle(
      c,
      r * 0.77,
      Paint()
        ..color = color.withValues(alpha: color.a * 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7,
    );

    // 2. 中央日期栏两条水平细线
    final barHalf = r * 0.75;
    final barOffset = r * 0.25;
    final barPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75;
    canvas.drawLine(
      Offset(c.dx - barHalf, c.dy - barOffset),
      Offset(c.dx + barHalf, c.dy - barOffset),
      barPaint,
    );
    canvas.drawLine(
      Offset(c.dx - barHalf, c.dy + barOffset),
      Offset(c.dx + barHalf, c.dy + barOffset),
      barPaint,
    );

    // 3. 中间日期文字
    final dateTp = TextPainter(
      text: TextSpan(
        text: date.length >= 10 ? date.substring(2) : date,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: (ringSize * 0.145).clamp(5.4, 8.6),
          fontWeight: FontWeight.w700,
          color: color,
          letterSpacing: 0.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: barHalf * 2);
    dateTp.paint(
      canvas,
      Offset(c.dx - dateTp.width / 2, c.dy - dateTp.height / 2),
    );

    // 4. 上半环地标缩写 + 下半环邮局铭文
    final cityShort = city.length > 8 ? city.substring(0, 8) : city;
    final cityTp = TextPainter(
      text: TextSpan(
        text: cityShort,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: (ringSize * 0.11).clamp(4.8, 6.8),
          fontWeight: FontWeight.w700,
          color: color,
          letterSpacing: 0.25,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: r * 1.45);
    cityTp.paint(
      canvas,
      Offset(c.dx - cityTp.width / 2, c.dy - r * 0.56 - cityTp.height / 2),
    );

    if (ringSize >= 42) {
      final subTp = TextPainter(
        text: TextSpan(
          text: 'KILN POST',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: (ringSize * 0.095).clamp(4.6, 5.8),
            fontWeight: FontWeight.w600,
            color: color.withValues(alpha: color.a * 0.85),
            letterSpacing: 0.2,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: r * 1.4);
      subTp.paint(
        canvas,
        Offset(c.dx - subTp.width / 2, c.dy + r * 0.55 - subTp.height / 2),
      );
    }

    // 5. 右侧三道经典波浪消印线
    if (showWaves) {
      final wavePaint = Paint()
        ..color = color.withValues(alpha: color.a * 0.78)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.95
        ..strokeCap = StrokeCap.round;
      final startX = c.dx + r + 1.5;
      final endX = size.width - 1.5;
      final gap = ringSize * 0.12;
      for (final dy in [-gap, 0.0, gap]) {
        final wave = Path()..moveTo(startX, c.dy + dy);
        final seg = (endX - startX) / 3;
        for (var i = 0; i < 3; i++) {
          final x1 = startX + seg * i + seg * 0.5;
          final x2 = startX + seg * (i + 1);
          final amp = i.isEven ? -2.0 : 2.0;
          wave.quadraticBezierTo(x1, c.dy + dy + amp, x2, c.dy + dy);
        }
        canvas.drawPath(wave, wavePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CircularPostmarkPainter oldDelegate) =>
      oldDelegate.city != city ||
      oldDelegate.date != date ||
      oldDelegate.color != color ||
      oldDelegate.ringSize != ringSize ||
      oldDelegate.showWaves != showWaves;
}

/// 明信片大图鉴赏与 3D 翻面弹窗（点击成长档案 12 格图鉴任意已收集明信片或客厅信封横幅打开）
class PostcardViewerDialog extends StatefulWidget {
  const PostcardViewerDialog({
    super.key,
    required this.card,
    required this.petName,
  });

  final TravelPostcard card;
  final String petName;

  static Future<void> show(
    BuildContext context, {
    required TravelPostcard card,
    required String petName,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => PostcardViewerDialog(card: card, petName: petName),
    );
  }

  @override
  State<PostcardViewerDialog> createState() => _PostcardViewerDialogState();
}

class _PostcardViewerDialogState extends State<PostcardViewerDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flipController;
  bool _showBack = false;

  @override
  void initState() {
    super.initState();
    _flipController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 440),
    );
  }

  @override
  void dispose() {
    _flipController.dispose();
    super.dispose();
  }

  void _toggleFlip() {
    setState(() => _showBack = !_showBack);
    if (_showBack) {
      _flipController.forward();
    } else {
      _flipController.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      key: const ValueKey('postcard_viewer_dialog'),
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                key: const ValueKey('postcard_flip_trigger'),
                onTap: _toggleFlip,
                child: AnimatedBuilder(
                  animation: _flipController,
                  builder: (context, _) {
                    final t = Curves.easeInOutCubic.transform(
                      _flipController.value,
                    );
                    final angle = t * math.pi;
                    final isBackVisible = angle > math.pi / 2;
                    return Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, 0.0012)
                        ..rotateY(angle),
                      child: isBackVisible
                          ? Transform(
                              alignment: Alignment.center,
                              transform: Matrix4.rotationY(math.pi),
                              child: PostcardBackFace(
                                card: widget.card,
                                petName: widget.petName,
                              ),
                            )
                          : PostcardFrontFace(
                              card: widget.card,
                              showFlipHint: true,
                            ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('postcard_flip_button'),
                    onPressed: _toggleFlip,
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          const Color(0xFFFAF7F1).withValues(alpha: 0.94),
                      foregroundColor: DirectionATokens.graphiteInk,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                    ),
                    icon: const Icon(Icons.flip_rounded, size: 15),
                    label: Text(
                      _showBack ? '看正面画片' : '翻面看寄语与邮戳',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  IconButton(
                    key: const ValueKey('postcard_viewer_close'),
                    onPressed: () => Navigator.of(context).pop(),
                    style: IconButton.styleFrom(
                      backgroundColor:
                          const Color(0xFFFAF7F1).withValues(alpha: 0.92),
                      foregroundColor: DirectionATokens.graphiteInk,
                    ),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
