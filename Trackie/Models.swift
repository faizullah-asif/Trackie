import Foundation
import SwiftData

@Model
final class TaskTag {
    @Attribute(.unique) var cloudID: String
    var name: String
    var colorHex: String
    var createdAt: Date
    var updatedAt: Date
    var sourceCalendarID: String?
    var isCalendarGenerated: Bool = false
    var isActive: Bool = true

    init(
        cloudID: String = UUID().uuidString,
        name: String,
        colorHex: String = "#007AFF",
        createdAt: Date = .now,
        updatedAt: Date = .now,
        sourceCalendarID: String? = nil,
        isCalendarGenerated: Bool = false,
        isActive: Bool = true
    ) {
        self.cloudID = cloudID
        self.name = name
        self.colorHex = TrackieColorPalette.normalize(colorHex)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sourceCalendarID = sourceCalendarID
        self.isCalendarGenerated = isCalendarGenerated
        self.isActive = isActive
    }
}

enum TaskPriority: String, CaseIterable, Identifiable, Codable {
    case today
    case soon
    case within7Days
    case whenever

    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: "Today"
        case .soon: "Soon"
        case .within7Days: "Within 7 Days"
        case .whenever: "Whenever"
        }
    }
    var detail: String {
        switch self {
        case .today: "Complete today"
        case .soon: "Complete within the next two to three days"
        case .within7Days: "Complete within the next seven days"
        case .whenever: "No urgent deadline"
        }
    }
    var icon: String {
        switch self {
        case .today: "sun.max.fill"
        case .soon: "clock.fill"
        case .within7Days: "calendar.badge.clock"
        case .whenever: "leaf.fill"
        }
    }
    var colorHex: String {
        switch self {
        case .today: TrackieColorPalette.hex(for: "vibrant-heart", fallback: "#FF2D55")
        case .soon: TrackieColorPalette.hex(for: "vibrant-orange", fallback: "#FF9500")
        case .within7Days: TrackieColorPalette.hex(for: "vibrant-blue")
        case .whenever: TrackieColorPalette.hex(for: "vibrant-mint", fallback: "#00C7BE")
        }
    }
    var sortIndex: Int {
        switch self {
        case .today: 0
        case .soon: 1
        case .within7Days: 2
        case .whenever: 3
        }
    }
}

enum TaskDuration {
    static let stepMinutes = 15
    static let maximumMinutes = 6_000

    static func minutes(fromHours hours: Double, minimum: Int = 0) -> Int {
        guard hours.isFinite else { return minimum }
        let rawMinutes = Int((max(0, hours) * 60).rounded())
        let normalized = Int((Double(rawMinutes) / Double(stepMinutes)).rounded()) * stepMinutes
        return min(maximumMinutes, max(minimum, normalized))
    }

    static func hours(fromMinutes minutes: Int) -> Double {
        Double(min(maximumMinutes, max(0, minutes))) / 60
    }

    static func text(minutes: Int, zeroText: String = "Not tracked") -> String {
        let normalized = max(0, minutes)
        guard normalized > 0 else { return zeroText }
        let hours = normalized / 60
        let remainingMinutes = normalized % 60
        let hourText = hours == 1 ? "1 hour" : "\(hours) hours"
        let minuteText = remainingMinutes == 1 ? "1 minute" : "\(remainingMinutes) minutes"
        if hours == 0 { return minuteText }
        if remainingMinutes == 0 { return hourText }
        return "\(hourText) \(minuteText)"
    }

    static func text(hours: Double, zeroText: String = "Not tracked") -> String {
        text(minutes: minutes(fromHours: hours), zeroText: zeroText)
    }
}

@Model
final class TaskFolder {
    @Attribute(.unique) var cloudID: String
    var name: String
    var colorHex: String = "#007AFF"
    var createdAt: Date
    var updatedAt: Date
    var sourceCalendarID: String?
    var isCalendarGenerated: Bool = false
    var isActive: Bool = true

    init(
        cloudID: String = UUID().uuidString,
        name: String,
        colorHex: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        sourceCalendarID: String? = nil,
        isCalendarGenerated: Bool = false,
        isActive: Bool = true
    ) {
        self.cloudID = cloudID
        self.name = name
        self.colorHex = TrackieColorPalette.normalize(
            colorHex ?? TrackieColorPalette.defaultHex(for: cloudID)
        )
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sourceCalendarID = sourceCalendarID
        self.isCalendarGenerated = isCalendarGenerated
        self.isActive = isActive
    }
}

@Model
final class TaskItem {
    @Attribute(.unique) var cloudID: String
    var title: String
    var detailsText: String
    var estimatedHours: Double
    var actualHours: Double
    var createdAt: Date
    var dueDate: Date?
    var completedAt: Date?
    var listName: String
    var tagCloudID: String?
    var tag: TaskTag?
    var tagCloudIDs: [String] = []
    var folderCloudID: String?
    var priorityRaw: String = "whenever"
    var colorHex: String = "#007AFF"
    var colorModeRaw: String = "defaultColor"
    var colorSourceID: String?
    var updatedAt: Date

    init(
        cloudID: String = UUID().uuidString,
        title: String,
        detailsText: String = "",
        estimatedHours: Double = 0.25,
        actualHours: Double = 0,
        dueDate: Date? = nil,
        listName: String = "Inbox",
        tag: TaskTag? = nil,
        tags: [TaskTag] = [],
        folder: TaskFolder? = nil,
        priority: TaskPriority = .whenever,
        colorHex: String? = nil,
        colorMode: TrackieColorSource = .defaultColor,
        colorSourceID: String? = nil,
        createdAt: Date = .now,
        completedAt: Date? = nil,
        updatedAt: Date = .now
    ) {
        self.cloudID = cloudID
        self.title = title
        self.detailsText = detailsText
        self.estimatedHours = TaskDuration.hours(
            fromMinutes: TaskDuration.minutes(fromHours: estimatedHours, minimum: TaskDuration.stepMinutes)
        )
        self.actualHours = TaskDuration.hours(
            fromMinutes: TaskDuration.minutes(fromHours: actualHours)
        )
        self.createdAt = createdAt
        self.dueDate = dueDate
        self.completedAt = completedAt
        self.listName = listName
        self.tagCloudID = tag?.cloudID
        self.tag = tag
        self.tagCloudIDs = Array(Set(tags.map(\.cloudID) + [tag?.cloudID].compactMap { $0 }))
        self.folderCloudID = folder?.cloudID
        self.priorityRaw = priority.rawValue
        self.colorHex = TrackieColorPalette.normalize(
            colorHex ?? TrackieColorPalette.defaultHex(for: cloudID)
        )
        self.colorModeRaw = colorMode.rawValue
        self.colorSourceID = colorSourceID
        self.updatedAt = updatedAt
    }

    var isCompleted: Bool { completedAt != nil }
    var priority: TaskPriority {
        get {
            if priorityRaw == "immediate" { return .today }
            return TaskPriority(rawValue: priorityRaw) ?? .whenever
        }
        set { priorityRaw = newValue.rawValue }
    }
    var colorMode: TrackieColorSource {
        get { TrackieColorSource(rawValue: colorModeRaw) ?? .defaultColor }
        set { colorModeRaw = newValue.rawValue }
    }

    func markChanged() {
        tagCloudID = tag?.cloudID
        if let legacyID = tag?.cloudID ?? tagCloudID,
           !tagCloudIDs.contains(legacyID) {
            tagCloudIDs.append(legacyID)
        }
        updatedAt = .now
    }
}

enum HabitTimeOfDay: String, CaseIterable, Identifiable, Codable {
    case morning
    case afternoon
    case evening
    case anytime

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .morning: "sunrise.fill"
        case .afternoon: "sun.max.fill"
        case .evening: "moon.stars.fill"
        case .anytime: "clock.fill"
        }
    }
    var sortIndex: Int {
        switch self {
        case .morning: 0
        case .afternoon: 1
        case .evening: 2
        case .anytime: 3
        }
    }
    var colorHex: String {
        switch self {
        case .morning: TrackieColorPalette.hex(for: "vibrant-gold", fallback: "#FFCC00")
        case .afternoon: TrackieColorPalette.hex(for: "vibrant-orange", fallback: "#FF9500")
        case .evening: TrackieColorPalette.hex(for: "vibrant-purple", fallback: "#AF52DE")
        case .anytime: TrackieColorPalette.hex(for: "vibrant-mint", fallback: "#00C7BE")
        }
    }
}

enum HabitFrequency: String, CaseIterable, Identifiable, Codable {
    case daily
    case weekly
    case interval

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .daily: "calendar.day.timeline.left"
        case .weekly: "calendar"
        case .interval: "repeat"
        }
    }
}

@Model
final class HabitCategory {
    @Attribute(.unique) var cloudID: String
    var name: String
    var colorHex: String
    var createdAt: Date
    var updatedAt: Date

    init(
        cloudID: String = UUID().uuidString,
        name: String,
        colorHex: String = "#AF52DE",
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.cloudID = cloudID
        self.name = name
        self.colorHex = TrackieColorPalette.normalize(colorHex)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

@Model
final class Habit {
    @Attribute(.unique) var cloudID: String
    var name: String
    var detailsText: String
    var iconName: String
    var colorHex: String
    var category: String
    var targetPerWeek: Int
    var weekdayMask: Int
    var categoryCloudID: String?
    var timeOfDayRaw: String = "anytime"
    var frequencyRaw: String = "daily"
    var intervalDays: Int = 1
    var startDate: Date = Date.distantPast
    var endDate: Date?
    var goalDays: Int = 0
    var reminderEnabled: Bool = false
    var reminderTime: Date?
    var colorModeRaw: String = "custom"
    var createdAt: Date
    var updatedAt: Date
    @Relationship(deleteRule: .cascade, inverse: \HabitCheckIn.habit)
    var checkIns: [HabitCheckIn] = []

    init(
        cloudID: String = UUID().uuidString,
        name: String,
        detailsText: String = "",
        iconName: String = "sparkles",
        colorHex: String = "#AF52DE",
        category: String = "Personal",
        targetPerWeek: Int = 7,
        weekdayMask: Int = 0b1111111,
        categoryCloudID: String? = nil,
        timeOfDay: HabitTimeOfDay = .anytime,
        frequency: HabitFrequency = .daily,
        intervalDays: Int = 1,
        startDate: Date = .now,
        endDate: Date? = nil,
        goalDays: Int = 0,
        reminderEnabled: Bool = false,
        reminderTime: Date? = nil,
        colorMode: TrackieColorSource = .habitCategory,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.cloudID = cloudID
        self.name = name
        self.detailsText = detailsText
        self.iconName = iconName
        self.colorHex = TrackieColorPalette.normalize(colorHex)
        self.category = category
        self.targetPerWeek = targetPerWeek
        self.weekdayMask = weekdayMask
        self.categoryCloudID = categoryCloudID
        self.timeOfDayRaw = timeOfDay.rawValue
        self.frequencyRaw = frequency.rawValue
        self.intervalDays = max(1, intervalDays)
        self.startDate = Calendar.current.startOfDay(for: startDate)
        self.endDate = endDate.map { Calendar.current.startOfDay(for: $0) }
        self.goalDays = max(0, goalDays)
        self.reminderEnabled = reminderEnabled
        self.reminderTime = reminderTime
        self.colorModeRaw = colorMode.rawValue
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var timeOfDay: HabitTimeOfDay {
        get { HabitTimeOfDay(rawValue: timeOfDayRaw) ?? .anytime }
        set { timeOfDayRaw = newValue.rawValue }
    }

    var frequency: HabitFrequency {
        get { HabitFrequency(rawValue: frequencyRaw) ?? .daily }
        set { frequencyRaw = newValue.rawValue }
    }

    var isPerpetual: Bool { goalDays <= 0 && endDate == nil }

    var colorMode: TrackieColorSource {
        get { TrackieColorSource(rawValue: colorModeRaw) ?? .custom }
        set { colorModeRaw = newValue.rawValue }
    }

    func effectiveStartDate(calendar: Calendar = .current) -> Date {
        if startDate == .distantPast {
            return calendar.startOfDay(for: createdAt)
        }
        return calendar.startOfDay(for: startDate)
    }

    func effectiveEndDate(calendar: Calendar = .current) -> Date? {
        let explicit = endDate.map { calendar.startOfDay(for: $0) }
        let goalEnd: Date? = goalDays > 0
            ? calendar.date(byAdding: .day, value: goalDays - 1, to: effectiveStartDate(calendar: calendar))
            : nil
        return switch (explicit, goalEnd) {
        case let (left?, right?): min(left, right)
        case let (left?, nil): left
        case let (nil, right?): right
        case (nil, nil): nil
        }
    }

    func isScheduled(on date: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.startOfDay(for: date)
        let start = effectiveStartDate(calendar: calendar)
        guard day >= start else { return false }
        if let end = effectiveEndDate(calendar: calendar), day > end { return false }

        switch frequency {
        case .interval:
            let elapsed = calendar.dateComponents([.day], from: start, to: day).day ?? 0
            return elapsed >= 0 && elapsed % max(1, intervalDays) == 0
        case .daily, .weekly:
            let index = Self.maskIndex(forCalendarWeekday: calendar.component(.weekday, from: day))
            return weekdayMask & (1 << index) != 0
        }
    }

    func isComplete(on date: Date, calendar: Calendar = .current) -> Bool {
        checkIns.contains { calendar.isDate($0.date, inSameDayAs: date) }
    }

    func markChanged() {
        updatedAt = .now
    }

    static func maskIndex(forCalendarWeekday weekday: Int) -> Int {
        (weekday + 5) % 7
    }

    static func weekdayMask(for calendarWeekdays: Set<Int>) -> Int {
        calendarWeekdays.reduce(0) { partial, weekday in
            partial | (1 << maskIndex(forCalendarWeekday: weekday))
        }
    }

    func selectedCalendarWeekdays() -> Set<Int> {
        Set((1...7).filter { weekday in
            weekdayMask & (1 << Self.maskIndex(forCalendarWeekday: weekday)) != 0
        })
    }
}

@Model
final class HabitCheckIn {
    @Attribute(.unique) var cloudID: String
    var date: Date
    var habit: Habit?

    init(cloudID: String = UUID().uuidString, date: Date = .now, habit: Habit? = nil) {
        self.cloudID = cloudID
        self.date = Calendar.current.startOfDay(for: date)
        self.habit = habit
    }
}

enum HabitMath {
    static func streak(for habit: Habit, reference: Date = .now, calendar: Calendar = .current) -> Int {
        var day = calendar.startOfDay(for: reference)
        var result = 0
        var inspected = 0
        while inspected < 730 {
            defer {
                day = calendar.date(byAdding: .day, value: -1, to: day)!
                inspected += 1
            }
            guard habit.isScheduled(on: day, calendar: calendar) else { continue }
            if habit.isComplete(on: day, calendar: calendar) {
                result += 1
            } else if calendar.isDateInToday(day) {
                continue
            } else {
                break
            }
        }
        return result
    }

    static func completionRate(for habit: Habit, days: Int, calendar: Calendar = .current) -> Double {
        let today = calendar.startOfDay(for: .now)
        let dates = (0..<days).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .filter { habit.isScheduled(on: $0, calendar: calendar) }
        guard !dates.isEmpty else { return 0 }
        return Double(dates.filter { habit.isComplete(on: $0, calendar: calendar) }.count) / Double(dates.count)
    }
}
