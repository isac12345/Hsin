package com.hsin

import android.Manifest
import android.app.NativeActivity
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Log
import androidx.compose.runtime.snapshotFlow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Satu AppViewModel untuk seluruh proses: NativeActivity bukan ViewModelStoreOwner, jadi dipegang di sini. */
private object VmHolder {
    private var v: AppViewModel? = null
    @Synchronized fun get(a: android.app.Application): AppViewModel {
        var x = v
        if (x == null) { x = AppViewModel(a); v = x }
        return x
    }
}

/**
 * Layar Slint (Rust) untuk app HSIN. Varian uji: hanya ada di build type "slint", di samping MainActivity (mesin C++).
 * Logika modul/AppViewModel/UiBackend sama persis dengan MainActivity; yang berbeda hanya siapa yang menggambar.
 */
class SlintActivity : NativeActivity() {
    companion object { const val TAG = "HSINUI" }

    private lateinit var vm: AppViewModel
    private lateinit var backend: UiBackend
    private var scope: CoroutineScope? = null

    private fun hideBars() {
        androidx.core.view.WindowInsetsControllerCompat(window, window.decorView).hide(androidx.core.view.WindowInsetsCompat.Type.systemBars())
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideBars()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // sama seperti UI C++ (Host.kt): layar penuh sampai ke bawah poni. Tanpa ini ada pita hitam ±40 dp di sisi poni
        // dan inset dihitung dua kali (jendela menyusut + safe-area), sehingga isi jadi sempit dan tumpang-tindih.
        androidx.core.view.WindowCompat.setDecorFitsSystemWindows(window, false)
        requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        if (android.os.Build.VERSION.SDK_INT >= 28) {
            window.attributes = window.attributes.also { it.layoutInDisplayCutoutMode = android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES }
        }
        androidx.core.view.WindowInsetsControllerCompat(window, window.decorView).also {
            it.systemBarsBehavior = androidx.core.view.WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            it.hide(androidx.core.view.WindowInsetsCompat.Type.systemBars())
        }
        // bar sistem sempat muncul saat menggulir (swipe dari tepi): sembunyikan lagi tiap fokus kembali
        window.decorView.setOnSystemUiVisibilityChangeListener { hideBars() }
        Log.i(TAG, "onCreate pid=" + android.os.Process.myPid() + " ulang=" + (savedInstanceState != null))
        vm = VmHolder.get(application)
        UiState.init(vm.prefs)
        val sc = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        scope = sc
        backend = UiBackend(applicationContext, sc, vm, SlintSink)
        SlintSink.setDark(isDark())

        // perintah dari layar Slint -> UiBackend (thread utama)
        sc.launch {
            while (isActive) {
                vm.gate.awaitOpen()   // C2: tidak polling di latar
                runCommands()
                delay(50)
            }
        }
        sc.launch { snapshotFlow { vm.dialog }.collect { d -> if (d != null) { vm.dialog = null; showHsinDialog(this@SlintActivity, d) } } }
        sc.launch {
            snapshotFlow { vm.askOverlay }.collect { ask ->
                if (ask) {
                    vm.askOverlay = false
                    startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                }
            }
        }

        backend.start()
        handleLaunchIntent(intent)
        // Layar izin: pertama kali, atau selama izin tampil di atas app lain belum ada.
        // Izin notifikasi yang belum diberikan juga ditanyakan (sekali; "Nanti saja" tidak memunculkannya lagi).
        val notifMissing = Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED
        UiState.permGate = !Settings.canDrawOverlays(this) ||
            (!vm.prefs.sp.getBoolean("perm_asked_v2", false) && (!vm.prefs.permAsked || notifMissing))
        if (UiState.permGate) checkRoot()
    }

    private fun checkRoot() {
        scope?.launch { UiState.permRoot = Root.hasRoot() }
    }

    private fun askPermission(key: String) {
        when (key) {
            "root" -> checkRoot()
            "overlay" -> openOverlaySettingsIfNeeded()
            "notif" -> if (Build.VERSION.SDK_INT >= 33) askRuntime(Manifest.permission.POST_NOTIFICATIONS)
            "mic" -> askRuntime(Manifest.permission.RECORD_AUDIO)
            "done" -> { vm.prefs.permAsked = true; vm.prefs.sp.edit().putBoolean("perm_asked_v2", true).apply(); UiState.permGate = false }
        }
    }

    /** Dialog Android; kalau sudah pernah ditolak permanen (tidak muncul lagi), buka halaman info app. */
    private fun askRuntime(perm: String) {
        val asked = "asked_$perm"
        if (vm.prefs.sp.getBoolean(asked, false) && !shouldShowRequestPermissionRationale(perm)) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
        } else {
            vm.prefs.sp.edit().putBoolean(asked, true).apply()
            requestPermissions(arrayOf(perm), 7)
        }
    }

    private fun isDark(): Boolean =
        (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        SlintSink.setDark(isDark())
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleLaunchIntent(intent)
    }

    private fun handleLaunchIntent(i: Intent?) {
        val pkg = i?.getStringExtra("ritual").orEmpty()
        if (pkg.isNotEmpty()) {
            i?.removeExtra("ritual")
            vm.prefs.lastGame = pkg
            UiState.buzz()
            vm.launchGame(pkg)
        }
    }

    private fun openOverlaySettingsIfNeeded() {
        if (!Settings.canDrawOverlays(this)) {
            startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
        }
    }

    private fun runCommands() {
        val s = SlintBridge.pollCmds()
        if (s.isNullOrEmpty()) return
        Log.i(TAG, "perintah dari layar: " + s.replace('\t', ' ').replace("\n", " | "))
        val lines = s.split('\n')
        if (lines.any { it == "back" }) moveTaskToBack(true)
        for (l in lines) if (l.startsWith("perm\t")) askPermission(l.substringAfter('\t'))
        val rest = lines.filter { it != "back" && !it.startsWith("perm\t") }.joinToString("\n")
        if (rest.isNotEmpty()) backend.onCommands(rest)
    }

    override fun onStart() {
        super.onStart()
        vm.visible = true
        SlintBridge.setVisible(true)
    }

    override fun onStop() {
        runCommands()   // perintah yang sudah menunggu (mis. luncurkan game) jangan tertahan sampai app dibuka lagi
        vm.visible = false
        SlintBridge.setVisible(false)
        super.onStop()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        // Rust menutup lembar yang terbuka; bila tidak ada, ia mengirim perintah "back" dan app pindah ke belakang
        SlintBridge.push("back\n")
    }

    override fun onDestroy() {
        Log.i(TAG, "onDestroy selesai=$isFinishing")
        scope?.cancel()
        super.onDestroy()
    }
}
