import UIKit
import WebKit

/// Loads a web player in a hidden web view and catches the video URL it requests.
@MainActor final class WebExtractor: NSObject, WKScriptMessageHandler, WKUIDelegate {
    private var found: [(url: URL, page: URL, hls: Bool)] = []

    func extract(_ url: URL) async -> Stream? {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController.add(self, name: "media")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: config)
        web.uiDelegate = self
        web.alpha = 0.01
        web.isUserInteractionEnabled = false
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.addSubview(web)
        defer {
            web.stopLoading()
            web.loadHTMLString("", baseURL: nil)
            config.userContentController.removeScriptMessageHandler(forName: "media")
            web.removeFromSuperview()
        }
        web.load(URLRequest(url: url))

        var hlsTicks = 0
        for tick in 0..<40 {
            try? await Task.sleep(for: .milliseconds(500))
            if found.contains(where: \.hls) { hlsTicks += 1 }
            if hlsTicks > 3 || (!found.isEmpty && tick > 16) { break }
        }

        let agent = (try? await web.evaluateJavaScript("navigator.userAgent") as? String) ?? ""
        let cookies = await config.websiteDataStore.httpCookieStore.allCookies()
        for item in found.filter(\.hls) + found.filter({ !$0.hls }) {
            let origin = "\(item.page.scheme ?? "https")://\(item.page.host() ?? "")"
            let stream = Stream(url: item.url, hls: item.hls,
                                headers: ["Referer": origin + "/", "Origin": origin, "User-Agent": agent],
                                cookies: cookies)
            if (try? await stream.asset.load(.isPlayable)) == true { return stream }
        }
        return nil
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let url = (body["url"] as? String).flatMap({ URL(string: $0) }),
              let page = (body["page"] as? String).flatMap({ URL(string: $0) }),
              url.scheme?.hasPrefix("http") == true,
              !found.contains(where: { $0.url == url }) else { return }
        found.append((url, page, body["hls"] as? Bool ?? false))
    }

    // Block popups.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }

    private static let script = #"""
    (function () {
      function send(u, isHls) {
        try { u = new URL(u, location.href).href } catch (e) { return }
        var hls = isHls || /\.m3u8(\?|#|$)/i.test(u);
        if (hls || /\.(mp4|m4v|mov)(\?|#|$)/i.test(u))
          window.webkit.messageHandlers.media.postMessage({ url: u, page: location.href, hls: hls });
      }
      function check(u, type) { send(u, /mpegurl/i.test(type || '')) }
      var f = window.fetch;
      window.fetch = function (input) {
        send(input && input.url ? input.url : String(input));
        return f.apply(this, arguments).then(function (r) { check(r.url, r.headers.get('content-type')); return r });
      };
      var open = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (m, u) {
        send(String(u));
        this.addEventListener('load', function () { check(this.responseURL, this.getResponseHeader('content-type')) });
        return open.apply(this, arguments);
      };
      setInterval(function () {
        var videos = document.querySelectorAll('video'), playing = false;
        videos.forEach(function (v) {
          v.muted = true;
          if (!v.paused) playing = true; else v.play().catch(function () {});
        });
        document.querySelectorAll('video, source').forEach(function (v) { if (v.src) send(v.currentSrc || v.src) });
        performance.getEntriesByType('resource').forEach(function (e) { send(e.name) });
        if (!playing) {
          var b = document.querySelector('[class*=play i]:not(video), [id*=play i]:not(video), [aria-label*=play i]');
          if (b && b.click) b.click();
        }
      }, 1500);
    })();
    """#
}
