package com.hsin

import org.junit.Assert.assertEquals
import org.junit.Test

class GameCacheTest {
    @Test fun bolakBalik() {
        val games = listOf(GameEntry("com.a.b", "performance", "30,60"), GameEntry("com.c.d", "balanced", ""))
        val fx = mapOf("com.a.b" to (mapOf("OVD" to "on", "downscale" to "0.7") to "skiavk"))
        val (g, f) = GameCache.decode(GameCache.encode(games, fx))
        assertEquals(games, g)
        assertEquals(fx["com.a.b"], f["com.a.b"])
        assertEquals(emptyMap<String, String>() to "default", f["com.c.d"])
    }

    @Test fun rusakDilewati() {
        assertEquals(emptyList<GameEntry>(), GameCache.decode("").first)
        assertEquals(emptyList<GameEntry>(), GameCache.decode("sampah\n\t\t").first)
    }
}
