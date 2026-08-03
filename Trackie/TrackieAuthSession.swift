import AuthenticationServices
import CryptoKit
import FirebaseAuth
import Foundation
import Security
import UIKit

struct TrackieUserProfile: Equatable, Sendable {
    let uid: String
    let email: String?
    let displayName: String?
    let providerIDs: [String]

    var preferredName: String {
        if let displayName, !displayName.isEmpty {
            return displayName
        }
        if let email, let first = email.split(separator: "@").first {
            return String(first)
        }
        return "Trackie user"
    }
}

@MainActor
@Observable
final class TrackieAuthSession {
    private(set) var profile: TrackieUserProfile?
    private(set) var isRestoring = true
    private(set) var isWorking = false
    private(set) var errorMessage: String?

    private var authListener: AuthStateDidChangeListenerHandle?
    private var currentAppleNonce: String?
    private let googleIdentity = GoogleIdentityOAuth()

    var isSignedIn: Bool { profile != nil }

    init() {
        authListener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                self?.profile = user.map(Self.profile(from:))
                self?.isRestoring = false
                self?.isWorking = false
            }
        }
    }

    func signInWithGoogle() async {
        isWorking = true
        errorMessage = nil
        do {
            let tokens = try await googleIdentity.signIn()
            let credential = GoogleAuthProvider.credential(
                withIDToken: tokens.idToken,
                accessToken: tokens.accessToken
            )
            _ = try await Auth.auth().signIn(with: credential)
        } catch let error as ASWebAuthenticationSessionError
            where error.code == .canceledLogin {
            isWorking = false
        } catch {
            isWorking = false
            errorMessage = Self.friendlyMessage(for: error)
        }
    }

    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = Self.randomNonce()
        currentAppleNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = Self.sha256(nonce)
    }

    func completeAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        isWorking = true
        errorMessage = nil

        do {
            let authorization = try result.get()
            guard let appleCredential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let nonce = currentAppleNonce,
                  let tokenData = appleCredential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8)
            else {
                throw TrackieAuthError.invalidAppleCredential
            }

            let credential = OAuthProvider.appleCredential(
                withIDToken: idToken,
                rawNonce: nonce,
                fullName: appleCredential.fullName
            )
            _ = try await Auth.auth().signIn(with: credential)
            currentAppleNonce = nil
        } catch let error as ASAuthorizationError where error.code == .canceled {
            isWorking = false
            currentAppleNonce = nil
        } catch {
            isWorking = false
            currentAppleNonce = nil
            errorMessage = Self.friendlyMessage(for: error)
        }
    }

    func signOut() throws {
        try Auth.auth().signOut()
        profile = nil
        errorMessage = nil
    }

    func deleteAccount() async throws {
        guard let user = Auth.auth().currentUser else {
            throw TrackieAuthError.notSignedIn
        }
        try await user.delete()
        profile = nil
    }

    func showError(_ message: String) {
        errorMessage = message
    }

    func clearError() {
        errorMessage = nil
    }

    private static func profile(from user: FirebaseAuth.User) -> TrackieUserProfile {
        TrackieUserProfile(
            uid: user.uid,
            email: user.email,
            displayName: user.displayName,
            providerIDs: user.providerData.map(\.providerID)
        )
    }

    private static func friendlyMessage(for error: Error) -> String {
        let nsError = error as NSError
        let diagnosticText = [
            nsError.localizedDescription,
            nsError.localizedFailureReason ?? "",
            String(describing: nsError.userInfo)
        ]
        .joined(separator: " ")

#if DEBUG
        print(
            "Trackie Firebase Auth error "
            + "[\(nsError.domain):\(nsError.code)] "
            + diagnosticText
        )
#endif

        if diagnosticText.localizedCaseInsensitiveContains("CONFIGURATION_NOT_FOUND") {
            return "Firebase Authentication is not enabled yet. In Firebase, open Security → Authentication, press Get started, then enable Google under Sign-in method."
        }

        if nsError.domain == AuthErrorDomain {
            switch AuthErrorCode(rawValue: nsError.code) {
            case .operationNotAllowed:
                return "This sign-in method still needs to be enabled in the Firebase console."
            case .networkError:
                return "Trackie could not reach Firebase. Check your connection and try again."
            case .accountExistsWithDifferentCredential:
                return "An account already exists with the other sign-in method. Sign in that way first, then link this account in Settings."
            case .requiresRecentLogin:
                return "Please sign out and sign in again before making this account change."
            default:
                break
            }
        }
        return error.localizedDescription
    }

    private static func randomNonce(length: Int = 32) -> String {
        precondition(length > 0)
        let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remaining = length

        while remaining > 0 {
            var random: UInt8 = 0
            guard SecRandomCopyBytes(kSecRandomDefault, 1, &random) == errSecSuccess else {
                fatalError("Unable to generate a secure Apple sign-in nonce.")
            }
            if Int(random) < characters.count {
                result.append(characters[Int(random)])
                remaining -= 1
            }
        }
        return result
    }

    private static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

private enum TrackieAuthError: LocalizedError {
    case invalidAppleCredential
    case invalidGoogleResponse
    case missingGoogleConfiguration
    case notSignedIn

    var errorDescription: String? {
        switch self {
        case .invalidAppleCredential:
            "Apple did not return a usable sign-in credential."
        case .invalidGoogleResponse:
            "Google did not return a usable sign-in credential."
        case .missingGoogleConfiguration:
            "Trackie’s Google sign-in configuration is missing."
        case .notSignedIn:
            "No Trackie account is currently signed in."
        }
    }
}

@MainActor
private final class GoogleIdentityOAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    struct Tokens {
        let idToken: String
        let accessToken: String
    }

    private struct TokenResponse: Decodable {
        let idToken: String?
        let accessToken: String?
        let errorDescription: String?

        enum CodingKeys: String, CodingKey {
            case idToken = "id_token"
            case accessToken = "access_token"
            case errorDescription = "error_description"
        }
    }

    private var authSession: ASWebAuthenticationSession?

    private var clientID: String {
        Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String ?? ""
    }

    private var reversedClientID: String {
        clientID.split(separator: ".").reversed().joined(separator: ".")
    }

    func signIn() async throws -> Tokens {
        guard !clientID.isEmpty else {
            throw TrackieAuthError.missingGoogleConfiguration
        }

        let verifier = Self.randomURLSafe(length: 64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8)))
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let state = Self.randomURLSafe(length: 32)
        let redirect = reversedClientID + ":/oauthredirect"

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "include_granted_scopes", value: "true"),
            URLQueryItem(name: "prompt", value: "select_account")
        ]

        let callback = try await authenticate(url: components.url!)
        let callbackItems = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems
        guard callbackItems?.first(where: { $0.name == "state" })?.value == state,
              let code = callbackItems?.first(where: { $0.name == "code" })?.value
        else {
            throw TrackieAuthError.invalidGoogleResponse
        }

        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form([
            "client_id": clientID,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirect
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            let value = try? JSONDecoder().decode(TokenResponse.self, from: data)
            throw NSError(
                domain: "Trackie.GoogleIdentity",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [
                    NSLocalizedDescriptionKey: value?.errorDescription ?? "Google sign-in failed."
                ]
            )
        }

        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let idToken = token.idToken, let accessToken = token.accessToken else {
            throw TrackieAuthError.invalidGoogleResponse
        }
        return Tokens(idToken: idToken, accessToken: accessToken)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) {
            return window
        }
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else {
            preconditionFailure("Google sign-in requires an active window scene.")
        }
        return ASPresentationAnchor(windowScene: scene)
    }

    private func authenticate(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: reversedClientID
            ) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: TrackieAuthError.invalidGoogleResponse)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            authSession = session
            session.start()
        }
    }

    private static func randomURLSafe(length: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            fatalError("Unable to generate a secure Google sign-in challenge.")
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func form(_ values: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return values
            .map {
                let key = $0.key.addingPercentEncoding(withAllowedCharacters: allowed)!
                let value = $0.value.addingPercentEncoding(withAllowedCharacters: allowed)!
                return "\(key)=\(value)"
            }
            .joined(separator: "&")
            .data(using: .utf8)!
    }
}
