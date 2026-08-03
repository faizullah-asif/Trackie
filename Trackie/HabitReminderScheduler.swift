import Foundation
import UserNotifications

@MainActor
final class HabitReminderScheduler {
    static let shared = HabitReminderScheduler()

    private let center = UNUserNotificationCenter.current()
    private let identifierPrefix = "trackie.habit."

    private init() {}

    @discardableResult
    func schedule(_ habit: Habit, requestAuthorization: Bool) async -> Bool {
        await remove(for: habit.cloudID)
        guard habit.reminderEnabled, let reminderTime = habit.reminderTime else { return true }

        let settings = await center.notificationSettings()
        var authorized = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral
        if !authorized, requestAuthorization, settings.authorizationStatus == .notDetermined {
            authorized = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true
        }
        guard authorized else { return false }

        let content = UNMutableNotificationContent()
        content.title = habit.name
        content.body = "A small check-in keeps your streak moving."
        content.sound = .default
        content.threadIdentifier = "trackie-habits"
        content.userInfo = ["habitID": habit.cloudID]

        let calendar = Calendar.current
        let start = habit.effectiveStartDate(calendar: calendar)
        let finiteEnd = habit.effectiveEndDate(calendar: calendar)
        let canRepeatForever = finiteEnd == nil
            && start <= calendar.startOfDay(for: .now)
            && habit.frequency != .interval

        do {
            if canRepeatForever {
                let time = calendar.dateComponents([.hour, .minute], from: reminderTime)
                for weekday in habit.selectedCalendarWeekdays().sorted() {
                    var components = DateComponents()
                    components.calendar = calendar
                    components.timeZone = calendar.timeZone
                    components.weekday = weekday
                    components.hour = time.hour
                    components.minute = time.minute
                    let request = UNNotificationRequest(
                        identifier: "\(identifierPrefix)\(habit.cloudID).weekday.\(weekday)",
                        content: content,
                        trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                    )
                    try await center.add(request)
                }
            } else {
                for occurrence in upcomingOccurrences(for: habit, reminderTime: reminderTime, limit: 56) {
                    let components = calendar.dateComponents(
                        [.year, .month, .day, .hour, .minute],
                        from: occurrence
                    )
                    let request = UNNotificationRequest(
                        identifier: "\(identifierPrefix)\(habit.cloudID).date.\(Int(occurrence.timeIntervalSince1970))",
                        content: content,
                        trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                    )
                    try await center.add(request)
                }
            }
            return true
        } catch {
            return false
        }
    }

    func remove(for habitID: String) async {
        let prefix = "\(identifierPrefix)\(habitID)."
        let identifiers = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    func removeAllTrackieHabitReminders() async {
        let identifiers = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func upcomingOccurrences(
        for habit: Habit,
        reminderTime: Date,
        limit: Int
    ) -> [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        var day = max(today, habit.effectiveStartDate(calendar: calendar))
        let end = habit.effectiveEndDate(calendar: calendar)
        let time = calendar.dateComponents([.hour, .minute], from: reminderTime)
        var values: [Date] = []
        var inspected = 0

        while values.count < limit, inspected < 3_650 {
            if let end, day > end { break }
            if habit.isScheduled(on: day, calendar: calendar),
               let fireDate = calendar.date(
                   bySettingHour: time.hour ?? 9,
                   minute: time.minute ?? 0,
                   second: 0,
                   of: day
               ), fireDate > .now {
                values.append(fireDate)
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
            inspected += 1
        }
        return values
    }
}
