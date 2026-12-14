package com.hsin

import android.graphics.Bitmap

/**
 * Sisi tampilan yang dipakai UiBackend. Mesin C++ (GlView) dan layar Slint (SlintSink) sama-sama memenuhinya,
 * jadi satu UiBackend melayani keduanya tanpa tahu siapa yang menggambar.
 */
interface UiSink {
    /** Kirim teks status ("set k v", "games.clear", dst.) ke mesin tampilan. Boleh dari thread mana pun. */
    fun pushText(text: String)
    /** Sudah ada ikon game ini di sisi tampilan (tidak perlu dimuat ulang dari PackageManager). */
    fun hasGameIcon(pkg: String): Boolean
    fun setGameIcon(pkg: String, bmp: Bitmap)
}
