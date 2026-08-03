import AuthenticationServices
import CryptoKit
import Foundation
import Security
import SwiftUI
import UIKit

struct GoogleCalendarInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let colorHex: String
    let primary: Bool
}

private struct GoogleEventCacheKey: Hashable, Sendable {
    let start: Date
    let end: Date
    let calendarIDs: [String]
}

private struct GoogleCachedEvent: Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarID: String
    let calendarName: String
    let colorHex: String
}

@MainActor
private final class GoogleEventCache {
    struct Entry: Sendable {
        let savedAt: Date
        let events: [GoogleCachedEvent]
    }

    static let shared = GoogleEventCache()
    private var entries: [GoogleEventCacheKey: Entry] = [:]
    private let lifetime: TimeInterval = 120

    func events(for key: GoogleEventCacheKey) -> [GoogleCachedEvent]? {
        guard let entry = entries[key],
              Date.now.timeIntervalSince(entry.savedAt) < lifetime else {
            entries[key] = nil
            return nil
        }
        return entry.events
    }

    func save(_ events: [GoogleCachedEvent], for key: GoogleEventCacheKey) {
        entries[key] = Entry(savedAt: .now, events: events)
        if entries.count > 24 {
            let oldest = entries.sorted { $0.value.savedAt < $1.value.savedAt }
                .prefix(entries.count - 24)
                .map(\.key)
            for key in oldest { entries[key] = nil }
        }
    }

    func clear() {
        entries = [:]
    }
}

@MainActor
@Observable
final class GoogleCalendarService: NSObject, ASWebAuthenticationPresentationContextProviding {
    enum State: Equatable {
        case needsConfiguration
        case signedOut
        case connecting
        case connected(email: String?)
        case failed(String)
    }

    private struct Credential: Codable {
        var accessToken: String
        var refreshToken: String?
        var expiresAt: Date
        var email: String?
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let expiresIn: Double
        let refreshToken: String?
        let idToken: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
            case idToken = "id_token"
        }
    }

    private struct CalendarListResponse: Decodable {
        struct Item: Decodable {
            let id: String
            let summary: String
            let backgroundColor: String?
            let primary: Bool?
            let selected: Bool?
        }
        let items: [Item]?
    }

    nonisolated private struct EventListResponse: Decodable, Sendable {
        nonisolated struct Item: Decodable, Sendable {
            nonisolated struct Moment: Decodable, Sendable {
                let date: String?
                let dateTime: String?
            }
            let id: String
            let summary: String?
            let start: Moment
            let end: Moment
            let status: String?
        }
        let items: [Item]?
        let nextPageToken: String?
    }

    private struct CalendarEventBundle: Sendable {
        let calendar: GoogleCalendarInfo
        let items: [EventListResponse.Item]
    }

    private struct CalendarFetchOutcome: Sendable {
        let bundle: CalendarEventBundle?
        let errorMessage: String?
    }

    private static let keychainService = "Project-7.Trackie.GoogleCalendar"
    private static let scopes = [
        "openid",
        "email",
        "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
        "https://www.googleapis.com/auth/calendar.events.readonly"
    ]

    private var credential: Credential?
    private var authSession: ASWebAuthenticationSession?
    private var eventRequestGeneration = 0
    private(set) var state: State = .signedOut
    private(set) var calendars: [GoogleCalendarInfo] = []
    private(set) var events: [CalendarEvent] = []
    private(set) var isLoading = false
    private(set) var lastError: String?
    var selectedCalendarIDs: Set<String> = []

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    var isAuthorized: Bool {
        credential != nil
    }

    private var clientID: String {
        Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String ?? ""
    }

    private var isConfigured: Bool {
        !clientID.isEmpty && !clientID.contains("REPLACE")
    }

    override init() {
        super.init()
        credential = loadCredential()
        if !isConfigured {
            state = .needsConfiguration
        } else if let credential {
            state = .connected(email: credential.email)
        } else {
            state = .signedOut
        }
    }

    func connect() async {
        guard isConfigured else {
            state = .needsConfiguration
            return
        }
        state = .connecting
        do {
            let verifier = Self.randomURLSafe(length: 64)
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8)))
                .base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            let redirect = reversedClientID + ":/oauthredirect"
            var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            components.queryItems = [
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "redirect_uri", value: redirect),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "access_type", value: "offline"),
                URLQueryItem(name: "prompt", value: "consent")
            ]

            let callback = try await authenticate(url: components.url!)
            guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "code" })?.value else {
                throw GoogleError.invalidResponse
            }
            let token = try await exchange(code: code, verifier: verifier, redirect: redirect)
            let email = Self.email(fromIDToken: token.idToken)
            credential = Credential(
                accessToken: token.accessToken,
                refreshToken: token.refreshToken,
                expiresAt: .now.addingTimeInterval(token.expiresIn - 60),
                email: email
            )
            saveCredential()
            state = .connected(email: email)
            try await loadCalendars()
        } catch {
            if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                state = .signedOut
            } else {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func restore() async {
        guard credential != nil else { return }
        do {
            try await loadCalendars()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func disconnect() {
        eventRequestGeneration += 1
        credential = nil
        calendars = []
        events = []
        isLoading = false
        lastError = nil
        selectedCalendarIDs = []
        deleteCredential()
        GoogleEventCache.shared.clear()
        state = isConfigured ? .signedOut : .needsConfiguration
    }

    func loadCalendars() async throws {
        let token = try await validAccessToken()
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/calendar/v3/users/me/calendarList?maxResults=250&showHidden=true")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let response: CalendarListResponse = try await fetch(request)
        calendars = (response.items ?? []).map {
            GoogleCalendarInfo(
                id: $0.id,
                name: $0.summary,
                colorHex: TrackieColorPalette.normalize(
                    $0.backgroundColor ?? TrackieColorPalette.defaultHex(for: $0.id)
                ),
                primary: $0.primary ?? false
            )
        }
        if selectedCalendarIDs.isEmpty {
            selectedCalendarIDs = Set((response.items ?? []).filter { $0.selected ?? true }.map(\.id))
        }
    }

    func loadEvents(in interval: DateInterval) async {
        guard credential != nil else {
            events = []
            return
        }

        eventRequestGeneration += 1
        let requestGeneration = eventRequestGeneration
        isLoading = true
        lastError = nil
        defer {
            if requestGeneration == eventRequestGeneration {
                isLoading = false
            }
        }

        do {
            if calendars.isEmpty { try await loadCalendars() }
            try Task.checkCancellation()
            let token = try await validAccessToken()
            let selected = calendars.filter { selectedCalendarIDs.contains($0.id) }
            guard !selected.isEmpty else {
                events = []
                state = .connected(email: credential?.email)
                return
            }

            let cacheKey = GoogleEventCacheKey(
                start: interval.start,
                end: interval.end,
                calendarIDs: selected.map(\.id).sorted()
            )
            if let cached = GoogleEventCache.shared.events(for: cacheKey) {
                try Task.checkCancellation()
                guard requestGeneration == eventRequestGeneration else { return }
                events = makeCalendarEvents(from: cached)
                state = .connected(email: credential?.email)
                return
            }

            let timeMin = Self.rfc3339.string(from: interval.start)
            let timeMax = Self.rfc3339.string(from: interval.end)
            let outcomes = await withTaskGroup(of: CalendarFetchOutcome.self) { group in
                for calendar in selected {
                    group.addTask {
                        do {
                            let bundle = try await Self.fetchAllEvents(
                                for: calendar,
                                token: token,
                                timeMin: timeMin,
                                timeMax: timeMax
                            )
                            return CalendarFetchOutcome(bundle: bundle, errorMessage: nil)
                        } catch is CancellationError {
                            return CalendarFetchOutcome(bundle: nil, errorMessage: nil)
                        } catch {
                            return CalendarFetchOutcome(
                                bundle: nil,
                                errorMessage: error.localizedDescription
                            )
                        }
                    }
                }

                var values: [CalendarFetchOutcome] = []
                for await outcome in group {
                    values.append(outcome)
                }
                return values
            }

            try Task.checkCancellation()
            guard requestGeneration == eventRequestGeneration else { return }

            let bundles = outcomes.compactMap(\.bundle)
            let errors = outcomes.compactMap(\.errorMessage)
            if bundles.isEmpty, let error = errors.first {
                throw GoogleError.api(error)
            }

            let collected: [GoogleCachedEvent] = bundles.flatMap { bundle in
                bundle.items.compactMap { item in
                    guard item.status != "cancelled",
                          let start = Self.date(from: item.start),
                          let end = Self.date(from: item.end) else { return nil }
                    return GoogleCachedEvent(
                        id: "\(bundle.calendar.id)-\(item.id)",
                        title: item.summary ?? "Untitled",
                        start: start,
                        end: end,
                        isAllDay: item.start.date != nil,
                        calendarID: bundle.calendar.id,
                        calendarName: bundle.calendar.name,
                        colorHex: bundle.calendar.colorHex
                    )
                }
            }

            if errors.isEmpty {
                GoogleEventCache.shared.save(collected, for: cacheKey)
            } else {
                lastError = "\(errors.count) calendar\(errors.count == 1 ? "" : "s") could not be refreshed."
            }

            try Task.checkCancellation()
            guard requestGeneration == eventRequestGeneration else { return }
            events = makeCalendarEvents(from: collected)
            state = .connected(email: credential?.email)
        } catch is CancellationError {
            return
        } catch {
            guard requestGeneration == eventRequestGeneration else { return }
            lastError = error.localizedDescription
            state = .connected(email: credential?.email)
        }
    }

    private func makeCalendarEvents(from values: [GoogleCachedEvent]) -> [CalendarEvent] {
        let colors = Dictionary(
            uniqueKeysWithValues: Set(values.map(\.calendarID)).map { calendarID in
                let hex = values.first(where: { $0.calendarID == calendarID })?.colorHex
                    ?? TrackieTheme.hex(for: calendarID)
                return (calendarID, UIColor(Color(hex: hex)).cgColor)
            }
        )
        return values.map {
            CalendarEvent(
                id: $0.id,
                title: $0.title,
                start: $0.start,
                end: $0.end,
                isAllDay: $0.isAllDay,
                calendarID: $0.calendarID,
                calendarName: $0.calendarName,
                color: colors[$0.calendarID] ?? UIColor(TrackieTheme.tertiary).cgColor
            )
        }
        .sorted { $0.start < $1.start }
    }

    nonisolated private static func fetchAllEvents(
        for calendar: GoogleCalendarInfo,
        token: String,
        timeMin: String,
        timeMax: String
    ) async throws -> CalendarEventBundle {
        var pageToken: String?
        var items: [EventListResponse.Item] = []

        repeat {
            try Task.checkCancellation()
            var components = URLComponents(string:
                "https://www.googleapis.com/calendar/v3/calendars/\(calendar.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? calendar.id)/events")!
            var queryItems = [
                URLQueryItem(name: "timeMin", value: timeMin),
                URLQueryItem(name: "timeMax", value: timeMax),
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "orderBy", value: "startTime"),
                URLQueryItem(name: "maxResults", value: "2500")
            ]
            if let pageToken {
                queryItems.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            components.queryItems = queryItems

            var request = URLRequest(url: components.url!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let response: EventListResponse = try await fetchStatic(request)
            items.append(contentsOf: response.items ?? [])
            pageToken = response.nextPageToken
        } while pageToken != nil

        return CalendarEventBundle(calendar: calendar, items: items)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        if let window = windows.first(where: \.isKeyWindow) {
            return window
        }
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first
        else {
            preconditionFailure("Google sign-in requires an active window scene.")
        }
        return ASPresentationAnchor(windowScene: scene)
    }

    private var reversedClientID: String {
        clientID.split(separator: ".").reversed().joined(separator: ".")
    }

    private func authenticate(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: reversedClientID
            ) { url, error in
                if let error { continuation.resume(throwing: error) }
                else if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: GoogleError.invalidResponse) }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            authSession = session
            session.start()
        }
    }

    private func exchange(code: String, verifier: String, redirect: String) async throws -> TokenResponse {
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
        return try await fetch(request)
    }

    private func validAccessToken() async throws -> String {
        guard var value = credential else { throw GoogleError.notSignedIn }
        if value.expiresAt > .now { return value.accessToken }
        guard let refresh = value.refreshToken else { throw GoogleError.notSignedIn }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form([
            "client_id": clientID,
            "refresh_token": refresh,
            "grant_type": "refresh_token"
        ])
        let token: TokenResponse = try await fetch(request)
        value.accessToken = token.accessToken
        value.expiresAt = .now.addingTimeInterval(token.expiresIn - 60)
        value.refreshToken = token.refreshToken ?? refresh
        credential = value
        saveCredential()
        return value.accessToken
    }

    private func fetch<T: Decodable>(_ request: URLRequest) async throws -> T {
        try await Self.fetchStatic(request)
    }

    nonisolated private static func fetchStatic<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            throw GoogleError.api(String(data: data, encoding: .utf8) ?? "Google Calendar request failed.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func form(_ values: [String: String]) -> Data {
        values.map {
            "\($0.key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)"
        }
        .joined(separator: "&")
        .data(using: .utf8)!
    }

    private static func date(from moment: EventListResponse.Item.Moment) -> Date? {
        if let dateTime = moment.dateTime {
            return rfc3339.date(from: dateTime) ?? basicRFC3339.date(from: dateTime)
        }
        if let date = moment.date {
            return dayFormatter.date(from: date)
        }
        return nil
    }

    private static let rfc3339: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let basicRFC3339 = ISO8601DateFormatter()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func randomURLSafe(length: Int) -> String {
        let characters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return String((0..<length).map { _ in characters.randomElement()! })
    }

    private static func email(fromIDToken token: String?) -> String? {
        guard let token,
              let payload = token.split(separator: ".").dropFirst().first else { return nil }
        var value = String(payload).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        guard let data = Data(base64Encoded: value),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["email"] as? String
    }

    private func saveCredential() {
        guard let credential, let data = try? JSONEncoder().encode(credential) else { return }
        deleteCredential()
        SecItemAdd([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: "calendar",
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ] as CFDictionary, nil)
    }

    private func loadCredential() -> Credential? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: "calendar",
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ] as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Credential.self, from: data)
    }

    private func deleteCredential() {
        SecItemDelete([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: "calendar"
        ] as CFDictionary)
    }

    enum GoogleError: LocalizedError {
        case invalidResponse
        case notSignedIn
        case api(String)

        var errorDescription: String? {
            switch self {
            case .invalidResponse: "Google returned an invalid response."
            case .notSignedIn: "Connect your Google account again."
            case .api(let detail): detail
            }
        }
    }
}
