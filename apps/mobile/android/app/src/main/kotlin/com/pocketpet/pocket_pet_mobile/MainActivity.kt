package com.pocketpet.pocket_pet_mobile

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Android 主入口：挂载极薄原生硬件桥接 MethodChannel（com.pocketpet/native_bridge）。
 * 保持 90%+ 业务逻辑在 Flutter 层，原生仅承接 ContentProvider 通知、动作出队、线性马达、
 * 背屏包导出与本地通知调度。
 */
class MainActivity : FlutterActivity() {

    private lateinit var dbHelper: PocketPetDatabaseHelper
    private var nativeChannel: MethodChannel? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingNotificationRoute: String? = null
    private var rearActionReceiver: BroadcastReceiver? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // 必须在 super.onCreate 启动 FlutterEngine 之前捕获冷启动 Deep Link，
        // 避免 Dart initState 先调用 consumeInitialNotificationRoute 读到 null
        captureNotificationIntent(intent, allowImmediateDelivery = false)
        super.onCreate(savedInstanceState)
        registerRearActionReceiver()
    }

    /** 监听背屏 ContentProvider 包内广播，实现背屏触控动作毫秒级回流主屏 Flutter 状态机 */
    private fun registerRearActionReceiver() {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                val actionType = intent?.getStringExtra(PocketPetContentProvider.EXTRA_ACTION_TYPE)
                    ?: "unknown"
                runOnUiThread {
                    nativeChannel?.invokeMethod(
                        "onRearActionReceived",
                        mapOf("actionType" to actionType)
                    )
                }
            }
        }
        rearActionReceiver = receiver
        val filter = IntentFilter(PocketPetContentProvider.ACTION_REAR_ACTION_ENQUEUED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(receiver, filter)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // App 已在后台运行时通道已就绪，直接回传 Flutter 触发 Tab 切换
        captureNotificationIntent(intent, allowImmediateDelivery = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        dbHelper = PocketPetDatabaseHelper(applicationContext)
        LocalNotificationScheduler.ensureChannels(this)

        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME
        )
        nativeChannel = channel

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getDeviceCapabilities" -> {
                    val prefs = getSharedPreferences(
                        PocketPetContentProvider.PREFS_BRIDGE,
                        Context.MODE_PRIVATE
                    )
                    val configured = !prefs.getString(
                        PocketPetContentProvider.KEY_BASE_URL,
                        null
                    ).isNullOrEmpty()
                    result.success(
                        mapOf(
                            "platform" to "android",
                            "hasShizukuInstalled" to RearScreenPackageExporter.isShizukuInstalled(this),
                            "providerAuthority" to "content://${PocketPetContentProvider.AUTHORITY}/state",
                            "iosLiveActivitySupported" to false,
                            "macBridgeConfigured" to configured
                        )
                    )
                }

                "notifySnapshotChanged" -> {
                    val snapshotJson = call.argument<String>("snapshotJson")
                    val updatedAt = call.argument<Number>("updatedAt")?.toLong()
                        ?: System.currentTimeMillis()
                    if (snapshotJson != null) {
                        dbHelper.upsertSnapshot(snapshotJson, updatedAt)
                    }
                    contentResolver.notifyChange(PocketPetContentProvider.STATE_URI, null)
                    result.success(null)
                }

                "drainPendingRearActions" -> {
                    result.success(dbHelper.drainPendingActions())
                }

                "playLinearHaptic" -> {
                    val timeline = call.argument<List<Int>>("timelineMs")
                    val patternKey = call.argument<String>("patternKey") ?: "pet_tap"
                    // 优先使用精准振幅预设波形，未命中时回退到透传 timelineMs
                    val handled = if (LinearHapticPlayer.hasPreset(patternKey)) {
                        LinearHapticPlayer.playPreset(this, patternKey)
                    } else if (!timeline.isNullOrEmpty()) {
                        LinearHapticPlayer.playTimelineMs(this, timeline)
                    } else {
                        LinearHapticPlayer.playPreset(this, patternKey)
                    }
                    result.success(handled)
                }

                "exportRearScreenBundle" -> {
                    val preferShizuku = call.argument<Boolean>("preferShizuku") ?: false
                    val manifestXml = call.argument<String>("manifestXml") ?: ""
                    val indexHtml = call.argument<String>("indexHtml") ?: ""
                    val calibrationJson = call.argument<String>("calibrationJson") ?: "{}"
                    val exportResult = RearScreenPackageExporter.export(
                        context = this,
                        preferShizuku = preferShizuku,
                        manifestXml = manifestXml,
                        indexHtml = indexHtml,
                        calibrationJson = calibrationJson
                    )
                    result.success(exportResult)
                }

                "openRearScreenSettings" -> {
                    result.success(RearScreenPackageExporter.openRearScreenSettings(this))
                }

                "saveBridgeCredentials" -> {
                    val baseUrl = call.argument<String>("baseUrl") ?: ""
                    val token = call.argument<String>("bearerToken") ?: ""
                    getSharedPreferences(
                        PocketPetContentProvider.PREFS_BRIDGE,
                        Context.MODE_PRIVATE
                    ).edit()
                        .putString(PocketPetContentProvider.KEY_BASE_URL, baseUrl)
                        .putString(PocketPetContentProvider.KEY_BEARER_TOKEN, token)
                        .apply()
                    result.success(null)
                }

                "syncIosLiveActivity" -> {
                    // Android 端无 iOS 灵动岛，直接返回成功保持跨端调用一致
                    result.success(null)
                }

                "getNotificationPermissionStatus" -> {
                    result.success(LocalNotificationScheduler.getPermissionStatus(this))
                }

                "requestNotificationPermission" -> {
                    val currentStatus = LocalNotificationScheduler.getPermissionStatus(this)
                    if (currentStatus == "granted") {
                        result.success("granted")
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        val requestedBefore =
                            LocalNotificationScheduler.hasRequestedPermission(this)
                        val canShowRationale =
                            shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)
                        if (requestedBefore && !canShowRationale) {
                            // 已被永久拒绝（系统不再弹出授权框），直接拉起系统通知设置页
                            LocalNotificationScheduler.openNotificationSettings(this)
                            result.success("denied")
                        } else if (pendingPermissionResult != null) {
                            // 防止重复点击导致前一个 Dart Future 被覆盖挂起
                            result.success(currentStatus)
                        } else {
                            LocalNotificationScheduler.markPermissionRequested(this)
                            pendingPermissionResult = result
                            requestPermissions(
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                NOTIFICATION_PERMISSION_REQUEST_CODE
                            )
                        }
                    } else {
                        // Android 12 及以下或系统通知总开关被手动关闭，直接跳转系统通知设置页
                        LocalNotificationScheduler.openNotificationSettings(this)
                        result.success("denied")
                    }
                }

                "openNotificationSettings" -> {
                    result.success(LocalNotificationScheduler.openNotificationSettings(this))
                }

                "showLocalNotification" -> {
                    val numericId = call.argument<Number>("numericId")?.toInt() ?: -1
                    if (numericId > 0) {
                        val delivered = LocalNotificationScheduler.showNotification(
                            context = this,
                            id = call.argument<String>("id") ?: "notification_$numericId",
                            numericId = numericId,
                            channelId = call.argument<String>("channel")
                                ?: LocalNotificationScheduler.CHANNEL_CARE,
                            title = call.argument<String>("title") ?: "Pocket Pet",
                            body = call.argument<String>("body") ?: "",
                            route = call.argument<String>("route") ?: "pocketpet://care",
                            isHighRisk = call.argument<Boolean>("isHighRisk") ?: false
                        )
                        result.success(delivered)
                    } else {
                        result.success(false)
                    }
                }

                "syncScheduledNotifications" -> {
                    @Suppress("UNCHECKED_CAST")
                    val items = call.argument<List<Map<String, Any?>>>("items")
                        ?: emptyList()
                    LocalNotificationScheduler.syncScheduledNotifications(this, items)
                    result.success(null)
                }

                "cancelLocalNotification" -> {
                    LocalNotificationScheduler.cancelNotification(
                        context = this,
                        id = call.argument<String>("id") ?: "",
                        numericId = call.argument<Number>("numericId")?.toInt() ?: -1
                    )
                    result.success(null)
                }

                "cancelAllLocalNotifications" -> {
                    LocalNotificationScheduler.cancelAll(this)
                    result.success(null)
                }

                "consumeInitialNotificationRoute" -> {
                    val route = pendingNotificationRoute
                    pendingNotificationRoute = null
                    result.success(route)
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
            val result = pendingPermissionResult
            pendingPermissionResult = null
            result?.success(LocalNotificationScheduler.getPermissionStatus(this))
        }
    }

    override fun onDestroy() {
        rearActionReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {
                // 忽略重复解绑
            }
        }
        rearActionReceiver = null
        pendingPermissionResult = null
        nativeChannel = null
        super.onDestroy()
    }

    /** 从通知点击 Intent 读取 Deep Link；冷启动暂存，运行中直接回传 Flutter */
    private fun captureNotificationIntent(intent: Intent?, allowImmediateDelivery: Boolean) {
        if (intent == null) return
        val route =
            intent.getStringExtra(LocalNotificationScheduler.NOTIFICATION_ROUTE_EXTRA)
                ?: intent.dataString?.takeIf { it.startsWith("pocketpet://") }
                ?: return
        if (route.isEmpty()) return

        val channel = nativeChannel
        if (allowImmediateDelivery && channel != null) {
            channel.invokeMethod("onNotificationTapped", mapOf("route" to route))
        } else {
            pendingNotificationRoute = route
        }
    }

    companion object {
        private const val CHANNEL_NAME = "com.pocketpet/native_bridge"
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 4102
    }
}
