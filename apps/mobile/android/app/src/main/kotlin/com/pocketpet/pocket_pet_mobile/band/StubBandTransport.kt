package com.pocketpet.pocket_pet_mobile.band

/**
 * 未集成小米官方 xms-wearable-lib AAR 时的安全降级传输实现。
 * 保持工程编译、单元测试与 L0 通知镜像通道零受阻，并向设置页提供明确集成状态。
 */
class StubBandTransport : BandTransport {

    override val isSdkAvailable: Boolean = false

    override fun getConnectionState(): BandConnectionSnapshot = BandConnectionSnapshot(
        status = BandConnectionStatus.SDK_UNAVAILABLE,
        sdkAvailable = false,
        lastError = SDK_MISSING_HINT
    )

    override fun start(listener: BandInboundListener) {
        // 无 AAR 时保持静默，不注册系统广播或轮询
    }

    override fun stop() {
        // 无资源需要释放
    }

    override fun refreshConnection(onComplete: ((BandConnectionSnapshot) -> Unit)?) {
        onComplete?.invoke(getConnectionState())
    }

    override fun requestAuth(onComplete: ((BandConnectionSnapshot) -> Unit)?) {
        onComplete?.invoke(getConnectionState())
    }

    override fun sendPacket(payloadJson: String): Boolean = false

    companion object {
        const val SDK_MISSING_HINT =
            "当前构建未内置 xms-wearable-lib AAR，已自动降级（L0 通知转发不受影响）；" +
                "将官方 AAR 放入 apps/mobile/android/app/libs/ 重编 APK 即可启用 Vela 双向互联。"
    }
}
