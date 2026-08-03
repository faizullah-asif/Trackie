import EventKit
import Foundation
import SwiftUI

struct CalendarEvent: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarID: String
    let calendarName: String
    let color: CGColor

    var durationHours: Double {
        isAllDay ? 0 : max(0, end.timeIntervalSince(start) / 3600)
    }

    func replacingColor(with hex: String) -> CalendarEvent {
        CalendarEvent(
            id: id,
            title: title,
            start: start,
            end: end,
            isAllDay: isAllDay,
            calendarID: calendarID,
            calendarName: calendarName,
            color: UIColor(Color(hex: hex)).cgColor
        )
    }
}

@MainActor
@Observable
final class CalendarService {
    enum Access {
        case unknown, denied, granted
    }

    private let store = EKEventStore()
    private(set) var access: Access = .unknown
    private(set) var calendars: [EKCalendar] = []
    private(set) var events: [CalendarEvent] = []
    var selectedCalendarIDs: Set<String> = []

    init() {
        refreshAccessState()
    }

    func requestAccess() async {
        do {
            let granted = try await store.requestFullAccessToEvents()
            access = granted ? .granted : .denied
            if granted { loadCalendars() }
        } catch {
            access = .denied
        }
    }

    func refreshAccessState() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: access = .granted
        case .denied, .restricted, .writeOnly: access = .denied
        case .notDetermined: access = .unknown
        @unknown default: access = .unknown
        }
        if access == .granted { loadCalendars() }
    }

    func loadCalendars() {
        calendars = store.calendars(for: .event)
            .sorted {
                if $0.source.title == $1.source.title { return $0.title < $1.title }
                return $0.source.title < $1.source.title
            }
        if selectedCalendarIDs.isEmpty {
            selectedCalendarIDs = Set(calendars.map(\.calendarIdentifier))
        }
    }

    func loadEvents(in interval: DateInterval) {
        guard access == .granted else {
            events = []
            return
        }
        let selected = calendars.filter { selectedCalendarIDs.contains($0.calendarIdentifier) }
        let predicate = store.predicateForEvents(
            withStart: interval.start,
            end: interval.end,
            calendars: selected
        )
        events = store.events(matching: predicate)
            .map {
                CalendarEvent(
                    id: $0.eventIdentifier ?? UUID().uuidString,
                    title: $0.title ?? "Untitled",
                    start: $0.startDate,
                    end: $0.endDate,
                    isAllDay: $0.isAllDay,
                    calendarID: $0.calendar.calendarIdentifier,
                    calendarName: $0.calendar.title,
                    color: $0.calendar.cgColor
                )
            }
            .sorted { $0.start < $1.start }
    }
}
