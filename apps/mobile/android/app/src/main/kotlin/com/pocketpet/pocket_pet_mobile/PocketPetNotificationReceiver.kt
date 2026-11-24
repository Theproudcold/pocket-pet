package com.pocketpet.pocket_pet_mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * 定时通知投递广播。
 *
 * AlarmManager 唤醒后仅做通知栏展示，不启动 Flutter Engine、不触发任何状态结算，
 * 从根上守住「零引擎唤醒 + 零后台轮询」红线。
 */
class PocketPetNotificationReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val numericId =
            intent.getIntExtra(LocalNotificationScheduler.EXTRA_NUMERIC_ID, -1)
        if (numericId <= 0) return

        LocalNotificationScheduler.showNotification(
            context = context,
            id = intent.getStringExtra(LocalNotificationScheduler.EXTRA_ID)
                ?: "scheduled_$numericId",
            numericId = numericId,
            channelId = intent.getStringExtra(LocalNotificationScheduler.EXTRA_CHANNEL)
                ?: LocalNotificationScheduler.CHANNEL_CARE,
            title = intent.getStringExtra(LocalNotificationScheduler.EXTRA_TITLE)
                ?: "Pocket Pet",
            body = intent.getStringExtra(LocalNotificationScheduler.EXTRA_BODY) ?: "",
            route = intent.getStringExtra(LocalNotificationScheduler.EXTRA_ROUTE)
                ?: "pocketpet://care",
            isHighRisk =
                intent.getBooleanExtra(LocalNotificationScheduler.EXTRA_IS_HIGH_RISK, false)
        )
        LocalNotificationScheduler.markScheduleConsumed(context, numericId)
    }
}
