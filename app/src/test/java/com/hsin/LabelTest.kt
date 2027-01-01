package com.hsin

import org.junit.Assert.assertEquals
import org.junit.Test

class LabelTest {
    @Test fun tileTidakMenulisHsinDuaKali() {
        assertEquals("HSIN", tileLabel("adapt"))
        assertEquals("HSIN", tileLabel("balanced"))
        assertEquals("HSIN Suhsin", tileLabel("overdrive"))
        assertEquals("HSIN —", tileLabel("none"))
    }

    @Test fun gpuTanpaNodeBebanMenampilkanFrekuensi() {
        assertEquals("384M", gpuMhzText(384))
        assertEquals("768M", gpuMhzText(768))
        assertEquals("1.5G", gpuMhzText(1500))
    }
}
