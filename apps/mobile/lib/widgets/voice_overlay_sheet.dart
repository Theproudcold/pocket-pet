import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../services/mac_bridge_client.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/frosted_surface.dart';

// 双路语音交互与意图分流抽屉（支持办公静音仅字幕、Mac/本机麦克风路由、自由口令直发与快捷演练）
class VoiceOverlaySheet extends StatefulWidget {
  const VoiceOverlaySheet({
    super.key,
    required this.snapshot,
    required this.onSimulatedCommand,
    required this.onToggleSilentMode,
    this.onSubmitUtterance,
    this.sttProvider = 'cloud',
    this.bridgeConnected = false,
  });

  final PocketPetSnapshot snapshot;
  final void Function(String commandKind, String spokenText) onSimulatedCommand;
  final ValueChanged<bool> onToggleSilentMode;
  final Future<VoiceIntentOutcome> Function(String text)? onSubmitUtterance;
  final String sttProvider;
  final bool bridgeConnected;

  @override
  State<VoiceOverlaySheet> createState() => _VoiceOverlaySheetState();
}

class _VoiceOverlaySheetState extends State<VoiceOverlaySheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveController;
  final TextEditingController _inputController = TextEditingController();
  late bool _silentOnly;
  String? _replyPreview;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _silentOnly = widget.snapshot.voice.silentSubtitleOnly;
    _replyPreview = widget.snapshot.voice.replyText;
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _waveController.dispose();
    _inputController.dispose();
    super.dispose();
  }

  void _runSample(String kind, String spoken, String reply) {
    setState(() => _replyPreview = reply);
    widget.onSimulatedCommand(kind, spoken);
  }

  Future<void> _submitText(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _submitting) return;
    final submitter = widget.onSubmitUtterance;
    if (submitter == null) return;

    setState(() {
      _submitting = true;
      _replyPreview = '正在分流意图：「$text」…';
    });
    _inputController.clear();
    try {
      final outcome = await submitter(text);
      if (!mounted) return;
      setState(() {
        _replyPreview = outcome.replyText;
        _submitting = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _replyPreview = '语音指令处理受阻，请稍后再试。';
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasDecision = widget.snapshot.pendingDecisions.isNotEmpty;
    final sttLabel =
        widget.sttProvider == 'mlx_whisper' ? 'mlx-whisper' : '云端 Whisper';
    final routeLabel = widget.bridgeConnected
        ? '桌边优先 · Mac 麦 ($sttLabel)'
        : widget.snapshot.agentBridge.connected
            ? '桌边优先 · Mac 麦克风'
            : '离桌独立 · 本机前台麦';
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: Container(
        decoration: const BoxDecoration(
          color: DirectionATokens.canvasPorcelain,
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 10, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: DirectionATokens.subtleLine,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: DirectionATokens.warmAmber,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              routeLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.charcoalSub,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          '静音字幕',
                          style: TextStyle(
                            fontSize: 12,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Switch.adaptive(
                          value: _silentOnly,
                          activeTrackColor: DirectionATokens.graphiteInk,
                          onChanged: (v) {
                            setState(() => _silentOnly = v);
                            widget.onToggleSilentMode(v);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // 极简呼吸声波视觉
                AnimatedBuilder(
                  animation: _waveController,
                  builder: (context, _) {
                    final t = Curves.easeInOut.transform(_waveController.value);
                    return SizedBox(
                      height: 44,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(7, (i) {
                          final dist = (3 - i).abs();
                          final base = 10.0 + (3 - dist) * 5.0;
                          final amp = (i.isEven ? t : 1 - t) * 16.0;
                          return Container(
                            width: 4,
                            height: base + amp,
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              color: dist == 0
                                  ? DirectionATokens.warmAmber
                                  : DirectionATokens.graphiteInk
                                      .withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          );
                        }),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),
                FrostedSurface(
                  borderRadius: 20,
                  padding: const EdgeInsets.all(14),
                  opacity: 0.92,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _replyPreview ??
                              (hasDecision
                                  ? '当前有未决任务：说话将自动分流为「决策审批回复」'
                                  : '当前空闲：说话将自动分流为「宠物对话或口头照料」'),
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: DirectionATokens.graphiteInk,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.onSubmitUtterance != null) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('voice_utterance_input'),
                          controller: _inputController,
                          textInputAction: TextInputAction.send,
                          onSubmitted: _submitText,
                          decoration: InputDecoration(
                            hintText: hasDecision
                                ? '输入或语音转写决策意见…'
                                : '和${widget.snapshot.pet.name}说点什么或下达照料口令…',
                            hintStyle: const TextStyle(
                              fontSize: 12.5,
                              color: DirectionATokens.mutedStone,
                            ),
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(99),
                              borderSide: const BorderSide(
                                color: DirectionATokens.subtleLine,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(99),
                              borderSide: const BorderSide(
                                color: DirectionATokens.subtleLine,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(99),
                              borderSide: const BorderSide(
                                color: DirectionATokens.graphiteInk,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 42,
                        child: FilledButton(
                          key: const ValueKey('voice_utterance_send'),
                          onPressed: _submitting
                              ? null
                              : () => _submitText(_inputController.text),
                          style: FilledButton.styleFrom(
                            backgroundColor: DirectionATokens.graphiteInk,
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            minimumSize: const Size(0, 42),
                          ),
                          child: Text(
                            _submitting ? '…' : '发送',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                // 快捷语音意图分流演练
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (hasDecision)
                      ActionChip(
                        backgroundColor: DirectionATokens.warmAmberSoft,
                        side: BorderSide(
                          color: DirectionATokens.warmAmber
                              .withValues(alpha: 0.4),
                        ),
                        label: const Text(
                          '「同意执行，直接推进」',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                        onPressed: () {
                          if (widget.onSubmitUtterance != null &&
                              widget.bridgeConnected) {
                            _submitText('同意执行，直接推进');
                          } else {
                            _runSample(
                              'approve_top',
                              '同意执行，直接推进',
                              '已自动识别为决策指令：通过当前待办并奖励${widget.snapshot.pet.name} +20 金币。',
                            );
                          }
                        },
                      ),
                    ActionChip(
                      backgroundColor: Colors.white,
                      side: const BorderSide(
                        color: DirectionATokens.subtleLine,
                      ),
                      label: const Text(
                        '「给糯米喂点吃的」',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DirectionATokens.graphiteInk,
                        ),
                      ),
                      onPressed: () => _runSample(
                        'feed',
                        '给糯米喂点吃的',
                        '${widget.snapshot.pet.name}开心地吃完了正餐，饱食度提升！',
                      ),
                    ),
                    ActionChip(
                      backgroundColor: Colors.white,
                      side: const BorderSide(
                        color: DirectionATokens.subtleLine,
                      ),
                      label: const Text(
                        '「帮我开始 2 小时打工」',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DirectionATokens.graphiteInk,
                        ),
                      ),
                      onPressed: () => _runSample(
                        'work',
                        '帮我开始 2 小时打工',
                        '已安排${widget.snapshot.pet.name}去咖啡馆打工 2 小时，到期自动结算金币。',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
