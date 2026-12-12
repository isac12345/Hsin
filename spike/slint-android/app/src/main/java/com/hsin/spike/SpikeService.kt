package com.hsin.spike

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/** Foreground service dengan notifikasi dan tombol Berhenti: hidup di samping jendela Slint. */
class SpikeService : Service() {
    override fun onBind(i: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            Log.i(TAG, "service: berhenti (tombol notifikasi)")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CH, "HSIN spike", NotificationManager.IMPORTANCE_LOW))
        val stop = PendingIntent.getService(
            this, 0, Intent(this, SpikeService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n = Notification.Builder(this, CH)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("HSIN spike hidup")
            .setContentText("Service jalan di samping jendela Slint")
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Berhenti", stop).build())
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(ID, n)
        }
        Log.i(TAG, "service: hidup, pid=${android.os.Process.myPid()}")
        return START_NOT_STICKY
    }

    override fun onDestroy() { Log.i(TAG, "service: onDestroy"); super.onDestroy() }

    companion object {
        const val TAG = "HSINSPIKE"
        const val CH = "spike"
        const val ID = 4201
        const val ACTION_START = "com.hsin.spike.START"
        const val ACTION_STOP = "com.hsin.spike.STOP"
    }
}
