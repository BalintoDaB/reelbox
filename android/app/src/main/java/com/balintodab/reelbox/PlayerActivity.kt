package com.balintodab.reelbox

import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.lifecycle.lifecycleScope
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.*
import org.json.JSONObject
import kotlin.coroutines.resume

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class PlayerActivity : ComponentActivity() {
    private var player: ExoPlayer? = null
    private var view: PlayerView? = null
    private lateinit var item: Record
    private var pending = 0.0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Store.init(this)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        item = Record.from(JSONObject(intent.getStringExtra("record") ?: return finish()))
        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        val cover = TextView(this).apply {
            setBackgroundColor(Color.BLACK)
            setTextColor(Color.WHITE)
            textSize = 22f
            gravity = Gravity.CENTER
            text = "${item.label}\n\nFinding a stream…"
        }
        val screen = PlayerView(this).apply { visibility = View.GONE }
        view = screen
        root.addView(cover)
        root.addView(screen)
        setContentView(root)

        lifecycleScope.launch {
            for (source in Store.sources) {
                val url = StreamResolver.link(if (item.season == null) source.movie else source.series, item) ?: continue
                val stream = StreamResolver.resolve(this@PlayerActivity, root, url) ?: continue
                if (!start(stream)) continue
                screen.visibility = View.VISIBLE
                cover.visibility = View.GONE
                screen.requestFocus()
                track()
                return@launch
            }
            cover.text = if (Store.sources.isEmpty()) "Add a source in Settings first."
                else "None of your sources returned a playable stream.\n\nPress Back."
        }
    }

    private suspend fun start(stream: Stream): Boolean {
        val http = DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(true).setDefaultRequestProperties(stream.headers)
        stream.headers["User-Agent"]?.let { http.setUserAgent(it) }
        val next = ExoPlayer.Builder(this).setMediaSourceFactory(DefaultMediaSourceFactory(http))
            .setSeekBackIncrementMs(10000).setSeekForwardIncrementMs(10000).build()
        player = next
        view?.player = next
        val builder = MediaItem.Builder().setUri(stream.url)
        if (stream.url.contains(".m3u8")) builder.setMimeType(MimeTypes.APPLICATION_M3U8)
        next.setMediaItem(builder.build())
        val saved = Store.records[item.key]
        if (saved != null && saved.position > 5 && saved.fraction < 0.95f) next.seekTo((saved.position * 1000).toLong())
        val ready = withTimeoutOrNull(25000) {
            suspendCancellableCoroutine { done ->
                next.addListener(object : Player.Listener {
                    override fun onPlaybackStateChanged(state: Int) {
                        if (state == Player.STATE_READY && done.isActive) done.resume(true)
                    }
                    override fun onPlayerError(error: PlaybackException) {
                        if (done.isActive) done.resume(false)
                    }
                })
                next.prepare()
                next.playWhenReady = true
            }
        } == true
        if (!ready) { next.release(); player = null }
        return ready
    }

    private fun track() = lifecycleScope.launch {
        var tick = 0
        while (isActive) {
            delay(1000)
            if (player?.isPlaying == true) pending += 1
            if (++tick % 5 == 0) remember()
            if (tick % 30 == 0) Store.scope.launch { Store.sync() }
        }
    }

    private fun remember() {
        val p = player ?: return
        val position = p.currentPosition / 1000.0
        if (position <= 1) return
        val old = Store.records[item.key] ?: item
        Store.update(old.copy(position = position, duration = if (p.duration > 0) p.duration / 1000.0 else old.duration,
            watched = old.watched + pending, updated = appleNow()))
        pending = 0.0
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val screen = view
        if (event.keyCode != KeyEvent.KEYCODE_BACK && screen != null && screen.visibility == View.VISIBLE &&
            screen.dispatchKeyEvent(event)) return true
        return super.dispatchKeyEvent(event)
    }

    override fun onStop() {
        super.onStop()
        remember()
        player?.pause()
        Store.scope.launch { Store.sync() }
    }

    override fun onDestroy() {
        player?.release()
        player = null
        super.onDestroy()
    }
}
