package com.pocketpet.pocket_pet_mobile

import android.content.Context
import android.os.Build
import org.json.JSONObject
import java.util.UUID

/** ID 仅用于关联观测，访问权限仍由 Provider 按 UID、包名和平台签名判定。 */
internal data class RearBundle(val id: String, val manifest: String, val html: String) {
    companion object {
        const val VERSION = 4
        fun bind(manifest: String, html: String): RearBundle {
            val id = UUID.randomUUID().toString()
            require(manifest.contains("provider/state?install=unbound&amp;version=$VERSION") &&
                manifest.contains("provider/deployment?install=unbound&amp;version=$VERSION") &&
                manifest.contains("useNetwork=\"false\"") && html.contains("content=\"unbound:$VERSION\"")) {
                "背屏模板与页面版本不一致，请更新应用。"
            }
            return RearBundle(id, manifest.replace("install=unbound", "install=$id"),
                html.replace("content=\"unbound:$VERSION\"", "content=\"$id:$VERSION\""))
        }
    }
}

/** 预览和真实背屏分别记账。同步回报必须对应本轮真实宿主刚读取的 delivery。 */
internal class RearEvidence(val data: JSONObject) {
    fun matches(id: String?, version: String?) =
        id != null && id == data.optString("id") && version == data.optInt("version").toString()

    fun read(id: String?, version: String?, preview: Boolean, delivery: Long, now: Long) {
        if (preview) {
            if (matches(id, version)) data.put("previewAt", now)
            return
        }
        if (!matches(id, version)) {
            data.remove("readAt")
            data.remove("pageAt")
            data.remove("syncAt")
            data.remove("delivery")
            data.put("mismatch", true)
            return
        }
        data.put("readAt", now).put("delivery", delivery)
        if (delivery == 0L) data.remove("syncAt")
    }

    fun report(id: String?, version: String?, page: String?, delivery: Long, now: Long): Boolean {
        if (!matches(id, version)) return false
        if (page != "$id:$version") {
            data.put("mismatch", true)
            data.remove("pageAt")
            data.remove("syncAt")
            return false
        }
        if (delivery != 0L && (delivery < 0 || data.optLong("delivery") != delivery)) return false
        // 新一轮页面加载先撤销上次同步确认，等待真实快照回报。
        if (delivery == 0L) data.remove("syncAt")
        data.put("pageAt", now).put("mismatch", false)
        if (delivery > 0) {
            data.put("syncAt", now)
            data.remove("delivery")
        }
        return true
    }

    fun status(environment: String, digest: String?): Map<String, Any?> {
        val changed = environment != data.optString("environment") ||
            (digest != null && digest != data.optString("digest")) ||
            data.optInt("version") != RearBundle.VERSION
        return mapOf(
            "slotId" to data.optString("slotId"), "version" to data.optInt("version"),
            "currentVersion" to RearBundle.VERSION, "changed" to changed,
            "mismatch" to data.optBoolean("mismatch"), "exportedAt" to data.optLong("exportedAt"),
            "writtenAt" to data.optLong("writtenAt"), "previewAt" to data.optLong("previewAt"),
            "readAt" to data.optLong("readAt"), "pageAt" to data.optLong("pageAt"),
            "syncAt" to data.optLong("syncAt")
        )
    }
}

/** 只保留最近部署。记录中不保存宠物、任务、语音或回执内容。 */
internal object RearDeployment {
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("rear_deployment", Context.MODE_PRIVATE)
    private fun load(ctx: Context) = prefs(ctx).getString("last", null)?.let { RearEvidence(JSONObject(it)) }

    @Suppress("DEPRECATION")
    private fun environment(ctx: Context): String {
        fun version(name: String) = runCatching { ctx.packageManager.getPackageInfo(name, 0).versionName }.getOrNull()
        return listOf(Build.MODEL, Build.FINGERPRINT, version("com.android.thememanager"),
            version("com.xiaomi.subscreencenter")).joinToString("|")
    }

    @Synchronized fun record(ctx: Context, id: String, slot: String, digest: String): Boolean {
        val data = JSONObject().put("id", id).put("slotId", slot).put("version", RearBundle.VERSION)
            .put("environment", environment(ctx)).put("digest", digest)
            .put(if (slot.isEmpty()) "exportedAt" else "writtenAt", System.currentTimeMillis())
        return prefs(ctx).edit().putString("last", data.toString()).commit()
    }

    @Synchronized fun clear(ctx: Context, slot: String) {
        val last = load(ctx) ?: return
        if (last.data.optString("slotId") in setOf("", slot)) prefs(ctx).edit().remove("last").apply()
    }

    @Synchronized fun observe(ctx: Context, update: (RearEvidence) -> Unit) {
        val evidence = load(ctx) ?: return
        val before = evidence.data.toString()
        update(evidence)
        val after = evidence.data.toString()
        if (before != after) prefs(ctx).edit().putString("last", after).apply()
    }

    @Synchronized fun status(ctx: Context, slots: List<*>?): Map<String, Any?>? {
        val last = load(ctx) ?: return null
        val slot = last.data.optString("slotId")
        val digest = if (slot.isNotEmpty() && slots != null) {
            slots.filterIsInstance<Map<*, *>>().find { it["slotId"] == slot }?.get("digest") as? String ?: ""
        } else null
        return last.status(environment(ctx), digest)
    }
}
