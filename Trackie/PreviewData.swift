import SwiftData
import Foundation

@MainActor
enum PreviewData {
    static let container: ModelContainer = {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(
            for: TaskItem.self, TaskTag.self, TaskFolder.self, HabitCategory.self, Habit.self, HabitCheckIn.self,
            configurations: configuration
        )
        let context = container.mainContext
        let inbox = TaskFolder(name: "Inbox")
        let today = TaskFolder(name: "Today")
        let work = TaskTag(name: "Work", colorHex: "#007AFF")
        let personal = TaskTag(name: "Personal", colorHex: "#34C759")
        let health = HabitCategory(name: "Health", colorHex: "#34C759")
        context.insert(inbox)
        context.insert(today)
        context.insert(work)
        context.insert(personal)
        context.insert(health)
        context.insert(TaskItem(title: "Plan the week", detailsText: "Review priorities and calendar.", estimatedHours: 1, listName: "Today", tag: work, folder: today, priority: .today))
        context.insert(TaskItem(title: "Book dentist appointment", estimatedHours: 0.25, listName: "Inbox", tag: personal, folder: inbox, priority: .soon))
        let habit = Habit(
            name: "Morning walk",
            iconName: "figure.walk",
            colorHex: "#34C759",
            category: "Health",
            categoryCloudID: health.cloudID,
            timeOfDay: .morning
        )
        context.insert(habit)
        for offset in 1...5 {
            habit.checkIns.append(HabitCheckIn(date: Calendar.current.date(byAdding: .day, value: -offset, to: .now)!, habit: habit))
        }
        return container
    }()
}
