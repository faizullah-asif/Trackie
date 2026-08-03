import SwiftData
import SwiftUI

private enum TaskSortMode: String, CaseIterable, Identifiable {
    case priority
    case dueDate
    case newest

    var id: String { rawValue }
    var title: String {
        switch self {
        case .priority: "Priority"
        case .dueDate: "Due date"
        case .newest: "Newest"
        }
    }
    var icon: String {
        switch self {
        case .priority: "exclamationmark.arrow.triangle.2.circlepath"
        case .dueDate: "calendar"
        case .newest: "clock.arrow.circlepath"
        }
    }
}

private struct PendingTaskDeletion: Equatable {
    let id: String
    let title: String
}

struct TasksView: View {
    @Environment(\.modelContext) private var context
    @Environment(TrackieSyncService.self) private var sync
    @Query(sort: \TaskItem.createdAt, order: .reverse) private var tasks: [TaskItem]
    @Query(sort: \TaskFolder.name) private var folders: [TaskFolder]
    @Query(sort: \TaskTag.name) private var legacyTags: [TaskTag]

    @State private var selectedFolderID: String?
    @State private var selectedPriority: TaskPriority?
    @State private var sortMode: TaskSortMode = .priority
    @State private var showingNewTask = false
    @State private var showingFolders = false
    @State private var pendingDeletion: PendingTaskDeletion?
    @State private var deleteCommitTask: Task<Void, Never>?

    private var activeGroups: [TaskFolder] {
        folders.filter { $0.isActive || $0.cloudID == selectedFolderID }
    }
    private var selectedFolder: TaskFolder? {
        folders.first { $0.cloudID == selectedFolderID }
    }

    private var visibleTasks: [TaskItem] {
        let filtered = tasks.filter { task in
            guard task.cloudID != pendingDeletion?.id else { return false }
            let folderMatches = selectedFolderID == nil || task.folderCloudID == selectedFolderID
            let priorityMatches = selectedPriority == nil || task.priority == selectedPriority
            return folderMatches && priorityMatches
        }
        return filtered.sorted(by: taskSort)
    }

    private var openTasks: [TaskItem] { visibleTasks.filter { !$0.isCompleted } }
    private var completedTasks: [TaskItem] { visibleTasks.filter(\.isCompleted) }
    private var estimated: Double { openTasks.reduce(0) { $0 + $1.estimatedHours } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: TrackieTheme.Metrics.sectionSpacing) {
                    taskListContent
                }
                .padding()
                .padding(.bottom, 34)
            }
            .background(TrackieTheme.background)
            .navigationTitle("Tasks")
            .toolbar { tasksToolbar }
            .sheet(isPresented: $showingNewTask) {
                TaskEditor(task: nil, defaultFolderID: selectedFolderID)
            }
            .sheet(isPresented: $showingFolders) { TaskGroupManagerView() }
            .safeAreaInset(edge: .bottom, spacing: 8) {
                if let pendingDeletion {
                    undoDeleteBar(deletion: pendingDeletion)
                        .padding(.horizontal)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .task { migrateLegacyOrganization() }
            .onChange(of: legacyTags.map(\.cloudID)) { _, _ in migrateLegacyOrganization() }
            .onChange(of: folders.map(\.cloudID)) { _, ids in
                if let selectedFolderID, !ids.contains(selectedFolderID) {
                    self.selectedFolderID = nil
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var tasksToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                showingFolders = true
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Manage Task Groups")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("New task", systemImage: "plus") { showingNewTask = true }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .labelStyle(.iconOnly)
        }
    }

    @ViewBuilder
    private var taskListContent: some View {
        hero
        folderPicker
        filterBar

        if openTasks.isEmpty {
            emptyTasksCard
        } else {
            taskSection("Up Next", tasks: openTasks)
        }

        if !completedTasks.isEmpty {
            taskSection("Completed", tasks: completedTasks)
        }
    }

    private var emptyTasksCard: some View {
        TrackieCard {
            ContentUnavailableView(
                "Nothing pending",
                systemImage: "checkmark.circle.fill",
                description: Text(emptyDescription)
            )
            .frame(minHeight: 220)
        }
    }

    private var hero: some View {
        TrackieCard(padding: 0) {
            HStack(spacing: 20) {
                ProgressRing(
                    progress: visibleTasks.isEmpty ? 0 : Double(completedTasks.count) / Double(visibleTasks.count),
                    color: TrackieTheme.task,
                    value: "\(completedTasks.count)/\(visibleTasks.count)",
                    caption: "done"
                )
                .frame(width: 116, height: 116)

                VStack(alignment: .leading, spacing: 8) {
                    Text(selectedFolder?.name ?? "All Tasks")
                        .font(.system(.title2, design: .rounded, weight: .bold))
                    Label("\(openTasks.count) remaining", systemImage: "checklist")
                    Label(
                        TaskDuration.text(hours: estimated, zeroText: "No time") + " planned",
                        systemImage: "clock.fill"
                    )
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(TrackieTheme.secondary)
                Spacer(minLength: 0)
            }
            .padding(20)
            .background(
                LinearGradient(
                    colors: [TrackieTheme.blue.opacity(0.16), TrackieTheme.primary.opacity(0.07)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
    }

    private var folderPicker: some View {
        TrackieSection("Task Groups", accessory: {
            Button("Manage") { showingFolders = true }
                .font(.caption.weight(.semibold))
        }) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    folderChip(name: "All", id: nil, icon: "tray.full.fill")
                    ForEach(activeGroups) { folder in
                        folderChip(
                            name: folder.name,
                            id: folder.cloudID,
                            icon: folder.isCalendarGenerated ? "calendar" : "folder.fill",
                            color: Color(hex: folder.colorHex)
                        )
                    }
                }
            }
        }
    }

    private func folderChip(name: String, id: String?, icon: String, color: Color = TrackieTheme.blue) -> some View {
        let selected = selectedFolderID == id
        return Button {
            withAnimation(.snappy) { selectedFolderID = id }
        } label: {
            Label(name, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? .white : TrackieTheme.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(selected ? color : TrackieTheme.secondarySurface, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var filterBar: some View {
        TrackieCard {
            VStack(spacing: 12) {
                HStack {
                    Label("Filter & sort", systemImage: "line.3.horizontal.decrease")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if selectedPriority != nil {
                        Button("Clear") {
                            selectedPriority = nil
                        }
                        .font(.caption.weight(.semibold))
                    }
                }

                HStack(spacing: 10) {
                    Menu {
                        Button("All priorities") { selectedPriority = nil }
                        ForEach(TaskPriority.allCases) { priority in
                            Button { selectedPriority = priority } label: {
                                Label(priority.title, systemImage: priority.icon)
                            }
                        }
                    } label: {
                        filterLabel(
                            selectedPriority?.title ?? "Priority",
                            icon: selectedPriority?.icon ?? "exclamationmark.circle.fill",
                            active: selectedPriority != nil,
                            tint: Color(hex: selectedPriority?.colorHex ?? TaskPriority.soon.colorHex)
                        )
                    }

                    Menu {
                        ForEach(TaskSortMode.allCases) { mode in
                            Button { sortMode = mode } label: {
                                Label(mode.title, systemImage: mode.icon)
                            }
                        }
                    } label: {
                        filterLabel(sortMode.title, icon: sortMode.icon, active: true, tint: TrackieTheme.mint)
                    }
                }
            }
        }
    }

    private func filterLabel(_ title: String, icon: String, active: Bool, tint: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(active ? tint : TrackieTheme.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(active ? tint.opacity(0.12) : TrackieTheme.secondarySurface, in: Capsule())
    }

    private func taskSection(_ title: String, tasks: [TaskItem]) -> some View {
        TrackieSection(title) {
            LazyVStack(spacing: 10) {
                ForEach(tasks) { task in
                    TaskRow(task: task, groups: folders) {
                        scheduleDelete(task)
                    }
                }
            }
        }
    }

    private var emptyDescription: String {
        if selectedPriority != nil {
            return "Try clearing the priority filter or choose another task group."
        }
        return "Add a task or enjoy the clear list."
    }

    private func taskSort(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
        if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
        switch sortMode {
        case .priority:
            if lhs.priority.sortIndex != rhs.priority.sortIndex {
                return lhs.priority.sortIndex < rhs.priority.sortIndex
            }
            return (lhs.dueDate ?? .distantFuture) < (rhs.dueDate ?? .distantFuture)
        case .dueDate:
            return (lhs.dueDate ?? .distantFuture) < (rhs.dueDate ?? .distantFuture)
        case .newest:
            return lhs.createdAt > rhs.createdAt
        }
    }

    private func migrateLegacyOrganization() {
        var knownGroups = folders
        var byName: [String: TaskFolder] = [:]
        var byCalendar: [String: TaskFolder] = [:]
        for group in folders {
            byName[group.name.trackieSortKey] = group
            if let source = group.sourceCalendarID { byCalendar[source] = group }
        }
        var createdGroups: [TaskFolder] = []

        func group(named rawName: String, from tag: TaskTag? = nil) -> TaskFolder {
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Inbox" : rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if let source = tag?.sourceCalendarID, let existing = byCalendar[source] { return existing }
            if tag?.isCalendarGenerated != true, let existing = byName[name.trackieSortKey] { return existing }
            let value = TaskFolder(
                cloudID: tag?.cloudID ?? UUID().uuidString,
                name: name,
                colorHex: tag?.colorHex,
                sourceCalendarID: tag?.sourceCalendarID,
                isCalendarGenerated: tag?.isCalendarGenerated ?? false,
                isActive: tag?.isActive ?? true
            )
            context.insert(value)
            knownGroups.append(value)
            byName[name.trackieSortKey] = value
            if let source = value.sourceCalendarID { byCalendar[source] = value }
            createdGroups.append(value)
            return value
        }

        let inbox = group(named: "Inbox")
        var groupsByLegacyTagID: [String: TaskFolder] = [:]
        for tag in legacyTags {
            groupsByLegacyTagID[tag.cloudID] = group(named: tag.name, from: tag)
            if tag.isActive {
                tag.isActive = false
                tag.updatedAt = .now
                Task { await sync.save(tag) }
            }
        }

        for task in tasks {
            if task.tagCloudIDs.isEmpty,
               let legacyID = task.tag?.cloudID ?? task.tagCloudID {
                task.tagCloudIDs = [legacyID]
            }

            let existingGroup = knownGroups.first { $0.cloudID == task.folderCloudID }
            let listGroup = existingGroup ?? (task.listName.caseInsensitiveCompare("Inbox") == .orderedSame
                ? inbox
                : group(named: task.listName))
            let legacyGroup = task.tagCloudIDs.compactMap { groupsByLegacyTagID[$0] }.first
                ?? task.tagCloudID.flatMap { groupsByLegacyTagID[$0] }
            let chosenGroup = (listGroup.name.caseInsensitiveCompare("Inbox") == .orderedSame ? legacyGroup : nil)
                ?? listGroup

            let normalizedEstimate = TaskDuration.hours(
                fromMinutes: max(TaskDuration.stepMinutes, TaskDuration.minutes(fromHours: task.estimatedHours))
            )
            let normalizedActual = TaskDuration.hours(
                fromMinutes: TaskDuration.minutes(fromHours: task.actualHours)
            )

            let organizationChanged = task.folderCloudID != chosenGroup.cloudID
                || task.listName != chosenGroup.name
                || task.colorMode == .calendarTag
                || (task.colorMode == .taskFolder && task.colorSourceID != chosenGroup.cloudID)
                || task.estimatedHours != normalizedEstimate
                || task.actualHours != normalizedActual
            task.folderCloudID = chosenGroup.cloudID
            task.listName = chosenGroup.name
            task.estimatedHours = normalizedEstimate
            task.actualHours = normalizedActual
            if task.colorMode == .calendarTag || (task.colorMode == .taskFolder && task.colorSourceID != chosenGroup.cloudID) {
                task.colorMode = .taskFolder
                task.colorSourceID = chosenGroup.cloudID
                task.colorHex = chosenGroup.colorHex
            }
            if organizationChanged {
                task.markChanged()
                Task { await sync.save(task) }
            }
        }
        for group in createdGroups { Task { await sync.save(group) } }
        try? context.save()
    }

    private func scheduleDelete(_ task: TaskItem) {
        let deletion = PendingTaskDeletion(id: task.cloudID, title: task.title)
        deleteCommitTask?.cancel()
        if let previous = pendingDeletion, previous.id != deletion.id {
            commitDelete(id: previous.id)
        }
        withAnimation(.snappy) { pendingDeletion = deletion }
        deleteCommitTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            commitDelete(id: deletion.id)
        }
    }

    private func undoDelete() {
        deleteCommitTask?.cancel()
        deleteCommitTask = nil
        withAnimation(.snappy) { pendingDeletion = nil }
    }

    private func commitDelete(id: String) {
        // Remove from SwiftData first so the UI never waits for Firebase and the
        // snapshot listener cannot race this view into deleting the same model twice.
        if let task = tasks.first(where: { $0.cloudID == id }) {
            context.delete(task)
            try? context.save()
        }

        if pendingDeletion?.id == id {
            withAnimation(.snappy) { pendingDeletion = nil }
            deleteCommitTask = nil
        }

        Task { await sync.deleteTask(id: id) }
    }

    private func undoDeleteBar(deletion: PendingTaskDeletion) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "trash.fill")
                .foregroundStyle(TrackieTheme.heart)
            Text("Deleted “\(deletion.title)”")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer()
            Button("Undo", action: undoDelete)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(TrackieTheme.blue)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(TrackieTheme.border))
        .shadow(color: TrackieTheme.cardShadow, radius: 10, y: 4)
    }
}

private struct SwipeDeleteContainer<Content: View>: View {
    let onDelete: () -> Void
    @ViewBuilder let content: Content

    @State private var restingOffset: CGFloat = 0
    @GestureState private var dragTranslation: CGFloat = 0
    @State private var containerWidth: CGFloat = 320

    init(onDelete: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.onDelete = onDelete
        self.content = content()
    }

    var body: some View {
        let fullWidth = max(1, containerWidth)
        let displayedOffset = min(0, max(-fullWidth, restingOffset + dragTranslation))
        ZStack(alignment: .trailing) {
            RoundedRectangle(cornerRadius: TrackieTheme.Metrics.cardCornerRadius, style: .continuous)
                .fill(TrackieTheme.heart)
            Button(action: onDelete) {
                VStack(spacing: 4) {
                    Image(systemName: "trash.fill").font(.headline)
                    Text("Delete").font(.caption.bold())
                }
                .foregroundStyle(.white)
                .frame(width: 88)
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(.plain)

            content
                .offset(x: displayedOffset)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 16, coordinateSpace: .local)
                        .updating($dragTranslation) { value, state, _ in
                            let horizontal = abs(value.translation.width)
                            let vertical = abs(value.translation.height)
                            guard horizontal > vertical * 1.25 else { return }
                            state = value.translation.width
                        }
                        .onEnded { value in
                            let horizontal = abs(value.translation.width)
                            let vertical = abs(value.translation.height)
                            guard horizontal > vertical * 1.25 else { return }
                            let finalOffset = min(0, max(-fullWidth, restingOffset + value.translation.width))
                            let deliberateThreshold = max(170, fullWidth * 0.64)
                            if abs(finalOffset) >= deliberateThreshold {
                                withAnimation(.snappy) { restingOffset = -fullWidth }
                                onDelete()
                            } else {
                                withAnimation(.snappy) { restingOffset = finalOffset < -44 ? -88 : 0 }
                            }
                        }
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: TrackieTheme.Metrics.cardCornerRadius, style: .continuous))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            containerWidth = width
        }
    }
}

private struct TaskRow: View {
    @Environment(TrackieSyncService.self) private var sync
    @Bindable var task: TaskItem
    let groups: [TaskFolder]
    let onDelete: () -> Void
    @State private var showingEditor = false
    @State private var showingCompletion = false
    @State private var completionMinutes = TaskDuration.stepMinutes

    var body: some View {
        SwipeDeleteContainer(onDelete: onDelete) {
            TrackieCard {
                HStack(alignment: .top, spacing: 12) {
                Button {
                    toggleCompletion()
                } label: {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(task.isCompleted ? taskColor : taskColor.opacity(0.88))
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(task.title)
                            .font(.headline)
                            .strikethrough(task.isCompleted)
                            .foregroundStyle(task.isCompleted ? TrackieTheme.secondary : .primary)
                        Spacer(minLength: 8)
                        priorityBadge
                    }

                    if !task.detailsText.isEmpty {
                        Text(task.detailsText)
                            .font(.subheadline)
                            .foregroundStyle(TrackieTheme.secondary)
                            .lineLimit(2)
                    }

                    HStack(spacing: 10) {
                        if let group = groups.first(where: { $0.cloudID == task.folderCloudID }) {
                            Label(group.name, systemImage: group.isCalendarGenerated ? "calendar" : "folder.fill")
                                .foregroundStyle(Color(hex: group.colorHex))
                        }
                        Label(
                            TaskDuration.text(
                                hours: task.isCompleted && task.actualHours > 0 ? task.actualHours : task.estimatedHours
                            ),
                            systemImage: "clock"
                        )
                        if let dueDate = task.dueDate {
                            Label(dueDate.formatted(.dateTime.month(.abbreviated).day()), systemImage: "calendar")
                                .foregroundStyle(dueDate < .now && !task.isCompleted ? TrackieTheme.heart : TrackieTheme.secondary)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TrackieTheme.secondary)
                }
                }
                .contentShape(Rectangle())
                .onTapGesture { showingEditor = true }
            }
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(taskColor)
                    .frame(width: 4)
                    .padding(.vertical, 13)
            }
        }
        .sheet(isPresented: $showingEditor) {
            TaskEditor(task: task, defaultFolderID: task.folderCloudID)
        }
        .sheet(isPresented: $showingCompletion) {
            TaskCompletionSheet(
                taskTitle: task.title,
                initialMinutes: completionMinutes,
                onComplete: completeTask
            )
            .presentationDetents([.medium])
        }
        .contextMenu {
            Button(task.isCompleted ? "Mark incomplete" : "Complete") {
                toggleCompletion()
            }
            Menu("Priority") {
                ForEach(TaskPriority.allCases) { priority in
                    Button(priority.title, systemImage: priority.icon) {
                        task.priority = priority
                        Task { await sync.save(task) }
                    }
                }
            }
            Menu("Move to Task Group") {
                ForEach(groups.filter { $0.isActive || $0.cloudID == task.folderCloudID }) { group in
                    Button(group.name, systemImage: group.isCalendarGenerated ? "calendar" : "folder") {
                        task.folderCloudID = group.cloudID
                        task.listName = group.name
                        if task.colorMode == .taskFolder {
                            task.colorSourceID = group.cloudID
                            task.colorHex = group.colorHex
                        }
                        Task { await sync.save(task) }
                    }
                }
            }
            Button("Add 15 minutes", systemImage: "timer") {
                task.actualHours += 0.25
                Task { await sync.save(task) }
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                onDelete()
            }
        }
    }

    private var priorityColor: Color { Color(hex: task.priority.colorHex) }
    private var taskColor: Color { Color(hex: task.colorHex) }

    private func toggleCompletion() {
        if task.isCompleted {
            withAnimation(.snappy) { task.completedAt = nil }
            task.markChanged()
            Task { await sync.save(task) }
        } else {
            completionMinutes = TaskDuration.minutes(
                fromHours: task.estimatedHours,
                minimum: TaskDuration.stepMinutes
            )
            showingCompletion = true
        }
    }

    private func completeTask(minutes: Int) {
        task.actualHours = TaskDuration.hours(fromMinutes: minutes)
        withAnimation(.snappy) { task.completedAt = .now }
        task.markChanged()
        Task { await sync.save(task) }
    }

    private var priorityBadge: some View {
        Label(task.priority.title, systemImage: task.priority.icon)
            .font(.caption2.weight(.bold))
            .foregroundStyle(priorityColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(priorityColor.opacity(0.11), in: Capsule())
    }
}

private struct TaskCompletionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let taskTitle: String
    let onComplete: (Int) -> Void
    @State private var minutes: Int

    init(taskTitle: String, initialMinutes: Int, onComplete: @escaping (Int) -> Void) {
        self.taskTitle = taskTitle
        self.onComplete = onComplete
        _minutes = State(initialValue: max(TaskDuration.stepMinutes, initialMinutes))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                TrackieCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("How long did it take?", systemImage: "timer")
                            .font(.headline)
                            .foregroundStyle(TrackieTheme.task)
                        Text(taskTitle)
                            .font(.system(.title3, design: .rounded, weight: .bold))
                        Stepper(value: $minutes, in: TaskDuration.stepMinutes...TaskDuration.maximumMinutes, step: TaskDuration.stepMinutes) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Actual time").font(.caption).foregroundStyle(TrackieTheme.secondary)
                                Text(TaskDuration.text(minutes: minutes))
                                    .font(.system(.title2, design: .rounded, weight: .bold))
                            }
                        }
                    }
                }
                Spacer()
                Button {
                    onComplete(minutes)
                    dismiss()
                } label: {
                    Label("Complete Task", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
            .background(TrackieTheme.background)
            .navigationTitle("Complete Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

struct TaskEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(TrackieSyncService.self) private var sync
    @Query(sort: \TaskFolder.name) private var folders: [TaskFolder]

    let task: TaskItem?
    let defaultFolderID: String?

    @State private var title: String
    @State private var details: String
    @State private var estimateMinutes: Int
    @State private var actualMinutes: Int
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var selectedFolderID: String?
    @State private var priority: TaskPriority
    @State private var colorHex: String
    @State private var colorMode: TrackieColorSource
    @State private var colorSourceID: String?

    init(task: TaskItem?, defaultFolderID: String?) {
        self.task = task
        self.defaultFolderID = defaultFolderID
        _title = State(initialValue: task?.title ?? "")
        _details = State(initialValue: task?.detailsText ?? "")
        _estimateMinutes = State(
            initialValue: TaskDuration.minutes(
                fromHours: task?.estimatedHours ?? TaskDuration.hours(fromMinutes: TaskDuration.stepMinutes),
                minimum: TaskDuration.stepMinutes
            )
        )
        _actualMinutes = State(
            initialValue: TaskDuration.minutes(fromHours: task?.actualHours ?? 0)
        )
        _hasDueDate = State(initialValue: task?.dueDate != nil)
        _dueDate = State(initialValue: task?.dueDate ?? .now)
        _selectedFolderID = State(initialValue: task?.folderCloudID ?? defaultFolderID)
        _priority = State(initialValue: task?.priority ?? .whenever)
        _colorHex = State(initialValue: task?.colorHex ?? "#007AFF")
        let initialColorMode: TrackieColorSource = task?.colorMode == .calendarTag
            ? .taskFolder
            : task?.colorMode ?? .defaultColor
        _colorMode = State(initialValue: initialColorMode)
        _colorSourceID = State(
            initialValue: initialColorMode == .taskFolder
                ? task?.folderCloudID ?? defaultFolderID
                : task?.colorSourceID
        )
    }

    private var availableGroups: [TaskFolder] {
        folders.filter { $0.isActive || $0.cloudID == selectedFolderID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Task") {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color(hex: colorHex))
                            .frame(width: 38, height: 38)
                            .overlay {
                                Image(systemName: "checkmark")
                                    .font(.caption.bold())
                                    .foregroundStyle(Color(hex: colorHex).accessibleForeground)
                            }
                        TextField("Name", text: $title)
                    }
                    TextField("Description", text: $details, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section("Task Color") {
                    colorModeRow(.defaultColor, title: "Trackie default", detail: "A stable color for this task")
                    colorModeRow(.taskFolder, title: "Task Group", detail: "Follow the selected task group’s color")
                        .disabled(selectedFolder == nil)
                    colorModeRow(.custom, title: "Custom", detail: "Choose any preset or color-wheel value")

                    if colorMode == .taskFolder, let selectedFolder {
                        Label(
                            "Inherits \(selectedFolder.name)",
                            systemImage: selectedFolder.isCalendarGenerated ? "calendar" : "folder.fill"
                        )
                            .foregroundStyle(Color(hex: selectedFolder.colorHex))
                    } else if colorMode == .custom {
                        TrackieColorPicker(
                            selectedHex: $colorHex,
                            defaultHex: defaultTaskColorHex,
                            restoreTitle: "Restore task default"
                        )
                        .padding(.vertical, 6)
                    }
                }

                Section("Priority") {
                    ForEach(TaskPriority.allCases) { value in
                        Button {
                            priority = value
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: value.icon)
                                    .foregroundStyle(Color(hex: value.colorHex))
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(value.title).foregroundStyle(.primary)
                                    Text(value.detail)
                                        .font(.caption2)
                                        .foregroundStyle(TrackieTheme.secondary)
                                }
                                Spacer()
                                Image(systemName: priority == value ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(priority == value ? Color(hex: value.colorHex) : TrackieTheme.tertiary)
                            }
                        }
                    }
                }

                Section("Task Group") {
                    Picker("Task Group", selection: $selectedFolderID) {
                        ForEach(availableGroups) { group in
                            Label(
                                group.name,
                                systemImage: group.isCalendarGenerated ? "calendar" : "folder.fill"
                            )
                            .tag(Optional(group.cloudID))
                        }
                    }
                    if let selectedFolder {
                        Text(
                            selectedFolder.isCalendarGenerated
                                ? "This group stays synchronized with its included calendar."
                                : "Custom groups organize tasks independently of calendars."
                        )
                        .font(.caption)
                        .foregroundStyle(TrackieTheme.secondary)
                    }
                }

                Section("Time") {
                    Stepper(value: $estimateMinutes, in: TaskDuration.stepMinutes...TaskDuration.maximumMinutes, step: TaskDuration.stepMinutes) {
                        durationLabel(title: "Estimated time", minutes: estimateMinutes)
                    }
                    Stepper(value: $actualMinutes, in: 0...TaskDuration.maximumMinutes, step: TaskDuration.stepMinutes) {
                        durationLabel(title: "Actual time", minutes: actualMinutes)
                    }
                    Toggle("Due date", isOn: $hasDueDate)
                    if hasDueDate { DatePicker("Due", selection: $dueDate) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TrackieTheme.background)
            .navigationTitle(task == nil ? "New Task" : "Edit Task")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: folders.filter(\.isActive).map(\.cloudID), initial: true) { _, ids in
                if selectedFolderID == nil || !ids.contains(selectedFolderID!) {
                    selectedFolderID = folders.first {
                        $0.isActive && $0.name.caseInsensitiveCompare("Inbox") == .orderedSame
                    }?.cloudID ?? folders.first(where: \.isActive)?.cloudID
                }
                refreshInheritedTaskColor()
            }
            .onChange(of: selectedFolderID) { _, _ in refreshInheritedTaskColor() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var selectedFolder: TaskFolder? {
        folders.first { $0.cloudID == selectedFolderID }
    }

    private var defaultTaskColorHex: String {
        task.map { TrackieColorPalette.defaultHex(for: $0.cloudID) } ?? "#007AFF"
    }

    private func colorModeRow(_ source: TrackieColorSource, title: String, detail: String) -> some View {
        Button {
            colorMode = source
            switch source {
            case .defaultColor:
                colorSourceID = nil
                colorHex = defaultTaskColorHex
            case .calendarTag:
                colorMode = .taskFolder
                colorSourceID = selectedFolderID
                refreshInheritedTaskColor()
            case .taskFolder:
                colorSourceID = selectedFolderID
                refreshInheritedTaskColor()
            case .custom:
                colorSourceID = nil
            case .habitCategory:
                break
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: source.icon)
                    .foregroundStyle(Color(hex: colorHex))
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.caption2).foregroundStyle(TrackieTheme.secondary)
                }
                Spacer()
                Image(systemName: colorMode == source ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(colorMode == source ? Color(hex: colorHex) : TrackieTheme.tertiary)
            }
        }
    }

    private func refreshInheritedTaskColor() {
        switch colorMode {
        case .defaultColor:
            colorHex = defaultTaskColorHex
        case .calendarTag:
            colorMode = .taskFolder
            colorSourceID = selectedFolder?.cloudID
            colorHex = selectedFolder?.colorHex ?? defaultTaskColorHex
        case .taskFolder:
            colorSourceID = selectedFolder?.cloudID
            colorHex = selectedFolder?.colorHex ?? defaultTaskColorHex
        case .custom, .habitCategory:
            break
        }
    }

    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedFolder = folders.first { $0.cloudID == selectedFolderID }
        let value = task ?? TaskItem(title: cleanTitle)
        if task == nil { context.insert(value) }
        value.title = cleanTitle
        value.detailsText = details
        value.estimatedHours = TaskDuration.hours(fromMinutes: estimateMinutes)
        value.actualHours = TaskDuration.hours(fromMinutes: actualMinutes)
        value.dueDate = hasDueDate ? dueDate : nil
        value.folderCloudID = selectedFolderID
        value.listName = selectedFolder?.name ?? "Inbox"
        value.priority = priority
        value.colorMode = colorMode == .calendarTag ? .taskFolder : colorMode
        value.colorSourceID = colorSourceID
        switch value.colorMode {
        case .defaultColor:
            value.colorHex = TrackieColorPalette.defaultHex(for: value.cloudID)
            value.colorSourceID = nil
        case .calendarTag:
            value.colorMode = .taskFolder
            value.colorSourceID = selectedFolder?.cloudID
            value.colorHex = selectedFolder?.colorHex ?? defaultTaskColorHex
        case .taskFolder:
            value.colorSourceID = selectedFolder?.cloudID
            value.colorHex = selectedFolder?.colorHex ?? defaultTaskColorHex
        case .custom:
            value.colorHex = TrackieColorPalette.normalize(colorHex, fallback: defaultTaskColorHex)
            value.colorSourceID = nil
        case .habitCategory:
            value.colorMode = .custom
            value.colorHex = TrackieColorPalette.normalize(colorHex, fallback: defaultTaskColorHex)
            value.colorSourceID = nil
        }
        value.markChanged()
        try? context.save()
        Task { await sync.save(value) }
        dismiss()
    }

    @ViewBuilder
    private func durationLabel(title: String, minutes: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(TaskDuration.text(minutes: minutes))
                .foregroundStyle(TrackieTheme.secondary)
        }
    }
}

private struct TaskGroupManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(TrackieSyncService.self) private var sync
    @Query(sort: \TaskFolder.name) private var folders: [TaskFolder]
    @Query private var tasks: [TaskItem]
    @State private var name = ""
    @State private var newColorHex = TrackieColorPalette.presets.first?.hex ?? "#2FCF89"
    @State private var renamingGroup: TaskFolder?
    @State private var renameText = ""
    @State private var editingGroup: TaskFolder?
    @State private var pendingDeleteGroup: TaskFolder?

    private var activeCalendarGroups: [TaskFolder] {
        folders.filter { $0.isActive && $0.isCalendarGenerated }
    }

    private var customGroups: [TaskFolder] {
        folders.filter { $0.isActive && !$0.isCalendarGenerated }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("New Task Group") {
                    HStack {
                        TextField("Group name", text: $name)
                        Button("Add", systemImage: "plus") { createGroup() }
                            .labelStyle(.iconOnly)
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    TrackieColorPicker(
                        selectedHex: $newColorHex,
                        defaultHex: TrackieColorPalette.presets.first?.hex ?? "#2FCF89",
                        restoreTitle: "Restore group default"
                    )
                }

                Section("Custom Task Groups") {
                    ForEach(customGroups) { group in
                        taskGroupRow(group, editable: true)
                    }
                }

                Section("Included Calendar Groups") {
                    if activeCalendarGroups.isEmpty {
                        Text("Included calendars will appear here automatically.")
                            .foregroundStyle(TrackieTheme.secondary)
                    }
                    ForEach(activeCalendarGroups) { group in
                        taskGroupRow(group, editable: false)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TrackieTheme.background)
            .navigationTitle("Task Groups")
            .toolbar { Button("Done") { dismiss() } }
            .sheet(item: $editingGroup) { group in
                TaskGroupColorEditor(group: group)
            }
            .alert("Rename Task Group", isPresented: Binding(
                get: { renamingGroup != nil },
                set: { if !$0 { renamingGroup = nil } }
            )) {
                TextField("Group name", text: $renameText)
                Button("Cancel", role: .cancel) { renamingGroup = nil }
                Button("Save") { renameGroup() }
            }
            .confirmationDialog(
                "Delete \(pendingDeleteGroup?.name ?? "Task Group")?",
                isPresented: Binding(
                    get: { pendingDeleteGroup != nil },
                    set: { if !$0 { pendingDeleteGroup = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Move Tasks to Inbox and Delete Group") {
                    if let group = pendingDeleteGroup { deleteGroup(group, deletingTasks: false) }
                }
                Button("Delete Group and Its Tasks", role: .destructive) {
                    if let group = pendingDeleteGroup { deleteGroup(group, deletingTasks: true) }
                }
                Button("Cancel", role: .cancel) { pendingDeleteGroup = nil }
            } message: {
                Text("Choose what should happen to tasks currently assigned to this group.")
            }
        }
    }

    private func taskGroupRow(_ group: TaskFolder, editable: Bool) -> some View {
        HStack {
            Label(group.name, systemImage: group.isCalendarGenerated ? "calendar" : "folder.fill")
                .foregroundStyle(Color(hex: group.colorHex))
            Spacer()
            Text("\(tasks.filter { $0.folderCloudID == group.cloudID }.count)")
                .font(.caption)
                .foregroundStyle(TrackieTheme.secondary)
        }
        .contextMenu {
            if editable {
                Button("Change color", systemImage: "paintpalette") {
                    editingGroup = group
                }
                Button("Rename", systemImage: "pencil") {
                    renamingGroup = group
                    renameText = group.name
                }
                if group.name.caseInsensitiveCompare("Inbox") != .orderedSame {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        pendingDeleteGroup = group
                    }
                }
            }
        }
    }

    private func createGroup() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !folders.contains(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) else {
            name = ""
            return
        }
        let group = TaskFolder(name: clean, colorHex: newColorHex)
        context.insert(group)
        try? context.save()
        Task { await sync.save(group) }
        name = ""
        newColorHex = TrackieColorPalette.defaultHex(for: UUID().uuidString)
    }

    private func renameGroup() {
        guard let group = renamingGroup, !group.isCalendarGenerated else { return }
        let clean = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        group.name = clean
        group.updatedAt = .now
        for task in tasks where task.folderCloudID == group.cloudID {
            task.listName = clean
            Task { await sync.save(task) }
        }
        try? context.save()
        Task { await sync.save(group) }
        renamingGroup = nil
    }

    private func deleteGroup(_ group: TaskFolder, deletingTasks: Bool) {
        guard !group.isCalendarGenerated,
              group.name.caseInsensitiveCompare("Inbox") != .orderedSame else { return }
        let affectedTasks = tasks.filter { $0.folderCloudID == group.cloudID }
        let taskIDs = affectedTasks.map(\.cloudID)
        let groupID = group.cloudID
        let inbox = folders.first {
            $0.isActive && $0.name.caseInsensitiveCompare("Inbox") == .orderedSame
        }

        if deletingTasks {
            for task in affectedTasks { context.delete(task) }
        } else {
            for task in affectedTasks {
                task.folderCloudID = inbox?.cloudID
                task.listName = inbox?.name ?? "Inbox"
                if task.colorMode == .taskFolder {
                    task.colorSourceID = inbox?.cloudID
                    task.colorHex = inbox?.colorHex ?? TrackieColorPalette.defaultHex(for: task.cloudID)
                }
                task.markChanged()
            }
        }
        context.delete(group)
        try? context.save()
        pendingDeleteGroup = nil

        Task {
            if deletingTasks {
                for id in taskIDs { await sync.deleteTask(id: id) }
            } else {
                for task in affectedTasks { await sync.save(task) }
            }
            await sync.deleteTaskGroup(id: groupID)
        }
    }
}

private struct TaskGroupColorEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(TrackieSyncService.self) private var sync
    @Query private var tasks: [TaskItem]

    let group: TaskFolder
    @State private var selectedHex: String

    init(group: TaskFolder) {
        self.group = group
        _selectedHex = State(initialValue: group.colorHex)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Task Group Color") {
                    TrackieColorPicker(
                        selectedHex: $selectedHex,
                        defaultHex: TrackieColorPalette.defaultHex(for: group.cloudID),
                        restoreTitle: "Restore group default"
                    )
                }
            }
            .scrollContentBackground(.hidden)
            .background(TrackieTheme.background)
            .navigationTitle(group.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
    }

    private func save() {
        let resolved = TrackieColorPalette.normalize(selectedHex, fallback: group.colorHex)
        group.colorHex = resolved
        group.updatedAt = .now
        for task in tasks where task.colorMode == .taskFolder && task.colorSourceID == group.cloudID {
            task.colorHex = resolved
            Task { await sync.save(task) }
        }
        try? context.save()
        Task { await sync.save(group) }
        dismiss()
    }
}
