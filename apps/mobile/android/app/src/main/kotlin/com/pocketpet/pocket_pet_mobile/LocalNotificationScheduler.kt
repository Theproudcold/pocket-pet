package com.pocketpet.pocket_pet_mobile

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings

/**
 * 极薄本地通知调度器：仅使用 Android 标准 SDK（NotificationManager + AlarmManager + BroadcastReceiver）。
 *
 * 设计约束：
 * - 零新增 Gradle 依赖，不申请 SCHEDULE_EXACT_ALARM 敏感权限，使用 setAndAllowWhileIdle 松散预约。
 * - 通知栏严禁提供「一键批准」快捷 Action；点击统一经 Deep Link 回主屏审阅。
 * - 定时预约按稳定数字 ID 差分替换，避免重复闹钟与连环弹窗。
 */
object LocalNotificationScheduler {

    const val CHANNEL_DECISIONS = "pocket_pet_decisions"
    const val CHANNEL_ACTIVITY = "pocket_pet_activity"
    const val CHANNEL_CARE = "pocket_pet_care"

    const val EXTRA_ID = "id"
    const val EXTRA_NUMERIC_ID = "numericId"
    const val EXTRA_CHANNEL = "channel"
    const val EXTRA_TITLE = "title"
    const val EXTRA_BODY = "body"
    const val EXTRA_ROUTE = "route"
    const val EXTRA_IS_HIGH_RISK = "isHighRisk"

    /** 通知点击后由 Activity 读取并回传 Flutter 的路由 extra */
    const val NOTIFICATION_ROUTE_EXTRA = "pocket_pet_notification_route"

    private const val PREFS_NAME = "pocket_pet_notifications_prefs"
    private const val KEY_SCHEDULED_IDS = "scheduled_numeric_ids"
    private const val KEY_PERMISSION_REQUESTED = "post_notifications_requested"
    private const val ACTION_SHOW_SCHEDULED =
        "com.pocketpet.pocket_pet_mobile.SHOW_SCHEDULED_NOTIFICATION"

    /** Android 8.0+ 统一创建三个通知渠道（决策横幅 / 日程默认 / 照料静默） */
    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return

        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_DECISIONS,
                "待拍板决策",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "电脑端 Agent 推来、需要你审阅拍板的待办"
                enableVibration(true)
            }
        )
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ACTIVITY,
                "挂机日程完成",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "打工、学习或出游日程结束时的温和提醒"
            }
        )
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_CARE,
                "温和照料关怀",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "饱食或清洁偏低时的轻声提醒，不频繁打扰"
                setSound(null, null)
            }
        )
    }

    /** 返回 granted / notDetermined / denied；API 33+ 同时校验运行时 POST_NOTIFICATIONS 权限 */
    fun getPermissionStatus(context: Context): String {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return "granted"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return if (hasRequestedPermission(context)) "denied" else "notDetermined"
        }
        if (!manager.areNotificationsEnabled()) return "denied"
        return "granted"
    }

    fun hasRequestedPermission(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getBoolean(KEY_PERMISSION_REQUESTED, false)
    }

    fun markPermissionRequested(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putBoolean(KEY_PERMISSION_REQUESTED, true).apply()
    }

    /** 打开当前应用的系统通知设置页（用于用户拒绝权限或系统关闭通知开关时的兜底引导） */
    fun openNotificationSettings(context: Context): Boolean {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            }
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.fromParts("package", context.packageName, null)
            }
        }.apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return try {
            context.startActivity(intent)
            true
        } catch (_: Exception) {
            try {
                val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.fromParts("package", context.packageName, null)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(fallback)
                true
            } catch (e: Exception) {
                NativeFileLogger.warn("notify", "打开系统通知设置页失败", throwable = e)
                false
            }
        }
    }

    /** 展示一条本地通知；未获通知权限时直接返回 false，绝不假报送达 */
    fun showNotification(
        context: Context,
        id: String,
        numericId: Int,
        channelId: String,
        title: String,
        body: String,
        route: String,
        isHighRisk: Boolean
    ): Boolean {
        if (numericId <= 0) return false
        if (getPermissionStatus(context) != "granted") return false
        ensureChannels(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return false

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(NOTIFICATION_ROUTE_EXTRA, route)
            data = Uri.parse(route)
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val contentIntent =
            PendingIntent.getActivity(context, numericId, launchIntent, pendingFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        builder
            .setSmallIcon(R.drawable.ic_stat_pocket_pet)
            .setColor(0xFFD97736.toInt())
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            // 显式允许镜像转发至小米手环等穿戴设备，且每次推送都重新触发提醒震动
            .setLocalOnly(false)
            .setOnlyAlertOnce(false)
            .setShowWhen(true)
            .setWhen(System.currentTimeMillis())
            .setCategory(
                if (isHighRisk || channelId == CHANNEL_DECISIONS) {
                    Notification.CATEGORY_MESSAGE
                } else {
                    Notification.CATEGORY_REMINDER
                }
            )
        // 刻意不添加任何快捷批准 Action：高危与极高危决策必须回主屏审阅后长按确认
        val tag = id.ifEmpty { numericId.toString() }
        manager.notify(tag, numericId, builder.build())
        return true
    }

    /**
     * 全量替换定时预约：先取消上一轮所有闹钟，仅为 triggerAtMs 仍晚于当前时刻的条目预约。
     * 使用 setAndAllowWhileIdle（非精确闹钟），不触碰 SCHEDULE_EXACT_ALARM 权限。
     */
    fun syncScheduledNotifications(
        context: Context,
        items: List<Map<String, Any?>>
    ) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val previousIds = prefs.getStringSet(KEY_SCHEDULED_IDS, emptySet()) ?: emptySet()
        for (raw in previousIds) {
            val numericId = raw.toIntOrNull() ?: continue
            cancelAlarm(alarmManager, context, numericId)
        }

        val now = System.currentTimeMillis()
        val freshIds = mutableSetOf<String>()
        for (item in items) {
            val numericId = (item[EXTRA_NUMERIC_ID] as? Number)?.toInt() ?: continue
            val triggerAtMs = (item["triggerAtMs"] as? Number)?.toLong() ?: continue
            if (numericId <= 0 || triggerAtMs <= now) continue

            val intent = buildScheduleIntent(context, numericId).apply {
                putExtra(EXTRA_ID, item[EXTRA_ID] as? String ?: "")
                putExtra(EXTRA_NUMERIC_ID, numericId)
                putExtra(EXTRA_CHANNEL, item[EXTRA_CHANNEL] as? String ?: CHANNEL_CARE)
                putExtra(EXTRA_TITLE, item[EXTRA_TITLE] as? String ?: "Pocket Pet")
                putExtra(EXTRA_BODY, item[EXTRA_BODY] as? String ?: "")
                putExtra(EXTRA_ROUTE, item[EXTRA_ROUTE] as? String ?: "pocketpet://care")
                putExtra(EXTRA_IS_HIGH_RISK, item[EXTRA_IS_HIGH_RISK] as? Boolean ?: false)
            }
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                numericId,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            alarmManager.setAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                triggerAtMs,
                pendingIntent
            )
            freshIds.add(numericId.toString())
        }
        prefs.edit().putStringSet(KEY_SCHEDULED_IDS, freshIds).apply()
    }

    /** 取消单条通知与其对应闹钟（决策已解决 / 过期时调用） */
    fun cancelNotification(context: Context, id: String, numericId: Int) {
        if (numericId > 0) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            if (alarmManager != null) {
                cancelAlarm(alarmManager, context, numericId)
            }
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as? NotificationManager
            val tag = id.ifEmpty { numericId.toString() }
            manager?.cancel(tag, numericId)
        }
        removeScheduledId(context, numericId)
    }

    /** 取消全部通知与定时预约（总开关关闭时调用） */
    fun cancelAll(context: Context) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager
        manager?.cancelAll()

        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val previousIds = prefs.getStringSet(KEY_SCHEDULED_IDS, emptySet()) ?: emptySet()
        for (raw in previousIds) {
            val numericId = raw.toIntOrNull() ?: continue
            if (alarmManager != null) {
                cancelAlarm(alarmManager, context, numericId)
            }
        }
        prefs.edit().remove(KEY_SCHEDULED_IDS).apply()
    }

    /** 闹钟已投递后从排程记录中移除，避免下一轮整表取消时误伤 */
    fun markScheduleConsumed(context: Context, numericId: Int) {
        removeScheduledId(context, numericId)
    }

    private fun removeScheduledId(context: Context, numericId: Int) {
        if (numericId <= 0) return
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val current = prefs.getStringSet(KEY_SCHEDULED_IDS, emptySet()) ?: emptySet()
        val raw = numericId.toString()
        if (current.contains(raw)) {
            prefs.edit().putStringSet(KEY_SCHEDULED_IDS, current - raw).apply()
        }
    }

    private fun cancelAlarm(
        alarmManager: AlarmManager,
        context: Context,
        numericId: Int
    ) {
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            numericId,
            buildScheduleIntent(context, numericId),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        ) ?: return
        alarmManager.cancel(pendingIntent)
        pendingIntent.cancel()
    }

    /** 广播 Intent 的 action/data 决定 PendingIntent 匹配，extras 不参与匹配 */
    private fun buildScheduleIntent(context: Context, numericId: Int): Intent =
        Intent(context, PocketPetNotificationReceiver::class.java).apply {
            action = ACTION_SHOW_SCHEDULED
            data = Uri.parse("pocketpet://notification/$numericId")
        }
}
