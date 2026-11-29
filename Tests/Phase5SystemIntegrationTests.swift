import Testing
@testable import TimeStamp
import Foundation
import CoreGraphics

/// Deterministic simulated HID activity clock for testing `IdleDetectionManager`
/// without depending on live macOS hardware input timing.
/// Real CoreGraphics `CGEventSource.secondsSinceLastEventType` resets must still
/// be verified interactively on macOS.
private final class SimulatedInputClock {
    var currentTime: Date
    var lastInputTime: Date
    var queriedEventTypes: [CGEventType] = []

    init(startTime: Date, initialIdleSeconds: TimeInterval = 0) {
        self.currentTime = startTime
        self.lastInputTime = startTime.addingTimeInterval(-initialIdleSeconds)
    }

    func advance(by seconds: TimeInterval) {
        currentTime = currentTime.addingTimeInterval(seconds)
    }

    /// Simulates a user input event (mouse movement, click, keyboard key, scroll) that
    /// CoreGraphics `kCGAnyInputEventType` observes as input activity.
    func recordInput(_ eventType: CGEventType, at time: Date? = nil) {
        let t = time ?? currentTime
        if t > currentTime { currentTime = t }
        lastInputTime = t
    }

    func secondsSinceLastEvent(_ eventType: CGEventType) -> TimeInterval {
        queriedEventTypes.append(eventType)
        // Simulate real macOS CoreGraphics behavior:
        // `.null` (0) is never reset by user input events, whereas `kCGAnyInputEventType` (~0)
        // resets on mouseMoved, leftMouseDown/rightMouseDown, keyDown, scrollWheel, etc.
        if eventType == .null {
            return 15_000 + currentTime.timeIntervalSince(lastInputTime)
        }
        return max(0, currentTime.timeIntervalSince(lastInputTime))
    }
}

@Suite("Phase 5: Idle Detection, Workday Reminders & Activity Recorder Tests")
@MainActor
struct Phase5SystemIntegrationTests {

    @Test("IdleDetectionManager accurately evaluates HID idle threshold and handles all 4 resolution paths")
    func idleDetectionResolutions() {
        let cal = Calendar.current
        let baseNow = cal.startOfDay(for: Date()).addingTimeInterval(10 * 3600) // 10:00 AM
        var fakeIdleSeconds: TimeInterval = 0

        let proj = Project(name: "Client Work", colorHex: "#36B37E")

        // Path A: below threshold does not trigger
        do {
            let store = PersistenceStore(inMemory: true)
            store.saveProject(proj)
            let timer = TimerManager(store: store)
            let idle = IdleDetectionManager(store: store, timerManager: timer, isInMemory: true, idleSecondsProvider: {
                fakeIdleSeconds
            })
            idle.idleThresholdMinutes = 10
            timer.start(description: "Coding", projectId: proj.id, isBillable: true)
            let sessionStart = baseNow.addingTimeInterval(-3600)
            timer.activeEntry?.startDate = sessionStart
            idle.notifyTimerStarted(at: sessionStart)

            fakeIdleSeconds = 300 // 5m < 10m
            idle.evaluateIdleState(now: baseNow)
            #expect(idle.isPromptPresented == false)

            // Above threshold triggers prompt
            fakeIdleSeconds = 900 // 15m >= 10m
            idle.evaluateIdleState(now: baseNow)
            #expect(idle.isPromptPresented == true)
            #expect(idle.affectedEntryDescription == "Coding")

            // Keep idle time preserves active timer and prevents immediate re-trigger
            idle.keepIdleTime(now: baseNow)
            #expect(idle.isPromptPresented == false)
            #expect(timer.isRunning == true)
            idle.evaluateIdleState(now: baseNow.addingTimeInterval(15))
            #expect(idle.isPromptPresented == false)
        }

        // Path B: discard idle time saves pre-idle work and stops timer
        do {
            let store = PersistenceStore(inMemory: true)
            let timer = TimerManager(store: store)
            let idle = IdleDetectionManager(store: store, timerManager: timer, isInMemory: true, idleSecondsProvider: { 600 })
            timer.start(description: "Design", projectId: proj.id, isBillable: true)
            let sessionStart = Date().addingTimeInterval(-1800) // 30m ago
            timer.activeEntry?.startDate = sessionStart
            idle.notifyTimerStarted(at: sessionStart)

            idle.evaluateIdleState(now: Date())
            #expect(idle.isPromptPresented == true)
            idle.discardIdleTime(now: Date())
            #expect(idle.isPromptPresented == false)
            #expect(timer.isRunning == false)
            #expect(store.timeEntries.count == 1)
            let saved = store.timeEntries[0]
            #expect(saved.effectiveDuration >= 1190 && saved.effectiveDuration <= 1210)
        }

        // Path C: discard idle time and continue starts fresh matching timer
        do {
            let store = PersistenceStore(inMemory: true)
            let timer = TimerManager(store: store)
            let idle = IdleDetectionManager(store: store, timerManager: timer, isInMemory: true, idleSecondsProvider: { 600 })
            timer.start(description: "Refactor", projectId: proj.id, isBillable: true)
            let sessionStart = Date().addingTimeInterval(-1200)
            timer.activeEntry?.startDate = sessionStart
            idle.notifyTimerStarted(at: sessionStart)

            idle.evaluateIdleState(now: Date())
            idle.discardIdleTimeAndContinue(now: Date())
            #expect(timer.isRunning == true)
            #expect(timer.activeEntry?.entryDescription == "Refactor")
            #expect(timer.activeEntry?.projectId == proj.id)
            #expect(timer.activeEntry?.isBillable == true)
            #expect(store.timeEntries.count == 2)
        }

        // Path D: add idle time as new separate non-billable entry and continue
        do {
            let store = PersistenceStore(inMemory: true)
            let timer = TimerManager(store: store)
            let idle = IdleDetectionManager(store: store, timerManager: timer, isInMemory: true, idleSecondsProvider: { 600 })
            timer.start(description: "API Build", projectId: proj.id, isBillable: true)
            let sessionStart = Date().addingTimeInterval(-1200)
            timer.activeEntry?.startDate = sessionStart
            idle.notifyTimerStarted(at: sessionStart)

            idle.evaluateIdleState(now: Date())
            idle.addIdleTimeAsNewEntry(idleDescription: "Coffee Chat", now: Date())
            #expect(timer.isRunning == true)
            #expect(store.timeEntries.count == 3)
            let awayEntry = store.timeEntries.first { $0.entryDescription == "Coffee Chat" }
            #expect(awayEntry != nil)
            #expect(awayEntry?.isBillable == false)
        }
    }

    // MARK: - CoreGraphics Event Token & 10 Regression Scenarios

    @Test("1-3. Queries kCGAnyInputEventType (~0), not .null, so mouse moves, keyboard input & clicks reset idle")
    func eventTypeAnyInputResetsOnMouseKeyboardAndClick() {
        #expect(IdleDetectionManager.anyInputEventType.rawValue == (~0 as UInt32))
        #expect(IdleDetectionManager.anyInputEventType != .null)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = SimulatedInputClock(startTime: t0)
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let idle = IdleDetectionManager(
            store: store,
            timerManager: timer,
            isInMemory: true,
            inputEventIdleProvider: { eventType in clock.secondsSinceLastEvent(eventType) }
        )
        idle.idleThresholdMinutes = 10
        timer.start(description: "Active Work")
        timer.activeEntry?.startDate = t0
        idle.notifyTimerStarted(at: t0)

        // Scenario 1: Mouse movement after 5 minutes resets counter
        clock.advance(by: 300)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.latestDiagnostics?.effectiveIdleSeconds == 300)
        clock.recordInput(.mouseMoved)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.latestDiagnostics?.effectiveIdleSeconds == 0)
        #expect(idle.isPromptPresented == false)

        // Scenario 2: Keyboard activity after 8 minutes resets counter
        clock.advance(by: 480)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.latestDiagnostics?.effectiveIdleSeconds == 480)
        clock.recordInput(.keyDown)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.latestDiagnostics?.effectiveIdleSeconds == 0)
        #expect(idle.isPromptPresented == false)

        // Scenario 3: Mouse click after 9 minutes resets counter
        clock.advance(by: 540)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.latestDiagnostics?.effectiveIdleSeconds == 540)
        clock.recordInput(.leftMouseDown)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.latestDiagnostics?.effectiveIdleSeconds == 0)
        #expect(idle.isPromptPresented == false)

        // Verify IdleDetectionManager ALWAYS queried kCGAnyInputEventType (~0), never .null
        #expect(!clock.queriedEventTypes.isEmpty)
        #expect(clock.queriedEventTypes.allSatisfy { $0 == IdleDetectionManager.anyInputEventType })
    }

    @Test("4. Active usage for 15 minutes never triggers a 10-minute idle alert")
    func activeUsageForFifteenMinutesNeverTriggersTenMinuteAlert() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = SimulatedInputClock(startTime: t0)
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let idle = IdleDetectionManager(
            store: store,
            timerManager: timer,
            isInMemory: true,
            inputEventIdleProvider: { eventType in clock.secondsSinceLastEvent(eventType) }
        )
        idle.idleThresholdMinutes = 10
        timer.start(description: "Research")
        timer.activeEntry?.startDate = t0
        idle.notifyTimerStarted(at: t0)

        // Simulate 15 minutes (900s) of 15s polling while alternating keyboard, mouse move, and clicks every 30s
        for step in 1...60 {
            clock.advance(by: 15)
            if step % 2 == 0 {
                let events: [CGEventType] = [.mouseMoved, .keyDown, .leftMouseDown]
                clock.recordInput(events[(step / 2) % events.count])
            }
            idle.evaluateIdleState(now: clock.currentTime)
            #expect(idle.isPromptPresented == false, "Must never falsely trigger during active usage at t+\(step * 15)s")
        }
    }

    @Test("5. Timer starts after 15 minutes of prior Mac inactivity: no immediate false alert")
    func timerStartAfterPriorInactivityHasNoImmediateFalseAlert() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // Mac was already inactive for 15m (900s) before timer starts
        let clock = SimulatedInputClock(startTime: t0, initialIdleSeconds: 900)
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let idle = IdleDetectionManager(
            store: store,
            timerManager: timer,
            isInMemory: true,
            inputEventIdleProvider: { eventType in clock.secondsSinceLastEvent(eventType) }
        )
        idle.idleThresholdMinutes = 10

        timer.start(description: "Fresh Task")
        timer.activeEntry?.startDate = t0
        idle.notifyTimerStarted(at: t0)

        // Even if the provider reports 900s..930s immediately after timer start, session baseline excludes pre-start idle
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == false)

        clock.advance(by: 30)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == false)
        #expect(idle.latestDiagnostics?.effectiveIdleSeconds == 30)
    }

    @Test("6. Genuine 10-minute inactivity triggers the idle resolution prompt")
    func genuineTenMinuteInactivityTriggersPrompt() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = SimulatedInputClock(startTime: t0)
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let idle = IdleDetectionManager(
            store: store,
            timerManager: timer,
            isInMemory: true,
            inputEventIdleProvider: { eventType in clock.secondsSinceLastEvent(eventType) }
        )
        idle.idleThresholdMinutes = 10

        timer.start(description: "Deep Work")
        timer.activeEntry?.startDate = t0
        idle.notifyTimerStarted(at: t0)

        // Advance 9m 45s with no input -> still below 10m threshold
        clock.advance(by: 585)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == false)

        // Advance 15s more -> hits 10m (600s) -> prompt triggers
        clock.advance(by: 15)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == true)
        #expect(idle.detectedIdleSeconds == 600)
        #expect(idle.affectedEntryDescription == "Deep Work")
    }

    @Test("7. Inactivity duration is calculated from last input event, not timer start (10:00 start, active til 10:08, eval 10:13 -> 5m)")
    func inactivityCalculatedFromLastInputNotTimerStart() {
        let start1000 = Date(timeIntervalSince1970: 1_700_000_000)
        let activeUntil1008 = start1000.addingTimeInterval(8 * 60)
        let eval1013 = start1000.addingTimeInterval(13 * 60)

        let clock = SimulatedInputClock(startTime: start1000)
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let idle = IdleDetectionManager(
            store: store,
            timerManager: timer,
            isInMemory: true,
            inputEventIdleProvider: { eventType in clock.secondsSinceLastEvent(eventType) }
        )
        idle.idleThresholdMinutes = 5

        timer.start(description: "Coding")
        timer.activeEntry?.startDate = start1000
        idle.notifyTimerStarted(at: start1000)

        // User actively works with keyboard/mouse up to 10:08
        clock.recordInput(.keyDown, at: activeUntil1008)
        idle.evaluateIdleState(now: activeUntil1008)
        #expect(idle.isPromptPresented == false)

        // User goes idle from 10:08 -> 10:13 (5 minutes inactive out of 13-minute timer run)
        clock.advance(by: 5 * 60)
        #expect(clock.currentTime == eval1013)
        idle.evaluateIdleState(now: eval1013)

        #expect(idle.isPromptPresented == true)
        #expect(idle.idleStartedAt == activeUntil1008)
        #expect(idle.detectedIdleSeconds == 300, "Must report 5m (300s) from last input at 10:08, NOT 13m (780s)")
    }

    @Test("8. Pausing and resuming a timer never produces false idle alerts")
    func pauseAndResumeDoesNotProduceFalseAlerts() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = SimulatedInputClock(startTime: t0)
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let idle = IdleDetectionManager(
            store: store,
            timerManager: timer,
            isInMemory: true,
            inputEventIdleProvider: { eventType in clock.secondsSinceLastEvent(eventType) }
        )
        idle.idleThresholdMinutes = 10

        // Work 5m, pause
        timer.start(description: "Editing")
        clock.advance(by: 300)
        clock.recordInput(.mouseMoved)
        timer.pause()

        // 15 minutes pass while timer is paused with zero input -> must NEVER trigger while paused
        clock.advance(by: 900)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == false)

        // Resume at 20m mark; even if pre-resume HID reading stayed high, resume baseline resets idle window
        timer.resume()
        let resumeWallClock = timer.activeEntry!.startDate
        idle.evaluateIdleState(now: resumeWallClock.addingTimeInterval(15))
        #expect(idle.isPromptPresented == false)
    }

    @Test("9. System sleep/wake does not generate a false idle reading")
    func systemSleepWakeDoesNotGenerateFalseIdle() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = SimulatedInputClock(startTime: t0)
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let idle = IdleDetectionManager(
            store: store,
            timerManager: timer,
            isInMemory: true,
            inputEventIdleProvider: { eventType in clock.secondsSinceLastEvent(eventType) }
        )
        idle.idleThresholdMinutes = 10

        timer.start(description: "Writing")
        timer.activeEntry?.startDate = t0
        idle.notifyTimerStarted(at: t0)

        // Work for 3m -> Mac sleeps
        clock.advance(by: 180)
        clock.recordInput(.keyDown)
        idle.handleSystemWillSleep(at: clock.currentTime)

        // Mac sleeps for 20 minutes (HID counter reads 1200s); poll during sleep/DarkWake must not trigger
        clock.advance(by: 1200)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == false)

        // Mac wakes -> wake baseline prevents sleep interval from triggering false alert immediately on wake
        idle.handleSystemDidWake(at: clock.currentTime)
        clock.advance(by: 15)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == false)
        #expect(idle.latestDiagnostics?.effectiveIdleSeconds == 15)

        // Genuine 10-minute inactivity *after* wake still works properly
        clock.advance(by: 585)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == true)
        #expect(idle.detectedIdleSeconds == 600)
    }

    @Test("10. Pomodoro and standard timer remain independent and cooperate properly with idle detection")
    func pomodoroAndStandardTimerRemainIndependentWithIdleDetection() {
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let notifications = NotificationManager()
        let pomo = PomodoroManager(timerManager: timer, notificationManager: notifications, inMemory: true)
        pomo.workDuration = 25 * 60
        pomo.shortBreakDuration = 5 * 60

        let clock = SimulatedInputClock(startTime: Date())
        let idle = IdleDetectionManager(
            store: store,
            timerManager: timer,
            isInMemory: true,
            inputEventIdleProvider: { eventType in clock.secondsSinceLastEvent(eventType) }
        )
        idle.idleThresholdMinutes = 10

        // Standard timer starts without activating Pomodoro
        timer.start(description: "Standard Session")
        #expect(timer.isRunning == true)
        #expect(pomo.isRunning == false)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == false)
        _ = timer.stop()

        // Starting Pomodoro focus starts underlying TimerManager (armed with idle baseline)
        pomo.start(description: "Pomodoro Focus")
        #expect(pomo.isRunning == true)
        #expect(pomo.sessionType == .work)
        #expect(timer.isRunning == true)

        // Skipping Pomodoro focus into Short Break stops TimerManager & disarms idle detection
        pomo.skip()
        #expect(pomo.sessionType == .shortBreak)
        #expect(timer.isRunning == false)
        clock.advance(by: 700)
        idle.evaluateIdleState(now: clock.currentTime)
        #expect(idle.isPromptPresented == false, "Idle prompt must never trigger during Pomodoro break / stopped timer")
    }

    @Test("Diagnostic snapshot captures all required fields cleanly without mutating prompt state")
    func diagnosticSnapshotAndLogIntegrity() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = SimulatedInputClock(startTime: t0)
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let idle = IdleDetectionManager(
            store: store,
            timerManager: timer,
            isInMemory: true,
            inputEventIdleProvider: { eventType in clock.secondsSinceLastEvent(eventType) }
        )
        idle.idleThresholdMinutes = 5
        timer.start(description: "Secret Project Title")
        timer.activeEntry?.startDate = t0
        idle.notifyTimerStarted(at: t0)

        clock.advance(by: 120)
        let snap = idle.captureDiagnosticsSnapshot(now: clock.currentTime)
        #expect(snap.isEnabled == true)
        #expect(snap.isTimerRunning == true)
        #expect(snap.isPromptPresented == false)
        #expect(snap.queriedEventTypeRawValue == UInt32.max)
        #expect(snap.rawAnyInputIdleSeconds == 120)
        #expect(snap.effectiveIdleSeconds == 120)
        #expect(snap.thresholdMinutes == 5)
        #expect(snap.considersUserIdle == false)

        // Evaluate and verify logs contain numeric state cleanly and NEVER entry descriptions
        idle.evaluateIdleState(now: clock.currentTime)
        let joinedLogs = idle.diagnosticLogs.joined(separator: "\n")
        #expect(!joinedLogs.isEmpty)
        #expect(!joinedLogs.contains("Secret Project Title"))
    }

    @Test("ReminderManager honors weekday schedule, idle-only guard, and single-trigger-per-day lock")
    func reminderScheduleAndGuards() {
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let reminder = ReminderManager(timerManager: timer, isInMemory: true)
        reminder.isEnabled = true
        reminder.reminderHour = 9
        reminder.reminderMinute = 30
        reminder.enabledWeekdays = [2, 3, 4, 5, 6] // Mon..Fri
        reminder.onlyWhenTimerIdle = true

        let cal = DateHelper.isoCalendar
        // Wednesday 2026-11-25 09:30 -> should trigger when idle
        let wedMorning = cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 9, minute: 30))!
        #expect(reminder.shouldTriggerReminder(at: wedMorning, isTimerRunning: false, calendar: cal) == true)
        // Does NOT trigger while timer is already running
        #expect(reminder.shouldTriggerReminder(at: wedMorning, isTimerRunning: true, calendar: cal) == false)

        // Fires once per day
        #expect(reminder.evaluateAndNotifyIfNeeded(at: wedMorning, calendar: cal) == true)
        #expect(reminder.shouldTriggerReminder(at: wedMorning, isTimerRunning: false, calendar: cal) == false)

        // Saturday 2026-11-28 09:30 -> weekend excluded
        let satMorning = cal.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 9, minute: 30))!
        #expect(reminder.shouldTriggerReminder(at: satMorning, isTimerRunning: false, calendar: cal) == false)
    }

    @Test("ActivityTrackerManager is opt-in, filters <10s & exclusions, matches rules, and purges cleanly")
    func activityRecorderPrivacyAndAutotracker() {
        let store = PersistenceStore(inMemory: true)
        let proj = Project(name: "iOS & macOS Dev", colorHex: "#0A84FF")
        store.saveProject(proj)
        let timer = TimerManager(store: store)
        let activity = ActivityTrackerManager(timerManager: timer, isInMemory: true)

        // Privacy default: off by default
        #expect(activity.isEnabled == false)

        activity.isEnabled = true
        let rule = AutotrackerRule(keyword: "xcode", projectId: proj.id, isBillable: true)
        activity.addRule(rule)
        #expect(activity.matchingRule(appName: "Xcode", bundleIdentifier: "com.apple.dt.Xcode")?.id == rule.id)

        let t0 = Date(timeIntervalSince1970: 1700000000)
        // 5-second glance in Safari (< 10s threshold) -> NOT recorded when switching
        activity.recordFocusSample(appName: "Safari", bundleIdentifier: "com.apple.Safari", at: t0)
        activity.recordFocusSample(appName: "Xcode", bundleIdentifier: "com.apple.dt.Xcode", at: t0.addingTimeInterval(5))
        #expect(activity.spans.isEmpty)

        // Excluded app (1Password) -> NOT recorded even after 60s
        activity.recordFocusSample(appName: "1Password", bundleIdentifier: "com.1password.1password", at: t0.addingTimeInterval(45))
        // Xcode span was 40s -> recorded!
        #expect(activity.spans.count == 1)
        #expect(activity.spans[0].appName == "Xcode")
        #expect(activity.spans[0].duration == 40)

        activity.recordFocusSample(appName: "Terminal", bundleIdentifier: "com.apple.Terminal", at: t0.addingTimeInterval(120))
        // Excluded 1Password never created a span
        #expect(activity.spans.count == 1)

        // 1-click purge
        activity.deleteAllActivityData()
        #expect(activity.spans.isEmpty)
    }
}
