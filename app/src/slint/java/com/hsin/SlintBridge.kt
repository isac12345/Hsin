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
}

/** Sisi tampilan Slint untuk UiBackend. Ikon game belum dipakai layar Slint, jadi tidak dimuat. */
object SlintSink : UiSink {
    override fun pushText(text: String) = SlintBridge.push(text)
    override fun hasGameIcon(pkg: String): Boolean = true
    override fun setGameIcon(pkg: String, bmp: Bitmap) { }
    fun setDark(d: Boolean) = SlintBridge.push("set pref.dark.sys " + (if (d) "1" else "0") + "\n")
}
