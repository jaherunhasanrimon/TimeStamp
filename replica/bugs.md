# QA Bug Tracker: TimeStamp macOS Application

## Confirmed & Resolved Bugs

### BUG-01 [Severity S1 - Data Integrity] Duration Doubling on Stopped Entries
- **Symptom**: Stopped time entries reported double their actual tracked time (e.g. 1 hour reported as 2 hours, 3 hours reported as 6 hours).
- **Root Cause**: In `Sources/Models/TimeEntry.swift`, `effectiveDuration` calculated `accumulatedDuration + max(0, (endDate ?? Date()).timeIntervalSince(startDate))`. For stopped entries where `accumulatedDuration` was already saved as `(endDate - startDate)`, this added the duration twice ($T + T = 2T$).
- **Fix**: In `TimeEntry.swift`, `effectiveDuration` now checks `if let endDate = endDate`. If `accumulatedDuration > 0`, it returns `accumulatedDuration` directly.
- **Verification**: Regression test `TC-09` in `qa_audit_runner.swift` and `Tests/GoalsAndStorageRepairTests.swift`.

### BUG-02 [Severity S1 - Data Integrity] False 6h 20m Tracked Time on Fresh Installs
- **Symptom**: New application installations launched with pre-populated fake tracked time and mock goals.
- **Root Cause**: `PersistenceStore.init(inMemory: false)` called `seedSampleGoalsIfNeeded()`, injecting 4 sample goals on clean launch.
- **Fix**: Removed `seedSampleGoalsIfNeeded()` from `init`. Fresh installs start with 0 time entries, 0 goals, and 0 seeded entities. Sample seeding is isolated to explicitly requested demo mode.
- **Verification**: Verified via `TC-01..04` and fresh installation isolation test.

### BUG-03 [Severity S2 - Functional] Newly Created Goals Falsely Marked "COMPLETED"
- **Symptom**: Adding a new goal immediately evaluated to 100% completed even when no matching time was tracked.
- **Root Cause**: Combination of:
  1. The duration doubling bug in `effectiveDuration`.
  2. Multi-criteria matching not resolving project-to-client relationships.
  3. Goals created with default `0` duration or ambiguous cadences.
- **Fix**: Rebuilt the Goals Engine in `PersistenceStore.swift` with explicit target types (`.atLeast`, `.lessThan`), weekday independent daily semantics, client-project hierarchy resolution, and live preview card in `GoalEditorSheet`.
- **Verification**: Verified via `TC-12..18`.

### BUG-04 [Severity S3 - Visual Polish] Project Picker Width & Button Color
- **Symptom**: Long project names (e.g. `Study Until She Reply........`) were truncated in `ProjectPickerPopover`. Bottom `+ Create project` footer used white/primary text rather than Toggl magenta.
- **Root Cause**: Popover fixed width was 300px, and text style lacked `AppColors.togglMagenta`.
- **Fix**: Expanded width to 360px and applied `.foregroundStyle(AppColors.togglMagenta)` to both icon and label.
- **Verification**: Visually checked and verified against reference Screenshot 2.

### BUG-05 [Severity S4 - Theme Polish] Hardcoded Dark Hex in Popover Backgrounds
- **Symptom**: `TagPickerPopover.swift` search bar used hardcoded `Color(hex: "#1A1424")` and `ActiveTimerBar.swift` used `Color(hex: "#2C1E32")` behind the tomato icon, which looked unnatural in Light Mode.
- **Root Cause**: Static hex strings used instead of semantic dynamic tokens.
- **Fix**: Replaced with `AppColors.insetBackground` (resolves to `#100D15` in dark mode, `#ECE8E4` in light mode).
- **Verification**: Verified via `TC-28..31`.

---

## Current Status: 0 Open S1 / S2 / S3 / S4 Bugs
All identified issues have been fixed and regression-tested. Release build is verified and running.

---

### BUG-07 [Severity S2 - UX] False Idle Detection Immediately After Timer Start (D-IDLE-01)

- **Discovered:** Manual Acceptance Test 1 (Test 1: Timer start, pause, stop and resume)
- **Symptom:** Immediately after clicking Play to start a new timer (after ~22 seconds), the idle-resolution sheet appeared with "You were inactive for 0m". The timer count-up itself was correct.
- **Root Cause:** `IdleDetectionManager.evaluateIdleState()` compared the raw system-wide HID idle counter (`CGEventSource.secondsSinceLastEventType`) directly against the threshold without clamping it to the current timer session's elapsed time. If the Mac was idle before the timer started (e.g., user was reading, then clicked Play), the stale HID reading — accumulated before the session — could exceed the threshold the moment the first 15-second poll fired.
- **Fix (D-IDLE-01):**
  - Added `timerSessionStartedAt: Date?` property to `IdleDetectionManager`.
  - `evaluateIdleState` now computes `effectiveIdleSeconds = min(rawHIDSeconds, secondsSinceSessionStart)`. Idle time predating the timer session is excluded.
  - Added `notifyTimerStarted(at:)` to record the session baseline and auto-dismiss stale prompts.
  - `IdleDetectionManager.startMonitoring()` wires an `onTimerSessionStarted` callback into `TimerManager` to avoid a singleton initialisation cycle.
  - `TimerManager.start()`, `resume()`, and `restoreActiveSession()` all fire the callback.
- **Files Changed:** `Sources/Core/System/IdleDetectionManager.swift`, `Sources/Core/Timer/TimerManager.swift`
- **Regression Tests Added:** 3 new tests in `Tests/Phase5SystemIntegrationTests.swift` (D-IDLE-01 suite)
- **Test Suite After Fix:** 132/132 passing, exit code 0
- **Status:** FIXED


---

### BUG-08 [Severity S1 - Functional] Idle Detection False Trigger After 10 Minutes of Active Usage (`.null` Event Type Regression)

- **Discovered:** Interactive macOS Verification (elapsed `00:10:31`, threshold `10 min`, active timer `"Research"`, user actively using Mac)
- **Symptom:** After the D-IDLE-01 fix (`6929952`), the immediate 0m popup at timer start stopped, **but idle detection still falsely triggered `"You were inactive for 10m"` right after 10 minutes of active Mac usage**.
- **Root Cause:**
  1. `IdleDetectionManager.swift` still queried `CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .null)` (`CGEventType.null`, raw value `0`) instead of `kCGAnyInputEventType` (`((CGEventType)(~0))`, raw value `0xFFFFFFFF` / `UInt32.max`).
  2. Verified against macOS SDK headers (`CGEventTypes.h:491`, `CGEventSource.h:139`) and live CoreGraphics telemetry on this Mac: `.null` returned `15856s–15890s` (~4.4 hours) continuously while the user actively clicked/moved/typed, whereas `CGEventType(rawValue: ~0 as UInt32)!` (`kCGAnyInputEventType`) returned `0.004s–31.3s` and reset on real mouse movement, clicks, drags, scroll wheel, and keyboard input.
  3. **Why D-IDLE-01 failed:** D-IDLE-01 only added `effectiveIdleSeconds = min(rawIdleSeconds, secondsSinceSessionStart)` without replacing `.null`. Since `.null` stayed at 4+ hours, the session-age clamp only masked the broken measurement until `secondsSinceSessionStart >= thresholdSeconds` (10 minutes), at which point `min(15890, 600) == 600` forced a guaranteed false alert.
  4. Also found secondary gaps: `restoreActiveSession()` ran in `TimerManager.init` before `IdleDetectionManager.shared` attached callbacks; no `SleepWakeMonitor` protected against sleep/DarkWake idle spikes; and `dismissPrompt()` wiped `timerSessionStartedAt`.
- **Fix:**
  - Defined `IdleDetectionManager.anyInputEventType = CGEventType(rawValue: ~0 as UInt32)!` (`kCGAnyInputEventType`, `0xFFFFFFFF`) and switched live polling to `CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: Self.anyInputEventType)`.
  - Preserved `effectiveIdleSeconds = min(rawAnyInputIdleSeconds, now - effectiveSessionFloor)` and `idleStartedAt = max(active.startDate, now - effectiveIdleSeconds)` so inactivity is always calculated from the last genuine input event bounded by session start, wake time, and last resolution time.
  - Wired `onTimerSessionEnded` from `TimerManager`, initialized restored-session baseline if `timerManager.isRunning` at launch, and added `SleepWakeMonitor` hooks (`handleSystemWillSleep` / `handleSystemDidWake`).
  - Added privacy-safe structured diagnostic logging (`os.Logger`, in-memory buffer, `~/Library/Logs/TimeStamp/idle-diagnostics.log`) and live `IdleDiagnosticsView` HUD in Settings → Idle & Reminders + standalone `Window("Idle Diagnostics")`.
- **Regression Tests Added:** Scenarios 1–10 + `Diagnostic snapshot` in `Tests/Phase5SystemIntegrationTests.swift` (using injectable `SimulatedInputClock` — deterministic simulated tests only; live 12+ minute real HID test requires interactive verification on macOS).
- **Test Suite:** 138/138 passing (25 suites, exit code 0)
- **Status:** FIXED (Awaiting 12+ min interactive macOS verification by user)


---

### BUG-09 [Severity S1 - Functional] Top Timer Countdown Mismatch & Unidirectional Pomodoro Stop Synchronization

- **Discovered:** Interactive macOS testing (screenshots of Compact Tracker + Pomodoro Popover + Menu Bar Companion)
- **Symptoms:**
  1. During an active Pomodoro focus session (`24:46` / `24:36` remaining), `ActiveTimerBar` and `MenuBarPopoverView` displayed elapsed upward time (`0:00:14` / `00:00:24`) instead of the active Pomodoro remaining countdown (`24:46` / `24:36`).
  2. Clicking Stop in the normal timer (`ActiveTimerBar` / `MenuBarPopoverView` / `FloatingMiniTimerView` / `⌘S` / `⌥⇧T`) saved `"Pomodoro Session"` and cleared `TimerManager`, **but left `PomodoroManager` counting down in the background** without stopping or resetting it.
  3. `PomodoroPopoverView` lacked a dedicated Stop button (only `Pause`, `Skip`, and `Reset`), `PomodoroManager.reset()` did not stop `TimerManager`, `PomodoroPopoverView` checked `pomodoro.isRunning` instead of `pomodoro.isPaused` (breaking Resume while paused), and `PomodoroManager.resume()` hardcoded `"Pomodoro Session"` without restoring project/task/tag/billable metadata if unlinked.
- **Root Cause:**
  - Coupling between `PomodoroManager` and `TimerManager` was one-way only (`PomodoroManager` called `timerManager.*`, while `TimerManager.stop()`, `pause()`, `resume()`, and `discard()` never notified `PomodoroManager`).
  - `TimeEntry` and `PersistenceStore` had no `pomodoroSessionId` linkage or snapshot verification across restarts.
  - `ActiveTimerBar`, `MenuBarPopoverView`, and `FloatingMiniTimerView` read `timerManager.compactFormattedDuration` / `formattedDuration` directly without checking `pomodoroManager.isFocusSessionActive`.
- **Fix Implemented:**
  - Created [`Sources/Core/Pomodoro/PomodoroSessionCoordinator.swift`](Sources/Core/Pomodoro/PomodoroSessionCoordinator.swift) with explicit `SyncOrigin` (`.pomodoro`, `.normalTimer`, `.system`), reentrancy lock (`isSynchronizing`), idempotent `finalizedSessionIds` tracking, `ExistingTimerConflictPolicy` (`.smartDefault`, `.reuseActiveEntry`, `.stopPreviousAndStartNew`), and shared `PomodoroSessionCoordinator.topBarDisplayText(timerManager:pomodoro:compact:)`.
  - Added backward-compatible `pomodoroSessionId: UUID?` to `TimeEntry.swift` and `activePomodoroSession: PomodoroSessionSnapshot?` to `PersistenceStore.swift`.
  - Updated `TimerManager.swift` and `PomodoroManager.swift` to share injectable `nowProvider` timestamps across synchronized Start, Pause, Resume, Stop, Skip, Discard, and Restart rehydration.
  - Added dedicated **Stop** button (`pomodoro.stop()`), fixed `pomodoro.isPaused` Pause/Resume button toggle, and added conflict confirmation dialog in `PomodoroPopoverView.swift`; synchronized `ActiveTimerBar.swift`, `MenuBarPopoverView.swift`, `MenuBarLabelView.swift`, and `FloatingMiniTimerView.swift`.
- **Automated Regression Suite:** Added `Tests/PomodoroSyncTests.swift` (**178/178 tests across 28 suites pass** in `0.261s`, exit code `0`).
- **Manual macOS Verification (`TimeStamp.app` Release Build, 2026-11-29):**
  - **TEST A — Countdown Synchronization: PASS** (Top timer and Pomodoro countdown displayed identical remaining time and remained synchronized).
  - **TEST B — Stop from Top Timer: PASS** (Clicking the red Stop button in the main timer bar stopped Pomodoro simultaneously and saved the linked `TimeEntry`).
  - **TEST C — Stop from Pomodoro: PASS** (Clicking Stop inside the Pomodoro interface stopped the normal timer simultaneously and saved the linked `TimeEntry`).
- **Status:** **RESOLVED**

### BUG-10 — Wide Left & Right Empty Gutters in Compact Tracker (`NSWindow` & Centered `maxWidth` Layout Defect)
- **Found During:** Real macOS testing when switching from Full Workspace (`800×867`) to Compact Tracker (2026-11-30).
- **Severity:** High (Unusable wasted screen real estate & non-compact desktop footprint)
- **Symptoms:**
  1. Switching from Full Workspace to Compact Tracker left the outer `NSWindow` at Full Workspace width (`800+ pt`) instead of shrinking to a Compact Tracker window (`460×720`).
  2. `CompactTrackerView` appeared centered in the middle of the window with blank dark margins (~100pt each) on both the left and right edges, and persisted stale `"NSWindow Frame main-AppWindow-1"` across transitions/restarts.
  3. At the `800pt` minimum Full Workspace width, `EntriesListView.fullToolbarHeader` wrapped `"Time Entries"`, `"Group"`, `"Filter"`, and `"+ Log Time"` awkwardly; `CalendarTimelineView` used a wide single-row toolbar unsuitable for compact widths.
- **Root Cause:**
  - `CompactTrackerView.swift` (`maxWidth: 600`) and `TimeStampApp.swift` (`RootWorkspaceContainer`, `maxWidth: 600` inside a centered `ZStack`) constrained the SwiftUI hierarchy horizontally inside a larger window.
  - `TimeStampApp` had no AppKit `NSWindow` coordinator to adjust window frame, min/max bounds, and independent per-mode remembered sizes across `isFullWorkspace` transitions or overcome Cocoa frame restoration / `NavigationSplitView` width retention.
- **Fix Implemented:**
  - Created [`Sources/App/WorkspaceWindowController.swift`](Sources/App/WorkspaceWindowController.swift) with pure `WorkspaceWindowMetrics` (`460×720` Compact default, `390...640` compact width range, `1080×740` Full Workspace default, `minWidth: 800`, top-left anchored `targetOuterFrame` with visible screen clamping), `@MainActor WorkspaceWindowController` (`isRestorable = false`, reentrancy-safe `didBecomeKeyNotification` + `didEndLiveResizeNotification`, independent `ts_compactContentWidth/Height` & `ts_fullContentWidth/Height` persistence, delayed verification settle), and `WorkspaceWindowAccessor`.
  - Removed `maxWidth: 600` constraints in [`Sources/Views/Tracker/CompactTrackerView.swift`](Sources/Views/Tracker/CompactTrackerView.swift) and [`Sources/App/TimeStampApp.swift`](Sources/App/TimeStampApp.swift) so Compact Tracker stretches fluidly to fill 100% of the Compact `NSWindow` width.
  - Added compact 2-row toolbar (`isCompact: true`) in [`Sources/Views/Calendar/CalendarTimelineView.swift`](Sources/Views/Calendar/CalendarTimelineView.swift) and prevented toolbar wrapping at `800pt` in [`Sources/Views/Entries/EntriesListView.swift`](Sources/Views/Entries/EntriesListView.swift).
- **Automated Regression Suite:** Added `Tests/WindowLayoutTests.swift` (`WindowLayoutMetrics` sizing & 0.0pt drift across 20 live `NSWindow` Compact↔Full toggles, manual resize persistence, screen clamping, and `NSHostingView` 100% width fill at `390pt`/`460pt`/`600pt`). `./scripts/run-qa-tests.sh` -> **181/181 tests across 29 suites passed** (`0.414s`).
- **Live macOS & Visual Verification (`TimeStamp.app` Release Build, 2026-11-30):**
  - Replaced inherited `800×867` autosave frame -> launched live `TimeStamp.app` in Compact Tracker at **`460×720`** (`CGWindowListCopyWindowInfo` + `screencapture`: `compact_after_dark.png`), switched to Full Workspace at **`1080×740`** (`workspace_after_dark.png`), and returned to Compact Tracker at **`460×720`**.
  - Verified Light Mode (`460×720`, `compact_after_light.png`), widened Compact (`560×720`, `compact_after_resized_560_dark.png`), and Compact Calendar (`460×720`, `compact_after_calendar_dark.png`) edge-to-edge fills.
- **Status:** **RESOLVED**

### BUG-11 — Midnight Time Attribution & Unfinished Timer Consistency Across Goal Investment Graph, Dashboard & History
- **Found During:** Real macOS usage across local midnight rollover (`2026-12-03 23:49` -> `2026-12-04 00:11`, entry `00C394EB`) while viewing Goal Statistics & Streaks → Daily Time Investment, Dashboard, and Entries History.
- **Severity:** Critical (Cross-midnight attribution consistency & historical reporting accuracy)
- **Symptoms:**
  1. Pausing and resuming across or near midnight rewrote `entry.startDate = now`, causing cross-midnight or paused duration to misattribute across days.
  2. Goal Investment Graph previously split entries across midnight boundaries and blended provisional unfinished running duration with saved historical entries.
  3. Dashboard Today's Progress (`DailyProgressCardView`) and Weekly Activity (`WeeklyActivityChartView`) independently included unfinished running timers instead of sharing one canonical completed-entry `startDate` rule.
- **Root Cause:**
  1. `TimerManager.resumeInternal(at:)` mutated `entry.startDate = now`, while `TimeEntry` stored no `TimeEntrySegment` array.
  2. Components implemented independent filtering (`endDate != nil` missing in `WeeklyActivityChartView`, running timer mixed into `DailyProgressCardView` and `GoalInvestmentChartCardView`, proportional midnight splitting in `GoalInvestmentCalculator`).
  3. `GoalStreakManager.reconcileRecords` did not guard `includeActiveInOutput` by `isOpen`, risking unfinished active duration in closed historical period records across midnight.
- **Fix Implemented:**
  - Unified canonical date attribution & completed-entry filtering in [`Sources/Core/Date/DateHelper.swift`](Sources/Core/Date/DateHelper.swift) (`reportingDay(for:calendar:)`, `completedEntries(in:)`, `completedEntries(in:onDay:calendar:)`, `totalCompletedDuration(in:onDay:calendar:)`) so 100% of every entry belongs to its original `startDate` local calendar day.
  - Preserved `TimeEntrySegment` pause/resume intervals & `entry.startDate` immutability in [`Sources/Models/TimeEntry.swift`](Sources/Models/TimeEntry.swift), [`Sources/Core/Timer/TimerManager.swift`](Sources/Core/Timer/TimerManager.swift) (with phase-aligned 1s RunLoop ticks + `lastTickTimestamp`), and [`Sources/Core/System/IdleDetectionManager.swift`](Sources/Core/System/IdleDetectionManager.swift).
  - Updated [`Sources/Core/Goals/GoalInvestmentCalculator.swift`](Sources/Core/Goals/GoalInvestmentCalculator.swift), [`Sources/Views/Goals/GoalInvestmentChartCardView.swift`](Sources/Views/Goals/GoalInvestmentChartCardView.swift), and [`Sources/Models/PersistenceStore.swift`](Sources/Models/PersistenceStore.swift) to exclude unfinished active timers (`includeLiveTimer = false`) and attribute 100% of completed entries strictly to `startDate` without midnight splitting, updating immediately upon stop.
  - Aligned [`Sources/Views/Dashboard/DailyProgressCardView.swift`](Sources/Views/Dashboard/DailyProgressCardView.swift), [`Sources/Views/Dashboard/WeeklyActivityChartView.swift`](Sources/Views/Dashboard/WeeklyActivityChartView.swift), [`Sources/Views/Entries/EntriesListView.swift`](Sources/Views/Entries/EntriesListView.swift), [`Sources/Views/Tracker/CompactTrackerView.swift`](Sources/Views/Tracker/CompactTrackerView.swift), [`Sources/Views/Reports/ReportsView.swift`](Sources/Views/Reports/ReportsView.swift), [`Sources/Views/Reports/ReportsDailyBarChartView.swift`](Sources/Views/Reports/ReportsDailyBarChartView.swift), [`Sources/Views/Reports/ReportsWeeklyMatrixView.swift`](Sources/Views/Reports/ReportsWeeklyMatrixView.swift), and [`Sources/Core/Goals/GoalStreakManager.swift`](Sources/Core/Goals/GoalStreakManager.swift) (`isOpen` guard for closed records).
- **Automated Regression Suite:** Added `Tests/GoalInvestmentChartTests.swift` `15a..15d` and `Tests/DashboardTests.swift` attribution test covering all 13 deterministic fixed-clock scenarios (`Dec 3 11:45 PM -> Dec 4 12:20 AM` = `35m` Dec 3 / `0m` Dec 4 across Goal Graph, History, Project Summaries & Dashboard). `./scripts/run-qa-tests.sh` -> **195/195 tests across 30 suites pass** (`47.968s`, exit code `0`).
- **Status:** **RESOLVED**
