package com.pocketpet.pocket_pet_mobile.band

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BandPacketProcessorTest {

    private val sampleLiteJson = """
        {
          "v": 1,
          "rev": 1700000005000,
          "ts": 1700000005000,
          "pet": {"name": "釉丸", "stage": 3, "mood": 6, "path": 0, "tier": 1, "lv": 16, "coins": 120, "sick": false},
          "stats": {"h": 80, "c": 85, "m": 90, "hp": 100},
          "inv": {"food": 3, "med": 1},
          "act": {"type": "idle", "endsAt": 0},
          "agent": {"on": true, "cnt": 1, "task": "等待确认"},
          "pendingCount": 1,
          "topDecision": {
            "id": "dec-crit-1",
            "src": "Claude Code",
            "kind": "approval",
            "risk": "critical",
            "title": "删除生产数据表",
            "summary": "不可逆操作",
            "expAt": 1700000600000
          },
          "voice": {"st": "idle", "at": 1700000005000}
        }
    """.trimIndent()

    private val sampleFullJson = """
        {
          "schemaVersion": 1,
          "pendingDecisions": [
            {
              "decisionId": "dec-crit-1",
              "riskLevel": "critical",
              "expiresAt": 1700000600000
            },
            {
              "decisionId": "dec-low-1",
              "riskLevel": "low",
              "expiresAt": 1700000600000
            },
            {
              "decisionId": "dec-expired-1",
              "riskLevel": "low",
              "expiresAt": 1700000001000
            }
          ]
        }
    """.trimIndent()

    @Test
    fun aFailedEnqueueDoesNotAcknowledgeOrSuppressTheRetry() {
        val sent = mutableListOf<String>()
        var attempts = 0
        val processor = BandPacketProcessor(
            readBandSnapshotLite = { sampleLiteJson },
            readFullSnapshot = { sampleFullJson },
            dispatchAction = { _, _ -> if (++attempts == 1) -1L else 1L },
            sendPacket = { sent.add(it); true }
        )
        val packet = """{"t":"action","id":"retry","action":{"type":"feed"}}"""
        assertFalse(processor.handleInboundPacket(packet))
        assertEquals("ENQUEUE_FAILED", JSONObject(sent.last()).getString("code"))
        assertTrue(processor.handleInboundPacket(packet))
        assertEquals("ACCEPTED", JSONObject(sent.last()).getString("code"))
        assertTrue(processor.handleInboundPacket(packet))
        assertEquals(2, attempts)
    }

    @Test
    fun syncReqReturnsUpToDateAckWhenRevMatches() {
        val sent = mutableListOf<String>()
        val processor = BandPacketProcessor(
            readBandSnapshotLite = { sampleLiteJson },
            readFullSnapshot = { sampleFullJson },
            dispatchAction = { _, _ -> 1L },
            sendPacket = { sent.add(it); true },
            nowMsProvider = { 1700000010000L }
        )

        val ok = processor.handleInboundPacket("""{"t":"sync_req","id":"s1","rev":1700000005000}""")
        assertTrue(ok)
        assertEquals(1, sent.size)
        val packet = JSONObject(sent.first())
        assertEquals("ack", packet.getString("t"))
        assertEquals("s1", packet.getString("refId"))
        assertEquals("UP_TO_DATE", packet.getString("code"))
    }

    @Test
    fun syncReqSendsSnapshotWhenRevIsStale() {
        val sent = mutableListOf<String>()
        val processor = BandPacketProcessor(
            readBandSnapshotLite = { sampleLiteJson },
            readFullSnapshot = { sampleFullJson },
            dispatchAction = { _, _ -> 1L },
            sendPacket = { sent.add(it); true },
            nowMsProvider = { 1700000010000L }
        )

        val ok = processor.handleInboundPacket("""{"t":"sync_req","id":"s2","rev":1699999999000}""")
        assertTrue(ok)
        val packet = JSONObject(sent.first())
        assertEquals("snapshot", packet.getString("t"))
        assertEquals(1700000005000L, packet.getJSONObject("data").getLong("rev"))
    }

    @Test
    fun blocksCriticalApprovalFromBandEvenIfSpoofedResolvedFrom() {
        val sent = mutableListOf<String>()
        val dispatched = mutableListOf<Pair<String, String>>()
        val processor = BandPacketProcessor(
            readBandSnapshotLite = { sampleLiteJson },
            readFullSnapshot = { sampleFullJson },
            dispatchAction = { type, payload -> dispatched.add(type to payload); 1L },
            sendPacket = { sent.add(it); true },
            nowMsProvider = { 1700000010000L }
        )

        val ok = processor.handleInboundPacket(
            """
            {
              "t": "action",
              "id": "m-crit",
              "action": {
                "type": "resolve_decision",
                "resolution": {
                  "decisionId": "dec-crit-1",
                  "outcome": "approved",
                  "resolvedFrom": "mobile_app",
                  "resolvedAt": 1700000010000
                }
              }
            }
            """.trimIndent()
        )
        assertFalse(ok)
        assertTrue(dispatched.isEmpty())
        val ack = JSONObject(sent.first())
        assertEquals("ack", ack.getString("t"))
        assertFalse(ack.getBoolean("ok"))
        assertEquals("CRITICAL_REQUIRES_MAIN_SCREEN", ack.getString("code"))
    }

    @Test
    fun forcesResolvedFromToBandAndRejectsExpiredDecision() {
        val sent = mutableListOf<String>()
        val dispatched = mutableListOf<Pair<String, String>>()
        val processor = BandPacketProcessor(
            readBandSnapshotLite = { sampleLiteJson },
            readFullSnapshot = { sampleFullJson },
            dispatchAction = { type, payload -> dispatched.add(type to payload); 1L },
            sendPacket = { sent.add(it); true },
            nowMsProvider = { 1700000010000L }
        )

        val ok = processor.handleInboundPacket(
            """
            {
              "t": "action",
              "id": "m-low",
              "action": {
                "type": "resolve_decision",
                "resolution": {
                  "decisionId": "dec-low-1",
                  "outcome": "approved",
                  "resolvedFrom": "mobile_app"
                }
              }
            }
            """.trimIndent()
        )
        assertTrue(ok)
        assertEquals(1, dispatched.size)
        val forwarded = JSONObject(dispatched.first().second)
        assertEquals("band", forwarded.getJSONObject("resolution").getString("resolvedFrom"))

        // 过期决策应被拒绝
        val expiredOk = processor.handleInboundPacket(
            """
            {
              "t": "action",
              "id": "m-exp",
              "action": {
                "type": "resolve_decision",
                "resolution": {
                  "decisionId": "dec-expired-1",
                  "outcome": "approved",
                  "resolvedFrom": "band"
                }
              }
            }
            """.trimIndent()
        )
        assertFalse(expiredOk)
        assertEquals("DECISION_EXPIRED", JSONObject(sent.last()).getString("code"))
    }

    @Test
    fun enforcesWhitelistAndDeduplicates64MessageIds() {
        val sent = mutableListOf<String>()
        val dispatched = mutableListOf<Pair<String, String>>()
        val processor = BandPacketProcessor(
            readBandSnapshotLite = { sampleLiteJson },
            readFullSnapshot = { sampleFullJson },
            dispatchAction = { type, payload -> dispatched.add(type to payload); 1L },
            sendPacket = { sent.add(it); true },
            nowMsProvider = { 1700000010000L }
        )

        // 拒绝非白名单重操作
        val rejected = processor.handleInboundPacket(
            """{"t":"action","id":"m-bad","action":{"type":"switch_evolution_path","path":1}}"""
        )
        assertFalse(rejected)
        assertEquals("UNSUPPORTED_ACTION", JSONObject(sent.last()).getString("code"))

        // 合法动作幂等去重
        val first = processor.handleInboundPacket(
            """{"t":"action","id":"m-tap-1","action":{"type":"pet_tap","comboCount":3}}"""
        )
        val dup = processor.handleInboundPacket(
            """{"t":"action","id":"m-tap-1","action":{"type":"pet_tap","comboCount":3}}"""
        )
        assertTrue(first)
        assertTrue(dup)
        assertEquals(1, dispatched.size)
        assertEquals("DUPLICATE_IGNORED", JSONObject(sent.last()).getString("code"))
    }

    @Test
    fun deduplicatesUnchangedAutoPushButAllowsForcedSync() {
        val sent = mutableListOf<String>()
        var currentRev = 1700000005000L
        val processor = BandPacketProcessor(
            readBandSnapshotLite = {
                sampleLiteJson.replace("1700000005000", currentRev.toString())
            },
            readFullSnapshot = { sampleFullJson },
            dispatchAction = { _, _ -> 1L },
            sendPacket = { sent.add(it); true },
            nowMsProvider = { currentRev }
        )

        assertTrue(processor.pushLatestSnapshot(force = false))
        assertEquals(1, sent.size)

        // 仅 rev / ts 推进但业务状态未变化时，自动推送应跳过防 BLE 轰炸
        currentRev = 1700000020000L
        assertFalse(processor.pushLatestSnapshot(force = false))
        assertEquals(1, sent.size)

        // 手动强制同步必须立即下发
        assertTrue(processor.pushLatestSnapshot(force = true))
        assertEquals(2, sent.size)
    }
}
