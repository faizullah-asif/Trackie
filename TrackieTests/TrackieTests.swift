//
//  TrackieTests.swift
//  TrackieTests
//
//  Created by Faizullah Asif on 7/27/26.
//

import Foundation
import Testing
@testable import Trackie

struct TrackieTests {
    @Test @MainActor
    func calendarPreferencesPersistSelectionsGroupsAndCharts() {
        let suiteName = "TrackieTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let calendars = [
            TrackieCalendarDescriptor(id: "work", name: "Work", colorHex: "#007AFF"),
            TrackieCalendarDescriptor(id: "health", name: "Health", colorHex: "#34C759"),
            TrackieCalendarDescriptor(id: "faith", name: "Faith", colorHex: "#AF52DE")
        ]
        let store = CalendarPreferencesStore(defaults: defaults)
        store.register(calendars, for: .google)
        store.saveIncludedIDs(["work", "faith"], for: .google)
        let group = CalendarGroupDefinition(name: "Productivity", calendarIDs: ["work", "health"])
        store.saveGroup(group)
        store.updateChart(at: 0, metric: .group(group.id))
        store.updateChart(at: 0, range: .monthToDate)
        store.updateSummaryRange(.last3Days)

        let restored = CalendarPreferencesStore(defaults: defaults)
        #expect(restored.includedIDs(for: .google, available: calendars) == ["work", "faith"])
        #expect(restored.groups == [group])
        #expect(restored.chartPreferences[0].metricStorageValue == CalendarMetricReference.group(group.id).storageValue)
        #expect(restored.chartPreferences[0].range == .monthToDate)
        #expect(restored.summaryRange == .last3Days)
    }

    @Test @MainActor
    func newlyDiscoveredCalendarIsIncludedWithoutRestoringAnExcludedOne() {
        let suiteName = "TrackieTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CalendarPreferencesStore(defaults: defaults)
        let original = [
            TrackieCalendarDescriptor(id: "one", name: "One", colorHex: "#007AFF"),
            TrackieCalendarDescriptor(id: "two", name: "Two", colorHex: "#34C759")
        ]
        store.register(original, for: .google)
        store.saveIncludedIDs(["one"], for: .google)
        let expanded = original + [
            TrackieCalendarDescriptor(id: "three", name: "Three", colorHex: "#FF9500")
        ]
        store.register(expanded, for: .google)

        #expect(store.includedIDs(for: .google, available: expanded) == ["one", "three"])
    }

    @Test @MainActor
    func deletedCalendarDropsOutOfSelectionsAndChartFallbacks() {
        let suiteName = "TrackieTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let one = TrackieCalendarDescriptor(id: "one", name: "One", colorHex: "#007AFF")
        let deleted = TrackieCalendarDescriptor(id: "deleted", name: "Deleted", colorHex: "#FF9500")
        let store = CalendarPreferencesStore(defaults: defaults)
        store.register([one, deleted], for: .google)
        store.saveIncludedIDs(["one", "deleted"], for: .google)
        store.updateChart(at: 0, metric: .calendar("deleted"))

        #expect(store.includedIDs(for: .google, available: [one]) == ["one"])
        #expect(store.resolvedMetric(at: 0, calendars: [one]) == .calendar("one"))
    }

    @Test
    func insightRangesUseTheRequestedWindows() {
        let calendar = Calendar(identifier: .gregorian)
        let reference = Date(timeIntervalSince1970: 1_786_848_000)
        #expect(InsightsDateRange.last3Days.dayCount(reference: reference, calendar: calendar) == 3)
        #expect(InsightsDateRange.last7Days.dayCount(reference: reference, calendar: calendar) == 7)
        #expect(InsightsDateRange.monthToDate.dayCount(reference: reference, calendar: calendar) >= 1)
    }

    @Test @MainActor
    func taskOrganizationKeepsFolderMultipleTagsAndPriority() {
        let folder = TaskFolder(name: "Projects")
        let work = TaskTag(name: "Work")
        let urgent = TaskTag(name: "Urgent", colorHex: "#FF2D55")
        let task = TaskItem(
            title: "Ship Trackie",
            tags: [work, urgent],
            folder: folder,
            priority: .today,
            colorHex: "#BBA6DD",
            colorMode: .custom
        )

        #expect(task.folderCloudID == folder.cloudID)
        #expect(Set(task.tagCloudIDs) == [work.cloudID, urgent.cloudID])
        #expect(task.priority == .today)
        #expect(TaskPriority.allCases.map(\.title) == ["Today", "Soon", "Within 7 Days", "Whenever"])
        #expect(TaskPriority.allCases.map(\.sortIndex) == [0, 1, 2, 3])
        #expect(task.colorHex == "#BBA6DD")
        #expect(task.colorMode == .custom)
        #expect(task.priority.colorHex != task.colorHex)
    }

    @Test
    func legacyImmediatePriorityMigratesToToday() {
        let task = TaskItem(title: "Legacy")
        task.priorityRaw = "immediate"
        #expect(task.priority == .today)
        task.priority = .soon
        #expect(task.priorityRaw == "soon")
    }

    @Test
    func sharedColorPaletteHasStableReferenceTokensAndValidation() {
        #expect(TrackieColorPalette.presets.count >= 24)
        #expect(Set(TrackieColorPalette.presets.map(\.family)) == Set(TrackieColorFamily.allCases))
        let exactReferenceValues: Set<String> = [
            "#FFF689", "#F4D35E", "#FFB88A", "#FF9C5B", "#F67B45", "#FBC2C2",
            "#E39B99", "#CB7876", "#B4CFA4", "#8BA47C", "#62866C", "#A0C5E3",
            "#81B2D9", "#32769B", "#BBA6DD", "#8C7DA8", "#64557B", "#1E2136"
        ]
        let stored = Set(TrackieColorPalette.presets.map(\.hex))
        #expect(exactReferenceValues.isSubset(of: stored))
        #expect(TrackieColorPalette.normalize(" abc ") == "#AABBCC")
        #expect(TrackieColorPalette.normalize("not-a-color", fallback: "#F4D35E") == "#F4D35E")
        #expect(TrackieColorPalette.isValid("#32769b"))
        #expect(!TrackieColorPalette.isValid("#12"))
    }

    @Test @MainActor
    func calendarColorOverridesAndGroupColorsPersist() {
        let suiteName = "TrackieTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let calendar = TrackieCalendarDescriptor(
            id: "work",
            name: "Work",
            colorHex: "#007AFF",
            originalColorHex: "#007AFF"
        )
        let store = CalendarPreferencesStore(defaults: defaults)
        store.saveCalendarColor("#e39b99", provider: .google, id: calendar.id)
        store.saveGroup(CalendarGroupDefinition(id: "focus", name: " Focus", calendarIDs: ["work"], colorHex: "#62866c"))

        let restored = CalendarPreferencesStore(defaults: defaults)
        #expect(restored.resolvedCalendars([calendar], for: .google).first?.colorHex == "#E39B99")
        #expect(restored.groups.first?.colorHex == "#62866C")
        restored.saveCalendarColor(nil, provider: .google, id: calendar.id)
        #expect(restored.resolvedCalendars([calendar], for: .google).first?.colorHex == "#007AFF")
    }

    @Test
    func calendarRangeTitlesHandleMonthAndYearBoundaries() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day))!
        }

        let sameMonth = DateInterval(start: date(2026, 8, 2), end: date(2026, 8, 5))
        let crossMonth = DateInterval(start: date(2026, 8, 30), end: date(2026, 9, 6))
        let crossYear = DateInterval(start: date(2026, 12, 30), end: date(2027, 1, 6))
        let oneDay = DateInterval(start: date(2026, 8, 2), end: date(2026, 8, 3))

        #expect(CalendarRangeTitleFormatter.title(for: sameMonth, calendar: calendar).contains("2"))
        #expect(CalendarRangeTitleFormatter.title(for: sameMonth, calendar: calendar).contains("2026"))
        #expect(CalendarRangeTitleFormatter.title(for: crossMonth, calendar: calendar).contains("2026"))
        #expect(CalendarRangeTitleFormatter.title(for: crossYear, calendar: calendar).contains("2026"))
        #expect(CalendarRangeTitleFormatter.title(for: crossYear, calendar: calendar).contains("2027"))
        #expect(CalendarRangeTitleFormatter.title(for: oneDay, calendar: calendar).contains("2026"))
        #expect(CalendarRangeTitleFormatter.title(for: oneDay, calendar: calendar).contains("August"))
    }

    @Test
    func taskDurationsUseFifteenMinuteStepsAndHumanReadableText() {
        #expect(TaskDuration.minutes(fromHours: 0.24, minimum: 15) == 15)
        #expect(TaskDuration.minutes(fromHours: 1.24) == 75)
        #expect(TaskDuration.hours(fromMinutes: 75) == 1.25)
        #expect(TaskDuration.text(minutes: 15) == "15 minutes")
        #expect(TaskDuration.text(minutes: 60) == "1 hour")
        #expect(TaskDuration.text(minutes: 75) == "1 hour 15 minutes")

        let task = TaskItem(title: "Default duration")
        #expect(task.estimatedHours == 0.25)
        #expect(TaskDuration.text(hours: task.estimatedHours) == "15 minutes")
    }

    @Test
    func calendarBackedTaskGroupsKeepTheirSourceIdentity() {
        let group = TaskFolder(
            name: "Work",
            colorHex: "#32769B",
            sourceCalendarID: "google-work",
            isCalendarGenerated: true
        )
        let task = TaskItem(title: "Review", folder: group, colorMode: .taskFolder, colorSourceID: group.cloudID)

        #expect(group.sourceCalendarID == "google-work")
        #expect(group.isCalendarGenerated)
        #expect(group.isActive)
        #expect(task.folderCloudID == group.cloudID)
        #expect(task.colorMode == .taskFolder)
    }

    @Test
    func habitWeekdayScheduleUsesSundayThroughSaturdayCorrectly() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let sunday = calendar.date(from: DateComponents(year: 2026, month: 8, day: 2))!
        let monday = calendar.date(byAdding: .day, value: 1, to: sunday)!
        let tuesday = calendar.date(byAdding: .day, value: 2, to: sunday)!
        let saturday = calendar.date(byAdding: .day, value: 6, to: sunday)!

        let habit = Habit(
            name: "Selected days",
            weekdayMask: Habit.weekdayMask(for: [1, 3, 7]),
            frequency: .weekly,
            startDate: sunday
        )

        #expect(habit.selectedCalendarWeekdays() == [1, 3, 7])
        #expect(habit.isScheduled(on: sunday, calendar: calendar))
        #expect(!habit.isScheduled(on: monday, calendar: calendar))
        #expect(habit.isScheduled(on: tuesday, calendar: calendar))
        #expect(habit.isScheduled(on: saturday, calendar: calendar))
    }

    @Test
    func intervalHabitHonorsStartGoalAndEndBoundaries() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.date(from: DateComponents(year: 2026, month: 8, day: 2, hour: 12))!
        let before = calendar.date(byAdding: .day, value: -1, to: start)!
        let thirdDay = calendar.date(byAdding: .day, value: 3, to: start)!
        let sixthDay = calendar.date(byAdding: .day, value: 6, to: start)!
        let afterGoal = calendar.date(byAdding: .day, value: 7, to: start)!

        let habit = Habit(
            name: "Every three days",
            frequency: .interval,
            intervalDays: 3,
            startDate: start,
            goalDays: 7
        )

        #expect(!habit.isScheduled(on: before, calendar: calendar))
        #expect(habit.isScheduled(on: start, calendar: calendar))
        #expect(habit.isScheduled(on: thirdDay, calendar: calendar))
        #expect(habit.isScheduled(on: sixthDay, calendar: calendar))
        #expect(!habit.isScheduled(on: afterGoal, calendar: calendar))
        #expect(habit.effectiveEndDate(calendar: calendar) == calendar.startOfDay(for: sixthDay))
    }

    @Test
    func habitEndDateWinsWhenEarlierThanGoalDuration() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.date(from: DateComponents(year: 2026, month: 8, day: 2, hour: 12))!
        let explicitEnd = calendar.date(byAdding: .day, value: 4, to: start)!
        let afterEnd = calendar.date(byAdding: .day, value: 5, to: start)!

        let habit = Habit(
            name: "Finite daily habit",
            frequency: .daily,
            startDate: start,
            endDate: explicitEnd,
            goalDays: 30,
            reminderEnabled: true,
            reminderTime: start
        )

        #expect(habit.effectiveEndDate(calendar: calendar) == calendar.startOfDay(for: explicitEnd))
        #expect(habit.isScheduled(on: explicitEnd, calendar: calendar))
        #expect(!habit.isScheduled(on: afterEnd, calendar: calendar))
        #expect(habit.reminderEnabled)
        #expect(habit.frequency == .daily)
    }

    @Test
    func habitCategoryAndOrganizationMetadataAreRetained() {
        let category = HabitCategory(name: "Faith", colorHex: "#AF52DE")
        let habit = Habit(
            name: "Read",
            category: category.name,
            categoryCloudID: category.cloudID,
            timeOfDay: .morning,
            frequency: .weekly,
            goalDays: 40
        )

        #expect(habit.categoryCloudID == category.cloudID)
        #expect(habit.category == "Faith")
        #expect(habit.timeOfDay == .morning)
        #expect(habit.frequency == .weekly)
        #expect(!habit.isPerpetual)
    }

}
