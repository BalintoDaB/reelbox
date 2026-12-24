package com.balintodab.reelbox

import android.content.Context
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume

object StreamResolver {
    suspend fun resolve(context: Context, source: String): String? {
        if (source.matches(Regex("(?i)^https?://.*\\.(m3u8|mp4|m4v|mov|webm)([?#].*)?$"))) return source
        return withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { continuation ->
                val handler = Handler(Looper.getMainLooper())
                val web = WebView(context)
                val finished = AtomicBoolean(false)
                fun close(result: String?) {
                    if (!finished.compareAndSet(false, true)) return
                    handler.removeCallbacksAndMessages(web)
                    runCatching { web.stopLoading(); web.removeJavascriptInterface("Reelbox"); (web.parent as? android.view.ViewGroup)?.removeView(web); web.destroy() }
                    if (continuation.isActive) continuation.resume(result)
                }
                val bridge = object {
                    @JavascriptInterface fun found(value: String) {
                        if (value.startsWith("https://") || value.startsWith("http://")) handler.post { close(value) }
                    }
                }
                web.settings.javaScriptEnabled = true
                web.settings.domStorageEnabled = true
                web.settings.mediaPlaybackRequiresUserGesture = false
                web.webChromeClient = WebChromeClient()
                web.addJavascriptInterface(bridge, "Reelbox")
                web.webViewClient = object : WebViewClient() {
                    override fun onPageFinished(view: WebView, url: String) {
                        view.evaluateJavascript(SCRIPT, null)
                    }
                }
                val parent = (context as? android.app.Activity)?.window?.decorView as? android.view.ViewGroup
                parent?.addView(web, android.view.ViewGroup.LayoutParams(1,1))
                web.alpha = 0.01f
                web.loadUrl(source)
                val inspect = object : Runnable {
                    override fun run() {
                        if (finished.get()) return
                        web.evaluateJavascript("(()=>{document.querySelectorAll('video').forEach(v=>{if(v.currentSrc)Reelbox.found(v.currentSrc);v.querySelectorAll('source').forEach(s=>Reelbox.found(s.src))});performance.getEntriesByType('resource').forEach(e=>{if(/\\.(m3u8|mp4|m4v|mov|webm)([?#]|$)/i.test(e.name))Reelbox.found(e.name)})})()", null)
                        handler.postDelayed(this, 1000)
                    }
                }
                handler.postDelayed(inspect, 1000)
                handler.postDelayed({ close(null) }, 25_000)
                continuation.invokeOnCancellation { handler.post { close(null) } }
            }
        }
    }

    private const val SCRIPT = """
      (function(){
        function send(v){try{var u=new URL(v,location.href);if(/^https?:$/.test(u.protocol)&&/\\.(m3u8|mp4|m4v|mov|webm)([?#]|$)/i.test(u.href))Reelbox.found(u.href)}catch(e){}}
        var f=window.fetch;if(f)window.fetch=function(){send(arguments[0]?.url||arguments[0]);return f.apply(this,arguments).then(r=>{send(r.url);return r})};
        var o=XMLHttpRequest.prototype.open;XMLHttpRequest.prototype.open=function(m,u){send(u);this.addEventListener('load',()=>send(this.responseURL));return o.apply(this,arguments)};
        window.addEventListener('load',()=>document.querySelectorAll('video,source').forEach(v=>send(v.currentSrc||v.src)));
      })();
    """
}
