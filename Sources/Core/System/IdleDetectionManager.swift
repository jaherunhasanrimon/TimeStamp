import Foundation
import Observation
import CoreGraphics
import OSLog

/// Immutable telemetry snapshot for live verification and debugging of idle detection.
/// Contains zero sensitive information (no keystroke contents, screenshots, app names, or entry descriptions).
public struct IdleDiagnosticsSnapshot: Equatable, Sendable {
    public let timestamp: Date
    public let isEnabled: Bool
    public let isTimerRunning: Bool
    public let isTimerPaused: Bool
    public let isSystemAsleep: Bool
    public let isPromptPresented: Bool
    public let queriedEventTypeRawValue: UInt32
    public let rawAnyInputIdleSeconds: TimeInterval
    public let mouseMoveIdleSeconds: TimeInterval?
    public let mouseClickIdleSeconds: TimeInterval?
    public let keyDownIdleSeconds: TimeInterval?
    public let scrollIdleSeconds: TimeInterval?
    public let timerSessionStart: Date?
    public let effectiveSessionFloor: Date?
    public let effectiveIdleSeconds: TimeInterval
    public let thresholdMinutes: Int
    public let thresholdSeconds: TimeInterval
    public let considersUserIdle: Bool
    public let detectedIdleSeconds: TimeInterval
    public let idleStartedAt: Date?
    public let decisionReason: String
}

/// Detects keyboard, mouse, scroll, and tablet inactivity via CoreGraphics HID idle timer
/// (`CGEventSource.secondsSinceLastEventType` with `kCGAnyInputEventType`).
/// Requires zero Accessibility, Input Monitoring, or Screen Recording permissions.
@Observable
@MainActor
public final class IdleDetectionManager {
    public static let shared = IdleDetectionManager(
        store: PersistenceStore.shared,
        timerManager: TimerManager.shared,
        isInMemory: false
    )

    /// CoreGraphics `kCGAnyInputEventType` (`((CGEventType)(~0))`, rawValue `0xFFFFFFFF`).
    ///
    /// Apple's `CGEventTypes.h` defines `#define kCGAnyInputEventType ((CGEventType)(~0))`.
    /// Swift's Clang importer does not synthesize a named `kCGAnyInputEventType` constant from
    /// that C macro, so we construct the exact bit-pattern explicitly (`~0 as UInt32`).
    /// Using `.null` (`rawValue == 0`) was a critical defect because null events are never posted
    /// on user input, causing the idle counter to climb continuously across active Mac usage.
    public static let anyInputEventType: CGEventType = CGEventType(rawValue: ~0 as UInt32)!

    private static let logger = Logger(subsystem: "com.timestamp.desktop", category: "IdleDetection")
    private static let maxInMemoryLogs = 120
    private static let maxLogFileBytes = 256 * 1024

    public var isEnabled: Bool {
        didSet {
            persistSettings()
            recordDiagnosticLog("CONFIG isEnabled=\(isEnabled)")
        }
    }
    public var idleThresholdMinutes: Int {
        didSet {
            persistSettings()
            recordDiagnosticLog("CONFIG idleThresholdMinutes=\(idleThresholdMinutes)")
        }
    }

    public private(set) var isPromptPresented: Bool = false
    public private(set) var detectedIdleSeconds: TimeInterval = 0
    public private(set) var idleStartedAt: Date? = nil
    public private(set) var affectedEntryDescription: String = ""
    public private(set) var isSystemAsleep: Bool = false

    /// Most recent idle evaluation / diagnostic snapshot.
    public private(set) var latestDiagnostics: IdleDiagnosticsSnapshot? = nil

    /// Rolling in-memory diagnostic log lines (privacy-safe: numeric states & timestamps only).
    public private(set) var diagnosticLogs: [String] = []

    /// Path to persistent diagnostic log inside `~/Library/Logs/TimeStamp/` when running live.
    public let diagnosticLogFileURL: URL?

    private let store: PersistenceStore
    private let timerManager: TimerManager
    private let isInMemory: Bool
    private let inputEventIdleProvider: (CGEventType) -> TimeInterval
    private let usesSystemCoreGraphics: Bool
    private var monitorTimer: Timer?
    private var sleepMonitor: SleepWakeMonitor?

    /// Tracks when the most recent timer session began. Any HID idle seconds that
    /// predate this timestamp are excluded so stale system inactivity cannot trigger a false prompt.
    private var timerSessionStartedAt: Date? = nil

    /// Tracks when the Mac last woke from system sleep so sleep downtime cannot generate
    /// a false idle reading upon wake.
    private var lastWakeAt: Date? = nil

    /// Tracks when the user acknowledged/resolved an idle prompt (e.g., Keep idle time)
    /// so the acknowledged window isn't immediately re-triggered.
    private var lastResolutionAt: Date? = nil

    public init(
        store: PersistenceStore,
        timerManager: TimerManager,
        isInMemory: Bool = false,
        idleSecondsProvider: (() -> TimeInterval)? = nil,
        inputEventIdleProvider: ((CGEventType) -> TimeInterval)? = nil
    ) {
        self.store = store
        self.timerManager = timerManager
        self.isInMemory = isInMemory

        if let inputEventIdleProvider {
            self.inputEventIdleProvider = inputEventIdleProvider
            self.usesSystemCoreGraphics = false
        } else if let idleSecondsProvider {
            self.inputEventIdleProvider = { _ in idleSecondsProvider() }
            self.usesSystemCoreGraphics = false
        } else {
            self.inputEventIdleProvider = { eventType in
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: eventType)
            }
            self.usesSystemCoreGraphics = true
        }

        if isInMemory || store.isInMemory {
            self.diagnosticLogFileURL = nil
            self.isEnabled = true
            self.idleThresholdMinutes = 10
            wireTimerCallbacks()
        } else {
            let logDir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)
                .first?
                .appendingPathComponent("Logs", isDirectory: true)
                .appendingPathComponent("TimeStamp", isDirectory: true)
            if let logDir {
                try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
                self.diagnosticLogFileURL = logDir.appendingPathComponent("idle-diagnostics.log")
            } else {
                self.diagnosticLogFileURL = nil
            }

            let defaults = UserDefaults.standard
            if defaults.object(forKey: "idleDetectionEnabled") != nil {
                self.isEnabled = defaults.bool(forKey: "idleDetectionEnabled")
            } else {
                self.isEnabled = true
            }
            let mins = defaults.integer(forKey: "idleThresholdMinutes")
            self.idleThresholdMinutes = mins > 0 ? mins : 10

            wireTimerCallbacks()
            if timerManager.isRunning {
                // App launched while an existing entry was restored; baseline from app launch time
                // so pre-launch HID idle never causes an immediate popup.
                self.timerSessionStartedAt = Date()
            }
            setupSleepMonitor()
            startMonitoring()
        }
    }

    private func persistSettings() {
        guard !isInMemory && !store.isInMemory else { return }
        UserDefaults.standard.set(isEnabled, forKey: "idleDetectionEnabled")
        UserDefaults.standard.set(idleThresholdMinutes, forKey: "idleThresholdMinutes")
    }

    private func wireTimerCallbacks() {
        timerManager.onTimerSessionStarted = { [weak self] date in
            self?.notifyTimerStarted(at: date)
        }
        timerManager.onTimerSessionEnded = { [weak self] in
            self?.notifyTimerEnded()
        }
    }

    private func setupSleepMonitor() {
        self.sleepMonitor = SleepWakeMonitor(
            onSleep: { [weak self] in
                self?.handleSystemWillSleep(at: Date())
            },
            onWake: { [weak self] in
                self?.handleSystemDidWake(at: Date())
            }
        )
    }

    public func startMonitoring() {
        stopMonitoring()
        wireTimerCallbacks()
        let timer = Timer(timeInterval: 15.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluateIdleState(now: Date())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        monitorTimer = timer
        recordDiagnosticLog("MONITOR started interval=15s eventType=kCGAnyInputEventType(0x\(String(Self.anyInputEventType.rawValue, radix: 16))) threshold=\(idleThresholdMinutes)m")
    }

    public func stopMonitoring() {
        monitorTimer?.invalidate()
        monitorTimer = nil
    }

    // MARK: - Timer & Power State Coordination

    /// Records the start (or resume) timestamp of the active tracking session so any HID
    /// inactivity predating the session is excluded from idle evaluation.
    public func notifyTimerStarted(at date: Date = Date()) {
        timerSessionStartedAt = date
        lastResolutionAt = nil
        if isPromptPresented {
            dismissPrompt(clearSessionBaseline: false)
        }
        recordDiagnosticLog("SESSION_START at=\(isoTimestamp(date))")
    }

    /// Clears session idle tracking state when the active timer stops or is discarded.
    public func notifyTimerEnded() {
        timerSessionStartedAt = nil
        lastResolutionAt = nil
        if isPromptPresented {
            dismissPrompt(clearSessionBaseline: true)
        }
        recordDiagnosticLog("SESSION_END")
    }

    /// Suspends idle triggering while macOS is asleep so sleep duration or DarkWake cycles
    /// do not synthesize false idle prompts.
    public func handleSystemWillSleep(at date: Date = Date()) {
        isSystemAsleep = true
        recordDiagnosticLog("POWER_SLEEP at=\(isoTimestamp(date))")
    }

    /// Advances the idle baseline to the wake timestamp so time spent asleep or pre-wake
    /// HID values cannot immediately trigger an idle alert upon waking.
    public func handleSystemDidWake(at date: Date = Date()) {
        isSystemAsleep = false
        lastWakeAt = date
        recordDiagnosticLog("POWER_WAKE at=\(isoTimestamp(date)) rawIdle=\(String(format: "%.2f", readRawAnyInputIdleSeconds()))s")
    }

    // MARK: - CoreGraphics Activity Measurement & Evaluation

    /// Reads elapsed seconds since the previous genuine input event (`kCGAnyInputEventType`).
    public func readRawAnyInputIdleSeconds() -> TimeInterval {
        sanitizeSeconds(inputEventIdleProvider(Self.anyInputEventType))
    }

    private func sanitizeSeconds(_ value: TimeInterval) -> TimeInterval {
        guard value.isFinite, value >= 0 else { return 0 }
        return value
    }

    private func computeSessionFloor(active: TimeEntry?) -> Date? {
        guard let active else { return timerSessionStartedAt }
        var floor = timerSessionStartedAt ?? active.startDate
        if let wake = lastWakeAt, wake > floor {
            floor = wake
        }
        if let res = lastResolutionAt, res > floor {
            floor = res
        }
        return floor
    }

    /// Builds a read-only diagnostic snapshot of current input activity, session floor,
    /// effective idle duration, and idle decision status without mutating prompt state.
    public func captureDiagnosticsSnapshot(now: Date = Date()) -> IdleDiagnosticsSnapshot {
        let rawAnyInput = readRawAnyInputIdleSeconds()
        let active = timerManager.activeEntry
        let isRunning = timerManager.isRunning
        let floor = computeSessionFloor(active: active)
        let thresholdSecs = TimeInterval(max(1, idleThresholdMinutes) * 60)

        let effectiveIdle: TimeInterval = {
            guard isRunning, let floor else { return 0 }
            let sinceFloor = max(0, now.timeIntervalSince(floor))
            return min(rawAnyInput, sinceFloor)
        }()

        let considersIdle = isEnabled && isRunning && !isSystemAsleep && (effectiveIdle >= thresholdSecs)

        let mouseMoveIdle = usesSystemCoreGraphics
            ? sanitizeSeconds(inputEventIdleProvider(.mouseMoved))
            : nil
        let mouseClickIdle = usesSystemCoreGraphics
            ? sanitizeSeconds(inputEventIdleProvider(.leftMouseDown))
            : nil
        let keyDownIdle = usesSystemCoreGraphics
            ? sanitizeSeconds(inputEventIdleProvider(.keyDown))
            : nil
        let scrollIdle = usesSystemCoreGraphics
            ? sanitizeSeconds(inputEventIdleProvider(.scrollWheel))
            : nil

        let reason: String
        if !isEnabled {
            reason = "DISABLED"
        } else if isSystemAsleep {
            reason = "SYSTEM_ASLEEP"
        } else if !isRunning || active == nil {
            reason = timerManager.isPaused ? "TIMER_PAUSED" : "TIMER_STOPPED"
        } else if isPromptPresented {
            reason = "PROMPT_ALREADY_PRESENTED"
        } else if considersIdle {
            reason = String(
                format: "TRIGGER_IDLE effective=%.1fs >= threshold=%.0fs (rawAnyInput=%.1fs, floorAge=%.1fs)",
                effectiveIdle,
                thresholdSecs,
                rawAnyInput,
                max(0, now.timeIntervalSince(floor ?? now))
            )
        } else {
            reason = String(
                format: "ACTIVE_BELOW_THRESHOLD effective=%.1fs < threshold=%.0fs (rawAnyInput=%.1fs, floorAge=%.1fs)",
                effectiveIdle,
                thresholdSecs,
                rawAnyInput,
                max(0, now.timeIntervalSince(floor ?? now))
            )
        }

        return IdleDiagnosticsSnapshot(
            timestamp: now,
            isEnabled: isEnabled,
            isTimerRunning: isRunning,
            isTimerPaused: timerManager.isPaused,
            isSystemAsleep: isSystemAsleep,
            isPromptPresented: isPromptPresented,
            queriedEventTypeRawValue: Self.anyInputEventType.rawValue,
            rawAnyInputIdleSeconds: rawAnyInput,
            mouseMoveIdleSeconds: mouseMoveIdle,
            mouseClickIdleSeconds: mouseClickIdle,
            keyDownIdleSeconds: keyDownIdle,
            scrollIdleSeconds: scrollIdle,
            timerSessionStart: timerSessionStartedAt ?? active?.startDate,
            effectiveSessionFloor: floor,
            effectiveIdleSeconds: effectiveIdle,
            thresholdMinutes: idleThresholdMinutes,
            thresholdSeconds: thresholdSecs,
            considersUserIdle: considersIdle,
            detectedIdleSeconds: detectedIdleSeconds,
            idleStartedAt: idleStartedAt,
            decisionReason: reason
        )
    }

    /// Evaluates current system HID inactivity (`kCGAnyInputEventType`) against the configured
    /// threshold when a timer is actively running.
    ///
    /// Key invariants:
    /// 1. Uses `kCGAnyInputEventType` (`~0` / `0xFFFFFFFF`), never `.null`.
    /// 2. Caps idle duration to time elapsed since the effective session baseline
    ///    (`max(timerSessionStartedAt ?? active.startDate, lastWakeAt, lastResolutionAt)`),
    ///    preventing pre-start, sleep, or already-resolved idle from triggering falsely.
    /// 3. Computes `idleStartedAt = max(active.startDate, now - effectiveIdleSeconds)` so idle
    ///    duration always reflects time since the last input event, not total timer runtime.
    public func evaluateIdleState(now: Date = Date()) {
        let snapshot = captureDiagnosticsSnapshot(now: now)
        self.latestDiagnostics = snapshot

        guard snapshot.isEnabled else { return }
        guard !snapshot.isSystemAsleep else {
            logDiagnostics(snapshot)
            return
        }
        guard timerManager.isRunning, let active = timerManager.activeEntry else { return }
        guard !isPromptPresented else { return }

        if snapshot.considersUserIdle {
            let calculatedIdleStart = now.addingTimeInterval(-snapshot.effectiveIdleSeconds)
            self.idleStartedAt = max(active.startDate, calculatedIdleStart)
            self.detectedIdleSeconds = max(0, now.timeIntervalSince(self.idleStartedAt ?? now))
            self.affectedEntryDescription = active.entryDescription.isEmpty ? "Running timer" : active.entryDescription
            self.isPromptPresented = true

            let updated = captureDiagnosticsSnapshot(now: now)
            self.latestDiagnostics = updated
            logDiagnostics(updated, forcePrefix: "PROMPT_TRIGGERED")
        } else {
            logDiagnostics(snapshot)
        }
    }

    // MARK: - Resolution Actions

    /// Action 1: Keep all idle time as part of the current running entry.
    public func keepIdleTime(now: Date = Date()) {
        lastResolutionAt = now
        recordDiagnosticLog("ACTION keepIdleTime floorAdvancedTo=\(isoTimestamp(now))")
        dismissPrompt(clearSessionBaseline: false)
    }

    /// Action 2: Discard idle time by stopping the entry at when inactivity started.
    public func discardIdleTime(now: Date = Date()) {
        guard let active = timerManager.activeEntry else {
            dismissPrompt(clearSessionBaseline: true)
            return
        }
        let cutoff = clampCutoff(idleStartedAt ?? now, active: active, now: now)
        let activeDesc = active.entryDescription
        let projId = active.projectId
        let taskId = active.taskId
        let tagIds = active.tagIds
        let isBillable = active.isBillable
        let origStart = active.startDate
        let trimmedSegments: [TimeEntrySegment] = active.segments.compactMap { seg in
            guard seg.startDate < cutoff else { return nil }
            let segEnd = seg.endDate.map { min($0, cutoff) } ?? cutoff
            guard segEnd > seg.startDate else { return nil }
            return TimeEntrySegment(startDate: seg.startDate, endDate: segEnd)
        }
        let preCutoffDuration = active.effectiveDuration(at: cutoff)

        recordDiagnosticLog("ACTION discardIdleTime preCutoff=\(String(format: "%.1fs", preCutoffDuration))")
        timerManager.discard()
        if preCutoffDuration >= 1.0 {
            let trimmedStart = trimmedSegments.isEmpty
                ? min(origStart, cutoff.addingTimeInterval(-preCutoffDuration))
                : origStart
            let trimmed = TimeEntry(
                entryDescription: activeDesc,
                startDate: trimmedStart,
                endDate: cutoff,
                accumulatedDuration: preCutoffDuration,
                projectId: projId,
                taskId: taskId,
                tagIds: tagIds,
                isBillable: isBillable,
                segments: trimmedSegments
            )
            store.saveTimeEntry(trimmed)
        }
        dismissPrompt(clearSessionBaseline: true)
    }

    /// Action 3: Discard idle time and immediately start a fresh timer from now.
    public func discardIdleTimeAndContinue(now: Date = Date()) {
        guard let active = timerManager.activeEntry else {
            dismissPrompt(clearSessionBaseline: true)
            return
        }
        let desc = active.entryDescription
        let projId = active.projectId
        let taskId = active.taskId
        let tagIds = active.tagIds
        let isBillable = active.isBillable

        discardIdleTime(now: now)
        timerManager.start(
            description: desc,
            projectId: projId,
            taskId: taskId,
            tagIds: tagIds,
            isBillable: isBillable
        )
    }

    /// Action 4: End current work at idle start, save idle period as its own separate entry, and continue tracking.
    public func addIdleTimeAsNewEntry(idleDescription: String = "Away / Meeting", now: Date = Date()) {
        guard let active = timerManager.activeEntry else {
            dismissPrompt(clearSessionBaseline: true)
            return
        }
        let cutoff = clampCutoff(idleStartedAt ?? now, active: active, now: now)
        let desc = active.entryDescription
        let projId = active.projectId
        let taskId = active.taskId
        let tagIds = active.tagIds
        let isBillable = active.isBillable

        discardIdleTime(now: now)
        let idleDur = max(60.0, now.timeIntervalSince(cutoff))
        let awayEntry = TimeEntry(
            entryDescription: idleDescription,
            startDate: cutoff,
            endDate: cutoff.addingTimeInterval(idleDur),
            accumulatedDuration: idleDur,
            projectId: nil,
            isBillable: false
        )
        store.saveTimeEntry(awayEntry)

        timerManager.start(
            description: desc,
            projectId: projId,
            taskId: taskId,
            tagIds: tagIds,
            isBillable: isBillable
        )
    }

    public func dismissPrompt() {
        if isPromptPresented {
            lastResolutionAt = Date()
        }
        dismissPrompt(clearSessionBaseline: false)
    }

    private func dismissPrompt(clearSessionBaseline: Bool) {
        isPromptPresented = false
        detectedIdleSeconds = 0
        idleStartedAt = nil
        if clearSessionBaseline {
            timerSessionStartedAt = nil
            lastResolutionAt = nil
        }
    }

    public func clearDiagnosticLogs() {
        diagnosticLogs.removeAll()
        if let url = diagnosticLogFileURL {
            try? Data().write(to: url, options: .atomic)
        }
    }

    private func clampCutoff(_ candidate: Date, active: TimeEntry, now: Date) -> Date {
        min(now, max(active.startDate, candidate))
    }

    // MARK: - Diagnostic Logging Helpers

    private func isoTimestamp(_ date: Date) -> String {
        ISO8601DateFormatter.string(from: date, timeZone: .current, formatOptions: [.withInternetDateTime])
    }

    private func logDiagnostics(_ snapshot: IdleDiagnosticsSnapshot, forcePrefix: String? = nil) {
        let prefix = forcePrefix ?? "POLL"
        let startStr = snapshot.timerSessionStart.map { isoTimestamp($0) } ?? "none"
        let floorStr = snapshot.effectiveSessionFloor.map { isoTimestamp($0) } ?? "none"
        let breakdown: String = {
            guard let m = snapshot.mouseMoveIdleSeconds,
                  let c = snapshot.mouseClickIdleSeconds,
                  let k = snapshot.keyDownIdleSeconds,
                  let s = snapshot.scrollIdleSeconds else {
                return "input=mocked"
            }
            return String(format: "mouse=%.1fs click=%.1fs key=%.1fs scroll=%.1fs", m, c, k, s)
        }()
        let line = String(
            format: "%@ | enabled=%@ running=%@ asleep=%@ prompt=%@ rawAnyInput=%.2fs (%@) | sessionStart=%@ floor=%@ effectiveIdle=%.2fs threshold=%dm(%.0fs) | %@",
            prefix,
            snapshot.isEnabled ? "true" : "false",
            snapshot.isTimerRunning ? "true" : "false",
            snapshot.isSystemAsleep ? "true" : "false",
            snapshot.isPromptPresented ? "true" : "false",
            snapshot.rawAnyInputIdleSeconds,
            breakdown,
            startStr,
            floorStr,
            snapshot.effectiveIdleSeconds,
            snapshot.thresholdMinutes,
            snapshot.thresholdSeconds,
            snapshot.decisionReason
        )
        recordDiagnosticLog(line, timestamp: snapshot.timestamp)
    }

    private func recordDiagnosticLog(_ message: String, timestamp: Date = Date()) {
        let formatted = "[\(isoTimestamp(timestamp))] \(message)"
        Self.logger.info("\(formatted, privacy: .public)")

        diagnosticLogs.insert(formatted, at: 0)
        if diagnosticLogs.count > Self.maxInMemoryLogs {
            diagnosticLogs.removeLast(diagnosticLogs.count - Self.maxInMemoryLogs)
        }

        guard let url = diagnosticLogFileURL else { return }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int,
           size > Self.maxLogFileBytes {
            // Trim to keep diagnostic log tiny
            try? "[LOG TRUNCATED]\n".data(using: .utf8)?.write(to: url, options: .atomic)
        }
        guard let lineData = (formatted + "\n").data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: lineData)
        } else {
            try? lineData.write(to: url, options: .atomic)
        }
    }
}
