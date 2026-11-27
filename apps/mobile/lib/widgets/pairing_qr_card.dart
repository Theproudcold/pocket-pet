import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/mac_bridge_client.dart';
import '../theme/direction_a_theme.dart';

/// 方向 A 极简手机扫码配对二维码卡片（零第三方依赖，基于连接器下发的 qrMatrix 像素级绘制）
class PairingQrCard extends StatefulWidget {
  const PairingQrCard({
    super.key,
    required this.pairing,
    this.compact = false,
  });

  final BridgePairingDetails pairing;
  final bool compact;

  @override
  State<PairingQrCard> createState() => _PairingQrCardState();
}

class _PairingQrCardState extends State<PairingQrCard> {
  bool _copied = false;

  Future<void> _copyUri() async {
    if (widget.pairing.pairingUri.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: widget.pairing.pairingUri));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final matrix = widget.pairing.qrMatrix;
    final qrDim = widget.compact ? 118.0 : 136.0;

    return Container(
      key: const ValueKey('desktop_pairing_qr_card'),
      padding: EdgeInsets.all(widget.compact ? 12 : 14),
      decoration: BoxDecoration(
        color: DirectionATokens.warmMist.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: DirectionATokens.subtleLine),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (matrix != null && matrix.isValid) ...[
            Container(
              key: const ValueKey('desktop_pairing_qr_canvas'),
              width: qrDim,
              height: qrDim,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: DirectionATokens.subtleLine),
              ),
              child: CustomPaint(
                painter: _QrMatrixPainter(matrix: matrix),
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '手机端扫码 / 粘贴直连',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.graphiteInk,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '手机打开 Pocket Pet「设置 → Mac 协同」扫码或粘贴配对链接，立即双向同步釉丸与待拍板。',
                  style: TextStyle(
                    fontSize: widget.compact ? 11 : 11.5,
                    color: DirectionATokens.mutedStone,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 8),
                if (widget.pairing.lanUrl.isNotEmpty)
                  Text(
                    '局域网 · ${widget.pairing.lanUrl}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10.5,
                      color: DirectionATokens.charcoalSub,
                    ),
                  ),
                if (widget.pairing.tailscaleUrl != null &&
                    widget.pairing.tailscaleUrl!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Tailscale · ${widget.pairing.tailscaleUrl}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10.5,
                      color: DirectionATokens.charcoalSub,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const ValueKey('desktop_copy_pairing_uri_button'),
                  onPressed: _copyUri,
                  icon: Icon(
                    _copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 14,
                  ),
                  label: Text(
                    _copied ? '已复制配对链接' : '复制配对链接',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _copied
                        ? DirectionATokens.warmAmber
                        : DirectionATokens.graphiteInk,
                    side: BorderSide(
                      color: _copied
                          ? DirectionATokens.warmAmber.withValues(alpha: 0.5)
                          : DirectionATokens.subtleLine,
                    ),
                    backgroundColor: Colors.white,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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

class _QrMatrixPainter extends CustomPainter {
  const _QrMatrixPainter({required this.matrix});

  final PairingQrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    final n = matrix.size;
    if (n <= 0) return;
    final cell = size.width / n;
    final paint = Paint()
      ..color = DirectionATokens.graphiteInk
      ..style = PaintingStyle.fill;

    for (var y = 0; y < n && y < matrix.rows.length; y++) {
      final row = matrix.rows[y];
      for (var x = 0; x < n && x < row.length; x++) {
        if (row.codeUnitAt(x) == 49) {
          // 轻微扩大 0.15px 消除非整数 DPR 下的抗锯齿发丝缝
          canvas.drawRect(
            Rect.fromLTWH(x * cell, y * cell, cell + 0.15, cell + 0.15),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrMatrixPainter oldDelegate) =>
      oldDelegate.matrix != matrix;
}
