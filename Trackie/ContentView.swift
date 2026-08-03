import SwiftUI

struct ContentView: View {
    enum AppTab: Hashable {
        case tasks, habits, calendar, insights, settings
    }

    @State private var selection: AppTab = .tasks

    var body: some View {
        TabView(selection: $selection) {
            Tab("Tasks", systemImage: "checklist", value: AppTab.tasks) {
                TasksView()
            }
            Tab("Habits", systemImage: "repeat.circle.fill", value: AppTab.habits) {
                HabitsView()
            }
            Tab("Calendar", systemImage: "calendar", value: AppTab.calendar) {
                CalendarView()
            }
            Tab("Insights", systemImage: "chart.xyaxis.line", value: AppTab.insights) {
                InsightsView()
            }
            Tab("Settings", systemImage: "gearshape.fill", value: AppTab.settings) {
                SettingsView()
            }
        }
        .tint(TrackieTheme.primary)
    }
}
