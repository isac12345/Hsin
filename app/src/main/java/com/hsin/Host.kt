package com.hsin

import android.Manifest
import android.app.AlertDialog
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.runtime.snapshotFlow
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch

/** Satu-satunya layar app: seluruh isinya digambar mesin C++ (lihat NativeUi.kt dan UiBackend.kt). */
class MainActivity : ComponentActivity() {
    private val vm: AppViewModel by viewModels()
    private lateinit var glView: GlView
    private lateinit var backend: UiBackend

    private val notifPerm = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        openOverlaySettingsIfNeeded()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Di varian Slint, activity ini tidak punya ikon tapi masih bisa dibuka lewat perintah (am start): alihkan ke layar utama.
        val launcher = packageManager.getLaunchIntentForPackage(packageName)?.component
        if (launcher != null && launcher.className != javaClass.name) {
            startActivity(Intent(intent).setComponent(launcher))
            finish()
            return
        }
        WindowCompat.setDecorFitsSystemWindows(window, false)
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        try { window.attributes = window.attributes.also { it.preferredRefreshRate = 60f } } catch (_: Throwable) { }
        if (Build.VERSION.SDK_INT >= 28) {
            window.attributes = window.attributes.also { it.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES }
        }
        UiState.init(vm.prefs)

        glView = GlView(this) { text -> backend.onCommands(text) }
        backend = UiBackend(applicationContext, lifecycleScope, vm, glView)
        UiState.view = glView
        setContentView(glView)
        glView.setDarkMode(isDark())
        Thread { glView.loadImages(assets) }.start()

        val c = WindowCompat.getInsetsController(window, window.decorView)
        c.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        c.hide(WindowInsetsCompat.Type.systemBars())

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (!glView.handleBack()) moveTaskToBack(true)
            }
        })

        lifecycleScope.launch { snapshotFlow { vm.dialog }.collect { d -> if (d != null) { vm.dialog = null; showDialog(d) } } }
        lifecycleScope.launch {
            snapshotFlow { vm.askOverlay }.collect { ask ->
                if (ask) {
                    vm.askOverlay = false
                    startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                }
            }
        }

        backend.start()
        handleLaunchIntent(intent)
        if (!vm.prefs.permAsked) {
            vm.prefs.permAsked = true
            vm.dialog = Dlg.Confirm(
                title = tx("Izin aplikasi", "App permissions"),
                text = tx(
                    "HSIN butuh izin notifikasi (profil aktif) dan tampil di atas app lain (bubble). Keduanya boleh dilewati, fitur lain tetap jalan.",
                    "HSIN needs notification access (active profile) and display over other apps (floating panel). Both can be skipped, other features keep working.",
                ),
                okLabel = tx("Berikan", "Allow"),
            ) { requestPerms() }
        }
    }

    private fun isDark(): Boolean =
        (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        glView.setDarkMode(isDark())
    }

    private fun showDialog(d: Dlg) = showHsinDialog(this, d)

    override fun dispatchTouchEvent(ev: android.view.MotionEvent): Boolean {
        UiState.lastTouch = android.os.SystemClock.uptimeMillis()
        UiState.touchTick = (UiState.lastTouch and 0x3fffffff).toInt()
        return super.dispatchTouchEvent(ev)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleLaunchIntent(intent)
    }

    /** Tile "Game terakhir" membuka app dengan paket game: langsung luncurkan game itu. */
    private fun handleLaunchIntent(i: Intent?) {
        val pkg = i?.getStringExtra("ritual").orEmpty()
        if (pkg.isNotEmpty()) {
            i?.removeExtra("ritual")
            vm.prefs.lastGame = pkg
            UiState.buzz()
            vm.launchGame(pkg)
        }
    }

    private fun requestPerms() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            notifPerm.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            openOverlaySettingsIfNeeded()
        }
    }

    private fun openOverlaySettingsIfNeeded() {
        if (!Settings.canDrawOverlays(this)) {
            startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
        }
    }

    override fun onStart() {
        super.onStart()
        vm.visible = true
    }

    override fun onResume() {
        super.onResume()
        glView.onResume()
    }

    override fun onPause() {
        glView.onPause()
        super.onPause()
    }

    override fun onStop() {
        vm.visible = false
        super.onStop()
    }
}

/** Dialog konfirmasi/info dari AppViewModel; dipakai MainActivity dan SlintActivity. */
internal fun showHsinDialog(ctx: android.content.Context, d: Dlg) {
    when (d) {
        is Dlg.Confirm -> {
            var checked = d.checkDefault
            val b = AlertDialog.Builder(ctx)
            val cl = d.checkLabel
            if (cl != null) {
                b.setTitle(d.title + "\n" + d.text)
                b.setMultiChoiceItems(arrayOf<CharSequence>(cl), booleanArrayOf(d.checkDefault)) { _, _, on -> checked = on }
            } else {
                b.setTitle(d.title).setMessage(d.text)
            }
            b.setPositiveButton(d.okLabel) { _, _ -> d.onOk(checked) }
            b.setNegativeButton(tx("Batal", "Cancel"), null)
            b.show()
        }
        is Dlg.Info -> {
            val b = AlertDialog.Builder(ctx).setTitle(d.title).setMessage(d.text)
            b.setNegativeButton(tx("Tutup", "Close"), null)
            val act = d.action
            if (d.actionLabel != null && act != null) b.setPositiveButton(d.actionLabel) { _, _ -> act.invoke() }
            b.show()
        }
    }
}
