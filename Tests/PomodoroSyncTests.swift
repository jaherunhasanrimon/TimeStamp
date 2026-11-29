import Testing
import Foundation
@testable import TimeStamp

@Suite("Bidirectional Pomodoro Synchronization & Countdown Display Tests")
@MainActor
struct PomodoroSyncTests {

    private func isolatedDefaults() -> UserDefaults {
        let suite = "com.timestamp.tests.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suite)!
        return ud
    }

    // MARK: - 1, 2, 3: Countdown Display Synchronization & Custom Durations

    @Test("1-3. Starting 25m and custom 26m Pomodoro displays matching countdown in top bar & Pomodoro window across time advance")
    func testCountdownDisplaySyncAndCustomDuration() {
        var now = Date(timeIntervalSince1970: 1_760_000_000)
        let store = PersistenceStore(inMemory: true, nowProvider: { now })
        let timer = TimerManager(store: store, nowProvider: { now })
        let pomodoro = PomodoroManager(
            timerManager: timer,
            inMemory: true,
            nowProvider: { now },
            userDefaults: isolatedDefaults()
        )
        let dsProject = Project(name: "DS", colorHex: "#36B37E")
        store.saveProject(dsProject)

        pomodoro.workDuration = 25 * 60
        pomodoro.start(description: "Study DS", projectId: dsProject.id)

        // Start: both show 25:00
        #expect(pomodoro.formattedRemainingTime == "25:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro, compact: true) == "25:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro, compact: false) == "25:00")
        #expect(timer.activeEntry?.projectId == dsProject.id)
        #expect(store.timeEntries.count == 1)

        // After 1 minute: both show 24:00
        now = now.addingTimeInterval(60)
        pomodoro.updateTick()
        timer.updateTick()
        #expect(pomodoro.formattedRemainingTime == "24:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro, compact: true) == "24:00")
        #expect(Int(timer.currentDuration) == 60)

        // After 5 minutes total: both show 20:00
        now = now.addingTimeInterval(240)
        pomodoro.updateTick()
        timer.updateTick()
        #expect(pomodoro.formattedRemainingTime == "20:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro, compact: true) == "20:00")
        #expect(Int(timer.currentDuration) == 300)

        // After 10 minutes total: both show 15:00
        now = now.addingTimeInterval(300)
        pomodoro.updateTick()
        timer.updateTick()
        #expect(pomodoro.formattedRemainingTime == "15:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro, compact: true) == "15:00")
        #expect(Int(timer.currentDuration) == 600)

        // Stop and configure custom 26-minute duration -> both reflect 26:00
        pomodoro.stop()
        pomodoro.workDuration = 26 * 60
        pomodoro.start(projectId: dsProject.id)
        #expect(pomodoro.formattedRemainingTime == "26:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro, compact: true) == "26:00")

        now = now.addingTimeInterval(60)
        pomodoro.updateTick()
        #expect(pomodoro.formattedRemainingTime == "25:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro, compact: true) == "25:00")
    }

    // MARK: - 4 & 5: Bidirectional Pause & Resume Synchronization

    @Test("4-5. Pausing from either control freezes both displays; resuming continues from identical remaining duration")
    func testBidirectionalPauseAndResumeSync() {
        var now = Date(timeIntervalSince1970: 1_760_000_000)
        let store = PersistenceStore(inMemory: true, nowProvider: { now })
        let timer = TimerManager(store: store, nowProvider: { now })
        let pomodoro = PomodoroManager(
            timerManager: timer,
            inMemory: true,
            nowProvider: { now },
            userDefaults: isolatedDefaults()
        )
        let dsProject = Project(name: "DS", colorHex: "#36B37E")
        store.saveProject(dsProject)

        pomodoro.workDuration = 25 * 60
        pomodoro.start(description: "Focus Block", projectId: dsProject.id)

        // Advance 1 minute -> 24:00 remaining
        now = now.addingTimeInterval(60)
        pomodoro.updateTick()
        timer.updateTick()

        // Pause from NORMAL TIMER (e.g. ActiveTimerBar / Menu Bar Pause)
        timer.pause()
        #expect(timer.isPaused == true)
        #expect(pomodoro.isPaused == true)
        #expect(pomodoro.isFocusSessionActive == true)
        #expect(pomodoro.formattedRemainingTime == "24:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro) == "24:00")

        // Advance 5 minutes while paused -> both stay frozen at 24:00 and 1m elapsed
        now = now.addingTimeInterval(300)
        pomodoro.updateTick()
        timer.updateTick()
        #expect(pomodoro.formattedRemainingTime == "24:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro) == "24:00")
        #expect(Int(timer.currentDuration) == 60)

        // Resume from POMODORO UI
        pomodoro.resume()
        #expect(pomodoro.isPaused == false)
        #expect(timer.isPaused == false)
        #expect(timer.isRunning == true)

        // Advance 1 more minute -> 23:00 remaining in both, 2m elapsed
        now = now.addingTimeInterval(60)
        pomodoro.updateTick()
        timer.updateTick()
        #expect(pomodoro.formattedRemainingTime == "23:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro) == "23:00")
        #expect(Int(timer.currentDuration) == 120)

        // Pause from POMODORO UI -> normal timer pauses too
        pomodoro.pause()
        #expect(pomodoro.isPaused == true)
        #expect(timer.isPaused == true)

        // Advance 2 minutes paused -> frozen at 23:00
        now = now.addingTimeInterval(120)
        pomodoro.updateTick()
        timer.updateTick()
        #expect(pomodoro.formattedRemainingTime == "23:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro) == "23:00")

        // Resume from NORMAL TIMER -> Pomodoro resumes too
        timer.resume()
        #expect(timer.isRunning == true)
        #expect(pomodoro.isPaused == false)

        now = now.addingTimeInterval(60)
        pomodoro.updateTick()
        timer.updateTick()
        #expect(pomodoro.formattedRemainingTime == "22:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro) == "22:00")
        #expect(Int(timer.currentDuration) == 180)
    }

    // MARK: - 6, 7, 8, 9, 10: Bidirectional Early Stop, Idempotency & Elapsed Duration

    @Test("6-10. Top-right Stop & Pomodoro Stop both terminate both timers, save exactly 1 elapsed entry, skip completion count, and resist repeated clicks")
    func testBidirectionalManualStopAndElapsedDuration() {
        var now = Date(timeIntervalSince1970: 1_760_010_000)
        let store = PersistenceStore(inMemory: true, nowProvider: { now })
        let timer = TimerManager(store: store, nowProvider: { now })
        let pomodoro = PomodoroManager(
            timerManager: timer,
            inMemory: true,
            nowProvider: { now },
            userDefaults: isolatedDefaults()
        )
        let dsProject = Project(name: "DS", colorHex: "#36B37E")
        store.saveProject(dsProject)
        let task = Task(name: "Assignment 1", projectId: dsProject.id)
        store.saveTask(task)
        let tag = Tag(name: "deep")
        store.saveTag(tag)

        // PATH A: Start 25m focus session with full metadata -> Stop via NORMAL TIMER (top-right / Menu Bar)
        pomodoro.workDuration = 25 * 60
        pomodoro.start(
            description: "DS Model Training",
            projectId: dsProject.id,
            taskId: task.id,
            tagIds: [tag.id],
            isBillable: true
        )

        now = now.addingTimeInterval(600) // 10m elapsed -> 15:00 remaining
        pomodoro.updateTick()
        timer.updateTick()
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro) == "15:00")

        let stoppedA = timer.stop()
        // Immediate synchronized shutdown + repeated Stop clicks are no-ops
        _ = timer.stop()
        pomodoro.stop()

        #expect(stoppedA != nil)
        #expect(timer.activeEntry == nil)
        #expect(timer.isRunning == false)
        #expect(timer.isPaused == false)
        #expect(pomodoro.isRunning == false)
        #expect(pomodoro.isPaused == false)
        #expect(pomodoro.isFocusSessionActive == false)
        #expect(pomodoro.sessionType == .work) // No automatic transition to break!
        #expect(pomodoro.completedWorkSessions == 0) // Early stop must NOT count completed session!
        #expect(pomodoro.lastStopReason == .manuallyStopped)
        #expect(pomodoro.formattedRemainingTime == "25:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro) == "0:00:00")

        // Saved duration MUST be 10 minutes (600s elapsed), NOT 15m or 25m!
        #expect(store.timeEntries.count == 1)
        let entryA = store.timeEntries[0]
        #expect(Int(entryA.effectiveDuration) == 600)
        #expect(entryA.entryDescription == "DS Model Training")
        #expect(entryA.projectId == dsProject.id)
        #expect(entryA.taskId == task.id)
        #expect(entryA.tagIds == [tag.id])
        #expect(entryA.isBillable == true)

        // PATH B: Start another 25m focus session -> Stop via POMODORO STOP BUTTON (while paused OR running)
        now = now.addingTimeInterval(60)
        pomodoro.start(
            description: "DS Feature Engineering",
            projectId: dsProject.id,
            taskId: task.id,
            tagIds: [tag.id],
            isBillable: false
        )
        now = now.addingTimeInterval(420) // 7 minutes elapsed
        pomodoro.updateTick()
        timer.updateTick()

        pomodoro.stop()
        pomodoro.stop()
        _ = timer.stop()

        #expect(timer.activeEntry == nil)
        #expect(timer.isRunning == false)
        #expect(pomodoro.isRunning == false)
        #expect(pomodoro.isPaused == false)
        #expect(pomodoro.sessionType == .work)
        #expect(pomodoro.completedWorkSessions == 0)
        #expect(pomodoro.lastStopReason == .manuallyStopped)
        #expect(pomodoro.formattedRemainingTime == "25:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro) == "0:00:00")
        #expect(store.timeEntries.count == 2)
        #expect(Int(store.timeEntries[1].effectiveDuration) == 420)
        #expect(store.timeEntries[1].projectId == dsProject.id)
        #expect(store.timeEntries[1].entryDescription == "DS Feature Engineering")

        // Also test discarding active focus entry interrupts Pomodoro cleanly without leaving orphans
        pomodoro.start(description: "Temporary Sprint", projectId: dsProject.id)
        now = now.addingTimeInterval(30)
        timer.discard()
        #expect(pomodoro.isRunning == false)
        #expect(pomodoro.sessionType == .work)
        #expect(pomodoro.completedWorkSessions == 0)
        #expect(store.timeEntries.count == 2)
    }

    // MARK: - 11 & 12: Normal Timer Upward Count & Zero Break Tracking

    @Test("11-12. Natural completion logs once, transitions cleanly to non-tracked Break; normal timer counts up normally when Pomodoro is idle")
    func testNaturalCompletionBreakIsolationAndIdleNormalTimer() {
        var now = Date(timeIntervalSince1970: 1_760_020_000)
        let store = PersistenceStore(inMemory: true, nowProvider: { now })
        let timer = TimerManager(store: store, nowProvider: { now })
        let pomodoro = PomodoroManager(
            timerManager: timer,
            inMemory: true,
            nowProvider: { now },
            userDefaults: isolatedDefaults()
        )
        let dsProject = Project(name: "DS", colorHex: "#36B37E")
        store.saveProject(dsProject)

        pomodoro.workDuration = 25 * 60
        pomodoro.shortBreakDuration = 5 * 60
        pomodoro.autoStartBreaks = false

        // 1. Standard normal timer counts UP when Pomodoro is idle
        timer.start(description: "Manual Research", projectId: dsProject.id)
        now = now.addingTimeInterval(90)
        timer.updateTick()
        #expect(pomodoro.isFocusSessionActive == false)
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro, compact: true) == "0:01:30")
        _ = timer.stop()
        #expect(store.timeEntries.count == 1)

        // 2. Natural completion saves once and transitions to break without active TimerManager tracking
        pomodoro.start(projectId: dsProject.id)
        let sessionEntry = timer.activeEntry
        #expect(sessionEntry?.entryDescription == "Pomodoro Session") // fallback only when empty
        #expect(sessionEntry?.projectId == dsProject.id)

        now = now.addingTimeInterval(25 * 60)
        pomodoro.updateTick()
        // Calling updateTick again must NOT double-complete or double-save
        pomodoro.updateTick()

        #expect(pomodoro.completedWorkSessions == 1)
        #expect(pomodoro.lastStopReason == .completedNormally)
        #expect(pomodoro.sessionType == .shortBreak)
        #expect(timer.activeEntry == nil)
        #expect(timer.isRunning == false)
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro, compact: true) == "0:00:00")
        #expect(store.timeEntries.count == 2)
        #expect(Int(store.timeEntries[1].effectiveDuration) == 25 * 60)

        // 3. Running, pausing, resetting & skipping Break creates zero entries
        pomodoro.start()
        #expect(pomodoro.sessionType == .shortBreak)
        #expect(pomodoro.isRunning == true)
        #expect(pomodoro.isFocusSessionActive == false)
        #expect(timer.activeEntry == nil)

        now = now.addingTimeInterval(120)
        pomodoro.updateTick()
        #expect(pomodoro.formattedRemainingTime == "03:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: timer, pomodoro: pomodoro) == "0:00:00")

        // Reset break -> zero new entries
        pomodoro.reset()
        #expect(store.timeEntries.count == 2)

        // Skip break after natural completion -> transitions cleanly with zero new entries
        pomodoro.skip()
        #expect(pomodoro.sessionType == .shortBreak || pomodoro.sessionType == .work)
        #expect(store.timeEntries.count == 2)
    }

    // MARK: - 13, Active Entry Conflicts, Restart Rehydration & Goals/Streaks Preservation

    @Test("13. Starting Pomodoro during active normal timer avoids overlaps/overwrites; restart never duplicates; Goals & Streaks unaffected")
    func testConflictPolicyRestartPersistenceAndGoalsPreservation() throws {
        var now = Date(timeIntervalSince1970: 1_760_030_000)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TimeStamp_PomoSync_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let defaults = isolatedDefaults()
        let cal = Calendar(identifier: .gregorian)
        let store = PersistenceStore(inMemory: false, storageDirectory: tempDir, calendar: cal, nowProvider: { now })
        let dsProject = Project(name: "DS", colorHex: "#36B37E")
        let otherProject = Project(name: "Admin", colorHex: "#FF9F0A")
        store.saveProject(dsProject)
        store.saveProject(otherProject)

        // Existing goals & priorities
        let g1 = Goal(title: "DS Daily Goal", targetDuration: 3600, cadence: .daily, projectId: dsProject.id, startDate: now, createdAt: now)
        let g2 = Goal(title: "Secondary Goal", targetDuration: 1800, cadence: .daily, startDate: now, createdAt: now)
        store.saveGoal(g1, now: now, calendar: cal)
        store.saveGoal(g2, now: now, calendar: cal)
        store.moveGoalToTop(id: g2.id)

        let timer = TimerManager(store: store, nowProvider: { now })
        let pomodoro = PomodoroManager(timerManager: timer, inMemory: false, nowProvider: { now }, userDefaults: defaults)
        pomodoro.workDuration = 25 * 60

        // 1. Active normal timer running before Pomodoro starts -> switching saves prior entry cleanly without overlap or overwrite
        timer.start(description: "Inbox Triage", projectId: otherProject.id)
        now = now.addingTimeInterval(300) // 5m

        pomodoro.start(
            description: "DS Literature Review",
            projectId: dsProject.id,
            conflictPolicy: .stopPreviousAndStartNew
        )
        #expect(store.timeEntries.count == 2)
        let priorEntry = store.timeEntries[0]
        let linkedEntry = timer.activeEntry!
        #expect(priorEntry.entryDescription == "Inbox Triage")
        #expect(priorEntry.projectId == otherProject.id)
        #expect(priorEntry.endDate == linkedEntry.startDate) // Zero overlap!
        #expect(linkedEntry.entryDescription == "DS Literature Review")
        #expect(linkedEntry.pomodoroSessionId == pomodoro.activeSessionId)

        // 2. Restart application mid-focus (after 10 minutes elapsed) -> zero duplicate entries created!
        now = now.addingTimeInterval(600)
        let restartedStore = PersistenceStore(inMemory: false, storageDirectory: tempDir, calendar: cal, nowProvider: { now })
        let restartedTimer = TimerManager(store: restartedStore, nowProvider: { now })
        let restartedPomodoro = PomodoroManager(timerManager: restartedTimer, inMemory: false, nowProvider: { now }, userDefaults: defaults)

        #expect(restartedStore.timeEntries.count == 2) // Still strictly 2 entries (1 stopped + 1 active)
        #expect(restartedPomodoro.isFocusSessionActive == true)
        #expect(restartedPomodoro.activeSessionId == linkedEntry.pomodoroSessionId)
        #expect(restartedPomodoro.linkedTimeEntryId == linkedEntry.id)
        #expect(restartedPomodoro.formattedRemainingTime == "15:00")
        #expect(PomodoroSessionCoordinator.topBarDisplayText(timerManager: restartedTimer, pomodoro: restartedPomodoro) == "15:00")

        // Goal progress includes active linked Pomodoro entry without double counting; priorities preserved
        let dsProg = restartedStore.progress(for: g1, in: cal, now: now, activeEntry: restartedTimer.activeEntry, activeDuration: restartedTimer.currentDuration)
        #expect(abs(dsProg.completedDuration - 600) < 1.0)
        #expect(restartedStore.orderedGoals.map(\.id) == [g2.id, g1.id])

        // 3. Stop from normal timer after restart -> single saved DS entry (10m) & clean second restart
        _ = restartedTimer.stop()
        #expect(restartedPomodoro.isRunning == false)
        #expect(restartedStore.timeEntries.count == 2)
        #expect(Int(restartedStore.timeEntries[1].effectiveDuration) == 600)
        #expect(restartedStore.activePomodoroSession == nil)

        let secondRestartStore = PersistenceStore(inMemory: false, storageDirectory: tempDir, calendar: cal, nowProvider: { now })
        let secondRestartTimer = TimerManager(store: secondRestartStore, nowProvider: { now })
        let secondRestartPomodoro = PomodoroManager(timerManager: secondRestartTimer, inMemory: false, nowProvider: { now }, userDefaults: defaults)
        #expect(secondRestartStore.timeEntries.count == 2)
        #expect(secondRestartTimer.activeEntry == nil)
        #expect(secondRestartPomodoro.isRunning == false)
    }

    @Test("Reusing an active normal timer preserves user description/project without overwriting and next session creates 1 new entry")
    func testReuseActiveTimerAndSequentialFocusSessions() {
        var now = Date(timeIntervalSince1970: 1_760_040_000)
        let store = PersistenceStore(inMemory: true, nowProvider: { now })
        let timer = TimerManager(store: store, nowProvider: { now })
        let pomodoro = PomodoroManager(
            timerManager: timer,
            inMemory: true,
            nowProvider: { now },
            userDefaults: isolatedDefaults()
        )
        let dsProject = Project(name: "DS", colorHex: "#36B37E")
        let workProject = Project(name: "CoreApp", colorHex: "#E54583")
        store.saveProject(dsProject)
        store.saveProject(workProject)

        // Start a normal timer first, let 2m elapse, then start Pomodoro choosing reuseActiveEntry
        timer.start(description: "Existing Deep Work", projectId: workProject.id)
        now = now.addingTimeInterval(120)

        pomodoro.workDuration = 25 * 60
        pomodoro.start(
            description: "Should Not Overwrite",
            projectId: dsProject.id,
            conflictPolicy: .reuseActiveEntry
        )

        #expect(store.timeEntries.count == 1)
        #expect(timer.activeEntry?.entryDescription == "Existing Deep Work")
        #expect(timer.activeEntry?.projectId == workProject.id)
        #expect(timer.activeEntry?.pomodoroSessionId == pomodoro.activeSessionId)

        now = now.addingTimeInterval(180) // 3 more minutes = 5m total elapsed
        _ = timer.stop()
        #expect(pomodoro.isRunning == false)
        #expect(store.timeEntries.count == 1)
        #expect(Int(store.timeEntries[0].effectiveDuration) == 300)

        // Starting next Pomodoro focus session creates exactly 1 fresh linked entry with DS
        now = now.addingTimeInterval(10)
        pomodoro.start(description: "DS Sprint 2", projectId: dsProject.id)
        #expect(store.timeEntries.count == 2)
        #expect(timer.activeEntry?.entryDescription == "DS Sprint 2")
        #expect(timer.activeEntry?.projectId == dsProject.id)
        #expect(store.timeEntries[0].endDate! <= store.timeEntries[1].startDate)
    }
}
