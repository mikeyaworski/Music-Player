package com.offlinemusic.music_player

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class PlayerActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Storage.activity = this
        Playback.hidePreview(this)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        Storage.onActivityResult(requestCode, data?.data.takeIf { resultCode == RESULT_OK })
    }

    override fun onStop() {
        super.onStop()
        // Some phones close the app when its icon changes, so not while it is
        // being used, or waits for a file to be chosen.
        if (!isChangingConfigurations && !Storage.picking) LauncherIcon.apply(this)
    }

    override fun onDestroy() {
        if (Storage.activity === this) Storage.activity = null
        super.onDestroy()
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        (application as App).engine()

    override fun shouldDestroyEngineWithHost() = false
}
