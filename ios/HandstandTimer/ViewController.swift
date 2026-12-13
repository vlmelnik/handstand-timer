import UIKit
import WebKit

final class ViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {
    private var webView: WKWebView!

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 9/255, green: 9/255, blue: 11/255, alpha: 1)

        // Ensure background scheduler singleton is initialized before first background transition
        _ = BackgroundTimerScheduler.shared

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let contentController = WKUserContentController()
        contentController.add(self, name: "handstandNative")
        config.userContentController = contentController

        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = view.backgroundColor
        webView.scrollView.backgroundColor = view.backgroundColor
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.showsVerticalScrollIndicator = false
        view.addSubview(webView)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppForeground),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )

        loadBundledApp()
    }

    @objc private func handleAppForeground() {
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.onNativeResume && window.onNativeResume();", completionHandler: nil)
        }
    }

    private func loadBundledApp() {
        if let htmlURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web") {
            let dirURL = htmlURL.deletingLastPathComponent()
            webView.loadFileURL(htmlURL, allowingReadAccessTo: dirURL)
        } else if let htmlURL = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "handstandNative",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }

        switch type {
        case "setWakeLock":
            let enabled = (body["enabled"] as? Bool) ?? false
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = enabled
            }

        case "playCue":
            let cue = (body["cue"] as? String) ?? "beepWork"
            let volume = Float((body["volume"] as? Double) ?? 0.85)
            AudioCueEngine.shared.play(cue: cue, volume: volume)

        case "syncTimerSchedule":
            let isRunning = (body["isRunning"] as? Bool) ?? false
            let volume = Float((body["volume"] as? Double) ?? 0.80)
            let isMuted = (body["isMuted"] as? Bool) ?? false
            let phases = (body["phases"] as? [[String: Any]]) ?? []
            BackgroundTimerScheduler.shared.updateSchedule(
                isRunning: isRunning,
                volume: volume,
                isMuted: isMuted,
                rawPhases: phases
            )

        case "openExternalUrl":
            let primaryStr = (body["url"] as? String) ?? ""
            let fallbackStr = (body["fallback"] as? String) ?? ""
            DispatchQueue.main.async {
                if let url = URL(string: primaryStr), UIApplication.shared.canOpenURL(url) {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                } else if let fb = URL(string: fallbackStr) {
                    UIApplication.shared.open(fb, options: [:], completionHandler: nil)
                }
            }

        case "googleSignIn":
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                GoogleAuthManager.shared.signIn(from: self.view.window) { payload in
                    self.sendCallbackToJS("onNativeGoogleAuth", payload)
                }
            }

        case "googleRefreshToken":
            GoogleAuthManager.shared.refreshIfAvailable(silent: true) { [weak self] payload in
                if let payload = payload {
                    self?.sendCallbackToJS("onNativeGoogleAuth", payload)
                }
            }

        case "googleSignOut":
            GoogleAuthManager.shared.signOut()

        case "spotifySignIn":
            let clientId = (body["clientId"] as? String) ?? ""
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                SpotifyAuthManager.shared.signIn(clientId: clientId, from: self.view.window) { payload in
                    self.sendCallbackToJS("onNativeSpotifyAuth", payload)
                }
            }

        case "spotifyRefreshToken":
            SpotifyAuthManager.shared.refreshIfAvailable(silent: true) { [weak self] payload in
                if let payload = payload {
                    self?.sendCallbackToJS("onNativeSpotifyAuth", payload)
                }
            }

        case "spotifySignOut":
            SpotifyAuthManager.shared.signOut()

        case "ready":
            GoogleAuthManager.shared.refreshIfAvailable(silent: true) { [weak self] payload in
                if let payload = payload {
                    self?.sendCallbackToJS("onNativeGoogleAuth", payload)
                }
            }
            SpotifyAuthManager.shared.refreshIfAvailable(silent: true) { [weak self] payload in
                if let payload = payload {
                    self?.sendCallbackToJS("onNativeSpotifyAuth", payload)
                }
            }

        default:
            break
        }
    }

    private func sendCallbackToJS(_ fnName: String, _ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let jsonString = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView.evaluateJavaScript("window.\(fnName) && window.\(fnName)(\(jsonString));", completionHandler: nil)
        }
    }
}
