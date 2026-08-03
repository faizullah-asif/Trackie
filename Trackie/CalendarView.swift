import SwiftUI

struct CalendarView: View {
    enum Presentation: String, CaseIterable, Identifiable {
        case calendar
        case events

        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var icon: String { self == .calendar ? "calendar" : "list.bullet" }
    }

    enum Mode: String, CaseIterable, Identifiable {
        case today, threeDays, week, month, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .today: "Today"
            case .threeDays: "3 Days"
            case .custom: "Custom"
            case .week: "Week"
            case .month: "Month"
            }
        }
        var icon: String {
            switch self {
            case .today: "calendar.day.timeline.left"
            case .threeDays: "rectangle.split.3x1"
            case .custom: "calendar.badge.clock"
            case .week: "calendar"
            case .month: "calendar.circle"
            }
        }
    }

    @Environment(CalendarPreferencesStore.self) private var preferences
    @Environment(CalendarService.self) private var apple
    @Environment(GoogleCalendarService.self) private var google
    @AppStorage(CalendarProvider.storageKey) private var providerRaw = CalendarProvider.google.rawValue
    @AppStorage("trackie.calendar.mode") private var savedModeRaw = Mode.threeDays.rawValue
    @AppStorage("trackie.calendar.presentation") private var savedPresentationRaw = Presentation.calendar.rawValue
    @State private var mode: Mode = .threeDays
    @State private var presentation: Presentation = .calendar
    @State private var offset = 0
    @State private var customStart = Calendar.current.startOfDay(for: .now)
    @State private var customEnd = Calendar.current.date(byAdding: .day, value: 4, to: .now)!
    @State private var showingCustomRange = false
    @State private var loadTask: Task<Void, Never>?

    private var provider: CalendarProvider {
        CalendarProvider(rawValue: providerRaw) ?? .google
    }
    private var activeEvents: [CalendarEvent] {
        let source: [CalendarEvent]
        let calendars: [TrackieCalendarDescriptor]
        switch provider {
        case .google:
            source = google.events
            calendars = google.trackieCalendars
        case .apple:
            source = apple.events
            calendars = apple.trackieCalendars
        case .none:
            return []
        }
        let resolved = preferences.resolvedCalendars(calendars, for: provider)
        let colors = Dictionary(uniqueKeysWithValues: resolved.map { ($0.id, $0.colorHex) })
        return source.map { event in
            guard let color = colors[event.calendarID] else { return event }
            return event.replacingColor(with: color)
        }
    }
    private var calendar: Calendar { .current }

    private var interval: DateInterval {
        let today = calendar.startOfDay(for: .now)
        switch mode {
        case .today:
            let start = calendar.date(byAdding: .day, value: offset, to: today)!
            return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start)!)
        case .threeDays:
            let start = calendar.date(byAdding: .day, value: offset * 3, to: today)!
            return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 3, to: start)!)
        case .custom:
            let base = calendar.startOfDay(for: customStart)
            let duration = max(1, calendar.dateComponents([.day], from: base, to: calendar.startOfDay(for: customEnd)).day! + 1)
            let start = calendar.date(byAdding: .day, value: offset * duration, to: base)!
            return DateInterval(start: start, end: calendar.date(byAdding: .day, value: duration, to: start)!)
        case .week:
            let base = calendar.dateInterval(of: .weekOfYear, for: today)!.start
            let start = calendar.date(byAdding: .weekOfYear, value: offset, to: base)!
            return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 7, to: start)!)
        case .month:
            let base = calendar.dateInterval(of: .month, for: today)!.start
            let start = calendar.date(byAdding: .month, value: offset, to: base)!
            return DateInterval(start: start, end: calendar.date(byAdding: .month, value: 1, to: start)!)
        }
    }

    private var days: [Date] {
        var result: [Date] = []
        var day = interval.start
        while day < interval.end {
            result.append(day)
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return result
    }

    var body: some View {
        NavigationStack {
            Group {
                switch provider {
                case .google: googleContent
                case .apple: appleContent
                case .none: noCalendarContent
                }
            }
            .background(TrackieTheme.background)
            .navigationTitle("Calendar")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if provider != .none && !interval.contains(.now) {
                        Button("Go to Today") {
                            offset = 0
                            if mode == .custom {
                                let duration = max(
                                    1,
                                    calendar.dateComponents(
                                        [.day],
                                        from: calendar.startOfDay(for: customStart),
                                        to: calendar.startOfDay(for: customEnd)
                                    ).day! + 1
                                )
                                customStart = calendar.startOfDay(for: .now)
                                customEnd = calendar.date(byAdding: .day, value: duration - 1, to: customStart)!
                            }
                            loadEvents()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .sheet(isPresented: $showingCustomRange) {
                CustomRangePicker(start: $customStart, end: $customEnd) {
                    mode = .custom
                    offset = 0
                    showingCustomRange = false
                    loadEvents()
                }
                .presentationDetents([.medium])
            }
            .onChange(of: mode) { _, value in
                savedModeRaw = value.rawValue
                offset = 0
                if value == .custom { showingCustomRange = true }
                loadEvents()
            }
            .onChange(of: presentation) { _, value in
                savedPresentationRaw = value.rawValue
            }
            .onChange(of: offset) { _, _ in loadEvents() }
            .onChange(of: providerRaw) { _, _ in applyPreferencesAndLoad() }
            .onChange(of: preferences.revision) { _, _ in applyPreferencesAndLoad() }
            .task {
                mode = Mode(rawValue: savedModeRaw) ?? .threeDays
                presentation = Presentation(rawValue: savedPresentationRaw) ?? .calendar
                apple.refreshAccessState()
                await google.restore()
                applyPreferencesAndLoad()
            }
            .onDisappear {
                loadTask?.cancel()
            }
        }
    }

    private var noCalendarContent: some View {
        ContentUnavailableView {
            Label("Calendar is turned off", systemImage: "calendar.badge.minus")
        } description: {
            Text("Choose Google Calendar or Apple Calendar under “Where to source calendar data from” in Settings.")
        }
    }

    @ViewBuilder
    private var appleContent: some View {
        switch apple.access {
        case .unknown:
            ContentUnavailableView {
                Label("Connect Apple Calendar", systemImage: "calendar")
            } description: {
                Text("Trackie only reads your schedule and never edits events.")
            } actions: {
                Button("Allow calendar access") {
                    Task {
                        await apple.requestAccess()
                        loadEvents()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        case .denied:
            ContentUnavailableView(
                "Calendar access is off",
                systemImage: "calendar.badge.exclamationmark",
                description: Text("Enable full calendar access in Settings.")
            )
        case .granted:
            calendarBody
        }
    }

    @ViewBuilder
    private var googleContent: some View {
        switch google.state {
        case .needsConfiguration:
            ContentUnavailableView(
                "Google setup is incomplete",
                systemImage: "g.circle",
                description: Text("Trackie needs its Google OAuth client configuration.")
            )
        case .signedOut:
            ContentUnavailableView {
                Label("Connect Google Calendar", systemImage: "g.circle.fill")
            } description: {
                Text("Import all your Google calendars directly with read-only access.")
            } actions: {
                Button("Continue with Google") {
                    Task {
                        await google.connect()
                        google.applyPermanentSelection(preferences)
                        await google.loadEvents(in: interval)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        case .connecting:
            ProgressView("Connecting Google Calendar…")
        case .connected:
            calendarBody
        case .failed(let message):
            if google.isAuthorized {
                calendarBody
                    .overlay(alignment: .top) {
                        CalendarLoadBanner(message: message)
                            .padding(.horizontal)
                            .padding(.top, 6)
                    }
            } else {
                ContentUnavailableView {
                    Label("Google Calendar needs attention", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Reconnect") { Task { await google.connect() } }
                }
            }
        }
    }

    private var calendarBody: some View {
        VStack(spacing: 0) {
            controlBar
            if presentation == .events {
                CalendarAgendaView(interval: interval, events: activeEvents)
            } else if mode == .month {
                MonthCalendarGrid(interval: interval, events: activeEvents)
            } else {
                CalendarTimeline(days: days, events: activeEvents)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: 54)
        }
    }

    private var controlBar: some View {
        VStack(spacing: 12) {
            HStack {
                Menu {
                    Picker("Calendar view", selection: $mode) {
                        ForEach(Mode.allCases) { value in
                            Label(value.title, systemImage: value.icon).tag(value)
                        }
                    }
                } label: {
                    Label(mode.title, systemImage: mode.icon)
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(TrackieTheme.calendar.opacity(0.13), in: Capsule())
                        .foregroundStyle(TrackieTheme.calendar)
                }
                Spacer()
                Button("Previous", systemImage: "chevron.left") { offset -= 1 }
                    .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
                Button("Next", systemImage: "chevron.right") { offset += 1 }
                    .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(periodTitle)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                    Text(periodSubtitle)
                        .font(.caption)
                        .foregroundStyle(TrackieTheme.secondary)
                }
                Spacer()
                if mode == .custom {
                    Button("Change dates") { showingCustomRange = true }
                        .font(.caption.weight(.semibold))
                }
            }
            HStack(spacing: 10) {
                Picker("Calendar presentation", selection: $presentation) {
                    ForEach(Presentation.allCases) { value in
                        Label(value.title, systemImage: value.icon).tag(value)
                    }
                }
                .pickerStyle(.segmented)

                if provider == .google && google.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Loading calendar")
                }
            }

            if provider == .google, let message = google.lastError {
                CalendarLoadBanner(message: message)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(.bar)
    }

    private var periodTitle: String {
        CalendarRangeTitleFormatter.title(for: interval, monthOnly: mode == .month, calendar: calendar)
    }

    private var periodSubtitle: String {
        let timed = activeEvents.filter { !$0.isAllDay }
        let hours = timed.reduce(0) { $0 + $1.durationHours }
        return "\(timed.count) timed events · \(hours.formatted(.number.precision(.fractionLength(0...1)))) scheduled hours"
    }

    private func loadEvents() {
        loadTask?.cancel()
        let requestedInterval = interval
        switch provider {
        case .google:
            loadTask = Task {
                await google.loadEvents(in: requestedInterval)
            }
        case .apple:
            apple.loadEvents(in: requestedInterval)
        case .none:
            break
        }
    }

    private func applyPreferencesAndLoad() {
        switch provider {
        case .google: google.applyPermanentSelection(preferences)
        case .apple: apple.applyPermanentSelection(preferences)
        case .none: break
        }
        loadEvents()
    }
}

enum CalendarRangeTitleFormatter {
    static func title(
        for interval: DateInterval,
        monthOnly: Bool = false,
        calendar: Calendar = .current
    ) -> String {
        if monthOnly {
            return interval.start.formatted(.dateTime.month(.wide).year())
        }

        let last = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.start
        if calendar.isDate(interval.start, inSameDayAs: last) {
            return interval.start.formatted(.dateTime.month(.wide).day().year())
        }

        let startYear = calendar.component(.year, from: interval.start)
        let endYear = calendar.component(.year, from: last)
        let startMonth = calendar.component(.month, from: interval.start)
        let endMonth = calendar.component(.month, from: last)

        if startYear != endYear {
            return "\(interval.start.formatted(.dateTime.month(.wide).day().year()))–\(last.formatted(.dateTime.month(.wide).day().year()))"
        }
        if startMonth != endMonth {
            return "\(interval.start.formatted(.dateTime.month(.wide).day()))–\(last.formatted(.dateTime.month(.wide).day().year()))"
        }
        return "\(interval.start.formatted(.dateTime.month(.wide).day()))–\(last.formatted(.dateTime.day().year()))"
    }
}

private struct CalendarLoadBanner: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(TrackieTheme.flame)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(TrackieTheme.flame.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct CalendarTimeline: View {
    let days: [Date]
    let events: [CalendarEvent]
    private let labelWidth: CGFloat = 48
    private let hourHeight: CGFloat = 68
    private let headerHeight: CGFloat = 66
    private let allDayHeight: CGFloat = 34
    private var timedEvents: [CalendarEvent] { events.filter { !$0.isAllDay } }
    private var allDayEvents: [CalendarEvent] { events.filter(\.isAllDay) }
    private var visibleRanges: [(start: Int, end: Int)] {
        days.flatMap { day in
            let dayStart = Calendar.current.startOfDay(for: day)
            let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart)!
            return timedEvents.compactMap { event -> (start: Int, end: Int)? in
                guard event.start < dayEnd, event.end > dayStart else { return nil }
                let start = max(event.start, dayStart)
                let end = min(event.end, dayEnd)
                return (
                    Int(start.timeIntervalSince(dayStart) / 60),
                    Int(end.timeIntervalSince(dayStart) / 60)
                )
            }
        }
    }
    private var startHour: Int {
        let earliest = (visibleRanges.map(\.start).min() ?? 480) / 60
        return max(0, min(7, earliest - 1))
    }
    private var endHour: Int {
        let latestMinutes = visibleRanges.map(\.end).max() ?? 1_260
        let latestHour = (latestMinutes + 59) / 60
        return min(24, max(22, latestHour + 1))
    }

    var body: some View {
        GeometryReader { geometry in
            let visibleDayCount = max(1, days.count)
            let available = max(1, geometry.size.width - labelWidth)
            let dayWidth: CGFloat = days.count <= 3
                ? available / CGFloat(visibleDayCount)
                : 150
            let contentWidth = labelWidth + dayWidth * CGFloat(days.count)
            let gridHeight = CGFloat(endHour - startHour) * hourHeight
            let bodyHeight = max(1, geometry.size.height - headerHeight - allDayHeight)

            Group {
                if days.count <= 3 {
                    VStack(spacing: 0) {
                        timelineHeader(dayWidth: dayWidth)
                        ScrollView(.vertical) {
                            timelineBody(dayWidth: dayWidth, gridHeight: gridHeight)
                        }
                        .frame(height: bodyHeight)
                    }
                    .frame(width: geometry.size.width)
                } else {
                    ScrollView(.horizontal) {
                        VStack(spacing: 0) {
                            timelineHeader(dayWidth: dayWidth)
                            ScrollView(.vertical) {
                                timelineBody(dayWidth: dayWidth, gridHeight: gridHeight)
                            }
                            .frame(height: bodyHeight)
                        }
                        .frame(width: contentWidth)
                    }
                }
            }
            .background(TrackieTheme.card)
        }
    }

    private func timelineHeader(dayWidth: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(TrackieTheme.card)
            Text("ALL DAY")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(TrackieTheme.tertiary)
                .frame(width: labelWidth - 6, alignment: .trailing)
                .offset(y: headerHeight + 10)

            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                VStack(spacing: 2) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Calendar.current.isDateInToday(day) ? TrackieTheme.task : TrackieTheme.secondary)
                    Text(day.formatted(.dateTime.day()))
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Calendar.current.isDateInToday(day) ? TrackieTheme.task : .clear))
                        .foregroundStyle(Calendar.current.isDateInToday(day) ? .white : .primary)
                }
                .frame(width: dayWidth, height: headerHeight)
                .offset(x: labelWidth + CGFloat(index) * dayWidth)

                Rectangle().fill(TrackieTheme.border)
                    .frame(width: 1, height: headerHeight + allDayHeight)
                    .offset(x: labelWidth + CGFloat(index) * dayWidth)

                let dayStart = Calendar.current.startOfDay(for: day)
                let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart)!
                let dayAll = allDayEvents.filter { $0.start < dayEnd && $0.end > dayStart }
                if let first = dayAll.first {
                    Text(first.title + (dayAll.count > 1 ? " +\(dayAll.count - 1)" : ""))
                        .font(.caption2.weight(.semibold)).lineLimit(1).padding(.horizontal, 6)
                        .frame(width: dayWidth - 8, height: 24, alignment: .leading)
                        .background(Color(cgColor: first.color).opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(Color(cgColor: first.color))
                        .offset(x: labelWidth + CGFloat(index) * dayWidth + 4, y: headerHeight + 5)
                }
            }

            Rectangle().fill(TrackieTheme.border)
                .frame(height: 1)
                .offset(y: headerHeight + allDayHeight - 1)
        }
        .frame(height: headerHeight + allDayHeight)
        .zIndex(30)
    }

    private func timelineBody(dayWidth: CGFloat, gridHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            timelineGrid(dayWidth: dayWidth, gridHeight: gridHeight)
            eventBlocks(dayWidth: dayWidth)
            currentTimeLine(dayWidth: dayWidth)
        }
        .frame(
            width: labelWidth + dayWidth * CGFloat(days.count),
            height: gridHeight,
            alignment: .topLeading
        )
    }

    private func timelineGrid(dayWidth: CGFloat, gridHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(TrackieTheme.card)
            ForEach(Array(days.enumerated()), id: \.offset) { index, _ in
                Rectangle().fill(TrackieTheme.border)
                    .frame(width: 1, height: gridHeight)
                    .offset(x: labelWidth + CGFloat(index) * dayWidth)
            }
            ForEach(startHour...endHour, id: \.self) { hour in
                let y = CGFloat(hour - startHour) * hourHeight
                Text(hourLabel(hour)).font(.caption2).foregroundStyle(TrackieTheme.secondary)
                    .frame(width: labelWidth - 6, alignment: .trailing).offset(y: y - 7)
                Rectangle().fill(TrackieTheme.border).frame(height: 1).offset(x: labelWidth, y: y)
            }
        }
    }

    @ViewBuilder
    private func eventBlocks(dayWidth: CGFloat) -> some View {
        ForEach(Array(days.enumerated()), id: \.offset) { dayIndex, day in
            let dayStart = Calendar.current.startOfDay(for: day)
            let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart)!
            let dayEvents = timedEvents.filter { $0.start < dayEnd && $0.end > dayStart }
            ForEach(EventLaneLayout.make(dayEvents, on: dayStart)) { layout in
                let laneWidth = (dayWidth - 7) / CGFloat(layout.laneCount)
                let startMinutes = Int(layout.displayStart.timeIntervalSince(dayStart) / 60) - startHour * 60
                let endMinutes = Int(layout.displayEnd.timeIntervalSince(dayStart) / 60) - startHour * 60
                let y = CGFloat(startMinutes) / 60 * hourHeight
                let height = max(5, CGFloat(max(1, endMinutes - startMinutes)) / 60 * hourHeight - 1)
                CalendarEventBlock(event: layout.event, compact: height < 48)
                    .frame(width: laneWidth - 2, height: height)
                    .offset(
                        x: labelWidth + CGFloat(dayIndex) * dayWidth + 4 + CGFloat(layout.lane) * laneWidth,
                        y: y + 1
                    )
            }
        }
    }

    @ViewBuilder
    private func currentTimeLine(dayWidth: CGFloat) -> some View {
        if let index = days.firstIndex(where: Calendar.current.isDateInToday) {
            let minutes = minutesSinceStart(.now)
            if minutes >= 0 && minutes <= (endHour - startHour) * 60 {
                HStack(spacing: 0) {
                    Circle().fill(TrackieTheme.heart).frame(width: 8, height: 8)
                    Rectangle().fill(TrackieTheme.heart).frame(height: 2)
                }
                .frame(width: dayWidth)
                .offset(
                    x: labelWidth + CGFloat(index) * dayWidth,
                    y: CGFloat(minutes) / 60 * hourHeight - 4
                )
                .zIndex(20)
            }
        }
    }

    private func minutesSinceStart(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0) - startHour * 60
    }
    private func hourLabel(_ hour: Int) -> String {
        if hour == 0 || hour == 24 { return "12 AM" }
        if hour == 12 { return "12 PM" }
        return hour < 12 ? "\(hour) AM" : "\(hour - 12) PM"
    }
}

private struct CalendarEventBlock: View {
    let event: CalendarEvent
    let compact: Bool
    var body: some View {
        let color = Color(cgColor: event.color)
        VStack(alignment: .leading, spacing: 1) {
            Text(event.title).font(.caption.weight(.bold)).lineLimit(compact ? 1 : 2)
            if !compact {
                Text("\(event.start.formatted(date: .omitted, time: .shortened))–\(event.end.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2).opacity(0.82)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, compact ? 2 : 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(color.accessibleForeground)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.opacity(0.88)))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 3).padding(.vertical, 3)
        }
        .clipped()
    }
}

private struct EventLaneLayout: Identifiable {
    let event: CalendarEvent
    let displayStart: Date
    let displayEnd: Date
    let lane: Int
    let laneCount: Int
    var id: String { event.id }

    private struct Candidate {
        let event: CalendarEvent
        let start: Date
        let end: Date
    }

    static func make(_ events: [CalendarEvent], on day: Date) -> [EventLaneLayout] {
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        let sorted = events.map {
            Candidate(event: $0, start: max($0.start, day), end: min($0.end, dayEnd))
        }
        .sorted { $0.start < $1.start }

        var groups: [[Candidate]] = []
        var current: [Candidate] = []
        var currentEnd = Date.distantPast
        for candidate in sorted {
            if !current.isEmpty, candidate.start >= currentEnd {
                groups.append(current)
                current = []
                currentEnd = .distantPast
            }
            current.append(candidate)
            currentEnd = max(currentEnd, candidate.end)
        }
        if !current.isEmpty { groups.append(current) }

        var result: [EventLaneLayout] = []
        for group in groups {
            result.append(contentsOf: layoutGroup(group))
        }
        return result
    }

    private static func layoutGroup(_ events: [Candidate]) -> [EventLaneLayout] {
        var laneEnds: [Date] = []
        var assigned: [(Candidate, Int)] = []
        for event in events {
            if let lane = laneEnds.firstIndex(where: { $0 <= event.start }) {
                laneEnds[lane] = event.end
                assigned.append((event, lane))
            } else {
                laneEnds.append(event.end)
                assigned.append((event, laneEnds.count - 1))
            }
        }
        let count = max(1, laneEnds.count)
        return assigned.map {
            EventLaneLayout(
                event: $0.0.event,
                displayStart: $0.0.start,
                displayEnd: $0.0.end,
                lane: $0.1,
                laneCount: count
            )
        }
    }
}

private struct CalendarAgendaView: View {
    let interval: DateInterval
    let events: [CalendarEvent]

    private var sections: [AgendaDay] {
        let calendar = Calendar.current
        let visible = events.filter { $0.end > interval.start && $0.start < interval.end }
        let grouped = Dictionary(grouping: visible) {
            calendar.startOfDay(for: max($0.start, interval.start))
        }
        return grouped.map { day, events in
            AgendaDay(day: day, events: events.sorted { $0.start < $1.start })
        }
        .sorted { $0.day < $1.day }
    }

    var body: some View {
        if sections.isEmpty {
            ContentUnavailableView(
                "No events",
                systemImage: "calendar.badge.clock",
                description: Text("There are no events from the selected calendars in this range.")
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18, pinnedViews: [.sectionHeaders]) {
                    ForEach(sections) { section in
                        Section {
                            VStack(spacing: 10) {
                                ForEach(section.events) { event in
                                    AgendaEventRow(event: event)
                                }
                            }
                        } header: {
                            Text(section.day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 8)
                                .background(TrackieTheme.background)
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 18)
            }
            .background(TrackieTheme.background)
        }
    }
}

private struct AgendaDay: Identifiable {
    let day: Date
    let events: [CalendarEvent]
    var id: Date { day }
}

private struct AgendaEventRow: View {
    let event: CalendarEvent

    var body: some View {
        let color = Color(cgColor: event.color)
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                    .font(.caption.weight(.semibold))
                if !event.isAllDay {
                    Text(event.end.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(TrackieTheme.secondary)
                }
            }
            .frame(width: 62, alignment: .trailing)

            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 4) {
                Text(event.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                HStack(spacing: 5) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(event.calendarName)
                    if !event.isAllDay {
                        Text("·")
                        Text(event.durationHours.formatted(.number.precision(.fractionLength(0...1))) + "h")
                    }
                }
                .font(.caption)
                .foregroundStyle(TrackieTheme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TrackieTheme.card, in: RoundedRectangle(cornerRadius: 15))
        .overlay(
            RoundedRectangle(cornerRadius: 15)
                .stroke(TrackieTheme.border)
        )
        .opacity(event.end < .now ? 0.72 : 1)
    }
}

private struct MonthCalendarGrid: View {
    let interval: DateInterval
    let events: [CalendarEvent]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 1), count: 7)
    private var cells: [Date?] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: interval.start) - 1
        var result: [Date?] = Array(repeating: nil, count: weekday)
        var day = interval.start
        while day < interval.end {
            result.append(day)
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        while result.count % 7 != 0 { result.append(nil) }
        return result
    }
    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 1) {
                ForEach(Calendar.current.veryShortWeekdaySymbols, id: \.self) { day in
                    Text(day).font(.caption2.weight(.bold)).foregroundStyle(TrackieTheme.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    if let date {
                        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: date)!
                        MonthDayCell(
                            date: date,
                            events: events.filter { $0.start < dayEnd && $0.end > date }
                        )
                    } else {
                        Color.clear.frame(minHeight: 92)
                    }
                }
            }
            .padding(.horizontal, 8).padding(.bottom)
        }
    }
}

private struct MonthDayCell: View {
    let date: Date
    let events: [CalendarEvent]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(date.formatted(.dateTime.day())).font(.caption.weight(.bold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Calendar.current.isDateInToday(date) ? TrackieTheme.task : .clear))
                .foregroundStyle(Calendar.current.isDateInToday(date) ? .white : .primary)
            ForEach(events.prefix(3)) { event in
                HStack(spacing: 3) {
                    Circle().fill(Color(cgColor: event.color)).frame(width: 5, height: 5)
                    Text(event.isAllDay ? event.title : "\(event.start.formatted(date: .omitted, time: .shortened)) \(event.title)")
                        .lineLimit(1)
                }
                .font(.system(size: 8.5, weight: .medium))
            }
            if events.count > 3 {
                Text("+\(events.count - 3) more").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(TrackieTheme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(5).frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(Calendar.current.isDateInToday(date) ? TrackieTheme.task.opacity(0.07) : TrackieTheme.card)
        )
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(TrackieTheme.border))
    }
}

private struct CustomRangePicker: View {
    @Binding var start: Date
    @Binding var end: Date
    let apply: () -> Void
    var body: some View {
        NavigationStack {
            Form {
                Section("Visible dates") {
                    DatePicker("Start", selection: $start, displayedComponents: .date)
                    DatePicker("End", selection: $end, in: start..., displayedComponents: .date)
                }
                Section {
                    Text("Wider custom ranges scroll horizontally.")
                        .font(.caption).foregroundStyle(TrackieTheme.secondary)
                }
            }
            .navigationTitle("Custom view").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Apply", action: apply) }
            }
        }
    }
}
