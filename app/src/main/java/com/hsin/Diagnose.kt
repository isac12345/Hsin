package com.hsin


/**
 * Hasil `hsinctl diagnose`. Logika murni (tanpa Android) supaya mudah diuji.
 * [kv] null = gagal; alasannya ada di [error]: module | timeout | root | invalid.
 */
data class DiagOutcome(val kv: Map<String, String>?, val error: String = "")

/** Parse key=value per baris. Output tanpa `diag=1` dianggap tidak valid (map kosong). */
fun parseDiagnose(text: String): Map<String, String> {
    val m = LinkedHashMap<String, String>()
    for (line in text.lines()) {
        val i = line.indexOf('=')
        if (i <= 0) continue
        val k = line.substring(0, i).trim()
        if (k.isEmpty() || k.any { it.isWhitespace() }) continue
        m[k] = line.substring(i + 1).trim()
    }
    return if (m["diag"] == "1") m else emptyMap()
}

/** Kode keluar Root.Res: -3 modul tidak ada, -1 timeout, -2 root/exec gagal. */
fun classifyDiagnose(code: Int, out: String): DiagOutcome {
    if (code == -3) return DiagOutcome(null, "module")
    if (code == -1) return DiagOutcome(null, "timeout")
    if (code == -2) return DiagOutcome(null, "root")
    val m = parseDiagnose(out)
    return if (m.isEmpty()) DiagOutcome(null, "invalid") else DiagOutcome(m)
}

/** Nilai 'na' atau kosong tampil N/A, bukan 0. Kunci hilang: null. */
fun diagVal(m: Map<String, String>, k: String, unit: String = ""): String? {
    val v = m[k] ?: return null
    if (v.isBlank() || v == "na") return "N/A"
    return v + unit
}

/** Teks laporan polos untuk Salin dan Simpan. */
fun diagReportText(m: Map<String, String>, stamp: String): String {
    val sb = StringBuilder()
    sb.append("# HSIN diagnose ").append(stamp).append('\n')
    for ((k, v) in m) sb.append(k).append('=').append(v).append('\n')
    return sb.toString()
}

/** Kelas HP dari DEVICE_TIER modul: low -> 30 FPS, selain itu 60. Null bila modul belum memberi tier. */
fun tierTarget(tier: String?): Int? = when (tier) { null, "" -> null; "low" -> 30; else -> 60 }

fun tierLabel(tier: String?): String = when (tier) {
    "low" -> tx("lemah", "low")
    "mid" -> tx("sedang", "mid")
    "high" -> tx("kuat", "high")
    else -> "N/A"
}

/** "Kelas HP: lemah, target FPS 30"; modul lama (tanpa DEVICE_TIER): null. */
fun tierLine(device: Map<String, String>): String? {
    val t = device["DEVICE_TIER"]?.trim()?.lowercase()
    val tgt = tierTarget(t) ?: return null
    return tx("Kelas HP: ", "Phone class: ") + tierLabel(t) + tx(", target FPS ", ", target FPS ") + tgt
}

private fun diagWarnText(w: String): String = when (w) {
    "below_20_fps" -> tx("FPS 1% terendah di bawah 20 (game patah)", "1% low FPS is under 20 (game stutters)")
    "soc_hot" -> tx("Suhu SoC tinggi", "SoC temperature is high")
    "ovd_profile_mismatch" -> tx("Mode Suhsin aktif tapi profil bukan performa", "Suhsin is on but the profile is not performance")
    else -> w
}

private fun diagFpsNote(src: String): String? = when (src) {
    "ok" -> null
    "binder-fail" -> tx("FPS tidak terbaca: sumber binder gagal.", "FPS unreadable: binder source failed.")
    "dump-fail" -> tx("FPS tidak terbaca: dumpsys gagal.", "FPS unreadable: dumpsys failed.")
    "na" -> tx("FPS tidak tersedia (belum ada game aktif atau sumber tidak ada).", "FPS not available (no active game or no source).")
    else -> tx("FPS tidak terbaca (sumber: $src).", "FPS unreadable (source: $src).")
}

