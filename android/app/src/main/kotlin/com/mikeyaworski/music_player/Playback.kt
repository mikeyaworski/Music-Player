package com.mikeyaworski.music_player

import android.app.Activity
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.audiofx.LoudnessEnhancer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ForwardingSimpleBasePlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.util.BitmapLoader
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ClippingMediaSource
import androidx.media3.session.MediaController
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.max
import kotlin.math.pow

/**
 * The audio player. It holds the current song and the one after it, so songs
 * run on without a gap. Everything about the queue is decided in Dart.
 */
@OptIn(UnstableApi::class)
object Playback {
    /** Set as the app starts, which may be without the Dart side. */
    lateinit var context: Context
    private var channel: MethodChannel? = null
    private val main = Handler(Looper.getMainLooper())
    private var controller: ListenableFuture<MediaController>? = null

    /** Volume change per song, for playing them all equally loud. */
    private val gains = mutableMapOf<String, Double>()
    private var booster: LoudnessEnhancer? = null

    private val exo: ExoPlayer by lazy {
        ExoPlayer.Builder(context)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                    .build(),
                true, // Pause for calls, duck for notifications.
            )
            .setHandleAudioBecomingNoisy(true) // Pause when headphones come out.
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .build()
            .also { it.addListener(Listener()) }
    }

    /** What the lock screen and headsets control. Next and previous go to Dart. */
    private val herePlayer by lazy { SessionPlayer(exo) }

    /** Whether they are for another device, which this phone controls. */
    private var elsewhere = false
    val sessionPlayer: Player get() = if (elsewhere) Elsewhere.player else herePlayer

    /** Whether the system may only show the buttons, and not which song it is. */
    var songHidden = false
        private set

    private fun hideSong(hide: Boolean) {
        songHidden = hide
        herePlayer.refresh()
        Storage.activity?.let(::hidePreview)
    }

    /** The picture of the app among the recent apps would also show the song. */
    fun hidePreview(activity: Activity) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.setRecentsScreenshotEnabled(!songHidden)
        }
    }

    fun showElsewhere(on: Boolean, playing: Boolean) {
        if (on != elsewhere) {
            elsewhere = on
            CarLibrary.session?.player = sessionPlayer
        }
        if (on && playing) connectService()
    }

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "music_player/player").also(::handleCalls)
    }

    private fun handleCalls(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> {
                    // Not for the last song that is only shown when the app opens.
                    if (call.argument<Boolean>("play")!!) connectService()
                    exo.setMediaItem(
                        item(call.argument("track")!!),
                        call.argument<Number>("startMs")!!.toLong(),
                    )
                    applyGain()
                    exo.playWhenReady = call.argument("play")!!
                    exo.prepare()
                }
                "setNext" -> setNext(call.arguments())
                "setGain" -> {
                    exo.currentMediaItem?.let { gains[it.mediaId] = call.arguments as Double }
                    applyGain()
                }
                "play" -> {
                    connectService()
                    exo.play()
                }
                "hideSong" -> hideSong(call.arguments as Boolean)
                "pause" -> exo.pause()
                "stop" -> {
                    // Without a song, the notification goes away too.
                    exo.pause()
                    exo.stop()
                    exo.clearMediaItems()
                }
                "seek" -> {
                    exo.seekTo((call.arguments as Number).toLong())
                    sendPosition()
                }
                else -> return@setMethodCallHandler result.notImplemented()
            }
            result.success(null)
        }
    }

    /** Binding a controller starts the service, which then shows the notification. */
    private fun connectService() {
        if (controller != null) return
        val token = SessionToken(context, ComponentName(context, PlaybackService::class.java))
        controller = MediaController.Builder(context, token)
            .setListener(object : MediaController.Listener {
                override fun onDisconnected(controller: MediaController) {
                    Playback.controller = null
                }
            })
            .buildAsync()
    }

    /** Turning down is plain volume; turning up needs an audio effect. */
    private fun applyGain() {
        val db = exo.currentMediaItem?.let { gains[it.mediaId] } ?: 0.0
        exo.volume = if (db < 0) 10.0.pow(db / 20).toFloat() else 1f
        try {
            if (db > 0 && booster == null && exo.audioSessionId != C.AUDIO_SESSION_ID_UNSET) {
                booster = LoudnessEnhancer(exo.audioSessionId)
            }
            booster?.setTargetGain((max(db, 0.0) * 100).toInt())
            booster?.enabled = db > 0
        } catch (_: RuntimeException) {
            booster = null // Not available on this phone; quiet songs stay quiet.
        }
    }

    private fun setNext(track: Map<String, Any>?) {
        val current = exo.currentMediaItemIndex
        if (exo.mediaItemCount > current + 1) {
            exo.removeMediaItems(current + 1, exo.mediaItemCount)
        }
        if (track != null) exo.addMediaItem(item(track))
        if (current > 0) exo.removeMediaItems(0, current)
    }

    private fun item(track: Map<String, Any>) = MediaItem.Builder()
        .setMediaId((track.getValue("id") as String).also { gains[it] = track.getValue("gainDb") as Double })
        .setUri(Uri.fromFile(File(track.getValue("file") as String)))
        .setClippingConfiguration(
            // Without the silence. Times are then relative to this part.
            MediaItem.ClippingConfiguration.Builder()
                .setStartPositionMs((track.getValue("fromMs") as Number).toLong())
                .setEndPositionMs(
                    (track.getValue("toMs") as Number).toLong()
                        .let { if (it > 0) it else C.TIME_END_OF_SOURCE },
                )
                .build(),
        )
        .setMediaMetadata(
            MediaMetadata.Builder()
                .setTitle(track["title"] as String)
                .setArtist(track["artist"] as String)
                .setAlbumTitle(track["album"] as String)
                .build(),
        )
        .build()

    private fun send(method: String, args: Any? = null) {
        channel?.invokeMethod(method, args)
    }

    private fun sendPosition() = send("position", exo.currentPosition.toInt())

    private val tick = object : Runnable {
        override fun run() {
            if (!exo.isPlaying) return
            sendPosition()
            main.postDelayed(this, 500)
        }
    }

    private class Listener : Player.Listener {
        override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
            applyGain()
            if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) {
                send("advanced", item?.mediaId ?: "")
            }
        }

        override fun onAudioSessionIdChanged(audioSessionId: Int) {
            booster?.release()
            booster = null
            applyGain()
        }

        override fun onPlayerError(error: PlaybackException) {
            val item = exo.currentMediaItem
            if (item != null && generateSequence<Throwable>(error) { it.cause }
                    .any { it is ClippingMediaSource.IllegalClippingException }
            ) {
                // A few files can't be started in the middle: play all of it.
                exo.replaceMediaItem(
                    exo.currentMediaItemIndex,
                    item.buildUpon()
                        .setClippingConfiguration(MediaItem.ClippingConfiguration.UNSET)
                        .build(),
                )
                exo.prepare()
                return
            }
            send("failed")
            if (exo.hasNextMediaItem()) {
                exo.seekToNextMediaItem()
                exo.prepare()
                send("advanced", exo.currentMediaItem?.mediaId ?: "")
            } else {
                send("completed")
            }
        }

        override fun onEvents(player: Player, events: Player.Events) {
            if (events.contains(Player.EVENT_PLAYBACK_STATE_CHANGED) &&
                player.playbackState == Player.STATE_ENDED
            ) {
                send("completed")
            }
            if (events.containsAny(
                    Player.EVENT_PLAYBACK_STATE_CHANGED,
                    Player.EVENT_PLAY_WHEN_READY_CHANGED,
                    Player.EVENT_PLAYBACK_SUPPRESSION_REASON_CHANGED,
                )
            ) {
                send(
                    "playing",
                    player.playWhenReady &&
                        player.playbackState in setOf(Player.STATE_BUFFERING, Player.STATE_READY) &&
                        player.playbackSuppressionReason == Player.PLAYBACK_SUPPRESSION_REASON_NONE,
                )
            }
            if (events.containsAny(Player.EVENT_TIMELINE_CHANGED, Player.EVENT_PLAYBACK_STATE_CHANGED) &&
                player.duration != C.TIME_UNSET
            ) {
                send("duration", player.duration.toInt())
            }
            if (events.containsAny(
                    Player.EVENT_IS_PLAYING_CHANGED,
                    Player.EVENT_POSITION_DISCONTINUITY,
                )
            ) {
                if (player.playbackState == Player.STATE_READY) sendPosition()
                main.removeCallbacks(tick)
                main.postDelayed(tick, 500)
            }
        }
    }

    private class SessionPlayer(player: Player) : ForwardingSimpleBasePlayer(player) {
        fun refresh() = invalidateState()

        override fun getState(): State {
            val state = super.getState()
            if (state.playlist.isEmpty()) return state
            val shown = state.buildUpon()
            if (songHidden) shown.setPlaylist(state.playlist.map(::withoutSong))
            return shown
                .setAvailableCommands(
                    state.availableCommands.buildUpon()
                        .addAll(
                            Player.COMMAND_SEEK_TO_NEXT,
                            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                            Player.COMMAND_SEEK_TO_PREVIOUS,
                            Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                        )
                        .build(),
                )
                .build()
        }

        /** Also leaves out the ID, which is the path, and the tags in the file. */
        private fun withoutSong(item: MediaItemData): MediaItemData {
            val name = MediaMetadata.Builder().setTitle("Music Player").build()
            return item.buildUpon()
                .setMediaItem(MediaItem.Builder().setMediaMetadata(name).build())
                .setMediaMetadata(name)
                .setTracks(Tracks.EMPTY)
                .build()
        }

        private val picking = Picking()

        override fun handleSetMediaItems(
            mediaItems: List<MediaItem>,
            startIndex: Int,
            startPositionMs: Long,
        ): ListenableFuture<*> = picking.pick(mediaItems, startIndex)

        // These follow a choice right away, and would continue the old song.
        override fun handlePrepare(): ListenableFuture<*> =
            if (picking.now) Futures.immediateVoidFuture() else super.handlePrepare()

        override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> =
            if (picking.now && playWhenReady) {
                Futures.immediateVoidFuture()
            } else {
                super.handleSetPlayWhenReady(playWhenReady)
            }

        override fun handleSeek(
            mediaItemIndex: Int,
            positionMs: Long,
            seekCommand: Int,
        ): ListenableFuture<*> {
            when (seekCommand) {
                Player.COMMAND_SEEK_TO_NEXT,
                Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                -> send("skip", true)
                Player.COMMAND_SEEK_TO_PREVIOUS,
                Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                -> send("skip", false)
                else -> return super.handleSeek(mediaItemIndex, positionMs, seekCommand)
            }
            return Futures.immediateVoidFuture()
        }
    }
}

/** A choice made in the car is on its way to Dart, which then plays it. */
class Picking {
    var now = false
        private set

    fun pick(items: List<MediaItem>, index: Int): ListenableFuture<*> {
        items.getOrNull(max(index, 0))?.let {
            now = true
            CarLibrary.pick(it) { now = false }
        }
        return Futures.immediateVoidFuture()
    }
}

/** Keeps playback alive in the background and provides the media notification. */
@OptIn(UnstableApi::class)
class PlaybackService : MediaLibraryService() {
    private var session: MediaLibrarySession? = null

    override fun onCreate() {
        super.onCreate()
        val builder = MediaLibrarySession.Builder(this, Playback.sessionPlayer, CarLibrary)
            .setBitmapLoader(NoArtwork)
        // Not the launcher's entry, as that is another one after the icon changed.
        val open = Intent(this, PlayerActivity::class.java)
            .setAction(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        builder.setSessionActivity(
            PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE),
        )
        session = builder.build()
        CarLibrary.session = session
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    override fun onDestroy() {
        CarLibrary.session = null
        session?.release()
        session = null
        super.onDestroy()
    }

    /** Media3 would otherwise show pictures embedded in the audio files. */
    private object NoArtwork : BitmapLoader {
        override fun supportsMimeType(mimeType: String) = false
        override fun decodeBitmap(data: ByteArray): ListenableFuture<Bitmap> = none()
        override fun loadBitmap(uri: Uri): ListenableFuture<Bitmap> = none()
        private fun none(): ListenableFuture<Bitmap> =
            Futures.immediateFailedFuture(UnsupportedOperationException("Artwork is off"))
    }
}
