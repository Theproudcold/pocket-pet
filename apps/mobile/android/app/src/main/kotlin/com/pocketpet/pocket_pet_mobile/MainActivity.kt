package com.pocketpet.pocket_pet_mobile

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.speech.RecognizerIntent
import android.speech.tts.TextToSpeech
import com.pocketpet.pocket_pet_mobile.band.BandPackageExporter
import com.pocketpet.pocket_pet_mobile.band.XiaomiBandBridge
import com.pocketpet.pocket_pet_mobile.shizuku.RearScreenShizukuBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Android 主入口：挂载极薄原生硬件桥接 MethodChannel（com.pocketpet/native_bridge）。
 * 保持 90%+ 业务逻辑在 Flutter 层，原生仅承接 ContentProvider 通知、动作出队、线性马达、
 * 背屏包导出与本地通知调度。
 */
class MainActivity : FlutterActivity() {

    override fun onResume() {
        super.onResume()
        if (::dbHelper.isInitialized) HardwareActionDispatcher.reconcile(this, dbHelper)
    }

    private lateinit var dbHelper: PocketPetDatabaseHelper
    private lateinit var ceramicSoundPlayer: CeramicSoundPlayer
    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private var nativeChannel: MethodChannel? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingAudioPermissionResult: MethodChannel.Result? = null
    private var pendingAudioMaxDurationSec: Int = NativeAudioRecorder.DEFAULT_MAX_DURATION_SEC
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var pendingNotificationRoute: String? = null
    private var rearActionReceiver: BroadcastReceiver? = null
    private val nativeAudioRecorder = NativeAudioRecorder()
    private var ttsEngine: TextToSpeech? = null
    private var ttsReady: Boolean = false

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
        NativeFileLogger.init(applicationContext)
        dbHelper = PocketPetDatabaseHelper(applicationContext)
        ceramicSoundPlayer = CeramicSoundPlayer(applicationContext)
        LocalNotificationScheduler.ensureChannels(this)
        XiaomiBandBridge.ensureStarted(applicationContext, dbHelper)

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
                    val bandStatus = XiaomiBandBridge.getStatus()
                    result.success(
                        mapOf(
                            "platform" to "android",
                            "hasShizukuInstalled" to RearScreenPackageExporter.isShizukuInstalled(this),
                            "hasMiFitnessInstalled" to RearScreenPackageExporter.isPackageInstalled(
                                this,
                                BandPackageExporter.MI_FITNESS_PACKAGE
                            ),
                            "bandInterconnectSdkAvailable" to bandStatus.sdkAvailable,
                            "bandConnectionStatus" to bandStatus.status,
                            "bandNodeName" to bandStatus.nodeName,
                            "providerAuthority" to "content://${PocketPetContentProvider.AUTHORITY}/state",
                            "iosLiveActivitySupported" to false,
                            "macBridgeConfigured" to configured
                        )
                    )
                }

                "notifySnapshotChanged" -> {
                    val alreadyPersisted = call.argument<Boolean>("alreadyPersistedInDb") ?: false
                    val snapshotJson = call.argument<String>("snapshotJson")
                    val updatedAt = call.argument<Number>("updatedAt")?.toLong()
                        ?: System.currentTimeMillis()
                    if (alreadyPersisted || snapshotJson == null) {
                        // Dart 侧 sqflite 已完成同库 WAL 写入，此处仅唤醒背屏 ContentProvider 并异步推送手环精简快照
                        contentResolver.notifyChange(PocketPetContentProvider.STATE_URI, null)
                        XiaomiBandBridge.pushLatestSnapshotIfConnected()
                        result.success(null)
                    } else {
                        ioExecutor.execute {
                            dbHelper.upsertSnapshot(snapshotJson, updatedAt,
                                call.argument<String>("rearPublic"), call.argument<String>("rearPrivate"))
                            contentResolver.notifyChange(PocketPetContentProvider.STATE_URI, null)
                            XiaomiBandBridge.pushLatestSnapshotIfConnected()
                            runOnUiThread { result.success(null) }
                        }
                    }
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

                "playSoundCue" -> {
                    val cueKey = call.argument<String>("cueKey") ?: ""
                    val volume = (call.argument<Number>("volume")?.toFloat() ?: 0.68f)
                    val respectSilentMode = call.argument<Boolean>("respectSilentMode") ?: true
                    val played = if (::ceramicSoundPlayer.isInitialized && cueKey.isNotEmpty()) {
                        ceramicSoundPlayer.play(cueKey, volume, respectSilentMode)
                    } else {
                        false
                    }
                    result.success(played)
                }

                "preloadSoundCues" -> {
                    val cueKeys = call.argument<List<String>>("cueKeys") ?: emptyList()
                    if (::ceramicSoundPlayer.isInitialized && cueKeys.isNotEmpty()) {
                        ioExecutor.execute {
                            ceramicSoundPlayer.preload(cueKeys)
                        }
                    }
                    result.success(null)
                }

                "getRearScreenDeployStatus" -> {
                    ioExecutor.execute {
                        val status = RearScreenShizukuBridge.getStatus(this@MainActivity)
                        runOnUiThread { result.success(status) }
                    }
                }

                "requestShizukuPermission" -> {
                    RearScreenShizukuBridge.requestPermission(this@MainActivity) { status ->
                        runOnUiThread { result.success(status) }
                    }
                }

                "openShizukuApp" -> {
                    result.success(RearScreenShizukuBridge.openShizukuApp(this))
                }

                "restoreRearScreenSlot" -> {
                    val slotId = call.argument<String>("slotId") ?: ""
                    ioExecutor.execute {
                        val restoreResult = RearScreenShizukuBridge.restoreSlot(
                            context = this@MainActivity,
                            slotId = slotId
                        )
                        runOnUiThread { result.success(restoreResult) }
                    }
                }

                "exportRearScreenBundle" -> {
                    val preferShizuku = call.argument<Boolean>("preferShizuku") ?: false
                    val manifestXml = call.argument<String>("manifestXml") ?: ""
                    val indexHtml = call.argument<String>("indexHtml") ?: ""
                    val calibrationJson = call.argument<String>("calibrationJson") ?: "{}"
                    val rivAssetBytes = call.argument<ByteArray>("rivAssetBytes")
                    val slotId = call.argument<String>("slotId")
                    ioExecutor.execute {
                        val exportResult = RearScreenPackageExporter.export(
                            context = this@MainActivity,
                            preferShizuku = preferShizuku,
                            manifestXml = manifestXml,
                            indexHtml = indexHtml,
                            calibrationJson = calibrationJson,
                            rivAssetBytes = rivAssetBytes,
                            slotId = slotId
                        )
                        runOnUiThread { result.success(exportResult) }
                    }
                }

                "openRearScreenSettings" -> {
                    val preferAiWallpaperList =
                        call.argument<Boolean>("preferAiWallpaperList") ?: false
                    result.success(
                        RearScreenPackageExporter.openRearScreenSettings(
                            context = this,
                            preferAiWallpaperList = preferAiWallpaperList
                        )
                    )
                }

                "reconcileRearDecisions" -> {
                    HardwareActionDispatcher.reconcile(this, dbHelper)
                    result.success(null)
                }

                "saveBridgeCredentials" -> {
                    val baseUrl = call.argument<String>("baseUrl") ?: ""
                    val token = call.argument<String>("bearerToken") ?: ""
                    ioExecutor.execute {
                        getSharedPreferences(
                            PocketPetContentProvider.PREFS_BRIDGE,
                            Context.MODE_PRIVATE
                        ).edit()
                            .putString(PocketPetContentProvider.KEY_BASE_URL, baseUrl)
                            .remove(PocketPetContentProvider.KEY_BEARER_TOKEN)
                            .commit()
                        val vaultOk = if (token.isEmpty()) {
                            SecureVaultStore.delete(
                                applicationContext,
                                PocketPetContentProvider.KEY_BEARER_TOKEN
                            )
                        } else {
                            SecureVaultStore.write(
                                applicationContext,
                                PocketPetContentProvider.KEY_BEARER_TOKEN,
                                token
                            )
                        }
                        if (vaultOk && token.isNotEmpty()) {
                            HardwareActionDispatcher.reconcile(this, dbHelper)
                        }
                        if (!vaultOk) {
                            NativeFileLogger.warn(
                                "security",
                                "Android Keystore 写入桥接令牌失败，已拒绝回落明文存储",
                                mapOf("key" to PocketPetContentProvider.KEY_BEARER_TOKEN)
                            )
                        }
                        runOnUiThread { result.success(null) }
                    }
                }

                "readSecureSecret" -> {
                    val key = call.argument<String>("key") ?: ""
                    ioExecutor.execute {
                        val value = SecureVaultStore.read(applicationContext, key)
                        runOnUiThread { result.success(value) }
                    }
                }

                "writeSecureSecret" -> {
                    val key = call.argument<String>("key") ?: ""
                    val value = call.argument<String>("value") ?: ""
                    ioExecutor.execute {
                        val ok = SecureVaultStore.write(applicationContext, key, value)
                        runOnUiThread { result.success(ok) }
                    }
                }

                "deleteSecureSecret" -> {
                    val key = call.argument<String>("key") ?: ""
                    ioExecutor.execute {
                        val ok = SecureVaultStore.delete(applicationContext, key)
                        runOnUiThread { result.success(ok) }
                    }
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

                "speakText" -> {
                    val text = call.argument<String>("text")?.trim().orEmpty()
                    if (text.isEmpty()) {
                        result.success(false)
                    } else {
                        result.success(speakWithSystemTts(text))
                    }
                }

                "capturePhoneVoice" -> {
                    val prompt = call.argument<String>("prompt")?.trim()
                        ?.takeIf { it.isNotEmpty() } ?: "请对宠物说出指令或决策意见"
                    startPhoneVoiceRecognition(prompt, result)
                }

                "getAppDataDirectory" -> {
                    val dir = applicationContext.filesDir
                    runCatching { if (!dir.exists()) dir.mkdirs() }
                    result.success(dir.absolutePath)
                }

                "startAudioRecording" -> {
                    val maxDurationSec = call.argument<Number>("maxDurationSec")?.toInt()
                        ?: NativeAudioRecorder.DEFAULT_MAX_DURATION_SEC
                    handleStartAudioRecording(maxDurationSec, result)
                }

                "stopAudioRecording" -> {
                    val cancel = call.argument<Boolean>("cancel") ?: false
                    ioExecutor.execute {
                        val stopRes = nativeAudioRecorder.stop(cancel = cancel)
                        runOnUiThread {
                            val payload = HashMap<String, Any?>()
                            payload["ok"] = stopRes.ok
                            payload["cancelled"] = stopRes.cancelled
                            if (stopRes.wavBytes != null) {
                                payload["wavBytes"] = stopRes.wavBytes
                                payload["durationMs"] = stopRes.durationMs
                                payload["sampleRate"] = stopRes.sampleRate
                            }
                            if (stopRes.errorCode != null) {
                                payload["errorCode"] = stopRes.errorCode
                            }
                            if (stopRes.message != null) {
                                payload["message"] = stopRes.message
                            }
                            result.success(payload)
                        }
                    }
                }

                "getBandBridgeStatus" -> {
                    XiaomiBandBridge.refreshConnection { snapshot ->
                        runOnUiThread { result.success(snapshot.toMap()) }
                    }
                }

                "requestBandAuth" -> {
                    XiaomiBandBridge.requestAuth { snapshot ->
                        runOnUiThread { result.success(snapshot.toMap()) }
                    }
                }

                "syncBandSnapshotNow" -> {
                    XiaomiBandBridge.syncSnapshotNow { sent, snapshot ->
                        val payload = HashMap(snapshot.toMap())
                        payload["sent"] = sent
                        runOnUiThread { result.success(payload) }
                    }
                }

                "exportBandSideloadBundle" -> {
                    val manifestJson = call.argument<String>("manifestJson") ?: "{}"
                    val rpkBytes = call.argument<ByteArray>("rpkBytes")
                    ioExecutor.execute {
                        val exportResult = BandPackageExporter.exportSideloadBundle(
                            context = this@MainActivity,
                            manifestJson = manifestJson,
                            rpkBytes = rpkBytes
                        )
                        runOnUiThread { result.success(exportResult) }
                    }
                }

                "openMiFitnessApp" -> {
                    result.success(BandPackageExporter.openMiFitnessApp(this))
                }

                "openExternalUrl" -> {
                    val rawUrl = (call.argument<String>("url") ?: "").trim()
                    val parsed = runCatching { Uri.parse(rawUrl) }.getOrNull()
                    val scheme = parsed?.scheme?.lowercase(Locale.ROOT)
                    if (parsed == null || (scheme != "http" && scheme != "https")) {
                        result.success(false)
                    } else {
                        val opened = try {
                            val intent = Intent(Intent.ACTION_VIEW, parsed).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            true
                        } catch (_: ActivityNotFoundException) {
                            false
                        }
                        result.success(opened)
                    }
                }

                "getAppLogDirectory" -> {
                    val dir = NativeFileLogger.logDirectory(applicationContext)
                    runCatching { if (!dir.exists()) dir.mkdirs() }
                    result.success(dir.absolutePath)
                }

                "readNativeLogs" -> {
                    val limit = call.argument<Number>("limit")?.toInt() ?: 200
                    ioExecutor.execute {
                        val entries = NativeFileLogger.readRecentEntries(limit)
                        runOnUiThread { result.success(entries) }
                    }
                }

                "clearNativeLogs" -> {
                    ioExecutor.execute {
                        NativeFileLogger.clear()
                        runOnUiThread { result.success(true) }
                    }
                }

                "exportDiagnosticBundle" -> {
                    val fileName = call.argument<String>("fileName") ?: "pocket-pet-diagnostics.json"
                    val content = call.argument<String>("content") ?: "{}"
                    ioExecutor.execute {
                        val exportRes = DiagnosticLogExporter.exportBundle(
                            context = this@MainActivity,
                            rawFileName = fileName,
                            content = content
                        )
                        runOnUiThread { result.success(exportRes) }
                    }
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
        } else if (requestCode == AUDIO_RECORD_PERMISSION_REQUEST_CODE) {
            val result = pendingAudioPermissionResult
            val maxSec = pendingAudioMaxDurationSec
            pendingAudioPermissionResult = null
            if (result != null) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    launchNativeAudioRecorder(maxSec, result)
                } else {
                    result.success(
                        mapOf(
                            "ok" to false,
                            "errorCode" to "permission_denied",
                            "message" to "未获得麦克风权限，请在系统设置中允许 Pocket Pet 使用麦克风。"
                        )
                    )
                }
            }
        }
    }

    private fun handleStartAudioRecording(maxDurationSec: Int, result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            if (pendingAudioPermissionResult != null) {
                result.success(
                    mapOf(
                        "ok" to false,
                        "errorCode" to "busy",
                        "message" to "正在等待麦克风授权。"
                    )
                )
                return
            }
            pendingAudioPermissionResult = result
            pendingAudioMaxDurationSec = maxDurationSec
            requestPermissions(
                arrayOf(Manifest.permission.RECORD_AUDIO),
                AUDIO_RECORD_PERMISSION_REQUEST_CODE
            )
            return
        }
        launchNativeAudioRecorder(maxDurationSec, result)
    }

    private fun launchNativeAudioRecorder(maxDurationSec: Int, result: MethodChannel.Result) {
        ioExecutor.execute {
            val (ok, errMsg) = nativeAudioRecorder.start(maxDurationSec)
            runOnUiThread {
                if (ok) {
                    result.success(mapOf("ok" to true))
                } else {
                    result.success(
                        mapOf(
                            "ok" to false,
                            "errorCode" to "audio_error",
                            "message" to (errMsg ?: "启动麦克风失败")
                        )
                    )
                }
            }
        }
    }

    @Deprecated("Deprecated in Android Activity API, kept for FlutterActivity compatibility")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PHONE_VOICE_REQUEST_CODE) return
        val callback = pendingVoiceResult ?: return
        pendingVoiceResult = null
        if (resultCode == Activity.RESULT_OK) {
            val matches = data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            val transcript = matches?.firstOrNull()?.trim().orEmpty()
            if (transcript.isNotEmpty()) {
                callback.success(
                    mapOf(
                        "ok" to true,
                        "transcript" to transcript,
                        "message" to "已通过本机麦克风识别语音"
                    )
                )
            } else {
                callback.success(
                    mapOf(
                        "ok" to false,
                        "errorCode" to "empty",
                        "message" to "没有听清刚才的内容，请再试一次。"
                    )
                )
            }
        } else {
            callback.success(
                mapOf(
                    "ok" to false,
                    "errorCode" to "cancelled",
                    "message" to "已取消本机语音收音。"
                )
            )
        }
    }

    /** 拉起系统语音听写完成离桌本机语音直采，无语音服务时优雅降级 */
    private fun startPhoneVoiceRecognition(prompt: String, result: MethodChannel.Result) {
        if (pendingVoiceResult != null) {
            result.success(
                mapOf(
                    "ok" to false,
                    "errorCode" to "busy",
                    "message" to "本机语音收音正在进行中。"
                )
            )
            return
        }
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.SIMPLIFIED_CHINESE.toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        }
        try {
            pendingVoiceResult = result
            @Suppress("DEPRECATION")
            startActivityForResult(intent, PHONE_VOICE_REQUEST_CODE)
        } catch (_: ActivityNotFoundException) {
            pendingVoiceResult = null
            result.success(
                mapOf(
                    "ok" to false,
                    "errorCode" to "unavailable",
                    "message" to "当前设备未启用系统语音识别服务，可直接输入文字或使用 Mac 麦收音。"
                )
            )
        }
    }

    override fun onDestroy() {
        RearScreenShizukuBridge.cleanup()
        rearActionReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {
                // 忽略重复解绑
            }
        }
        rearActionReceiver = null
        pendingPermissionResult = null
        pendingAudioPermissionResult = null
        pendingVoiceResult = null
        nativeAudioRecorder.release()
        nativeChannel = null
        ttsEngine?.stop()
        ttsEngine?.shutdown()
        ttsEngine = null
        ttsReady = false
        if (::ceramicSoundPlayer.isInitialized) {
            ceramicSoundPlayer.release()
        }
        ioExecutor.shutdown()
        super.onDestroy()
    }

    /** 懒加载 Android 系统 TextToSpeech（仅在用户关闭「办公静音仅字幕」时按需启用） */
    private fun speakWithSystemTts(text: String): Boolean {
        val existing = ttsEngine
        if (existing != null && ttsReady) {
            existing.speak(text, TextToSpeech.QUEUE_FLUSH, null, "pocketpet_tts")
            return true
        }
        if (existing == null) {
            ttsEngine = TextToSpeech(applicationContext) { status ->
                if (status == TextToSpeech.SUCCESS) {
                    ttsEngine?.language = Locale.SIMPLIFIED_CHINESE
                    ttsReady = true
                    ttsEngine?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "pocketpet_tts")
                }
            }
            return true
        }
        return false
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
        private const val PHONE_VOICE_REQUEST_CODE = 4103
        private const val AUDIO_RECORD_PERMISSION_REQUEST_CODE = 4104
    }
}
