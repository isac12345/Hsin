package com.hsin

import android.graphics.Bitmap

/**
 * Jembatan JNI ke libhsin_ui.so (Rust + Slint, proyek ui-slint/). Dua antrean bermutex di sisi Rust:
 * [push] mengisi status, [pollCmds] mengambil perintah dari layar. Aman dipanggil dari thread mana pun.
 */
object SlintBridge {
    init { System.loadLibrary("hsin_ui") }

    @JvmStatic external fun push(text: String)
    @JvmStatic external fun pollCmds(): String?
    /** false = Activity tidak terlihat: timer layar dihentikan. */
    @JvmStatic external fun setVisible(visible: Boolean)
    /** Ikon game: piksel RGBA 8 bit (w*h*4 byte). */
    @JvmStatic external fun pushIcon(pkg: String, w: Int, h: Int, rgba: ByteArray)
}

/** Sisi tampilan Slint untuk UiBackend. Ikon game dikirim sebagai piksel RGBA ke layar. */
object SlintSink : UiSink {
    private val sent = java.util.Collections.synchronizedSet(HashSet<String>())
    override fun pushText(text: String) = SlintBridge.push(text)
    override fun hasGameIcon(pkg: String): Boolean = pkg in sent
    override fun setGameIcon(pkg: String, bmp: Bitmap) {
        val w = bmp.width; val h = bmp.height
        val px = IntArray(w * h)
        bmp.getPixels(px, 0, w, 0, 0, w, h)
        val out = ByteArray(w * h * 4)
        for (i in px.indices) {
            val c = px[i]
            out[i * 4] = (c shr 16).toByte(); out[i * 4 + 1] = (c shr 8).toByte(); out[i * 4 + 2] = c.toByte(); out[i * 4 + 3] = (c ushr 24).toByte()
        }
        SlintBridge.pushIcon(pkg, w, h, out)
        sent.add(pkg)
    }
    fun setDark(d: Boolean) = SlintBridge.push("set pref.dark.sys " + (if (d) "1" else "0") + "\n")
}
