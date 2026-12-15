package com.pocketpet.pocket_pet_mobile

import java.io.File
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class RearDeploymentTest {
    private fun evidence(id: String = "new") = RearEvidence(JSONObject()
        .put("id", id).put("version", 4).put("slotId", "one").put("digest", "abc")
        .put("environment", "system").put("writtenAt", 100))

    @Test fun productionBundleBindsIndependentPageAndManifest() {
        val root = File("../../assets/rearscreen").takeIf { it.isDirectory } ?: File("../assets/rearscreen")
        val xml = File(root, "manifest.template.xml").readText()
            .replace("{{CANVAS_WIDTH}}", "904").replace("{{CANVAS_HEIGHT}}", "572")
        val html = File(root, "index.html").readText()
        val bundle = RearBundle.bind(xml, html)
        assertTrue(bundle.manifest.contains("install=" + bundle.id + "&amp;version=4"))
        assertFalse(bundle.manifest.contains("unbound"))
        assertTrue(bundle.html.contains(bundle.id + ":4"))
        assertNotEquals(bundle.id, RearBundle.bind(xml, html).id)
        assertThrows(IllegalArgumentException::class.java) { RearBundle.bind(xml, html.replace("unbound:4", "unbound:3")) }
        val zip = RearScreenZipBuilder.buildStandaloneZip(bundle.manifest, bundle.html)
        assertTrue(RearScreenZipBuilder.verifyPackagedZip(zip).ok)
    }

    @Test fun previewNeverProvesReadOrSync() {
        val state = evidence()
        state.read("new", "4", true, 55, 101)
        assertEquals(101L, state.data.getLong("previewAt"))
        assertFalse(state.data.has("readAt"))
        assertFalse(state.report("new", "4", "new:4", 55, 102))
        assertFalse(state.data.has("syncAt"))
    }

    @Test fun realHostCanSkipPreviewAndMustConfirmIssuedDelivery() {
        val state = evidence()
        assertTrue(state.report("new", "4", "new:4", 0, 110))
        state.read("new", "4", false, 57, 111)
        assertFalse(state.report("new", "4", "new:4", 56, 112))
        assertTrue(state.report("new", "4", "new:4", 57, 113))
        assertFalse(state.report("new", "4", "new:4", 57, 114))
        assertEquals(113L, state.data.getLong("syncAt"))
        assertFalse(state.data.has("previewAt"))
        assertEquals(false, state.status("system", "abc")["changed"])
        assertEquals(true, state.status("updated", "abc")["changed"])
        assertEquals(true, state.status("system", "other")["changed"])
    }

    @Test fun stalePageOldTemplateAndMissingSnapshotNeverConfirmNewInstallation() {
        val state = evidence()
        state.read("new", "4", false, 58, 101)
        assertFalse(state.report("new", "4", "old:4", 58, 102))
        assertTrue(state.data.getBoolean("mismatch"))
        state.read("new", "4", false, 0, 103)
        assertFalse(state.report("new", "4", "new:4", 58, 104))
        assertFalse(state.data.has("syncAt"))
        state.read("new", "4", false, 60, 105)
        assertTrue(state.report("new", "4", "new:4", 60, 106))
        state.read(null, null, false, 61, 107)
        assertFalse(state.data.has("syncAt"))
        assertFalse(state.report("old", "4", "old:4", 61, 108))
        assertTrue(state.data.getBoolean("mismatch"))
        assertFalse(evidence("newer").data.has("syncAt"))
    }
}
