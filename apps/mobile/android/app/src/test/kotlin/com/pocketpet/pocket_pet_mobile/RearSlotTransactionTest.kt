package com.pocketpet.pocket_pet_mobile

import java.io.File
import java.io.IOException
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class RearSlotTransactionTest {
    @get:Rule val tmp = TemporaryFolder()
    private val manifest = "<Widget></Widget>"
    private val source = RearScreenZipBuilder.buildStandaloneZip(manifest, "system")
    private val target by lazy { File(tmp.newFolder("one"), "rearscreen").apply { writeBytes(source) } }
    private val backups by lazy { tmp.newFolder("backup") }
    private val original get() = File(backups, "one.orig.zip")
    private fun transaction(write: (File, ByteArray) -> Unit = { f, b -> f.writeBytes(b) }) =
        RearSlotTransaction(target, backups, write)

    @Test fun upgradeAndRestoreOnlySelectedSlot() {
        val other = File(tmp.newFolder("two"), "rearscreen").apply { writeText("untouched") }
        val tx = transaction()
        tx.install(manifest, "Pocket Pet one", null)
        tx.install(manifest, "Pocket Pet two", null)
        assertArrayEquals(source, original.readBytes())
        assertTrue(tx.canRestore())
        tx.restore()
        assertArrayEquals(source, target.readBytes())
        assertEquals("untouched", other.readText())
    }

    @Test fun backupFailureOrTamperingStopsBeforeWrite() {
        val dir = tmp.newFile("not-a-directory")
        val broken = RearSlotTransaction(target, dir) { _, _ -> fail() }
        assertEquals("backup_failed", assertThrows(SlotFailure::class.java) {
            broken.install(manifest, "Pocket Pet", null)
        }.code)
        val tx = transaction()
        tx.install(manifest, "Pocket Pet", null)
        val current = target.readBytes()
        original.writeBytes(RearScreenZipBuilder.buildStandaloneZip(manifest, "other"))
        assertFalse(tx.canRestore())
        assertThrows(SlotFailure::class.java) { tx.restore() }
        assertThrows(SlotFailure::class.java) { tx.install(manifest, "Pocket Pet 2", null) }
        assertArrayEquals(current, target.readBytes())
    }

    @Test fun readbackDetectsSameLengthDamageAndRollsBack() {
        var writes = 0
        val tx = transaction { file, bytes ->
            file.writeBytes(if (++writes == 1) ByteArray(bytes.size) else bytes)
        }
        assertEquals("rolled_back", assertThrows(SlotFailure::class.java) {
            tx.install(manifest, "Pocket Pet", null)
        }.code)
        assertArrayEquals(source, target.readBytes())
    }

    @Test fun interruptionKeepsRecoverableOriginalEvenIfRollbackFails() {
        val tx = transaction { file, _ -> file.writeText("partial"); throw IOException() }
        assertEquals("rollback_failed", assertThrows(SlotFailure::class.java) {
            tx.install(manifest, "Pocket Pet", null)
        }.code)
        transaction().restore()
        assertArrayEquals(source, target.readBytes())
    }

    @Test fun neverBacksUpPetOrReusedSlotAsOriginal() {
        target.writeBytes(RearScreenZipBuilder.buildStandaloneZip(manifest, "Pocket Pet"))
        assertThrows(SlotFailure::class.java) { transaction().install(manifest, "Pocket Pet 2", null) }
        assertFalse(original.exists())
        original.writeBytes(source)
        target.writeBytes(RearScreenZipBuilder.buildStandaloneZip(manifest, "new system wallpaper"))
        assertEquals("slot_changed", assertThrows(SlotFailure::class.java) { transaction().restore() }.code)
    }
}
