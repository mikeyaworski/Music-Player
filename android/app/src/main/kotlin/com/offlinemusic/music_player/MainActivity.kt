package com.offlinemusic.music_player

import android.content.Context
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Storage.activity = this
    }

    override fun onDestroy() {
        if (Storage.activity === this) Storage.activity = null
        super.onDestroy()
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        (application as App).engine()

    override fun shouldDestroyEngineWithHost() = false
}
