package com.pocketpet.pocket_pet_mobile.band

import org.json.JSONObject

/**
 * 小米手环双向报文协议纯处理器（无 Android Framework 依赖，便于全量 JVM 单元测试）。
 *
 * 严格守住 docs/XIAOMI_BAND_DESIGN.md 规定的全部安全与性能红线：
 * 1. msgId 最近 64 条去重，防 BLE/SPP 重传重复结算；
 * 2. sync_req 比对 rev，一致时仅回轻量 ack 省电，否则下发 ≤ 1.2 KB 精简快照；
 * 3. action 严格校验白名单（仅允许 pet_tap/feed/clean/medicine/trigger_voice/resolve_decision）；
 * 4. resolve_decision 强制覆写 resolvedFrom = "band"，拦截过期决策，并硬拒绝 critical + approved。
 */
class BandPacketProcessor(
    private val readBandSnapshotLite: () -> String?,
    private val readFullSnapshot: () -> String?,
    private val dispatchAction: (actionType: String, payloadJson: String) -> Long,
    private val sendPacket: (payloadJson: String) -> Boolean,
    private val nowMsProvider: () -> Long = { System.currentTimeMillis() }
) {
    private val seenMessageIds = LinkedHashSet<String>(MAX_SEEN_IDS + 4)
    private var lastPushedFingerprint: String? = null

    @Synchronized
    fun handleInboundPacket(rawJson: String): Boolean {
        val envelope = runCatching { JSONObject(rawJson) }.getOrNull() ?: return false
        val msgType = envelope.optString("t", "").trim()
        val msgId = envelope.optString("id", "").trim()

        return when (msgType) {
            "sync_req" -> handleSyncRequest(envelope, msgId)
            "action" -> handleActionEnvelope(envelope, msgId)
            else -> {
                if (msgId.isNotEmpty()) {
                    sendAck(refId = msgId, ok = false, code = "UNSUPPORTED_PACKET", msg = "不支持的报文类型")
                }
                false
            }
        }
    }

    /** 主动向手环推送最新精简快照（自动推送按内容指纹去重防 15s 空转轰炸；手动/sync_req 强制下发） */
    @Synchronized
    fun pushLatestSnapshot(force: Boolean = false): Boolean {
        val liteJson = readBandSnapshotLite() ?: return false
        val liteObj = runCatching { JSONObject(liteJson) }.getOrNull() ?: return false
        val fingerprint = buildContentFingerprint(liteObj)
        if (!force && fingerprint == lastPushedFingerprint) {
            return false
        }
        val envelope = JSONObject().apply {
            put("t", "snapshot")
            put("id", "snap_${nowMsProvider()}")
            put("data", liteObj)
        }
        val sent = sendPacket(envelope.toString())
        if (sent) {
            lastPushedFingerprint = fingerprint
        }
        return sent
    }

    private fun buildContentFingerprint(liteObj: JSONObject): String {
        val stable = JSONObject(liteObj.toString())
        stable.remove("rev")
        stable.remove("ts")
        val voice = stable.optJSONObject("voice")
        if (voice != null && voice.optString("st", "idle") == "idle") {
            voice.remove("at")
        }
        return stable.toString()
    }

    private fun handleSyncRequest(envelope: JSONObject, msgId: String): Boolean {
        val liteJson = readBandSnapshotLite()
        if (liteJson.isNullOrBlank()) {
            sendAck(refId = msgId, ok = false, code = "SNAPSHOT_EMPTY", msg = "主屏尚未生成手环精简快照")
            return false
        }
        val liteObj = runCatching { JSONObject(liteJson) }.getOrNull()
        if (liteObj == null) {
            sendAck(refId = msgId, ok = false, code = "SNAPSHOT_INVALID", msg = "精简快照解析失败")
            return false
        }

        val requestedRev = envelope.optLong("rev", -1L)
        val latestRev = liteObj.optLong("rev", 0L)
        if (requestedRev > 0L && requestedRev == latestRev) {
            return sendAck(refId = msgId, ok = true, code = "UP_TO_DATE")
        }

        val packet = JSONObject().apply {
            put("t", "snapshot")
            put("id", if (msgId.isNotEmpty()) "snap_$msgId" else "snap_${nowMsProvider()}")
            put("data", liteObj)
        }
        val sent = sendPacket(packet.toString())
        if (sent) {
            lastPushedFingerprint = buildContentFingerprint(liteObj)
        }
        return sent
    }

    private fun handleActionEnvelope(envelope: JSONObject, msgId: String): Boolean {
        if (!msgId.matches(Regex("[a-zA-Z0-9_.:-]{1,120}"))) return false
        if (isDuplicateMessage(msgId)) {
            sendAck(refId = msgId, ok = true, code = "DUPLICATE_IGNORED")
            return true
        }

        val actionObj = envelope.optJSONObject("action")
        if (actionObj == null) {
            sendAck(refId = msgId, ok = false, code = "INVALID_ACTION", msg = "缺少 action 负载")
            return false
        }

        val actionType = actionObj.optString("type", "").trim()
        if (actionType !in ALLOWED_ACTION_TYPES) {
            sendAck(
                refId = msgId,
                ok = false,
                code = "UNSUPPORTED_ACTION",
                msg = "手环不支持执行该操作：$actionType"
            )
            return false
        }

        if (actionType == "resolve_decision") {
            return handleResolveDecision(actionObj, msgId)
        }

        return dispatchAndAcknowledge(msgId, actionType, normalizeCareOrVoiceAction(actionType, actionObj))
    }

    /** 入队成功后才记录去重标记，临时存储故障允许用原消息 ID 重试。 */
    private fun dispatchAndAcknowledge(msgId: String, type: String, payload: JSONObject): Boolean {
        val rowId = try {
            dispatchAction(type, payload.put("actionId", "band:$msgId").toString())
        } catch (_: Exception) {
            -1L
        }
        if (rowId <= 0) {
            sendAck(refId = msgId, ok = false, code = "ENQUEUE_FAILED", msg = "写入失败，请重试")
            return false
        }
        recordSeenMessage(msgId)
        sendAck(refId = msgId, ok = true, code = "ACCEPTED")
        return true
    }

    private fun handleResolveDecision(actionObj: JSONObject, msgId: String): Boolean {
        val rawResolution = actionObj.optJSONObject("resolution")
        if (rawResolution == null) {
            sendAck(refId = msgId, ok = false, code = "INVALID_RESOLUTION", msg = "缺少决策回执字段")
            return false
        }
        val decisionId = rawResolution.optString("decisionId", "").trim()
        val outcome = rawResolution.optString("outcome", "").trim()
        if (decisionId.isEmpty() || outcome !in ALLOWED_OUTCOMES) {
            sendAck(refId = msgId, ok = false, code = "INVALID_RESOLUTION", msg = "决策回执参数无效")
            return false
        }

        val nowMs = nowMsProvider()
        val decisionMeta = findDecisionMetadata(decisionId)
        if (decisionMeta == null) {
            sendAck(msgId, false, "DECISION_NOT_FOUND", "请回主屏核对待办")
            return false
        } else {
            if (decisionMeta.expiresAt in 1..nowMs) {
                sendAck(
                    refId = msgId,
                    ok = false,
                    code = "DECISION_EXPIRED",
                    msg = "该待办已过期，请以主屏最新状态为准"
                )
                return false
            }
            // 客户端硬防线：极高危任务禁止手环直接批准
            if ((decisionMeta.riskLevel == "critical" && outcome != "deferred") ||
                (decisionMeta.riskLevel == "high" && outcome == "selected")) {
                sendAck(
                    refId = msgId,
                    ok = false,
                    code = "CRITICAL_REQUIRES_MAIN_SCREEN",
                    msg = "极高危操作禁止手环批准，请回主屏审阅 Diff"
                )
                return false
            }
        }

        // 强制覆写 resolvedFrom = "band"，防止手环伪造来源绕过服务端红线
        val sanitizedResolution = JSONObject(rawResolution.toString()).apply {
            put("decisionId", decisionId)
            put("outcome", outcome)
            put("resolvedFrom", "band")
            if (!has("resolvedAt") || optLong("resolvedAt", 0L) <= 0L) {
                put("resolvedAt", nowMs)
            }
        }
        val sanitizedAction = JSONObject().apply {
            put("type", "resolve_decision")
            put("resolution", sanitizedResolution)
        }

        return dispatchAndAcknowledge(msgId, "resolve_decision", sanitizedAction)
    }

    private fun normalizeCareOrVoiceAction(actionType: String, actionObj: JSONObject): JSONObject {
        val normalized = JSONObject().apply {
            put("type", actionType)
        }
        if (actionType == "pet_tap" && actionObj.has("comboCount")) {
            val combo = actionObj.optInt("comboCount", 1).coerceIn(1, 999)
            normalized.put("comboCount", combo)
        }
        if (actionType == "trigger_voice") {
            normalized.put("source", "band")
        }
        return normalized
    }

    private fun findDecisionMetadata(decisionId: String): DecisionMeta? {
        val fullJson = readFullSnapshot()
        if (!fullJson.isNullOrBlank()) {
            val fullObj = runCatching { JSONObject(fullJson) }.getOrNull()
            val list = fullObj?.optJSONArray("pendingDecisions")
            if (list != null) {
                for (i in 0 until list.length()) {
                    val item = list.optJSONObject(i) ?: continue
                    if (item.optString("decisionId") == decisionId) {
                        return DecisionMeta(
                            riskLevel = item.optString("riskLevel", ""),
                            expiresAt = item.optLong("expiresAt", 0L)
                        )
                    }
                }
            }
        }

        val liteJson = readBandSnapshotLite()
        if (!liteJson.isNullOrBlank()) {
            val liteObj = runCatching { JSONObject(liteJson) }.getOrNull()
            val top = liteObj?.optJSONObject("topDecision")
            if (top != null && top.optString("id") == decisionId) {
                return DecisionMeta(
                    riskLevel = top.optString("risk", ""),
                    expiresAt = top.optLong("expAt", 0L)
                )
            }
        }
        return null
    }

    private fun isDuplicateMessage(msgId: String): Boolean = seenMessageIds.contains(msgId)

    private fun recordSeenMessage(msgId: String) {
        if (msgId.isEmpty()) return
        seenMessageIds.add(msgId)
        while (seenMessageIds.size > MAX_SEEN_IDS) {
            val iterator = seenMessageIds.iterator()
            if (iterator.hasNext()) {
                iterator.next()
                iterator.remove()
            } else {
                break
            }
        }
    }

    private fun sendAck(refId: String, ok: Boolean, code: String? = null, msg: String? = null): Boolean {
        val ack = JSONObject().apply {
            put("t", "ack")
            put("refId", refId)
            put("ok", ok)
            if (!code.isNullOrBlank()) put("code", code)
            if (!msg.isNullOrBlank()) put("msg", msg)
        }
        return sendPacket(ack.toString())
    }

    private data class DecisionMeta(
        val riskLevel: String,
        val expiresAt: Long
    )

    companion object {
        const val MAX_SEEN_IDS = 64
        private val ALLOWED_ACTION_TYPES = setOf(
            "pet_tap",
            "feed",
            "clean",
            "medicine",
            "trigger_voice",
            "resolve_decision"
        )
        private val ALLOWED_OUTCOMES = setOf(
            "approved",
            "denied",
            "selected",
            "deferred"
        )
    }
}
