package com.pocketpet.pocket_pet_mobile

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class RearActionPolicyTest {
    @Test fun verifiesUidPackageAndSignatureTogether() {
        val host = "com.xiaomi.subscreencenter"
        assertEquals(RearAccess.WRITE, rearAccess(true, null, false, false))
        assertEquals(RearAccess.WRITE, rearAccess(false, host, true, true))
        assertEquals(RearAccess.PREVIEW, rearAccess(false, "com.android.thememanager", true, true))
        assertEquals(RearAccess.DENY, rearAccess(false, host, false, true))
        assertEquals(RearAccess.DENY, rearAccess(false, host, true, false))
        assertEquals(RearAccess.DENY, rearAccess(false, "untrusted", true, true))
    }

    private val decision = JSONObject("""{"decisionId":"d","riskLevel":"low","kind":"choice",
        "createdAt":10,"expiresAt":10000,"options":[{"id":"one","label":"一"},{"id":"two","label":"二"}]}""")
    private val input = JSONObject("""{"actionId":"tap_12345","type":"resolve_decision","resolution":{
        "resolvedFrom":"mobile_app","decisionId":"d","selectedOptionId":"one","outcome":"selected","resolvedAt":23}}""")
    private fun normalize() = normalizeRearAction("resolve_decision", input.toString(),
        JSONObject().put("pendingDecisions", org.json.JSONArray().put(decision)), 5000L, "rearscreen")

    @Test fun verifiesOriginalOptionAndOverwritesSource() {
        val result = normalize().payload.getJSONObject("resolution")
        assertEquals("rearscreen", result.getString("resolvedFrom"))
        assertEquals(5000L, result.getLong("resolvedAt"))
        input.getJSONObject("resolution").put("selectedOptionId", "missing")
        assertTrue(runCatching { normalize() }.isFailure)
        input.getJSONObject("resolution").put("selectedOptionId", "one")
        for (risk in listOf("high", "critical")) {
            decision.put("riskLevel", risk)
            assertTrue(runCatching { normalize() }.isFailure)
        }
        input.getJSONObject("resolution").remove("selectedOptionId")
        input.getJSONObject("resolution").put("outcome", "deferred")
        assertEquals("d", normalize().target?.getString("decisionId"))
        decision.put("expiresAt", 5000)
        assertTrue(runCatching { normalize() }.isFailure)
    }

    @Test fun requiresFreshHighRiskArmAndRejectsUnrecognizedFields() {
        decision.put("kind", "approval").put("riskLevel", "high")
        input.getJSONObject("resolution").remove("selectedOptionId")
        input.getJSONObject("resolution").put("outcome", "approved")
        assertTrue(runCatching { normalize() }.isFailure)
        input.put("armedAt", 1000)
        assertTrue(runCatching { normalize() }.isFailure)
        input.put("armedAt", 1001)
        normalize()
        input.put("reward", 100)
        assertTrue(runCatching { normalize() }.isFailure)
    }

    @Test fun conflictDoesNotTurnAnOpposingReceiptIntoAnApproval() {
        val requested = JSONObject("""{"resolvedFrom":"rearscreen","decisionId":"d","outcome":"approved","resolvedAt":30}""")
        val other = JSONObject("""{"resolvedFrom":"mac","decisionId":"d","outcome":"denied","resolvedAt":20}""")
        decision.put("kind", "approval")
        val reply = JSONObject().put("existingResolution", other)
        val result = decisionReceipt(decision, requested, 409, reply)
        assertEquals("other", result.status)
        assertEquals("denied", result.resolution?.getString("outcome"))
        assertNull(decisionReceipt(decision, requested, 409, JSONObject()).resolution)
        other.put("decisionId", "another")
        assertNull(decisionReceipt(decision, requested, 409, reply).resolution)
        assertEquals("offline", decisionReceipt(decision, requested, 503, JSONObject()).status)
        assertEquals("expired", decisionReceipt(decision, requested, 410, JSONObject()).status)
    }

    @Test fun timeoutQueriesBeforeRetryAndKeepsActionId() {
        decision.put("kind", "approval")
        val res = JSONObject("""{"decisionId":"d","outcome":"approved","resolvedFrom":"rearscreen","resolvedAt":100}""")
        val paths = mutableListOf<String>()
        val receipt = resolveWithMac(decision, res, "rear:one", true, { 500L }) { path, payload ->
            paths.add(path)
            if (payload == null) {
                200 to JSONObject().put("status", "pending").put("decision", decision)
            } else {
                assertEquals("rear:one", payload.getString("actionId"))
                assertEquals(10000L, payload.getLong("expiresAt"))
                200 to JSONObject().put("ok", true).put("record", JSONObject().put("resolution", res))
            }
        }
        assertEquals(listOf("/v1/decisions/d", "/v1/decisions/resolve"), paths)
        assertEquals("approved", receipt.status)
    }

    @Test fun expiryAndPriorCompletionNeverPostAgain() {
        decision.put("kind", "approval")
        val res = JSONObject("""{"decisionId":"d","outcome":"approved","resolvedFrom":"rearscreen","resolvedAt":100}""")
        for (status in listOf("resolved", "pending")) {
            val result = resolveWithMac(decision, res, "rear:one", true, { 10000L }) { _, payload ->
                assertNull(payload)
                200 to JSONObject().put("status", status).put("decision", decision).put("resolution", res)
            }
            assertEquals(if (status == "resolved") "approved" else "expired", result.status)
        }
    }

    @Test fun malformedCareAndForgedActionsFailClosed() {
        val snapshot = JSONObject()
        for (raw in listOf(
            """{"type":"feed","actionId":"rear:1","count":100}""",
            """{"type":"feed","actionId":"band:1"}""",
            """{"type":"feed"}""",
            """{"type":"pet_tap","actionId":"rear:1","comboCount":-1}""",
            """{"type":"trigger_voice","actionId":"rear:1","durationSec":100}""",
            """{"type":"equip_accessories","actionId":"rear:1"}"""
        )) {
            assertTrue(runCatching {
                normalizeRearAction(JSONObject(raw).getString("type"), raw, snapshot, 50L, "rearscreen")
            }.isFailure)
        }
    }
}
