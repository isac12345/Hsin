package com.hsin.spike

import android.Manifest
import android.app.NativeActivity
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.Log

/** Activity Kotlin biasa (turunan NativeActivity): Slint berjalan di dalamnya lewat libhsin_spike.so. */
class SpikeActivity : NativeActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        Log.i(TAG, "onCreate, savedState=${savedInstanceState != null}, pid=${android.os.Process.myPid()}")
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 33) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
        startForegroundService(Intent(this, SpikeService::class.java).setAction(SpikeService.ACTION_START))
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, res: IntArray) {
        Log.i(TAG, "izin notifikasi: ${res.firstOrNull()}")
        // notifikasi baru terlihat setelah izin; kirim ulang supaya teks terbarui
        startForegroundService(Intent(this, SpikeService::class.java).setAction(SpikeService.ACTION_START))
    }

    override fun onStart() { Log.i(TAG, "onStart"); super.onStart() }
    override fun onResume() { Log.i(TAG, "onResume"); super.onResume() }
    override fun onPause() { Log.i(TAG, "onPause"); super.onPause() }
    override fun onStop() { Log.i(TAG, "onStop"); super.onStop() }
    override fun onDestroy() { Log.i(TAG, "onDestroy, isFinishing=$isFinishing"); super.onDestroy() }
    override fun onSaveInstanceState(outState: Bundle) { Log.i(TAG, "onSaveInstanceState"); super.onSaveInstanceState(outState) }
    override fun onConfigurationChanged(c: Configuration) {
        Log.i(TAG, "onConfigurationChanged orientation=${c.orientation}")
        super.onConfigurationChanged(c)
    }

    companion object { const val TAG = "HSINSPIKE" }
}
