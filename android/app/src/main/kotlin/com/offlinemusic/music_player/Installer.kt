package com.offlinemusic.music_player

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.content.pm.PackageInstaller.SessionParams
import android.os.Build
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/**
 * Hands a newer version of this app to Android, which asks the user, checks
 * that it has the same signature, and restarts nothing by itself.
 */
object Installer {
    private const val ACTION = "com.offlinemusic.music_player.INSTALLED"
    private var receiver: BroadcastReceiver? = null

    /**
     * Answers false if the user said no. There is no answer once it worked, as
     * Android ends the app to replace it.
     */
    fun install(context: Context, apk: File, result: MethodChannel.Result) {
        thread {
            val failure = try {
                val id = write(context, apk)
                Storage.activity?.runOnUiThread { commit(context, id, result) }
                null
            } catch (e: Exception) {
                e.localizedMessage ?: e.javaClass.simpleName
            }
            if (failure != null) {
                Storage.activity?.runOnUiThread { result.error("install", failure, null) }
            }
        }
    }

    private fun write(context: Context, apk: File): Int {
        val installer = context.packageManager.packageInstaller
        // Remains of attempts that were never finished.
        installer.mySessions.forEach { installer.abandonSession(it.sessionId) }
        val params = SessionParams(SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(context.packageName)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Android still asks unless this app installed itself before.
            params.setRequireUserAction(SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        installer.openSession(id).use { session ->
            session.openWrite("app", 0, apk.length()).use { out ->
                apk.inputStream().use { it.copyTo(out) }
                session.fsync(out)
            }
        }
        return id
    }

    @SuppressLint("UnspecifiedRegisterReceiverFlag") // There is no flag before 33.
    private fun commit(context: Context, id: Int, result: MethodChannel.Result) {
        receiver?.let { context.unregisterReceiver(it) }
        val listener = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, -1)
                if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                    @Suppress("DEPRECATION")
                    val ask = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                    Storage.activity?.startActivity(ask)
                    return
                }
                context.unregisterReceiver(this)
                receiver = null
                if (status == PackageInstaller.STATUS_SUCCESS) {
                    result.success(true)
                } else if (status == PackageInstaller.STATUS_FAILURE_ABORTED) {
                    result.success(false)
                } else {
                    val why = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                    result.error("install", why ?: "Android refused the update", null)
                }
            }
        }
        receiver = listener
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(listener, IntentFilter(ACTION), Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(listener, IntentFilter(ACTION))
        }
        // Android has to be able to add the outcome.
        val mutable =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        val answer = PendingIntent.getBroadcast(
            context, id, Intent(ACTION).setPackage(context.packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or mutable,
        )
        context.packageManager.packageInstaller.openSession(id).use {
            it.commit(answer.intentSender)
        }
    }
}
