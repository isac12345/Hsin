package com.hsin

import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Test

/** C1/C2: loop layar berhenti saat Activity tidak terlihat dan tahu kapan harus membaca ulang (C4). */
class GateTest {
    @Test fun tertutupTidakJalanTerbukaLanjut() = runBlocking {
        val gate = Gate()
        val got = ArrayList<Boolean>()
        val job = launch { while (true) { got.add(gate.awaitOpen()); yield() } }
        repeat(5) { yield() }
        assertEquals(0, got.size)                 // tertutup: tidak ada putaran
        gate.open = true
        repeat(5) { yield() }
        assertEquals(true, got.first())           // putaran pertama setelah menunggu: baca ulang
        assertEquals(false, got.last())           // selanjutnya biasa
        gate.open = false
        repeat(2) { yield() }
        val n = got.size
        repeat(5) { yield() }
        assertEquals(n, got.size)                 // tertutup lagi: berhenti
        job.cancel()
    }
}
