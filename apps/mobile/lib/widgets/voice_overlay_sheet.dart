import 'dart:async';

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../services/mac_bridge_client.dart';
import '../services/native_bridge.dart';
import '../services/stt/stt_config.dart';
import '../services/voice_timeline.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/frosted_surface.dart';

// 双路语音交互与意图分流抽屉（支持办公静音仅字幕、内置离线/自定义/原生采音、Mac 麦联动、自由口令直发与历史语音时间轴）
class VoiceOverlaySheet extends StatefulWidget {
  const VoiceOverlaySheet({
    super.key,
    required this.snapshot,
    required this.onSimulatedCommand,
    required this.onToggleSilentMode,
    this.onSubmitUtterance,
    this.onCaptureMacVoice,
    this.onCapturePhoneVoice,
    this.onStartPcmVoiceRecording,
    this.onStopPcmVoiceRecording,
    this.onOpenSttSettings,
    this.sttMode = SttMode.systemNative,
    this.sttStatusLabel,
    this.sttModelReady,
    this.timeline = const [],
    this.onClearTimeline,
    this.sttProvider = 'cloud',
    this.bridgeConnected = false,
  });

  final PocketPetSnapshot snapshot;
  final void Function(String commandKind, String spokenText) onSimulatedCommand;
  final ValueChanged<bool> onToggleSilentMode;
  final Future<VoiceIntentOutcome> Function(String text)? onSubmitUtterance;
  final Future<VoiceIntentOutcome?> Function()? onCaptureMacVoice;
  final Future<({VoiceIntentOutcome? outcome, String? message})> Function()?
      onCapturePhoneVoice;
  final Future<AudioRecordingStartResult> Function()? onStartPcmVoiceRecording;
  final Future<({VoiceIntentOutcome? outcome, String? message, String? errorCode})>
      Function({bool cancel})? onStopPcmVoiceRecording;
  final VoidCallback? onOpenSttSettings;
  final SttMode sttMode;
  final String? sttStatusLabel;
  final bool? sttModelReady;
  final List<VoiceTimelineEntry> timeline;
  final VoidCallback? onClearTimeline;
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
  bool _recording = false;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;
  bool _needsSttSetupHint = false;
  late List<VoiceTimelineEntry> _localTimeline;

  static const int _maxRecordingSeconds = 15;

  bool get _usesPcmRecorder =>
      widget.sttMode != SttMode.systemNative &&
      widget.onStartPcmVoiceRecording != null &&
      widget.onStopPcmVoiceRecording != null;

  @override
  void initState() {
    super.initState();
    _silentOnly = widget.snapshot.voice.silentSubtitleOnly;
    _replyPreview = widget.snapshot.voice.replyText;
    _localTimeline = List<VoiceTimelineEntry>.from(widget.timeline);
    _needsSttSetupHint =
        widget.sttMode == SttMode.localSherpa && widget.sttModelReady == false;
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  void _recordLocalTimeline(VoiceIntentOutcome outcome, {required String route}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = VoiceTimelineEntry(
      id: 'voice-$now',
      route: route,
      transcript: outcome.transcript,
      replyText: outcome.replyText,
      intent: outcome.intent,
      action: outcome.action,
      timestampMs: now,
      blockedByRiskPolicy: outcome.blockedByRiskPolicy,
    );
    _localTimeline = appendVoiceTimelineEntry(_localTimeline, entry);
  }

  @override
  void dispose() {
    _recordingTimer?.cancel();
    if (_recording) {
      unawaited(widget.onStopPcmVoiceRecording?.call(cancel: true));
    }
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
    if (text.isEmpty || _submitting || _recording) return;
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
        _recordLocalTimeline(
          outcome,
          route: widget.bridgeConnected ? 'mac_mic' : 'phone_mic',
        );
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

  Future<void> _captureFromMacMic() async {
    if (_submitting || _recording) return;
    final capturer = widget.onCaptureMacVoice;
    if (capturer == null) return;
    setState(() {
      _submitting = true;
      _replyPreview = '正在通过 Mac 麦克风收音（4 秒）…';
    });
    try {
      final outcome = await capturer();
      if (!mounted) return;
      setState(() {
        if (outcome != null) {
          _replyPreview = '「${outcome.transcript}」→ ${outcome.replyText}';
          _recordLocalTimeline(outcome, route: 'mac_mic');
        } else {
          _replyPreview =
              'Mac 麦克风暂不可用（请确认已安装 sox 或 ffmpeg 并授予麦克风权限）。';
        }
        _submitting = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _replyPreview = 'Mac 麦克风收音失败，请稍后重试。';
        _submitting = false;
      });
    }
  }

  Future<void> _captureFromPhoneMic() async {
    if (_usesPcmRecorder) {
      if (_recording) {
        await _stopPcmRecording(cancel: false);
      } else {
        await _startPcmRecording();
      }
      return;
    }

    if (_submitting) return;
    final capturer = widget.onCapturePhoneVoice;
    if (capturer == null) return;
    setState(() {
      _submitting = true;
      _replyPreview = '正在聆听本机麦克风，请说话…';
    });
    try {
      final result = await capturer();
      if (!mounted) return;
      setState(() {
        final outcome = result.outcome;
        if (outcome != null) {
          _replyPreview = '「${outcome.transcript}」→ ${outcome.replyText}';
          _recordLocalTimeline(outcome, route: 'phone_mic');
        } else {
          _replyPreview = result.message ?? '未识别到清晰语音，可直接输入文字或重试。';
        }
        _submitting = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _replyPreview = '本机麦克风收音失败，请稍后重试。';
        _submitting = false;
      });
    }
  }

  Future<void> _startPcmRecording() async {
    if (_submitting || _recording) return;
    final starter = widget.onStartPcmVoiceRecording;
    if (starter == null) return;

    setState(() {
      _submitting = true;
      _replyPreview = '正在准备麦克风…';
    });
    final res = await starter();
    if (!mounted) return;

    if (!res.ok) {
      setState(() {
        _submitting = false;
        _recording = false;
        _needsSttSetupHint = res.errorCode == 'model_not_downloaded' ||
            res.errorCode == 'invalid_config' ||
            res.errorCode == 'missing_api_key';
        _replyPreview =
            res.message.isNotEmpty ? res.message : '无法启动麦克风录音，请检查权限或设置。';
      });
      return;
    }

    _recordingTimer?.cancel();
    setState(() {
      _submitting = false;
      _recording = true;
      _recordingSeconds = 0;
      _needsSttSetupHint = false;
      _replyPreview = '正在录音中，说完请点击「完成说话」…';
    });
    _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || !_recording) {
        timer.cancel();
        return;
      }
      final nextSec = _recordingSeconds + 1;
      if (nextSec >= _maxRecordingSeconds) {
        timer.cancel();
        unawaited(_stopPcmRecording(cancel: false));
      } else {
        setState(() => _recordingSeconds = nextSec);
      }
    });
  }

  Future<void> _stopPcmRecording({required bool cancel}) async {
    _recordingTimer?.cancel();
    _recordingTimer = null;
    final stopper = widget.onStopPcmVoiceRecording;
    if (stopper == null) return;

    if (cancel) {
      setState(() {
        _recording = false;
        _recordingSeconds = 0;
        _submitting = true;
        _replyPreview = '已取消本次录音';
      });
      await stopper(cancel: true);
      if (!mounted) return;
      setState(() => _submitting = false);
      return;
    }

    setState(() {
      _recording = false;
      _recordingSeconds = 0;
      _submitting = true;
      _replyPreview = widget.sttMode == SttMode.localSherpa
          ? '正在本地离线识别语音…'
          : '正在上传自定义 STT 转写…';
    });
    try {
      final result = await stopper(cancel: false);
      if (!mounted) return;
      setState(() {
        final outcome = result.outcome;
        if (outcome != null) {
          _replyPreview = '「${outcome.transcript}」→ ${outcome.replyText}';
          _recordLocalTimeline(outcome, route: 'phone_mic');
          _needsSttSetupHint = false;
        } else {
          _needsSttSetupHint = result.errorCode == 'model_not_downloaded' ||
              result.errorCode == 'invalid_config' ||
              result.errorCode == 'missing_api_key';
          _replyPreview = result.message ?? '未识别到清晰语音，可直接输入文字或重试。';
        }
        _submitting = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _replyPreview = '语音识别失败，请稍后重试。';
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasDecision = widget.snapshot.pendingDecisions.isNotEmpty;
    final sttLabel = widget.sttStatusLabel ??
        (widget.sttProvider == 'mlx_whisper' ? 'mlx-whisper' : '云端 Whisper');
    final routeLabel = widget.bridgeConnected
        ? '桌边连接 · $sttLabel'
        : widget.snapshot.agentBridge.connected
            ? '桌边优先 · $sttLabel'
            : '本机直采 · $sttLabel';
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final canTapPhoneMic = _usesPcmRecorder
        ? (_recording || !_submitting)
        : (!_submitting && widget.onCapturePhoneVoice != null);
    final phoneMicLabel = _usesPcmRecorder
        ? (_recording
            ? '完成说话 (${_recordingSeconds}s)'
            : (_submitting ? '正在识别…' : '开始说话'))
        : (_submitting ? '正在收音…' : '本机麦说话');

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
                    if (_usesPcmRecorder || widget.onCapturePhoneVoice != null)
                      ActionChip(
                        key: const ValueKey('voice_capture_phone_mic'),
                        backgroundColor: _recording
                            ? DirectionATokens.warmAmberSoft
                            : Colors.white,
                        side: BorderSide(
                          color: _recording
                              ? DirectionATokens.warmAmber
                              : DirectionATokens.subtleLine,
                        ),
                        avatar: Icon(
                          _recording
                              ? Icons.stop_rounded
                              : Icons.graphic_eq_rounded,
                          size: 16,
                          color: _recording
                              ? DirectionATokens.warmAmber
                              : DirectionATokens.graphiteInk,
                        ),
                        label: Text(
                          phoneMicLabel,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _recording
                                ? DirectionATokens.warmAmber
                                : DirectionATokens.graphiteInk,
                          ),
                        ),
                        onPressed: canTapPhoneMic ? _captureFromPhoneMic : null,
                      ),
                    if (_recording)
                      ActionChip(
                        key: const ValueKey('voice_cancel_recording_chip'),
                        backgroundColor: Colors.white,
                        side: const BorderSide(
                          color: DirectionATokens.subtleLine,
                        ),
                        label: const Text(
                          '取消',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                        onPressed: () => _stopPcmRecording(cancel: true),
                      ),
                    if (_needsSttSetupHint && widget.onOpenSttSettings != null)
                      ActionChip(
                        key: const ValueKey('voice_open_stt_settings_chip'),
                        backgroundColor: DirectionATokens.warmAmberSoft,
                        side: BorderSide(
                          color: DirectionATokens.warmAmber
                              .withValues(alpha: 0.45),
                        ),
                        avatar: const Icon(
                          Icons.tune_rounded,
                          size: 15,
                          color: DirectionATokens.warmAmber,
                        ),
                        label: Text(
                          widget.sttMode == SttMode.localSherpa
                              ? '去下载离线模型'
                              : '去配置语音识别',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.warmAmber,
                          ),
                        ),
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onOpenSttSettings?.call();
                        },
                      ),
                    if (widget.bridgeConnected &&
                        widget.onCaptureMacVoice != null)
                      ActionChip(
                        key: const ValueKey('voice_capture_mac_mic'),
                        backgroundColor: DirectionATokens.warmAmberSoft,
                        side: BorderSide(
                          color: DirectionATokens.warmAmber
                              .withValues(alpha: 0.45),
                        ),
                        avatar: const Icon(
                          Icons.mic_none_rounded,
                          size: 16,
                          color: DirectionATokens.warmAmber,
                        ),
                        label: Text(
                          _submitting ? '正在 Mac 收音…' : 'Mac 麦收音 (4s)',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.warmAmber,
                          ),
                        ),
                        onPressed: _submitting ? null : _captureFromMacMic,
                      ),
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
                if (_localTimeline.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '历史语音时间轴',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ),
                      if (widget.onClearTimeline != null)
                        GestureDetector(
                          key: const ValueKey('voice_timeline_clear'),
                          onTap: () {
                            setState(() => _localTimeline = const []);
                            widget.onClearTimeline?.call();
                          },
                          child: const Text(
                            '清空',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: DirectionATokens.mutedStone,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Column(
                    key: const ValueKey('voice_timeline_list'),
                    children: _localTimeline.take(6).map((item) {
                      final dt = DateTime.fromMillisecondsSinceEpoch(
                        item.timestampMs,
                      );
                      final hhmm =
                          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
                      return Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.84),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: item.blockedByRiskPolicy
                                ? DirectionATokens.dangerCrimson
                                    .withValues(alpha: 0.35)
                                : DirectionATokens.subtleLine,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: item.blockedByRiskPolicy
                                        ? DirectionATokens.dangerSoft
                                        : DirectionATokens.warmAmberSoft,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    '${item.routeLabel} · ${item.intentLabel}',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: item.blockedByRiskPolicy
                                          ? DirectionATokens.dangerCrimson
                                          : DirectionATokens.warmAmber,
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  hhmm,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10.5,
                                    color: DirectionATokens.mutedStone,
                                  ),
                                ),
                              ],
                            ),
                            if (item.transcript.isNotEmpty) ...[
                              const SizedBox(height: 5),
                              Text(
                                '「${item.transcript}」',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: DirectionATokens.graphiteInk,
                                ),
                              ),
                            ],
                            if (item.replyText.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                item.replyText,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: DirectionATokens.mutedStone,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
