import UIKit
import WebKit

/// Loads a web player in a hidden web view and observes media requests made by the page.
@MainActor final class WebExtractor: NSObject, WKScriptMessageHandler, WKUIDelegate {
    private var found: [(url: URL, page: URL, hls: Bool)] = []

    func extract(_ url: URL) async -> Stream? {
        // Do not let a previous source's candidate leak into the next resolution attempt.
        found.removeAll(keepingCapacity: true)

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addUserScript(
            WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        config.userContentController.add(self, name: "media")

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: config)
        web.uiDelegate = self
        web.alpha = 0.01
        web.isUserInteractionEnabled = false
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.addSubview(web)

        defer {
            web.stopLoading()
            config.userContentController.removeScriptMessageHandler(forName: "media")
            web.removeFromSuperview()
        }

        web.load(URLRequest(url: url, timeoutInterval: 30))

        // Give ad overlays time to be dismissed and the actual player time to start.
        var lastCandidateCount = 0
        var stableTicks = 0
        for tick in 0..<60 {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return nil }

            if found.count == lastCandidateCount {
                stableTicks += 1
            } else {
                lastCandidateCount = found.count
                stableTicks = 0
            }

            // Once a media URL has appeared, allow a short quiet period for better candidates.
            if !found.isEmpty && stableTicks >= 6 { break }
            // Avoid waiting the full 30 seconds when the page never produces a media request.
            if tick >= 20 && found.isEmpty, web.url == nil { break }
        }

        let agent = (try? await web.evaluateJavaScript("navigator.userAgent") as? String) ?? ""
        let cookies = await config.websiteDataStore.httpCookieStore.allCookies()

        // Prefer HLS, then direct video files. Try all candidates because some sites request
        // thumbnail/preview media before the real stream.
        let candidates = found.filter(\.hls) + found.filter { !$0.hls }
        for item in candidates {
            let origin = "\(item.page.scheme ?? "https")://\(item.page.host() ?? "")"
            var headers = [
                "Referer": item.page.absoluteString,
                "Origin": origin,
                "User-Agent": agent
            ]
            if let host = item.url.host {
                let matchingCookies = cookies.filter { cookie in
                    host == cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")) ||
                    host.hasSuffix("." + cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                }
                if !matchingCookies.isEmpty {
                    headers["Cookie"] = matchingCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                }
            }

            let stream = Stream(url: item.url, hls: item.hls, headers: headers, cookies: cookies)
            if (try? await stream.asset.load(.isPlayable)) == true { return stream }
        }
        return nil
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let url = (body["url"] as? String).flatMap({ URL(string: $0) }),
              let page = (body["page"] as? String).flatMap({ URL(string: $0) }),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              !found.contains(where: { $0.url == url }) else { return }
        found.append((url, page, body["hls"] as? Bool ?? false))
    }

    // Block ad popups. The injected script also neutralizes window.open and _blank links.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        nil
    }

    private static let script = #"""
    (function () {
      if (window.__reelboxObserverInstalled) return;
      window.__reelboxObserverInstalled = true;

      function send(value, isHls) {
        if (!value) return;
        var url;
        try { url = new URL(value, location.href); } catch (e) { return; }
        if (url.protocol !== 'http:' && url.protocol !== 'https:') return;
        var text = url.href;
        var hls = !!isHls || /\.m3u8(?:[?#]|$)/i.test(text);
        var video = /\.(?:mp4|m4v|mov|webm)(?:[?#]|$)/i.test(text);
        if (hls || video) {
          window.webkit.messageHandlers.media.postMessage({
            url: text, page: location.href, hls: hls
          });
        }
      }

      function inspectResponse(response) {
        if (!response) return;
        var type = '';
        try { type = response.headers.get('content-type') || ''; } catch (e) {}
        send(response.url, /mpegurl|vnd\.apple\.mpegurl/i.test(type));
      }

      var originalFetch = window.fetch;
      if (originalFetch) {
        window.fetch = function () {
          var input = arguments[0];
          send(input && input.url ? input.url : String(input));
          return originalFetch.apply(this, arguments).then(function (response) {
            inspectResponse(response);
            return response;
          });
        };
      }

      var originalOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (method, url) {
        send(String(url));
        this.addEventListener('load', function () {
          var type = '';
          try { type = this.getResponseHeader('content-type') || ''; } catch (e) {}
          send(this.responseURL, /mpegurl|vnd\.apple\.mpegurl/i.test(type));
        });
        return originalOpen.apply(this, arguments);
      };

      // Most embedded players open ads in a new tab/window. Keep those navigations
      // from replacing the player page or spawning an unobservable WKWebView.
      try {
        window.open = function () { return null; };
        document.addEventListener('click', function (event) {
          var link = event.target && event.target.closest ? event.target.closest('a[target="_blank"]') : null;
          if (link) {
            event.preventDefault();
            event.stopImmediatePropagation();
          }
        }, true);
      } catch (e) {}

      function visible(element) {
        if (!element || !element.getBoundingClientRect) return false;
        var rect = element.getBoundingClientRect();
        var style = getComputedStyle(element);
        return rect.width > 0 && rect.height > 0 &&
          style.display !== 'none' && style.visibility !== 'hidden' &&
          Number(style.opacity || 1) > 0.05;
      }

      function cleanAdOverlays() {
        // Remove obvious ad/pop-up layers only; never remove a node containing the player.
        var selectors = [
          '[id*="popup" i]', '[class*="popup" i]',
          '[id*="advert" i]', '[class*="advert" i]',
          '[id*="ad-overlay" i]', '[class*="ad-overlay" i]',
          '[id*="modal-ad" i]', '[class*="modal-ad" i]',
          '[class*="overlay-ad" i]', '[id*="overlay-ad" i]'
        ];
        document.querySelectorAll(selectors.join(',')).forEach(function (node) {
          if (node.querySelector('video, audio, iframe')) return;
          if (!visible(node)) return;
          node.style.setProperty('pointer-events', 'none', 'important');
          node.style.setProperty('visibility', 'hidden', 'important');
        });

        var closeSelectors = [
          'button[aria-label*="close" i]', 'button[title*="close" i]',
          '[role="button"][aria-label*="close" i]',
          '.close', '.close-button', '.popup-close', '.ad-close',
          '[class*="close-ad" i]', '[id*="close-ad" i]'
        ];
        document.querySelectorAll(closeSelectors.join(',')).forEach(function (button) {
          if (visible(button) && !button.closest('video')) {
            try { button.click(); } catch (e) {}
          }
        });
      }

      function inspectPlayer() {
        cleanAdOverlays();

        document.querySelectorAll('video').forEach(function (video) {
          send(video.currentSrc || video.src, false);
          video.querySelectorAll('source').forEach(function (source) { send(source.src, false); });
          try {
            video.muted = true;
            if (video.paused) {
              var play = video.play();
              if (play && play.catch) play.catch(function () {});
            }
          } catch (e) {}
        });

        document.querySelectorAll('source').forEach(function (source) { send(source.src, false); });

        // Resource timing catches media loaded by player libraries that bypass fetch/XHR hooks.
        try {
          performance.getEntriesByType('resource').forEach(function (entry) {
            send(entry.name, false);
          });
        } catch (e) {}
      }

      var observer = new MutationObserver(function () { inspectPlayer(); });
      function start() {
        try { observer.observe(document.documentElement, { childList: true, subtree: true, attributes: true }); } catch (e) {}
        inspectPlayer();
        setInterval(inspectPlayer, 1000);
      }
      if (document.documentElement) start();
      else document.addEventListener('DOMContentLoaded', start, { once: true });
    })();
    """#
}
