import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(TrackieAuthSession.self) private var auth
    @Environment(TrackieSyncService.self) private var sync
    @Environment(CalendarPreferencesStore.self) private var preferences
    @Environment(GoogleCalendarService.self) private var google
    @Environment(CalendarService.self) private var apple
    @Query(sort: \TaskTag.name) private var tags: [TaskTag]
    @Query(sort: \TaskFolder.name) private var taskGroups: [TaskFolder]
    @Query private var tasks: [TaskItem]
    @Query(sort: \HabitCategory.createdAt) private var habitCategories: [HabitCategory]
    @Query(sort: \Habit.createdAt) private var habits: [Habit]

    @AppStorage(CalendarProvider.storageKey) private var providerRaw = CalendarProvider.google.rawValue
    @State private var draftCalendarIDs: Set<String> = []
    @State private var loadedDraftProvider = ""
    @State private var showingGroupEditor = false
    @State private var editingGroup: CalendarGroupDefinition?
    @State private var showingHabitCategoryEditor = false
    @State private var editingHabitCategory: HabitCategory?
    @State private var showingSignOutConfirmation = false
    @State private var showingDeleteConfirmation = false
    @State private var isDeletingAccount = false
    @State private var didSaveCalendars = false

    private var provider: CalendarProvider {
        CalendarProvider(rawValue: providerRaw) ?? .google
    }

    private var availableCalendars: [TrackieCalendarDescriptor] {
        let raw: [TrackieCalendarDescriptor]
        switch provider {
        case .google: raw = google.trackieCalendars
        case .apple: raw = apple.trackieCalendars
        case .none: raw = []
        }
        return preferences.resolvedCalendars(raw, for: provider)
            .sorted { $0.name.trackieSortKey < $1.name.trackieSortKey }
    }

    private var savedCalendarIDs: Set<String> {
        preferences.includedIDs(for: provider, available: availableCalendars)
    }

    private var includedCalendars: [TrackieCalendarDescriptor] {
        availableCalendars.filter { draftCalendarIDs.contains($0.id) }
    }

    private var hasUnsavedCalendarChanges: Bool {
        loadedDraftProvider == providerRaw && draftCalendarIDs != savedCalendarIDs
    }

    private var sortedHabitCategories: [HabitCategory] {
        habitCategories.sorted { $0.name.trackieSortKey < $1.name.trackieSortKey }
    }

    private var sortedCalendarGroups: [CalendarGroupDefinition] {
        preferences.groups.sorted { $0.name.trackieSortKey < $1.name.trackieSortKey }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: TrackieTheme.Metrics.sectionSpacing) {
                    accountCard
                    calendarSourceSection
                    calendarSelectionSection
                    calendarGroupsSection
                    habitCategoriesSection
                    accountActions
                }
                .padding()
                .padding(.bottom, 36)
            }
            .background(TrackieTheme.background)
            .navigationTitle("Settings")
            .task { await refreshCalendarSource() }
            .onChange(of: providerRaw) { _, _ in
                Task { await refreshCalendarSource() }
            }
            .onChange(of: preferences.revision) { _, _ in
                prepareDraft()
            }
            .sheet(isPresented: $showingGroupEditor) {
                CalendarGroupEditor(
                    group: editingGroup,
                    calendars: includedCalendars
                ) { group in
                    preferences.saveGroup(group)
                }
            }
            .sheet(isPresented: $showingHabitCategoryEditor) {
                HabitCategoryEditor(category: editingHabitCategory) { name, colorHex in
                    saveHabitCategory(name: name, colorHex: colorHex)
                }
            }
            .confirmationDialog(
                "Sign out of Trackie?",
                isPresented: $showingSignOutConfirmation,
                titleVisibility: .visible
            ) {
                Button("Sign Out", role: .destructive) { signOut() }
            } message: {
                Text("Your synced data will remain in Firebase and return when you sign in again.")
            }
            .confirmationDialog(
                "Permanently delete your Trackie account?",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete Account and Data", role: .destructive) {
                    Task { await deleteAccount() }
                }
            } message: {
                Text("This removes your synced tasks, habits, folders, and account. This cannot be undone.")
            }
        }
    }

    private var accountCard: some View {
        TrackieCard(padding: 0) {
            VStack(spacing: 14) {
                HStack(spacing: 13) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 42))
                        .foregroundStyle(TrackieTheme.heroGradient(TrackieTheme.primary))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(auth.profile?.preferredName ?? "Trackie account")
                            .font(.title3.weight(.bold))
                        if let email = auth.profile?.email {
                            Text(email)
                                .font(.caption)
                                .foregroundStyle(TrackieTheme.secondary)
                        }
                    }
                    Spacer()
                    syncIcon
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(syncTitle).font(.subheadline.weight(.semibold))
                        if let detail = syncDetail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(TrackieTheme.secondary)
                        }
                    }
                    Spacer()
                    if case .failed = sync.state {
                        Button("Retry") { Task { await sync.retry() } }
                            .font(.caption.weight(.semibold))
                            .tint(TrackieTheme.flame)
                    }
                }
            }
            .padding(18)
            .background(
                LinearGradient(
                    colors: [TrackieTheme.primary.opacity(0.12), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
    }

    private var calendarSourceSection: some View {
        TrackieSection(
            "Calendar Source",
            subtitle: "Choose where Trackie reads calendar data. Calendar access remains read-only."
        ) {
            TrackieCard {
                VStack(spacing: 0) {
                    ForEach(Array(CalendarProvider.allCases.enumerated()), id: \.element.id) { index, option in
                        Button {
                            withAnimation(.snappy) { providerRaw = option.rawValue }
                        } label: {
                            HStack(spacing: 13) {
                                Image(systemName: option.icon)
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(sourceColor(option))
                                    .frame(width: 38, height: 38)
                                    .background(
                                        sourceColor(option).opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.title).font(.subheadline.weight(.semibold))
                                    Text(option.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(TrackieTheme.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: provider == option ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(provider == option ? TrackieTheme.primary : TrackieTheme.tertiary)
                            }
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        if index < CalendarProvider.allCases.count - 1 {
                            Divider().padding(.leading, 51)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var calendarSelectionSection: some View {
        if provider != .none {
            TrackieSection(
                "Included Calendars",
                subtitle: "Choose calendars and customize their display colors."
            ) {
                TrackieCard {
                    includedCalendarsEntry
                }
            }
        }
    }

    @ViewBuilder
    private var includedCalendarsEntry: some View {
        switch provider {
        case .google:
            switch google.state {
            case .needsConfiguration:
                compactMessage("Google Calendar OAuth configuration is incomplete.", icon: "exclamationmark.triangle.fill", tint: TrackieTheme.flame)
            case .signedOut:
                VStack(alignment: .leading, spacing: 12) {
                    compactMessage("Connect Google Calendar to choose calendars and colors.", icon: "g.circle.fill", tint: TrackieTheme.blue)
                    Button("Connect Google Calendar") {
                        Task {
                            await google.connect()
                            await refreshCalendarSource()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .connecting:
                HStack(spacing: 10) { ProgressView(); Text("Connecting Google Calendar…") }
            case .connected:
                includedCalendarsLink
            case .failed(let message):
                VStack(alignment: .leading, spacing: 12) {
                    compactMessage(message, icon: "exclamationmark.triangle.fill", tint: TrackieTheme.heart)
                    Button("Reconnect") { Task { await google.connect() } }
                }
            }
        case .apple:
            switch apple.access {
            case .unknown:
                VStack(alignment: .leading, spacing: 12) {
                    compactMessage("Allow read-only calendar access to choose calendars and colors.", icon: "calendar", tint: TrackieTheme.flame)
                    Button("Allow Calendar Access") {
                        Task {
                            await apple.requestAccess()
                            await refreshCalendarSource()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .denied:
                compactMessage("Calendar access is disabled in iPhone Settings.", icon: "calendar.badge.exclamationmark", tint: TrackieTheme.heart)
            case .granted:
                includedCalendarsLink
            }
        case .none:
            EmptyView()
        }
    }

    private var includedCalendarsLink: some View {
        NavigationLink {
            IncludedCalendarsSettingsView(provider: provider)
        } label: {
            HStack(spacing: 13) {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(TrackieTheme.calendar)
                    .frame(width: 40, height: 40)
                    .background(TrackieTheme.calendar.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Manage Included Calendars")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("\(savedCalendarIDs.count) of \(availableCalendars.count) selected")
                        .font(.caption2)
                        .foregroundStyle(TrackieTheme.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(TrackieTheme.tertiary)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var googleCalendarContent: some View {
        switch google.state {
        case .needsConfiguration:
            compactMessage("Google Calendar OAuth configuration is incomplete.", icon: "exclamationmark.triangle.fill", tint: TrackieTheme.flame)
        case .signedOut:
            VStack(alignment: .leading, spacing: 12) {
                compactMessage("Connect Google Calendar to choose which calendars Trackie can use.", icon: "g.circle.fill", tint: TrackieTheme.blue)
                Button("Connect Google Calendar") {
                    Task {
                        await google.connect()
                        await refreshCalendarSource()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        case .connecting:
            HStack(spacing: 10) { ProgressView(); Text("Connecting Google Calendar…") }
        case .connected(let email):
            calendarChecklist(footer: email ?? "Google Calendar connected")
        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                compactMessage(message, icon: "exclamationmark.triangle.fill", tint: TrackieTheme.heart)
                Button("Reconnect") { Task { await google.connect() } }
            }
        }
    }

    @ViewBuilder
    private var appleCalendarContent: some View {
        switch apple.access {
        case .unknown:
            VStack(alignment: .leading, spacing: 12) {
                compactMessage("Allow read-only calendar access to choose calendars.", icon: "calendar", tint: TrackieTheme.flame)
                Button("Allow Calendar Access") {
                    Task {
                        await apple.requestAccess()
                        await refreshCalendarSource()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        case .denied:
            compactMessage("Calendar access is disabled in iPhone Settings.", icon: "calendar.badge.exclamationmark", tint: TrackieTheme.heart)
        case .granted:
            calendarChecklist(footer: "Apple Calendar on this iPhone")
        }
    }

    private func calendarChecklist(footer: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(draftCalendarIDs.count) of \(availableCalendars.count) included")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Menu {
                    Button("Include all") {
                        didSaveCalendars = false
                        draftCalendarIDs = Set(availableCalendars.map(\.id))
                    }
                    Button("Exclude all") {
                        didSaveCalendars = false
                        draftCalendarIDs = []
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                }
            }

            Divider()

            ForEach(Array(availableCalendars.enumerated()), id: \.element.id) { index, calendar in
                Button {
                    toggleDraft(calendar.id)
                } label: {
                    HStack(spacing: 11) {
                        Circle()
                            .fill(Color(hex: calendar.colorHex))
                            .frame(width: 11, height: 11)
                        Text(calendar.name)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer()
                        Image(systemName: draftCalendarIDs.contains(calendar.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(draftCalendarIDs.contains(calendar.id) ? TrackieTheme.primary : TrackieTheme.tertiary)
                    }
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                if index < availableCalendars.count - 1 {
                    Divider().padding(.leading, 22)
                }
            }

            if availableCalendars.isEmpty {
                compactMessage("No calendars are available for this source.", icon: "calendar.badge.minus", tint: TrackieTheme.secondaryAccent)
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(didSaveCalendars ? "Saved" : footer)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(didSaveCalendars ? TrackieTheme.primary : TrackieTheme.secondary)
                    Text("Selections persist between sessions")
                        .font(.caption2)
                        .foregroundStyle(TrackieTheme.tertiary)
                }
                Spacer()
                Button("Save") { saveCalendars() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasUnsavedCalendarChanges)
            }
        }
    }

    @ViewBuilder
    private var calendarGroupsSection: some View {
        if provider != .none {
            TrackieSection(
                "Calendar Groups",
                subtitle: "Combine included calendars for broader time-allocation insights.",
                accessory: {
                    Button {
                        editingGroup = nil
                        showingGroupEditor = true
                    } label: {
                        Label("New", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                    }
                    .disabled(includedCalendars.isEmpty)
                }
            ) {
                TrackieCard {
                    if preferences.groups.isEmpty {
                        compactMessage(
                            "Create groups such as Work, Health, Religion, or Personal.",
                            icon: "square.grid.2x2.fill",
                            tint: TrackieTheme.purple
                        )
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(sortedCalendarGroups.enumerated()), id: \.element.id) { index, group in
                                let groupColor = Color(hex: preferences.groupColorHex(group))
                                HStack(spacing: 12) {
                                    Image(systemName: "square.grid.2x2.fill")
                                        .foregroundStyle(groupColor)
                                        .frame(width: 34, height: 34)
                                        .background(
                                            groupColor.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 10)
                                        )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.name).font(.subheadline.weight(.semibold))
                                        Text(groupMemberSummary(group))
                                            .font(.caption2)
                                            .foregroundStyle(TrackieTheme.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Menu {
                                        Button("Edit", systemImage: "pencil") {
                                            editingGroup = group
                                            showingGroupEditor = true
                                        }
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            preferences.deleteGroup(id: group.id)
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .frame(width: 34, height: 34)
                                    }
                                }
                                .padding(.vertical, 10)
                                if index < sortedCalendarGroups.count - 1 {
                                    Divider().padding(.leading, 46)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var accountActions: some View {
        TrackieSection("Account") {
            TrackieCard {
                VStack(spacing: 0) {
                    Button { showingSignOutConfirmation = true } label: {
                        settingsRow("Sign Out", icon: "rectangle.portrait.and.arrow.right", color: TrackieTheme.blue)
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 38)
                    Button(role: .destructive) { showingDeleteConfirmation = true } label: {
                        settingsRow(
                            isDeletingAccount ? "Deleting Account…" : "Delete Account",
                            icon: "trash.fill",
                            color: TrackieTheme.heart
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isDeletingAccount)
                }
            }
        }
    }

    private var habitCategoriesSection: some View {
        TrackieSection(
            "Habit Categories",
            subtitle: "Create reusable groups for habit filters, organization, and insights.",
            accessory: {
                Button {
                    editingHabitCategory = nil
                    showingHabitCategoryEditor = true
                } label: {
                    Label("New", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .tint(TrackieTheme.habit)
            }
        ) {
            TrackieCard {
                if habitCategories.isEmpty {
                    compactMessage(
                        "Create your first category, such as Health, Faith, Work, or Personal.",
                        icon: "square.grid.2x2.fill",
                        tint: TrackieTheme.habit
                    )
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(sortedHabitCategories.enumerated()), id: \.element.cloudID) { index, category in
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(Color(hex: category.colorHex).opacity(0.13))
                                    Image(systemName: "square.grid.2x2.fill")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(Color(hex: category.colorHex))
                                }
                                .frame(width: 39, height: 39)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(category.name)
                                        .font(.subheadline.weight(.semibold))
                                    let count = habits.filter { $0.categoryCloudID == category.cloudID }.count
                                    Text("\(count) habit\(count == 1 ? "" : "s")")
                                        .font(.caption2)
                                        .foregroundStyle(TrackieTheme.secondary)
                                }
                                Spacer()
                                Menu {
                                    Button("Edit", systemImage: "pencil") {
                                        editingHabitCategory = category
                                        showingHabitCategoryEditor = true
                                    }
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        deleteHabitCategory(category)
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .frame(width: 36, height: 36)
                                        .foregroundStyle(TrackieTheme.secondary)
                                }
                            }
                            .padding(.vertical, 9)
                            if index < sortedHabitCategories.count - 1 {
                                Divider().padding(.leading, 51)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var syncIcon: some View {
        switch sync.state {
        case .idle:
            Image(systemName: "icloud.slash").foregroundStyle(TrackieTheme.tertiary)
        case .syncing:
            ProgressView().controlSize(.small)
        case .synced:
            Image(systemName: "checkmark.icloud.fill").foregroundStyle(TrackieTheme.primary)
        case .failed:
            Image(systemName: "exclamationmark.icloud.fill").foregroundStyle(TrackieTheme.flame)
        }
    }

    private var syncTitle: String {
        switch sync.state {
        case .idle: "Cloud sync is waiting"
        case .syncing: "Syncing Trackie data…"
        case .synced: "Saved to your Trackie account"
        case .failed: "Cloud sync needs attention"
        }
    }

    private var syncDetail: String? {
        switch sync.state {
        case .failed(let message): message
        case .synced:
            sync.lastSyncedAt.map { "Updated \($0.formatted(.relative(presentation: .named)))" }
        default: nil
        }
    }

    private func sourceColor(_ source: CalendarProvider) -> Color {
        switch source {
        case .google: TrackieTheme.blue
        case .apple: TrackieTheme.primary
        case .none: TrackieTheme.tertiary
        }
    }

    private func compactMessage(_ message: String, icon: String, tint: Color) -> some View {
        Label(message, systemImage: icon)
            .font(.caption)
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

    private func settingsRow(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 26)
            Text(title)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(TrackieTheme.tertiary)
        }
        .foregroundStyle(color)
        .padding(.vertical, 12)
    }

    private func toggleDraft(_ id: String) {
        didSaveCalendars = false
        if draftCalendarIDs.contains(id) {
            draftCalendarIDs.remove(id)
        } else {
            draftCalendarIDs.insert(id)
        }
    }

    private func prepareDraft() {
        let values = availableCalendars
        preferences.register(values, for: provider)
        draftCalendarIDs = preferences.includedIDs(for: provider, available: values)
        loadedDraftProvider = providerRaw
        didSaveCalendars = false
    }

    private func refreshCalendarSource() async {
        switch provider {
        case .google:
            await google.restore()
            google.applyPermanentSelection(preferences)
        case .apple:
            apple.refreshAccessState()
            apple.applyPermanentSelection(preferences)
        case .none:
            break
        }
        prepareDraft()
        if !availableCalendars.isEmpty {
            synchronizeCalendarTaskGroups()
        }
    }

    private func saveCalendars() {
        preferences.saveIncludedIDs(draftCalendarIDs, for: provider)
        switch provider {
        case .google: google.applyPermanentSelection(preferences)
        case .apple: apple.applyPermanentSelection(preferences)
        case .none: break
        }
        synchronizeCalendarTaskGroups()
        didSaveCalendars = true
    }

    private func synchronizeCalendarTaskGroups() {
        let included = includedCalendars
        let activeKeys = Set(included.map { "\(provider.rawValue):\($0.id)" })

        for calendar in included {
            let key = "\(provider.rawValue):\(calendar.id)"
            let legacyTag = tags.first { $0.sourceCalendarID == key }
            let group: TaskFolder
            if let existing = taskGroups.first(where: { $0.sourceCalendarID == key }) {
                group = existing
            } else {
                group = TaskFolder(
                    cloudID: legacyTag?.cloudID ?? UUID().uuidString,
                    name: calendar.name,
                    colorHex: calendar.colorHex,
                    sourceCalendarID: key,
                    isCalendarGenerated: true
                )
                context.insert(group)
            }

            group.name = calendar.name
            group.colorHex = calendar.colorHex
            group.sourceCalendarID = key
            group.isCalendarGenerated = true
            group.isActive = true
            group.updatedAt = .now

            if let legacyTag {
                legacyTag.isActive = false
                legacyTag.updatedAt = .now
                Task { await sync.save(legacyTag) }
            }

            for task in tasks {
                let currentGroup = taskGroups.first { $0.cloudID == task.folderCloudID }
                let usesLegacyTag = legacyTag.map {
                    task.tagCloudID == $0.cloudID || task.tagCloudIDs.contains($0.cloudID)
                } ?? false
                if usesLegacyTag && (task.folderCloudID == nil || currentGroup?.name.caseInsensitiveCompare("Inbox") == .orderedSame) {
                    task.folderCloudID = group.cloudID
                    task.listName = group.name
                }
                if task.folderCloudID == group.cloudID {
                    task.listName = group.name
                    if task.colorMode == .taskFolder || task.colorMode == .calendarTag {
                        task.colorMode = .taskFolder
                        task.colorSourceID = group.cloudID
                        task.colorHex = group.colorHex
                    }
                    task.markChanged()
                    Task { await sync.save(task) }
                }
            }
            Task { await sync.save(group) }
        }

        for group in taskGroups where group.isCalendarGenerated
            && group.isActive
            && !activeKeys.contains(group.sourceCalendarID ?? "") {
            group.isActive = false
            group.updatedAt = .now
            Task { await sync.save(group) }
        }
        try? context.save()
    }

    private func saveHabitCategory(name: String, colorHex: String) {
        if let editingHabitCategory {
            editingHabitCategory.name = name
            editingHabitCategory.colorHex = colorHex
            editingHabitCategory.updatedAt = .now
            for habit in habits where habit.categoryCloudID == editingHabitCategory.cloudID {
                habit.category = name
                if habit.colorMode == .habitCategory {
                    habit.colorHex = TrackieColorPalette.normalize(colorHex)
                }
                habit.markChanged()
                Task { await sync.save(habit) }
            }
            Task { await sync.save(editingHabitCategory) }
        } else {
            let category = HabitCategory(name: name, colorHex: colorHex)
            context.insert(category)
            Task { await sync.save(category) }
        }
        try? context.save()
    }

    private func deleteHabitCategory(_ category: HabitCategory) {
        let fallback = sortedHabitCategories.first { $0.cloudID != category.cloudID }
        for habit in habits where habit.categoryCloudID == category.cloudID {
            habit.categoryCloudID = fallback?.cloudID
            habit.category = fallback?.name ?? "Uncategorized"
            if habit.colorMode == .habitCategory {
                if let fallback {
                    habit.colorHex = TrackieColorPalette.normalize(fallback.colorHex)
                } else {
                    habit.colorMode = .defaultColor
                    habit.colorHex = TrackieColorPalette.defaultHex(for: habit.cloudID)
                }
            }
            habit.markChanged()
            Task { await sync.save(habit) }
        }
        Task { await sync.delete(category) }
        context.delete(category)
        try? context.save()
    }

    private func groupMemberSummary(_ group: CalendarGroupDefinition) -> String {
        let members = includedCalendars.filter { group.calendarIDs.contains($0.id) }
        if members.isEmpty { return "No included calendars" }
        if members.count <= 2 { return members.map(\.name).joined(separator: ", ") }
        return "\(members.count) calendars"
    }

    private func signOut() {
        google.disconnect()
        sync.stopAndClearLocalData()
        do { try auth.signOut() } catch { auth.showError(error.localizedDescription) }
    }

    private func deleteAccount() async {
        isDeletingAccount = true
        defer { isDeletingAccount = false }
        do {
            try await sync.deleteAllCloudData()
            try await auth.deleteAccount()
            google.disconnect()
            sync.stopAndClearLocalData()
        } catch {
            auth.showError(error.localizedDescription)
        }
    }
}

private struct IncludedCalendarsSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(CalendarPreferencesStore.self) private var preferences
    @Environment(CalendarService.self) private var apple
    @Environment(GoogleCalendarService.self) private var google
    @Environment(TrackieSyncService.self) private var sync
    @Query private var tags: [TaskTag]
    @Query private var taskGroups: [TaskFolder]
    @Query private var tasks: [TaskItem]

    let provider: CalendarProvider
    @State private var draftIDs: Set<String> = []
    @State private var savedConfirmation = false

    private var rawCalendars: [TrackieCalendarDescriptor] {
        switch provider {
        case .google: google.trackieCalendars
        case .apple: apple.trackieCalendars
        case .none: []
        }
    }

    private var calendars: [TrackieCalendarDescriptor] {
        preferences.resolvedCalendars(rawCalendars, for: provider)
            .sorted { $0.name.trackieSortKey < $1.name.trackieSortKey }
    }

    private var savedIDs: Set<String> {
        preferences.includedIDs(for: provider, available: calendars)
    }

    var body: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(draftIDs.count) of \(calendars.count) included")
                            .font(.headline)
                        Text("Tap a calendar to edit its display color.")
                            .font(.caption)
                            .foregroundStyle(TrackieTheme.secondary)
                    }
                    Spacer()
                    Menu {
                        Button("Include all") { draftIDs = Set(calendars.map(\.id)) }
                        Button("Exclude all") { draftIDs = [] }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                }
            }

            Section("Calendars") {
                if calendars.isEmpty {
                    ContentUnavailableView(
                        "No calendars available",
                        systemImage: "calendar.badge.minus",
                        description: Text("Refresh or reconnect your calendar source in Settings.")
                    )
                }
                ForEach(calendars) { calendar in
                    HStack(spacing: 10) {
                        NavigationLink {
                            CalendarColorEditor(calendar: calendar, provider: provider) {
                                synchronizeCalendarTaskGroups()
                            }
                        } label: {
                            HStack(spacing: 11) {
                                Circle()
                                    .fill(Color(hex: calendar.colorHex))
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(TrackieTheme.border))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(calendar.name)
                                        .foregroundStyle(.primary)
                                    Text(calendar.colorHex)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(TrackieTheme.secondary)
                                }
                            }
                        }
                        Button {
                            if draftIDs.contains(calendar.id) {
                                draftIDs.remove(calendar.id)
                            } else {
                                draftIDs.insert(calendar.id)
                            }
                        } label: {
                            Image(systemName: draftIDs.contains(calendar.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(draftIDs.contains(calendar.id) ? TrackieTheme.primary : TrackieTheme.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(draftIDs.contains(calendar.id) ? "Exclude \(calendar.name)" : "Include \(calendar.name)")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(TrackieTheme.background)
        .navigationTitle("Included Calendars")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(savedConfirmation ? "Saved" : "Save") { saveSelection() }
                    .fontWeight(.semibold)
                    .disabled(draftIDs == savedIDs)
            }
        }
        .task {
            preferences.register(rawCalendars, for: provider)
            draftIDs = savedIDs
        }
    }

    private func saveSelection() {
        preferences.saveIncludedIDs(draftIDs, for: provider)
        switch provider {
        case .google: google.applyPermanentSelection(preferences)
        case .apple: apple.applyPermanentSelection(preferences)
        case .none: break
        }
        synchronizeCalendarTaskGroups()
        savedConfirmation = true
    }

    private func synchronizeCalendarTaskGroups() {
        let refreshed = preferences.resolvedCalendars(rawCalendars, for: provider)
        let includedIDs = preferences.includedIDs(for: provider, available: refreshed)
        let included = refreshed.filter { includedIDs.contains($0.id) }
        let activeKeys = Set(included.map { "\(provider.rawValue):\($0.id)" })

        for calendar in included {
            let key = "\(provider.rawValue):\(calendar.id)"
            let legacyTag = tags.first { $0.sourceCalendarID == key }
            let group: TaskFolder
            if let existing = taskGroups.first(where: { $0.sourceCalendarID == key }) {
                group = existing
            } else {
                group = TaskFolder(
                    cloudID: legacyTag?.cloudID ?? UUID().uuidString,
                    name: calendar.name,
                    colorHex: calendar.colorHex,
                    sourceCalendarID: key,
                    isCalendarGenerated: true
                )
                context.insert(group)
            }

            group.name = calendar.name
            group.colorHex = calendar.colorHex
            group.sourceCalendarID = key
            group.isCalendarGenerated = true
            group.isActive = true
            group.updatedAt = .now

            if let legacyTag {
                legacyTag.isActive = false
                legacyTag.updatedAt = .now
                Task { await sync.save(legacyTag) }
            }

            for task in tasks {
                let currentGroup = taskGroups.first { $0.cloudID == task.folderCloudID }
                let usesLegacyTag = legacyTag.map {
                    task.tagCloudID == $0.cloudID || task.tagCloudIDs.contains($0.cloudID)
                } ?? false
                if usesLegacyTag && (task.folderCloudID == nil || currentGroup?.name.caseInsensitiveCompare("Inbox") == .orderedSame) {
                    task.folderCloudID = group.cloudID
                    task.listName = group.name
                }
                if task.folderCloudID == group.cloudID {
                    task.listName = group.name
                    if task.colorMode == .taskFolder || task.colorMode == .calendarTag {
                        task.colorMode = .taskFolder
                        task.colorSourceID = group.cloudID
                        task.colorHex = group.colorHex
                    }
                    task.markChanged()
                    Task { await sync.save(task) }
                }
            }
            Task { await sync.save(group) }
        }

        for group in taskGroups where group.isCalendarGenerated && group.isActive
            && !activeKeys.contains(group.sourceCalendarID ?? "") {
            group.isActive = false
            group.updatedAt = .now
            Task { await sync.save(group) }
        }
        try? context.save()
    }
}

private struct CalendarColorEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CalendarPreferencesStore.self) private var preferences

    let calendar: TrackieCalendarDescriptor
    let provider: CalendarProvider
    let onSave: () -> Void
    @State private var colorHex: String

    init(
        calendar: TrackieCalendarDescriptor,
        provider: CalendarProvider,
        onSave: @escaping () -> Void
    ) {
        self.calendar = calendar
        self.provider = provider
        self.onSave = onSave
        _colorHex = State(initialValue: calendar.colorHex)
    }

    private var originalHex: String {
        TrackieColorPalette.normalize(
            calendar.originalColorHex ?? TrackieColorPalette.defaultHex(for: calendar.id)
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                TrackieCard(padding: 0) {
                    HStack(spacing: 14) {
                        Image(systemName: "calendar")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Color(hex: colorHex).accessibleForeground)
                            .frame(width: 58, height: 58)
                            .background(Color(hex: colorHex), in: RoundedRectangle(cornerRadius: 16))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(calendar.name).font(.title3.weight(.bold))
                            Text("Calendar display color")
                                .font(.caption)
                                .foregroundStyle(TrackieTheme.secondary)
                        }
                        Spacer()
                    }
                    .padding(18)
                    .background(Color(hex: colorHex).opacity(0.10))
                }
                TrackieCard {
                    TrackieColorPicker(
                        selectedHex: $colorHex,
                        defaultHex: originalHex,
                        restoreTitle: "Restore imported calendar color"
                    )
                }
            }
            .padding()
        }
        .background(TrackieTheme.background)
        .navigationTitle("Calendar Color")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let normalized = TrackieColorPalette.normalize(colorHex)
                    preferences.saveCalendarColor(
                        normalized == originalHex ? nil : normalized,
                        provider: provider,
                        id: calendar.id
                    )
                    onSave()
                    dismiss()
                }
                .fontWeight(.semibold)
            }
        }
    }
}

private struct CalendarGroupEditor: View {
    @Environment(\.dismiss) private var dismiss
    let original: CalendarGroupDefinition?
    let calendars: [TrackieCalendarDescriptor]
    let onSave: (CalendarGroupDefinition) -> Void

    @State private var name: String
    @State private var selectedIDs: Set<String>
    @State private var colorHex: String

    init(
        group: CalendarGroupDefinition?,
        calendars: [TrackieCalendarDescriptor],
        onSave: @escaping (CalendarGroupDefinition) -> Void
    ) {
        original = group
        self.calendars = calendars
        self.onSave = onSave
        _name = State(initialValue: group?.name ?? "")
        _selectedIDs = State(initialValue: group?.calendarIDs.intersection(Set(calendars.map(\.id))) ?? [])
        _colorHex = State(initialValue: group?.colorHex ?? TrackieColorPalette.defaultHex(for: group?.id ?? "new-calendar-group"))
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Group name") {
                    TextField("Productivity", text: $name)
                }
                Section("Included calendars") {
                    ForEach(calendars) { calendar in
                        Button {
                            if selectedIDs.contains(calendar.id) {
                                selectedIDs.remove(calendar.id)
                            } else {
                                selectedIDs.insert(calendar.id)
                            }
                        } label: {
                            HStack {
                                Circle().fill(Color(hex: calendar.colorHex)).frame(width: 11, height: 11)
                                Text(calendar.name).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: selectedIDs.contains(calendar.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedIDs.contains(calendar.id) ? TrackieTheme.primary : TrackieTheme.tertiary)
                            }
                        }
                    }
                }
                Section("Display color") {
                    TrackieColorPicker(
                        selectedHex: $colorHex,
                        defaultHex: TrackieColorPalette.defaultHex(for: original?.id ?? "new-calendar-group"),
                        restoreTitle: "Restore group default"
                    )
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle(original == nil ? "New Group" : "Edit Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(
                            CalendarGroupDefinition(
                                id: original?.id ?? UUID().uuidString,
                                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                calendarIDs: selectedIDs,
                                colorHex: colorHex
                            )
                        )
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct HabitCategoryEditor: View {
    @Environment(\.dismiss) private var dismiss

    let category: HabitCategory?
    let onSave: (String, String) -> Void

    @State private var name: String
    @State private var colorHex: String

    init(category: HabitCategory?, onSave: @escaping (String, String) -> Void) {
        self.category = category
        self.onSave = onSave
        _name = State(initialValue: category?.name ?? "")
        _colorHex = State(initialValue: category?.colorHex ?? "#AF52DE")
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    TrackieCard(padding: 0) {
                        HStack(spacing: 14) {
                            Image(systemName: "square.grid.2x2.fill")
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 56, height: 56)
                                .background(
                                    TrackieTheme.badgeGradient(Color(hex: colorHex)),
                                    in: RoundedRectangle(cornerRadius: 16)
                                )
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Category name")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color(hex: colorHex))
                                TextField("Health", text: $name)
                                    .font(.title3.weight(.bold))
                            }
                            Spacer()
                        }
                        .padding(18)
                        .background(
                            LinearGradient(
                                colors: [Color(hex: colorHex).opacity(0.16), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }

                    TrackieCard {
                        TrackieColorPicker(
                            selectedHex: $colorHex,
                            defaultHex: category.map { TrackieColorPalette.defaultHex(for: $0.cloudID) } ?? "#AF52DE",
                            restoreTitle: "Restore category default"
                        )
                    }

                    Button {
                        onSave(trimmedName, colorHex)
                        dismiss()
                    } label: {
                        Label(category == nil ? "Create Category" : "Save Category", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .foregroundStyle(.white)
                            .background(
                                TrackieTheme.badgeGradient(Color(hex: colorHex)),
                                in: RoundedRectangle(cornerRadius: 16)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(trimmedName.isEmpty)
                    .opacity(trimmedName.isEmpty ? 0.45 : 1)
                }
                .padding()
            }
            .background(TrackieTheme.background)
            .navigationTitle(category == nil ? "New Category" : "Edit Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
