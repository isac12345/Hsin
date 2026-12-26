package com.hsin

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch

/** Teks dua bahasa untuk kode non-UI: pilih sesuai bahasa app. */
fun tx(id: String, en: String): String = if (UiState.en) en else id

// ===================== state UI (bersama app, floating, dan tile) =====================
object UiState {
    var en by mutableStateOf(false)
    var themeTick by mutableStateOf(0)
    var haptics by mutableStateOf(true)
    var reduceAnim = false
    /** Layar izin awal sedang ditampilkan (hanya layar Slint). */
    @Volatile var permGate = false
    /** Izin root dicek ulang tiap sekian detik selama layar izin terbuka. */
    @Volatile var permRoot = false
    @Volatile var lastTouch = 0L
    var touchTick by mutableStateOf(0)
    var bgDim by mutableStateOf(1)
    fun setReduce(p: Prefs, on: Boolean) { reduceAnim = on; p.reduceAnim = on; themeTick++ }
    /** Tema app aktif: 1 Apex, 2 Turbo, 3 Nitro. */
    var theme by mutableStateOf(1)
    /** Hasil akhir: 1 animasi menyala, 0 mati (semua animasi instan, jam animasi berhenti). */
    var animLevel by mutableStateOf(1)
    var animMode by mutableStateOf(0)
    fun applyAnim(p: Prefs) {
        animMode = p.animMode
        p.animMode = animMode   // simpan eksplisit supaya migrasi lama tidak membaca reduce_anim sebagai Mati
        val on = when (animMode) { 1 -> true; 2 -> false; else -> !p.animAutoOff }
        animLevel = if (on) 1 else 0
        reduceAnim = !on
        p.reduceAnim = !on            // dibaca juga oleh floating
        PerfGuard.reset()
        PerfGuard.armed = animMode == 0 && on
        themeTick++
    }
    fun setAnimMode(p: Prefs, m: Int) {
        p.animMode = m
        if (m == 0) p.animAutoOff = false   // memilih Otomatis lagi = ukur ulang
        applyAnim(p)
    }
    /** Dipanggil PerfGuard saat frame terbukti tidak lancar. */
    fun demote(p: Prefs) { p.animAutoOff = true; applyAnim(p) }
    var view: android.view.View? = null
    fun setHaptics(p: Prefs, on: Boolean) { haptics = on; p.haptics = on }
    /** Getar halus (bisa dimatikan di Pengaturan). */
    var sndPrefs: Prefs? = null
    fun buzz() {
        sndPrefs?.let { SoundFx.play(it, "click") }
        if (!haptics) return
        try { view?.performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK) } catch (_: Exception) {}
    }
    fun buzz2() { try { view?.performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK) } catch (_: Exception) {} }
    var portrait by mutableStateOf(false)
    var tab by mutableIntStateOf(0)
    var gameIdx by mutableIntStateOf(0)
    var toolsSub by mutableIntStateOf(0)   // sub-tab Alat terakhir, supaya Back dari fitur kembali ke tempat semula
    var splashDone = false          // loading hanya sekali per pembukaan app (bukan tiap kembali ke Beranda)
    var ritual by mutableStateOf("")   // paket game yang sedang diluncurkan lewat ritual
    fun startRitual(pkg: String) { if (ritual.isEmpty()) { ritual = pkg; buzz(); sndPrefs?.let { SoundFx.play(it, "ignition") } } }
    private var inited = false
    fun init(p: Prefs) {
        if (inited) return
        sndPrefs = p
        haptics = p.haptics
        applyAnim(p)
        theme = p.appTheme
        bgDim = p.bgDim
        inited = true
        en = p.sp.getBoolean("hsin_en", java.util.Locale.getDefault().language != "in" && java.util.Locale.getDefault().language != "id")
        portrait = false
    }
    /** Bahasa saja, untuk layanan/tile yang jalan tanpa Activity (mis. setelah boot): teks notifikasi ikut pilihan bahasa app. */
    fun initLang(p: Prefs) {
        val d = java.util.Locale.getDefault().language
        en = p.sp.getBoolean("hsin_en", d != "in" && d != "id")
    }
    fun setEn(p: Prefs, v: Boolean) { en = v; p.sp.edit().putBoolean("hsin_en", v).apply() }
    fun setPortrait(p: Prefs, v: Boolean) { portrait = v; p.sp.edit().putBoolean("hsin_portrait", v).apply() }
}


/** Mode yang sedang dipakai: "puncak" (Suhsin), "adapt" (Hsin), atau kosong bila modul belum menjawab. */
internal fun curMode(vm: AppViewModel): String {
    if (vm.status.ovd) return "puncak"
    return if (vm.status.profile == "none") "" else "adapt"
}

/** Pilih mode. key "adapt" = Hsin (otomatis), "puncak" = Suhsin (manual, tanpa batas). */
fun AppViewModel.chooseMode(key: String) {
    val prof = if (key == "puncak") "performance" else "adapt"
    if (!prefs.soundOn) UiState.buzz() else { if (UiState.haptics) UiState.buzz2(); SoundFx.play(prefs, if (key == "puncak") "overdrive" else prof) }
    val old = status
    status = status.copy(profile = prof, active = prof, ovd = key == "puncak")
    pendMode(prof, key == "puncak")
    viewModelScope.launch {
        if (key != "puncak") Hsin.ovdStop()
        val r = Hsin.setProfile(prof)
        if (!r.ok) status = status.copy(profile = old.profile, active = old.active, ovd = old.ovd)
        if (key == "puncak") {
            val o = Hsin.ovdStart()
            toast(if (o.ok) (if (UiState.en) "Mode Suhsin on" else "Mode Suhsin aktif") else o.out.lines().firstOrNull { it.isNotBlank() } ?: "Gagal")
        } else {
            toast(if (r.ok) (if (UiState.en) "Mode applied" else "Mode diterapkan") else r.out.take(60))
        }
        pendClear()
        refreshStatus()
    }
}
