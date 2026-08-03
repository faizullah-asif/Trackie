import EventKit
import Foundation
import SwiftUI

@MainActor
extension GoogleCalendarService {
    var trackieCalendars: [TrackieCalendarDescriptor] {
        calendars.map {
            TrackieCalendarDescriptor(
                id: $0.id,
                name: $0.name,
                colorHex: $0.colorHex,
                originalColorHex: $0.colorHex
            )
        }
    }

    func applyPermanentSelection(_ preferences: CalendarPreferencesStore) {
        let values = trackieCalendars
        preferences.register(values, for: .google)
        selectedCalendarIDs = preferences.includedIDs(for: .google, available: values)
    }
}

@MainActor
extension CalendarService {
    var trackieCalendars: [TrackieCalendarDescriptor] {
        calendars.map {
            TrackieCalendarDescriptor(
                id: $0.calendarIdentifier,
                name: $0.title,
                colorHex: Color(uiColor: UIColor(cgColor: $0.cgColor)).hexString,
                originalColorHex: Color(uiColor: UIColor(cgColor: $0.cgColor)).hexString
            )
        }
    }

    func applyPermanentSelection(_ preferences: CalendarPreferencesStore) {
        let values = trackieCalendars
        preferences.register(values, for: .apple)
        selectedCalendarIDs = preferences.includedIDs(for: .apple, available: values)
    }
}
