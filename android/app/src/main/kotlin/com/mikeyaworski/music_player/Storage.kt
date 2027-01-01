package com.mikeyaworski.music_player

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Storage permission and locations for the Dart side. */
@SuppressLint("StaticFieldLeak") // Cleared in PlayerActivity.onDestroy.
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
                "showIcon" -> {
                    LauncherIcon.color = call.arguments as String
                    result.success(null)
                }
                "deviceName" -> result.success(deviceName(context))
                "hearBroadcasts" -> {
                    hearBroadcasts(context, call.arguments as Boolean)
                    result.success(null)
                }
                "sharedStorage" ->
                    result.success(Environment.getExternalStorageDirectory().path)
                "storageRoots" -> result.success(roots(context))
                "openLink" -> {
                    val link = Uri.parse(call.arguments as String)
                    val opened = try {
                        activity!!.startActivity(Intent(Intent.ACTION_VIEW, link))
                        true
                    } catch (_: ActivityNotFoundException) {
                        false
                    }
                    result.success(opened)
                }
                "install" -> Installer.install(context, File(call.arguments as String), result)
                "saveFile" -> {
                    val bytes = call.argument<ByteArray>("bytes")!!
                    val ask = Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("application/zip")
                        .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                    pick(ask, result) { file ->
                        if (file != null) {
                            // "t" empties a file that is being replaced.
                            context.contentResolver.openOutputStream(file, "wt")!!
                                .use { it.write(bytes) }
                        }
                        file != null
                    }
                }
                "openFile" -> {
                    // Some file apps don't know that a ZIP is one, so allow all.
                    val ask = Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("*/*")
                    pick(ask, result) { file ->
                        file?.let { uri ->
                            context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }
                        }
                    }
                }
                "pickSongList" -> {
                    // File apps disagree on what a CSV is, so allow all.
                    val ask = Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("*/*")
                    pick(ask, result) { file -> file?.let { copy(context, it).path } }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun deviceName(context: Context): String =
        Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME)
            ?: Build.MODEL

    private var hearing: WifiManager.MulticastLock? = null

    private fun hearBroadcasts(context: Context, on: Boolean) {
        hearing?.release()
        hearing = if (!on) null else {
            context.applicationContext.getSystemService(WifiManager::class.java)
                ?.createMulticastLock("devices")
                ?.apply { acquire() }
        }
    }

    private const val PICK_FILE = 2
    private var picked: ((Uri?) -> Unit)? = null
    val picking get() = picked != null

    /** Lets the user choose a file, and answers with what [use] makes of it. */
    private fun pick(ask: Intent, result: MethodChannel.Result, use: (Uri?) -> Any?) {
        picked?.invoke(null) // A dialog that never came back.
        picked = { file ->
            try {
                result.success(use(file))
            } catch (e: Exception) {
                result.error("file", e.localizedMessage ?: e.javaClass.simpleName, null)
            }
        }
        try {
            activity!!.startActivityForResult(ask, PICK_FILE)
        } catch (_: ActivityNotFoundException) {
            picked = null
            result.error("file", "This device has no file picker", null)
        }
    }

    /** A copy of a chosen file, with its name, which may be what a playlist gets. */
    private fun copy(context: Context, file: Uri): File {
        val name = context.contentResolver
            .query(file, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
        val folder = File(context.cacheDir, "chosen")
        folder.deleteRecursively()
        folder.mkdirs()
        // Another app gives the name, so don't let it lead elsewhere.
        val safe = name?.replace('/', '_')?.takeIf { it.trim('.').isNotEmpty() } ?: "Songs.csv"
        val copy = File(folder, safe)
        context.contentResolver.openInputStream(file)!!.use { from ->
            copy.outputStream().use { from.copyTo(it) }
        }
        return copy
    }

    fun onActivityResult(request: Int, file: Uri?) {
        if (request != PICK_FILE) return
        val done = picked
        picked = null
        done?.invoke(file)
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
