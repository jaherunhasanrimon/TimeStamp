import Foundation
import Observation

@Observable
@MainActor
public final class PomodoroManager {
    public static let shared = PomodoroManager()

    public enum SessionType: String, Codable, CaseIterable, Identifiable {
        case work = "Focus Session"
        case shortBreak = "Short Break"
        case longBreak = "Long Break"

        public var id: String { rawValue }
    }

    public enum SessionStopReason: String, Codable, Equatable {
        case completedNormally
        case skippedPhase
        case manuallyStopped
    }

    // MARK: - State Properties
    public private(set) var sessionType: SessionType = .work
    public private(set) var isRunning: Bool = false
    public private(set) var isPaused: Bool = false
    public private(set) var completedWorkSessions: Int = 0
    public private(set) var activeSessionId: UUID? = nil
    public private(set) var linkedTimeEntryId: UUID? = nil
    public private(set) var lastStopReason: SessionStopReason? = nil

    /// True whenever a productive Pomodoro focus session is active (either ticking or paused).
    /// Break phases and idle states always return `false`.
    public var isFocusSessionActive: Bool {
        sessionType == .work && (isRunning || isPaused)
    }

    // Configurable Durations (in seconds)
    public var workDuration: TimeInterval = 25 * 60 {
        didSet {
            if !isRunning && !isPaused { resetCountdown() }
            persistConfig()
        }
    }
    public var shortBreakDuration: TimeInterval = 5 * 60 {
        didSet {
            if !isRunning && !isPaused { resetCountdown() }
            persistConfig()
        }
    }
    public var longBreakDuration: TimeInterval = 15 * 60 {
        didSet {
            if !isRunning && !isPaused { resetCountdown() }
            persistConfig()
        }
    }
    public var targetIntervalCount: Int = 4 {
        didSet { persistConfig() }
    }
    public var autoStartBreaks: Bool = false {
        didSet { persistConfig() }
    }
    public var autoStartFocus: Bool = false {
        didSet { persistConfig() }
    }
    public var countUpMode: Bool = false {
        didSet { persistConfig() }
    }
    public var notificationsEnabled: Bool = true {
        didSet { persistConfig() }
    }
    public var soundEnabled: Bool = true {
        didSet { persistConfig() }
    }

    // Stored Focus Intent ("I'm focusing on...")
    public var focusDescription: String = ""
    public var focusProjectId: UUID? = nil
    public var focusTaskId: UUID? = nil
    public var focusTagIds: [UUID] = []
    public var focusIsBillable: Bool = false

    public func updateFocusIntent(
        description: String,
        projectId: UUID?,
        taskId: UUID?,
        tagIds: [UUID],
        isBillable: Bool
    ) {
        self.focusDescription = description
        self.focusProjectId = projectId
        self.focusTaskId = taskId
        self.focusTagIds = tagIds
        self.focusIsBillable = isBillable

        // Keep live linked active TimeEntry synchronized if user edits Details mid-session
        if isFocusSessionActive, let active = timerManager.activeEntry,
           active.pomodoroSessionId == activeSessionId || active.id == linkedTimeEntryId {
            let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                active.entryDescription = trimmed
            }
            active.projectId = projectId
            active.taskId = taskId
            active.tagIds = tagIds
            active.isBillable = isBillable
            timerManager.persistActiveEntryUpdate()
        }
        persistState()
    }

    // Live Countdown / Count-up
    public private(set) var remainingSeconds: TimeInterval = 25 * 60
    public var elapsedSeconds: TimeInterval {
        max(0, currentSessionDuration - remainingSeconds)
    }
    public var formattedRemainingTime: String {
        let total = max(0, Int(remainingSeconds.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
    public var formattedDisplayTime: String {
        let value = countUpMode ? elapsedSeconds : remainingSeconds
        let total = max(0, Int(value.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }

    public var currentSessionDuration: TimeInterval {
        switch sessionType {
        case .work: return workDuration
        case .shortBreak: return shortBreakDuration
        case .longBreak: return longBreakDuration
        }
    }

    public var progressPercentage: Double {
        let total = max(1.0, currentSessionDuration)
        let elapsed = total - remainingSeconds
        return min(1.0, max(0.0, elapsed / total))
    }

    // Wall-clock & Persistence Tracking
    private var sessionStartTime: Date?
    private var accumulatedSeconds: TimeInterval = 0
    private var tickTimer: Timer?
    private var sleepMonitor: SleepWakeMonitor?

    private let timerManager: TimerManager
    private let notificationManager: NotificationManager
    private let isInMemory: Bool
    private let nowProvider: () -> Date
    private let userDefaults: UserDefaults
    public private(set) var coordinator: PomodoroSessionCoordinator!

    public init(
        timerManager: TimerManager? = nil,
        notificationManager: NotificationManager? = nil,
        inMemory: Bool? = nil,
        nowProvider: @escaping () -> Date = { Date() },
        userDefaults: UserDefaults = .standard
    ) {
        let resolvedTimer = timerManager ?? TimerManager.shared
        self.timerManager = resolvedTimer
        self.notificationManager = notificationManager ?? NotificationManager.shared
        self.isInMemory = inMemory ?? resolvedTimer.isInMemoryStore
        self.nowProvider = nowProvider
        self.userDefaults = userDefaults
        self.coordinator = PomodoroSessionCoordinator(timerManager: resolvedTimer, pomodoroManager: self)

        if !self.isInMemory {
            loadConfig()
            setupSleepMonitor()
            restoreState()
        } else {
            resetCountdown()
        }
    }

    private func setupSleepMonitor() {
        self.sleepMonitor = SleepWakeMonitor(
            onSleep: { [weak self] in
                self?.updateTick()
            },
            onWake: { [weak self] in
                self?.updateTick()
            }
        )
    }

    // MARK: - Core Controls

    /// Starts or resumes the current session
    public func start(
        description: String? = nil,
        projectId: UUID? = nil,
        taskId: UUID? = nil,
        tagIds: [UUID]? = nil,
        isBillable: Bool? = nil,
        conflictPolicy: PomodoroSessionCoordinator.ExistingTimerConflictPolicy = .smartDefault
    ) {
        if isPaused {
            resume()
            return
        }
        if isRunning {
            return
        }

        let now = nowProvider()
        let syncResult = coordinator.handlePomodoroStart(
            at: now,
            description: description,
            projectId: projectId,
            taskId: taskId,
            tagIds: tagIds,
            isBillable: isBillable,
            conflictPolicy: conflictPolicy
        )

        self.activeSessionId = syncResult.sessionId
        self.linkedTimeEntryId = syncResult.linkedEntryId
        self.lastStopReason = nil
        self.isRunning = true
        self.isPaused = false
        self.sessionStartTime = now
        self.accumulatedSeconds = 0

        startTickTimer()
        updateTick()
        persistState()
    }

    public func pause() {
        guard isRunning && !isPaused else { return }
        let now = nowProvider()
        pauseInternal(at: now)
        coordinator.handlePaused(origin: .pomodoro, at: now)
    }

    internal func pauseFromCoordinator(at now: Date) {
        pauseInternal(at: now)
    }

    private func pauseInternal(at now: Date) {
        guard isRunning && !isPaused else { return }
        if let start = sessionStartTime {
            accumulatedSeconds += max(0, now.timeIntervalSince(start))
        }
        self.sessionStartTime = nil
        self.isPaused = true

        stopTickTimer()
        updateTick()
        persistState()
    }

    public func resume() {
        guard isRunning && isPaused else { return }
        let now = nowProvider()
        resumeInternal(at: now)
        coordinator.handleResumed(origin: .pomodoro, at: now)
    }

    internal func resumeFromCoordinator(at now: Date) {
        resumeInternal(at: now)
    }

    private func resumeInternal(at now: Date) {
        guard isRunning && isPaused else { return }
        self.sessionStartTime = now
        self.isPaused = false

        startTickTimer()
        updateTick()
        persistState()
    }

    /// Manually stops the current Pomodoro session early (interrupts without completing interval or transitioning to break).
    /// Synchronizes identically with pressing Stop in the normal timer bar.
    public func stop() {
        guard isRunning || isPaused else { return }
        coordinator.handleManualStop(origin: .pomodoro, at: nowProvider())
    }

    internal func updateLinkedIdentifiersFromCoordinator(sessionId: UUID?, entryId: UUID?) {
        self.activeSessionId = sessionId
        self.linkedTimeEntryId = entryId
        persistState()
    }

    internal func interruptFocusSessionFromCoordinator() {
        stopTickTimer()
        self.isRunning = false
        self.isPaused = false
        self.sessionStartTime = nil
        self.accumulatedSeconds = 0
        self.activeSessionId = nil
        self.linkedTimeEntryId = nil
        self.lastStopReason = .manuallyStopped
        self.sessionType = .work
        self.remainingSeconds = workDuration
        persistState()
    }

    public func skip() {
        let now = nowProvider()
        stopTickTimer()
        let sid = activeSessionId
        let lid = linkedTimeEntryId
        sessionStartTime = nil
        accumulatedSeconds = 0

        if sessionType == .work {
            // Explicit skip-to-break finalizes the productive entry once & increments cycle count
            _ = coordinator.finalizeFocusPhaseForTransition(sessionId: sid, linkedEntryId: lid, at: now)
            activeSessionId = nil
            linkedTimeEntryId = nil
            lastStopReason = .skippedPhase
            completedWorkSessions += 1
            transitionToBreak()
        } else {
            // Skip break directly into next idle work state without creating any TimeEntry
            lastStopReason = .skippedPhase
            transitionToWork()
        }

        persistState()
    }

    public func reset() {
        if isFocusSessionActive {
            coordinator.handleManualStop(origin: .pomodoro, at: nowProvider())
            return
        }
        stopTickTimer()
        self.isRunning = false
        self.isPaused = false
        self.sessionStartTime = nil
        self.accumulatedSeconds = 0
        self.activeSessionId = nil
        self.linkedTimeEntryId = nil
        self.lastStopReason = .manuallyStopped
        self.sessionType = .work
        self.remainingSeconds = workDuration

        persistState()
    }

    public func resetCycle() {
        if isFocusSessionActive {
            coordinator.handleManualStop(origin: .pomodoro, at: nowProvider())
        }
        self.completedWorkSessions = 0
        reset()
    }

    // MARK: - State Transitions & Countdown Logic

    public func updateTick() {
        guard isRunning else {
            resetCountdown()
            return
        }

        let now = nowProvider()
        let totalAllowed = currentSessionDuration
        let currentRunElapsed: TimeInterval = {
            guard !isPaused, let start = sessionStartTime else { return 0 }
            return max(0, now.timeIntervalSince(start))
        }()

        let totalElapsed = accumulatedSeconds + currentRunElapsed
        let remaining = max(0, totalAllowed - totalElapsed)
        self.remainingSeconds = remaining

        // Check completion
        if remaining <= 0 {
            let completionTime: Date = {
                guard sessionType == .work, let start = sessionStartTime else { return now }
                let needed = max(0, totalAllowed - accumulatedSeconds)
                return min(now, start.addingTimeInterval(needed))
            }()
            handleSessionCompleted(at: completionTime)
        }
    }

    private func handleSessionCompleted(at completionTime: Date) {
        stopTickTimer()
        let sid = activeSessionId
        let lid = linkedTimeEntryId
        sessionStartTime = nil
        accumulatedSeconds = 0

        if sessionType == .work {
            let shouldProceed = coordinator.finalizeFocusPhaseForTransition(
                sessionId: sid,
                linkedEntryId: lid,
                at: completionTime
            )
            guard shouldProceed else {
                activeSessionId = nil
                linkedTimeEntryId = nil
                return
            }

            activeSessionId = nil
            linkedTimeEntryId = nil
            lastStopReason = .completedNormally
            completedWorkSessions += 1

            let isLongBreak = (completedWorkSessions % targetIntervalCount == 0)
            let breakMinutes = Int((isLongBreak ? longBreakDuration : shortBreakDuration) / 60)

            if notificationsEnabled {
                notificationManager.sendNotification(
                    title: "Pomodoro Completed! 🍅",
                    subtitle: "Cycle: \(completedWorkSessions)/\(targetIntervalCount)",
                    body: "Great work! Time for a \(breakMinutes)-minute \(isLongBreak ? "long" : "short") break.",
                    playSound: soundEnabled
                )
            }

            transitionToBreak()
            if autoStartBreaks {
                start()
            }
        } else {
            lastStopReason = .completedNormally
            if notificationsEnabled {
                notificationManager.sendNotification(
                    title: "Break Over! ⚡️",
                    body: "Ready to jump into your next focus session?",
                    playSound: soundEnabled
                )
            }

            transitionToWork()
            if autoStartFocus {
                start()
            }
        }

        persistState()
    }

    private func transitionToBreak() {
        let isLong = (completedWorkSessions % targetIntervalCount == 0)
        self.sessionType = isLong ? .longBreak : .shortBreak
        self.remainingSeconds = isLong ? longBreakDuration : shortBreakDuration
        self.isRunning = false
        self.isPaused = false
    }

    private func transitionToWork() {
        self.sessionType = .work
        self.remainingSeconds = workDuration
        self.isRunning = false
        self.isPaused = false
    }

    private func resetCountdown() {
        self.remainingSeconds = currentSessionDuration
    }

    // MARK: - RunLoop Tick Timer

    private func startTickTimer() {
        stopTickTimer()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.tickTimer = timer
    }

    private func stopTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    // MARK: - State & Config Persistence

    private func persistConfig() {
        guard !isInMemory else { return }
        userDefaults.set(workDuration, forKey: "pomo_work_duration")
        userDefaults.set(shortBreakDuration, forKey: "pomo_short_break_duration")
        userDefaults.set(longBreakDuration, forKey: "pomo_long_break_duration")
        userDefaults.set(targetIntervalCount, forKey: "pomo_target_interval_count")
        userDefaults.set(autoStartBreaks, forKey: "pomo_auto_start_breaks")
        userDefaults.set(autoStartFocus, forKey: "pomo_auto_start_focus")
        userDefaults.set(countUpMode, forKey: "pomo_count_up_mode")
        userDefaults.set(notificationsEnabled, forKey: "pomo_notifications_enabled")
        userDefaults.set(soundEnabled, forKey: "pomo_sound_enabled")
    }

    private func loadConfig() {
        guard !isInMemory else { return }
        let wd = userDefaults.double(forKey: "pomo_work_duration")
        if wd > 0 { self.workDuration = wd }

        let sbd = userDefaults.double(forKey: "pomo_short_break_duration")
        if sbd > 0 { self.shortBreakDuration = sbd }

        let lbd = userDefaults.double(forKey: "pomo_long_break_duration")
        if lbd > 0 { self.longBreakDuration = lbd }

        let tic = userDefaults.integer(forKey: "pomo_target_interval_count")
        if tic > 0 { self.targetIntervalCount = tic }

        self.autoStartBreaks = userDefaults.bool(forKey: "pomo_auto_start_breaks")
        self.autoStartFocus = userDefaults.bool(forKey: "pomo_auto_start_focus")
        self.countUpMode = userDefaults.bool(forKey: "pomo_count_up_mode")
        if userDefaults.object(forKey: "pomo_notifications_enabled") != nil {
            self.notificationsEnabled = userDefaults.bool(forKey: "pomo_notifications_enabled")
        }
        if userDefaults.object(forKey: "pomo_sound_enabled") != nil {
            self.soundEnabled = userDefaults.bool(forKey: "pomo_sound_enabled")
        }
    }

    private func persistState() {
        guard !isInMemory else { return }

        if isRunning || isPaused {
            let snapshot = PomodoroSessionSnapshot(
                sessionId: activeSessionId,
                linkedTimeEntryId: linkedTimeEntryId,
                sessionType: sessionType.rawValue,
                isRunning: isRunning,
                isPaused: isPaused,
                sessionStartTime: sessionStartTime,
                accumulatedSeconds: accumulatedSeconds,
                completedWorkSessions: completedWorkSessions,
                focusDescription: focusDescription,
                focusProjectId: focusProjectId,
                focusTaskId: focusTaskId,
                focusTagIds: focusTagIds,
                focusIsBillable: focusIsBillable,
                workDuration: workDuration
            )
            timerManager.store.savePomodoroSessionSnapshot(snapshot)
        } else {
            timerManager.store.savePomodoroSessionSnapshot(nil)
        }

        userDefaults.set(isRunning, forKey: "pomo_isRunning")
        userDefaults.set(isPaused, forKey: "pomo_isPaused")
        userDefaults.set(sessionType.rawValue, forKey: "pomo_sessionType")
        userDefaults.set(completedWorkSessions, forKey: "pomo_completedSessions")
        userDefaults.set(sessionStartTime?.timeIntervalSince1970 ?? 0, forKey: "pomo_sessionStartTime")
        userDefaults.set(accumulatedSeconds, forKey: "pomo_accumulatedSeconds")
        userDefaults.set(activeSessionId?.uuidString, forKey: "pomo_activeSessionId")
        userDefaults.set(linkedTimeEntryId?.uuidString, forKey: "pomo_linkedTimeEntryId")
    }

    private func restoreState() {
        guard !isInMemory else { return }

        if let snapshot = timerManager.store.activePomodoroSession {
            if let snapshotWork = snapshot.workDuration, snapshotWork > 0 {
                self.workDuration = snapshotWork
            }
            self.isRunning = snapshot.isRunning
            self.isPaused = snapshot.isPaused
            self.completedWorkSessions = snapshot.completedWorkSessions
            if let st = SessionType(rawValue: snapshot.sessionType) {
                self.sessionType = st
            }
            self.sessionStartTime = snapshot.sessionStartTime
            self.accumulatedSeconds = snapshot.accumulatedSeconds
            self.activeSessionId = snapshot.sessionId
            self.linkedTimeEntryId = snapshot.linkedTimeEntryId
            self.focusDescription = snapshot.focusDescription
            self.focusProjectId = snapshot.focusProjectId
            self.focusTaskId = snapshot.focusTaskId
            self.focusTagIds = snapshot.focusTagIds
            self.focusIsBillable = snapshot.focusIsBillable
        } else {
            self.completedWorkSessions = userDefaults.integer(forKey: "pomo_completedSessions")
            if let rawType = userDefaults.string(forKey: "pomo_sessionType"),
               let st = SessionType(rawValue: rawType) {
                self.sessionType = st
            }
            let wasRunning = userDefaults.bool(forKey: "pomo_isRunning")
            let wasPaused = userDefaults.bool(forKey: "pomo_isPaused")

            // Only restore legacy UserDefaults work session if an uncompleted linked/matching entry still exists
            if wasRunning || wasPaused {
                if self.sessionType != .work || timerManager.activeEntry != nil {
                    self.isRunning = wasRunning
                    self.isPaused = wasPaused
                    let startEpoch = userDefaults.double(forKey: "pomo_sessionStartTime")
                    self.sessionStartTime = startEpoch > 0 ? Date(timeIntervalSince1970: startEpoch) : nil
                    self.accumulatedSeconds = userDefaults.double(forKey: "pomo_accumulatedSeconds")
                    if let sidStr = userDefaults.string(forKey: "pomo_activeSessionId") {
                        self.activeSessionId = UUID(uuidString: sidStr)
                    }
                    if let lidStr = userDefaults.string(forKey: "pomo_linkedTimeEntryId") {
                        self.linkedTimeEntryId = UUID(uuidString: lidStr)
                    }
                } else {
                    self.isRunning = false
                    self.isPaused = false
                    self.sessionStartTime = nil
                    self.accumulatedSeconds = 0
                }
            }
        }

        // Verify work-session consistency across restart so we never orphan or duplicate entries
        if (isRunning || isPaused) && sessionType == .work {
            if let active = timerManager.activeEntry {
                let idMatch = (linkedTimeEntryId == active.id)
                    || (activeSessionId != nil && active.pomodoroSessionId == activeSessionId)
                    || (active.pomodoroSessionId == nil && linkedTimeEntryId == nil)
                if idMatch {
                    if self.activeSessionId == nil {
                        self.activeSessionId = active.pomodoroSessionId ?? UUID()
                    }
                    if active.pomodoroSessionId != self.activeSessionId {
                        active.pomodoroSessionId = self.activeSessionId
                        timerManager.persistActiveEntryUpdate()
                    }
                    self.linkedTimeEntryId = active.id
                    if timerManager.isPaused && !self.isPaused {
                        self.isPaused = true
                        self.sessionStartTime = nil
                    } else if !timerManager.isPaused && self.isPaused {
                        timerManager.pauseFromCoordinator(at: nowProvider())
                    }
                } else {
                    interruptFocusSessionFromCoordinator()
                    return
                }
            } else {
                // Linked entry already stopped/deleted before relaunch -> clear stale work session cleanly
                interruptFocusSessionFromCoordinator()
                return
            }
        }

        if isRunning {
            updateTick()
            if isRunning && !isPaused {
                startTickTimer()
            }
        } else {
            resetCountdown()
        }
    }
}
