import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

/// Native iOS Google OAuth 2.0 (PKCE) using ASWebAuthenticationSession.
/// Persists access token + refresh token in UserDefaults so sync happens silently
/// without repeatedly prompting the consent screen.
final class GoogleAuthManager: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleAuthManager()

    private let iosClientId = "733431552935-nurvc4k6qv81fvbi0mstq8419o6h751k.apps.googleusercontent.com"
    private let callbackScheme = "com.googleusercontent.apps.733431552935-nurvc4k6qv81fvbi0mstq8419o6h751k"
    private var redirectURI: String { "\(callbackScheme):/oauth2redirect" }
    private let scopes = "https://www.googleapis.com/auth/drive.appdata https://www.googleapis.com/auth/userinfo.profile https://www.googleapis.com/auth/userinfo.email"
    private let refreshTokenKey = "hs_timer_google_refresh_token_v1"
    private let accessTokenKey = "hs_timer_google_access_token_v2"
    private let expiresAtKey = "hs_timer_google_expires_at_v2"
    private let profileKey = "hs_timer_google_profile_v2"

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

    func signIn(from window: UIWindow?, completion: @escaping ([String: Any]) -> Void) {
        self.presentationAnchorWindow = window
        let verifier = generateCodeVerifier()
        let challenge = generateCodeChallenge(from: verifier)
        let state = UUID().uuidString

        let hasRefresh = !(UserDefaults.standard.string(forKey: refreshTokenKey) ?? "").isEmpty

        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        var items = [
            URLQueryItem(name: "client_id", value: iosClientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "state", value: state)
        ]
        // Only force consent when we have no refresh token yet; otherwise avoid re-showing the consent warning
        if !hasRefresh {
            items.append(URLQueryItem(name: "prompt", value: "consent"))
        } else {
            items.append(URLQueryItem(name: "prompt", value: "select_account"))
        }
        comps.queryItems = items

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
                  let qItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  let code = qItems.first(where: { $0.name == "code" })?.value else {
                completion(["error": "no_code"])
                return
            }
            self.exchangeCode(code: code, verifier: verifier, completion: completion)
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.activeSession = session
        session.start()
    }

    func refreshIfAvailable(silent: Bool, completion: @escaping ([String: Any]?) -> Void) {
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        // Reuse cached valid access token (>3 min left) without hitting the network
        if let cachedToken = UserDefaults.standard.string(forKey: accessTokenKey),
           !cachedToken.isEmpty {
            let cachedExp = UserDefaults.standard.double(forKey: expiresAtKey)
            if cachedExp > nowMs + 180_000 {
                var payload: [String: Any] = [
                    "accessToken": cachedToken,
                    "expiresAt": cachedExp,
                    "silent": silent
                ]
                if let cachedProfile = loadCachedProfile() {
                    payload["profile"] = cachedProfile
                }
                completion(payload)
                return
            }
        }

        guard let refreshToken = UserDefaults.standard.string(forKey: refreshTokenKey), !refreshToken.isEmpty else {
            completion(nil)
            return
        }

        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let params = [
            "client_id": iosClientId,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ]
        req.httpBody = formEncode(params)

        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let accessToken = json["access_token"] as? String else {
                // If refresh token was revoked/expired (e.g. Google Testing 7-day cap), clear it cleanly
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let err = json["error"] as? String,
                   err == "invalid_grant" {
                    UserDefaults.standard.removeObject(forKey: self?.refreshTokenKey ?? "")
                    UserDefaults.standard.removeObject(forKey: self?.accessTokenKey ?? "")
                    UserDefaults.standard.removeObject(forKey: self?.expiresAtKey ?? "")
                }
                completion(nil)
                return
            }

            let expiresIn = (json["expires_in"] as? Double) ?? 3500
            let expiresAt = (Date().timeIntervalSince1970 + expiresIn - 60) * 1000
            UserDefaults.standard.set(accessToken, forKey: self.accessTokenKey)
            UserDefaults.standard.set(expiresAt, forKey: self.expiresAtKey)

            self.fetchProfile(accessToken: accessToken) { profile in
                let finalProfile = profile ?? self.loadCachedProfile()
                if let finalProfile = finalProfile {
                    self.saveCachedProfile(finalProfile)
                }
                var payload: [String: Any] = [
                    "accessToken": accessToken,
                    "expiresAt": expiresAt,
                    "silent": silent
                ]
                if let finalProfile = finalProfile { payload["profile"] = finalProfile }
                completion(payload)
            }
        }.resume()
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: refreshTokenKey)
        UserDefaults.standard.removeObject(forKey: accessTokenKey)
        UserDefaults.standard.removeObject(forKey: expiresAtKey)
        UserDefaults.standard.removeObject(forKey: profileKey)
    }

    private func saveCachedProfile(_ profile: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: profile) {
            UserDefaults.standard.set(data, forKey: profileKey)
        }
    }

    private func loadCachedProfile() -> [String: Any]? {
        guard let data = UserDefaults.standard.data(forKey: profileKey),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return dict
    }

    private func exchangeCode(code: String, verifier: String, completion: @escaping ([String: Any]) -> Void) {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let params = [
            "client_id": iosClientId,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI
        ]
        req.httpBody = formEncode(params)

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
            UserDefaults.standard.set(accessToken, forKey: self.accessTokenKey)
            UserDefaults.standard.set(expiresAt, forKey: self.expiresAtKey)

            self.fetchProfile(accessToken: accessToken) { profile in
                if let profile = profile { self.saveCachedProfile(profile) }
                var payload: [String: Any] = [
                    "accessToken": accessToken,
                    "expiresAt": expiresAt,
                    "silent": false
                ]
                if let profile = profile { payload["profile"] = profile }
                completion(payload)
            }
        }.resume()
    }

    private func fetchProfile(accessToken: String, completion: @escaping ([String: Any]?) -> Void) {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v3/userinfo")!)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(nil)
                return
            }
            completion([
                "name": (json["name"] as? String) ?? (json["email"] as? String) ?? "Google User",
                "email": (json["email"] as? String) ?? "",
                "picture": (json["picture"] as? String) ?? ""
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
        var bytes = [UInt8](repeating: 0, count: 32)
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
