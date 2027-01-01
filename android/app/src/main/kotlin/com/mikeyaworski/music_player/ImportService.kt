package com.mikeyaworski.music_player

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.PowerManager

/**
 * Does nothing itself. While it runs, Android doesn't pause the app, so an
 * import goes on with the screen off or another app open.
 */
class ImportService : Service() {
    companion object {
        private const val CHANNEL = "import"

        private var wanted = false
        private var running: ImportService? = null

        fun set(context: Context, on: Boolean) {
            wanted = on
            // Android ends the app if a service is stopped while it is still
            // starting. In that case onCreate does it.
            if (!on) return running?.stopSelf() ?: Unit
            val service = Intent(context, ImportService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(service)
                } else {
                    context.startService(service)
                }
            } catch (_: IllegalStateException) {
                // The app is out of sight already. The import may still get done.
            }
        }
    }

    private var awake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?) = null

    @SuppressLint("WakelockTimeout") // Ends with the import, or after onTimeout.
    override fun onCreate() {
        super.onCreate()
        val notification = notification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(3, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(3, notification)
        }
        awake = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "MusicPlayer:import")
            .apply { acquire() }
        running = this
        if (!wanted) stopSelf()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int) = START_NOT_STICKY

    /** Android allows six hours a day. */
    override fun onTimeout(startId: Int, type: Int) = stopSelf()

    override fun onDestroy() {
        running = null
        awake?.release()
        super.onDestroy()
    }

    @Suppress("DEPRECATION") // Without a channel, before Android 8.
    private fun notification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "Imports", NotificationManager.IMPORTANCE_LOW),
            )
            Notification.Builder(this, CHANNEL)
        } else {
            Notification.Builder(this)
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, PlayerActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return builder
            .setSmallIcon(R.drawable.ic_bars)
            .setContentTitle("Importing songs")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }
}
