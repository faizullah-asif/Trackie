import Charts
import SwiftData
import SwiftUI

struct InsightsView: View {
    private enum RankingLevel: String, CaseIterable, Identifiable {
        case calendars = "Calendars"
        case groups = "Groups"
        var id: String { rawValue }
    }

    @Environment(CalendarPreferencesStore.self) private var preferences
    @Environment(CalendarService.self) private var apple
    @Environment(GoogleCalendarService.self) private var google
    @Query private var tasks: [TaskItem]
    @Query private var habits: [Habit]
    @Query(sort: \TaskFolder.name) private var taskGroups: [TaskFolder]

    @AppStorage(CalendarProvider.storageKey) private var providerRaw = CalendarProvider.google.rawValue
    @State private var isRefreshing = false
    @State private var rankingLevel: RankingLevel = .calendars

    private var provider: CalendarProvider {
        CalendarProvider(rawValue: providerRaw) ?? .google
    }

    private var allCalendars: [TrackieCalendarDescriptor] {
        let source: [TrackieCalendarDescriptor]
        switch provider {
        case .google: source = google.trackieCalendars
        case .apple: source = apple.trackieCalendars
        case .none: source = []
        }
        return preferences.resolvedCalendars(source, for: provider)
    }

    private var includedCalendars: [TrackieCalendarDescriptor] {
        let ids = preferences.includedIDs(for: provider, available: allCalendars)
        return allCalendars.filter { ids.contains($0.id) }
    }

    private var sourceEvents: [CalendarEvent] {
        let ids = Set(includedCalendars.map(\.id))
        let values: [CalendarEvent]
        switch provider {
        case .google: values = google.events
        case .apple: values = apple.events
        case .none: values = []
        }
        let colors = Dictionary(uniqueKeysWithValues: includedCalendars.map { ($0.id, $0.colorHex) })
        return values
            .filter { ids.contains($0.calendarID) }
            .map { event in
                guard let color = colors[event.calendarID] else { return event }
                return event.replacingColor(with: color)
            }
    }

    private var isCalendarAuthorized: Bool {
        switch provider {
        case .google: google.isAuthorized
        case .apple: apple.access == .granted
        case .none: false
        }
    }

    private var widestInterval: DateInterval {
        let ranges = [preferences.summaryRange] + preferences.chartPreferences.map(\.range)
        let intervals = ranges.map { $0.interval() }
        return DateInterval(
            start: intervals.map(\.start).min() ?? InsightsDateRange.last7Days.interval().start,
            end: intervals.map(\.end).max() ?? InsightsDateRange.last7Days.interval().end
        )
    }

    private var summaryInterval: DateInterval { preferences.summaryRange.interval() }
    private var summaryEvents: [CalendarEvent] { timedEvents(in: summaryInterval) }
    private var summaryHours: Double { totalHours(events: summaryEvents, in: summaryInterval) }
    private var summaryDays: Int { preferences.summaryRange.dayCount() }
    private var summaryDaily: [DailyCalendarStack] { stackedDailySeries(in: summaryInterval) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: TrackieTheme.Metrics.sectionSpacing) {
                    summaryRangePicker

                    if isRefreshing {
                        Label("Refreshing included calendar activity…", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption)
                            .foregroundStyle(TrackieTheme.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !isCalendarAuthorized {
                        connectionCard
                    } else if includedCalendars.isEmpty {
                        noCalendarsCard
                    } else {
                        yourTimeCard
                        mostScheduledSection
                        customizableTrends
                        schedulePatterns
                    }

                    productivitySection
                    taskSection
                    habitSection
                }
                .padding()
                .padding(.bottom, 44)
            }
            .background(TrackieTheme.background)
            .navigationTitle("Insights")
            .task(id: InsightsLoadKey(provider: providerRaw, revision: preferences.revision)) {
                await refreshCalendarData()
            }
        }
    }

    private var summaryRangePicker: some View {
        Picker(
            "Summary range",
            selection: Binding(
                get: { preferences.summaryRange },
                set: { preferences.updateSummaryRange($0) }
            )
        ) {
            ForEach(InsightsDateRange.allCases) { range in
                Text(range.shortTitle).tag(range)
            }
        }
        .pickerStyle(.segmented)
    }

    private var connectionCard: some View {
        TrackieCard {
            ContentUnavailableView {
                Label(connectionTitle, systemImage: connectionIcon)
            } description: {
                Text(connectionMessage)
            }
            .frame(minHeight: 180)
        }
    }

    private var noCalendarsCard: some View {
        TrackieCard {
            ContentUnavailableView(
                "No included calendars",
                systemImage: "calendar.badge.minus",
                description: Text("Open Settings, include the calendars you want Trackie to analyze, then press Save.")
            )
            .frame(minHeight: 180)
        }
    }

    private var yourTimeCard: some View {
        TrackieSection(
            "Your Time",
            subtitle: "See how your scheduled time is distributed."
        ) {
            TrackieCard {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(summaryRangeTitle)
                            .font(.subheadline)
                            .foregroundStyle(TrackieTheme.secondary)
                        Text(formatDuration(summaryHours))
                            .font(.system(size: 42, weight: .medium, design: .rounded))
                            .monospacedDigit()
                        Text("\(formatDuration(summaryHours / Double(max(1, summaryDays)))) daily average · \(summaryEvents.count) events")
                            .font(.caption)
                            .foregroundStyle(TrackieTheme.secondary)
                    }

                    if summaryEvents.isEmpty {
                        emptyState("No timed events in this range.")
                    } else {
                        if !preferences.groups.isEmpty {
                            Picker("Distribution level", selection: $rankingLevel) {
                                ForEach(RankingLevel.allCases) { level in
                                    Text(level.rawValue).tag(level)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        ProportionalCircleChart(
                            rows: rankingLevel == .calendars ? calendarRankings : groupRankings,
                            itemNoun: rankingLevel == .calendars ? "calendar" : "calendar group"
                        )
                    }
                }
            }
        }
    }

    private var mostScheduledSection: some View {
        TrackieSection(
            "Most Scheduled",
            subtitle: rankingLevel == .calendars
                ? "Calendars ranked by total scheduled time."
                : "Calendar groups ranked by total scheduled time."
        ) {
            TrackieCard {
                VStack(spacing: 14) {
                    if !preferences.groups.isEmpty {
                        Picker("Ranking level", selection: $rankingLevel) {
                            ForEach(RankingLevel.allCases) { level in
                                Text(level.rawValue).tag(level)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    let rankings = rankingLevel == .calendars ? calendarRankings : groupRankings
                    if rankings.isEmpty {
                        emptyState(rankingLevel == .calendars ? "No included calendars." : "Create a calendar group in Settings.")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(rankings.enumerated()), id: \.element.id) { index, row in
                                RankingRow(row: row)
                                if index < rankings.count - 1 {
                                    Divider().padding(.leading, 28)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var customizableTrends: some View {
        TrackieSection(
            "Trends",
            subtitle: "Choose a calendar or group and a time range for each chart"
        ) {
            VStack(spacing: 14) {
                ForEach(0..<3, id: \.self) { index in
                    CalendarTrendCard(
                        index: index,
                        preference: preferences.chartPreferences[index],
                        metric: preferences.resolvedMetric(at: index, calendars: includedCalendars),
                        calendars: includedCalendars,
                        groups: preferences.groups.map { group in
                            var resolved = group
                            resolved.colorHex = preferences.groupColorHex(group)
                            return resolved
                        }.sorted { $0.name.trackieSortKey < $1.name.trackieSortKey },
                        events: sourceEvents,
                        onMetricChange: { preferences.updateChart(at: index, metric: $0) },
                        onRangeChange: { preferences.updateChart(at: index, range: $0) }
                    )
                }
            }
        }
    }

    private var schedulePatterns: some View {
        TrackieSection(
            "Schedule Patterns",
            subtitle: "When your included calendars use the most time"
        ) {
            TrackieCard {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Time of day")
                        .font(.subheadline.weight(.semibold))
                    Chart(timeOfDayRows) { row in
                        BarMark(
                            x: .value("Hours", row.hours),
                            y: .value("Period", row.name)
                        )
                        .foregroundStyle(row.color)
                        .cornerRadius(5)
                        .annotation(position: .trailing) {
                            Text(formatDuration(row.hours))
                                .font(.caption2)
                                .foregroundStyle(TrackieTheme.secondary)
                        }
                    }
                    .chartXAxis(.hidden)
                    .frame(height: 150)

                    Divider()

                    HStack(spacing: 10) {
                        insightSignal("Busiest", value: busiestDayTitle, icon: "calendar.badge.clock", color: TrackieTheme.flame)
                        insightSignal("Longest", value: longestEventTitle, icon: "arrow.left.and.right", color: TrackieTheme.mint)
                        insightSignal("Avg event", value: averageEventTitle, icon: "clock.fill", color: TrackieTheme.blue)
                    }
                }
            }
        }
    }

    private var productivitySection: some View {
        let completed = completedTasks.count
        let overdue = tasks.filter { !$0.isCompleted && ($0.dueDate ?? .distantFuture) < .now }.count
        let habitRate = overallHabitRate
        return TrackieSection("Productivity", subtitle: "Tasks and habits in the selected summary range") {
            HStack(spacing: 12) {
                MetricTile(title: "Completed", value: "\(completed)", detail: "tasks finished", icon: "checkmark.circle.fill", color: TrackieTheme.task)
                MetricTile(title: "Habit rate", value: habitRate.formatted(.percent.precision(.fractionLength(0))), detail: "scheduled check-ins", icon: "repeat.circle.fill", color: TrackieTheme.habit)
                MetricTile(title: "Overdue", value: "\(overdue)", detail: overdue == 1 ? "open task" : "open tasks", icon: "exclamationmark.circle.fill", color: TrackieTheme.heart)
            }
        }
    }

    private var taskSection: some View {
        TrackieSection(
            "Task Time",
            subtitle: "Tracked completion time by Task Group"
        ) {
            TrackieCard {
                if taskGroupRows.isEmpty {
                    emptyState("Complete tasks to see tracked time by Task Group.")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(taskGroupRows.enumerated()), id: \.element.id) { index, row in
                            HStack(spacing: 11) {
                                Circle().fill(row.color).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(row.name).font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(TaskDuration.text(hours: row.hours)).font(.caption.weight(.semibold))
                                    }
                                    GeometryReader { geometry in
                                        Capsule()
                                            .fill(TrackieTheme.secondarySurface)
                                            .overlay(alignment: .leading) {
                                                Capsule().fill(row.color).frame(width: geometry.size.width * row.fraction)
                                            }
                                    }
                                    .frame(height: 5)
                                }
                            }
                            .padding(.vertical, 10)
                            if index < taskGroupRows.count - 1 { Divider().padding(.leading, 21) }
                        }
                    }
                }
            }
        }
    }

    private var habitSection: some View {
        TrackieSection("Habit Consistency", subtitle: "Scheduled completions during the selected summary range") {
            TrackieCard {
                if habits.isEmpty {
                    emptyState("Create a habit to begin tracking consistency.")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(habitRows.enumerated()), id: \.element.id) { index, row in
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle().stroke(TrackieTheme.secondarySurface, lineWidth: 6)
                                    Circle()
                                        .trim(from: 0, to: row.rate)
                                        .stroke(row.color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                }
                                .frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.name).font(.subheadline.weight(.semibold))
                                    Text("\(row.completed) of \(row.scheduled) scheduled days")
                                        .font(.caption2)
                                        .foregroundStyle(TrackieTheme.secondary)
                                }
                                Spacer()
                                Text(row.rate.formatted(.percent.precision(.fractionLength(0))))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(row.color)
                            }
                            .padding(.vertical, 9)
                            if index < habitRows.count - 1 { Divider().padding(.leading, 52) }
                        }
                    }
                }
            }
        }
    }

    private var calendarRankings: [InsightRanking] {
        let total = max(0.0001, summaryHours)
        return includedCalendars.map { item in
            let hours = totalHours(
                events: summaryEvents.filter { $0.calendarID == item.id },
                in: summaryInterval
            )
            return InsightRanking(
                id: item.id,
                name: item.name,
                hours: hours,
                fraction: hours / total,
                color: Color(hex: item.colorHex)
            )
        }
        .sorted { $0.hours == $1.hours ? $0.name < $1.name : $0.hours > $1.hours }
    }

    private var groupRankings: [InsightRanking] {
        let included = Set(includedCalendars.map(\.id))
        let raw = preferences.groups.map { group -> (CalendarGroupDefinition, Double) in
            let ids = group.calendarIDs.intersection(included)
            let hours = totalHours(events: summaryEvents.filter { ids.contains($0.calendarID) }, in: summaryInterval)
            return (group, hours)
        }
        let total = max(0.0001, raw.reduce(0) { $0 + $1.1 })
        return raw.map { group, hours in
            InsightRanking(
                id: group.id,
                name: group.name,
                hours: hours,
                fraction: hours / total,
                color: Color(hex: preferences.groupColorHex(group))
            )
        }
        .sorted { $0.hours == $1.hours ? $0.name < $1.name : $0.hours > $1.hours }
    }

    private var completedTasks: [TaskItem] {
        tasks.filter {
            guard let date = $0.completedAt else { return false }
            return summaryInterval.contains(date)
        }
    }

    private var taskGroupRows: [TaskGroupInsight] {
        var hoursByID: [String: Double] = [:]
        for task in completedTasks {
            let key = task.folderCloudID ?? "ungrouped"
            let hours = task.actualHours > 0 ? task.actualHours : task.estimatedHours
            hoursByID[key, default: 0] += hours
        }
        let maximum = max(0.0001, hoursByID.values.max() ?? 0)
        return hoursByID.map { id, hours in
            let group = taskGroups.first { $0.cloudID == id }
            return TaskGroupInsight(
                id: id,
                name: group?.name ?? "Ungrouped",
                hours: hours,
                fraction: hours / maximum,
                color: group.map { Color(hex: $0.colorHex) } ?? TrackieTheme.tertiary
            )
        }
        .sorted { $0.hours > $1.hours }
    }

    private var habitRows: [HabitInsight] {
        let dates = dates(in: summaryInterval)
        return habits.map { habit in
            let scheduled = dates.filter { habit.isScheduled(on: $0) }
            let completed = scheduled.filter { habit.isComplete(on: $0) }.count
            return HabitInsight(
                id: habit.cloudID,
                name: habit.name,
                scheduled: scheduled.count,
                completed: completed,
                rate: scheduled.isEmpty ? 0 : Double(completed) / Double(scheduled.count),
                color: Color(hex: habit.colorHex)
            )
        }
        .sorted { $0.rate == $1.rate ? $0.name < $1.name : $0.rate > $1.rate }
    }

    private var overallHabitRate: Double {
        let due = habitRows.reduce(0) { $0 + $1.scheduled }
        guard due > 0 else { return 0 }
        return Double(habitRows.reduce(0) { $0 + $1.completed }) / Double(due)
    }

    private var timeOfDayRows: [TimeBucket] {
        let definitions: [(String, Int, Int, Color)] = [
            ("Morning", 5, 12, TrackieTheme.gold),
            ("Afternoon", 12, 17, TrackieTheme.flame),
            ("Evening", 17, 22, TrackieTheme.purple),
            ("Late night", 22, 29, TrackieTheme.blue)
        ]
        return definitions.map { name, startHour, endHour, color in
            var total = 0.0
            for day in dates(in: summaryInterval) {
                let start = Calendar.current.date(byAdding: .hour, value: startHour, to: day)!
                let end = Calendar.current.date(byAdding: .hour, value: endHour, to: day)!
                let bucket = DateInterval(start: start, end: end)
                total += summaryEvents.reduce(0) { $0 + clippedHours($1, in: bucket) }
            }
            return TimeBucket(name: name, hours: total, color: color)
        }
    }

    private var busiestDayTitle: String {
        guard let point = dailyTotals(in: summaryInterval).max(by: { $0.hours < $1.hours }), point.hours > 0 else {
            return "—"
        }
        return point.date.formatted(.dateTime.weekday(.abbreviated))
    }

    private var longestEventTitle: String {
        guard let longest = summaryEvents.max(by: { clippedHours($0, in: summaryInterval) < clippedHours($1, in: summaryInterval) }) else {
            return "—"
        }
        return formatDuration(clippedHours(longest, in: summaryInterval))
    }

    private var averageEventTitle: String {
        guard !summaryEvents.isEmpty else { return "—" }
        return formatDuration(summaryHours / Double(summaryEvents.count))
    }

    private var summaryRangeTitle: String {
        let end = Calendar.current.date(byAdding: .day, value: -1, to: summaryInterval.end)!
        if Calendar.current.isDate(summaryInterval.start, inSameDayAs: end) {
            return summaryInterval.start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        }
        return "\(summaryInterval.start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private var connectionTitle: String {
        switch provider {
        case .google: "Connect Google Calendar"
        case .apple: "Allow Apple Calendar"
        case .none: "Calendar insights are off"
        }
    }

    private var connectionIcon: String {
        switch provider {
        case .google: "g.circle.fill"
        case .apple: "calendar"
        case .none: "calendar.badge.minus"
        }
    }

    private var connectionMessage: String {
        switch provider {
        case .google: "Connect Google Calendar in Settings to analyze scheduled time."
        case .apple: "Allow calendar access in Settings to analyze scheduled time."
        case .none: "Choose Google or Apple as your calendar source in Settings."
        }
    }

    private func refreshCalendarData() async {
        isRefreshing = true
        defer { isRefreshing = false }
        switch provider {
        case .google:
            await google.restore()
            google.applyPermanentSelection(preferences)
            if google.isAuthorized { await google.loadEvents(in: widestInterval) }
        case .apple:
            apple.refreshAccessState()
            apple.applyPermanentSelection(preferences)
            apple.loadEvents(in: widestInterval)
        case .none:
            break
        }
    }

    private func timedEvents(in interval: DateInterval) -> [CalendarEvent] {
        sourceEvents.filter { !$0.isAllDay && $0.start < interval.end && $0.end > interval.start }
    }

    private func clippedHours(_ event: CalendarEvent, in interval: DateInterval) -> Double {
        let start = max(event.start, interval.start)
        let end = min(event.end, interval.end)
        return max(0, end.timeIntervalSince(start) / 3_600)
    }

    private func totalHours(events: [CalendarEvent], in interval: DateInterval) -> Double {
        events.reduce(0) { $0 + clippedHours($1, in: interval) }
    }

    private func dates(in interval: DateInterval) -> [Date] {
        var values: [Date] = []
        var date = Calendar.current.startOfDay(for: interval.start)
        while date < interval.end {
            values.append(date)
            date = Calendar.current.date(byAdding: .day, value: 1, to: date)!
        }
        return values
    }

    private func dailyTotals(in interval: DateInterval) -> [DailyTotal] {
        let events = timedEvents(in: interval)
        return dates(in: interval).map { day in
            let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: day)!
            let dayInterval = DateInterval(start: day, end: min(dayEnd, interval.end))
            return DailyTotal(
                date: day,
                hours: events.reduce(0) { $0 + clippedHours($1, in: dayInterval) }
            )
        }
    }

    private func stackedDailySeries(in interval: DateInterval) -> [DailyCalendarStack] {
        let events = timedEvents(in: interval)
        return dates(in: interval).flatMap { day in
            let end = Calendar.current.date(byAdding: .day, value: 1, to: day)!
            let dayInterval = DateInterval(start: day, end: min(end, interval.end))
            return includedCalendars.compactMap { calendar -> DailyCalendarStack? in
                let hours = events
                    .filter { $0.calendarID == calendar.id }
                    .reduce(0) { $0 + clippedHours($1, in: dayInterval) }
                guard hours > 0 else { return nil }
                return DailyCalendarStack(
                    id: "\(day.timeIntervalSince1970)-\(calendar.id)",
                    date: day,
                    hours: hours,
                    color: Color(hex: calendar.colorHex)
                )
            }
        }
    }

    private func insightSignal(_ title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).foregroundStyle(color)
            Text(value)
                .font(.system(.headline, design: .rounded, weight: .bold))
                .lineLimit(1)
            Text(title)
                .font(.caption2)
                .foregroundStyle(TrackieTheme.secondary)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(TrackieTheme.secondary)
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
            .multilineTextAlignment(.center)
    }
}

private struct CalendarTrendCard: View {
    let index: Int
    let preference: InsightsChartPreference
    let metric: CalendarMetricReference?
    let calendars: [TrackieCalendarDescriptor]
    let groups: [CalendarGroupDefinition]
    let events: [CalendarEvent]
    let onMetricChange: (CalendarMetricReference) -> Void
    let onRangeChange: (InsightsDateRange) -> Void

    @State private var selectedDate: Date?

    private var display: TrendMetricDisplay? {
        guard let metric else { return nil }
        switch metric {
        case .calendar(let id):
            guard let calendar = calendars.first(where: { $0.id == id }) else { return nil }
            return TrendMetricDisplay(
                name: calendar.name,
                color: Color(hex: calendar.colorHex),
                calendarIDs: [id]
            )
        case .group(let id):
            guard let group = groups.first(where: { $0.id == id }) else { return nil }
            let included = Set(calendars.map(\.id))
            return TrendMetricDisplay(
                name: group.name,
                color: Color(hex: group.colorHex ?? TrackieColorPalette.defaultHex(for: group.id)),
                calendarIDs: group.calendarIDs.intersection(included)
            )
        }
    }

    private var interval: DateInterval { preference.range.interval() }

    private var points: [DailyTotal] {
        guard let display else { return [] }
        let source = events.filter {
            !$0.isAllDay && display.calendarIDs.contains($0.calendarID)
                && $0.start < interval.end && $0.end > interval.start
        }
        var date = Calendar.current.startOfDay(for: interval.start)
        var values: [DailyTotal] = []
        while date < interval.end {
            let end = Calendar.current.date(byAdding: .day, value: 1, to: date)!
            let day = DateInterval(start: date, end: min(end, interval.end))
            let hours = source.reduce(0) { total, event in
                let start = max(event.start, day.start)
                let end = min(event.end, day.end)
                return total + max(0, end.timeIntervalSince(start) / 3_600)
            }
            values.append(DailyTotal(date: date, hours: hours))
            date = end
        }
        return values
    }

    private var selectedPoint: DailyTotal? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }

    private var chartSelection: Binding<Date?> {
        Binding(
            get: { selectedDate },
            set: { proposedDate in
                guard let proposedDate else {
                    selectedDate = nil
                    return
                }
                // Snap every part of the interaction to the same domain value.
                // Swift Charts handles plot-area padding and responsive geometry;
                // Trackie only resolves that domain value to the nearest daily point.
                selectedDate = points.min {
                    abs($0.date.timeIntervalSince(proposedDate)) < abs($1.date.timeIntervalSince(proposedDate))
                }?.date
            }
        )
    }

    private var total: Double { points.reduce(0) { $0 + $1.hours } }

    var body: some View {
        TrackieCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Menu {
                        if !calendars.isEmpty {
                            Section("Calendars") {
                                ForEach(calendars) { calendar in
                                    Button {
                                        onMetricChange(.calendar(calendar.id))
                                    } label: {
                                        Label {
                                            Text(calendar.name)
                                        } icon: {
                                            Image(systemName: "calendar")
                                                .foregroundStyle(Color(hex: calendar.colorHex))
                                        }
                                    }
                                    .tint(Color(hex: calendar.colorHex))
                                }
                            }
                        }
                        if !groups.isEmpty {
                            Section("Groups") {
                                ForEach(groups) { group in
                                    Button {
                                        onMetricChange(.group(group.id))
                                    } label: {
                                        Label {
                                            Text(group.name)
                                        } icon: {
                                            Image(systemName: "square.grid.2x2.fill")
                                                .foregroundStyle(Color(hex: group.colorHex ?? TrackieColorPalette.defaultHex(for: group.id)))
                                        }
                                    }
                                    .tint(Color(hex: group.colorHex ?? TrackieColorPalette.defaultHex(for: group.id)))
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Circle().fill(display?.color ?? TrackieTheme.tertiary).frame(width: 9, height: 9)
                            Text(display?.name ?? "Choose a metric")
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(TrackieTheme.secondary)
                        }
                    }
                    Spacer()
                    Text("Trend \(index + 1)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TrackieTheme.secondary)
                }

                Picker(
                    "Trend range",
                    selection: Binding(get: { preference.range }, set: onRangeChange)
                ) {
                    ForEach(InsightsDateRange.allCases) { range in
                        Text(range.shortTitle).tag(range)
                    }
                }
                .pickerStyle(.segmented)

                HStack(alignment: .firstTextBaseline) {
                    Text(selectedPoint?.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) ?? preference.range.title)
                        .font(.caption)
                        .foregroundStyle(TrackieTheme.secondary)
                    Spacer()
                    Text(formatDuration(selectedPoint?.hours ?? total))
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(display?.color ?? TrackieTheme.tertiary)
                }

                if display == nil {
                    Text("Include a calendar or create a group in Settings.")
                        .font(.subheadline)
                        .foregroundStyle(TrackieTheme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 150, alignment: .center)
                } else {
                    Chart {
                        ForEach(points) { point in
                            AreaMark(
                                x: .value("Day", point.date),
                                y: .value("Hours", point.hours)
                            )
                            .foregroundStyle(TrackieTheme.areaFill(display!.color))
                            .interpolationMethod(.catmullRom)

                            LineMark(
                                x: .value("Day", point.date),
                                y: .value("Hours", point.hours)
                            )
                            .foregroundStyle(display!.color)
                            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.catmullRom)
                        }

                        if let selectedPoint {
                            RuleMark(x: .value("Selected", selectedPoint.date))
                                .foregroundStyle(TrackieTheme.secondary.opacity(0.55))
                            PointMark(
                                x: .value("Selected day", selectedPoint.date),
                                y: .value("Selected hours", selectedPoint.hours)
                            )
                            .foregroundStyle(display!.color)
                            .symbolSize(70)
                        }
                    }
                    .chartXSelection(value: chartSelection)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: min(points.count, 6))) { _ in
                            AxisGridLine().foregroundStyle(TrackieTheme.border)
                            AxisValueLabel(format: .dateTime.weekday(.narrow))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .trailing) { value in
                            AxisGridLine().foregroundStyle(TrackieTheme.border)
                            AxisValueLabel {
                                if let hours = value.as(Double.self) { Text("\(hours.formatted(.number.precision(.fractionLength(0...1))))h") }
                            }
                        }
                    }
                    .chartYScale(domain: 0...max(1, (points.map(\.hours).max() ?? 0) * 1.18))
                    .frame(height: 190)
                }
            }
        }
    }
}

private struct RankingRow: View {
    let row: InsightRanking

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(row.color).frame(width: 11, height: 11)
            Text(row.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(formatDuration(row.hours)).font(.caption.weight(.semibold))
                Text(row.fraction.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption2)
                    .foregroundStyle(TrackieTheme.secondary)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.name), \(formatDuration(row.hours)), \(row.fraction.formatted(.percent.precision(.fractionLength(1))))")
    }
}

private struct ProportionalCircleChart: View {
    let rows: [InsightRanking]
    let itemNoun: String

    @State private var selectedID: String?
    @State private var showsAllLegendRows = false

    private let maximumDiameter: CGFloat = 172

    private var positiveRows: [InsightRanking] { rows.filter { $0.hours > 0 } }
    private var maximumHours: Double { positiveRows.map(\.hours).max() ?? 0 }
    private var selectedRow: InsightRanking? { rows.first { $0.id == selectedID } }
    private var zeroCount: Int { rows.count - positiveRows.count }
    private var legendRows: ArraySlice<InsightRanking> {
        rows.prefix(showsAllLegendRows ? rows.count : min(6, rows.count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ProportionalCircleFlowLayout(spacing: 8) {
                ForEach(positiveRows) { row in
                    bubble(row)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)

            if let selectedRow {
                HStack(spacing: 10) {
                    Circle().fill(selectedRow.color).frame(width: 12, height: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedRow.name).font(.subheadline.weight(.bold))
                        Text("\(formatDuration(selectedRow.hours)) · \(selectedRow.fraction.formatted(.percent.precision(.fractionLength(1)))) of scheduled time")
                            .font(.caption)
                            .foregroundStyle(TrackieTheme.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(selectedRow.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                Text("Tap a circle for its \(itemNoun), duration, and share of scheduled time.")
                    .font(.caption)
                    .foregroundStyle(TrackieTheme.secondary)
            }

            Divider()

            VStack(spacing: 0) {
                ForEach(Array(legendRows.enumerated()), id: \.element.id) { index, row in
                    RankingRow(row: row)
                    if index < legendRows.count - 1 { Divider().padding(.leading, 21) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Scheduled time by \(itemNoun)")

            if rows.count > 6 {
                Button(showsAllLegendRows ? "Show fewer" : "Show all \(rows.count) \(pluralizedItemNoun)") {
                    withAnimation(.snappy) { showsAllLegendRows.toggle() }
                }
                .font(.subheadline.weight(.semibold))
            }

            if zeroCount > 0 {
                Text("\(zeroCount) \(zeroCount == 1 ? "\(itemNoun) has" : "\(pluralizedItemNoun) have") no timed events in this range; they remain listed above as 0m.")
                    .font(.caption2)
                    .foregroundStyle(TrackieTheme.secondary)
            }
        }
    }

    private var pluralizedItemNoun: String {
        itemNoun == "calendar group" ? "calendar groups" : "calendars"
    }

    private func bubble(_ row: InsightRanking) -> some View {
        let diameter = maximumHours <= 0
            ? 0
            : maximumDiameter * sqrt(row.hours / maximumHours)
        let hitSize = max(44, diameter)
        let selected = selectedID == row.id

        return Button {
            withAnimation(.snappy) { selectedID = selected ? nil : row.id }
        } label: {
            ZStack {
                Circle()
                    .fill(row.color.opacity(selected ? 1 : 0.88))
                    .frame(width: diameter, height: diameter)
                    .overlay {
                        Circle()
                            .stroke(.white.opacity(selected ? 0.95 : 0.42), lineWidth: selected ? 4 : 1.5)
                    }
                    .shadow(color: row.color.opacity(0.24), radius: selected ? 9 : 4, y: 3)

                if diameter >= 66 {
                    VStack(spacing: 2) {
                        Text(row.name)
                            .font(.system(size: diameter >= 110 ? 13 : 10, weight: .bold, design: .rounded))
                            .lineLimit(2)
                            .minimumScaleFactor(0.68)
                        if diameter >= 92 {
                            Text(row.fraction.formatted(.percent.precision(.fractionLength(0))))
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                        }
                    }
                    .foregroundStyle(row.color.accessibleForeground)
                    .multilineTextAlignment(.center)
                    .padding(max(7, diameter * 0.12))
                    .frame(width: diameter, height: diameter)
                }
            }
            .frame(width: hitSize, height: hitSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(row.name)
        .accessibilityValue("\(formatDuration(row.hours)), \(row.fraction.formatted(.percent.precision(.fractionLength(1)))) of scheduled time")
        .accessibilityHint("Shows \(itemNoun) details")
    }
}

private struct ProportionalCircleFlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let width = max(1, proposal.width ?? 320)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x + size.width / 2, y: y + size.height / 2),
                anchor: .center,
                proposal: ProposedViewSize(size)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct InsightsLoadKey: Hashable {
    let provider: String
    let revision: Int
}

private struct DailyTotal: Identifiable {
    var id: Date { date }
    let date: Date
    let hours: Double
}

private struct DailyCalendarStack: Identifiable {
    let id: String
    let date: Date
    let hours: Double
    let color: Color
}

private struct InsightRanking: Identifiable {
    let id: String
    let name: String
    let hours: Double
    let fraction: Double
    let color: Color
}

private struct TrendMetricDisplay {
    let name: String
    let color: Color
    let calendarIDs: Set<String>
}

private struct TaskGroupInsight: Identifiable {
    let id: String
    let name: String
    let hours: Double
    let fraction: Double
    let color: Color
}

private struct HabitInsight: Identifiable {
    let id: String
    let name: String
    let scheduled: Int
    let completed: Int
    let rate: Double
    let color: Color
}

private struct TimeBucket: Identifiable {
    var id: String { name }
    let name: String
    let hours: Double
    let color: Color
}

private func formatDuration(_ hours: Double) -> String {
    guard hours.isFinite, hours > 0 else { return "0m" }
    let totalMinutes = Int((hours * 60).rounded())
    let wholeHours = totalMinutes / 60
    let minutes = totalMinutes % 60
    if wholeHours == 0 { return "\(minutes)m" }
    if minutes == 0 { return "\(wholeHours)h" }
    return "\(wholeHours)h \(minutes)m"
}
