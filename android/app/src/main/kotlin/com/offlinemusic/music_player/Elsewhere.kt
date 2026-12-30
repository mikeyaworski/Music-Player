package com.offlinemusic.music_player

import android.annotation.SuppressLint
import android.content.Context
import android.os.Looper
import android.os.PowerManager
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.DeviceInfo
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Stands in for the player of another device while this phone controls that, so
 * that it is on the lock screen. It makes no sound: what is pressed goes to Dart,
 * which passes it on, and Dart says what to show.
 */
@OptIn(UnstableApi::class)
object Elsewhere {
    private var channel: MethodChannel? = null
    private var wakeLock: PowerManager.WakeLock? = null

    val player by lazy { ElsewherePlayer { what, value -> channel?.invokeMethod(what, value) } }

    fun attach(context: Context, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "music_player/elsewhere").also {
            it.setMethodCallHandler { call, result ->
                if (call.method != "show") return@setMethodCallHandler result.notImplemented()
                val song = call.arguments<Map<String, Any?>>()?.let(::ElsewhereSong)
                player.show(song)
                stayAwake(context, song?.playing == true)
                Playback.showElsewhere(song != null, song?.playing == true)
                result.success(null)
            }
        }
    }

    /** The connection would be lost if the phone slept, as during its own music. */
    @SuppressLint("WakelockTimeout") // Dart also says so when the other is gone.
    private fun stayAwake(context: Context, on: Boolean) {
        val lock = wakeLock ?: context.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "MusicPlayer:elsewhere")
            .apply { setReferenceCounted(false) }
            .also { wakeLock = it }
        if (on) lock.acquire() else if (lock.isHeld) lock.release()
    }
}

/** [volume] is from 0 to 100, or null if it can't be changed from here. */
data class ElsewhereSong(
    val id: String,
    val title: String,
    val artist: String,
    val album: String,
    val playing: Boolean,
    val positionMs: Long,
    val durationMs: Long,
    val volume: Double?,
) {
    constructor(map: Map<String, Any?>) : this(
        map["id"] as String,
        map["title"] as String,
        map["artist"] as String,
        map["album"] as String,
        map["playing"] as Boolean,
        (map["positionMs"] as Number).toLong(),
        (map["durationMs"] as Number).toLong(),
        (map["volume"] as Number?)?.toDouble(),
    )
}

@OptIn(UnstableApi::class)
class ElsewherePlayer(private val send: (String, Any?) -> Unit) :
    SimpleBasePlayer(Looper.getMainLooper()) {

    private var song: ElsewhereSong? = null
    private val picking = Picking()

    fun show(song: ElsewhereSong?) {
        this.song = song
        invalidateState()
    }

    override fun getState(): State {
        val song = song ?: return State.Builder().build()
        val commands = Player.Commands.Builder().addAll(
            Player.COMMAND_PLAY_PAUSE,
            Player.COMMAND_PREPARE,
            Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_NEXT,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_PREVIOUS,
            Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
            Player.COMMAND_GET_TIMELINE,
            Player.COMMAND_GET_METADATA,
            // For a choice made in the car.
            Player.COMMAND_SET_MEDIA_ITEM,
            Player.COMMAND_CHANGE_MEDIA_ITEMS,
        )
        val metadata = MediaMetadata.Builder()
            .setTitle(song.title)
            .setArtist(song.artist)
            .setAlbumTitle(song.album)
            .build()
        val state = State.Builder()
            .setPlaybackState(Player.STATE_READY)
            .setPlayWhenReady(song.playing, Player.PLAY_WHEN_READY_CHANGE_REASON_REMOTE)
            .setPlaylist(
                listOf(
                    MediaItemData.Builder(song.id)
                        .setMediaItem(
                            MediaItem.Builder()
                                .setMediaId(song.id)
                                .setMediaMetadata(metadata)
                                .build(),
                        )
                        .setIsSeekable(true)
                        .setDurationUs(
                            if (song.durationMs > 0) song.durationMs * 1000 else C.TIME_UNSET,
                        )
                        .build(),
                ),
            )
            .setContentPositionMs(
                if (song.playing) {
                    PositionSupplier.getExtrapolating(song.positionMs, 1f)
                } else {
                    PositionSupplier.getConstant(song.positionMs)
                },
            )
        song.volume?.let {
            // The phone's volume buttons are then for the other device.
            commands.addAll(
                Player.COMMAND_GET_DEVICE_VOLUME,
                Player.COMMAND_SET_DEVICE_VOLUME_WITH_FLAGS,
                Player.COMMAND_ADJUST_DEVICE_VOLUME_WITH_FLAGS,
            )
            state
                .setDeviceInfo(
                    DeviceInfo.Builder(DeviceInfo.PLAYBACK_TYPE_REMOTE)
                        .setMaxVolume(VOLUME_STEPS)
                        .build(),
                )
                .setDeviceVolume(steps(it))
        }
        return state.setAvailableCommands(commands.build()).build()
    }

    /** Shows what the other device will say in a moment, so nothing jumps. */
    private fun expect(change: ElsewhereSong.() -> ElsewhereSong): ListenableFuture<*> {
        song = song?.change()
        return Futures.immediateVoidFuture()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
        if (picking.now && playWhenReady) return Futures.immediateVoidFuture()
        send(if (playWhenReady) "play" else "pause", null)
        val at = currentPosition
        return expect { copy(playing = playWhenReady, positionMs = at) }
    }

    override fun handlePrepare(): ListenableFuture<*> = Futures.immediateVoidFuture()

    override fun handleSeek(
        mediaItemIndex: Int,
        positionMs: Long,
        seekCommand: Int,
    ): ListenableFuture<*> {
        when (seekCommand) {
            Player.COMMAND_SEEK_TO_NEXT,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
            -> send("next", null)
            Player.COMMAND_SEEK_TO_PREVIOUS,
            Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            -> send("previous", null)
            else -> {
                val to = max(positionMs, 0) // Unset means the start.
                send("seek", to.toInt())
                return expect { copy(positionMs = to) }
            }
        }
        return Futures.immediateVoidFuture()
    }

    /** What is chosen in the car plays on this phone. */
    override fun handleSetMediaItems(
        mediaItems: List<MediaItem>,
        startIndex: Int,
        startPositionMs: Long,
    ): ListenableFuture<*> = picking.pick(mediaItems, startIndex)

    override fun handleSetDeviceVolume(deviceVolume: Int, flags: Int): ListenableFuture<*> {
        val volume = deviceVolume.coerceIn(0, VOLUME_STEPS) * 100.0 / VOLUME_STEPS
        send("volume", volume)
        return expect { copy(volume = volume) }
    }

    override fun handleIncreaseDeviceVolume(flags: Int) = stepVolume(1)
    override fun handleDecreaseDeviceVolume(flags: Int) = stepVolume(-1)

    private fun stepVolume(by: Int): ListenableFuture<*> {
        val volume = song?.volume ?: return Futures.immediateVoidFuture()
        return handleSetDeviceVolume(steps(volume) + by, 0)
    }

    private fun steps(volume: Double) =
        (volume * VOLUME_STEPS / 100).roundToInt().coerceIn(0, VOLUME_STEPS)

    private companion object {
        const val VOLUME_STEPS = 20
    }
}
