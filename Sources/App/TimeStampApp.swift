import SwiftUI

@main
struct TimeStampApp: App {
    @State private var store = PersistenceStore.shared
    @State private var timerManager = TimerManager.shared
    @State private var pomodoroManager = PomodoroManager.shared
    @State private var notificationManager = NotificationManager.shared
    @State private var idleManager = IdleDetectionManager.shared
    @State private var reminderManager = ReminderManager.shared
    @State private var activityManager = ActivityTrackerManager.shared
    @State private var systemManager = SystemIntegrationManager.shared
    @State private var selectedDestination: SidebarDestination? = .timer
    @AppStorage("appTheme") private var appTheme: String = "system"
    @AppStorage("isFullWorkspace") private var isFullWorkspace: Bool = false

    init() {
        GlobalHotkeyManager.shared.setupTimerToggle(timerManager: TimerManager.shared)
    }

    private var resolvedColorScheme: ColorScheme? {
        switch appTheme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup("Workspace", id: "main") {
            RootWorkspaceContainer(
                isFullWorkspace: $isFullWorkspace,
                selectedDestination: $selectedDestination
            )
            .environment(store)
            .environment(timerManager)
            .environment(pomodoroManager)
            .environment(notificationManager)
            .environment(idleManager)
            .environment(reminderManager)
            .environment(activityManager)
            .environment(systemManager)
            .preferredColorScheme(resolvedColorScheme)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 460, height: 720)
        .handlesExternalEvents(matching: Set(arrayLiteral: "*"))
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Preferences...") {
                    isFullWorkspace = true
                    selectedDestination = .settings
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandMenu("Timer") {
                Button("New / Focus Timer") {
                    NotificationCenter.default.post(name: .tsFocusTimerField, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Switch Timer / Manual Mode") {
                    NotificationCenter.default.post(name: .tsToggleManualMode, object: nil)
                }
                .keyboardShortcut("d", modifiers: .command)

                Button("Stop Timer") {
                    _ = timerManager.stop()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!timerManager.isRunning && !timerManager.isPaused)

                Button("Continue Last Entry") {
                    timerManager.continueLastEntry()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Edit Running / Latest Entry") {
                    NotificationCenter.default.post(name: .tsEditRunningEntry, object: nil)
                }
                .keyboardShortcut("e", modifiers: .command)

                Divider()

                Button("Toggle Mini-Timer") {
                    NotificationCenter.default.post(name: .tsToggleMiniTimer, object: nil)
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Button("Idle Diagnostics...") {
                    NotificationCenter.default.post(name: .tsOpenIdleDiagnostics, object: nil)
                }
            }

            CommandGroup(after: .windowSize) {
                Button(isFullWorkspace ? "Switch to Compact Tracker" : "Expand to Full Workspace") {
                    isFullWorkspace.toggle()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }

        // Floating Always-on-Top Mini Timer Window (Cmd+Shift+M)
        Window("Mini Timer", id: "mini-timer") {
            FloatingMiniTimerView()
                .environment(store)
                .environment(timerManager)
                .environment(pomodoroManager)
                .environment(notificationManager)
                .preferredColorScheme(resolvedColorScheme)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        // Floating Standalone Pomodoro Window
        Window("Pomodoro", id: "pomodoro") {
            PomodoroPopoverView(isStandaloneWindow: true)
                .environment(store)
                .environment(timerManager)
                .environment(pomodoroManager)
                .environment(notificationManager)
                .preferredColorScheme(resolvedColorScheme)
        }
        .windowResizability(.contentSize)

        // Live Idle Detection Diagnostics HUD Window
        Window("Idle Diagnostics", id: "idle-diagnostics") {
            IdleDiagnosticsView(isStandaloneWindow: true)
                .environment(idleManager)
                .environment(timerManager)
                .preferredColorScheme(resolvedColorScheme)
        }
        .windowResizability(.contentSize)

        // macOS System Menu Bar Companion (SYS-01, SYS-02)
        MenuBarExtra {
            MenuBarPopoverView()
                .environment(store)
                .environment(timerManager)
                .environment(pomodoroManager)
                .environment(notificationManager)
                .environment(idleManager)
                .environment(reminderManager)
                .environment(activityManager)
                .environment(systemManager)
        } label: {
            MenuBarLabelView()
                .environment(store)
                .environment(timerManager)
                .environment(pomodoroManager)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct RootWorkspaceContainer: View {
    @Binding var isFullWorkspace: Bool
    @Binding var selectedDestination: SidebarDestination?

    @Environment(PersistenceStore.self) private var store
    @Environment(TimerManager.self) private var timerManager
    @Environment(NotificationManager.self) private var notificationManager
    @Environment(IdleDetectionManager.self) private var idleManager
    @Environment(\.openWindow) private var openWindow

    @AppStorage("goalCelebrationsEnabled") private var goalCelebrationsEnabled: Bool = true
    @AppStorage("notificationsEnabled") private var notificationsEnabled: Bool = true
    @AppStorage("appTheme") private var appTheme: String = "system"
    @Environment(\.colorScheme) private var colorScheme
    @State private var activeCelebration: GoalCelebrationPayload? = nil
    @State private var celebrationDismissTask: _Concurrency.Task<Void, Never>? = nil
    @State private var windowController = WorkspaceWindowController()

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if isFullWorkspace {
                    NavigationSplitView {
                        AppSidebar(
                            selection: $selectedDestination,
                            onSwitchToCompact: { isFullWorkspace = false }
                        )
                    } detail: {
                        DetailContainerView(destination: $selectedDestination)
                    }
                    .frame(
                        minWidth: WorkspaceWindowMetrics.fullMinContentSize.width,
                        maxWidth: .infinity,
                        minHeight: WorkspaceWindowMetrics.fullMinContentSize.height,
                        maxHeight: .infinity
                    )
                } else {
                    CompactTrackerView(
                        onExpandToWorkspace: { isFullWorkspace = true }
                    )
                    .frame(
                        minWidth: WorkspaceWindowMetrics.compactMinContentSize.width,
                        maxWidth: .infinity,
                        minHeight: WorkspaceWindowMetrics.compactMinContentSize.height,
                        maxHeight: .infinity,
                        alignment: .top
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let payload = activeCelebration {
                GoalCelebrationBannerView(
                    payload: payload,
                    onShare: {
                        GoalStreakShareRenderer.shareOrSaveImage(for: payload)
                    },
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            activeCelebration = nil
                        }
                    }
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(90)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background)
        .background(
            WorkspaceWindowAccessor(
                isFullWorkspace: isFullWorkspace,
                colorScheme: colorScheme,
                appTheme: appTheme,
                controller: windowController
            )
        )
        .onAppear {
            SystemIntegrationManager.shared.applyDockIconPolicy()
        }
        .onChange(of: timerManager.currentDuration) { _, _ in
            evaluateGoalCelebrations()
        }
        .onChange(of: store.timeEntries) { _, _ in
            evaluateGoalCelebrations()
        }
        .onReceive(NotificationCenter.default.publisher(for: .tsToggleMiniTimer)) { _ in
            if let existing = NSApp.windows.first(where: { $0.title == "Mini Timer" && $0.isVisible }) {
                existing.close()
            } else {
                openWindow(id: "mini-timer")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tsOpenIdleDiagnostics)) { _ in
            openWindow(id: "idle-diagnostics")
        }
        .sheet(isPresented: Binding(
            get: { idleManager.isPromptPresented },
            set: { if !$0 { idleManager.dismissPrompt() } }
        )) {
            IdleResolutionSheet()
        }
    }

    private func evaluateGoalCelebrations() {
        guard goalCelebrationsEnabled else { return }
        let activeDuration = timerManager.activeEntry != nil ? timerManager.currentDuration : 0

        for goal in store.orderedGoals where goal.targetType == .atLeast {
            let prog = store.progress(
                for: goal,
                activeEntry: timerManager.activeEntry,
                activeDuration: activeDuration
            )
            if prog.isCompleted,
               store.checkAndMarkCelebration(
                   for: goal,
                   currentPeriodDuration: prog.completedDuration,
                   celebrationsEnabled: goalCelebrationsEnabled
               ) {
                let stats = store.streakInfo(
                    for: goal,
                    activeEntry: timerManager.activeEntry,
                    activeDuration: activeDuration
                )
                let payload = GoalCelebrationPayload(
                    goal: goal,
                    trackedDuration: prog.completedDuration,
                    streakInfo: stats
                )
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    activeCelebration = payload
                }

                if notificationsEnabled {
                    let unit = GoalStreakManager.streakUnitLabel(for: goal.cadence, count: stats.currentStreak)
                    notificationManager.sendNotification(
                        title: "Goal Completed: \(goal.title)",
                        subtitle: "🔥 \(stats.currentStreak) \(unit) streak",
                        body: "\(DateHelper.formatHumanDuration(prog.completedDuration)) / \(DateHelper.formatHumanDuration(goal.targetDuration)) tracked"
                    )
                }

                celebrationDismissTask?.cancel()
                celebrationDismissTask = _Concurrency.Task {
                    try? await _Concurrency.Task.sleep(for: .seconds(9))
                    guard !_Concurrency.Task.isCancelled else { return }
                    await MainActor.run {
                        withAnimation(.easeOut(duration: 0.25)) {
                            if activeCelebration?.id == payload.id {
                                activeCelebration = nil
                            }
                        }
                    }
                }
                break
            }
        }
    }
}
