package com.offlinemusic.music_player

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager

/**
 * Gives the app the icon in the accent color. Android can't change an icon, but
 * the manifest has an entry for each, of which only one is enabled.
 */
object LauncherIcon {
    private val entries = mapOf(
        "purple" to "MainActivity",
        "blue" to "BlueIcon",
        "green" to "GreenIcon",
        "red" to "RedIcon",
    )

    /** The accent color to show from the next [apply] on. */
    var color: String? = null

    fun apply(context: Context) {
        val wanted = color?.takeIf { it in entries } ?: return
        // The new one first, so that the app is never without an icon.
        for (name in entries.keys.sortedByDescending { it == wanted }) {
            val entry = ComponentName(context, "${context.packageName}.${entries[name]}")
            val state = if (name == wanted) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            val now = when (val s = context.packageManager.getComponentEnabledSetting(entry)) {
                // As in the manifest.
                PackageManager.COMPONENT_ENABLED_STATE_DEFAULT ->
                    if (name == "purple") {
                        PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                    } else {
                        PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                    }
                else -> s
            }
            if (now != state) {
                context.packageManager.setComponentEnabledSetting(
                    entry, state, PackageManager.DONT_KILL_APP,
                )
            }
        }
    }
}
