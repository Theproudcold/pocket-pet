import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/notification_models.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

// 二级设置页：通知与提醒（系统授权状态、总开关、三类分项、夜间免打扰与测试通知）
class NotificationSettingsPage extends StatelessWidget {
  const NotificationSettingsPage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  String _scheduleSummaryText(List<ScheduledNotificationItem> scheduled) {
    if (scheduled.isEmpty) return '当前状态饱满，暂无待发提醒';
    final next = scheduled.reduce(
      (a, b) => a.triggerAtMs <= b.triggerAtMs ? a : b,
    );
    final time = DateTime.fromMillisecondsSinceEpoch(next.triggerAtMs);
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    final label = switch (next.channel) {
      NotificationChannelKind.decisions => '待拍板决策',
      NotificationChannelKind.activity => '挂机日程',
      NotificationChannelKind.care => '温和照料',
    };
    return '已预约 ${scheduled.length} 条 · 下次：$label $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: dataListenable,
      builder: (context, data, _) {
        final prefs = data.notificationPreferences;
        final permission = data.notificationPermission;
        final granted = permission == NotificationPermissionStatus.granted;
        final unsupported =
            permission == NotificationPermissionStatus.unsupported;
        final needsPermission = !granted && !unsupported;
        final statusLabel = switch (permission) {
          NotificationPermissionStatus.granted => '已开启权限',
          NotificationPermissionStatus.denied ||
          NotificationPermissionStatus.notDetermined =>
            '未授权',
          NotificationPermissionStatus.unsupported => 'Web 预览',
        };
        final statusColor =
            granted ? DirectionATokens.warmAmber : DirectionATokens.mutedStone;

        final isDesktop = data.isDesktopMode ||
            data.capabilities.platform == 'macos' ||
            data.capabilities.platform == 'windows' ||
            data.capabilities.platform == 'linux';

        return SettingsSubpageScaffold(
          title: '通知与提醒',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (needsPermission) ...[
                SettingsNotificationBanner(
                  key: const ValueKey('notification_permission_banner'),
                  permission: permission,
                  isDesktop: isDesktop,
                  actionKey:
                      const ValueKey('button_request_notification_permission'),
                  onRequestPermission: () =>
                      data.onRequestNotificationPermission?.call(),
                ),
                const SizedBox(height: 14),
              ],
              SettingsCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Column(
                  children: [
                    if (!needsPermission)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 2),
                        child: Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '系统通知 · $statusLabel',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: statusColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    SettingsSwitchRow(
                      key: const ValueKey('switch_notifications_enabled'),
                      title: '开启通知提醒',
                      subtitle: '只在决策到达、日程完成与照料偏低时轻声提醒',
                      value: prefs.enabled,
                      activeColor: DirectionATokens.warmAmber,
                      onChanged: (v) => data.onUpdateNotificationPreferences(
                        prefs.copyWith(enabled: v),
                      ),
                    ),
                    if (prefs.enabled) ...[
                      const SettingsDivider(),
                      SettingsSwitchRow(
                        key: const ValueKey('switch_decision_alerts'),
                        title: '待拍板决策提醒',
                        subtitle: '新待办即时提醒，高危仍需主屏长按确认',
                        value: prefs.decisionAlertsEnabled,
                        activeColor: DirectionATokens.warmAmber,
                        onChanged: (v) => data.onUpdateNotificationPreferences(
                          prefs.copyWith(decisionAlertsEnabled: v),
                        ),
                      ),
                      SettingsSwitchRow(
                        key: const ValueKey('switch_activity_alerts'),
                        title: '挂机日程完成提醒',
                        subtitle: '打工、学习、出游结束时通知',
                        value: prefs.activityAlertsEnabled,
                        activeColor: DirectionATokens.warmAmber,
                        onChanged: (v) => data.onUpdateNotificationPreferences(
                          prefs.copyWith(activityAlertsEnabled: v),
                        ),
                      ),
                      SettingsSwitchRow(
                        key: const ValueKey('switch_care_alerts'),
                        title: '温和照料关怀提醒',
                        subtitle: '饱食或清洁偏低时轻声提醒，不频繁打扰',
                        value: prefs.careAlertsEnabled,
                        activeColor: DirectionATokens.warmAmber,
                        onChanged: (v) => data.onUpdateNotificationPreferences(
                          prefs.copyWith(careAlertsEnabled: v),
                        ),
                      ),
                      SettingsSwitchRow(
                        key: const ValueKey('switch_quiet_hours'),
                        title: '夜间免打扰（23:00 – 08:00）',
                        subtitle: '免打扰期间顺延关怀与日程提醒',
                        value: prefs.quietHoursEnabled,
                        activeColor: DirectionATokens.warmAmber,
                        onChanged: (v) => data.onUpdateNotificationPreferences(
                          prefs.copyWith(quietHoursEnabled: v),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (prefs.enabled) ...[
                const SizedBox(height: 16),
                SettingsCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color:
                              DirectionATokens.warmMist.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          _scheduleSummaryText(data.scheduledNotifications),
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.mutedStone,
                            height: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton(
                        key: const ValueKey('button_test_notification'),
                        onPressed: () => data.onSendTestNotification?.call(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: DirectionATokens.charcoalSub,
                          side: const BorderSide(
                            color: DirectionATokens.subtleLine,
                          ),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          minimumSize: const Size(0, 42),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          needsPermission ? '授权并发送测试通知' : '发送测试通知',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
