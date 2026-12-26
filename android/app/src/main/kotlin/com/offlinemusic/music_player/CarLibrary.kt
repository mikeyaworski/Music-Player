package com.offlinemusic.music_player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaLibraryService.LibraryParams
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionError
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Lets Android Auto browse and search the music. What there is comes from
 * CarBrowser in Dart, which is started for it if the app isn't running.
 */
@OptIn(UnstableApi::class)
object CarLibrary : MediaLibrarySession.Callback {
    private const val ROOT = "root"
    private lateinit var channel: MethodChannel
    var session: MediaLibrarySession? = null

    /** What was asked before Dart had started. */
    private val waiting = mutableListOf<() -> Unit>()
    private var ready = false

    /** Lists that were opened, to say when they have changed. */
    private val opened = mutableSetOf<String>()
    private val known = mutableMapOf<String, MediaItem>()

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "music_player/car")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    ready = true
                    val asked = waiting.toList()
                    waiting.clear()
                    asked.forEach { it() }
                }
                "changed" -> opened.forEach {
                    session?.notifyChildrenChanged(it, Int.MAX_VALUE, null)
                }
                else -> return@setMethodCallHandler result.notImplemented()
            }
            result.success(null)
        }
    }

    /** Calls [done] with the answer, or null if there is none. */
    private fun ask(method: String, arg: String, done: (Any?) -> Unit) {
        (Playback.context as App).start()
        val send = {
            channel.invokeMethod(
                method,
                arg,
                object : MethodChannel.Result {
                    override fun success(result: Any?) = done(result)
                    override fun error(code: String, message: String?, details: Any?) = done(null)
                    override fun notImplemented() = done(null)
                },
            )
        }
        if (ready) send() else waiting += send
    }

    private fun askItems(method: String, arg: String): ListenableFuture<List<MediaItem>> {
        val future = SettableFuture.create<List<MediaItem>>()
        ask(method, arg) { answer ->
            future.set(
                (answer as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().map {
                    item(
                        it["id"] as String,
                        it["title"] as String,
                        it["subtitle"] as String,
                        it["playable"] as Boolean,
                    )
                },
            )
        }
        return future
    }

    private fun item(id: String, title: String, subtitle: String, playable: Boolean) =
        MediaItem.Builder()
            .setMediaId(id)
            .setMediaMetadata(
                MediaMetadata.Builder()
                    .setTitle(title)
                    .setSubtitle(subtitle.ifEmpty { null })
                    .setArtist(subtitle.takeIf { playable && it.isNotEmpty() })
                    .setIsBrowsable(!playable)
                    .setIsPlayable(playable)
                    .setMediaType(
                        if (playable) {
                            MediaMetadata.MEDIA_TYPE_MUSIC
                        } else {
                            MediaMetadata.MEDIA_TYPE_FOLDER_MIXED
                        },
                    )
                    .build(),
            )
            .build()
            .also { if (!playable) known[id] = it }

    /** Has Dart play what was chosen, or what was asked for by voice. */
    fun pick(item: MediaItem, done: () -> Unit) {
        val id = item.mediaId.ifEmpty { "search/${item.requestMetadata.searchQuery.orEmpty()}" }
        ask("pick", id) { done() }
    }

    private fun page(items: List<MediaItem>, page: Int, size: Int, params: LibraryParams?) =
        LibraryResult.ofItemList(
            ImmutableList.copyOf(
                items.drop((page.toLong() * size).coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
                    .take(size),
            ),
            params,
        )

    override fun onGetLibraryRoot(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<MediaItem>> {
        // Android itself asks for the last song after a restart of the phone.
        // That isn't worth starting everything for.
        if (params?.isRecent == true) {
            return Futures.immediateFuture(LibraryResult.ofError(SessionError.ERROR_NOT_SUPPORTED))
        }
        // This also loads the last song, so that the car can continue it.
        (Playback.context as App).start()
        return Futures.immediateFuture(
            LibraryResult.ofItem(item(ROOT, "Music Player", "", false), null),
        )
    }

    /** Asked for before a list is subscribed to. */
    override fun onGetItem(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        mediaId: String,
    ): ListenableFuture<LibraryResult<MediaItem>> = Futures.immediateFuture(
        LibraryResult.ofItem(
            known[mediaId]
                ?: item(mediaId, mediaId.substringAfterLast('/'), "", mediaId.contains('\n')),
            null,
        ),
    )

    override fun onGetChildren(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        parentId: String,
        page: Int,
        pageSize: Int,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> {
        opened += parentId
        return Futures.transform(
            askItems("children", parentId),
            { page(it, page, pageSize, params) },
            Runnable::run,
        )
    }

    override fun onSearch(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        query: String,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<Void>> = Futures.transform(
        askItems("search", query),
        {
            session.notifySearchResultChanged(browser, query, it.size, params)
            LibraryResult.ofVoid()
        },
        Runnable::run,
    )

    override fun onGetSearchResult(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        query: String,
        page: Int,
        pageSize: Int,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> = Futures.transform(
        askItems("search", query),
        { page(it, page, pageSize, params) },
        Runnable::run,
    )

    /** Passes the choice on to the player, which has Dart play it. */
    override fun onSetMediaItems(
        mediaSession: MediaSession,
        controller: MediaSession.ControllerInfo,
        mediaItems: List<MediaItem>,
        startIndex: Int,
        startPositionMs: Long,
    ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> = Futures.immediateFuture(
        MediaSession.MediaItemsWithStartPosition(
            mediaItems,
            if (startIndex == C.INDEX_UNSET) 0 else startIndex,
            startPositionMs,
        ),
    )
}
