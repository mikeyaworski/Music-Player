package com.offlinemusic.music_player

import android.app.Application
import io.flutter.embedding.engine.FlutterEngine

/**
 * Owns the Flutter engine. The queue logic runs in it, so it has to outlive the
 * activity: music keeps going after the app is swiped away or closed.
 */
class App : Application() {
    private var engine: FlutterEngine? = null

    fun engine(): FlutterEngine = engine ?: FlutterEngine(this).also {
        engine = it
        val messenger = it.dartExecutor.binaryMessenger
        Playback.attach(this, messenger)
        Storage.attach(this, messenger)
        LoudnessMeter.attach(messenger)
    }
}
