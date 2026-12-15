package com.pocketpet.pocket_pet_mobile

/** 锁屏状态未知时只允许公开投影。未开启详情时库内没有 private_json。 */
internal fun allowRearDetails(interactive: Boolean?, keyguard: Boolean?, locked: Boolean?) =
    interactive == true && keyguard == false && locked == false

internal data class RearDisplay(val json: String, val updatedAt: Long, val details: Boolean)

// 仅拼接库内预编码对象的数值元数据，避免每次唤醒反序列化主存档。
internal fun rearDisplay(
    publicJson: String, privateJson: String?, revision: Long, updatedAt: Long,
    unlocked: Boolean, delivery: Long
): RearDisplay {
    val details = unlocked && privateJson != null
    val raw = if (details) requireNotNull(privateJson) else publicJson
    require(raw.startsWith("{") && raw.endsWith("}") && revision > 0)
    return RearDisplay("""{"revision":$revision,"delivery":$delivery,${raw.substring(1)}""", updatedAt, details)
}
