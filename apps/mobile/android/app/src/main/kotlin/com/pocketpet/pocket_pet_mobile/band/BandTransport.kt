package com.pocketpet.pocket_pet_mobile.band

/**
 * 小米手环 Interconnect 连接状态常量（与 Flutter 端 NativeBridge 约定一致）。
 */
object BandConnectionStatus {
    const val SDK_UNAVAILABLE = "sdk_unavailable"
    const val DISCONNECTED = "disconnected"
    const val UNAUTHORIZED = "unauthorized"
    const val CONNECTED = "connected"
}

/**
 * 手环互联运行态快照（零敏感凭据，可供 Flutter 设置页与诊断面板直接读取）。
 */
data class BandConnectionSnapshot(
    val status: String,
    val sdkAvailable: Boolean,
    val nodeId: String? = null,
    val nodeName: String? = null,
    val lastSyncAt: Long = 0L,
    val lastError: String? = null
) {
    val isConnected: Boolean
        get() = status == BandConnectionStatus.CONNECTED && !nodeId.isNullOrBlank()

    fun toMap(): Map<String, Any?> = mapOf(
        "status" to status,
        "sdkAvailable" to sdkAvailable,
        "connected" to isConnected,
        "nodeId" to nodeId,
        "nodeName" to nodeName,
        "lastSyncAt" to lastSyncAt,
        "lastError" to lastError
    )
}

/**
 * 手环入站消息回调（由底层传输通道触发，运行于非主线程）。
 */
fun interface BandInboundListener {
    fun onInboundMessage(nodeId: String, payloadJson: String)
}

/**
 * 小米手环双向互联传输抽象。
 * 存在官方 xms-wearable-lib AAR 时由 XmsInterconnectTransport 实现；
 * 未放入 AAR 时自动降级为 StubBandTransport，不阻塞常规构建与主屏/背屏功能。
 */
interface BandTransport {
    val isSdkAvailable: Boolean

    fun getConnectionState(): BandConnectionSnapshot

    fun start(listener: BandInboundListener)

    fun stop()

    fun refreshConnection(onComplete: ((BandConnectionSnapshot) -> Unit)? = null)

    fun requestAuth(onComplete: ((BandConnectionSnapshot) -> Unit)? = null)

    fun sendPacket(payloadJson: String): Boolean
}
