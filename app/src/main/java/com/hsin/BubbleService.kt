package com.hsin

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import android.widget.Toast
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Notifikasi ongoing (profil aktif) + SATU overlay floating (FloatingOverlay):
 * ringkas, penuh, merekam, dan bar tipis. Tidak ada bubble/HUD terpisah lagi.
 */
class BubbleService : Service() {
    companion object {
        const val CH = "hsin_mode"
        const val NID = 7
        const val ACT_SET = "com.hsin.SET_PROFILE"
        const val ACT_SHOW = "com.hsin.SHOW_BUBBLE"
        const val ACT_FPSLOG = "com.hsin.FPS_LOG"
        const val ACT_WHEEL = "com.hsin.TEST_WHEEL"
        const val ACT_SARAN = "com.hsin.SARAN"
        const val NID_SARAN = 8
        const val EXTRA_P = "profile"

        private const val WANT = "/data/adb/hsin/.bubble_want"

        /** Penanda untuk watchdog modul: "floating harus hidup". Dihapus saat pengguna mematikannya. */
        private fun mark(on: Boolean) {
            kotlin.concurrent.thread(isDaemon = true) {
                Root.execBlocking(if (on) "mkdir -p /data/adb/hsin; : > $WANT" else "rm -f $WANT", 8_000L)
            }
        }

        fun start(ctx: android.content.Context) {
            mark(true)
            ContextCompat.startForegroundService(ctx, Intent(ctx, BubbleService::class.java))
        }

        fun stop(ctx: android.content.Context) {
            mark(false)
            ctx.stopService(Intent(ctx, BubbleService::class.java))
        }
    }

    private lateinit var prefs: Prefs
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var floating: FloatingOverlay? = null
    private var profile = "none"
    // Pilihan terakhir ditahan sampai perintah selesai, supaya polling status tidak menimpanya dengan nilai lama
    @Volatile private var pendProf: String? = null
    @Volatile private var pendOvd: Boolean? = null
    @Volatile private var pendUntil = 0L
    private fun pendOn() = pendUntil > android.os.SystemClock.uptimeMillis()
    private fun effProfile(p: String) = if (pendOn()) pendProf ?: p else p
    private fun effOvd(o: Boolean) = if (pendOn()) pendOvd ?: o else o
    private fun pend(p: String?, o: Boolean?) { pendProf = p; pendOvd = o; pendUntil = android.os.SystemClock.uptimeMillis() + 20_000L }
    private fun pendClear() { pendUntil = 0L }
    private var tempC = 0f
    private var batt = -1
    private var gamePkg = ""
    private var hudPkg = ""
    private var recOn = false
    private var ovdOn = false
    private var fpsRetryFor = ""
    private var lastFps = 0
    private var flJob: Job? = null

    private val prefListener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == null) return@OnSharedPreferenceChangeListener
        if (key == "fl_always") {
            rebuild()
        } else if (key == "fl_start_thin") {
            flJob?.cancel()
            flJob = scope.launch { delay(100); floating?.applyStartMode() }
        } else if (key.startsWith("fl_") && key != "fl_x_p" && key != "fl_y_p" && key != "fl_x_l" && key != "fl_y_l") {
            // slider mengirim puluhan perubahan per detik: gabungkan jadi satu rebuild setelah 150 ms tenang
            flJob?.cancel()
            flJob = scope.launch { delay(150); floating?.rebuild() }
        } else if (key.startsWith("bubble_") && key != "bubble_x" && key != "bubble_y") {
            rebuild()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        floating?.onScreenChanged()
    }

    override fun onCreate() {
        super.onCreate()
        prefs = Prefs(this)
        UiState.initLang(prefs)
        createChannel()
        val n = buildNotification()
        if (Build.VERSION.SDK_INT >= 34) startForeground(NID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(NID, n)
        prefs.sp.registerOnSharedPreferenceChangeListener(prefListener)
        harden()
        // rekaman FPS kini hanya di dalam app: hapus sekali berkas CSV lama di Download supaya tidak memenuhi memori
        if (!prefs.sp.getBoolean("csv_cleaned", false)) {
            scope.launch {
                val r = Root.exec("rm -f /sdcard/Download/HSIN_fps_*.csv", 8_000L)
                if (r.code == 0) prefs.sp.edit().putBoolean("csv_cleaned", true).apply()
            }
        }
        screenOn = object : android.content.BroadcastReceiver() {
            override fun onReceive(c: android.content.Context?, i: Intent?) {
                // layar menyala / buka kunci: pasang floating lagi seketika, tanpa menunggu siklus 8 dtk
                rebuild()
            }
        }
        val flt = android.content.IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON); addAction(Intent.ACTION_USER_PRESENT)
        }
        ContextCompat.registerReceiver(this, screenOn, flt, ContextCompat.RECEIVER_NOT_EXPORTED)
        val f = FloatingOverlay(this, prefs)
        f.onProfile = { p -> setProfile(p) }
        f.onRec = { toggleRec() }
        f.onOvd = { on -> toggleOvd(on) }
        f.onShot = {
            // screencap lewat root: tanpa dialog izin, dan floating disembunyikan sebentar supaya tidak ikut terfoto
            scope.launch {
                floating?.setShotHidden(true)
                kotlinx.coroutines.delay(260)
                val ts = java.text.SimpleDateFormat("yyyyMMdd_HHmmss", java.util.Locale.US).format(java.util.Date())
                val r = Root.exec("mkdir -p /sdcard/Pictures/HSIN && screencap -p /sdcard/Pictures/HSIN/HSIN_$ts.png", 10_000L)
                floating?.setShotHidden(false)
                Toast.makeText(this@BubbleService, if (r.code == 0) "✓ " + trn("Screenshot tersimpan di Pictures/HSIN") else "ℹ " + trn("Gagal mengambil screenshot"), Toast.LENGTH_SHORT).show()
            }
        }
        f.onPause = {
            if (prefs.recEngine == 1 && com.hsin.zrec.ZRec.mode() >= 2) com.hsin.zrec.ZRec.pause(this)
            else Toast.makeText(this, "ℹ " + trn("Jeda hanya untuk mesin rekam Suara"), Toast.LENGTH_SHORT).show()
        }
        f.onTuneOpen = {
            scope.launch {
                val pkg = gamePkg.ifEmpty { hudPkg }.ifEmpty { prefs.lastGame }
                val gx = if (pkg.isNotEmpty()) Hsin.gamefx(pkg) else emptyMap()
                val tw = Hsin.tweakList()
                val fp = Hsin.framepacing()
                floating?.setTuneState(
                    gx["cpu"]?.toIntOrNull() ?: 100, gx["gpucap"]?.toIntOrNull() ?: 100,
                    tw["perf_cpuidle"]?.let { it == "1" }, tw["perf_turbo"]?.let { it == "1" },
                    if (fp.isEmpty()) null else fp["framepacing"] == "true",
                )
            }
        }
        f.onTune = { key, v ->
            scope.launch {
                val pkg = gamePkg.ifEmpty { hudPkg }.ifEmpty { prefs.lastGame }
                val r = when (key) {
                    "cpu", "gpu" -> if (pkg.isEmpty()) Root.Res(1, "ERROR") else Hsin.gamefxLive(pkg, key, v.toIntOrNull() ?: 100)
                    "idle" -> Hsin.tweakSet("perf_cpuidle", v)
                    "turbo" -> Hsin.tweakSet("perf_turbo", v)
                    "fp" -> Hsin.setFramepacing(v == "1")
                    else -> Root.Res(1, "ERROR")
                }
                if (!r.ok) Toast.makeText(this@BubbleService, "ℹ " + trn("Gagal mengatur (game harus sedang jalan)"), Toast.LENGTH_SHORT).show()
            }
        }
        f.onRam = {
            SoundFx.play(prefs, "clean")
            scope.launch {
                val r = Root.exec("am kill-all", 8_000L)
                Toast.makeText(this@BubbleService, if (r.code == 0) "✓ " + trn("RAM dibersihkan (app latar belakang)") else "ℹ " + trn("Gagal membersihkan RAM"), Toast.LENGTH_SHORT).show()
            }
        }
        f.onDnd = {
            scope.launch {
                val cur = try { Hsin.flags()["GAME_DND_ON"] == true } catch (_: Exception) { false }
                Hsin.setFlag("GAME_DND_ON", !cur)
                floating?.setDnd(!cur)
                Toast.makeText(this@BubbleService, if (!cur) "✓ " + trn("Jangan ganggu aktif saat game") else "ℹ " + trn("Jangan ganggu dimatikan"), Toast.LENGTH_SHORT).show()
            }
        }
        f.onSession = { st0 ->
            scope.launch {
                // profil yang dicatat = yang tertinggi antara profil aktif dan profil yang diatur untuk game itu
                // (profil aktif tetap "daily" selama game di ROM ini, padahal game memakai profil per-game)
                val rank = { p: String -> when (p) { "battery" -> 1; "balanced" -> 2; "performance" -> 3; else -> 0 } }
                val gp = try { Hsin.games().firstOrNull { it.pkg == st0.pkg }?.profile.orEmpty() } catch (_: Exception) { "" }
                val st = if (rank(gp) > rank(st0.profile)) st0.copy(profile = gp) else st0
                prefs.fpsSessions = listOf(st) + prefs.fpsSessions
                val mode = if (st.ovdPct >= 50) "Suhsin" else profileLabel(st.profile)
                Toast.makeText(this@BubbleService, tx("Sesi selesai ($mode): rata-rata ${st.avg} FPS, 1% terendah ${st.low1} FPS", "Session finished ($mode): average ${st.avg} FPS, 1% low ${st.low1} FPS"), Toast.LENGTH_LONG).show()
            }
        }
        f.onThermal = { on ->
            scope.launch {
                val has = try { Hsin.tweakList()["HAS_THERMALOFF"] } catch (_: Exception) { null }
                if (has == "0") {
                    floating?.setThermal(false)
                    Toast.makeText(this@BubbleService, "ℹ " + trn("HP ini tidak mendukung mematikan thermal"), Toast.LENGTH_LONG).show()
                } else {
                    val r = Hsin.tweakSet("thermal_off", if (on) "1" else "0")
                    val now = try { Hsin.tweakList()["thermal_off"] == "1" } catch (_: Exception) { on && r.ok }
                    floating?.setThermal(now)
                    Toast.makeText(this@BubbleService, if (!r.ok) "ℹ " + trn("Gagal mengubah thermal") else if (now) "✓ " + trn("Thermal dimatikan, awasi suhu HP") else "✓ " + trn("Thermal dikembalikan"), Toast.LENGTH_SHORT).show()
                }
            }
        }
        f.onHidden = { floating?.detach() }
        floating = f
        scope.launch { try { f.setDnd(Hsin.flags()["GAME_DND_ON"] == true) } catch (_: Exception) { } }
        scope.launch { try { f.setThermal(Hsin.tweakList()["thermal_off"] == "1") } catch (_: Exception) { } }
        rebuild()
        // status rekam mesin Suara: cek tiap detik supaya timer dan tombol floating ikut
        scope.launch {
            while (isActive) {
                if (prefs.recEngine == 1) {
                    val on = com.hsin.zrec.ZRec.mode() >= 2
                    if (on != recOn) { recOn = on; floating?.setProfileState(profile, recOn); updateNotification() }
                }
                // game terbuka tapi FPS tidak terbaca ±15 dtk: coba cari sumber lain sekali per game
                if (gamePkg.isNotEmpty() && (floating?.noFpsTicks ?: 0) > 15 && fpsRetryFor != gamePkg) {
                    fpsRetryFor = gamePkg
                    val g = gamePkg
                    launch {
                        try { Hsin.fpsDiag(g) } catch (_: Exception) { }
                        Toast.makeText(this@BubbleService, "ℹ " + trn("FPS belum terbaca, HSIN mencoba sumber lain"), Toast.LENGTH_LONG).show()
                    }
                }
                if (gamePkg.isEmpty()) fpsRetryFor = ""
                delay(1000)
            }
        }
        scope.launch {
            var tick = 0
            while (isActive) {
                val pm = getSystemService(POWER_SERVICE) as android.os.PowerManager
                if (!pm.isInteractive) {
                    // layar mati: tidak perlu memanggil su; cukup segarkan notifikasi dari baterai sistem
                    // hentikan aliran HUD (proses su + dumpsys) selama layar mati
                    floating?.detach()
                    readBattery(); updateNotification()
                    var w = 0
                    while (isActive && !pm.isInteractive && w < 15) { delay(2000); w++ }
                    continue
                }
                // Status modul (satu proses su) tiap 4 putaran = 8 dtk; notifikasi sendiri
                // disegarkan tiap 2 dtk dari data lokal, jadi angkanya tidak terasa telat.
                tick++
                val s = if (tick % 4 == 1) Hsin.status(6_000L) else null
                if (s == null) {
                    // status gagal/lambat: floating tetap dipastikan ada (jangan hilang menunggu su)
                    if (orbAllowed()) floating?.setGame("auto")
                }
                if (s != null) {
                    profile = effProfile(s.profile)
                    tempC = s.tempC
                    batt = s.batt
                    gamePkg = s.gamePkg
                    adaptNow = s.adaptNow
                    maybeSaran(s)
                    val aLoad = if (effOvd(s.ovd)) -1 else adaptNow.split("|").getOrNull(1)?.toIntOrNull() ?: -1
                    if (android.os.SystemClock.uptimeMillis() < testUntil) { /* uji roda dari Alat: jangan ditimpa modul */ }
                    else if (aLoad != lastAdaptLoad) {
                        val first = lastAdaptLoad == -2
                        val prevLoad = lastAdaptLoad
                        lastAdaptLoad = aLoad
                        floating?.setAdaptLoad(aLoad)
                        if (!first && aLoad >= 0) SoundFx.play(prefs, (if (aLoad < prevLoad) "adaptdn" else "adapt") + aLoad)
                    }
                    ovdOn = effOvd(s.ovd)
                    if (gamePkg.isNotEmpty()) prefs.lastGame = gamePkg
                    hudPkg = s.hudPkg.ifEmpty { s.gamePkg }
                    recOn = s.rec || (prefs.recEngine == 1 && com.hsin.zrec.ZRec.mode() >= 2)
                    floating?.setOvd(effOvd(s.ovd), s.ovdLevel, s.hudPkg.isNotEmpty() || s.gamePkg.isNotEmpty())
                    floating?.setSession(if (prefs.flAutoLog) s.gamePkg else "")
                    floating?.setGameName(gameLabel(hudPkg.ifEmpty { prefs.lastGame }))
                    floating?.setProfileState(profile, recOn)
                    if (!orbAllowed()) {
                        floating?.detach()
                    } else {
                        floating?.attach()
                        floating?.setGame("auto")
                    }
                }
                // Lantai FPS dari modul (.fps_rescue): hanya saat game, satu toast per kejadian (epoch sama tidak diulang).
                if (gamePkg.isNotEmpty() && s != null) {   // dari status (8 dtk), tanpa su terpisah
                    val rp = s.fpsRescue.split("|")
                    val ep = rp.getOrNull(0)?.trim()?.toLongOrNull() ?: 0L
                    if (ep > 0L && ep != prefs.rescueEpoch) {
                        prefs.rescueEpoch = ep
                        val why = rp.getOrNull(3)?.trim().orEmpty().ifEmpty { tx("tak jelas", "unclear") }
                        val act = rp.getOrNull(2)?.trim().orEmpty().ifEmpty { "-" }
                        if (prefs.rescueToast) Toast.makeText(this@BubbleService, tx("FPS sempat di bawah 20 (penyebab: $why). Aksi: $act", "FPS dropped below 20 (cause: $why). Action: $act"), Toast.LENGTH_LONG).show()
                    }
                }
                // baterai/suhu selalu dari sistem (tanpa su) supaya notifikasi tidak basi walau status gagal/lambat
                readBattery()
                updateNotification()
                delay(2000L)
            }
        }
    }

    private var screenOn: android.content.BroadcastReceiver? = null

    /** Orb selalu tampil bila "Floating selalu tampil" aktif (bawaan); bila mati, hanya saat game berjalan atau merekam FPS. */
    private fun orbAllowed(): Boolean =
        !(prefs.bubbleHidden || (!prefs.bubbleOn && !prefs.hudOn) || !Settings.canDrawOverlays(this)) &&
            (prefs.flAlways || gamePkg.isNotEmpty() || FpsLog.on || recOn)

    /** Minta sistem jangan membekukan/membunuh service ini: whitelist hemat daya, bucket aktif, oom. Butuh root, gagal diam-diam. */
    private fun harden() {
        val pkg = packageName
        scope.launch {
            Root.exec(
                "dumpsys deviceidle whitelist +$pkg >/dev/null 2>&1; " +
                    "cmd appops set $pkg RUN_ANY_IN_BACKGROUND allow >/dev/null 2>&1; " +
                    "cmd appops set $pkg RUN_IN_BACKGROUND allow >/dev/null 2>&1; " +
                    "am set-standby-bucket $pkg active >/dev/null 2>&1; true",
                10_000L,
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACT_SET -> intent.getStringExtra(EXTRA_P)?.let {
                if (it == "puncak") {
                    if (gamePkg.isEmpty() && hudPkg.isEmpty()) Toast.makeText(this, tx("Buka game dulu untuk mode Suhsin", "Open a game first for Suhsin mode"), Toast.LENGTH_SHORT).show()
                    else toggleOvd(!ovdOn)
                } else setProfile(it)
            }
            ACT_SARAN -> {
                val pk = intent.getStringExtra("pkg").orEmpty()
                val nv = intent.getStringExtra("nilai").orEmpty()
                val pakai = intent.getBooleanExtra("pakai", false)
                (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).cancel(NID_SARAN)
                if (pk.isNotEmpty()) scope.launch {
                    Hsin.saranDone(pk, nv, pakai)
                    if (pakai) Toast.makeText(this@BubbleService, trn("Resolusi disimpan. Aktif setelah game dibuka ulang."), Toast.LENGTH_LONG).show()
                }
            }
            ACT_WHEEL -> {
                val n = intent.getIntExtra("load", 0)
                testUntil = android.os.SystemClock.uptimeMillis() + 15000L
                floating?.testLoad(n)
                if (n >= 0) SoundFx.play(prefs, "adapt$n")
            }
            ACT_FPSLOG -> { /* rekam FPS manual dihapus: data sesi otomatis tersimpan di app */ }
            ACT_SHOW -> {
                prefs.bubbleHidden = false
                rebuild()
                floating?.setGame("auto")
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        prefs.sp.unregisterOnSharedPreferenceChangeListener(prefListener)
        try { screenOn?.let { unregisterReceiver(it) } } catch (_: Exception) {}
        floating?.release()
        floating = null
        scope.cancel()
        super.onDestroy()
    }

    private fun rebuild() {
        updateNotification()
        if (!orbAllowed()) {
            floating?.detach()
            return
        }
        floating?.setProfileState(profile, recOn)
        floating?.attach()
        floating?.setGame("auto")
    }

    // ---------- profil ----------
    private fun setProfile(p: String) {
        if (p !in PROFILE_KEYS && p != "adapt") return
        val oldP = profile
        profile = p
        pend(p, null)
        SoundFx.play(prefs, p)
        floating?.setProfileState(p, recOn)
        updateNotification()
        scope.launch {
            val r = Hsin.setProfile(p)
            if (!r.ok) { profile = oldP; floating?.setProfileState(oldP, recOn) }
            pendClear()
            Toast.makeText(
                this@BubbleService,
                if (r.ok) "Mode ${profileLabel(p)}" else tx("Gagal ganti mode", "Could not change mode"),
                Toast.LENGTH_SHORT,
            ).show()
            Hsin.status()?.let {
                profile = it.profile
                tempC = it.tempC
                batt = it.batt
                gamePkg = it.gamePkg
            }
            floating?.setProfileState(profile, recOn)
            updateNotification()
        }
    }

    // ---------- rekam ----------
    private val labelCache = HashMap<String, String>()
    private fun gameLabel(pkg: String): String {
        if (pkg.isEmpty()) return ""
        return labelCache.getOrPut(pkg) {
            try { packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString() } catch (_: Throwable) { pkg.substringAfterLast('.') }
        }
    }

    private fun toggleOvd(on: Boolean) {
        SoundFx.play(prefs, if (on) "boost" else "boostoff")
        pend(null, on)
        ovdOn = on
        floating?.setOvd(on, "", hudPkg.isNotEmpty() || gamePkg.isNotEmpty())
        scope.launch {
            val r = if (on) Hsin.ovdStart() else Hsin.ovdStop()
            pendClear()
            if (on && !r.ok) {
                val msg = r.out.lines().firstOrNull { it.startsWith("ERROR") }?.removePrefix("ERROR:")?.trim() ?: tx("Suhsin gagal", "Suhsin failed")
                Toast.makeText(this@BubbleService, trn(msg), Toast.LENGTH_LONG).show()
            }
            Hsin.status()?.let { ovdOn = it.ovd; floating?.setOvd(it.ovd, it.ovdLevel, it.hudPkg.isNotEmpty() || it.gamePkg.isNotEmpty()); updateNotification() }
        }
    }

    private fun toggleRec() {
        if (prefs.recEngine == 1) {
            // mesin Suara (MediaProjection): mulai lewat dialog izin sistem, berhenti lewat layanan
            val m = com.hsin.zrec.ZRec.mode()
            if (m == 0) { com.hsin.zrec.ZRec.start(this); SoundFx.play(prefs, "i_rec_on") } else if (m >= 2) { com.hsin.zrec.ZRec.stop(this); SoundFx.play(prefs, "i_rec_off") }
            return
        }
        val start = !recOn
        scope.launch {
            val r = if (start) Hsin.recStart() else Hsin.recStop()
            if (!r.ok) Toast.makeText(this@BubbleService, trn("Gagal mengakses rekaman"), Toast.LENGTH_SHORT).show()
            Hsin.status()?.let {
                recOn = it.rec
                profile = effProfile(it.profile)
            }
            floating?.setProfileState(profile, recOn)
            updateNotification()
            if (r.ok && recOn == start) SoundFx.play(prefs, if (recOn) "i_rec_on" else "i_rec_off")
        }
    }

    // ---------- notifikasi ----------
    private fun createChannel() {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        try { nm.deleteNotificationChannel("alpha_profile") } catch (_: Exception) {}
        val ch = NotificationChannel(CH, "HSIN", NotificationManager.IMPORTANCE_LOW)
        ch.setShowBadge(false)
        ch.setSound(null, null)
        ch.enableVibration(false)
        nm.createNotificationChannel(ch)
    }

    @Volatile private var adaptNow = ""
    private var lastAdaptLoad = -2
    @Volatile private var testUntil = 0L

    private fun modeNow(): String = if (ovdOn) "Suhsin" else profileLabel(profile)

    private fun buildNotification(): Notification {
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val hidden = prefs.bubbleHidden
        val content: PendingIntent = if (hidden) {
            PendingIntent.getService(this, 90, Intent(this, BubbleService::class.java).setAction(ACT_SHOW), flags)
        } else {
            PendingIntent.getActivity(
                this, 91,
                (packageManager.getLaunchIntentForPackage(packageName) ?: Intent(this, MainActivity::class.java)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                flags,
            )
        }
        val gameName = if (gamePkg.isNotEmpty()) {
            try { packageManager.getApplicationLabel(packageManager.getApplicationInfo(gamePkg, 0)).toString() } catch (_: Exception) { gamePkg }
        } else ""
        lastFps = floating?.lastFps ?: 0
        val text = buildString {
            val ap = adaptNow.split("|")
            val adPkg = ap.getOrNull(0).orEmpty()
            if (!ovdOn && adPkg.isNotEmpty()) {
                val an = try { packageManager.getApplicationLabel(packageManager.getApplicationInfo(adPkg, 0)).toString() } catch (_: Exception) { adPkg }
                append(tx("Hsin menyesuaikan: ", "Hsin adapting: ")).append(an).append(tx(" · beban ", " · load ")).append(ap.getOrNull(1).orEmpty())
            } else if (gameName.isNotEmpty()) append(gameName) else append(tx("Siaga", "Standby"))
        }
        val b = NotificationCompat.Builder(this, CH)
            .setSmallIcon(R.drawable.ic_stat_wheel)
            .setContentTitle("HSIN · ${tx("Mode", "Mode")} ${modeNow()}")
            .setContentText(if (hidden) tx("Orb disembunyikan · ketuk untuk memunculkan", "Orb hidden · tap to show") else text)
            .setContentIntent(content)
            .setOngoing(true)
            .setShowWhen(false)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
        val keys = listOf("adapt", "puncak")
        val labels = listOf("Hsin", "Suhsin")
        keys.forEachIndexed { i, k ->
            val active = if (k == "puncak") ovdOn else !ovdOn
            val pi = PendingIntent.getService(
                this, 100 + i,
                Intent(this, BubbleService::class.java).setAction(ACT_SET).putExtra(EXTRA_P, k),
                flags,
            )
            b.addAction(0, (if (active) "● " else "") + labels[i], pi)
        }
        return b.build()
    }

    private fun readBattery() {
        try {
            val i = registerReceiver(null, android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED)) ?: return
            val lv = i.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, -1)
            val sc = i.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, 100)
            if (lv >= 0 && sc > 0) batt = lv * 100 / sc
            val t = i.getIntExtra(android.os.BatteryManager.EXTRA_TEMPERATURE, -1)
            if (t > 0) tempC = t / 10f
        } catch (_: Exception) {}
    }

    private var saranShown = ""

    /** Satu notifikasi saran per game per nilai; tidak di baterai rendah atau saat Suhsin. */
    private fun maybeSaran(s: Status) {
        if (s.saranNilai.isEmpty() || s.saranPkg.isEmpty() || s.gamePkg != s.saranPkg) return
        if (s.batt in 0..14 || s.ovd) return
        val key = s.saranPkg + "|" + s.saranNilai
        if (key == saranShown) return
        saranShown = key
        val pct = Math.round((s.saranNilai.toDoubleOrNull() ?: return) * 100).toInt()
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        fun act(code: Int, pakai: Boolean) = PendingIntent.getService(
            this, code,
            Intent(this, BubbleService::class.java).setAction(ACT_SARAN)
                .putExtra("pkg", s.saranPkg).putExtra("nilai", s.saranNilai).putExtra("pakai", pakai),
            flags,
        )
        val why = s.saranWhy.replaceFirstChar { it.uppercase() }
        val n = NotificationCompat.Builder(this, CH)
            .setSmallIcon(R.drawable.ic_stat_wheel)
            .setContentTitle(tx("Saran: resolusi $pct%", "Suggestion: resolution $pct%"))
            .setContentText(tx("$why. Aktif setelah game dibuka ulang.", "$why. Applies after the game is reopened."))
            .setStyle(NotificationCompat.BigTextStyle().bigText(tx("$why. Aktif setelah game dibuka ulang.", "$why. Applies after the game is reopened.")))
            .setAutoCancel(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(0, tx("Pakai $pct%", "Use $pct%"), act(210, true))
            .addAction(0, tx("Tetap", "Keep"), act(211, false))
            .build()
        (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).notify(NID_SARAN, n)
    }

    private var notifSig = ""

    private fun updateNotification() {
        // Isi notifikasi hanya bergantung pada nilai ini; kalau sama, tidak perlu notify().
        // FPS sengaja tidak ikut: tidak tampil di notifikasi, jadi tiap perubahan FPS dulu membangun ulang notifikasi sia-sia.
        // (dulu dipanggil tiap 2 dtk walau angkanya tidak berubah).
        val sig = "${modeNow()}|$gamePkg|$adaptNow|${prefs.bubbleHidden}|$batt|${tempC.toInt()}|${UiState.en}"
        if (sig == notifSig) return
        notifSig = sig
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NID, buildNotification())
    }
}
