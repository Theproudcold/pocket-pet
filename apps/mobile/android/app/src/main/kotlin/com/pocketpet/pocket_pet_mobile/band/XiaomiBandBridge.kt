package com.pocketpet.pocket_pet_mobile.band

import android.content.Context
import com.pocketpet.pocket_pet_mobile.HardwareActionDispatcher
import com.pocketpet.pocket_pet_mobile.NativeFileLogger
import com.pocketpet.pocket_pet_mobile.PocketPetDatabaseHelper
import java.util.concurrent.Executors

/**
 * 小米手环原生协调单例（零 Flutter Engine 唤醒）：
 * - 自动按类路径探测启用 XmsInterconnectTransport（有 AAR）或降级 StubBandTransport（无 AAR）；
 * - 收到手环 sync_req 直接查共享 SQLite 预序列化 band_snapshot_lite_json 回传；
 * - 收到手环白名单 action 经 BandPacketProcessor 校验后交给共享 HardwareActionDispatcher。
 */
object XiaomiBandBridge {

    private val ioExecutor = Executors.newSingleThreadExecutor()

    @Volatile
    private var initialized = false

    @Volatile
    private var transport: BandTransport = StubBandTransport()

    @Volatile
    private var processor: BandPacketProcessor? = null

    @Synchronized
    fun ensureStarted(context: Context, dbHelper: PocketPetDatabaseHelper) {
        if (initialized) return
        val appContext = context.applicationContext
        val selectedTransport: BandTransport = if (XmsInterconnectTransport.isWearableSdkPresent()) {
            NativeFileLogger.info("band", "小米穿戴互联桥接已启用 (XmsInterconnectTransport)")
            XmsInterconnectTransport(appContext)
        } else {
            NativeFileLogger.info("band", "未内置穿戴 SDK，已启用降级通道 (StubBandTransport)")
            StubBandTransport()
        }
        val packetProcessor = BandPacketProcessor(
            readBandSnapshotLite = { dbHelper.readBandSnapshotLite()?.first },
            readFullSnapshot = { dbHelper.readLatestSnapshot()?.first },
            dispatchAction = { actionType, payloadJson ->
                HardwareActionDispatcher.dispatchAction(
                    context = appContext,
                    dbHelper = dbHelper,
                    actionType = actionType,
                    payloadJson = payloadJson,
                    source = "band"
                )
            },
            sendPacket = { packetJson -> selectedTransport.sendPacket(packetJson) }
        )

        transport = selectedTransport
        processor = packetProcessor
        selectedTransport.start { _, payloadJson ->
            ioExecutor.execute {
                packetProcessor.handleInboundPacket(payloadJson)
            }
        }
        initialized = true
    }

    fun getStatus(): BandConnectionSnapshot = transport.getConnectionState()

    fun refreshConnection(onComplete: (BandConnectionSnapshot) -> Unit) {
        transport.refreshConnection(onComplete)
    }

    fun requestAuth(onComplete: (BandConnectionSnapshot) -> Unit) {
        transport.requestAuth(onComplete)
    }

    /** 主屏状态落盘后主动推送精简快照；未连接、无 AAR 或内容未变更时零成本跳过 */
    fun pushLatestSnapshotIfConnected() {
        val activeProcessor = processor ?: return
        if (!transport.getConnectionState().isConnected) return
        ioExecutor.execute {
            activeProcessor.pushLatestSnapshot(force = false)
        }
    }

    /** 手动立即同步：强制推送最新快照并返回是否实际送出报文以及最新状态快照 */
    fun syncSnapshotNow(onComplete: (sent: Boolean, status: BandConnectionSnapshot) -> Unit) {
        ioExecutor.execute {
            val activeProcessor = processor
            val current = transport.getConnectionState()
            if (activeProcessor == null || !current.isConnected) {
                onComplete(false, current)
                return@execute
            }
            val sent = activeProcessor.pushLatestSnapshot(force = true)
            onComplete(sent, transport.getConnectionState())
        }
    }
}
