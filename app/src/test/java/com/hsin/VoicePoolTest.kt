package com.hsin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class VoicePoolTest {
    private val assets = File("src/main/assets")

    @Test fun klipSentuhanSemuaPendek() {
        val f = File(assets, "voice_short").listFiles().orEmpty()
        assertTrue(f.size >= 60)
        // ~2 detik ogg mono/stereo tidak lebih dari 80 KB; klip panjang jauh di atas itu
        assertTrue(f.filter { it.length() > 80_000 }.joinToString { it.name }, f.none { it.length() > 80_000 })
    }

    @Test fun daftarKlipPanjangAdaBerkasnya() {
        val n = File(assets, "voice_long.txt").readLines().filter { it.isNotBlank() }
        assertTrue(n.size >= 20)
        assertTrue(n.all { File(assets, "voice/$it.ogg").isFile })
    }

    @Test fun hasilTidakMemotongYappingTapiSentuhanBoleh() {
        assertTrue(SoundFx.skipWhileLong("good", true))
        assertFalse(SoundFx.skipWhileLong("click", true))
        assertFalse(SoundFx.skipWhileLong("good", false))
    }

    @Test fun kantongHabisDuluBaruMengulang() {
        val b = SoundFx.Bag(listOf("a", "b", "c"), java.util.Random(1))
        val x = List(9) { b.next()!! }
        x.chunked(3).forEach { assertEquals(setOf("a", "b", "c"), it.toSet()) }
        assertTrue(x.zipWithNext().none { it.first == it.second })
    }
}
