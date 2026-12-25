package com.offlinemusic.music_player

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Storage permission and locations for the Dart side. */
@SuppressLint("StaticFieldLeak") // Cleared in MainActivity.onDestroy.
object Storage {
    var activity: Activity? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "music_player/android").setMethodCallHandler { call, result ->
            when (call.method) {
                "dataDir" -> result.success(context.filesDir.path)
                "hasStorageAccess" -> result.success(hasAccess(context))
                "requestStorageAccess" -> {
                    requestAccess()
                    result.success(null)
                }
                "storageRoots" -> result.success(roots(context))
                else -> result.notImplemented()
            }
        }
    }

    private fun hasAccess(context: Context) =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }

    private fun requestAccess() {
        val activity = activity ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                activity.startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.parse("package:${activity.packageName}"),
                    ),
                )
            } catch (_: ActivityNotFoundException) {
                activity.startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
            }
        } else {
            activity.requestPermissions(
                arrayOf(
                    Manifest.permission.READ_EXTERNAL_STORAGE,
                    Manifest.permission.WRITE_EXTERNAL_STORAGE,
                ),
                1,
            )
        }
    }

    private fun roots(context: Context): List<String> {
        val volumes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            context.getSystemService(StorageManager::class.java).storageVolumes
                .mapNotNull { it.directory?.path }
        } else {
            // App folders look like <volume>/Android/data/<package>/files.
            context.getExternalFilesDirs(null).filterNotNull()
                .map { it.path.substringBefore("/Android/data/") }
        }
        return volumes.distinct()
    }
}
