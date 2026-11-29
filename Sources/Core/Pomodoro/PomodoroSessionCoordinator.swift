import Foundation

/// Persisted snapshot of an active/paused Pomodoro session stored alongside time entries
/// for clean restart rehydration without duplicating active `TimeEntry` records.
public struct PomodoroSessionSnapshot: Codable, Equatable {
    public var sessionId: UUID?
    public var linkedTimeEntryId: UUID?
    public var sessionType: String
    public var isRunning: Bool
    public var isPaused: Bool
    public var sessionStartTime: Date?
    public var accumulatedSeconds: TimeInterval
    public var completedWorkSessions: Int
    public var focusDescription: String
    public var focusProjectId: UUID?
    public var focusTaskId: UUID?
    public var focusTagIds: [UUID]
    public var focusIsBillable: Bool
    public var workDuration: TimeInterval?

    public init(
        sessionId: UUID? = nil,
        linkedTimeEntryId: UUID? = nil,
        sessionType: String = "Focus Session",
        isRunning: Bool = false,
        isPaused: Bool = false,
        sessionStartTime: Date? = nil,
        accumulatedSeconds: TimeInterval = 0,
        completedWorkSessions: Int = 0,
        focusDescription: String = "",
        focusProjectId: UUID? = nil,
        focusTaskId: UUID? = nil,
        focusTagIds: [UUID] = [],
        focusIsBillable: Bool = false,
        workDuration: TimeInterval? = nil
    ) {
        self.sessionId = sessionId
        self.linkedTimeEntryId = linkedTimeEntryId
        self.sessionType = sessionType
        self.isRunning = isRunning
        self.isPaused = isPaused
        self.sessionStartTime = sessionStartTime
        self.accumulatedSeconds = accumulatedSeconds
        self.completedWorkSessions = completedWorkSessions
        self.focusDescription = focusDescription
        self.focusProjectId = focusProjectId
        self.focusTaskId = focusTaskId
        self.focusTagIds = focusTagIds
        self.focusIsBillable = focusIsBillable
        self.workDuration = workDuration
    }
}

/// Bidirectional event coordinator keeping `TimerManager` and `PomodoroManager`
/// strictly synchronized without circular singleton dependencies, duplicate saves,
/// or recursive stop/pause loops.
@MainActor
public final class PomodoroSessionCoordinator {

    public enum SyncOrigin {
        case pomodoro
        case normalTimer
        case system
    }

    public enum ExistingTimerConflictPolicy {
        /// Stops any conflicting unlinked timer cleanly before starting the new session;
        /// reuses an existing unlinked timer only if Pomodoro specifies no overriding intent.
        case smartDefault
        /// Attaches the existing running/paused normal timer to this Pomodoro focus session
        /// without overwriting user-entered metadata or creating overlapping entries.
        case reuseActiveEntry
        /// Cleanly stops & saves the existing normal timer at `now`, then starts a fresh
        /// non-overlapping linked Pomodoro `TimeEntry`.
        case stopPreviousAndStartNew
    }

    public weak var timerManager: TimerManager?
    public weak var pomodoroManager: PomodoroManager?

    /// Reentrancy lock preventing recursive stop/pause/resume feedback loops.
    private var isSynchronizing: Bool = false

    /// Tracks Pomodoro focus sessions that have already been finalized (stopped/completed),
    /// ensuring idempotent completion/stop semantics even under rapid repeated clicks.
    private var finalizedSessionIds: Set<UUID> = []

    public init(timerManager: TimerManager, pomodoroManager: PomodoroManager) {
        self.timerManager = timerManager
        self.pomodoroManager = pomodoroManager
        timerManager.pomodoroCoordinator = self
    }

    // MARK: - Shared Display Source of Truth

    /// Single source of truth for displaying time in the main timer bar, mini-timer,
    /// and menu bar popover. While a Pomodoro focus session is active (running or paused),
    /// returns Pomodoro's remaining countdown (`MM:SS`); otherwise preserves standard
    /// count-up `TimerManager` formatting.
    public static func topBarDisplayText(
        timerManager: TimerManager,
        pomodoro: PomodoroManager,
        compact: Bool = true
    ) -> String {
        if pomodoro.isFocusSessionActive {
            return pomodoro.formattedRemainingTime
        }
        return compact ? timerManager.compactFormattedDuration : timerManager.formattedDuration
    }

    // MARK: - Bidirectional Synchronization Events

    /// Starts or resumes a Pomodoro session and ensures `TimerManager` state matches cleanly.
    public func handlePomodoroStart(
        at now: Date,
        description: String?,
        projectId: UUID?,
        taskId: UUID?,
        tagIds: [UUID]?,
        isBillable: Bool?,
        conflictPolicy: ExistingTimerConflictPolicy
    ) -> (sessionId: UUID?, linkedEntryId: UUID?) {
        guard let pomo = pomodoroManager, let timer = timerManager else {
            return (nil, nil)
        }
        guard pomo.sessionType == .work else {
            // Break sessions NEVER track productive work in TimerManager.
            performSync {
                if timer.activeEntry != nil {
                    _ = timer.stopFromCoordinator(at: now)
                }
            }
            return (nil, nil)
        }

        let sessionId = UUID()
        var linkedId: UUID? = nil

        performSync {
            let trimmedExplicitDesc = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedFocusDesc = pomo.focusDescription.trimmingCharacters(in: .whitespacesAndNewlines)

            if let existing = timer.activeEntry {
                let shouldReuseExisting: Bool = {
                    switch conflictPolicy {
                    case .smartDefault:
                        let hasExplicitOverride = (!trimmedExplicitDesc.isEmpty && trimmedExplicitDesc != existing.entryDescription)
                            || (projectId != nil && projectId != existing.projectId)
                            || (taskId != nil && taskId != existing.taskId)
                        return !hasExplicitOverride
                    case .reuseActiveEntry:
                        return true
                    case .stopPreviousAndStartNew:
                        return false
                    }
                }()

                if shouldReuseExisting {
                    // Preserve user's existing entry without silently overwriting its description/project.
                    existing.pomodoroSessionId = sessionId
                    if existing.entryDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if !trimmedExplicitDesc.isEmpty {
                            existing.entryDescription = trimmedExplicitDesc
                        } else if !trimmedFocusDesc.isEmpty {
                            existing.entryDescription = trimmedFocusDesc
                        }
                    }
                    if existing.projectId == nil {
                        existing.projectId = projectId ?? pomo.focusProjectId
                        existing.taskId = taskId ?? pomo.focusTaskId
                    }
                    if existing.tagIds.isEmpty, let tags = tagIds, !tags.isEmpty {
                        existing.tagIds = tags
                    } else if existing.tagIds.isEmpty && !pomo.focusTagIds.isEmpty {
                        existing.tagIds = pomo.focusTagIds
                    }
                    if !existing.isBillable {
                        existing.isBillable = isBillable ?? pomo.focusIsBillable
                    }
                    if timer.isPaused {
                        timer.resumeFromCoordinator(at: now)
                    } else {
                        timer.persistActiveEntryUpdate()
                    }
                    linkedId = existing.id
                } else {
                    _ = timer.stopFromCoordinator(at: now)
                    let started = startLinkedTimerEntry(
                        on: timer,
                        pomo: pomo,
                        sessionId: sessionId,
                        at: now,
                        explicitDescription: trimmedExplicitDesc,
                        fallbackDescription: trimmedFocusDesc,
                        projectId: projectId,
                        taskId: taskId,
                        tagIds: tagIds,
                        isBillable: isBillable
                    )
                    linkedId = started.id
                }
            } else {
                let started = startLinkedTimerEntry(
                    on: timer,
                    pomo: pomo,
                    sessionId: sessionId,
                    at: now,
                    explicitDescription: trimmedExplicitDesc,
                    fallbackDescription: trimmedFocusDesc,
                    projectId: projectId,
                    taskId: taskId,
                    tagIds: tagIds,
                    isBillable: isBillable
                )
                linkedId = started.id
            }
        }

        return (sessionId, linkedId)
    }

    private func startLinkedTimerEntry(
        on timer: TimerManager,
        pomo: PomodoroManager,
        sessionId: UUID,
        at now: Date,
        explicitDescription: String,
        fallbackDescription: String,
        projectId: UUID?,
        taskId: UUID?,
        tagIds: [UUID]?,
        isBillable: Bool?
    ) -> TimeEntry {
        let resolvedDesc: String
        if !explicitDescription.isEmpty {
            resolvedDesc = explicitDescription
        } else if !fallbackDescription.isEmpty {
            resolvedDesc = fallbackDescription
        } else {
            resolvedDesc = "Pomodoro Session"
        }

        let resolvedProjectId = projectId ?? pomo.focusProjectId ?? timer.retainedProjectId
        let resolvedTaskId = taskId ?? pomo.focusTaskId ?? timer.retainedTaskId
        let resolvedTags = tagIds ?? (!pomo.focusTagIds.isEmpty ? pomo.focusTagIds : timer.retainedTagIds)
        let resolvedBillable = isBillable ?? (pomo.focusProjectId != nil || projectId != nil ? pomo.focusIsBillable : timer.retainedIsBillable)

        return timer.startFromCoordinator(
            description: resolvedDesc,
            projectId: resolvedProjectId,
            taskId: resolvedTaskId,
            tagIds: resolvedTags,
            isBillable: resolvedBillable,
            pomodoroSessionId: sessionId,
            at: now
        )
    }

    /// Synchronizes Pause between Pomodoro and TimerManager at the exact same timestamp.
    public func handlePaused(origin: SyncOrigin, at now: Date) {
        guard !isSynchronizing else { return }
        guard let pomo = pomodoroManager, let timer = timerManager else { return }

        performSync {
            switch origin {
            case .pomodoro:
                if pomo.sessionType == .work, timer.isRunning && !timer.isPaused {
                    timer.pauseFromCoordinator(at: now)
                }
            case .normalTimer:
                if pomo.isFocusSessionActive && !pomo.isPaused {
                    pomo.pauseFromCoordinator(at: now)
                }
            case .system:
                break
            }
        }
    }

    /// Synchronizes Resume between Pomodoro and TimerManager at the exact same timestamp.
    public func handleResumed(origin: SyncOrigin, at now: Date) {
        guard !isSynchronizing else { return }
        guard let pomo = pomodoroManager, let timer = timerManager else { return }

        performSync {
            switch origin {
            case .pomodoro:
                guard pomo.sessionType == .work else { return }
                if timer.isPaused {
                    timer.resumeFromCoordinator(at: now)
                } else if timer.activeEntry == nil {
                    // Preserve focus intent if somehow unlinked, never hardcode over entered intent.
                    let sessionId = pomo.activeSessionId ?? UUID()
                    let fallbackDesc = pomo.focusDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                    let entry = timer.startFromCoordinator(
                        description: fallbackDesc.isEmpty ? "Pomodoro Session" : fallbackDesc,
                        projectId: pomo.focusProjectId ?? timer.retainedProjectId,
                        taskId: pomo.focusTaskId ?? timer.retainedTaskId,
                        tagIds: pomo.focusTagIds.isEmpty ? timer.retainedTagIds : pomo.focusTagIds,
                        isBillable: pomo.focusProjectId != nil ? pomo.focusIsBillable : timer.retainedIsBillable,
                        pomodoroSessionId: sessionId,
                        at: now
                    )
                    pomo.updateLinkedIdentifiersFromCoordinator(sessionId: sessionId, entryId: entry.id)
                }
            case .normalTimer:
                if pomo.isFocusSessionActive && pomo.isPaused {
                    pomo.resumeFromCoordinator(at: now)
                }
            case .system:
                break
            }
        }
    }

    /// Synchronizes manual early Stop from either the normal timer bar/menu bar or Pomodoro UI.
    /// Guarantees single-save idempotency and identical final state.
    public func handleManualStop(origin: SyncOrigin, at now: Date, stoppedEntry: TimeEntry? = nil) {
        guard !isSynchronizing else { return }
        guard let pomo = pomodoroManager, let timer = timerManager else { return }

        performSync {
            switch origin {
            case .normalTimer:
                guard pomo.isFocusSessionActive else { return }
                let linkedMatch: Bool = {
                    if let sid = pomo.activeSessionId, let entrySid = stoppedEntry?.pomodoroSessionId {
                        return sid == entrySid
                    }
                    if let linkedId = pomo.linkedTimeEntryId, let entryId = stoppedEntry?.id {
                        return linkedId == entryId
                    }
                    return true
                }()
                guard linkedMatch else { return }
                if let sid = pomo.activeSessionId {
                    finalizedSessionIds.insert(sid)
                }
                pomo.interruptFocusSessionFromCoordinator()

            case .pomodoro:
                if let sid = pomo.activeSessionId {
                    guard finalizedSessionIds.insert(sid).inserted else {
                        pomo.interruptFocusSessionFromCoordinator()
                        return
                    }
                }
                let wasWorkPhase = (pomo.sessionType == .work)
                let expectedEntryId = pomo.linkedTimeEntryId
                let expectedSessionId = pomo.activeSessionId

                pomo.interruptFocusSessionFromCoordinator()

                if wasWorkPhase, let active = timer.activeEntry {
                    let isLinked = (expectedEntryId == active.id)
                        || (expectedSessionId != nil && active.pomodoroSessionId == expectedSessionId)
                        || (active.pomodoroSessionId == nil && expectedEntryId == nil)
                    if isLinked {
                        _ = timer.stopFromCoordinator(at: now)
                    }
                }

            case .system:
                if let sid = pomo.activeSessionId {
                    finalizedSessionIds.insert(sid)
                }
                pomo.interruptFocusSessionFromCoordinator()
                if timer.activeEntry != nil {
                    _ = timer.stopFromCoordinator(at: now)
                }
            }
        }
    }

    /// Synchronizes natural focus completion (countdown reached 0) or explicit Skip.
    /// Ensures productive `TimeEntry` is finalized once and never active during break.
    @discardableResult
    public func finalizeFocusPhaseForTransition(
        sessionId: UUID?,
        linkedEntryId: UUID?,
        at completionTime: Date
    ) -> Bool {
        if let sid = sessionId {
            guard finalizedSessionIds.insert(sid).inserted else {
                return false
            }
        }
        guard let timer = timerManager else { return true }
        performSync {
            if let active = timer.activeEntry {
                let matches = (linkedEntryId == active.id)
                    || (sessionId != nil && active.pomodoroSessionId == sessionId)
                    || (sessionId == nil && linkedEntryId == nil)
                if matches {
                    _ = timer.stopFromCoordinator(at: completionTime)
                }
            }
        }
        return true
    }

    /// Called when an active timer entry is discarded (deleted) from normal UI.
    public func handleTimerDiscarded(discardedEntry: TimeEntry) {
        guard !isSynchronizing else { return }
        guard let pomo = pomodoroManager, pomo.isFocusSessionActive else { return }

        let linkedMatch = (pomo.activeSessionId != nil && discardedEntry.pomodoroSessionId == pomo.activeSessionId)
            || (pomo.linkedTimeEntryId == discardedEntry.id)
        guard linkedMatch else { return }

        performSync {
            if let sid = pomo.activeSessionId {
                finalizedSessionIds.insert(sid)
            }
            pomo.interruptFocusSessionFromCoordinator()
        }
    }

    private func performSync(_ work: () -> Void) {
        isSynchronizing = true
        defer { isSynchronizing = false }
        work()
    }
}
