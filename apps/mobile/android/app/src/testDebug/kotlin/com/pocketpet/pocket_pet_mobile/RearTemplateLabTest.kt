package com.pocketpet.pocket_pet_mobile

import java.io.File
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class RearTemplateLabTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun repeatedInstallUpgradeAndRemoveOnlyOwnedDirectory() {
        val lab = RearTemplateLab(temp.root.canonicalFile)
        val sibling = temp.newFile("system").apply { writeText("untouched") }
        val assets = File("../../assets")
        val png = File(assets, "pet/body_baby.png").readBytes()
        fun bundle() = RearBundle.bind(
            File(assets, "rearscreen/manifest.template.xml").readText()
                .replace("{{CANVAS_WIDTH}}", "904").replace("{{CANVAS_HEIGHT}}", "572"),
            File(assets, "rearscreen/index.html").readText()
        )
        val first = bundle()
        val dir = lab.stage(first, png)
        val zip = File(dir, "rearscreen")
        val original = rearDigest(zip.readBytes())
        assertEquals(dir, lab.stage(first, png))
        assertEquals(original, rearDigest(zip.readBytes()))
        lab.stage(bundle(), png)
        assertNotEquals(original, rearDigest(zip.readBytes()))
        assertEquals(zip.path, JSONObject(File(dir, "resource.mrm").readText()).getString("contentPath"))
        val foreign = File(dir, "unrelated").apply { writeText("external") }
        assertThrows(IllegalStateException::class.java) { lab.remove() }
        assertThrows(IllegalStateException::class.java) { lab.stage(first, png) }
        assertTrue(foreign.delete())
        lab.remove()
        lab.remove()
        assertFalse(dir.exists())
        assertEquals("untouched", sibling.readText())
    }
}
