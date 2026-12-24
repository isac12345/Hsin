package com.hsin

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first

/** Gerbang "layar terlihat": loop yang menunggu di sini tidur total (tanpa timer) selama tertutup. */
class Gate {
    private val state = MutableStateFlow(false)
    var open: Boolean
        get() = state.value
        set(v) { state.value = v }

    /** Menunggu sampai terbuka. true = tadi sempat tertutup, data layar perlu dibaca ulang. */
    suspend fun awaitOpen(): Boolean {
        if (state.value) return false
        state.first { it }
        return true
    }
}
