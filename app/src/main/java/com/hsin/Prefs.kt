package com.hsin

import android.content.Context
import android.content.SharedPreferences

/** Pengaturan tampilan/bubble milik aplikasi (bukan milik modul). */
class Prefs(ctx: Context) {
    val appCtx: Context = ctx.applicationContext
    val sp: SharedPreferences = ctx.applicationContext.getSharedPreferences("alpha_ui", Context.MODE_PRIVATE)

    var bubbleOn: Boolean
        get() = sp.getBoolean("bubble_on", false)
        set(v) { sp.edit().putBoolean("bubble_on", v).apply() }
    /** True kalau user mengunci refresh rate game ini sendiri (bukan otomatis ikut mode). */
    var lastGame: String
        get() = sp.getString("last_game", "") ?: ""
        set(v) { sp.edit().putString("last_game", v).apply() }
    /** Epoch .fps_rescue yang terakhir sudah ditampilkan (supaya toast tidak berulang). */
    var rescueEpoch: Long
        get() = sp.getLong("rescue_epoch", 0L)
        set(v) { sp.edit().putLong("rescue_epoch", v).apply() }
    /** Toast "FPS di bawah 20" saat game; bawaan mati (mengganggu). */
    var rescueToast: Boolean
        get() = sp.getBoolean("rescue_toast", false)
        set(v) { sp.edit().putBoolean("rescue_toast", v).apply() }
    var bubbleHidden: Boolean
        get() = sp.getBoolean("bubble_hidden", false)
        set(v) { sp.edit().putBoolean("bubble_hidden", v).apply() }
    var bubbleSize: Int
        get() = sp.getInt("bubble_size", 52)
        set(v) { sp.edit().putInt("bubble_size", v).apply() }
    var bubbleShape: Int
        get() = sp.getInt("bubble_shape", 0)
        set(v) { sp.edit().putInt("bubble_shape", v).apply() }
    var bubbleOpacity: Int
        get() = sp.getInt("bubble_opacity", 100)
        set(v) { sp.edit().putInt("bubble_opacity", v).apply() }
    var bubbleX: Int
        get() = sp.getInt("bubble_x", 0)
        set(v) { sp.edit().putInt("bubble_x", v).apply() }
    var bubbleY: Int
        get() = sp.getInt("bubble_y", 400)
        set(v) { sp.edit().putInt("bubble_y", v).apply() }
    var hudOn: Boolean
        get() = sp.getBoolean("hud_on", false)
        set(v) { sp.edit().putBoolean("hud_on", v).apply() }
    var hudX: Int
        get() = sp.getInt("hud_x", 24)
        set(v) { sp.edit().putInt("hud_x", v).apply() }
    var hudY: Int
        get() = sp.getInt("hud_y", 120)
        set(v) { sp.edit().putInt("hud_y", v).apply() }
    var autostart: Boolean
        get() = sp.getBoolean("autostart", true)
        set(v) { sp.edit().putBoolean("autostart", v).apply() }
    var cardAlpha: Float
        get() = sp.getFloat("card_alpha", 0.72f)
        set(v) { sp.edit().putFloat("card_alpha", v).apply() }
    var fit: Int
        get() = sp.getInt("fit", 0)
        set(v) { sp.edit().putInt("fit", v).apply() }
    var accent: Int
        get() = sp.getInt("accent", 0xFFE8E6E1.toInt())
        set(v) { sp.edit().putInt("accent", v).apply() }
    var blur: Int
        get() = sp.getInt("blur", 0)
        set(v) { sp.edit().putInt("blur", v).apply() }
    var contrast: Int
        get() = sp.getInt("contrast", 85)
        set(v) { sp.edit().putInt("contrast", v).apply() }
    var saver: Boolean
        get() = sp.getBoolean("saver", false)
        set(v) { sp.edit().putBoolean("saver", v).apply() }
    var bgVer: Int
        get() = sp.getInt("bg_ver", 0)
        set(v) { sp.edit().putInt("bg_ver", v).apply() }
    var bannerVer: Int
        get() = sp.getInt("banner_ver", 0)
        set(v) { sp.edit().putInt("banner_ver", v).apply() }
    var permAsked: Boolean
        get() = sp.getBoolean("perm_asked", false)
        set(v) { sp.edit().putBoolean("perm_asked", v).apply() }

    // ---------- floating overlay (tahap 2) ----------
    var flScale: Int
        get() = sp.getInt("fl_scale2", 112).coerceIn(70, 160)
        set(v) { sp.edit().putInt("fl_scale2", v.coerceIn(70, 160)).apply() }
    var flAlpha: Int
        get() = sp.getInt("fl_alpha", 88).coerceIn(40, 100)
        set(v) { sp.edit().putInt("fl_alpha", v.coerceIn(40, 100)).apply() }
    /** Gaya floating: 0 standar, 1 HUD gelap tegas, 2 kaca lembut. */
    var flStyle: Int
        get() = 3
        set(_) { }
    /** Posisi panel: 0 otomatis (ikut tema), 1 atas, 2 bawah, 3 kiri, 4 kanan. */
    var flPanelPos: Int
        get() = sp.getInt("fl_panel_pos", 0).coerceIn(0, 4)
        set(v) { sp.edit().putInt("fl_panel_pos", v.coerceIn(0, 4)).apply() }
    /** Lebar panel dalam persen (70..130). */
    var flPanelW: Int
        get() = sp.getInt("fl_panel_w", 100).coerceIn(70, 130)
        set(v) { sp.edit().putInt("fl_panel_w", v.coerceIn(70, 130)).apply() }
    /** Tema app: 1 Apex, 2 Turbo, 3 Nitro. */
    var appTheme: Int
        get() = 1
        set(_) { }
    /** Pembersihan sekali: sisa opsi per game lama (Mode ringan, Hz tanpa batas FPS). */
    var gameCache: String
        get() = sp.getString("game_cache", "") ?: ""
        set(v) { sp.edit().putString("game_cache", v).apply() }
    var gameOptsClean613: Boolean
        get() = sp.getBoolean("game_opts_clean_613", false)
        set(v) { sp.edit().putBoolean("game_opts_clean_613", v).apply() }
    /** Suara Hsin di app dan floating, default nyala. */
    var soundOn: Boolean
        get() = sp.getBoolean("sound_on", true)
        set(v) { sp.edit().putBoolean("sound_on", v).apply() }
    var soundVol: Int
        get() = sp.getInt("sound_vol", 70).coerceIn(10, 100)
        set(v) { sp.edit().putInt("sound_vol", v.coerceIn(10, 100)).apply() }
    /** Mesin rekam layar: 0 cepat (root, tanpa suara), 1 suara (mic/internal, minta izin tiap rekam). */
    var recEngine: Int
        get() = sp.getInt("rec_engine", 1).coerceIn(0, 1)
        set(v) { sp.edit().putInt("rec_engine", v.coerceIn(0, 1)).apply() }
    var flStartThin: Boolean
        get() = sp.getBoolean("fl_start_thin", false)
        set(v) { sp.edit().putBoolean("fl_start_thin", v).apply() }
    var flMFps: Boolean
        get() = sp.getBoolean("fl_m_fps", true)
        set(v) { sp.edit().putBoolean("fl_m_fps", v).apply() }
    var flMCpu: Boolean
        get() = sp.getBoolean("fl_m_cpu", true)
        set(v) { sp.edit().putBoolean("fl_m_cpu", v).apply() }
    var flMGpu: Boolean
        get() = sp.getBoolean("fl_m_gpu", true)
        set(v) { sp.edit().putBoolean("fl_m_gpu", v).apply() }
    var flMRam: Boolean
        get() = sp.getBoolean("fl_m_ram", true)
        set(v) { sp.edit().putBoolean("fl_m_ram", v).apply() }
    var flMTemp: Boolean
        get() = sp.getBoolean("fl_m_temp", true)
        set(v) { sp.edit().putBoolean("fl_m_temp", v).apply() }
    /** Urutan metrik di kapsul: huruf C=CPU G=GPU R=RAM T=suhu B=baterai. */
    var flOrder: String
        get() {
            val v = sp.getString("fl_order", "CGRTB") ?: "CGRTB"
            return if (v.length == 5 && "CGRTB".all { it in v }) v else "CGRTB"
        }
        set(v) { sp.edit().putString("fl_order", v).apply() }
    var flMBatt: Boolean
        get() = sp.getBoolean("fl_m_batt", false)
        set(v) { sp.edit().putBoolean("fl_m_batt", v).apply() }
    var reduceAnim: Boolean
        get() = sp.getBoolean("reduce_anim", false)
        set(v) { sp.edit().putBoolean("reduce_anim", v).apply() }
    /** Mode animasi: 0 otomatis (ukur kelancaran), 1 selalu hidup, 2 mati. */
    var animMode: Int
        get() = if (sp.contains("anim_mode")) sp.getInt("anim_mode", 0).coerceIn(0, 2) else if (sp.getInt("anim_level", 1) == 0 || sp.getBoolean("reduce_anim", false)) 2 else 0
        set(v) { sp.edit().putInt("anim_mode", v.coerceIn(0, 2)).apply() }
    /** Hasil ukur: true kalau frame HP ini terbukti tidak lancar saat animasi menyala (hanya dipakai di mode otomatis). */
    var animAutoOff: Boolean
        get() = sp.getBoolean("anim_auto_off", false)
        set(v) { sp.edit().putBoolean("anim_auto_off", v).apply() }
    /** Gelap latar custom: 0 ringan, 1 sedang, 2 pekat. */
    var bgDim: Int
        get() = sp.getInt("bg_dim", 1).coerceIn(0, 2)
        set(v) { sp.edit().putInt("bg_dim", v.coerceIn(0, 2)).apply() }
    var flAlways: Boolean
        get() = sp.getBoolean("fl_always", true)
        set(v) { sp.edit().putBoolean("fl_always", v).apply() }
    var recCountdown: Boolean
        get() = sp.getBoolean("rec_countdown", true)
        set(v) { sp.edit().putBoolean("rec_countdown", v).apply() }
    var recWithFps: Boolean
        get() = sp.getBoolean("rec_with_fps", false)
        set(v) { sp.edit().putBoolean("rec_with_fps", v).apply() }
    var flAutoLog: Boolean
        get() = sp.getBoolean("fps_hist_on", true)
        set(v) { sp.edit().putBoolean("fps_hist_on", v).apply() }
    var introDone: Boolean
        get() = sp.getBoolean("intro_done", false)
        set(v) { sp.edit().putBoolean("intro_done", v).apply() }
    var accentTheme: Int
        get() = sp.getInt("accent_theme", 0).coerceIn(0, 3)
        set(v) { sp.edit().putInt("accent_theme", v.coerceIn(0, 3)).apply() }
    var haptics: Boolean
        get() = sp.getBoolean("haptics", true)
        set(v) { sp.edit().putBoolean("haptics", v).apply() }
    /** App yang tidak boleh disentuh Bersihkan RAM (pilihan pengguna, di luar daftar bawaan yang selalu dilindungi). */
    var ramKeep: Set<String>
        get() = sp.getStringSet("ram_keep", emptySet())?.toSet() ?: emptySet()
        set(v) { sp.edit().putStringSet("ram_keep", v.toSet()).apply() }
    /** Riwayat sesi FPS, terbaru di atas, maksimal 12 baris (FpsSession.encode). */
    var fpsSessions: List<FpsSession>
        get() {
            // Dibaca dari komposisi layar berkali-kali: hasil decode disimpan selama teks mentahnya sama.
            val raw = sp.getString("fps_sessions", "") ?: ""
            if (raw != fsRaw) { fsCache = raw.lines().mapNotNull { FpsSession.decode(it) }; fsRaw = raw }
            return fsCache
        }
        set(v) { sp.edit().putString("fps_sessions", v.take(20).joinToString("\n") { it.encode() }).apply() }
    private var fsRaw: String? = null
    private var fsCache: List<FpsSession> = emptyList()
    /** Riwayat uji performa: "epoch|mode|tunggal|banyak", terbaru di atas, maksimal 10. */
    var benchHist: List<List<String>>
        get() = (sp.getString("bench_hist", "") ?: "").lines().map { it.split('|') }.filter { it.size >= 4 }
        set(v) { sp.edit().putString("bench_hist", v.take(10).joinToString("\n") { it.joinToString("|") }).apply() }
    var flGraph: Boolean
        get() = sp.getBoolean("fl_graph", true)
        set(v) { sp.edit().putBoolean("fl_graph", v).apply() }
    var flAccentFixed: Boolean
        get() = sp.getBoolean("fl_accent_fixed", false)
        set(v) { sp.edit().putBoolean("fl_accent_fixed", v).apply() }
    var flAccentColor: Int
        get() = sp.getInt("fl_accent_color", 0xFFF5A524.toInt())
        set(v) { sp.edit().putInt("fl_accent_color", v).apply() }
    /** Diameter orb dalam dp (60..120), sama dengan slider "Ukuran orb" di Setting. */
    var flOrbSize: Int
        get() = sp.getInt("fl_orb_px", 68).coerceIn(60, 120)
        set(v) { sp.edit().putInt("fl_orb_px", v.coerceIn(60, 120)).apply() }
    var flBarThrough: Boolean
        get() = sp.getBoolean("fl_bar_through", false)
        set(v) { sp.edit().putBoolean("fl_bar_through", v).apply() }
    var flXp: Int
        get() = sp.getInt("fl_x_p", 24)
        set(v) { sp.edit().putInt("fl_x_p", v).apply() }
    var flYp: Int
        get() = sp.getInt("fl_y_p", 260)
        set(v) { sp.edit().putInt("fl_y_p", v).apply() }
    var flXl: Int
        get() = sp.getInt("fl_x_l", 24)
        set(v) { sp.edit().putInt("fl_x_l", v).apply() }
    var flYl: Int
        get() = sp.getInt("fl_y_l", 140)
        set(v) { sp.edit().putInt("fl_y_l", v).apply() }
    var flPosVer: Int
        get() = sp.getInt("fl_pos_ver", 0)
        set(v) { sp.edit().putInt("fl_pos_ver", v).apply() }
}
