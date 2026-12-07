import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../protocol/growth_catalog.dart';
import '../protocol/models.dart';
import '../screens/growth_archive_sheet.dart';
import '../screens/settings/settings_widgets.dart';
import '../services/feedback_choreographer.dart';
import '../services/mac_bridge_client.dart';
import '../services/native_bridge.dart';
import '../services/stt/stt_config.dart';
import '../services/voice_timeline.dart';
import 'pet_status_detail_sheet.dart';
import 'quick_setup_sheet.dart';
import 'voice_overlay_sheet.dart';

typedef DispatchPetActionCallback = void Function(
  PetAction action, {
  String? whisper,
  WhisperTone tone,
});

typedef ShowWhisperCallback = void Function(
  String text, {
  WhisperTone tone,
});

/// 打开主屏成长与窑变档案底栏（弹窗开启后异步拉取跨端伴工复盘摘要）
Future<void> showGrowthArchiveModal({
  required BuildContext context,
  required PocketPetSnapshot Function() readSnapshot,
  required MacBridgeClient bridgeClient,
  required DispatchPetActionCallback onDispatch,
  required ShowWhisperCallback onShowWhisper,
  required VoidCallback onReplayCeremony,
}) async {
  CompanionSummary? remoteCompanionSummary;
  var requestedCompanionSummary = false;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) {
        if (!requestedCompanionSummary) {
          requestedCompanionSummary = true;
          unawaited(
            bridgeClient.fetchCompanionSummary().then((summary) {
              if (summary == null || !sheetContext.mounted) return;
              setSheetState(() {
                remoteCompanionSummary = summary;
              });
            }),
          );
        }
        final snapshot = readSnapshot();
        return GrowthArchiveSheet(
          snapshot: snapshot,
          companionSummary: remoteCompanionSummary,
          onEquipAccessories: (head, face, neck) {
            onDispatch(
              EquipAccessoriesAction(head: head, face: face, neck: neck),
            );
            setSheetState(() {});
          },
          onSwitchEvolutionPath: (path) {
            if (readSnapshot().pet.ascensionTier < 2) {
              onShowWhisper('LV.20 器灵后才可免费窑变重塑');
              return;
            }
            onDispatch(
              SwitchEvolutionPathAction(path),
              whisper: '已完成窑变重塑 · ${GrowthCatalog.pathName(path)}',
            );
            setSheetState(() {});
          },
          onEarlySwitchEvolutionPath: (path) {
            final current = readSnapshot();
            if (current.pet.stage != PetStage.adult) {
              onShowWhisper('成年后才可进行窑变重塑');
              return;
            }
            if (current.pet.kilnShards < earlyEvolutionSwitchShards) {
              final deficit =
                  earlyEvolutionSwitchShards - current.pet.kilnShards;
              onShowWhisper(
                '提前窑变重塑还差 $deficit 枚青釉窑晶',
                tone: WhisperTone.notice,
              );
              return;
            }
            onDispatch(
              SwitchEvolutionPathAction(path, payWithShards: true),
              whisper:
                  '已消耗 $earlyEvolutionSwitchShards 窑晶重塑为 ${GrowthCatalog.pathName(path)}',
              tone: WhisperTone.celebrate,
            );
            setSheetState(() {});
          },
          onReplayCeremony: () {
            Navigator.of(sheetContext).pop();
            onReplayCeremony();
          },
        );
      },
    ),
  );
}

/// 打开客厅按需状态与窑变倾向微抽屉
void showPetStatusDetailModal({
  required BuildContext context,
  required PocketPetSnapshot snapshot,
  required VoidCallback onRecallActivity,
  required VoidCallback onOpenShop,
  required VoidCallback onOpenGrowthArchive,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => PetStatusDetailSheet(
      snapshot: snapshot,
      onRecallActivity: onRecallActivity,
      onOpenShop: onOpenShop,
      onOpenGrowthArchive: onOpenGrowthArchive,
    ),
  );
}

/// 打开双路语音交互抽屉（严守高危/极高危禁止语音直批红线）
void showVoiceOverlayModal({
  required BuildContext context,
  required PocketPetSnapshot Function() readSnapshot,
  required String sttProvider,
  required bool bridgeConnected,
  required String clientDeviceSource,
  required ValueChanged<bool> onToggleSilentMode,
  required Future<VoiceIntentOutcome> Function(String text) onSubmitUtterance,
  required Future<VoiceIntentOutcome?> Function() onCaptureMacVoice,
  required Future<({VoiceIntentOutcome? outcome, String? message})> Function()
      onCapturePhoneVoice,
  Future<AudioRecordingStartResult> Function()? onStartPcmVoiceRecording,
  Future<({VoiceIntentOutcome? outcome, String? message, String? errorCode})>
      Function({bool cancel})? onStopPcmVoiceRecording,
  VoidCallback? onOpenSttSettings,
  SttMode sttMode = SttMode.systemNative,
  String? sttStatusLabel,
  bool? sttModelReady,
  required List<VoiceTimelineEntry> timeline,
  required VoidCallback onClearTimeline,
  required ShowWhisperCallback onShowWhisper,
  required void Function(PendingDecision decision, DecisionResolution res)
      onResolveDecision,
  required DispatchPetActionCallback onDispatch,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => VoiceOverlaySheet(
      snapshot: readSnapshot(),
      sttProvider: sttProvider,
      bridgeConnected: bridgeConnected,
      onToggleSilentMode: onToggleSilentMode,
      onSubmitUtterance: onSubmitUtterance,
      onCaptureMacVoice: onCaptureMacVoice,
      onCapturePhoneVoice: onCapturePhoneVoice,
      onStartPcmVoiceRecording: onStartPcmVoiceRecording,
      onStopPcmVoiceRecording: onStopPcmVoiceRecording,
      onOpenSttSettings: onOpenSttSettings,
      sttMode: sttMode,
      sttStatusLabel: sttStatusLabel,
      sttModelReady: sttModelReady,
      timeline: timeline,
      onClearTimeline: onClearTimeline,
      onSimulatedCommand: (kind, spoken) {
        final currentSnapshot = readSnapshot();
        if (kind == 'approve_top' &&
            currentSnapshot.pendingDecisions.isNotEmpty) {
          final top = currentSnapshot.pendingDecisions.first;
          // 安全红线：高危/极高危严禁通过语音快捷模拟绕过手动确认
          if (top.riskLevel == DecisionRiskLevel.high ||
              top.riskLevel == DecisionRiskLevel.critical) {
            onShowWhisper(
              top.riskLevel == DecisionRiskLevel.critical
                  ? '极高危任务禁止语音直批，请前往信箱审阅 Diff 后确认'
                  : '高危任务禁止语音直批，请前往信箱长按 1 秒确认',
            );
            return;
          }
          onResolveDecision(
            top,
            DecisionResolution(
              decisionId: top.decisionId,
              outcome:
                  top.kind == DecisionKind.choice ? 'selected' : 'approved',
              selectedOptionId: top.options?.first.id,
              voiceNote: spoken,
              resolvedFrom: clientDeviceSource,
              resolvedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        } else if (kind == 'feed') {
          onDispatch(const FeedAction(), whisper: '口头照料：已喂食正餐');
        } else if (kind == 'work') {
          onDispatch(
            const StartActivityAction(
              activityType: PetActivityType.working,
              label: '咖啡馆安静打工中',
              durationHours: 2,
            ),
            whisper: '口头日程：开始 2 小时打工',
          );
        }
      },
    ),
  );
}

/// 打开桌面侧「一键开箱向导」弹窗（实时监听最新连接态与 AI 配置）
Future<void> showQuickSetupModal({
  required BuildContext context,
  required ValueListenable<SettingsViewData> dataListenable,
  required VoidCallback onOpenConnectorPage,
  required VoidCallback onOpenAiModelPage,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => Align(
      alignment: Alignment.bottomCenter,
      child: QuickSetupSheet(
        dataListenable: dataListenable,
        onOpenConnectorPage: onOpenConnectorPage,
        onOpenAiModelPage: onOpenAiModelPage,
      ),
    ),
  );
}
