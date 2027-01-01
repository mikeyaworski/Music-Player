package com.mikeyaworski.music_player

import android.app.Application
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Owns the Flutter engine. The queue logic runs in it, so it has to outlive the
 * activity: music keeps going after the app is swiped away or closed.
 */
class App : Application() {
    private var engine: FlutterEngine? = null

    override fun onCreate() {
        super.onCreate()
        Playback.context = this
    }

    fun engine(): FlutterEngine = engine ?: FlutterEngine(this).also {
        engine = it
        val messenger = it.dartExecutor.binaryMessenger
        Playback.attach(messenger)
        CarLibrary.attach(messenger)
        Elsewhere.attach(this, messenger)
        Storage.attach(this, messenger)
        Termux.attach(this, messenger)
        LoudnessMeter.attach(messenger)
    }

    /** Runs the Dart side without a screen, for Android Auto. */
    fun start() {
        val dart = engine().dartExecutor
        if (!dart.isExecutingDart) {
            dart.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        }
    }
}
