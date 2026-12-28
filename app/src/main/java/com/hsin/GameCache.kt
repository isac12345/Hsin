package com.hsin

/**
 * Daftar game + opsi terakhir, supaya tab Game langsung terisi saat app dibuka (baca asli lewat root menyusul).
 * Satu baris per game: pkg TAB profile TAB fps TAB render TAB k=v;k=v
 */
object GameCache {
    private fun clean(s: String) = s.replace('\t', ' ').replace('\n', ' ').replace(';', ' ')

    fun encode(games: List<GameEntry>, fx: Map<String, Pair<Map<String, String>, String>>): String =
        games.joinToString("\n") { g ->
            val f = fx[g.pkg]
            val opts = f?.first.orEmpty().entries.joinToString(";") { clean(it.key) + "=" + clean(it.value) }
            listOf(g.pkg, g.profile, g.fps, f?.second ?: "default", opts).joinToString("\t") { it.replace('\t', ' ').replace('\n', ' ') }
        }

    fun decode(s: String): Pair<List<GameEntry>, Map<String, Pair<Map<String, String>, String>>> {
        val games = ArrayList<GameEntry>()
        val fx = HashMap<String, Pair<Map<String, String>, String>>()
        for (line in s.split('\n')) {
            val p = line.split('\t')
            if (p.size != 5 || p[0].isEmpty()) continue
            games.add(GameEntry(p[0], p[1], p[2]))
            val o = p[4].split(';').mapNotNull { kv -> val i = kv.indexOf('='); if (i > 0) kv.substring(0, i) to kv.substring(i + 1) else null }.toMap()
            fx[p[0]] = o to p[3]
        }
        return games to fx
    }
}
