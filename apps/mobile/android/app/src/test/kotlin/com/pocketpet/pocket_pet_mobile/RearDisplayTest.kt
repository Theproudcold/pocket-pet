package com.pocketpet.pocket_pet_mobile

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class RearDisplayTest {
    @Test fun visibilityMustBeExplicit() {
        for (interactive in listOf(true, false, null)) for (keyguard in listOf(true, false, null))
            for (locked in listOf(true, false, null)) {
                val allowed = allowRearDetails(interactive, keyguard, locked)
                assertEquals(interactive == true && keyguard == false && locked == false, allowed)
            }
    }

    @Test fun privateProjectionRequiresConsentAndUnlock() {
        for (unlocked in listOf(true, false)) for (consent in listOf(true, false)) {
            val row = rearDisplay("""{"pendingCount":1}""", if (consent) """{"title":"private"}""" else null,
                8L, 100L, unlocked, 999L)
            val data = JSONObject(row.json)
            assertEquals(8L, data.getLong("revision"))
            assertEquals(999L, data.getLong("delivery"))
            assertEquals(consent && unlocked, data.has("title"))
            assertEquals(row.details, data.has("title"))
        }
    }
}
