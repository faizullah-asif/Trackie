//
//  TrackieApp.swift
//  Trackie
//
//  Created by Faizullah Asif on 7/27/26.
//

import FirebaseCore
import SwiftUI
import SwiftData

@main
struct TrackieApp: App {
    @State private var auth: TrackieAuthSession
    @State private var sync: TrackieSyncService
    @State private var calendarPreferences: CalendarPreferencesStore
    @State private var googleCalendar: GoogleCalendarService
    @State private var appleCalendar: CalendarService

    init() {
        FirebaseApp.configure()
        _auth = State(initialValue: TrackieAuthSession())
        _sync = State(initialValue: TrackieSyncService())
        _calendarPreferences = State(initialValue: CalendarPreferencesStore())
        _googleCalendar = State(initialValue: GoogleCalendarService())
        _appleCalendar = State(initialValue: CalendarService())
    }

    var body: some Scene {
        WindowGroup {
            TrackieRootView()
                .tint(TrackieTheme.primary)
                .environment(auth)
                .environment(sync)
                .environment(calendarPreferences)
                .environment(googleCalendar)
                .environment(appleCalendar)
        }
        .modelContainer(for: [
            TaskItem.self,
            TaskTag.self,
            TaskFolder.self,
            HabitCategory.self,
            Habit.self,
            HabitCheckIn.self
        ])
    }
}

private struct TrackieRootView: View {
    @Environment(\.modelContext) private var context
    @Environment(TrackieAuthSession.self) private var auth
    @Environment(TrackieSyncService.self) private var sync

    var body: some View {
        Group {
            if auth.isRestoring {
                ZStack {
                    TrackieTheme.background.ignoresSafeArea()
                    ProgressView("Opening Trackie…")
                }
            } else if auth.isSignedIn {
                ContentView()
            } else {
                LoginView()
            }
        }
        .onChange(of: auth.profile?.uid, initial: true) { oldUserID, newUserID in
            Task {
                if let oldUserID, oldUserID != newUserID {
                    sync.stopAndClearLocalData()
                }
                if let newUserID {
                    await sync.start(userID: newUserID, context: context)
                }
            }
        }
    }
}
