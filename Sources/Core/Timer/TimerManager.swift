import Foundation
import Observation

@Observable
@MainActor
public final class TimerManager {
    public static let shared = TimerManager(store: PersistenceStore.shared)

    public private(set) var activeEntry: TimeEntry?
    public private(set) var currentDuration: TimeInterval = 0
    public private(set) var formattedDuration: String = "00:00:00"
    public private(set) var compactFormattedDuration: String = "0:00:00"
    public private(set) var isPaused: Bool = false
    /// Shared single timestamp snapshot updated on every tick so timer & live analytics stay aligned.
    public private(set) var lastTickTimestamp: Date

    public var isRunning: Bool {
        activeEntry != nil && !isPaused
    }

    // Retained values for chained work on the same project (D-06)
    public var retainedProjectId: UUID?
    public var retainedTaskId: UUID?
    public var retainedTagIds: [UUID] = []
    public var retainedIsBillable: Bool = false

    public let store: PersistenceStore
    public var isInMemoryStore: Bool { store.isInMemory }
    private var sleepMonitor: SleepWakeMonitor?
    private var tickTimer: Timer?
    private let nowProvider: () -> Date

    /// Weak reference to the bidirectional Pomodoro session coordinator (prevents retain cycles).
    public weak var pomodoroCoordinator: PomodoroSessionCoordinator?

    /// Optional callback invoked whenever a timer session starts or resumes.
    /// Set by `IdleDetectionManager` to establish an idle-detection baseline without
    /// introducing a singleton initialisation cycle (D-IDLE-01).
    public var onTimerSessionStarted: ((Date) -> Void)?

    /// Optional callback invoked whenever the active timer stops or is discarded.
    public var onTimerSessionEnded: (() -> Void)?

    public init(store: PersistenceStore, nowProvider: @escaping () -> Date = { Date() }) {
        self.store = store
        self.nowProvider = nowProvider
        self.lastTickTimestamp = nowProvider()
        setupSleepMonitor()
        restoreActiveSession()
        applyDefaultProjectIfIdle()
    }

    /// Reads configured Default Project from UserDefaults if active/retained project is nil and store is not in-memory.
    public func applyDefaultProjectIfIdle(defaultProjectIdString: String? = nil) {
        guard activeEntry == nil, retainedProjectId == nil else { return }
        let resolvedIdStr: String?
        if let explicit = defaultProjectIdString {
            resolvedIdStr = explicit
        } else {
            guard !store.isInMemory else { return }
            resolvedIdStr = UserDefaults.standard.string(forKey: "defaultProjectId")
        }
        if let idStr = resolvedIdStr,
           let uuid = UUID(uuidString: idStr),
           let project = store.project(for: uuid),
           !project.isArchived {
            self.retainedProjectId = project.id
            if project.isBillableDefault {
                self.retainedIsBillable = true
            }
        }
    }

    private func setupSleepMonitor() {
        self.sleepMonitor = SleepWakeMonitor(
            onSleep: { [weak self] in
                self?.updateTick()
            },
            onWake: { [weak self] in
                self?.updateTick()
                if let self, !self.isPaused, self.activeEntry != nil {
                    self.startTickTimer()
                }
            }
        )
    }

    // MARK: - Timer Controls

    /// Starts a new active tracking session (TIMER-01)
    public func start(
        description: String = "",
        projectId: UUID? = nil,
        taskId: UUID? = nil,
        tagIds: [UUID] = [],
        isBillable: Bool = false
    ) {
        let now = nowProvider()
        // If a timer is already running (including a Pomodoro focus session), stop it cleanly first (D-10)
        if activeEntry != nil {
            _ = stopInternal(at: now, notifyCoordinator: true)
        }

        _ = startEntryInternal(
            description: description,
            projectId: projectId,
            taskId: taskId,
            tagIds: tagIds,
            isBillable: isBillable,
            pomodoroSessionId: nil,
            at: now
        )
    }

    @discardableResult
    internal func startFromCoordinator(
        description: String,
        projectId: UUID?,
        taskId: UUID?,
        tagIds: [UUID],
        isBillable: Bool,
        pomodoroSessionId: UUID?,
        at now: Date
    ) -> TimeEntry {
        if activeEntry != nil {
            _ = stopInternal(at: now, notifyCoordinator: false)
        }
        return startEntryInternal(
            description: description,
            projectId: projectId,
            taskId: taskId,
            tagIds: tagIds,
            isBillable: isBillable,
            pomodoroSessionId: pomodoroSessionId,
            at: now
        )
    }

    internal func persistActiveEntryUpdate() {
        guard let active = activeEntry else { return }
        active.updatedAt = nowProvider()
        store.saveTimeEntry(active)
    }

    @discardableResult
    private func startEntryInternal(
        description: String,
        projectId: UUID?,
        taskId: UUID?,
        tagIds: [UUID],
        isBillable: Bool,
        pomodoroSessionId: UUID?,
        at now: Date
    ) -> TimeEntry {
        let entry = TimeEntry(
            entryDescription: description,
            startDate: now,
            endDate: nil,
            accumulatedDuration: 0,
            isPaused: false,
            createdAt: now,
            updatedAt: now,
            projectId: projectId,
            taskId: taskId,
            tagIds: tagIds,
            isBillable: isBillable,
            pomodoroSessionId: pomodoroSessionId,
            segments: []
        )

        self.activeEntry = entry
        self.isPaused = false
        self.retainedProjectId = projectId
        self.retainedTaskId = taskId
        self.retainedTagIds = tagIds
        self.retainedIsBillable = isBillable

        store.saveTimeEntry(entry)
        updateTick(at: now)
        startTickTimer()
        onTimerSessionStarted?(entry.startDate)
        return entry
    }

    /// Pauses an active timer without losing accumulated duration (TIMER-02)
    public func pause() {
        let now = nowProvider()
        pauseInternal(at: now, notifyCoordinator: true)
    }

    internal func pauseFromCoordinator(at now: Date) {
        pauseInternal(at: now, notifyCoordinator: false)
    }

    private func pauseInternal(at now: Date, notifyCoordinator: Bool) {
        guard let entry = activeEntry, !isPaused else { return }

        let segStart = entry.currentSegmentStartDate
        let elapsedSinceStart = max(0, now.timeIntervalSince(segStart))
        entry.accumulatedDuration += elapsedSinceStart
        closeOpenSegment(on: entry, segStart: segStart, at: now)
        entry.isPaused = true
        entry.updatedAt = now

        self.isPaused = true
        stopTickTimer()
        updateTick(at: now)
        store.saveTimeEntry(entry)

        if notifyCoordinator {
            pomodoroCoordinator?.handlePaused(origin: .normalTimer, at: now)
        }
    }

    /// Resumes a paused timer session (TIMER-02)
    public func resume() {
        let now = nowProvider()
        resumeInternal(at: now, notifyCoordinator: true)
    }

    internal func resumeFromCoordinator(at now: Date) {
        resumeInternal(at: now, notifyCoordinator: false)
    }

    private func resumeInternal(at now: Date, notifyCoordinator: Bool) {
        guard let entry = activeEntry, isPaused else { return }

        // Preserve original `entry.startDate` so historical pre-midnight intervals remain immutable;
        // append a new open segment for the resumed run instead of resetting `startDate = now`.
        if let openIdx = entry.segments.lastIndex(where: { $0.endDate == nil }) {
            entry.segments[openIdx].startDate = now
        } else {
            entry.segments.append(TimeEntrySegment(startDate: now, endDate: nil))
        }
        entry.isPaused = false
        entry.updatedAt = now

        self.isPaused = false
        updateTick(at: now)
        startTickTimer()
        store.saveTimeEntry(entry)
        // Notify idle detection so idle readings before this resume are ignored (D-IDLE-01)
        onTimerSessionStarted?(now)

        if notifyCoordinator {
            pomodoroCoordinator?.handleResumed(origin: .normalTimer, at: now)
        }
    }

    /// Stops the timer and saves the completed TimeEntry (TIMER-03)
    @discardableResult
    public func stop() -> TimeEntry? {
        return stopInternal(at: nowProvider(), notifyCoordinator: true)
    }

    @discardableResult
    internal func stopFromCoordinator(at now: Date) -> TimeEntry? {
        return stopInternal(at: now, notifyCoordinator: false)
    }

    @discardableResult
    private func stopInternal(at now: Date, notifyCoordinator: Bool) -> TimeEntry? {
        guard let entry = activeEntry else { return nil }

        stopTickTimer()

        if !isPaused {
            let segStart = entry.currentSegmentStartDate
            let session = max(0, now.timeIntervalSince(segStart))
            entry.accumulatedDuration += session
            closeOpenSegment(on: entry, segStart: segStart, at: now)
        }

        entry.endDate = now
        entry.isPaused = false
        entry.updatedAt = now

        // Retain project & task for chaining (D-06)
        self.retainedProjectId = entry.projectId
        self.retainedTaskId = entry.taskId
        self.retainedTagIds = entry.tagIds
        self.retainedIsBillable = entry.isBillable

        store.saveTimeEntry(entry)

        let completed = entry
        self.activeEntry = nil
        self.isPaused = false
        self.currentDuration = 0
        self.formattedDuration = "00:00:00"
        self.compactFormattedDuration = "0:00:00"
        self.lastTickTimestamp = now
        onTimerSessionEnded?()

        if notifyCoordinator {
            pomodoroCoordinator?.handleManualStop(origin: .normalTimer, at: now, stoppedEntry: completed)
        }

        return completed
    }

    private func closeOpenSegment(on entry: TimeEntry, segStart: Date, at now: Date, createFirstIfEmpty: Bool = true) {
        if let openIdx = entry.segments.lastIndex(where: { $0.endDate == nil }) {
            let start = entry.segments[openIdx].startDate
            entry.segments[openIdx].endDate = max(start, now)
        } else if !entry.segments.isEmpty || createFirstIfEmpty {
            entry.segments.append(TimeEntrySegment(startDate: segStart, endDate: max(segStart, now)))
        }
    }

    /// Discards the active timer without saving a completed entry (D-08)
    public func discard() {
        guard let entry = activeEntry else { return }

        stopTickTimer()
        store.deleteTimeEntry(id: entry.id)

        self.activeEntry = nil
        self.isPaused = false
        self.currentDuration = 0
        self.formattedDuration = "00:00:00"
        self.compactFormattedDuration = "0:00:00"
        self.lastTickTimestamp = nowProvider()
        onTimerSessionEnded?()
        pomodoroCoordinator?.handleTimerDiscarded(discardedEntry: entry)
    }

    /// Continues tracking from a past entry with seamless auto-switch (TIMER-04, D-09, D-10, D-11, D-12)
    public func continueEntry(_ entry: TimeEntry) {
        start(
            description: entry.entryDescription,
            projectId: entry.projectId,
            taskId: entry.taskId,
            tagIds: entry.tagIds,
            isBillable: entry.isBillable
        )
    }

    /// Continues the most recently completed time entry (Cmd+O shortcut)
    public func continueLastEntry() {
        guard let last = store.timeEntries
            .filter({ $0.endDate != nil })
            .sorted(by: { $0.startDate > $1.startDate })
            .first else {
            return
        }
        continueEntry(last)
    }

    // MARK: - Rehydration / Auto-Restore (D-14)

    /// Restores any uncompleted running session from local storage on launch
    public func restoreActiveSession() {
        if let existingActive = store.timeEntries.first(where: { $0.endDate == nil }) {
            self.activeEntry = existingActive
            self.isPaused = existingActive.isPaused
            self.retainedProjectId = existingActive.projectId
            self.retainedTaskId = existingActive.taskId
            self.retainedTagIds = existingActive.tagIds
            self.retainedIsBillable = existingActive.isBillable

            updateTick()
            if !existingActive.isPaused {
                startTickTimer()
                // Baseline idle detection from "now" on launch so stale HID readings before
                // the user launched the app do not trigger an immediate idle sheet (D-IDLE-01)
                onTimerSessionStarted?(nowProvider())
            }
        }
    }

    // MARK: - RunLoop Tick Loop (D-15)

    private func startTickTimer() {
        stopTickTimer()
        // Align repeating tick ~15ms past each exact integer duration transition with minimal tolerance
        // so displayed seconds increment smoothly (1 -> 2 -> 3...) without boundary rounding skips.
        let fireDate: Date = {
            guard let entry = activeEntry else {
                return Date().addingTimeInterval(1.0)
            }
            let now = nowProvider()
            let current = TimeCalculator.calculateDuration(
                startDate: entry.currentSegmentStartDate,
                endDate: entry.endDate,
                accumulatedDuration: entry.accumulatedDuration,
                isPaused: isPaused,
                now: now
            )
            let nextWholeDelay = max(0.05, (floor(current) + 1.0) - current)
            return Date().addingTimeInterval(nextWholeDelay + 0.015)
        }()

        let timer = Timer(fire: fireDate, interval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateTick()
            }
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        self.tickTimer = timer
    }

    private func stopTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    public func updateTick() {
        updateTick(at: nowProvider())
    }

    public func updateTick(at now: Date) {
        self.lastTickTimestamp = now
        guard let entry = activeEntry else {
            self.currentDuration = 0
            self.formattedDuration = "00:00:00"
            self.compactFormattedDuration = "0:00:00"
            return
        }

        let duration = TimeCalculator.calculateDuration(
            startDate: entry.currentSegmentStartDate,
            endDate: entry.endDate,
            accumulatedDuration: entry.accumulatedDuration,
            isPaused: isPaused,
            now: now
        )

        self.currentDuration = duration
        self.formattedDuration = TimeCalculator.formatDuration(duration)
        self.compactFormattedDuration = TimeCalculator.formatCompactDuration(duration)
    }
}
