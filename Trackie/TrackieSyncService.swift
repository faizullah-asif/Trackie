import FirebaseFirestore
import Foundation
import SwiftData

@MainActor
@Observable
final class TrackieSyncService {
    enum State: Equatable {
        case idle
        case syncing
        case synced
        case failed(String)
    }

    private enum CollectionName: String, CaseIterable {
        case tags
        case folders
        case tasks
        case habitCategories
        case habits
    }

    private(set) var state: State = .idle
    private(set) var lastSyncedAt: Date?

    private let database = Firestore.firestore()
    private var userID: String?
    private weak var context: ModelContext?
    private var listeners: [ListenerRegistration] = []
    private var isApplyingRemoteChanges = false

    func start(userID: String, context: ModelContext) async {
        if self.userID == userID, !listeners.isEmpty {
            return
        }

        stop()
        self.userID = userID
        self.context = context
        state = .syncing

        do {
            try await reconcileInitialData()
            attachListeners()
            lastSyncedAt = .now
            state = .synced
        } catch {
            state = .failed(Self.friendlyMessage(for: error))
        }
    }

    func retry() async {
        guard let userID, let context else { return }
        self.userID = nil
        await start(userID: userID, context: context)
    }

    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
        userID = nil
        context = nil
        state = .idle
    }

    func stopAndClearLocalData() {
        let context = context
        stop()
        Task { await HabitReminderScheduler.shared.removeAllTrackieHabitReminders() }
        guard let context else { return }
        Self.clearLocalData(in: context)
    }

    func save(_ tag: TaskTag) async {
        guard !isApplyingRemoteChanges else { return }
        tag.updatedAt = .now
        await write(
            collection: .tags,
            id: tag.cloudID,
            data: Self.data(for: tag)
        )
    }

    func save(_ task: TaskItem) async {
        guard !isApplyingRemoteChanges else { return }
        task.markChanged()
        await write(
            collection: .tasks,
            id: task.cloudID,
            data: Self.data(for: task)
        )
    }

    func save(_ folder: TaskFolder) async {
        guard !isApplyingRemoteChanges else { return }
        folder.updatedAt = .now
        await write(
            collection: .folders,
            id: folder.cloudID,
            data: Self.data(for: folder)
        )
    }

    func save(_ habit: Habit) async {
        guard !isApplyingRemoteChanges else { return }
        habit.markChanged()
        await write(
            collection: .habits,
            id: habit.cloudID,
            data: Self.data(for: habit)
        )
    }

    func save(_ category: HabitCategory) async {
        guard !isApplyingRemoteChanges else { return }
        category.updatedAt = .now
        await write(
            collection: .habitCategories,
            id: category.cloudID,
            data: Self.data(for: category)
        )
    }

    func delete(_ tag: TaskTag) async {
        await markDeleted(collection: .tags, id: tag.cloudID)
    }

    func delete(_ task: TaskItem) async {
        await deleteTask(id: task.cloudID)
    }

    func deleteTask(id: String) async {
        await markDeleted(collection: .tasks, id: id)
    }

    func delete(_ folder: TaskFolder) async {
        await deleteTaskGroup(id: folder.cloudID)
    }

    func deleteTaskGroup(id: String) async {
        await markDeleted(collection: .folders, id: id)
    }

    func delete(_ habit: Habit) async {
        await HabitReminderScheduler.shared.remove(for: habit.cloudID)
        await markDeleted(collection: .habits, id: habit.cloudID)
    }

    func delete(_ category: HabitCategory) async {
        await markDeleted(collection: .habitCategories, id: category.cloudID)
    }

    func deleteAllCloudData() async throws {
        guard let userID else { return }
        for collection in CollectionName.allCases {
            let snapshot = try await database
                .collection("users")
                .document(userID)
                .collection(collection.rawValue)
                .getDocuments()
            for document in snapshot.documents {
                try await document.reference.delete()
            }
        }
    }

    private func write(collection: CollectionName, id: String, data: [String: Any]) async {
        guard let reference = document(collection: collection, id: id) else { return }
        do {
            try await reference.setData(data)
            lastSyncedAt = .now
            state = .synced
        } catch {
            state = .failed(Self.friendlyMessage(for: error))
        }
    }

    private func markDeleted(collection: CollectionName, id: String) async {
        await write(
            collection: collection,
            id: id,
            data: [
                "updatedAt": Date.now,
                "deletedAt": Date.now
            ]
        )
    }

    private func document(collection: CollectionName, id: String) -> DocumentReference? {
        guard let userID else { return nil }
        return database
            .collection("users")
            .document(userID)
            .collection(collection.rawValue)
            .document(id)
    }

    private func collection(_ name: CollectionName) -> CollectionReference? {
        guard let userID else { return nil }
        return database
            .collection("users")
            .document(userID)
            .collection(name.rawValue)
    }

    private func reconcileInitialData() async throws {
        guard let context else { return }

        let tagSnapshot = try await collection(.tags)?.getDocuments()
        let folderSnapshot = try await collection(.folders)?.getDocuments()
        let taskSnapshot = try await collection(.tasks)?.getDocuments()
        let categorySnapshot = try await collection(.habitCategories)?.getDocuments()
        let habitSnapshot = try await collection(.habits)?.getDocuments()

        let remoteTags = tagSnapshot?.documents ?? []
        let remoteFolders = folderSnapshot?.documents ?? []
        let remoteTasks = taskSnapshot?.documents ?? []
        let remoteCategories = categorySnapshot?.documents ?? []
        let remoteHabits = habitSnapshot?.documents ?? []

        let localTags = try context.fetch(FetchDescriptor<TaskTag>())
        let localFolders = try context.fetch(FetchDescriptor<TaskFolder>())
        let localTasks = try context.fetch(FetchDescriptor<TaskItem>())
        let localCategories = try context.fetch(FetchDescriptor<HabitCategory>())
        let localHabits = try context.fetch(FetchDescriptor<Habit>())

        isApplyingRemoteChanges = true
        defer { isApplyingRemoteChanges = false }

        try await reconcile(
            local: localTags,
            remote: remoteTags,
            id: \.cloudID,
            updatedAt: \.updatedAt,
            applyRemote: { [weak self] document in self?.applyTag(document, context: context) },
            upload: { [weak self] tag in
                guard let self, let reference = self.document(collection: .tags, id: tag.cloudID) else { return }
                try await reference.setData(Self.data(for: tag))
            }
        )

        try await reconcile(
            local: localFolders,
            remote: remoteFolders,
            id: \.cloudID,
            updatedAt: \.updatedAt,
            applyRemote: { [weak self] document in self?.applyFolder(document, context: context) },
            upload: { [weak self] folder in
                guard let self,
                      let reference = self.document(collection: .folders, id: folder.cloudID)
                else { return }
                try await reference.setData(Self.data(for: folder))
            }
        )

        for task in localTasks {
            if task.tagCloudID == nil { task.tagCloudID = task.tag?.cloudID }
            if task.tagCloudIDs.isEmpty,
               let tagID = task.tag?.cloudID ?? task.tagCloudID {
                task.tagCloudIDs = [tagID]
            }
            if task.priorityRaw == "immediate" {
                task.priorityRaw = TaskPriority.today.rawValue
            } else if TaskPriority(rawValue: task.priorityRaw) == nil {
                task.priorityRaw = TaskPriority.whenever.rawValue
            }
            task.estimatedHours = TaskDuration.hours(
                fromMinutes: TaskDuration.minutes(fromHours: task.estimatedHours, minimum: TaskDuration.stepMinutes)
            )
            task.actualHours = TaskDuration.hours(
                fromMinutes: TaskDuration.minutes(fromHours: task.actualHours)
            )
            task.colorHex = TrackieColorPalette.normalize(
                task.colorHex,
                fallback: TrackieColorPalette.defaultHex(for: task.cloudID)
            )
            if TrackieColorSource(rawValue: task.colorModeRaw) == nil {
                task.colorModeRaw = TrackieColorSource.custom.rawValue
            } else if task.colorMode == .defaultColor,
                      task.colorSourceID == nil,
                      task.colorHex != TrackieColorPalette.defaultHex(for: task.cloudID) {
                // A pre-color-model task already had an intentional saved color.
                task.colorModeRaw = TrackieColorSource.custom.rawValue
            }
        }

        try await reconcile(
            local: localTasks,
            remote: remoteTasks,
            id: \.cloudID,
            updatedAt: \.updatedAt,
            applyRemote: { [weak self] document in self?.applyTask(document, context: context) },
            upload: { [weak self] task in
                guard let self, let reference = self.document(collection: .tasks, id: task.cloudID) else { return }
                try await reference.setData(Self.data(for: task))
            }
        )

        try await reconcile(
            local: localCategories,
            remote: remoteCategories,
            id: \.cloudID,
            updatedAt: \.updatedAt,
            applyRemote: { [weak self] document in self?.applyHabitCategory(document, context: context) },
            upload: { [weak self] category in
                guard let self,
                      let reference = self.document(collection: .habitCategories, id: category.cloudID)
                else { return }
                try await reference.setData(Self.data(for: category))
            }
        )

        for habit in localHabits {
            if habit.startDate == .distantPast {
                habit.startDate = Calendar.current.startOfDay(for: habit.createdAt)
            }
            if HabitTimeOfDay(rawValue: habit.timeOfDayRaw) == nil {
                habit.timeOfDayRaw = HabitTimeOfDay.anytime.rawValue
            }
            if HabitFrequency(rawValue: habit.frequencyRaw) == nil {
                habit.frequencyRaw = HabitFrequency.daily.rawValue
            }
            habit.intervalDays = max(1, habit.intervalDays)
            habit.goalDays = max(0, habit.goalDays)
            habit.colorHex = TrackieColorPalette.normalize(habit.colorHex, fallback: "#AF52DE")
            if TrackieColorSource(rawValue: habit.colorModeRaw) == nil {
                habit.colorModeRaw = TrackieColorSource.custom.rawValue
            }
            if habit.categoryCloudID == nil,
               let category = localCategories.first(where: {
                   $0.name.caseInsensitiveCompare(habit.category) == .orderedSame
               }) {
                habit.categoryCloudID = category.cloudID
            }
        }

        try await reconcile(
            local: localHabits,
            remote: remoteHabits,
            id: \.cloudID,
            updatedAt: \.updatedAt,
            applyRemote: { [weak self] document in self?.applyHabit(document, context: context) },
            upload: { [weak self] habit in
                guard let self, let reference = self.document(collection: .habits, id: habit.cloudID) else { return }
                try await reference.setData(Self.data(for: habit))
            }
        )

        try context.save()
    }

    private func reconcile<Model>(
        local: [Model],
        remote: [QueryDocumentSnapshot],
        id: KeyPath<Model, String>,
        updatedAt: KeyPath<Model, Date>,
        applyRemote: (QueryDocumentSnapshot) -> Void,
        upload: (Model) async throws -> Void
    ) async throws {
        let localByID = Dictionary(uniqueKeysWithValues: local.map { ($0[keyPath: id], $0) })
        let remoteByID = Dictionary(uniqueKeysWithValues: remote.map { ($0.documentID, $0) })

        for document in remote {
            if Self.date(document.data()["deletedAt"]) != nil {
                applyRemote(document)
                continue
            }
            if let localValue = localByID[document.documentID] {
                let remoteUpdate = Self.date(document.data()["updatedAt"]) ?? .distantPast
                if localValue[keyPath: updatedAt] > remoteUpdate {
                    try await upload(localValue)
                } else {
                    applyRemote(document)
                }
            } else {
                applyRemote(document)
            }
        }

        for localValue in local where remoteByID[localValue[keyPath: id]] == nil {
            try await upload(localValue)
        }
    }

    private func attachListeners() {
        guard let tags = collection(.tags),
              let folders = collection(.folders),
              let tasks = collection(.tasks),
              let habitCategories = collection(.habitCategories),
              let habits = collection(.habits)
        else { return }

        listeners.append(tags.addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor in
                self?.handle(snapshot: snapshot, error: error, collection: .tags)
            }
        })
        listeners.append(folders.addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor in
                self?.handle(snapshot: snapshot, error: error, collection: .folders)
            }
        })
        listeners.append(tasks.addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor in
                self?.handle(snapshot: snapshot, error: error, collection: .tasks)
            }
        })
        listeners.append(habitCategories.addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor in
                self?.handle(snapshot: snapshot, error: error, collection: .habitCategories)
            }
        })
        listeners.append(habits.addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor in
                self?.handle(snapshot: snapshot, error: error, collection: .habits)
            }
        })
    }

    private func handle(
        snapshot: QuerySnapshot?,
        error: Error?,
        collection: CollectionName
    ) {
        if let error {
            state = .failed(Self.friendlyMessage(for: error))
            return
        }
        guard let context, let changes = snapshot?.documentChanges else { return }

        isApplyingRemoteChanges = true
        defer { isApplyingRemoteChanges = false }

        for change in changes {
            let document = change.document
            switch collection {
            case .tags:
                applyTag(document, context: context)
            case .folders:
                applyFolder(document, context: context)
            case .tasks:
                applyTask(document, context: context)
            case .habitCategories:
                applyHabitCategory(document, context: context)
            case .habits:
                applyHabit(document, context: context)
            }
        }
        try? context.save()
        lastSyncedAt = .now
        state = .synced
    }

    private func applyTag(_ document: QueryDocumentSnapshot, context: ModelContext) {
        let documentID = document.documentID
        let descriptor = FetchDescriptor<TaskTag>(
            predicate: #Predicate { $0.cloudID == documentID }
        )
        let existing = try? context.fetch(descriptor).first
        let data = document.data()

        if Self.date(data["deletedAt"]) != nil {
            if let existing { context.delete(existing) }
            return
        }

        let tag = existing ?? TaskTag(
            cloudID: document.documentID,
            name: Self.string(data["name"], fallback: "Tag")
        )
        if existing == nil { context.insert(tag) }
        tag.name = Self.string(data["name"], fallback: tag.name)
        tag.colorHex = TrackieColorPalette.normalize(Self.string(data["colorHex"], fallback: "#007AFF"))
        tag.createdAt = Self.date(data["createdAt"]) ?? tag.createdAt
        tag.updatedAt = Self.date(data["updatedAt"]) ?? tag.updatedAt
        tag.sourceCalendarID = data["sourceCalendarID"] as? String
        tag.isCalendarGenerated = data["isCalendarGenerated"] as? Bool ?? false
        tag.isActive = data["isActive"] as? Bool ?? true

        if let tasks = try? context.fetch(FetchDescriptor<TaskItem>()) {
            for task in tasks where task.tagCloudID == tag.cloudID {
                task.tag = tag
            }
            for task in tasks where task.colorMode == .calendarTag && task.colorSourceID == tag.cloudID {
                task.colorHex = tag.colorHex
            }
        }
    }

    private func applyFolder(_ document: QueryDocumentSnapshot, context: ModelContext) {
        let documentID = document.documentID
        let descriptor = FetchDescriptor<TaskFolder>(
            predicate: #Predicate { $0.cloudID == documentID }
        )
        let existing = try? context.fetch(descriptor).first
        let data = document.data()

        if Self.date(data["deletedAt"]) != nil {
            if let existing { context.delete(existing) }
            return
        }

        let folder = existing ?? TaskFolder(
            cloudID: document.documentID,
            name: Self.string(data["name"], fallback: "Folder")
        )
        if existing == nil { context.insert(folder) }
        folder.name = Self.string(data["name"], fallback: folder.name)
        folder.colorHex = TrackieColorPalette.normalize(
            Self.string(data["colorHex"], fallback: folder.colorHex),
            fallback: TrackieColorPalette.defaultHex(for: folder.cloudID)
        )
        folder.createdAt = Self.date(data["createdAt"]) ?? folder.createdAt
        folder.updatedAt = Self.date(data["updatedAt"]) ?? folder.updatedAt
        folder.sourceCalendarID = data["sourceCalendarID"] as? String
        folder.isCalendarGenerated = data["isCalendarGenerated"] as? Bool ?? false
        folder.isActive = data["isActive"] as? Bool ?? true
        if let tasks = try? context.fetch(FetchDescriptor<TaskItem>()) {
            for task in tasks where task.colorMode == .taskFolder && task.colorSourceID == folder.cloudID {
                task.colorHex = folder.colorHex
            }
            for task in tasks where task.folderCloudID == folder.cloudID {
                task.listName = folder.name
            }
        }
    }

    private func applyTask(_ document: QueryDocumentSnapshot, context: ModelContext) {
        let documentID = document.documentID
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate { $0.cloudID == documentID }
        )
        let existing = try? context.fetch(descriptor).first
        let data = document.data()

        if Self.date(data["deletedAt"]) != nil {
            if let existing { context.delete(existing) }
            return
        }

        let tagIDs = data["tagIDs"] as? [String]
            ?? [data["tagID"] as? String].compactMap { $0 }
        let tagID = tagIDs.first
        let tag: TaskTag? = {
            guard let tagID else { return nil }
            let descriptor = FetchDescriptor<TaskTag>(
                predicate: #Predicate { $0.cloudID == tagID }
            )
            return try? context.fetch(descriptor).first
        }()

        let task = existing ?? TaskItem(
            cloudID: document.documentID,
            title: Self.string(data["title"], fallback: "Task"),
            tag: tag
        )
        if existing == nil { context.insert(task) }
        task.title = Self.string(data["title"], fallback: task.title)
        task.detailsText = Self.string(data["detailsText"], fallback: "")
        task.estimatedHours = TaskDuration.hours(
            fromMinutes: TaskDuration.minutes(
                fromHours: Self.double(data["estimatedHours"], fallback: 0.25),
                minimum: TaskDuration.stepMinutes
            )
        )
        task.actualHours = TaskDuration.hours(
            fromMinutes: TaskDuration.minutes(fromHours: Self.double(data["actualHours"], fallback: 0))
        )
        task.createdAt = Self.date(data["createdAt"]) ?? task.createdAt
        task.dueDate = Self.date(data["dueDate"])
        task.completedAt = Self.date(data["completedAt"])
        task.listName = Self.string(data["listName"], fallback: "Inbox")
        task.tagCloudID = tagID
        task.tag = tag
        task.tagCloudIDs = tagIDs
        task.folderCloudID = data["folderID"] as? String
        let remotePriority = Self.string(data["priority"], fallback: TaskPriority.whenever.rawValue)
        task.priorityRaw = remotePriority == "immediate"
            ? TaskPriority.today.rawValue
            : (TaskPriority(rawValue: remotePriority)?.rawValue ?? TaskPriority.whenever.rawValue)
        task.colorHex = TrackieColorPalette.normalize(
            Self.string(data["colorHex"], fallback: task.colorHex),
            fallback: TrackieColorPalette.defaultHex(for: task.cloudID)
        )
        let legacyColorMode = data["colorHex"] == nil
            ? TrackieColorSource.defaultColor.rawValue
            : TrackieColorSource.custom.rawValue
        let remoteColorMode = Self.string(data["colorMode"], fallback: legacyColorMode)
        task.colorModeRaw = TrackieColorSource(rawValue: remoteColorMode)?.rawValue ?? legacyColorMode
        task.colorSourceID = data["colorSourceID"] as? String
        task.updatedAt = Self.date(data["updatedAt"]) ?? task.updatedAt
    }

    private func applyHabitCategory(_ document: QueryDocumentSnapshot, context: ModelContext) {
        let documentID = document.documentID
        let descriptor = FetchDescriptor<HabitCategory>(
            predicate: #Predicate { $0.cloudID == documentID }
        )
        let existing = try? context.fetch(descriptor).first
        let data = document.data()

        if Self.date(data["deletedAt"]) != nil {
            if let existing { context.delete(existing) }
            return
        }

        let category = existing ?? HabitCategory(
            cloudID: document.documentID,
            name: Self.string(data["name"], fallback: "Category")
        )
        if existing == nil { context.insert(category) }
        category.name = Self.string(data["name"], fallback: category.name)
        category.colorHex = TrackieColorPalette.normalize(Self.string(data["colorHex"], fallback: "#AF52DE"))
        category.createdAt = Self.date(data["createdAt"]) ?? category.createdAt
        category.updatedAt = Self.date(data["updatedAt"]) ?? category.updatedAt
        if let habits = try? context.fetch(FetchDescriptor<Habit>()) {
            for habit in habits where habit.categoryCloudID == category.cloudID && habit.colorMode == .habitCategory {
                habit.colorHex = category.colorHex
            }
        }
    }

    private func applyHabit(_ document: QueryDocumentSnapshot, context: ModelContext) {
        let documentID = document.documentID
        let descriptor = FetchDescriptor<Habit>(
            predicate: #Predicate { $0.cloudID == documentID }
        )
        let existing = try? context.fetch(descriptor).first
        let data = document.data()

        if Self.date(data["deletedAt"]) != nil {
            if let existing {
                Task { await HabitReminderScheduler.shared.remove(for: existing.cloudID) }
                context.delete(existing)
            }
            return
        }

        let habit = existing ?? Habit(
            cloudID: document.documentID,
            name: Self.string(data["name"], fallback: "Habit")
        )
        if existing == nil { context.insert(habit) }
        habit.name = Self.string(data["name"], fallback: habit.name)
        habit.detailsText = Self.string(data["detailsText"], fallback: "")
        habit.iconName = Self.string(data["iconName"], fallback: "sparkles")
        habit.colorHex = TrackieColorPalette.normalize(Self.string(data["colorHex"], fallback: "#AF52DE"))
        let remoteColorMode = Self.string(data["colorMode"], fallback: TrackieColorSource.custom.rawValue)
        habit.colorModeRaw = TrackieColorSource(rawValue: remoteColorMode)?.rawValue
            ?? TrackieColorSource.custom.rawValue
        habit.category = Self.string(data["category"], fallback: "Personal")
        habit.targetPerWeek = Self.integer(data["targetPerWeek"], fallback: 7)
        habit.weekdayMask = Self.integer(data["weekdayMask"], fallback: 0b1111111)
        habit.createdAt = Self.date(data["createdAt"]) ?? habit.createdAt
        habit.categoryCloudID = data["categoryID"] as? String
        habit.timeOfDayRaw = Self.string(data["timeOfDay"], fallback: HabitTimeOfDay.anytime.rawValue)
        habit.frequencyRaw = Self.string(data["frequency"], fallback: HabitFrequency.daily.rawValue)
        habit.intervalDays = max(1, Self.integer(data["intervalDays"], fallback: 1))
        habit.startDate = Self.date(data["startDate"])
            ?? Calendar.current.startOfDay(for: habit.createdAt)
        habit.endDate = Self.date(data["endDate"])
        habit.goalDays = max(0, Self.integer(data["goalDays"], fallback: 0))
        habit.reminderEnabled = Self.boolean(data["reminderEnabled"], fallback: false)
        habit.reminderTime = Self.date(data["reminderTime"])
        habit.updatedAt = Self.date(data["updatedAt"]) ?? habit.updatedAt

        let remoteDates = (data["checkInDates"] as? [Any] ?? [])
            .compactMap(Self.date)
            .map { Calendar.current.startOfDay(for: $0) }
            .sorted()
        let localDates = habit.checkIns
            .map(\.date)
            .map { Calendar.current.startOfDay(for: $0) }
            .sorted()
        if remoteDates != localDates {
            for checkIn in habit.checkIns {
                context.delete(checkIn)
            }
            habit.checkIns = []
            for date in remoteDates {
                let checkIn = HabitCheckIn(date: date, habit: habit)
                context.insert(checkIn)
                habit.checkIns.append(checkIn)
            }
        }
        Task {
            _ = await HabitReminderScheduler.shared.schedule(
                habit,
                requestAuthorization: false
            )
        }
    }

    private static func data(for tag: TaskTag) -> [String: Any] {
        var data: [String: Any] = [
            "name": tag.name,
            "colorHex": tag.colorHex,
            "createdAt": tag.createdAt,
            "updatedAt": tag.updatedAt,
            "isCalendarGenerated": tag.isCalendarGenerated,
            "isActive": tag.isActive
        ]
        if let sourceCalendarID = tag.sourceCalendarID {
            data["sourceCalendarID"] = sourceCalendarID
        }
        return data
    }

    private static func data(for folder: TaskFolder) -> [String: Any] {
        var data: [String: Any] = [
            "name": folder.name,
            "colorHex": TrackieColorPalette.normalize(folder.colorHex),
            "createdAt": folder.createdAt,
            "updatedAt": folder.updatedAt,
            "isCalendarGenerated": folder.isCalendarGenerated,
            "isActive": folder.isActive
        ]
        if let sourceCalendarID = folder.sourceCalendarID {
            data["sourceCalendarID"] = sourceCalendarID
        }
        return data
    }

    private static func data(for category: HabitCategory) -> [String: Any] {
        [
            "name": category.name,
            "colorHex": category.colorHex,
            "createdAt": category.createdAt,
            "updatedAt": category.updatedAt
        ]
    }

    private static func data(for task: TaskItem) -> [String: Any] {
        var data: [String: Any] = [
            "title": task.title,
            "detailsText": task.detailsText,
            "estimatedHours": task.estimatedHours,
            "actualHours": task.actualHours,
            "createdAt": task.createdAt,
            "listName": task.listName,
            "priority": task.priorityRaw,
            "colorHex": TrackieColorPalette.normalize(task.colorHex),
            "colorMode": task.colorModeRaw,
            "tagIDs": task.tagCloudIDs,
            "updatedAt": task.updatedAt
        ]
        if let dueDate = task.dueDate { data["dueDate"] = dueDate }
        if let completedAt = task.completedAt { data["completedAt"] = completedAt }
        if let tagID = task.tag?.cloudID ?? task.tagCloudID { data["tagID"] = tagID }
        if let folderID = task.folderCloudID { data["folderID"] = folderID }
        if let colorSourceID = task.colorSourceID { data["colorSourceID"] = colorSourceID }
        return data
    }

    private static func data(for habit: Habit) -> [String: Any] {
        var data: [String: Any] = [
            "name": habit.name,
            "detailsText": habit.detailsText,
            "iconName": habit.iconName,
            "colorHex": habit.colorHex,
            "colorMode": habit.colorModeRaw,
            "category": habit.category,
            "targetPerWeek": habit.targetPerWeek,
            "weekdayMask": habit.weekdayMask,
            "timeOfDay": habit.timeOfDayRaw,
            "frequency": habit.frequencyRaw,
            "intervalDays": habit.intervalDays,
            "startDate": habit.startDate,
            "goalDays": habit.goalDays,
            "reminderEnabled": habit.reminderEnabled,
            "createdAt": habit.createdAt,
            "updatedAt": habit.updatedAt,
            "checkInDates": habit.checkIns.map(\.date)
        ]
        if let categoryID = habit.categoryCloudID { data["categoryID"] = categoryID }
        if let endDate = habit.endDate { data["endDate"] = endDate }
        if let reminderTime = habit.reminderTime { data["reminderTime"] = reminderTime }
        return data
    }

    private static func clearLocalData(in context: ModelContext) {
        if let tasks = try? context.fetch(FetchDescriptor<TaskItem>()) {
            tasks.forEach(context.delete)
        }
        if let habits = try? context.fetch(FetchDescriptor<Habit>()) {
            habits.forEach(context.delete)
        }
        if let categories = try? context.fetch(FetchDescriptor<HabitCategory>()) {
            categories.forEach(context.delete)
        }
        if let folders = try? context.fetch(FetchDescriptor<TaskFolder>()) {
            folders.forEach(context.delete)
        }
        if let tags = try? context.fetch(FetchDescriptor<TaskTag>()) {
            tags.forEach(context.delete)
        }
        try? context.save()
    }

    private static func date(_ value: Any?) -> Date? {
        if let value = value as? Date { return value }
        if let value = value as? Timestamp { return value.dateValue() }
        return nil
    }

    private static func string(_ value: Any?, fallback: String) -> String {
        value as? String ?? fallback
    }

    private static func double(_ value: Any?, fallback: Double) -> Double {
        if let value = value as? Double { return value }
        if let value = value as? NSNumber { return value.doubleValue }
        return fallback
    }

    private static func integer(_ value: Any?, fallback: Int) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        return fallback
    }

    private static func boolean(_ value: Any?, fallback: Bool) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return fallback
    }

    private static func friendlyMessage(for error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == FirestoreErrorDomain {
            switch FirestoreErrorCode.Code(rawValue: nsError.code) {
            case .permissionDenied:
                return "Firestore is not enabled yet, or its security rules have not been deployed."
            case .unavailable:
                return "Cloud sync is temporarily unavailable. Trackie will retry when the connection returns."
            default:
                break
            }
        }
        return error.localizedDescription
    }
}
