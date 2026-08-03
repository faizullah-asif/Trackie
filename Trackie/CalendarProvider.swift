import Foundation

enum CalendarProvider: String, CaseIterable, Identifiable {
    case google
    case apple
    case none

    static let storageKey = "trackie.calendarProvider"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .google: "Google Calendar"
        case .apple: "Apple Calendar"
        case .none: "None"
        }
    }

    var subtitle: String {
        switch self {
        case .google: "Connect a Google account with read-only calendar access"
        case .apple: "Read calendars already connected to this iPhone"
        case .none: "Keep calendar data and calendar-based insights turned off"
        }
    }

    var icon: String {
        switch self {
        case .google: "g.circle.fill"
        case .apple: "apple.logo"
        case .none: "calendar.badge.minus"
        }
    }
}
