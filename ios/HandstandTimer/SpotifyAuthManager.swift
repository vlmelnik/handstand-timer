import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

/// Native iOS Spotify OAuth 2.0 (PKCE) via ASWebAuthenticationSession.
/// Allows controlling the real Spotify app (Play/Pause/Next/Prev + Now Playing track/art)
/// directly from Handstand Timer without requiring a backend or client secret.
final class SpotifyAuthManager: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = SpotifyAuthManager()

    private let defaultClientId = "65520ef42aff4689ae29cbb5f9283c6a"
    private let callbackScheme = "handstandtimer"
    private let redirectURI = "handstandtimer://spotify-callback"
    private let scopes = "user-read-playback-state user-modify-playback-state user-read-currently-playing"
    private let refreshTokenKey = "hs_timer_spotify_refresh_token_v1"
    private let clientIdKey = "hs_timer_spotify_client_id_v1"

    private var activeSession: ASWebAuthenticationSession?
    private weak var presentationAnchorWindow: UIWindow?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let win = presentationAnchorWindow { return win }
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let win = scene.windows.first {
            return win
        }
        return UIWindow()
    }

    func signIn(clientId: String, from window: UIWindow?, completion: @escaping ([String: Any]) -> Void) {
        let raw = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = raw.isEmpty ? defaultClientId : raw
        UserDefaults.standard.set(trimmed, forKey: clientIdKey)
        self.presentationAnchorWindow = window

        let verifier = generateCodeVerifier()
        let challenge = generateCodeChallenge(from: verifier)
        let state = UUID().uuidString

        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: trimmed),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state)
        ]

        guard let authURL = comps.url else {
            completion(["error": "invalid_url"])
            return
        }

        let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: callbackScheme) { [weak self] callbackURL, error in
            guard let self = self else { return }
            self.activeSession = nil
            if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                completion(["error": "cancelled"])
                return
            }
            guard let url = callbackURL,
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  let code = items.first(where: { $0.name == "code" })?.value else {
                completion(["error": "no_code"])
                return
            }
            self.exchangeCode(clientId: trimmed, code: code, verifier: verifier, completion: completion)
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.activeSession = session
        session.start()
    }

    func refreshIfAvailable(silent: Bool, completion: @escaping ([String: Any]?) -> Void) {
        guard let clientId = UserDefaults.standard.string(forKey: clientIdKey), !clientId.isEmpty,
              let refreshToken = UserDefaults.standard.string(forKey: refreshTokenKey), !refreshToken.isEmpty else {
            completion(nil)
            return
        }
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = formEncode([
            "client_id": clientId,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ])

        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let accessToken = json["access_token"] as? String else {
                completion(nil)
                return
            }
            if let newRefresh = json["refresh_token"] as? String, !newRefresh.isEmpty {
                UserDefaults.standard.set(newRefresh, forKey: self.refreshTokenKey)
            }
            let expiresIn = (json["expires_in"] as? Double) ?? 3500
            let expiresAt = (Date().timeIntervalSince1970 + expiresIn - 60) * 1000
            completion([
                "accessToken": accessToken,
                "expiresAt": expiresAt,
                "silent": silent
            ])
        }.resume()
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: refreshTokenKey)
    }

    private func exchangeCode(clientId: String, code: String, verifier: String, completion: @escaping ([String: Any]) -> Void) {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = formEncode([
            "client_id": clientId,
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "code_verifier": verifier
        ])

        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let accessToken = json["access_token"] as? String else {
                completion(["error": "token_exchange_failed"])
                return
            }
            if let refresh = json["refresh_token"] as? String, !refresh.isEmpty {
                UserDefaults.standard.set(refresh, forKey: self.refreshTokenKey)
            }
            let expiresIn = (json["expires_in"] as? Double) ?? 3500
            let expiresAt = (Date().timeIntervalSince1970 + expiresIn - 60) * 1000
            completion([
                "accessToken": accessToken,
                "expiresAt": expiresAt,
                "silent": false
            ])
        }.resume()
    }

    private func formEncode(_ params: [String: String]) -> Data? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let str = params.map { k, v in
            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
        return str.data(using: .utf8)
    }

    private func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func generateCodeChallenge(from verifier: String) -> String {
        let hash = SHA256.hash(data: Data(verifier.utf8))
        return Data(hash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
