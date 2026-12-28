package com.hsin

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SuhsinGameTest {
    @Test fun profilPerformaSajaBukanSuhsin() {
        assertFalse(isSuhsinGame("performance", emptyMap()))
        assertFalse(isSuhsinGame("adapt", mapOf("OVD" to "on")))
    }

    @Test fun suhsinBilaOvdMenyala() {
        assertTrue(isSuhsinGame("performance", mapOf("OVD" to "on")))
    }
}
