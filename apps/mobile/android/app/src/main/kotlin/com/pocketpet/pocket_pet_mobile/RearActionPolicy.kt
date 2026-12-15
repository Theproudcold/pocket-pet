package com.pocketpet.pocket_pet_mobile

import org.json.JSONObject
import java.text.Normalizer

internal enum class RearAccess { DENY, PREVIEW, WRITE }

// 只信任自有 UID 和经过平台签名校验的指定宿主，不放行整个系统 UID。
internal fun rearAccess(own: Boolean, caller: String?, belongs: Boolean, signed: Boolean): RearAccess = when {
    own -> RearAccess.WRITE
    !belongs || !signed -> RearAccess.DENY
    caller == "com.android.thememanager" -> RearAccess.PREVIEW
    caller == "com.xiaomi.subscreencenter" -> RearAccess.WRITE
    else -> RearAccess.DENY
}

internal data class RearAction(
    val id: String, val type: String, val payload: JSONObject, val target: JSONObject? = null
)

private fun JSONObject.only(vararg allowed: String) {
    require(keys().asSequence().all { it in allowed })
}

private fun JSONObject.text(key: String, max: Int): String {
    val value = get(key)
    require(value is String && value.isNotBlank() && value.length <= max)
    return value
}

private fun JSONObject.integer(key: String): Long {
    val value = get(key)
    require(value is Long || value is Int)
    return (value as Number).toLong()
}

private fun shortChoices(target: JSONObject): Set<String> {
    val options = target.getJSONArray("options")
    require(options.length() in 2..3 && target.optString("diffPreview").isEmpty() &&
        target.optString("commandPreview").isEmpty())
    val labels = mutableSetOf<String>()
    val ids = mutableSetOf<String>()
    for (i in 0 until options.length()) {
        val option = options.getJSONObject(i)
        val label = option.text("label", 24)
        require(option.optString("detail").isBlank())
        require(label.codePointCount(0, label.length) <= 12 && '\n' !in label && '\r' !in label)
        require(labels.add(Normalizer.normalize(label.trim(), Normalizer.Form.NFKC).replace(Regex("\\s+"), " ")))
        require(ids.add(option.text("id", 128)))
    }
    return ids
}

/** 仅重建允许的字段。客户端时间、来源和桌面收音参数不能替代本机值。 */
internal fun normalizeRearAction(
    type: String, raw: String, snapshot: JSONObject, now: Long, source: String
): RearAction {
    require(raw.length in 1..4096)
    val input = JSONObject(raw)
    val id = input.text("actionId", 128)
    require(id.matches(Regex("[a-zA-Z0-9_.:-]{6,128}")))
    require(source in setOf("band", "rearscreen") && (source == "band") == id.startsWith("band:"))
    require(input.get("type") == type)
    val payload = JSONObject().put("type", type).put("actionId", id)
    when (type) {
        "feed", "clean", "medicine", "collect_coins" -> input.only("type", "actionId")
        "pet_tap" -> {
            input.only("type", "actionId", "comboCount")
            if (input.has("comboCount")) {
                val count = input.integer("comboCount")
                require(count in 1L..999L)
                payload.put("comboCount", count)
            }
        }
        "start_activity" -> {
            input.only("type", "actionId", "activityType", "durationHours", "label")
            require(input.get("activityType") == "working" && input.integer("durationHours") == 2L)
            require(input.get("label") == "安静桌面打工中")
            payload.put("activityType", "working").put("durationHours", 2).put("label", "安静桌面打工中")
        }
        "trigger_voice" -> {
            input.only("type", "actionId", "source", "durationSec", "petName")
            if (input.has("durationSec")) require(input.integer("durationSec") == 4L)
            if (input.has("petName")) input.text("petName", 128)
            payload.put("source", source).put("durationSec", 4)
            snapshot.optJSONObject("pet")?.optString("name")?.let { payload.put("petName", it.take(128)) }
        }
        "resolve_decision" -> {
            input.only("type", "actionId", "resolution", "armedAt", "expiresAt")
            val res = input.getJSONObject("resolution")
            res.only("decisionId", "outcome", "resolvedFrom", "resolvedAt", "selectedOptionId")
            val decisionId = res.text("decisionId", 256)
            val list = snapshot.getJSONArray("pendingDecisions")
            val target = (0 until list.length()).map { list.getJSONObject(it) }
                .single { it.getString("decisionId") == decisionId }
            val expiry = target.integer("expiresAt")
            require(now >= target.integer("createdAt") && now < expiry)
            if (input.has("expiresAt")) require(input.integer("expiresAt") == expiry)
            val risk = target.text("riskLevel", 16)
            val kind = target.text("kind", 16)
            val outcome = res.text("outcome", 16)
            require(risk in setOf("low", "medium", "high", "critical"))
            require(kind in setOf("choice", "approval"))
            val clean = JSONObject().put("decisionId", decisionId).put("outcome", outcome)
                .put("resolvedAt", now).put("resolvedFrom", source)
            if (outcome != "deferred") {
                require(risk != "critical")
                if (kind == "choice") {
                    require(risk != "high" && outcome == "selected")
                    val option = res.text("selectedOptionId", 128)
                    require(option in shortChoices(target))
                    clean.put("selectedOptionId", option)
                } else {
                    require(outcome == "approved" || outcome == "denied")
                    if (source == "rearscreen" && risk == "high" && outcome == "approved") {
                        val start = input.integer("armedAt")
                        require(start >= target.getLong("createdAt") && now - start in 0L..3999L)
                    }
                }
            }
            require((outcome == "selected") == res.has("selectedOptionId"))
            return RearAction(id, type, payload.put("resolution", clean).put("expiresAt", expiry), target)
        }
        else -> throw IllegalArgumentException("不支持的硬件动作")
    }
    return RearAction(id, type, payload)
}

internal data class RearReceipt(val status: String, val resolution: JSONObject? = null)

/** 只采纳服务端返回的真实结果，冲突不能用请求体推断成功。 */
internal fun decisionReceipt(
    target: JSONObject, request: JSONObject, code: Int, body: JSONObject
): RearReceipt {
    val unknown = RearReceipt("review")
    val result = when {
        code == 409 -> body.optJSONObject("existingResolution")
        code == 410 -> return RearReceipt("expired")
        code == 404 -> return RearReceipt("withdrawn")
        code >= 500 || code in setOf(408, 429) -> return RearReceipt("offline")
        code !in 200..299 -> return unknown
        body.optString("status") == "resolved" -> body.optJSONObject("resolution")
        body.optBoolean("ok") -> body.optJSONObject("record")?.optJSONObject("resolution")
        else -> null
    } ?: return unknown
    val returnedTarget = body.optJSONObject("record")?.optJSONObject("decision")
    if (returnedTarget != null && (returnedTarget.optLong("expiresAt") != target.optLong("expiresAt") ||
        returnedTarget.optString("decisionId") != target.optString("decisionId"))) return unknown
    val outcome = result.optString("outcome")
    val source = result.optString("resolvedFrom")
    val at = result.optLong("resolvedAt", -1L)
    if (result.optString("decisionId") != target.getString("decisionId") ||
        at !in target.getLong("createdAt") until target.getLong("expiresAt") ||
        source !in setOf("mobile_app", "mac", "rearscreen", "band") ||
        outcome !in setOf("approved", "denied", "selected", "deferred")) return unknown
    if (outcome == "approved" && target.optString("kind") != "approval") return unknown
    if (outcome == "selected") {
        val options = target.optJSONArray("options") ?: return unknown
        if (target.optString("kind") != "choice" || (0 until options.length()).none {
            options.getJSONObject(it).getString("id") == result.optString("selectedOptionId")
        }) return unknown
    }
    if (outcome == "deferred" && source in setOf("band", "rearscreen")) {
        return if (body.optBoolean("deferredForMainScreen")) RearReceipt("deferred") else unknown
    }
    if (source in setOf("band", "rearscreen") && (target.optString("riskLevel") == "critical" ||
        (target.optString("riskLevel") == "high" && outcome == "selected"))) return unknown
    val same = listOf("decisionId", "outcome", "resolvedFrom", "selectedOptionId", "resolvedAt")
        .all { request.optString(it) == result.optString(it) }
    return RearReceipt(if (same) outcome else "other", result)
}

/** 响应丢失时先查询原决策。到期之后仍允许查结果，但绝不再提交。 */
internal fun resolveWithMac(
    target: JSONObject, resolution: JSONObject, actionId: String, retry: Boolean, now: () -> Long,
    call: (String, JSONObject?) -> Pair<Int, JSONObject>
): RearReceipt {
    val expires = target.getLong("expiresAt")
    val id = target.getString("decisionId")
    if (retry) {
        val path = java.net.URLEncoder.encode(id, "UTF-8").replace("+", "%20")
        val (code, body) = call("/v1/decisions/$path", null)
        if (code == 404 && now() >= expires) return RearReceipt("expired")
        if (code != 200) return decisionReceipt(target, resolution, code, body)
        val current = body.optJSONObject("decision") ?: return RearReceipt("review")
        if (listOf("decisionId", "createdAt", "expiresAt", "riskLevel", "kind").any {
                current.optString(it) != target.optString(it)
            }) return RearReceipt("review")
        if (body.optString("status") != "pending") return decisionReceipt(target, resolution, code, body)
        // 选项对象的键顺序会因 Dart 重编码而变化，只逐项比较实际内容。
        if (target.getString("kind") == "choice") {
            val original = target.optJSONArray("options") ?: return RearReceipt("review")
            val fresh = current.optJSONArray("options") ?: return RearReceipt("review")
            if (original.length() != fresh.length()) return RearReceipt("review")
            for (index in 0 until original.length()) {
                val left = original.getJSONObject(index)
                val right = fresh.getJSONObject(index)
                if (listOf("id", "label", "detail").any { left.optString(it) != right.optString(it) }) {
                    return RearReceipt("review")
                }
            }
        }
    }
    if (now() !in target.getLong("createdAt") until expires) return RearReceipt("expired")
    val (code, body) = call("/v1/decisions/resolve", JSONObject().put("type", "resolve_decision")
        .put("actionId", actionId).put("expiresAt", expires).put("resolution", resolution))
    return decisionReceipt(target, resolution, code, body)
}
