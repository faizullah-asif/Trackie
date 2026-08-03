import Foundation

struct TrackieCalendarDescriptor: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var name: String
    var colorHex: String
    var originalColorHex: String?

    init(id: String, name: String, colorHex: String, originalColorHex: String? = nil) {
        self.id = id
        self.name = name
        self.colorHex = TrackieColorPalette.normalize(colorHex)
        self.originalColorHex = TrackieColorPalette.normalize(originalColorHex ?? colorHex)
    }
}

struct CalendarGroupDefinition: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var calendarIDs: Set<String>
    var colorHex: String?

    init(id: String = UUID().uuidString, name: String, calendarIDs: Set<String>, colorHex: String? = nil) {
        self.id = id
        self.name = name
        self.calendarIDs = calendarIDs
        self.colorHex = colorHex.map { TrackieColorPalette.normalize($0) }
    }
}

enum InsightsDateRange: String, CaseIterable, Identifiable, Codable, Sendable {
    case last3Days
    case last7Days
    case monthToDate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .last3Days: "Last 3 days"
        case .last7Days: "Last 7 days"
        case .monthToDate: "Month to date"
        }
    }

    var shortTitle: String {
        switch self {
        case .last3Days: "3 days"
        case .last7Days: "7 days"
        case .monthToDate: "Month"
        }
    }

    func interval(reference: Date = .now, calendar: Calendar = .current) -> DateInterval {
        let today = calendar.startOfDay(for: reference)
        let end = calendar.date(byAdding: .day, value: 1, to: today)!
        let start: Date
        switch self {
        case .last3Days:
            start = calendar.date(byAdding: .day, value: -2, to: today)!
        case .last7Days:
            start = calendar.date(byAdding: .day, value: -6, to: today)!
        case .monthToDate:
            start = calendar.dateInterval(of: .month, for: today)!.start
        }
        return DateInterval(start: start, end: end)
    }

    func dayCount(reference: Date = .now, calendar: Calendar = .current) -> Int {
        let value = interval(reference: reference, calendar: calendar)
        return max(1, calendar.dateComponents([.day], from: value.start, to: value.end).day ?? 1)
    }
}

enum CalendarMetricReference: Hashable, Sendable {
    case calendar(String)
    case group(String)

    init?(storageValue: String) {
        if storageValue.hasPrefix("calendar:") {
            self = .calendar(String(storageValue.dropFirst("calendar:".count)))
        } else if storageValue.hasPrefix("group:") {
            self = .group(String(storageValue.dropFirst("group:".count)))
        } else {
            return nil
        }
    }

    var storageValue: String {
        switch self {
        case .calendar(let id): "calendar:\(id)"
        case .group(let id): "group:\(id)"
        }
    }
}

struct InsightsChartPreference: Hashable, Codable, Sendable {
    var metricStorageValue: String
    var range: InsightsDateRange
}

@MainActor
@Observable
final class CalendarPreferencesStore {
    private struct CalendarSelection: Codable, Equatable {
        var hasBeenSaved = false
        var includedIDs: Set<String> = []
        var knownIDs: Set<String> = []
    }

    private struct Payload: Codable {
        var google = CalendarSelection()
        var apple = CalendarSelection()
        var groups: [CalendarGroupDefinition] = []
        var chartPreferences: [InsightsChartPreference] = []
        var summaryRange: InsightsDateRange = .last7Days
        var calendarColors: [String: String]?
    }

    private static let storageKey = "trackie.calendarPreferences.v2"
    private var payload: Payload

    private(set) var revision = 0

    var groups: [CalendarGroupDefinition] { payload.groups }
    var chartPreferences: [InsightsChartPreference] {
        normalizedChartPreferences(payload.chartPreferences)
    }
    var summaryRange: InsightsDateRange { payload.summaryRange }

    init(defaults: UserDefaults = .standard) {
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(Payload.self, from: data) {
            payload = decoded
        } else {
            payload = Payload()
        }
        self.defaults = defaults
    }

    @ObservationIgnored private let defaults: UserDefaults

    func register(_ calendars: [TrackieCalendarDescriptor], for provider: CalendarProvider) {
        guard provider == .google || provider == .apple else { return }
        let available = Set(calendars.map(\.id))
        var selection = selection(for: provider)
        let newlyDiscovered = available.subtracting(selection.knownIDs)
        if !selection.hasBeenSaved {
            selection.includedIDs = available
        } else {
            selection.includedIDs.formUnion(newlyDiscovered)
        }
        selection.knownIDs.formUnion(available)
        guard selection != self.selection(for: provider) else { return }
        setSelection(selection, for: provider)
        persist()
    }

    func includedIDs(
        for provider: CalendarProvider,
        available calendars: [TrackieCalendarDescriptor]
    ) -> Set<String> {
        guard provider == .google || provider == .apple else { return [] }
        let available = Set(calendars.map(\.id))
        let selection = selection(for: provider)
        return selection.hasBeenSaved
            ? selection.includedIDs.intersection(available)
            : available
    }

    func saveIncludedIDs(_ ids: Set<String>, for provider: CalendarProvider) {
        guard provider == .google || provider == .apple else { return }
        var selection = selection(for: provider)
        selection.hasBeenSaved = true
        selection.includedIDs = ids
        selection.knownIDs.formUnion(ids)
        guard selection != self.selection(for: provider) else { return }
        setSelection(selection, for: provider)
        persist()
    }

    func saveGroup(_ group: CalendarGroupDefinition) {
        if let index = payload.groups.firstIndex(where: { $0.id == group.id }) {
            payload.groups[index] = group
        } else {
            payload.groups.append(group)
        }
        payload.groups.sort { $0.name.trackieSortKey < $1.name.trackieSortKey }
        persist()
    }

    func resolvedCalendars(
        _ calendars: [TrackieCalendarDescriptor],
        for provider: CalendarProvider
    ) -> [TrackieCalendarDescriptor] {
        calendars.map { calendar in
            var result = calendar
            let original = calendar.originalColorHex ?? calendar.colorHex
            result.colorHex = calendarColorOverride(provider: provider, id: calendar.id)
                ?? TrackieColorPalette.normalize(original, fallback: TrackieColorPalette.defaultHex(for: calendar.id))
            result.originalColorHex = TrackieColorPalette.normalize(original)
            return result
        }
    }

    func saveCalendarColor(_ colorHex: String?, provider: CalendarProvider, id: String) {
        guard provider == .google || provider == .apple else { return }
        var colors = payload.calendarColors ?? [:]
        let key = calendarColorKey(provider: provider, id: id)
        if let colorHex {
            colors[key] = TrackieColorPalette.normalize(colorHex)
        } else {
            colors.removeValue(forKey: key)
        }
        payload.calendarColors = colors
        persist()
    }

    func calendarColorOverride(provider: CalendarProvider, id: String) -> String? {
        payload.calendarColors?[calendarColorKey(provider: provider, id: id)]
    }

    func groupColorHex(_ group: CalendarGroupDefinition) -> String {
        TrackieColorPalette.normalize(
            group.colorHex ?? TrackieColorPalette.defaultHex(for: group.id)
        )
    }

    func deleteGroup(id: String) {
        payload.groups.removeAll { $0.id == id }
        payload.chartPreferences = normalizedChartPreferences(payload.chartPreferences).map { preference in
            guard preference.metricStorageValue == CalendarMetricReference.group(id).storageValue else {
                return preference
            }
            return InsightsChartPreference(metricStorageValue: "", range: preference.range)
        }
        persist()
    }

    func updateChart(at index: Int, metric: CalendarMetricReference) {
        var values = normalizedChartPreferences(payload.chartPreferences)
        guard values.indices.contains(index) else { return }
        values[index].metricStorageValue = metric.storageValue
        payload.chartPreferences = values
        persist()
    }

    func updateChart(at index: Int, range: InsightsDateRange) {
        var values = normalizedChartPreferences(payload.chartPreferences)
        guard values.indices.contains(index) else { return }
        values[index].range = range
        payload.chartPreferences = values
        persist()
    }

    func updateSummaryRange(_ range: InsightsDateRange) {
        payload.summaryRange = range
        persist()
    }

    func resolvedMetric(
        at index: Int,
        calendars: [TrackieCalendarDescriptor]
    ) -> CalendarMetricReference? {
        let values = normalizedChartPreferences(payload.chartPreferences)
        if values.indices.contains(index),
           let stored = CalendarMetricReference(storageValue: values[index].metricStorageValue),
           metricExists(stored, calendars: calendars) {
            return stored
        }

        if calendars.indices.contains(index) {
            return .calendar(calendars[index].id)
        }
        if let group = payload.groups.first {
            return .group(group.id)
        }
        if let calendar = calendars.first {
            return .calendar(calendar.id)
        }
        return nil
    }

    private func metricExists(
        _ metric: CalendarMetricReference,
        calendars: [TrackieCalendarDescriptor]
    ) -> Bool {
        switch metric {
        case .calendar(let id): calendars.contains { $0.id == id }
        case .group(let id): payload.groups.contains { $0.id == id }
        }
    }

    private func normalizedChartPreferences(
        _ values: [InsightsChartPreference]
    ) -> [InsightsChartPreference] {
        var result = Array(values.prefix(3))
        while result.count < 3 {
            result.append(
                InsightsChartPreference(metricStorageValue: "", range: .last7Days)
            )
        }
        return result
    }

    private func selection(for provider: CalendarProvider) -> CalendarSelection {
        switch provider {
        case .google: payload.google
        case .apple: payload.apple
        case .none: CalendarSelection()
        }
    }

    private func setSelection(_ value: CalendarSelection, for provider: CalendarProvider) {
        switch provider {
        case .google: payload.google = value
        case .apple: payload.apple = value
        case .none: break
        }
    }

    private func calendarColorKey(provider: CalendarProvider, id: String) -> String {
        "\(provider.rawValue):\(id)"
    }

    private func persist() {
        payload.chartPreferences = normalizedChartPreferences(payload.chartPreferences)
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: Self.storageKey)
        }
        revision &+= 1
    }
}
