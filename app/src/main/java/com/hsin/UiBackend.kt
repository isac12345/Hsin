package com.hsin

import android.app.ActivityManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import com.hsin.zrec.ZRec
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Menghubungkan UI C++ dengan modul. Arah masuk: teks status dikirim ke mesin (hanya yang berubah).
 * Arah keluar: perintah dari mesin (tab-separated) dipetakan ke fungsi AppViewModel/Hsin yang sudah ada.
 */
class UiBackend(appCtx: Context, private val scope: CoroutineScope, private val vm: AppViewModel, private val view: UiSink) {
    private val ctx: Context = appCtx.applicationContext
    private val lastSet = HashMap<String, String>()
    private val lastBlock = HashMap<String, String>()
    private var fx: Map<String, Pair<Map<String, String>, String>> = emptyMap()
    private var fxKey = ""
    private var vids: List<Triple<String, String, String>> = emptyList()
    private var capsText = ""
    private var dexProgress = ""
    private val busy = HashSet<String>()
    private var healthLoaded = false
    private var fpMap: Map<String, String> = emptyMap()
    private var shownMsg: String? = null
    private var shownBusy: String? = null
    @Volatile private var running = false

    fun start() {
        if (running) return
        running = true
        vm.prefs.recEngine = 1  // v6: satu mesin rekam, pengaturan Rekam di Setting selalu berlaku
        scope.launch { showGamesFirst() }  // tidak menunggu bacaan lambat di bawah
        scope.launch {
            vm.ensureApps()
            reloadSlow()
            var n = 0
            while (isActive) {
                // C1: tidak ada push saat Activity tidak terlihat. C4: saat kembali, opsi per game dibaca ulang
                // karena modul bisa mengubahnya selama game berjalan.
                if (vm.gate.awaitOpen()) { reloadSlow(); reloadFx(true) }
                pushState()
                delay(500)
                n++
                if (n % 60 == 0) reloadSlow()
            }
        }
    }

    // ------------------------------------------------------------------ state -> engine
    private fun StringBuilder.put(k: String, v: String) {
        val s = v.replace('\n', ' ')
        if (lastSet[k] == s) return
        lastSet[k] = s
        append("set ").append(k).append(' ').append(s).append('\n')
    }

    private fun StringBuilder.block(name: String, lines: List<String>) {
        val body = lines.joinToString("\n")
        if (lastBlock[name] == body) return
        lastBlock[name] = body
        append(name).append(".clear\n")
        val single = name.removeSuffix("s")
        for (l in lines) append(single).append(' ').append(l.replace('\n', ' ')).append('\n')
    }

    private fun feature(id: String): String? {
        val tw = vm.tw
        return when (id) {
            "refresh" -> vm.refreshHz
            "night" -> if (tw["display_night"] == "1" || tw["display_night"] == "on") "1" else "0"
            "font" -> {
                val f = tw["display_font_scale"]?.toFloatOrNull() ?: 1f
                listOf("0.85", "1.0", "1.15").minByOrNull { Math.abs(it.toFloat() - f) }
            }
            "memclean" -> if (vm.confStr("MEMCLEAN", "1") == "1") "1" else "0"
            "bigidle" -> tw["perf_cpuidle"]?.let { if (it == "1") "1" else "0" }
            "turbo" -> tw["perf_turbo"]?.let { if (it == "1") "1" else "0" }
            "ttrip" -> if (tw["perf_trip_offset"] != null) (if ((tw["perf_trip_offset"]?.toIntOrNull() ?: 0) > 0) "1" else "0") else tw["perf_trip"]?.let { if (it != "0" && it.isNotEmpty()) "1" else "0" }
            "bypass" -> tw["tools_bypass"]?.let { if (it == "1") "1" else "0" }
            "dac" -> tw["tools_dac"]
            "led" -> tw["tools_led"]
            "framepace" -> if (fpMap.isEmpty()) null else if (fpMap["framepacing"] == "true") "1" else "0"
            "mglru" -> if (vm.mglru.isEmpty()) null else if (vm.mglru["enabled"] == "1") "1" else "0"
            "charge" -> vm.chargeInfo["limit"]?.let { if ((it.toIntOrNull() ?: 100) < 100) "80" else "100" }
            "swap" -> tw["vm_swappiness"] ?: "def"
            "vfs" -> tw["vm_vfs"] ?: "def"
            "dirty" -> tw["vm_dirty"] ?: "def"
            "ra" -> tw["io_readahead"] ?: "def"
            "thermaloff" -> tw["thermal_off"]?.let { if (it == "1") "1" else "0" }
            "fpsrec" -> if (vm.prefs.flAutoLog) "1" else "0"
            "rec_res" -> ZRec.getI(ctx, ZRec.RES, 720).toString()
            "rec_fps" -> ZRec.getI(ctx, ZRec.FPS, 30).toString()
            "rec_br" -> ZRec.getI(ctx, ZRec.BR, 0).toString()
            "rec_codec" -> ZRec.getI(ctx, ZRec.CODEC, 0).toString()
            "rec_audio" -> {
                val mic = ZRec.getB(ctx, ZRec.MIC, false); val int = ZRec.getB(ctx, ZRec.INT, false)
                (if (mic && int) 3 else if (int) 2 else if (mic) 1 else 0).toString()
            }
            "rec_safe" -> if (ZRec.getB(ctx, ZRec.SAFE, true)) "1" else "0"
            "rec_cd" -> if (ZRec.getB(ctx, ZRec.CD, true)) "1" else "0"
            else -> null
        }
    }

    /** Nama HAS_* dari modul -> nama kemampuan di katalog fitur C++. */
    private val capAlias = mapOf("cpuidle" to "bigidle", "trip" to "ttrip", "audio_mixer" to "dac", "stopchg" to "charge")

    private val featIds = listOf(
        "refresh", "night", "font", "memclean", "bigidle", "turbo", "ttrip", "bypass", "dac", "led", "framepace", "mglru", "charge",
        "swap", "vfs", "dirty", "ra", "thermaloff", "fpsrec", "rec_res", "rec_fps", "rec_br", "rec_codec", "rec_audio", "rec_safe", "rec_cd",
    )

    private fun ramFreeMb(): Int {
        val mi = ActivityManager.MemoryInfo()
        (ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(mi)
        return (mi.availMem / 1048576L).toInt()
    }

    private fun devLine(): String {
        val mi = ActivityManager.MemoryInfo()
        (ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(mi)
        val gb = Math.round(mi.totalMem / 1073741824.0).toInt()
        val soc = if (Build.VERSION.SDK_INT >= 31 && Build.SOC_MODEL.isNotBlank() && Build.SOC_MODEL != "unknown") Build.SOC_MODEL else Build.HARDWARE
        val dm = ctx.resources.displayMetrics
        val w = Math.min(dm.widthPixels, dm.heightPixels); val h = Math.max(dm.widthPixels, dm.heightPixels)
        return "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL} · $soc · $gb GB · ${w}x$h"
    }

    private fun moduleState(): String = when {
        !vm.loaded -> tx("Memeriksa", "Checking")
        vm.statusOk -> tx("Hidup", "Running")
        vm.rootOk -> tx("Tidak menjawab", "Not responding")
        else -> tx("Root tidak ada", "No root")
    }

    private fun histLines(): List<String> =
        vm.prefs.fpsSessions.sortedByDescending { it.epoch }.take(30).map { s ->
            val name = vm.label(s.pkg).replace('|', ' ')
            val dur = (s.secs / 60).toString() + " " + tx("mnt", "min")
            val temp = s.sTemp.maxOrNull() ?: 0
            // name|avg|low|dur|jank|temp|secs|epoch|fps,..|jank,..|stab|maxFt|bigJank
            "$name|${s.avg}|${s.low1}|$dur|${s.jank}|$temp|${s.secs}|${s.epoch / 1000L}|" +
                s.sFps.joinToString(",") + "|" + s.sJank.joinToString(",") + "|${s.stab}|${s.maxFt}|${s.bigJank}"
        }

    private fun gameLines(): List<String> = vm.games.map { g ->
        val pair = fx[g.pkg]
        val o = pair?.first ?: emptyMap()
        val fpsV = o["fps"]
        val fps = if (fpsV == "off") 240 else fpsV?.toIntOrNull() ?: 60
        val ds = o["downscale"]?.toDoubleOrNull()
        val res = if (ds == null || ds >= 0.995) 100 else Math.round(ds * 100).toInt()
        val cpu = o["cpu"]?.toIntOrNull() ?: 100
        val render = pair?.second ?: "default"
        val mode = if (isSuhsinGame(g.profile, o)) "suhsin" else "hsin"
        "${g.pkg}|${vm.label(g.pkg).replace('|', ' ')}|$mode|$fps|$res|$cpu|$render|0|${fpsOptions(g.pkg, if (fpsV == "off" || fpsV == null) 0 else fps)}|${if (o["screen"] == "on") 1 else 0}"
    }

    /**
     * Daftar batas FPS per game, paling banyak 5 (4 angka + Bebas). Mengikuti refresh rate asli layar
     * dan hasil main terakhir game ini, jadi ikut berubah setiap selesai sesi.
     */
    private fun fpsOptions(pkg: String, cur: Int): String {
        val maxHz = (vm.refreshRates.maxOrNull() ?: 60).coerceIn(30, 240)
        val std = listOf(30, 45, 60, 72, 90, 120, 144).filter { it <= maxHz }
        val pool = (std + vm.refreshRates.filter { it in 30..maxHz }).distinct()
        val avg = vm.prefs.fpsSessions.filter { it.pkg == pkg && it.avg > 0 }.maxByOrNull { it.epoch }?.avg ?: 0
        val nums = LinkedHashSet<Int>()
        if (cur in 10..240) nums.add(cur)  // pilihan sekarang selalu tampil
        val order = ArrayList<Int>()
        if (avg > 0) pool.minByOrNull { Math.abs(it - avg) }?.let { order.add(it) }
        if (60 <= maxHz) order.add(60)
        order.add(30)
        order.add(maxHz)
        order.addAll(pool.sortedBy { Math.abs(it - (if (avg > 0) avg else 60)) })
        for (v in order) { if (nums.size >= 4) break; nums.add(v) }
        return (nums.sorted().map { it.toString() } + "off").joinToString(",")
    }

    /** Sisi pendek layar yang sedang dipakai (ikut override wm size), untuk keterangan resolusi per game. */
    private fun screenShort(): Int {
        val wm = ctx.getSystemService(android.content.Context.WINDOW_SERVICE) as android.view.WindowManager
        val p = android.graphics.Point()
        @Suppress("DEPRECATION") wm.defaultDisplay.getRealSize(p)
        return minOf(p.x, p.y)
    }

    private fun granted(c: android.content.Context, perm: String, sinceSdk: Int): Boolean =
        android.os.Build.VERSION.SDK_INT < sinceSdk || c.checkSelfPermission(perm) == android.content.pm.PackageManager.PERMISSION_GRANTED

    private fun pushState() {
        val sb = StringBuilder()
        val s = vm.status
        sb.put("lang", if (UiState.en) "EN" else "ID")
        sb.put("pref.theme", vm.prefs.sp.getString("v6_theme", "system") ?: "system")
        sb.put("pref.anim", if (UiState.animLevel == 1) "1" else "0")
        sb.put("perm.show", if (UiState.permGate) "1" else "0")
        if (UiState.permGate) {
            sb.put("perm.root", if (UiState.permRoot || vm.rootOk) "1" else "0")
            sb.put("perm.overlay", if (android.provider.Settings.canDrawOverlays(ctx)) "1" else "0")
            sb.put("perm.notif", if (granted(ctx, "android.permission.POST_NOTIFICATIONS", 33)) "1" else "0")
            sb.put("perm.mic", if (granted(ctx, "android.permission.RECORD_AUDIO", 23)) "1" else "0")
        }
        sb.put("pref.vib", if (UiState.haptics) "1" else "0")
        sb.put("pref.sound", if (vm.prefs.soundOn) "1" else "0")
        sb.put("pref.svol", vm.prefs.soundVol.let { if (it <= 55) 40 else if (it <= 85) 70 else 100 }.toString())
        sb.put("pref.orb", vm.prefs.flOrbSize.toString())
        sb.put("mode", if (s.ovd) "suhsin" else "hsin")
        val parts = s.adaptNow.split('|')
        sb.put("beban", (parts.getOrNull(1)?.toIntOrNull() ?: 1).coerceIn(0, 3).toString())
        val fpsNow = s.adaptFps.takeWhile { it.isDigit() }.toIntOrNull() ?: 0
        sb.put("fps", fpsNow.toString())
        sb.put("temp", Math.round(s.tempC).toString())
        sb.put("ram.free", ramFreeMb().toString())
        sb.put("screen.short", screenShort().toString())
        val lg = vm.prefs.lastGame
        sb.put("lastgame.pkg", lg)
        sb.put("lastgame.label", if (lg.isEmpty()) "" else vm.label(lg))
        sb.put("dev.line", devLine())
        sb.put("tz.min", (java.util.TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60000).toString())
        if (vm.refreshRates.isNotEmpty()) sb.put("refresh.list", vm.refreshRates.filter { it in 30..240 }.sorted().joinToString(","))
        sb.put("module.state", moduleState())
        sb.put("ver", try { ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName.orEmpty().replace('-', ' ') } catch (_: Exception) { "6.0 beta" })
        for (id in featIds) feature(id)?.let { sb.put("f.$id", it) }
        for ((k, v) in vm.tw) {
            if (!k.startsWith("HAS_")) continue
            val name = k.removePrefix("HAS_").lowercase()
            val on = if (v == "1") "1" else "0"
            sb.put("cap.$name", on)
            capAlias[name]?.let { sb.put("cap.$it", on) }
        }
        if (vm.mglru.isNotEmpty()) sb.put("cap.mglru", if (vm.mglru["supported"] == "1") "1" else "0")
        sb.put("caps.text", capsText)
        sb.put("dex.progress", dexProgress)
        for (k in listOf("ram", "trim", "logexp", "caps", "restore", "tweakreset", "bugreport", "copylog")) sb.put("busy.$k", if (k in busy) "1" else "0")
        if (healthLoaded) sb.put("sys.bootguard", if (vm.health.bootGuard) "1" else "0")
        sb.put("sys.autostart", if (vm.autostart) "1" else "0")
        sb.block("games", gameLines())
        sb.block("apps", vm.apps.map { "${it.pkg}|${it.label.replace('|', ' ')}" })
        sb.block("frozen", vm.frozen.map { "$it|${vm.label(it).replace('|', ' ')}" })
        sb.block("hist", histLines())
        sb.block("vid", vids.map { "${it.first}|${it.second}|${it.third}" })
        sb.block("log", vm.logs.takeLast(12).map { it.raw })
        val bz = vm.busy
        if (bz != null && bz != shownBusy) { shownBusy = bz; sb.append("toast ").append(trn(bz).replace('\n', ' ')).append('\n') } else if (bz == null) shownBusy = null
        val m = vm.msg
        if (m != null && m != shownMsg) {
            shownMsg = m
            val bad = Regex("(?i)gagal|tidak |error|could not|not ").containsMatchIn(m)
            sb.append(if (bad) "toastbad " else "toast ").append(trn(m).replace('\n', ' ')).append('\n')
        } else if (m == null) shownMsg = null
        if (sb.isNotEmpty()) view.pushText(sb.toString())
    }

    private suspend fun reloadSlow() {
        try {
            vm.loadTweaks()
            fpMap = Hsin.framepacing()
            vm.mglru = Hsin.mglruStatus()
            vm.chargeInfo = Hsin.chargeStatus()
            vm.frozen = Hsin.freezeList()
            Hsin.health()?.let { vm.health = it; healthLoaded = true }
        } catch (_: Throwable) { }
        reloadFx(false)
        reloadVids()
    }

    private val iconOk = HashSet<String>()

    /** Tab Game duluan: daftar tersimpan + ikon langsung tampil, lalu disegarkan dari modul. */
    private suspend fun showGamesFirst() {
        if (vm.games.isEmpty()) {
            val (games, cached) = GameCache.decode(vm.prefs.gameCache)
            if (games.isNotEmpty()) { vm.games = games; fx = cached }
        }
        pushGames(); loadIcons()
        try {
            val now = Hsin.games()
            if (now.isNotEmpty()) vm.games = now
            pushGames(); loadIcons(); reloadFx(true); pushGames()
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Throwable) { }
    }

    private fun pushGames() {
        if (vm.games.isEmpty()) return
        val sb = StringBuilder()
        sb.block("games", gameLines())
        if (sb.isNotEmpty()) view.pushText(sb.toString())
    }

    /** Ikon asli tiap game yang terpasang. Yang belum terpasang dilewati: kartu memakai huruf tinta. */
    private suspend fun loadIcons() {
        val todo = vm.games.map { it.pkg }.filter { it !in iconOk && !view.hasGameIcon(it) }
        if (todo.isEmpty()) return
        for (pkg in todo) {
            val bmp = withContext(Dispatchers.Default) {
                try {
                    val d = ctx.packageManager.getApplicationIcon(pkg)
                    val sz = 192
                    val b = Bitmap.createBitmap(sz, sz, Bitmap.Config.ARGB_8888)
                    // Ikon adaptif digambar di kanvas 108dp dengan area terlihat 72dp di tengah. Kalau digambar apa adanya, gambar
                    // tampak kecil dengan pinggiran kosong; perluas batas 25% tiap sisi supaya area terlihat memenuhi kotak.
                    val pad = if (android.os.Build.VERSION.SDK_INT >= 26 && d is android.graphics.drawable.AdaptiveIconDrawable) sz / 4 else 0
                    d.setBounds(-pad, -pad, sz + pad, sz + pad)
                    val c = Canvas(b)
                    d.draw(c)
                    // sudut dibulatkan di sini: ikon adaptif mengisi kotak penuh, sudut tajamnya menyembul dari kartu
                    val outside = android.graphics.Path().apply {
                        fillType = android.graphics.Path.FillType.EVEN_ODD
                        addRect(0f, 0f, sz.toFloat(), sz.toFloat(), android.graphics.Path.Direction.CW)
                        addRoundRect(0f, 0f, sz.toFloat(), sz.toFloat(), sz * 0.22f, sz * 0.22f, android.graphics.Path.Direction.CW)
                    }
                    c.drawPath(outside, android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
                        xfermode = android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.CLEAR)
                    })
                    b
                } catch (e: Throwable) { android.util.Log.w("HSINICON", "ikon " + pkg + " gagal: " + e.javaClass.simpleName); null }
            } ?: continue
            iconOk.add(pkg)
            view.setGameIcon(pkg, bmp)
        }
    }

    private suspend fun reloadFx(force: Boolean) {
        loadIcons()
        val key = vm.games.joinToString(",") { it.pkg + ":" + it.profile }
        if (!force && key == fxKey) return
        fxKey = key
        // tiap bacaan = satu proses su; dibaca berbarengan supaya tidak antre per game
        val games = vm.games
        val m = coroutineScope {
            games.map { g ->
                async {
                    val gfx = async { Hsin.gamefx(g.pkg) }
                    val opt = async { Hsin.gameOpts(g.pkg) }
                    val render = async { Hsin.gameRender(g.pkg) }
                    g.pkg to ((gfx.await() + opt.await()) to render.await())
                }
            }.awaitAll().toMap()
        }
        fx = m
        if (games.isNotEmpty()) vm.prefs.gameCache = GameCache.encode(games, m)
    }

    private suspend fun reloadVids() {
        if (vm.modPath.isEmpty()) return
        val r = withContext(Dispatchers.IO) {
            Root.exec("D=/sdcard/Movies/HSIN; for f in \$(sh '${vm.modPath}/common/screenrec.sh' list 12); do case \"\$f\" in */*) ;; *) f=\"\$D/\$f\" ;; esac; echo \"\$f|\$(stat -c %s \"\$f\" 2>/dev/null)\"; done", 15_000L)
        }
        vids = r.out.lines().mapNotNull { l ->
            val p = l.trim().split('|')
            if (p.isNotEmpty() && p[0].endsWith(".mp4") && safe(p[0])) {
                val name = p[0].substringAfterLast('/').removePrefix("HSIN_").removeSuffix(".mp4")
                val pretty = Regex("(\\d{4})(\\d{2})(\\d{2})_(\\d{2})(\\d{2})(\\d{2})").find(name)?.let { m -> "${m.groupValues[3]}/${m.groupValues[2]} ${m.groupValues[4]}:${m.groupValues[5]}" } ?: name
                Triple(p[0], tx("Rekaman ", "Recording ") + pretty, String.format(java.util.Locale.US, "%.1f MB", (p.getOrNull(1)?.toLongOrNull() ?: 0L) / 1048576f))
            } else null
        }
    }

    private fun safe(f: String) = f.startsWith("/sdcard/Movies/HSIN/") && !f.contains("..") && f.none { it == '"' || it == '\'' || it == '$' || it == '`' || it == ';' || it == '|' }

    // ------------------------------------------------------------------ engine -> modul
    fun onCommands(text: String) {
        for (line in text.split('\n')) {
            if (line.isBlank()) continue
            val p = line.split('\t')
            try { handle(p[0], p.drop(1)) } catch (e: Throwable) { vm.toast("Gagal: " + (e.message ?: "kesalahan")) }
        }
    }

    private fun buzz() { UiState.buzz() }

    private fun handle(cmd: String, a: List<String>) {
        when (cmd) {
            "mode" -> vm.chooseMode(if (a.getOrNull(0) == "suhsin") "puncak" else "adapt")
            "game.launch" -> a.getOrNull(0)?.let { pkg ->
                vm.prefs.lastGame = pkg
                vm.launchGame(pkg)
            }
            "game.set" -> gameSet(a.getOrElse(0) { "" }, a.getOrElse(1) { "" }, a.getOrElse(2) { "" })
            "game.add" -> {
                val pkgs = a.getOrElse(0) { "" }.split(',').filter { it.isNotEmpty() }
                if (pkgs.isNotEmpty()) vm.addGames(pkgs, "adapt") { scope.launch { vm.games = Hsin.games(); reloadFx(true) } }
            }
            "game.remove" -> a.getOrNull(0)?.let { pkg -> vm.removeGame(pkg); scope.launch { delay(1500); vm.games = Hsin.games(); reloadFx(true) } }
            "game.scan" -> { vm.scanAdd(); scope.launch { delay(4000); vm.games = Hsin.games(); reloadFx(true) } }
            "apps.request" -> { vm.ensureApps(); scope.launch { vm.frozen = Hsin.freezeList() } }
            "dex" -> dex(a.getOrElse(0) { "speed-profile" }, a.getOrElse(1) { "" }.split(',').filter { it.isNotEmpty() })
            "freeze" -> freeze(a.getOrElse(0) { "" }.split(',').filter { it.isNotEmpty() }, a.getOrElse(1) { "" }.split(',').filter { it.isNotEmpty() })
            "feat" -> feat(a.getOrElse(0) { "" }, a.getOrElse(1) { "" })
            "rec.set" -> recSet(a.getOrElse(0) { "" }, a.getOrElse(1) { "" })
            "pref" -> pref(a.getOrElse(0) { "" }, a.getOrElse(1) { "" })
            "snd" -> SoundFx.play(vm.prefs, "i_" + a.getOrElse(0) { "tap" })
            "act" -> action(a.getOrElse(0) { "" })
            "sys" -> {
                val on = a.getOrElse(1) { "" } == "1"
                when (a.getOrElse(0) { "" }) {
                    "bootguard" -> vm.setBootGuard(on)
                    "autostart" -> vm.updateAutostart(on)
                }
            }
            "hist.del" -> {
                val list = vm.prefs.fpsSessions.sortedByDescending { it.epoch }.take(30)
                val i = a.getOrElse(0) { "" }.toIntOrNull() ?: -1
                if (i in list.indices) vm.prefs.fpsSessions = vm.prefs.fpsSessions.filter { it.epoch != list[i].epoch || it.pkg != list[i].pkg }
            }
            "vid.del" -> {
                val f = a.getOrElse(0) { "" }
                if (safe(f)) scope.launch {
                    val r = Root.exec("rm -f '$f'; am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d 'file://$f' >/dev/null 2>&1; [ ! -e '$f' ]", 8_000L)
                    vm.toast(if (r.code == 0) tx("Video dihapus", "Video deleted") else tx("Gagal menghapus video", "Could not delete the video"))
                    reloadVids()
                }
            }
            "vid.play" -> {
                val f = a.getOrElse(0) { "" }
                if (safe(f)) scope.launch {
                    val cmdLine = "p='$f'; [ -f \"\$p\" ] || exit 4; am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d \"file://\$p\" >/dev/null 2>&1; sleep 1; " +
                        "id=\$(content query --uri content://media/external/video/media --projection _id --where \"_data='\$p'\" 2>/dev/null | sed -n 's/.*_id=\\([0-9]*\\).*/\\1/p' | head -n 1); " +
                        "if [ -n \"\$id\" ]; then am start -a android.intent.action.VIEW -d content://media/external/video/media/\$id -t video/mp4 --grant-read-uri-permission >/dev/null 2>&1; " +
                        "else am start -a android.intent.action.VIEW -d \"file://\$p\" -t video/mp4 --grant-read-uri-permission >/dev/null 2>&1; fi"
                    val r = Root.exec(cmdLine, 15_000L)
                    if (r.code == 4) { vm.toast(tx("File video tidak ditemukan", "Video file not found")); reloadVids() }
                    else if (r.code != 0) vm.toast(tx("Tidak ada pemutar video yang bisa membukanya", "No video player could open it"))
                }
            }
        }
    }

    private fun gameSet(pkg: String, key: String, v: String) {
        if (pkg.isEmpty()) return
        when (key) {
            "mode" -> scope.launch {
                val cur = vm.games.firstOrNull { it.pkg == pkg }
                val r = Hsin.addGame(pkg, cur?.fps?.ifEmpty { null } ?: "30,60", if (v == "suhsin") "performance" else "adapt")
                if (!r.ok) vm.toast(r.out.lines().firstOrNull { it.isNotBlank() } ?: "Gagal")
                else {
                    // mesin Suhsin dijalankan modul lewat opsi OVD, bukan lewat profil
                    val o = Hsin.setGameOpt(pkg, "OVD", if (v == "suhsin") "on" else "off")
                    if (!o.ok) vm.toast(o.out.lines().firstOrNull { it.isNotBlank() } ?: "Gagal")
                }
                vm.games = Hsin.games()
                reloadFx(true)
            }
            "fps" -> vm.setGameFps(pkg, if (v == "off") "off" else v) { scope.launch { reloadFx(true) } }
            "res" -> scope.launch {
                val pct = v.toIntOrNull() ?: 100
                val r = Hsin.setGamefx(pkg, "downscale", dsValue(pct))
                if (!r.ok) vm.toast(r.out.lines().firstOrNull { it.isNotBlank() } ?: "Gagal")
                reloadFx(true)
            }
            "way" -> scope.launch {
                val r = Hsin.setGamefx(pkg, "screen", if (v == "screen") "on" else "off")
                if (!r.ok) vm.toast(r.out.lines().firstOrNull { it.isNotBlank() } ?: "Gagal")
                reloadFx(true)
            }
            "cpu" -> scope.launch {
                val r = Hsin.setGamefx(pkg, "cpu", v)
                if (!r.ok) vm.toast(r.out.lines().firstOrNull { it.isNotBlank() } ?: "Gagal")
                reloadFx(true)
            }
            "render" -> vm.setGameRender(pkg, v) { scope.launch { reloadFx(true) } }
        }
    }

    private fun dex(mode: String, pkgs: List<String>) {
        if (pkgs.isEmpty()) return
        SoundFx.play(vm.prefs, SoundFx.LONG)
        scope.launch {
            var ok = 0
            for ((i, p) in pkgs.withIndex()) {
                dexProgress = "${i + 1}/${pkgs.size}"
                if (Hsin.dexopt(p, mode)) ok++
            }
            dexProgress = ""
            vm.toast(tx("Optimasi selesai: $ok dari ${pkgs.size} app", "Optimization finished: $ok of ${pkgs.size} apps"))
        }
    }

    private fun freeze(on: List<String>, off: List<String>) {
        scope.launch {
            var last = ""
            for (p in on) last = Hsin.freezeOn(p)
            for (p in off) last = Hsin.freezeOff(p)
            vm.frozen = Hsin.freezeList()
            if (last.isNotEmpty()) vm.toast(last)
        }
    }

    private val twMap = mapOf(
        "night" to "display_night", "font" to "display_font_scale", "perf_cpuidle" to "perf_cpuidle", "perf_turbo" to "perf_turbo",
        "perf_trip" to "perf_trip", "tools_bypass" to "tools_bypass", "tools_dac" to "tools_dac", "tools_led" to "tools_led",
        "swap" to "vm_swappiness", "vfs" to "vm_vfs", "dirty" to "vm_dirty", "ra" to "io_readahead", "thermaloff" to "thermal_off",
    )

    private fun feat(key: String, v: String) {
        when (key) {
            "refresh" -> vm.updateRefreshHz(v)
            "memclean" -> vm.setMemclean(v == "1")
            "framepace" -> scope.launch { Hsin.setFramepacing(v == "1"); fpMap = Hsin.framepacing() }
            "mglru" -> vm.setMglru(v == "1")
            "charge" -> vm.setChargeLimit(v.toIntOrNull() ?: 100)
            "fpsrec" -> vm.prefs.flAutoLog = v == "1"
            else -> twMap[key]?.let { tk -> vm.setTweak(tk, if (v == "def") null else v) }
        }
    }

    private fun recSet(key: String, v: String) {
        vm.prefs.recEngine = 1
        val n = v.toIntOrNull() ?: 0
        when (key) {
            "res" -> ZRec.setI(ctx, ZRec.RES, n)
            "fps" -> ZRec.setI(ctx, ZRec.FPS, n)
            "br" -> ZRec.setI(ctx, ZRec.BR, n)
            "codec" -> ZRec.setI(ctx, ZRec.CODEC, n)
            "audio" -> { ZRec.setB(ctx, ZRec.MIC, n == 1 || n == 3); ZRec.setB(ctx, ZRec.INT, n >= 2) }
            "safe" -> ZRec.setB(ctx, ZRec.SAFE, v == "1")
            "cd" -> ZRec.setB(ctx, ZRec.CD, v == "1")
        }
    }

    private fun pref(key: String, v: String) {
        when (key) {
            "lang" -> UiState.setEn(vm.prefs, v == "EN")
            "theme" -> vm.prefs.sp.edit().putString("v6_theme", v).apply()
            "anim" -> UiState.setAnimMode(vm.prefs, if (v == "1") 1 else 2)
            "vib" -> UiState.setHaptics(vm.prefs, v == "1")
            "sound" -> { vm.prefs.soundOn = v == "1"; if (v == "1") SoundFx.play(vm.prefs, "i_on") }
            "svol" -> { vm.prefs.soundVol = v.toIntOrNull() ?: 70; SoundFx.play(vm.prefs, "i_tap") }
            "orb" -> { vm.prefs.flOrbSize = v.toIntOrNull() ?: 68; vm.flChanged() }
        }
    }

    private fun action(key: String) {
        when (key) {
            "ram" -> { busy.add("ram"); vm.cleanRam(); scope.launch { delay(4000); busy.remove("ram") } }
            "trim" -> { busy.add("trim"); vm.runTrim(); scope.launch { delay(6000); busy.remove("trim") } }
            "logexport" -> { busy.add("logexp"); vm.exportLog(); scope.launch { delay(3000); busy.remove("logexp") } }
            "restore" -> { busy.add("restore"); vm.restoreAll { busy.remove("restore"); scope.launch { reloadSlow() } } }
            "tweakreset" -> { busy.add("tweakreset"); vm.resetTweaks { busy.remove("tweakreset"); scope.launch { reloadSlow() } } }
            "bugreport" -> { busy.add("bugreport"); vm.makeBugreport { busy.remove("bugreport") } }
            "copylog" -> { busy.add("copylog"); vm.copyLog { busy.remove("copylog") } }
            "caps" -> scope.launch {
                busy.add("caps")
                val t = vm.tw.ifEmpty { Hsin.tweakList() }
                val has = t.filter { it.key.startsWith("HAS_") }.entries.sortedBy { it.key }
                capsText = if (has.isEmpty()) tx("Modul belum memberi data kemampuan.", "The module has not reported abilities yet.")
                else has.joinToString("|") { (if (it.value == "1") "✓ " else "✗ ") + it.key.removePrefix("HAS_").lowercase() }
                busy.remove("caps")
            }
        }
    }
}
