import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import '../widgets/pet_ceramic_painter.dart';
import '../widgets/pet_stage_view.dart';
import 'desktop_pet_controller.dart';
import 'feedback_choreographer.dart';
import 'notification_models.dart';
import 'sound_models.dart';

/// 主工作台引擎 -> 独立透明桌宠窗口引擎的状态同步载荷（纯 JSON，零状态机复制）
class DesktopPetOverlayStatePayload {
  const DesktopPetOverlayStatePayload({
    required this.snapshot,
    required this.preferences,
    required this.alwaysOnTop,
    this.workbenchVisible = true,
    this.randomActionsEnabled = true,
    this.hapticsEnabled = true,
    this.soundPreferences = const SoundPreferences(),
    this.notificationPreferences = const NotificationPreferences(),
    this.whisperMessage,
    this.whisperTone = WhisperTone.calm,
    this.whisperRevision = 0,
    this.fxTrigger,
  });

  final PocketPetSnapshot snapshot;
  final DesktopPetPreferences preferences;
  final bool alwaysOnTop;
  final bool workbenchVisible;
  final bool randomActionsEnabled;
  final bool hapticsEnabled;
  final SoundPreferences soundPreferences;
  final NotificationPreferences notificationPreferences;
  final String? whisperMessage;
  final WhisperTone whisperTone;
  final int whisperRevision;
  final PetFxTrigger? fxTrigger;

  Map<String, dynamic> toJson() => {
    'snapshot': snapshot.toJson(),
    'preferences': preferences.toJson(),
    'alwaysOnTop': alwaysOnTop,
    'workbenchVisible': workbenchVisible,
    'randomActionsEnabled': randomActionsEnabled,
    'hapticsEnabled': hapticsEnabled,
    'soundPreferences': soundPreferences.toJson(),
    'notificationPreferences': notificationPreferences.toJson(),
    'whisperMessage': whisperMessage,
    'whisperTone': whisperTone.name,
    'whisperRevision': whisperRevision,
    'fxTrigger': fxTrigger == null ? null : _encodeFxTrigger(fxTrigger!),
  };

  static DesktopPetOverlayStatePayload? tryFromJson(Map<String, dynamic> map) {
    final snapshotRaw = map['snapshot'];
    if (snapshotRaw is! Map) return null;
    try {
      final snapshotMap = _normalizeStringMap(snapshotRaw);
      final prefsRaw = map['preferences'];
      final soundRaw = map['soundPreferences'];
      final notifRaw = map['notificationPreferences'];
      final fxRaw = map['fxTrigger'];

      return DesktopPetOverlayStatePayload(
        snapshot: PocketPetSnapshot.fromJson(snapshotMap),
        preferences: prefsRaw is Map
            ? DesktopPetPreferences.fromJson(_normalizeStringMap(prefsRaw))
            : const DesktopPetPreferences(),
        alwaysOnTop: (map['alwaysOnTop'] as bool?) ?? true,
        workbenchVisible: (map['workbenchVisible'] as bool?) ?? true,
        randomActionsEnabled: (map['randomActionsEnabled'] as bool?) ?? true,
        hapticsEnabled: (map['hapticsEnabled'] as bool?) ?? true,
        soundPreferences: soundRaw is Map
            ? SoundPreferences.fromJson(_normalizeStringMap(soundRaw))
            : const SoundPreferences(),
        notificationPreferences: notifRaw is Map
            ? NotificationPreferences.fromJson(_normalizeStringMap(notifRaw))
            : const NotificationPreferences(),
        whisperMessage: map['whisperMessage'] as String?,
        whisperTone: _parseWhisperTone(map['whisperTone'] as String?),
        whisperRevision: (map['whisperRevision'] as num?)?.toInt() ?? 0,
        fxTrigger: fxRaw is Map
            ? _decodeFxTrigger(_normalizeStringMap(fxRaw))
            : null,
      );
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _encodeFxTrigger(PetFxTrigger trigger) => {
    'id': trigger.id,
    'kind': trigger.kind.name,
    'caption': trigger.caption,
    'reaction': trigger.reaction?.name,
    'faceOverride': trigger.faceOverride?.name,
    'faceDurationMs': trigger.faceDurationMs,
    'showFxOverlay': trigger.showFxOverlay,
  };

  static PetFxTrigger? _decodeFxTrigger(Map<String, dynamic> map) {
    final id = (map['id'] as num?)?.toInt();
    final kindRaw = map['kind'] as String?;
    if (id == null || kindRaw == null) return null;
    final kind = _enumByName(PetFxKind.values, kindRaw);
    if (kind == null) return null;
    final reactionRaw = map['reaction'] as String?;
    final faceRaw = map['faceOverride'] as String?;
    return PetFxTrigger(
      id: id,
      kind: kind,
      caption: map['caption'] as String?,
      reaction: reactionRaw == null
          ? null
          : _enumByName(PetReactionKind.values, reactionRaw),
      faceOverride: faceRaw == null
          ? null
          : _enumByName(PetFaceOverride.values, faceRaw),
      faceDurationMs: (map['faceDurationMs'] as num?)?.toInt() ?? 1050,
      showFxOverlay: (map['showFxOverlay'] as bool?) ?? true,
    );
  }

  static WhisperTone _parseWhisperTone(String? raw) {
    if (raw == null) return WhisperTone.calm;
    return _enumByName(WhisperTone.values, raw) ?? WhisperTone.calm;
  }

  static T? _enumByName<T extends Enum>(List<T> values, String name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }
}

/// 独立透明桌宠窗口引擎 -> 主工作台引擎的交互事件契约
sealed class DesktopPetOverlayEvent {
  const DesktopPetOverlayEvent();

  Map<String, dynamic> toJson();

  static DesktopPetOverlayEvent? tryFromJson(Map<String, dynamic> map) {
    final event = map['event'] as String?;
    switch (event) {
      case 'ready':
        return const DesktopPetOverlayReadyEvent();
      case 'tap_settled':
        final combo = (map['comboCount'] as num?)?.toInt() ?? 1;
        return DesktopPetOverlayTapSettledEvent(combo);
      case 'combo_milestone':
        final count = (map['count'] as num?)?.toInt() ?? 0;
        return DesktopPetOverlayComboMilestoneEvent(count);
      case 'combo_end':
        final finalCount = (map['finalCount'] as num?)?.toInt() ?? 0;
        return DesktopPetOverlayComboEndEvent(finalCount);
      case 'care_action':
        final actionRaw = map['action'];
        if (actionRaw is! Map) return null;
        try {
          final action = PetAction.fromJson(_normalizeStringMap(actionRaw));
          return DesktopPetOverlayCareActionEvent(action);
        } catch (_) {
          return null;
        }
      case 'resolve_decision':
        final decisionId = map['decisionId'] as String?;
        final resRaw = map['resolution'];
        if (decisionId == null || decisionId.isEmpty || resRaw is! Map) {
          return null;
        }
        try {
          final res = DecisionResolution.fromJson(_normalizeStringMap(resRaw));
          return DesktopPetOverlayResolveDecisionEvent(
            decisionId: decisionId,
            resolution: res,
          );
        } catch (_) {
          return null;
        }
      case 'open_workbench':
        return const DesktopPetOverlayOpenWorkbenchEvent();
      case 'open_inbox':
        return const DesktopPetOverlayOpenInboxEvent();
      case 'open_voice':
        return const DesktopPetOverlayOpenVoiceEvent();
      case 'toggle_roaming':
        return const DesktopPetOverlayToggleRoamingEvent();
      case 'request_context_menu':
        return const DesktopPetOverlayRequestContextMenuEvent();
      case 'hide_pet':
        return const DesktopPetOverlayHidePetEvent();
      default:
        return null;
    }
  }
}

class DesktopPetOverlayReadyEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayReadyEvent();

  @override
  Map<String, dynamic> toJson() => const {'event': 'ready'};
}

class DesktopPetOverlayTapSettledEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayTapSettledEvent(this.comboCount);
  final int comboCount;

  @override
  Map<String, dynamic> toJson() => {
    'event': 'tap_settled',
    'comboCount': comboCount,
  };
}

class DesktopPetOverlayComboMilestoneEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayComboMilestoneEvent(this.count);
  final int count;

  @override
  Map<String, dynamic> toJson() => {
    'event': 'combo_milestone',
    'count': count,
  };
}

class DesktopPetOverlayComboEndEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayComboEndEvent(this.finalCount);
  final int finalCount;

  @override
  Map<String, dynamic> toJson() => {
    'event': 'combo_end',
    'finalCount': finalCount,
  };
}

class DesktopPetOverlayCareActionEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayCareActionEvent(this.action);
  final PetAction action;

  @override
  Map<String, dynamic> toJson() => {
    'event': 'care_action',
    'action': _encodePetAction(action),
  };
}

Map<String, dynamic> _encodePetAction(PetAction action) => switch (action) {
  FeedAction() => const {'type': 'feed'},
  SnackAction() => const {'type': 'snack'},
  CleanAction() => const {'type': 'clean'},
  MedicineAction() => const {'type': 'medicine'},
  PetTapAction(:final comboCount) => {
    'type': 'pet_tap',
    'comboCount': ?comboCount,
  },
  CollectCoinsAction() => const {'type': 'collect_coins'},
  StartActivityAction(:final activityType, :final label, :final durationHours) =>
    {
      'type': 'start_activity',
      'activityType': activityType.wireValue,
      'label': ?label,
      'durationHours': ?durationHours,
    },
  CancelActivityAction() => const {'type': 'cancel_activity'},
  ResolveDecisionAction(:final resolution) => {
    'type': 'resolve_decision',
    'resolution': resolution.toJson(),
  },
  EquipAccessoriesAction(:final head, :final face, :final neck) => {
    'type': 'equip_accessories',
    'head': ?head,
    'face': ?face,
    'neck': ?neck,
  },
  SwitchEvolutionPathAction(:final path, :final payWithShards) => {
    'type': 'switch_evolution_path',
    'path': path,
    'payWithShards': payWithShards,
  },
  ClaimDailyCheckInAction() => const {'type': 'claim_daily_checkin'},
  ClaimAchievementRewardAction(:final achievementId) => {
    'type': 'claim_achievement_reward',
    'achievementId': achievementId,
  },
  BuyAccessoryAction(:final slot, :final value, :final currency) => {
    'type': 'buy_accessory',
    'slot': slot,
    'value': value,
    'currency': currency,
  },
  RedeemStampItemAction(:final itemId) => {
    'type': 'redeem_stamp_item',
    'itemId': itemId,
  },
  UseKilnTeaAction() => const {'type': 'use_kiln_tea'},
  ClaimWeeklyJournalAction() => const {'type': 'claim_weekly_journal'},
  BuyCoasterAction(:final coasterId, :final currency) => {
    'type': 'buy_coaster',
    'coasterId': coasterId,
    'currency': currency,
  },
  EquipCoasterAction(:final coasterId) => {
    'type': 'equip_coaster',
    'coasterId': coasterId,
  },
};

class DesktopPetOverlayResolveDecisionEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayResolveDecisionEvent({
    required this.decisionId,
    required this.resolution,
  });

  final String decisionId;
  final DecisionResolution resolution;

  @override
  Map<String, dynamic> toJson() => {
    'event': 'resolve_decision',
    'decisionId': decisionId,
    'resolution': resolution.toJson(),
  };
}

class DesktopPetOverlayOpenWorkbenchEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayOpenWorkbenchEvent();

  @override
  Map<String, dynamic> toJson() => const {'event': 'open_workbench'};
}

class DesktopPetOverlayOpenInboxEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayOpenInboxEvent();

  @override
  Map<String, dynamic> toJson() => const {'event': 'open_inbox'};
}

class DesktopPetOverlayOpenVoiceEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayOpenVoiceEvent();

  @override
  Map<String, dynamic> toJson() => const {'event': 'open_voice'};
}

class DesktopPetOverlayToggleRoamingEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayToggleRoamingEvent();

  @override
  Map<String, dynamic> toJson() => const {'event': 'toggle_roaming'};
}

class DesktopPetOverlayRequestContextMenuEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayRequestContextMenuEvent();

  @override
  Map<String, dynamic> toJson() => const {'event': 'request_context_menu'};
}

class DesktopPetOverlayHidePetEvent extends DesktopPetOverlayEvent {
  const DesktopPetOverlayHidePetEvent();

  @override
  Map<String, dynamic> toJson() => const {'event': 'hide_pet'};
}

/// 独立桌宠窗口引擎使用的原生通道封装（支持测试替身注入）
class DesktopPetOverlayBridge {
  DesktopPetOverlayBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.pocketpet/desktop_pet_overlay';

  final MethodChannel _channel;
  bool _handlerInstalled = false;

  void Function(DesktopPetOverlayStatePayload payload)? onStateSynced;
  void Function(bool hovering)? onHoverChanged;
  void Function(double nx, double ny)? onCursorLook;
  void Function(bool dragging, double tilt, double vx, double vy)?
  onDragStateChanged;
  void Function(bool visible)? onVisibilityChanged;
  void Function(String anchor, bool arriveOnly)? onTriggerTeleport;

  bool get _supportsNative => !kIsWeb;

  void attach() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler(_handleIncomingCall);
  }

  void detach() {
    if (!_handlerInstalled) return;
    _handlerInstalled = false;
    _channel.setMethodCallHandler(null);
  }

  Future<dynamic> _handleIncomingCall(MethodCall call) async {
    final raw = call.arguments;
    final args = raw is Map ? _normalizeStringMap(raw) : const <String, dynamic>{};

    switch (call.method) {
      case 'syncState':
        final payload = DesktopPetOverlayStatePayload.tryFromJson(args);
        if (payload != null) {
          onStateSynced?.call(payload);
        }
      case 'onHoverChanged':
        final hovering = (args['hovering'] as bool?) ?? false;
        onHoverChanged?.call(hovering);
      case 'onCursorLook':
        final nx = (args['nx'] as num?)?.toDouble() ?? 0.0;
        final ny = (args['ny'] as num?)?.toDouble() ?? 0.0;
        onCursorLook?.call(nx, ny);
      case 'onDragState':
        final dragging = (args['dragging'] as bool?) ?? false;
        final tilt = (args['tilt'] as num?)?.toDouble() ?? 0.0;
        final vx = (args['vx'] as num?)?.toDouble() ?? 0.0;
        final vy = (args['vy'] as num?)?.toDouble() ?? 0.0;
        onDragStateChanged?.call(dragging, tilt, vx, vy);
      case 'onVisibilityChanged':
        final visible = (args['visible'] as bool?) ?? true;
        onVisibilityChanged?.call(visible);
      case 'onTriggerTeleport':
        final anchor = (args['anchor'] as String?) ?? 'bottom_right';
        final arriveOnly = (args['arriveOnly'] as bool?) ?? false;
        onTriggerTeleport?.call(anchor, arriveOnly);
    }
    return null;
  }

  Future<void> notifyReady() async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('ready');
    } on MissingPluginException {
      // 测试环境安全忽略
    } on PlatformException {
      // 忽略
    }
  }

  Future<void> emitEvent(DesktopPetOverlayEvent event) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('emitEvent', event.toJson());
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  Future<void> setHitRegions(List<Rect> rects) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('setHitRegions', {
        'rects': rects
            .map(
              (r) => {'x': r.left, 'y': r.top, 'w': r.width, 'h': r.height},
            )
            .toList(growable: false),
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  Future<bool> beginDrag() async {
    if (!_supportsNative) return false;
    try {
      return (await _channel.invokeMethod<bool>('beginDrag')) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> endDrag() async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('endDrag');
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  Future<bool> moveWindow(
    double x,
    double y, {
    bool clampToScreen = true,
  }) async {
    if (!_supportsNative) return false;
    try {
      return (await _channel.invokeMethod<bool>('moveWindow', {
            'x': x,
            'y': y,
            'clampToScreen': clampToScreen,
          })) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<DesktopScreenMetrics?> getScreenMetrics() async {
    if (!_supportsNative) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getScreenMetrics',
      );
      if (raw == null) return null;
      return DesktopScreenMetrics.fromMap(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> teleportWindow(String anchor, {bool animated = false}) async {
    if (!_supportsNative) return false;
    try {
      return (await _channel.invokeMethod<bool>('teleportWindow', {
            'anchor': anchor,
            'animated': animated,
          })) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> setWindowScale(double scale) async {
    if (!_supportsNative) return false;
    try {
      return (await _channel.invokeMethod<bool>('setWindowScale', {
            'scale': scale,
          })) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

Map<String, dynamic> _normalizeStringMap(Map<dynamic, dynamic> raw) {
  final result = <String, dynamic>{};
  raw.forEach((key, value) {
    final k = key.toString();
    if (value is Map) {
      result[k] = _normalizeStringMap(value);
    } else if (value is List) {
      result[k] = value
          .map((item) => item is Map ? _normalizeStringMap(item) : item)
          .toList(growable: false);
    } else {
      result[k] = value;
    }
  });
  return result;
}
