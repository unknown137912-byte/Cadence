import AppKit
import Foundation
import Observation
import SwiftUI
import WebKit

/// Full-length YouTube Music playback is delegated to the official music
/// website inside WebKit. This intentionally avoids stream extraction,
/// decryption, or downloading of subscription media.
@MainActor
@Observable
final class YouTubeMusicWebPlayer: NSObject {
    private(set) var webView: WKWebView?
    private(set) var isReady = false
    private(set) var lastError: String?

    @ObservationIgnored var onTimeUpdate: ((Double, Double, Bool) -> Void)?
    @ObservationIgnored var onEnded: (() -> Void)?
    @ObservationIgnored var onFailure: ((String) -> Void)?
    @ObservationIgnored private var pendingVideoID: String?
    @ObservationIgnored private var volume: Double = 0.8

    private static let messageHandlerName = "cadenceMusicPlayer"

    func attach(to container: NSView) {
        let webView: WKWebView
        if let existing = self.webView {
            webView = existing
        } else {
            let configuration = YouTubeMusicWebKitSession.shared.makeConfiguration()
            configuration.userContentController.add(self, name: Self.messageHandlerName)
            configuration.userContentController.addUserScript(
                WKUserScript(source: Self.bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
            webView = WKWebView(frame: container.bounds, configuration: configuration)
            webView.customUserAgent = YouTubeMusicWebKitSession.userAgent
            webView.navigationDelegate = self
            #if DEBUG
            webView.isInspectable = true
            #endif
            self.webView = webView
        }
        if webView.superview !== container {
            webView.removeFromSuperview()
            container.addSubview(webView)
        }
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        if webView.url == nil {
            let initialURL = pendingVideoID.flatMap { watchURL(videoID: $0) }
                ?? URL(string: YouTubeMusicWebKitSession.musicOrigin)
            if let initialURL { webView.load(URLRequest(url: initialURL)) }
        }
    }

    func play(videoID: String, volume: Double) {
        self.volume = min(max(volume, 0), 1)
        pendingVideoID = videoID
        lastError = nil
        guard let url = watchURL(videoID: videoID) else {
            fail("Could not open this YouTube Music track.")
            return
        }
        guard let webView else { return }
        let currentURLComponents = webView.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let currentVideoID = currentURLComponents?.queryItems?.first(where: { $0.name == "v" })?.value
        if webView.url?.host == "music.youtube.com", webView.url?.path == "/watch", currentVideoID == videoID {
            evaluate("window.__cadenceMusicPlayer?.play()")
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    func play() { evaluate("window.__cadenceMusicPlayer?.play()") }
    func pause() { evaluate("window.__cadenceMusicPlayer?.pause()") }
    func seek(to seconds: Double) {
        evaluate("window.__cadenceMusicPlayer?.seek(\(max(0, seconds)))")
    }
    func setVolume(_ value: Double) {
        volume = min(max(value, 0), 1)
        evaluate("window.__cadenceMusicPlayer?.setVolume(\(volume))")
    }

    func stop() {
        pendingVideoID = nil
        pause()
        onTimeUpdate?(0, 0, false)
    }

    func signOutAndStop() async {
        stop()
        await YouTubeMusicWebKitSession.shared.clearAuthenticationCookies()
        if let webView, let url = URL(string: YouTubeMusicWebKitSession.musicOrigin) {
            webView.load(URLRequest(url: url))
        }
    }

    private func evaluate(_ script: String) {
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }

    private func watchURL(videoID: String) -> URL? {
        var components = URLComponents(string: "https://music.youtube.com/watch")
        components?.queryItems = [URLQueryItem(name: "v", value: videoID)]
        return components?.url
    }

    private func fail(_ message: String) {
        lastError = message
        onFailure?(message)
    }

    private static let bridgeScript = #"""
    (() => {
      if (window.__cadenceMusicPlayerInstalled) return;
      window.__cadenceMusicPlayerInstalled = true;
      let activeVideo = null;
      const send = (type, extra = {}) => {
        try { window.webkit.messageHandlers.cadenceMusicPlayer.postMessage({ type, ...extra }); } catch (_) {}
      };
      const findVideo = (root) => {
        if (!root) return null;
        const direct = root.querySelector && root.querySelector('video');
        if (direct) return direct;
        const elements = root.querySelectorAll ? root.querySelectorAll('*') : [];
        for (const element of elements) {
          if (element.shadowRoot) {
            const nested = findVideo(element.shadowRoot);
            if (nested) return nested;
          }
        }
        return null;
      };
      const publish = () => {
        const video = activeVideo || findVideo(document);
        if (!video) return;
        send('state', {
          currentTime: Number(video.currentTime) || 0,
          duration: Number.isFinite(video.duration) ? video.duration : 0,
          isPlaying: !video.paused && !video.ended,
          ended: Boolean(video.ended),
          videoURL: video.currentSrc || video.src || ''
        });
      };
      let lastBind = 0;
      const bind = (force = false) => {
        const now = Date.now();
        if (!force && now - lastBind < 400) return;
        lastBind = now;
        const video = findVideo(document);
        if (!video || video === activeVideo) return;
        activeVideo = video;
        send('ready', {});
        ['play', 'playing', 'pause', 'waiting', 'loadedmetadata', 'durationchange', 'timeupdate', 'ended', 'error'].forEach((eventName) => {
          video.addEventListener(eventName, () => {
            if (eventName === 'error') send('error', { message: 'YouTube Music could not play this item.' });
            publish();
            if (eventName === 'ended') send('ended', {});
          });
        });
        publish();
      };
      window.__cadenceMusicPlayer = {
        play: () => {
          bind(true);
          if (!activeVideo) return;
          const attempt = () => {
            const video = activeVideo;
            if (!video) return;
            video.play().catch((error) => {
              if (!error || error.name === 'AbortError') return;
              if (error.name === 'NotAllowedError') {
                send('error', { message: 'Playback was blocked by the website. Press Play again.' });
              } else {
                send('error', { message: 'YouTube Music could not play this item.' });
              }
            });
          };
          if (activeVideo.readyState >= 2) attempt();
          else activeVideo.addEventListener('canplay', attempt, { once: true });
        },
        pause: () => { bind(true); if (activeVideo) activeVideo.pause(); },
        seek: (seconds) => { bind(true); if (activeVideo && Number.isFinite(seconds)) activeVideo.currentTime = seconds; },
        setVolume: (value) => { bind(true); if (activeVideo) activeVideo.volume = Math.min(1, Math.max(0, Number(value) || 0)); }
      };
      const observer = new MutationObserver(() => bind());
      observer.observe(document.documentElement || document, { childList: true, subtree: true });
      window.setInterval(bind, 750);
      bind();
    })();
    """#
}

extension YouTubeMusicWebPlayer: WKScriptMessageHandler, WKNavigationDelegate {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageHandlerName,
              message.frameInfo.isMainFrame,
              let webView, webView.url?.scheme == "https",
              webView.url?.host?.lowercased() == "music.youtube.com",
              let payload = message.body as? [String: Any],
              let type = payload["type"] as? String else { return }
        switch type {
        case "ready":
            if pendingVideoID != nil {
                setVolume(volume)
                play()
            }
        case "state":
            let reportedCurrent = payload["currentTime"] as? Double ?? 0
            let reportedDuration = payload["duration"] as? Double ?? 0
            let current = reportedCurrent.isFinite ? max(0, reportedCurrent) : 0
            let duration = reportedDuration.isFinite ? max(0, reportedDuration) : 0
            let playing = payload["isPlaying"] as? Bool ?? false
            isReady = duration > 0
            onTimeUpdate?(current, duration, playing)
        case "ended":
            onEnded?()
        case "error":
            fail(payload["message"] as? String ?? "YouTube Music playback failed.")
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView.url?.host?.lowercased() == "music.youtube.com" else { return }
        isReady = true
        setVolume(volume)
        if pendingVideoID != nil { play() }
    }

    func webView(_ webView: WKWebView, webContentProcessDidTerminate: WKWebView) {
        // WebKit killed the page process (e.g. under memory pressure from the
        // music site). Reload instead of leaving a blank, dead player.
        let url = webView.url
            ?? pendingVideoID.flatMap { watchURL(videoID: $0) }
            ?? URL(string: YouTubeMusicWebKitSession.musicOrigin)
        if let url { webView.load(URLRequest(url: url)) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    private func report(_ error: Error) {
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled else { return }
        fail("YouTube Music could not load: \(error.localizedDescription)")
    }
}

struct YouTubeMusicPlayerHost: NSViewRepresentable {
    let player: YouTubeMusicWebPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        player.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        player.attach(to: nsView)
    }
}
