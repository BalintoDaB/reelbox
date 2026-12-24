package com.balintodab.reelbox

import android.app.Activity
import android.os.SystemClock
import android.view.MotionEvent
import android.view.ViewGroup
import android.webkit.*
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap

data class Stream(val url: String, val headers: Map<String, String> = mapOf())

object StreamResolver {
    private val media = Regex("(?i)\\.(m3u8|mpd|mp4|m4v|mov|webm|mkv)([?#]|$)")

    fun link(template: String, record: Record): String? {
        var s = template.trim()
        if (s.isEmpty()) return null
        if (!s.contains("://")) s = "https://$s"
        return s.replace("{id}", record.media.id.toString())
            .replace("{season}", record.season?.toString() ?: "")
            .replace("{episode}", record.episode?.toString() ?: "")
    }

    suspend fun resolve(activity: Activity, parent: ViewGroup, url: String, depth: Int = 0): Stream? {
        var page = false
        var next: String? = null
        val direct = withContext(Dispatchers.IO) {
            runCatching {
                val c = URL(url).openConnection() as HttpURLConnection
                c.connectTimeout = 15000
                c.readTimeout = 15000
                c.setRequestProperty("Range", "bytes=0-65535")
                try {
                    val type = (c.contentType ?: "").lowercase()
                    val final = c.url.toString()
                    if (type.contains("html")) { page = true; return@runCatching null }
                    if (c.responseCode !in 200..299) return@runCatching null
                    if (type.contains("mpegurl") || type.contains("dash+xml") || type.startsWith("video/") ||
                        media.containsMatchIn(final)) return@runCatching Stream(final)
                    val buffer = ByteArray(65536)
                    var size = 0
                    c.inputStream.use { input ->
                        while (size < buffer.size) {
                            val n = input.read(buffer, size, buffer.size - size)
                            if (n < 0) break
                            size += n
                        }
                    }
                    val text = String(buffer, 0, size).trim()
                    if (text.startsWith("#EXTM3U")) return@runCatching Stream(final)
                    next = runCatching { find(JSONTokener(text).nextValue()) }.getOrNull()
                        ?: text.takeIf { it.startsWith("http") }
                    null
                } finally {
                    c.disconnect()
                }
            }.getOrNull()
        }
        if (direct != null) return direct
        if (page) return extract(activity, parent, url)
        val found = next
        return if (found != null && depth == 0) resolve(activity, parent, found, 1) else null
    }

    private fun find(json: Any?): String? {
        if (json is String) return json.takeIf { it.startsWith("http") && media.containsMatchIn(it) }
        if (json is JSONArray) return (0 until json.length()).firstNotNullOfOrNull { find(json.get(it)) }
        if (json is JSONObject) {
            for (key in listOf("url", "stream", "file", "embed")) {
                val s = json.str(key)
                if (s != null && s.startsWith("http")) return s
            }
            return json.keys().asSequence().sorted().firstNotNullOfOrNull { find(json.get(it)) }
        }
        return null
    }

    /** Loads a web player behind the loading screen, taps it like a finger would and watches its requests. */
    private suspend fun extract(activity: Activity, parent: ViewGroup, url: String): Stream? {
        val found = ConcurrentHashMap<String, Map<String, String>>()
        val web = WebView(activity)
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        web.settings.mediaPlaybackRequiresUserGesture = false
        web.isFocusable = false
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true)
        web.webChromeClient = WebChromeClient()
        var loaded = false
        web.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val address = request.url.toString()
                if (media.containsMatchIn(address)) found[address] = request.requestHeaders
                return null
            }
            // Ads try to replace the player page once it is up.
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) =
                request.isForMainFrame && loaded && request.url.host != android.net.Uri.parse(url).host
            override fun onPageFinished(view: WebView, address: String) { loaded = true }
        }
        parent.addView(web, 0, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        try {
            web.loadUrl(url)
            var quiet = 0
            for (tick in 1..60) {
                delay(500)
                if (found.isNotEmpty() && ++quiet >= 6) break
                if (found.isEmpty() && tick % 7 == 0) tap(web)
            }
            val best = found.keys.sortedBy { if (it.contains(".m3u8") || it.contains(".mpd")) 0 else 1 }.firstOrNull() ?: return null
            val headers = HashMap(found[best]!!)
            headers.remove("Range")
            if (headers["Referer"] == null) headers["Referer"] = url
            CookieManager.getInstance().getCookie(best)?.let { headers["Cookie"] = it }
            return Stream(best, headers)
        } finally {
            web.stopLoading()
            parent.removeView(web)
            web.destroy()
        }
    }

    private fun tap(web: WebView) {
        val time = SystemClock.uptimeMillis()
        for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
            val event = MotionEvent.obtain(time, time + 50, action, web.width / 2f, web.height / 2f, 0)
            web.dispatchTouchEvent(event)
            event.recycle()
        }
    }
}
