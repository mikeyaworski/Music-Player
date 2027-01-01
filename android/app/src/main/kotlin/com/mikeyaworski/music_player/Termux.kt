package com.mikeyaworski.music_player

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Has the app Termux run commands, for termux.dart.
 * https://github.com/termux/termux-app/wiki/RUN_COMMAND-Intent
 */
object Termux {
    private const val NAME = "com.termux"
    private const val PERMISSION = "$NAME.permission.RUN_COMMAND"
    const val REQUEST = 3
    private var channel: MethodChannel? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "music_player/termux").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "access" -> result.success(access(context))
                    "requestAccess" -> {
                        Storage.activity?.requestPermissions(arrayOf(PERMISSION), REQUEST)
                        result.success(null)
                    }
                    "open" -> {
                        val app = context.packageManager.getLaunchIntentForPackage(NAME)
                        if (app != null) Storage.activity?.startActivity(app)
                        result.success(app != null)
                    }
                    "keepAwake" -> {
                        ImportService.set(context, call.arguments as Boolean)
                        result.success(null)
                    }
                    "run" -> result.success(
                        run(context, call.argument<Int>("id")!!, call.argument<List<String>>("args")!!),
                    )
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun access(context: Context): String {
        try {
            context.packageManager.getPackageInfo(NAME, 0)
        } catch (_: PackageManager.NameNotFoundException) {
            return "notInstalled"
        }
        val allowed = context.checkSelfPermission(PERMISSION) == PackageManager.PERMISSION_GRANTED
        return if (allowed) "allowed" else "notAllowed"
    }

    /** Android stops asking after the user said no twice, so show where to allow it. */
    fun onRequestPermissionsResult(activity: PlayerActivity, allowed: Boolean) {
        if (allowed || activity.shouldShowRequestPermissionRationale(PERMISSION)) return
        activity.startActivity(
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${activity.packageName}"),
            ),
        )
    }

    /** Runs Termux's bash with [args]. Gives what's wrong, or null. */
    @SuppressLint("SdCardPath") // Termux only works there.
    private fun run(context: Context, id: Int, args: List<String>): String? {
        when (access(context)) {
            "notInstalled" -> return "Termux isn't installed."
            "notAllowed" -> return "Music Player isn't allowed to use Termux yet."
        }
        // Termux adds the result to it, so it has to be mutable.
        val mutable =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        val done = PendingIntent.getBroadcast(
            context,
            id,
            Intent(context, TermuxResult::class.java).putExtra("id", id),
            PendingIntent.FLAG_ONE_SHOT or mutable,
        )
        val command = Intent("$NAME.RUN_COMMAND")
            .setClassName(NAME, "$NAME.app.RunCommandService")
            .putExtra("$NAME.RUN_COMMAND_PATH", "/data/data/$NAME/files/usr/bin/bash")
            .putExtra("$NAME.RUN_COMMAND_ARGUMENTS", args.toTypedArray())
            .putExtra("$NAME.RUN_COMMAND_BACKGROUND", true)
            .putExtra("$NAME.RUN_COMMAND_COMMAND_LABEL", "Music Player")
            .putExtra("$NAME.RUN_COMMAND_PENDING_INTENT", done)
        return try {
            if (context.startService(command) == null) "This version of Termux is too old." else null
        } catch (e: RuntimeException) {
            "Android didn't let Termux start: ${e.localizedMessage}."
        }
    }

    fun finished(id: Int, result: Bundle?) {
        // -1 stands for no error here.
        val failed = (result?.getInt("err", -1) ?: 0) != -1
        channel?.invokeMethod(
            "finished",
            mapOf(
                "id" to id,
                "code" to (result?.getInt("exitCode", -1) ?: -1),
                "problem" to if (failed) result?.getString("errmsg") ?: "It gave no result." else null,
            ),
        )
    }
}

/** What Termux calls when a command has ended. */
class TermuxResult : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) =
        Termux.finished(intent.getIntExtra("id", 0), intent.getBundleExtra("result"))
}
