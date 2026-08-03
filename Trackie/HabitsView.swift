import SwiftData
import SwiftUI

private enum HabitPerspective: String, CaseIterable, Identifiable {
    case today = "Today"
    case week = "Week"
    case month = "Month"
    case history = "History"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .today: "sun.max.fill"
        case .week: "calendar.badge.clock"
        case .month: "calendar"
        case .history: "clock.arrow.circlepath"
        }
    }
}

private enum HabitDisplayMode: String, CaseIterable {
    case list
    case grid
}

private enum HabitGrouping: String, CaseIterable, Identifiable {
    case time = "Time of day"
    case category = "Category"
    case none = "No grouping"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .time: "clock.fill"
        case .category: "square.grid.2x2.fill"
        case .none: "line.3.horizontal.decrease"
        }
    }
}

private enum HabitSort: String, CaseIterable, Identifiable {
    case alphabetical = "Alphabetical"
    case newest = "Newest"
    case mostCompleted = "Most completed"
    case leastCompleted = "Least completed"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .alphabetical: "textformat.abc"
        case .newest: "sparkles"
        case .mostCompleted: "arrow.up.right"
        case .leastCompleted: "arrow.down.right"
        }
    }
}

private struct HabitDisplayGroup: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let color: Color
    let habits: [Habit]
}

struct HabitsView: View {
    @Environment(\.modelContext) private var context
    @Environment(TrackieSyncService.self) private var sync
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query(sort: \HabitCategory.createdAt) private var categories: [HabitCategory]

    @AppStorage("trackie.habits.perspective") private var perspectiveRaw = HabitPerspective.today.rawValue
    @AppStorage("trackie.habits.displayMode") private var displayModeRaw = HabitDisplayMode.list.rawValue
    @AppStorage("trackie.habits.grouping") private var groupingRaw = HabitGrouping.time.rawValue
    @AppStorage("trackie.habits.sort") private var sortRaw = HabitSort.alphabetical.rawValue
    @AppStorage("trackie.habits.categoryFilter") private var selectedCategoryID = "all"

    @State private var selectedDate = Calendar.current.startOfDay(for: .now)
    @State private var showingNewHabit = false
    @State private var showingHistoryCalendar = false
    @State private var historyCalendarDate = Calendar.current.startOfDay(for: .now)

    private let calendar = Calendar.current

    private var perspective: HabitPerspective {
        HabitPerspective(rawValue: perspectiveRaw) ?? .today
    }

    private var displayMode: HabitDisplayMode {
        HabitDisplayMode(rawValue: displayModeRaw) ?? .list
    }

    private var grouping: HabitGrouping {
        HabitGrouping(rawValue: groupingRaw) ?? .time
    }

    private var sorting: HabitSort {
        HabitSort(rawValue: sortRaw) ?? .alphabetical
    }

    private var categoryFilteredHabits: [Habit] {
        guard selectedCategoryID != "all" else { return habits }
        return habits.filter { $0.categoryCloudID == selectedCategoryID }
    }

    private var selectedScheduled: [Habit] {
        categoryFilteredHabits.filter { $0.isScheduled(on: selectedDate, calendar: calendar) }
    }

    private var completedOnSelectedDate: Int {
        selectedScheduled.filter { $0.isComplete(on: selectedDate, calendar: calendar) }.count
    }

    private var weekDates: [Date] {
        Self.weekDates(containing: selectedDate, calendar: calendar)
    }

    private var monthInterval: DateInterval {
        calendar.dateInterval(of: .month, for: selectedDate)!
    }

    private var periodHabits: [Habit] {
        let dates: [Date]
        switch perspective {
        case .today:
            dates = [selectedDate]
        case .week:
            dates = weekDates
        case .month:
            dates = Self.days(in: monthInterval, calendar: calendar)
        case .history:
            dates = [selectedDate]
        }
        return categoryFilteredHabits.filter { habit in
            dates.contains { habit.isScheduled(on: $0, calendar: calendar) }
        }
    }

    private var groups: [HabitDisplayGroup] {
        let base = sortedHabits(periodHabits)
        let sorted: [Habit]
        if perspective == .today {
            sorted = base.enumerated().sorted { lhs, rhs in
                let lhsComplete = lhs.element.isComplete(on: selectedDate, calendar: calendar)
                let rhsComplete = rhs.element.isComplete(on: selectedDate, calendar: calendar)
                if lhsComplete != rhsComplete { return !lhsComplete }
                return lhs.offset < rhs.offset
            }.map(\.element)
        } else {
            sorted = base
        }
        switch grouping {
        case .none:
            return [HabitDisplayGroup(
                id: "all",
                title: perspective == .month ? "Monthly progress" : "Your habits",
                subtitle: nil,
                color: TrackieTheme.habit,
                habits: sorted
            )]
        case .time:
            return HabitTimeOfDay.allCases.compactMap { time in
                let values = sorted.filter { $0.timeOfDay == time }
                guard !values.isEmpty else { return nil }
                return HabitDisplayGroup(
                    id: "time-\(time.rawValue)",
                    title: time.title,
                    subtitle: time == .anytime ? "Flexible" : "Best for your \(time.rawValue)",
                    color: Color(hex: time.colorHex),
                    habits: values
                )
            }
        case .category:
            let known = Dictionary(uniqueKeysWithValues: categories.map { ($0.cloudID, $0) })
            let keys = Set(sorted.map { $0.categoryCloudID ?? "legacy:\($0.category)" })
            return keys.map { key in
                let values = sorted.filter { ($0.categoryCloudID ?? "legacy:\($0.category)") == key }
                let category = known[key]
                return HabitDisplayGroup(
                    id: "category-\(key)",
                    title: category?.name ?? values.first?.category ?? "Uncategorized",
                    subtitle: "\(values.count) habit\(values.count == 1 ? "" : "s")",
                    color: Color(hex: category?.colorHex ?? values.first?.colorHex ?? "#AF52DE"),
                    habits: values
                )
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 18) {
                    dateHero
                    perspectivePicker
                    if perspective == .today || perspective == .week {
                        weekDateStrip
                    }
                    filterStrip
                    if perspective != .history {
                        displayControls
                    }

                    switch perspective {
                    case .today:
                        todayContent
                    case .week:
                        weekContent
                    case .month:
                        monthContent
                    case .history:
                        historyContent
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 36)
            }
            .background(TrackieTheme.background)
            .navigationTitle("Habits")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingNewHabit = true } label: {
                        Image(systemName: "plus")
                            .font(.headline.weight(.bold))
                            .frame(width: 38, height: 38)
                            .background(TrackieTheme.habit, in: Circle())
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("New habit")
                }
            }
            .sheet(isPresented: $showingNewHabit) {
                HabitEditor()
            }
            .sheet(isPresented: $showingHistoryCalendar) {
                historyDatePicker
            }
            .task {
                seedCategoriesIfNeeded()
                migrateLegacyHabitCategories()
            }
            .onChange(of: sync.state) { _, state in
                if state != .syncing {
                    seedCategoriesIfNeeded()
                    migrateLegacyHabitCategories()
                }
            }
            .onChange(of: categories.map(\.cloudID)) { _, ids in
                if selectedCategoryID != "all", !ids.contains(selectedCategoryID) {
                    selectedCategoryID = "all"
                }
                migrateLegacyHabitCategories()
            }
        }
    }

    private var dateHero: some View {
        TrackieCard(padding: 0) {
            HStack(spacing: 18) {
                ProgressRing(
                    progress: selectedScheduled.isEmpty
                        ? 0
                        : Double(completedOnSelectedDate) / Double(selectedScheduled.count),
                    color: heroColor,
                    value: "\(completedOnSelectedDate)/\(selectedScheduled.count)",
                    caption: "complete"
                )
                .frame(width: 92, height: 92)

                VStack(alignment: .leading, spacing: 5) {
                    Text(selectedDateTitle)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                    Text(selectedDate.formatted(.dateTime.month(.wide).day().year()))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TrackieTheme.secondary)
                    Text(motivationCopy)
                        .font(.caption)
                        .foregroundStyle(TrackieTheme.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .background(
                LinearGradient(
                    colors: [heroColor.opacity(0.20), TrackieTheme.secondaryAccent.opacity(0.07), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
    }

    private var perspectivePicker: some View {
        HStack(spacing: 6) {
            ForEach(HabitPerspective.allCases) { option in
                Button {
                    withAnimation(.snappy) { perspectiveRaw = option.rawValue }
                } label: {
                    Label(option.rawValue, systemImage: option.icon)
                        .font(.subheadline.weight(.semibold))
                        .labelStyle(.titleAndIcon)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .foregroundStyle(perspective == option ? .white : TrackieTheme.secondary)
                        .background(
                            perspective == option
                                ? AnyShapeStyle(TrackieTheme.badgeGradient(perspectiveColor(option)))
                                : AnyShapeStyle(Color.clear),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(TrackieTheme.secondarySurface, in: Capsule())
    }

    private var weekDateStrip: some View {
        TrackieCard(padding: 10) {
            HStack(spacing: 4) {
                ForEach(Array(weekDates.enumerated()), id: \.offset) { _, date in
                    Button {
                        withAnimation(.snappy) { selectedDate = date }
                    } label: {
                        VStack(spacing: 6) {
                            Text(Self.singleDayFormatter.string(from: date))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(TrackieTheme.secondary)
                            Text(date.formatted(.dateTime.day()))
                                .font(.system(.body, design: .rounded, weight: .bold))
                                .foregroundStyle(dayNumberForeground(date))
                                .frame(width: 34, height: 34)
                                .background(dayBackground(date), in: Circle())
                                .overlay {
                                    if calendar.isDateInToday(date), !calendar.isDate(date, inSameDayAs: selectedDate) {
                                        Circle().stroke(TrackieTheme.primary, lineWidth: 2)
                                    }
                                }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var filterStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                categoryFilterButton(id: "all", name: "All", color: TrackieTheme.habit)
                ForEach(categories) { category in
                    categoryFilterButton(
                        id: category.cloudID,
                        name: category.name,
                        color: Color(hex: category.colorHex)
                    )
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var displayControls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                displayButton(.list, icon: "list.bullet")
                displayButton(.grid, icon: "square.grid.2x2.fill")
            }
            .padding(4)
            .background(TrackieTheme.secondarySurface, in: Capsule())

            Spacer()

            Menu {
                Section("Group by") {
                    ForEach(HabitGrouping.allCases) { option in
                        Button {
                            groupingRaw = option.rawValue
                        } label: {
                            Label(option.rawValue, systemImage: grouping == option ? "checkmark" : option.icon)
                        }
                    }
                }
            } label: {
                controlPill(grouping.rawValue, icon: grouping.icon, color: TrackieTheme.secondaryAccent)
            }

            Menu {
                Section("Sort by") {
                    ForEach(HabitSort.allCases) { option in
                        Button {
                            sortRaw = option.rawValue
                        } label: {
                            Label(option.rawValue, systemImage: sorting == option ? "checkmark" : option.icon)
                        }
                    }
                }
            } label: {
                controlPill("Sort", icon: "arrow.up.arrow.down", color: TrackieTheme.flame)
            }
        }
    }

    @ViewBuilder
    private var todayContent: some View {
        periodNavigation(
            title: selectedDateTitle,
            subtitle: "\(completedOnSelectedDate) of \(selectedScheduled.count) scheduled habits complete",
            previous: { shiftSelectedDate(by: -1) },
            next: { shiftSelectedDate(by: 1) }
        )

        if periodHabits.isEmpty {
            emptyState("No habits scheduled", detail: "This day is open. Choose another date or create a habit.", icon: "sun.max")
        } else {
            ForEach(groups) { group in
                habitGroupHeader(group)
                if displayMode == .grid {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(group.habits) { habit in
                            HabitTodayCard(
                                habit: habit,
                                date: selectedDate,
                                compact: true,
                                onToggle: { toggle(habit, on: selectedDate) },
                                onDelete: { delete(habit) }
                            )
                        }
                    }
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(group.habits) { habit in
                            HabitTodayCard(
                                habit: habit,
                                date: selectedDate,
                                onToggle: { toggle(habit, on: selectedDate) },
                                onDelete: { delete(habit) }
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var weekContent: some View {
        periodNavigation(
            title: weekPeriodTitle,
            subtitle: "\(weekCompletion.completed) of \(weekCompletion.scheduled) scheduled check-ins",
            previous: { shiftSelectedDate(by: -7) },
            next: { shiftSelectedDate(by: 7) }
        )

        if periodHabits.isEmpty {
            emptyState("No habits scheduled", detail: "This week is open. Create a habit or select another week.", icon: "calendar.badge.plus")
        } else {
            ForEach(groups) { group in
                habitGroupHeader(group)
                if displayMode == .list {
                    LazyVStack(spacing: 10) {
                        ForEach(group.habits) { habit in
                            HabitWeekListRow(
                                habit: habit,
                                dates: weekDates,
                                selectedDate: selectedDate,
                                onToggle: { toggle(habit, on: $0) },
                                onDelete: { delete(habit) }
                            )
                        }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(group.habits) { habit in
                            HabitWeekGridCard(
                                habit: habit,
                                dates: weekDates,
                                selectedDate: selectedDate,
                                onToggle: { toggle(habit, on: $0) },
                                onDelete: { delete(habit) }
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var monthContent: some View {
        periodNavigation(
            title: selectedDate.formatted(.dateTime.month(.wide).year()),
            subtitle: "\(monthCompletion.completed) of \(monthCompletion.scheduled) scheduled check-ins",
            previous: { shiftSelectedMonth(by: -1) },
            next: { shiftSelectedMonth(by: 1) }
        )

        if periodHabits.isEmpty {
            emptyState("No monthly progress yet", detail: "Choose another month or create a habit to begin building consistency.", icon: "calendar")
        } else {
            ForEach(groups) { group in
                habitGroupHeader(group)
                if displayMode == .grid {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(group.habits) { habit in
                            HabitMonthProgressCard(habit: habit, interval: monthInterval, compact: true)
                        }
                    }
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(group.habits) { habit in
                            HabitMonthProgressCard(habit: habit, interval: monthInterval, compact: false)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("History")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                Text("Every scheduled day, checked or unchecked")
                    .font(.caption)
                    .foregroundStyle(TrackieTheme.secondary)
            }
            Spacer()
            Button {
                historyCalendarDate = selectedDate
                showingHistoryCalendar = true
            } label: {
                Image(systemName: "calendar")
                    .font(.headline.weight(.bold))
                    .frame(width: 42, height: 42)
                    .background(TrackieTheme.blue.opacity(0.13), in: Circle())
                    .foregroundStyle(TrackieTheme.blue)
            }
            .accessibilityLabel("Jump to date")
        }

        let dates = historyDates
        if dates.isEmpty {
            emptyState("No habit history yet", detail: "Scheduled days will appear here as your habit history grows.", icon: "clock.arrow.circlepath")
        } else {
            LazyVStack(spacing: 14) {
                ForEach(dates, id: \.self) { date in
                    HistoryDayCard(
                        date: date,
                        habits: sortedHabits(categoryFilteredHabits.filter { $0.isScheduled(on: date, calendar: calendar) }),
                        isSelected: calendar.isDate(date, inSameDayAs: selectedDate),
                        onSelect: { selectedDate = date },
                        onToggle: { toggle($0, on: date) }
                    )
                    .id(calendar.startOfDay(for: date))
                }
            }
        }
    }

    private var historyDatePicker: some View {
        NavigationStack {
            VStack {
                DatePicker(
                    "History date",
                    selection: $historyCalendarDate,
                    in: earliestHistoryDate...calendar.startOfDay(for: .now),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .tint(TrackieTheme.blue)
                .padding()
                Spacer()
            }
            .background(TrackieTheme.background)
            .navigationTitle("Jump to Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingHistoryCalendar = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show") {
                        selectedDate = calendar.startOfDay(for: historyCalendarDate)
                        showingHistoryCalendar = false
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var historyDates: [Date] {
        guard !categoryFilteredHabits.isEmpty else { return [] }
        let today = calendar.startOfDay(for: .now)
        let start = min(earliestHistoryDate, selectedDate)
        let dayCount = max(0, calendar.dateComponents([.day], from: start, to: today).day ?? 0)
        return (0...dayCount)
            .compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .filter { date in categoryFilteredHabits.contains { $0.isScheduled(on: date, calendar: calendar) } }
    }

    private var earliestHistoryDate: Date {
        let checkIns = categoryFilteredHabits.flatMap(\.checkIns).map { calendar.startOfDay(for: $0.date) }
        let starts = categoryFilteredHabits.map { $0.effectiveStartDate(calendar: calendar) }
        return (checkIns + starts).min() ?? calendar.startOfDay(for: .now)
    }

    private var selectedDateTitle: String {
        if calendar.isDateInToday(selectedDate) { return "Today" }
        if calendar.isDateInYesterday(selectedDate) { return "Yesterday" }
        if calendar.isDateInTomorrow(selectedDate) { return "Tomorrow" }
        return selectedDate.formatted(.dateTime.weekday(.wide))
    }

    private var motivationCopy: String {
        guard !selectedScheduled.isEmpty else { return "A fresh canvas for your next rhythm." }
        if completedOnSelectedDate == selectedScheduled.count { return "Beautiful work—this day is complete." }
        return "\(selectedScheduled.count - completedOnSelectedDate) left. Small wins become strong streaks."
    }

    private var heroColor: Color {
        let progress = selectedScheduled.isEmpty ? 0 : Double(completedOnSelectedDate) / Double(selectedScheduled.count)
        if progress >= 1 { return TrackieTheme.primary }
        if progress >= 0.5 { return TrackieTheme.secondaryAccent }
        return TrackieTheme.habit
    }

    private var weekPeriodTitle: String {
        guard let first = weekDates.first, let last = weekDates.last else { return "This Week" }
        if calendar.isDate(.now, equalTo: first, toGranularity: .weekOfYear) { return "This Week" }
        return "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private var weekCompletion: (completed: Int, scheduled: Int) {
        periodCompletion(for: weekDates)
    }

    private var monthCompletion: (completed: Int, scheduled: Int) {
        periodCompletion(for: Self.days(in: monthInterval, calendar: calendar))
    }

    private func periodCompletion(for dates: [Date]) -> (completed: Int, scheduled: Int) {
        let today = calendar.startOfDay(for: .now)
        var scheduled = 0
        var completed = 0
        for habit in categoryFilteredHabits {
            for date in dates where date <= today && habit.isScheduled(on: date, calendar: calendar) {
                scheduled += 1
                if habit.isComplete(on: date, calendar: calendar) { completed += 1 }
            }
        }
        return (completed, scheduled)
    }

    private func categoryFilterButton(id: String, name: String, color: Color) -> some View {
        Button {
            withAnimation(.snappy) { selectedCategoryID = id }
        } label: {
            HStack(spacing: 7) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(name).lineLimit(1)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .foregroundStyle(selectedCategoryID == id ? .white : .primary)
            .background(selectedCategoryID == id ? color : TrackieTheme.card, in: Capsule())
            .overlay(Capsule().stroke(color.opacity(selectedCategoryID == id ? 0 : 0.22)))
        }
        .buttonStyle(.plain)
    }

    private func displayButton(_ mode: HabitDisplayMode, icon: String) -> some View {
        Button {
            withAnimation(.snappy) { displayModeRaw = mode.rawValue }
        } label: {
            Image(systemName: icon)
                .frame(width: 34, height: 30)
                .foregroundStyle(displayMode == mode ? .white : TrackieTheme.secondary)
                .background(displayMode == mode ? TrackieTheme.habit : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode == .list ? "List view" : "Grid view")
    }

    private func controlPill(_ title: String, icon: String, color: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(color.opacity(0.11), in: Capsule())
    }

    private func periodNavigation(
        title: String,
        subtitle: String,
        previous: @escaping () -> Void,
        next: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Button(action: previous) {
                Image(systemName: "chevron.left")
                    .frame(width: 38, height: 38)
                    .background(TrackieTheme.secondarySurface, in: Circle())
            }
            Spacer()
            VStack(spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption2).foregroundStyle(TrackieTheme.secondary)
            }
            Spacer()
            Button(action: next) {
                Image(systemName: "chevron.right")
                    .frame(width: 38, height: 38)
                    .background(TrackieTheme.secondarySurface, in: Circle())
            }
        }
        .foregroundStyle(TrackieTheme.habit)
    }

    private func habitGroupHeader(_ group: HabitDisplayGroup) -> some View {
        HStack(spacing: 10) {
            Circle().fill(group.color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(group.title).font(.headline)
                if let subtitle = group.subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(TrackieTheme.secondary)
                }
            }
            Spacer()
            Text("\(group.habits.count)")
                .font(.caption.bold())
                .foregroundStyle(group.color)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(group.color.opacity(0.12), in: Capsule())
        }
    }

    private func emptyState(_ title: String, detail: String, icon: String) -> some View {
        TrackieCard {
            VStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(TrackieTheme.badgeGradient(TrackieTheme.habit))
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(TrackieTheme.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        }
    }

    private func sortedHabits(_ values: [Habit]) -> [Habit] {
        values.sorted { left, right in
            switch sorting {
            case .alphabetical:
                return left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending
            case .newest:
                return left.createdAt > right.createdAt
            case .mostCompleted:
                return completionRatio(left) > completionRatio(right)
            case .leastCompleted:
                return completionRatio(left) < completionRatio(right)
            }
        }
    }

    private func completionRatio(_ habit: Habit) -> Double {
        let dates = perspective == .month ? Self.days(in: monthInterval, calendar: calendar) : weekDates
        let eligible = dates.filter { $0 <= calendar.startOfDay(for: .now) && habit.isScheduled(on: $0, calendar: calendar) }
        guard !eligible.isEmpty else { return 0 }
        return Double(eligible.filter { habit.isComplete(on: $0, calendar: calendar) }.count) / Double(eligible.count)
    }

    private func toggle(_ habit: Habit, on date: Date) {
        let day = calendar.startOfDay(for: date)
        guard day <= calendar.startOfDay(for: .now), habit.isScheduled(on: day, calendar: calendar) else { return }
        if let existing = habit.checkIns.first(where: { calendar.isDate($0.date, inSameDayAs: day) }) {
            habit.checkIns.removeAll { $0.cloudID == existing.cloudID }
            context.delete(existing)
        } else {
            let checkIn = HabitCheckIn(date: day, habit: habit)
            context.insert(checkIn)
            habit.checkIns.append(checkIn)
        }
        habit.markChanged()
        try? context.save()
        Task { await sync.save(habit) }
    }

    private func delete(_ habit: Habit) {
        Task {
            await sync.delete(habit)
            context.delete(habit)
            try? context.save()
        }
    }

    private func shiftSelectedDate(by days: Int) {
        selectedDate = calendar.date(byAdding: .day, value: days, to: selectedDate) ?? selectedDate
    }

    private func shiftSelectedMonth(by months: Int) {
        guard let shifted = calendar.date(byAdding: .month, value: months, to: selectedDate),
              let interval = calendar.dateInterval(of: .month, for: shifted) else { return }
        selectedDate = interval.start
    }

    private func dayBackground(_ date: Date) -> Color {
        if calendar.isDate(date, inSameDayAs: selectedDate) { return TrackieTheme.habit }
        if calendar.isDateInToday(date) { return TrackieTheme.primary.opacity(0.12) }
        return .clear
    }

    private func dayNumberForeground(_ date: Date) -> Color {
        calendar.isDate(date, inSameDayAs: selectedDate) ? .white : .primary
    }

    private func perspectiveColor(_ option: HabitPerspective) -> Color {
        switch option {
        case .today: TrackieTheme.primary
        case .week: TrackieTheme.habit
        case .month: TrackieTheme.secondaryAccent
        case .history: TrackieTheme.blue
        }
    }

    private func seedCategoriesIfNeeded() {
        guard categories.isEmpty, sync.state != .syncing else { return }
        let defaults = [
            HabitCategory(cloudID: "trackie-default-personal", name: "Personal", colorHex: TrackieColorPalette.hex(for: "vibrant-purple", fallback: "#AF52DE")),
            HabitCategory(cloudID: "trackie-default-health", name: "Health", colorHex: TrackieColorPalette.hex(for: "vibrant-green", fallback: "#34C759")),
            HabitCategory(cloudID: "trackie-default-work", name: "Work", colorHex: TrackieColorPalette.hex(for: "vibrant-blue")),
            HabitCategory(cloudID: "trackie-default-growth", name: "Growth", colorHex: TrackieColorPalette.hex(for: "vibrant-orange", fallback: "#FF9500"))
        ]
        for category in defaults {
            context.insert(category)
            Task { await sync.save(category) }
        }
        try? context.save()
    }

    private func migrateLegacyHabitCategories() {
        guard !categories.isEmpty else { return }
        var changed = false
        for habit in habits where habit.categoryCloudID == nil {
            let match = categories.first {
                $0.name.localizedCaseInsensitiveCompare(habit.category) == .orderedSame
            } ?? categories.first
            guard let match else { continue }
            habit.categoryCloudID = match.cloudID
            habit.category = match.name
            habit.markChanged()
            changed = true
            Task { await sync.save(habit) }
        }
        if changed { try? context.save() }
    }

    private static let singleDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEEE"
        return formatter
    }()

    static func weekDates(containing date: Date, calendar: Calendar) -> [Date] {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let sunday = calendar.date(byAdding: .day, value: 1 - weekday, to: day)!
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: sunday) }
    }

    static func days(in interval: DateInterval, calendar: Calendar) -> [Date] {
        var result: [Date] = []
        var date = interval.start
        while date < interval.end {
            result.append(date)
            date = calendar.date(byAdding: .day, value: 1, to: date)!
        }
        return result
    }
}

private struct HabitTodayCard: View {
    let habit: Habit
    let date: Date
    var compact = false
    let onToggle: () -> Void
    let onDelete: () -> Void

    private var complete: Bool { habit.isComplete(on: date) }
    private var color: Color { Color(hex: habit.colorHex) }

    var body: some View {
        Button(action: onToggle) {
            TrackieCard(padding: compact ? 13 : 15) {
                HStack(spacing: compact ? 9 : 13) {
                    HabitIconBadge(habit: habit, size: compact ? 38 : 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(habit.name)
                            .font(compact ? .subheadline.weight(.bold) : .headline)
                            .strikethrough(complete)
                            .lineLimit(compact ? 2 : 1)
                        Label(habit.timeOfDay.title, systemImage: habit.timeOfDay.icon)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(TrackieTheme.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: complete ? "checkmark.circle.fill" : "circle")
                        .font(compact ? .title3 : .title2)
                        .foregroundStyle(complete ? color : color.opacity(0.72))
                }
            }
        }
        .buttonStyle(.plain)
        .opacity(complete ? 0.52 : 1)
        .saturation(complete ? 0.28 : 1)
        .contextMenu {
            Button("Delete habit", systemImage: "trash", role: .destructive, action: onDelete)
        }
        .accessibilityLabel(habit.name)
        .accessibilityValue(complete ? "Complete" : "Incomplete")
        .accessibilityHint(complete ? "Marks this habit incomplete" : "Marks this habit complete")
    }
}

private struct HabitWeekListRow: View {
    let habit: Habit
    let dates: [Date]
    let selectedDate: Date
    let onToggle: (Date) -> Void
    let onDelete: () -> Void

    private var color: Color { Color(hex: habit.colorHex) }
    private var progress: (completed: Int, scheduled: Int) {
        let today = Calendar.current.startOfDay(for: .now)
        let eligible = dates.filter { $0 <= today && habit.isScheduled(on: $0) }
        return (eligible.filter { habit.isComplete(on: $0) }.count, eligible.count)
    }

    var body: some View {
        TrackieCard(padding: 14) {
            VStack(spacing: 13) {
                HStack(spacing: 12) {
                    HabitIconBadge(habit: habit, size: 46)
                    NavigationLink {
                        HabitDetailView(habit: habit)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(habit.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                            HStack(spacing: 7) {
                                Label(habit.timeOfDay.title, systemImage: habit.timeOfDay.icon)
                                Text("•")
                                Label("\(HabitMath.streak(for: habit))", systemImage: "flame.fill")
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(TrackieTheme.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    Text(progress.scheduled == 0 ? "—" : "\(progress.completed)/\(progress.scheduled)")
                        .font(.caption.bold())
                        .foregroundStyle(color)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(color.opacity(0.12), in: Capsule())
                }

                HStack(spacing: 7) {
                    ForEach(dates, id: \.self) { date in
                        HabitDayButton(
                            habit: habit,
                            date: date,
                            selected: Calendar.current.isDate(date, inSameDayAs: selectedDate),
                            onToggle: { onToggle(date) }
                        )
                    }
                }
            }
        }
        .contextMenu {
            Button("Delete habit", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}

private struct HabitWeekGridCard: View {
    let habit: Habit
    let dates: [Date]
    let selectedDate: Date
    let onToggle: (Date) -> Void
    let onDelete: () -> Void

    private var color: Color { Color(hex: habit.colorHex) }
    private var eligibleDates: [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return dates.filter { $0 <= today && habit.isScheduled(on: $0) }
    }
    private var completed: Int { eligibleDates.filter { habit.isComplete(on: $0) }.count }

    var body: some View {
        TrackieCard(padding: 13) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    HabitIconBadge(habit: habit, size: 42)
                    Spacer()
                    ProgressRing(
                        progress: eligibleDates.isEmpty ? 0 : Double(completed) / Double(eligibleDates.count),
                        color: color,
                        value: "\(completed)",
                        caption: "done"
                    )
                    .frame(width: 58, height: 58)
                }
                NavigationLink {
                    HabitDetailView(habit: habit)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(habit.name).font(.headline).foregroundStyle(.primary).lineLimit(2)
                        Text(habit.timeOfDay.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(TrackieTheme.secondary)
                    }
                }
                .buttonStyle(.plain)
                HStack(spacing: 3) {
                    ForEach(dates, id: \.self) { date in
                        HabitDayButton(
                            habit: habit,
                            date: date,
                            selected: Calendar.current.isDate(date, inSameDayAs: selectedDate),
                            compact: true,
                            onToggle: { onToggle(date) }
                        )
                    }
                }
            }
        }
        .contextMenu {
            Button("Delete habit", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}

private struct HabitDayButton: View {
    let habit: Habit
    let date: Date
    let selected: Bool
    var compact = false
    let onToggle: () -> Void

    private let calendar = Calendar.current
    private var scheduled: Bool { habit.isScheduled(on: date) }
    private var completed: Bool { habit.isComplete(on: date) }
    private var future: Bool { calendar.startOfDay(for: date) > calendar.startOfDay(for: .now) }
    private var color: Color { Color(hex: habit.colorHex) }

    var body: some View {
        Button(action: onToggle) {
            VStack(spacing: compact ? 3 : 5) {
                Text(date.formatted(.dateTime.weekday(.narrow)))
                    .font(.system(size: compact ? 8 : 10, weight: .bold))
                    .foregroundStyle(TrackieTheme.secondary)
                ZStack {
                    RoundedRectangle(cornerRadius: compact ? 5 : 8, style: .continuous)
                        .fill(cellFill)
                    if completed {
                        Image(systemName: "checkmark")
                            .font(.system(size: compact ? 8 : 11, weight: .black))
                            .foregroundStyle(.white)
                    } else if !scheduled {
                        Image(systemName: "minus")
                            .font(.system(size: compact ? 7 : 9, weight: .bold))
                            .foregroundStyle(TrackieTheme.tertiary.opacity(0.45))
                    }
                }
                .frame(height: compact ? 20 : 31)
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: compact ? 5 : 8)
                            .stroke(color, lineWidth: 2)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(!scheduled || future)
        .accessibilityLabel("\(habit.name), \(date.formatted(date: .abbreviated, time: .omitted))")
        .accessibilityValue(completed ? "Complete" : scheduled ? "Incomplete" : "Not scheduled")
    }

    private var cellFill: Color {
        if completed { return color }
        if scheduled && !future { return color.opacity(0.13) }
        return TrackieTheme.secondarySurface.opacity(scheduled ? 0.48 : 0.28)
    }
}

private struct HabitMonthProgressCard: View {
    let habit: Habit
    let interval: DateInterval
    let compact: Bool

    private let calendar = Calendar.current
    private var color: Color { Color(hex: habit.colorHex) }
    private var dates: [Date] { HabitsView.days(in: interval, calendar: calendar) }
    private var eligible: [Date] {
        dates.filter { $0 <= calendar.startOfDay(for: .now) && habit.isScheduled(on: $0) }
    }
    private var completed: Int { eligible.filter { habit.isComplete(on: $0) }.count }
    private var rate: Double { eligible.isEmpty ? 0 : Double(completed) / Double(eligible.count) }

    var body: some View {
        NavigationLink {
            HabitDetailView(habit: habit)
        } label: {
            TrackieCard(padding: compact ? 12 : 15) {
                VStack(alignment: .leading, spacing: compact ? 10 : 13) {
                    HStack(spacing: 10) {
                        HabitIconBadge(habit: habit, size: compact ? 38 : 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(habit.name)
                                .font(compact ? .subheadline.weight(.bold) : .headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(rate.formatted(.percent.precision(.fractionLength(0))))
                                .font(.caption.bold())
                                .foregroundStyle(color)
                        }
                        Spacer()
                        Text("\(completed)/\(eligible.count)")
                            .font(.caption2.bold())
                            .foregroundStyle(TrackieTheme.secondary)
                    }
                    MiniMonthHeatmap(habit: habit, interval: interval, compact: compact)
                    ProgressView(value: rate)
                        .tint(color)
                        .scaleEffect(x: 1, y: 1.7, anchor: .center)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private struct MiniMonthHeatmap: View {
    let habit: Habit
    let interval: DateInterval
    let compact: Bool
    private let calendar = Calendar.current
    private var color: Color { Color(hex: habit.colorHex) }
    private var cells: [Date?] {
        let leading = calendar.component(.weekday, from: interval.start) - 1
        var result: [Date?] = Array(repeating: nil, count: leading)
        result.append(contentsOf: HabitsView.days(in: interval, calendar: calendar).map(Optional.some))
        return result
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: compact ? 3 : 5), count: 7), spacing: compact ? 3 : 5) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                if let date {
                    RoundedRectangle(cornerRadius: compact ? 2 : 3)
                        .fill(fill(for: date))
                        .aspectRatio(1, contentMode: .fit)
                } else {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                }
            }
        }
    }

    private func fill(for date: Date) -> Color {
        if habit.isComplete(on: date) { return color }
        if habit.isScheduled(on: date), date <= calendar.startOfDay(for: .now) { return color.opacity(0.16) }
        return TrackieTheme.secondarySurface.opacity(0.34)
    }
}

private struct HistoryDayCard: View {
    let date: Date
    let habits: [Habit]
    let isSelected: Bool
    let onSelect: () -> Void
    let onToggle: (Habit) -> Void

    private var completed: Int { habits.filter { $0.isComplete(on: date) }.count }

    var body: some View {
        TrackieCard(padding: 15) {
            VStack(spacing: 12) {
                Button(action: onSelect) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text("\(completed) of \(habits.count) checked")
                                .font(.caption)
                                .foregroundStyle(TrackieTheme.secondary)
                        }
                        Spacer()
                        if isSelected {
                            Text("Selected")
                                .font(.caption2.bold())
                                .foregroundStyle(TrackieTheme.blue)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(TrackieTheme.blue.opacity(0.11), in: Capsule())
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(TrackieTheme.tertiary)
                    }
                }
                .buttonStyle(.plain)

                ForEach(habits) { habit in
                    let complete = habit.isComplete(on: date)
                    Button { onToggle(habit) } label: {
                        HStack(spacing: 11) {
                            HabitIconBadge(habit: habit, size: 35)
                            Text(habit.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(complete ? "Checked" : "Unchecked")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(complete ? Color(hex: habit.colorHex) : TrackieTheme.secondary)
                                Capsule()
                                    .fill(complete ? Color(hex: habit.colorHex) : TrackieTheme.secondarySurface)
                                    .frame(width: 82, height: 6)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: TrackieTheme.Metrics.cardCornerRadius)
                    .stroke(TrackieTheme.blue.opacity(0.35), lineWidth: 1.5)
            }
        }
    }
}

private struct HabitIconBadge: View {
    let habit: Habit
    let size: CGFloat

    var body: some View {
        Image(systemName: habit.iconName)
            .font(.system(size: size * 0.39, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(TrackieTheme.badgeGradient(Color(hex: habit.colorHex)), in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 1))
            .shadow(color: Color(hex: habit.colorHex).opacity(0.20), radius: 5, y: 3)
    }
}

struct HabitDetailView: View {
    @Bindable var habit: Habit
    @State private var monthOffset = 0
    @State private var showingEditor = false

    private let calendar = Calendar.current
    private var color: Color { Color(hex: habit.colorHex) }
    private var month: DateInterval {
        let current = calendar.dateInterval(of: .month, for: .now)!.start
        let start = calendar.date(byAdding: .month, value: monthOffset, to: current)!
        return DateInterval(start: start, end: calendar.date(byAdding: .month, value: 1, to: start)!)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                TrackieCard(padding: 0) {
                    HStack(spacing: 16) {
                        HabitIconBadge(habit: habit, size: 64)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(habit.name)
                                .font(.system(.title2, design: .rounded, weight: .bold))
                            Text("\(habit.timeOfDay.title) • \(habit.category)")
                                .font(.subheadline)
                                .foregroundStyle(TrackieTheme.secondary)
                        }
                        Spacer()
                    }
                    .padding(18)
                    .background(LinearGradient(colors: [color.opacity(0.18), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                }

                HStack(spacing: 12) {
                    MetricTile(title: "Current streak", value: "\(HabitMath.streak(for: habit))", detail: "scheduled days", icon: "flame.fill", color: TrackieTheme.flame)
                    MetricTile(title: "30-day rate", value: HabitMath.completionRate(for: habit, days: 30).formatted(.percent.precision(.fractionLength(0))), detail: "of scheduled days", icon: "chart.line.uptrend.xyaxis", color: color)
                }

                TrackieCard {
                    VStack(spacing: 14) {
                        HStack {
                            Button { monthOffset -= 1 } label: { Image(systemName: "chevron.left") }
                            Spacer()
                            Text(month.start.formatted(.dateTime.month(.wide).year())).font(.headline)
                            Spacer()
                            Button { monthOffset = min(0, monthOffset + 1) } label: { Image(systemName: "chevron.right") }
                                .disabled(monthOffset == 0)
                        }
                        HabitMonthGrid(habit: habit, interval: month)
                    }
                }

                TrackieCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Habit plan", systemImage: "calendar.badge.clock")
                            .font(.headline)
                            .foregroundStyle(color)
                        metadataRow("Frequency", value: frequencyDescription)
                        metadataRow("Starts", value: habit.effectiveStartDate().formatted(date: .abbreviated, time: .omitted))
                        metadataRow("Goal", value: goalDescription)
                        metadataRow("Reminder", value: reminderDescription)
                        if !habit.detailsText.isEmpty {
                            Divider()
                            Text(habit.detailsText).font(.subheadline).foregroundStyle(TrackieTheme.secondary)
                        }
                    }
                }
            }
            .padding()
        }
        .background(TrackieTheme.background)
        .navigationTitle("Habit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit") { showingEditor = true }
        }
        .sheet(isPresented: $showingEditor) {
            HabitEditor(habit: habit)
        }
    }

    private func metadataRow(_ label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.subheadline.weight(.semibold))
            Spacer()
            Text(value).font(.subheadline).foregroundStyle(TrackieTheme.secondary).multilineTextAlignment(.trailing)
        }
    }

    private var frequencyDescription: String {
        if habit.frequency == .interval { return "Every \(habit.intervalDays) days" }
        let symbols = Calendar.current.veryShortWeekdaySymbols
        let selected = habit.selectedCalendarWeekdays().sorted().map { symbols[$0 - 1] }
        return "\(habit.frequency.title) • \(selected.joined(separator: ", "))"
    }

    private var goalDescription: String {
        if habit.goalDays > 0 { return "\(habit.goalDays) days" }
        if let end = habit.endDate { return "Until \(end.formatted(date: .abbreviated, time: .omitted))" }
        return "Forever"
    }

    private var reminderDescription: String {
        guard habit.reminderEnabled, let time = habit.reminderTime else { return "Off" }
        return time.formatted(date: .omitted, time: .shortened)
    }
}

struct HabitMonthGrid: View {
    let habit: Habit
    let interval: DateInterval

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
    private var color: Color { Color(hex: habit.colorHex) }
    private var cells: [Date?] {
        let leading = calendar.component(.weekday, from: interval.start) - 1
        var result: [Date?] = Array(repeating: nil, count: leading)
        result.append(contentsOf: HabitsView.days(in: interval, calendar: calendar).map(Optional.some))
        return result
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, symbol in
                Text(symbol).font(.caption2.bold()).foregroundStyle(TrackieTheme.secondary)
            }
            ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                if let date {
                    Text(date.formatted(.dateTime.day()))
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(fill(for: date), in: RoundedRectangle(cornerRadius: 9))
                        .foregroundStyle(habit.isComplete(on: date) ? .white : .primary)
                } else {
                    Color.clear.frame(height: 34)
                }
            }
        }
    }

    private func fill(for date: Date) -> Color {
        if habit.isComplete(on: date) { return color }
        if habit.isScheduled(on: date), date <= calendar.startOfDay(for: .now) { return color.opacity(0.14) }
        return .clear
    }
}

struct HabitEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(TrackieSyncService.self) private var sync
    @Query(sort: \HabitCategory.createdAt) private var categories: [HabitCategory]

    private let habit: Habit?
    @State private var name: String
    @State private var details: String
    @State private var iconName: String
    @State private var colorHex: String
    @State private var colorMode: TrackieColorSource
    @State private var categoryID: String
    @State private var timeOfDay: HabitTimeOfDay
    @State private var frequency: HabitFrequency
    @State private var selectedWeekdays: Set<Int>
    @State private var intervalDays: Int
    @State private var startDate: Date
    @State private var hasEndDate: Bool
    @State private var endDate: Date
    @State private var isForever: Bool
    @State private var goalDays: Int
    @State private var reminderEnabled: Bool
    @State private var reminderTime: Date
    @State private var notificationDenied = false
    @State private var savedBeforeAlert = false
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var creationID: String

    private let calendar = Calendar.current
    private let icons = HabitIconLibrary.icons

    init(habit: Habit? = nil) {
        self.habit = habit
        _name = State(initialValue: habit?.name ?? "")
        _details = State(initialValue: habit?.detailsText ?? "")
        _iconName = State(initialValue: habit?.iconName ?? "sparkles")
        _colorHex = State(initialValue: habit?.colorHex ?? "#AF52DE")
        _colorMode = State(initialValue: habit?.colorMode ?? .habitCategory)
        _categoryID = State(initialValue: habit?.categoryCloudID ?? "")
        _timeOfDay = State(initialValue: habit?.timeOfDay ?? .anytime)
        _frequency = State(initialValue: habit?.frequency ?? .daily)
        _selectedWeekdays = State(initialValue: habit?.selectedCalendarWeekdays() ?? Set(1...7))
        _intervalDays = State(initialValue: habit?.intervalDays ?? 2)
        _startDate = State(initialValue: habit?.effectiveStartDate() ?? .now)
        _hasEndDate = State(initialValue: habit?.endDate != nil)
        _endDate = State(initialValue: habit?.endDate ?? Calendar.current.date(byAdding: .month, value: 1, to: .now)!)
        _isForever = State(initialValue: (habit?.goalDays ?? 0) == 0)
        _goalDays = State(initialValue: max(1, habit?.goalDays ?? 30))
        _reminderEnabled = State(initialValue: habit?.reminderEnabled ?? false)
        _reminderTime = State(initialValue: habit?.reminderTime ?? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now)!)
        _creationID = State(initialValue: habit?.cloudID ?? UUID().uuidString)
    }

    private var color: Color { Color(hex: colorHex) }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var sortedCategories: [HabitCategory] {
        categories.sorted { $0.name.trackieSortKey < $1.name.trackieSortKey }
    }
    private var canSave: Bool {
        !trimmedName.isEmpty && (frequency == .interval || !selectedWeekdays.isEmpty)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    identityCard
                    iconCard
                    organizationCard
                    frequencyCard
                    durationCard
                    reminderCard
                    detailsCard
                    saveButton
                }
                .padding()
                .padding(.bottom, 22)
            }
            .background(TrackieTheme.background)
            .navigationTitle(habit == nil ? "New Habit" : "Edit Habit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if categoryID.isEmpty { categoryID = sortedCategories.first?.cloudID ?? "" }
            }
            .onChange(of: categories.map(\.cloudID)) { _, ids in
                if categoryID.isEmpty || !ids.contains(categoryID) { categoryID = sortedCategories.first?.cloudID ?? "" }
            }
            .onChange(of: categoryID) { _, _ in applyInheritedHabitColor() }
            .alert("Habit saved, but reminders are off", isPresented: $notificationDenied) {
                Button("Done") {
                    if savedBeforeAlert { dismiss() }
                }
            } message: {
                Text("Allow notifications for Trackie in iPhone Settings to receive this reminder.")
            }
            .alert("Couldn’t Save Habit", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "Please try again.")
            }
        }
    }

    private var identityCard: some View {
        TrackieCard(padding: 18) {
            HStack(spacing: 15) {
                Image(systemName: iconName)
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(TrackieTheme.badgeGradient(color), in: Circle())
                    .shadow(color: color.opacity(0.25), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text("What rhythm are you building?")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(color)
                    TextField("Habit name", text: $name)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .textInputAutocapitalization(.sentences)
                }
            }
        }
    }

    private var iconCard: some View {
        TrackieCard {
            VStack(alignment: .leading, spacing: 15) {
                editorHeader("Icon & color", subtitle: "Give your habit a quick visual identity", icon: "paintpalette.fill", tint: color)
                HStack(spacing: 8) {
                    colorSourceChip(.defaultColor, title: "Default")
                    colorSourceChip(.habitCategory, title: "Category")
                    colorSourceChip(.custom, title: "Custom")
                }
                if colorMode == .habitCategory {
                    HStack(spacing: 10) {
                        Circle().fill(selectedCategoryColor).frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Inherits \(selectedCategory?.name ?? "category") color")
                                .font(.subheadline.weight(.semibold))
                            Text("Category changes update this habit automatically.")
                                .font(.caption2)
                                .foregroundStyle(TrackieTheme.secondary)
                        }
                    }
                    .padding(12)
                    .background(selectedCategoryColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
                } else if colorMode == .custom {
                    TrackieColorPicker(
                        selectedHex: $colorHex,
                        defaultHex: defaultHabitColorHex,
                        restoreTitle: "Restore habit default"
                    )
                } else {
                    HStack {
                        Circle().fill(Color(hex: defaultHabitColorHex)).frame(width: 24, height: 24)
                        Text("Trackie’s default color for this habit")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    .padding(12)
                    .background(Color(hex: defaultHabitColorHex).opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7), spacing: 10) {
                    ForEach(icons, id: \.self) { icon in
                        Button { iconName = icon } label: {
                            Image(systemName: icon)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(iconName == icon ? .white : color)
                                .frame(maxWidth: .infinity)
                                .aspectRatio(1, contentMode: .fit)
                                .background(iconName == icon ? color : color.opacity(0.11), in: Circle())
                                .overlay {
                                    if iconName == icon {
                                        Circle().stroke(.white.opacity(0.75), lineWidth: 2)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var organizationCard: some View {
        TrackieCard {
            VStack(alignment: .leading, spacing: 16) {
                editorHeader("Organize", subtitle: "Choose a category and time of day", icon: "square.grid.2x2.fill", tint: TrackieTheme.secondaryAccent)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Category").font(.caption.weight(.semibold)).foregroundStyle(TrackieTheme.secondary)
                    if categories.isEmpty {
                        Label("Create habit categories in Settings", systemImage: "gearshape.fill")
                            .font(.subheadline)
                            .foregroundStyle(TrackieTheme.secondary)
                    } else {
                        Menu {
                            ForEach(sortedCategories) { category in
                                Button {
                                    categoryID = category.cloudID
                                } label: {
                                    Label(category.name, systemImage: categoryID == category.cloudID ? "checkmark.circle.fill" : "circle.fill")
                                }
                            }
                        } label: {
                            HStack {
                                Circle().fill(selectedCategoryColor).frame(width: 11, height: 11)
                                Text(selectedCategory?.name ?? "Choose category")
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(13)
                            .background(TrackieTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 13))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Time of day").font(.caption.weight(.semibold)).foregroundStyle(TrackieTheme.secondary)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                        ForEach(HabitTimeOfDay.allCases) { option in
                            selectionChip(
                                option.title,
                                icon: option.icon,
                                selected: timeOfDay == option,
                                tint: Color(hex: option.colorHex)
                            ) { timeOfDay = option }
                        }
                    }
                }
            }
        }
    }

    private var frequencyCard: some View {
        TrackieCard {
            VStack(alignment: .leading, spacing: 17) {
                editorHeader("Frequency", subtitle: "Choose exactly when this habit appears", icon: "repeat", tint: TrackieTheme.habit)
                HStack(spacing: 7) {
                    ForEach(HabitFrequency.allCases) { option in
                        selectionChip(
                            option.title,
                            icon: option.icon,
                            selected: frequency == option,
                            tint: TrackieTheme.habit
                        ) { frequency = option }
                    }
                }

                if frequency == .interval {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Repeat interval").font(.subheadline.weight(.semibold))
                            Text("Beginning on the start date").font(.caption).foregroundStyle(TrackieTheme.secondary)
                        }
                        Spacer()
                        Stepper("Every \(intervalDays) days", value: $intervalDays, in: 2...90)
                            .labelsHidden()
                        Text("\(intervalDays) days").font(.subheadline.bold()).foregroundStyle(TrackieTheme.habit)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Pick days").font(.caption.weight(.semibold)).foregroundStyle(TrackieTheme.secondary)
                        HStack(spacing: 6) {
                            ForEach(1...7, id: \.self) { weekday in
                                Button { toggleWeekday(weekday) } label: {
                                    VStack(spacing: 4) {
                                        Text(calendar.veryShortWeekdaySymbols[weekday - 1])
                                            .font(.caption2.bold())
                                        Text(dayOrdinal(weekday))
                                            .font(.caption2)
                                            .opacity(0.7)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .foregroundStyle(selectedWeekdays.contains(weekday) ? .white : .primary)
                                    .background(selectedWeekdays.contains(weekday) ? color : TrackieTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private var durationCard: some View {
        TrackieCard {
            VStack(alignment: .leading, spacing: 16) {
                editorHeader("Duration & goal", subtitle: "Set a beginning and decide what success means", icon: "flag.checkered", tint: TrackieTheme.flame)
                DatePicker("Start date", selection: $startDate, displayedComponents: .date)
                    .font(.subheadline.weight(.semibold))
                Toggle("Fixed end date", isOn: $hasEndDate)
                    .tint(color)
                if hasEndDate {
                    DatePicker("End date", selection: $endDate, in: startDate..., displayedComponents: .date)
                        .font(.subheadline.weight(.semibold))
                }
                Divider()
                HStack(spacing: 8) {
                    selectionChip("Forever", icon: "infinity", selected: isForever, tint: TrackieTheme.primary) { isForever = true }
                    selectionChip("Target days", icon: "target", selected: !isForever, tint: TrackieTheme.flame) { isForever = false }
                }
                if !isForever {
                    Stepper(value: $goalDays, in: 1...3_650) {
                        HStack {
                            Text("Goal duration").font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(goalDays) days").foregroundStyle(TrackieTheme.flame).font(.subheadline.bold())
                        }
                    }
                }
            }
        }
    }

    private var reminderCard: some View {
        TrackieCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    editorHeader("Reminder", subtitle: "A gentle prompt at the time you choose", icon: "bell.badge.fill", tint: TrackieTheme.heart)
                    Spacer()
                    Toggle("", isOn: $reminderEnabled).labelsHidden().tint(TrackieTheme.heart)
                }
                if reminderEnabled {
                    DatePicker("Notification time", selection: $reminderTime, displayedComponents: .hourAndMinute)
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private var detailsCard: some View {
        TrackieCard {
            VStack(alignment: .leading, spacing: 10) {
                editorHeader("Notes", subtitle: "Optional context or motivation", icon: "text.alignleft", tint: TrackieTheme.mint)
                TextField("Why does this habit matter?", text: $details, axis: .vertical)
                    .lineLimit(3...7)
                    .padding(12)
                    .background(TrackieTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 13))
            }
        }
    }

    private var saveButton: some View {
        Button(action: save) {
            HStack(spacing: 9) {
                if isSaving {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                }
                Text(isSaving ? "Saving…" : habit == nil ? "Create Habit" : "Save Changes")
            }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .foregroundStyle(.white)
                .background(TrackieTheme.badgeGradient(color), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(!canSave || isSaving)
        .opacity(canSave && !isSaving ? 1 : 0.45)
    }

    private var selectedCategory: HabitCategory? {
        categories.first { $0.cloudID == categoryID }
    }

    private var selectedCategoryColor: Color {
        Color(hex: selectedCategory?.colorHex ?? "#AF52DE")
    }

    private var defaultHabitColorHex: String {
        habit.map { TrackieColorPalette.defaultHex(for: $0.cloudID) } ?? "#AF52DE"
    }

    private func editorHeader(_ title: String, subtitle: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.bold())
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption2).foregroundStyle(TrackieTheme.secondary)
            }
        }
    }

    private func selectionChip(
        _ title: String,
        icon: String,
        selected: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .foregroundStyle(selected ? .white : tint)
                .background(selected ? tint : tint.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func colorSourceChip(_ source: TrackieColorSource, title: String) -> some View {
        Button {
            colorMode = source
            switch source {
            case .defaultColor:
                colorHex = defaultHabitColorHex
            case .habitCategory:
                colorHex = selectedCategory?.colorHex ?? defaultHabitColorHex
            case .custom:
                break
            case .calendarTag, .taskFolder:
                break
            }
        } label: {
            Label(title, systemImage: source.icon)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .foregroundStyle(colorMode == source ? .white : color)
                .background(colorMode == source ? color : color.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func applyInheritedHabitColor() {
        if colorMode == .habitCategory {
            colorHex = selectedCategory?.colorHex ?? defaultHabitColorHex
        }
    }

    private func toggleWeekday(_ weekday: Int) {
        if selectedWeekdays.contains(weekday) {
            selectedWeekdays.remove(weekday)
        } else {
            selectedWeekdays.insert(weekday)
        }
    }

    private func dayOrdinal(_ weekday: Int) -> String {
        calendar.shortWeekdaySymbols[weekday - 1]
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        saveError = nil

        let selectedCategory = selectedCategory
        let draftID = creationID
        let descriptor = FetchDescriptor<Habit>(predicate: #Predicate { $0.cloudID == draftID })
        let existingDraft = try? context.fetch(descriptor).first
        let target = habit ?? existingDraft ?? Habit(cloudID: draftID, name: trimmedName)
        let isNewInsertion = habit == nil && existingDraft == nil
        target.name = trimmedName
        target.detailsText = details.trimmingCharacters(in: .whitespacesAndNewlines)
        target.iconName = iconName
        target.colorMode = colorMode
        switch colorMode {
        case .habitCategory:
            target.colorHex = selectedCategory?.colorHex ?? defaultHabitColorHex
        case .defaultColor:
            target.colorHex = TrackieColorPalette.defaultHex(for: target.cloudID)
        case .custom:
            target.colorHex = TrackieColorPalette.normalize(colorHex, fallback: defaultHabitColorHex)
        case .calendarTag, .taskFolder:
            target.colorMode = .custom
            target.colorHex = TrackieColorPalette.normalize(colorHex, fallback: defaultHabitColorHex)
        }
        target.category = selectedCategory?.name ?? "Personal"
        target.categoryCloudID = selectedCategory?.cloudID
        target.timeOfDay = timeOfDay
        target.frequency = frequency
        target.intervalDays = max(1, intervalDays)
        target.weekdayMask = Habit.weekdayMask(for: selectedWeekdays)
        target.targetPerWeek = frequency == .interval
            ? max(1, Int((7.0 / Double(max(1, intervalDays))).rounded()))
            : max(1, selectedWeekdays.count)
        target.startDate = calendar.startOfDay(for: startDate)
        target.endDate = hasEndDate ? calendar.startOfDay(for: max(startDate, endDate)) : nil
        target.goalDays = isForever ? 0 : goalDays
        target.reminderEnabled = reminderEnabled
        target.reminderTime = reminderEnabled ? reminderTime : nil
        target.markChanged()
        if isNewInsertion { context.insert(target) }
        do {
            try context.save()
        } catch {
            if isNewInsertion { context.delete(target) }
            isSaving = false
            saveError = "Trackie couldn’t save this habit locally. Your form is still here, so you can try again. \(error.localizedDescription)"
            return
        }

        Task {
            await sync.save(target)
            _ = await HabitReminderScheduler.shared.schedule(target, requestAuthorization: reminderEnabled)
        }
        dismiss()
    }
}

private enum HabitIconLibrary {
    static let icons = [
        "sparkles", "face.smiling.fill", "figure.walk", "figure.run", "figure.hiking", "figure.strengthtraining.traditional",
        "dumbbell.fill", "heart.fill", "heart.circle.fill", "lungs.fill", "brain.head.profile", "eye.fill",
        "drop.fill", "waterbottle.fill", "fork.knife", "carrot.fill", "leaf.fill", "pills.fill",
        "bed.double.fill", "moon.stars.fill", "sunrise.fill", "sun.max.fill", "alarm.fill", "clock.fill",
        "book.fill", "books.vertical.fill", "graduationcap.fill", "text.book.closed.fill", "pencil", "newspaper.fill",
        "laptopcomputer", "desktopcomputer", "keyboard.fill", "briefcase.fill", "folder.fill", "checkmark.seal.fill",
        "paintbrush.fill", "paintpalette.fill", "camera.fill", "music.note", "headphones", "film.fill",
        "phone.down.fill", "message.fill", "person.2.fill", "person.3.fill", "house.fill", "building.2.fill",
        "cart.fill", "bag.fill", "dollarsign.circle.fill", "creditcard.fill", "banknote.fill", "chart.line.uptrend.xyaxis",
        "flame.fill", "bolt.fill", "star.fill", "trophy.fill", "medal.fill", "target",
        "hands.sparkles.fill", "hand.raised.fill", "hand.thumbsup.fill", "figure.mind.and.body", "figure.yoga", "mountain.2.fill",
        "globe.americas.fill", "airplane", "car.fill", "bicycle", "tram.fill", "map.fill",
        "bell.fill", "gift.fill", "gamecontroller.fill", "cup.and.saucer.fill", "takeoutbag.and.cup.and.straw.fill", "cross.fill"
    ]
}
