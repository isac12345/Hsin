package com.hsin


/** Satu baris `hsinctl adapt list`: paket lalu token kunci=nilai. Kolom baru diabaikan, kolom hilang jadi null. */
data class AdaptRow(val pkg: String, val v: Map<String, String>) {
    private fun num(k: String): Int? = v[k]?.trim()?.removeSuffix("%")?.removeSuffix("ms")?.toIntOrNull()
    val beban: Int? get() = num("beban")
    val bebanCas: Int? get() = num("cas")           // "-" atau tidak ada = belum pernah saat mengisi daya
    val sesi: Int? get() = num("sesi")
    val p1Min: Int? get() = num("p1_min")
    val rata: Int? get() = num("rata")          // rata-rata 1% low
    val fps: Int? get() = num("fps")            // FPS rata-rata main (tanpa loading)
    val jank: Int? get() = (num("tersendat") ?: num("jank"))
    val stallMs: Int? get() = num("stall")
    val terakhir: String get() = v["terakhir"].orEmpty()
}

fun parseAdaptList(text: String): List<AdaptRow> {
    val out = ArrayList<AdaptRow>()
    for (raw in text.lines()) {
        val line = raw.trim()
        if (line.isEmpty()) continue
        val sp = line.indexOf(' ')
        if (sp <= 0) continue
        val pkg = line.substring(0, sp)
        if (!pkg.contains('.') || pkg.contains('=')) continue
        val m = LinkedHashMap<String, String>()
        // nilai "terakhir" memuat spasi (tanggal dan jam): ambil sisa baris
        val rest = line.substring(sp + 1)
        val ti = rest.indexOf("terakhir=")
        val head = if (ti >= 0) rest.substring(0, ti) else rest
        if (ti >= 0) m["terakhir"] = rest.substring(ti + 9).trim()
        for (tok in head.split(' ')) {
            val i = tok.indexOf('=')
            if (i > 0) m[tok.substring(0, i)] = tok.substring(i + 1)
        }
        out.add(AdaptRow(pkg, m))
    }
    return out.sortedByDescending { it.terakhir }
}
