# TimeStamp — Toggl Track Feature Parity Build Log

## Executive Summary
Systematic parity engineering across Phases 0–6 completed cleanly on Apple Silicon (`macOS 14.0+`, Swift 5.10 / SwiftUI), closing all identified bugs, missing workflows, interaction gaps, and visual differences against Toggl Track for macOS while preserving TimeStamp branding, local data safety, and zero paywalls.

## Phase History & Verified Outcomes

### Phase 0 — Bug Triage, Calculation Integrity & Test Infrastructure Repair
- Fixed active-timer double-counting in `PersistenceStore.progress(for:)` (`Sources/Models/PersistenceStore.swift`) and `CompactTrackerView.todayTotalDuration` (`Sources/Views/Tracker/CompactTrackerView.swift`) by skipping uncompleted `endDate == nil` entries in the completed loop and accumulating active elapsed time from `TimerManager` once.
- Guarded `UNUserNotificationCenter.current()` and `NSSound.beep()` in `NotificationManager.swift` with `hasValidAppBundle` (`Bundle.main.bundleURL.pathExtension == "app"`) so CLI native test runners never crash.
- Isolated in-memory test runs of `PomodoroManager` (`TimerManager.isInMemoryStore`) from `UserDefaults.standard`.
- Fixed `QAAuditRunner.swift` duplicate `@main` symbol collision into `@Suite("QA Audit Integration Tests")` inside `scripts/run-qa-tests.sh` using native `swift test --enable-swift-testing --disable-xctest` linked against `Testing.__swiftPMEntryPoint()`.
- Switched default app theme (`@AppStorage("appTheme")`) from `"dark"` to `"system"` (`Sources/App/TimeStampApp.swift`).

### Phase 1 — Core Timer, Entry UX & Visual Foundations
- Added live description autocomplete popover (`AutocompletePopoverView.swift`) with `RECENT ENTRIES` & `PROJECTS · Client` results, highlighted matching substrings, and keyboard (`↑`/`↓`/`Return`/`Esc`) navigation.
- Added `@` Project picker and `#` Tag picker inline triggers inside `ActiveTimerBar.swift`.
- Added Toggl vertical Play / `+` mode toggle circles, inline Manual Mode (`⌘D`), `0:00:00` compact bar ticker (`TimeCalculator.formatCompactDuration`), `⌘E` live running-entry editing (`EntryEditSheet`), duplicate entry (`PersistenceStore.duplicateTimeEntry`), non-blocking 6s Undo Delete banner (`undoLastDelete`), Favorite entries (`isFavorite` + quick-start), same-day identical collapsible entry groups (`EntryGroupingHelper`), entry text + billable filters (`EntryFilter`), enforced Default Project preference (`applyDefaultProjectIfIdle`), global menu shortcuts (`⌘N`, `⌘D`, `⌘S`, `⌘O`, `⌘E`, `⌘,`, `⇧⌘M`, `⇧⌘E`), vector laptop/hands empty-state artwork (`TogglEmptyStateView`), and Toggl pill capsule switcher (`CapsuleViewSwitcher`).
- Verified with `Tests/Phase1CoreTrackingTests.swift` (7 tests).

### Phase 2 — Projects, Clients, Tasks & Tags Parity
- Extended `Project` with backward-compatible `estimatedHours` (`Sources/Models/Project.swift`).
- Upgraded `ProjectEditorSheet` with Hourly Rate, Time Estimate hours, and Billable by default controls; added effective rate badges and estimate progress bars to `ProjectRowView`.
- Added Client filter dropdown in `ProjectsListView`; added Currency and Default Hourly Rate controls to `ClientEditorSheet` and rate pill display in `ClientRowView`.
- Polished `ProjectPickerPopover`: excluded archived projects, added expandable inline active Tasks, keyboard navigation, and styled `+ Create project` with magenta `+` and primary text color (`toggl_macos_project_picker.jpg` parity).
- Upgraded `ProjectTaskPickerButton` to use `ProjectPickerPopover` across `EntryEditSheet` and `MenuBarPopoverView`.
- Added inline tag rename in `TagPickerPopover` and created dedicated `TagsListView` wired into `SidebarDestination.tags` (`AppSidebar`, `DetailContainerView`).
- Verified with `Tests/Phase2ProjectsTagsTests.swift` (4 tests).

### Phase 3 — Interactive Calendar & Multi-View Reports
- Enhanced `CalendarLayoutHelper` with configurable pixel-to-time snapping (`1/5/15/30m`), duration-preserving `movedDates`, and edge-clamped `resizedDates`.
- Upgraded `CalendarBlockView`, `DayTimelineGridView`, `WeekTimelineGridView`, and `CalendarTimelineView` with double-click empty-slot creation (`CalendarQuickCreateSheet`), drag-to-move, top/bottom resize handles, `$` billable badges, live active timer block, and right-click context menu (`Continue`, `Duplicate`, `Edit`, `Toggle Billable`, `Delete`).
- Added opt-in read-only local `AppleCalendarService` (`EventKit`) overlay with `NSCalendarsUsageDescription` & `NSCalendarsFullAccessUsageDescription` in `TimeStamp.app/Contents/Info.plist` (honestly documenting Google/Outlook as requiring external OAuth).
- Built multi-tab `ReportsView` (`Summary`, `Detailed`, `Weekly`) featuring `< Period >` stepper, Client/Project/Tag/Billable/Description filters, 4 KPIs, Stacked Bar (`ReportsDailyBarChartView`), Donut (`ReportsDonutChartView`), Expandable Project->Task Hierarchy (`ReportsHierarchyView`), Sortable Detailed Table (`ReportsDetailedTableView`), Mon–Sun Matrix (`ReportsWeeklyMatrixView`), extended CSV/JSON columns, and native CoreGraphics PDF report export (`ExportService.generatePDF`).
- Verified with `Tests/Phase3CalendarReportsTests.swift` (3 tests).

### Phase 4 — Goals & Pomodoro Parity
- Extended `Goal` (`Sources/Models/Goal.swift`) with multi-project `projectIds: [UUID]`, `startDate`, `endDate` (`UNTIL`), while preserving original canonical `rawValue` strings (`"Daily"`, `"At least"`, etc.) and tolerant decoding so real production `timestamp_store.json` files upgrade seamlessly without error.
- Updated `PersistenceStore.entryMatchesGoal`, `progress`, and `deleteProject` for multi-project & active date windows without sample seeding or goal-count limits.
- Rebuilt `GoalEditorSheet` to match `toggl_macos_goal_popover.jpg` (`GOAL` header, icon selector, multi-project `TRACK` picker, decimal hours `FOR`, `UNTIL No end date`, Live Preview, `Delete`, `Save`) and polished borderless `KEEP GOING` inside `GoalsCardView`.
- Upgraded `PomodoroManager` & `PomodoroPopoverView` to match `toggl_macos_pomodoro_window.jpg` (`"I'm focusing on..."` -> `DETAILS` popover, 60-tick dial, `"Start session"`, `"Pomodoro settings ▸"`, standalone `Window("Pomodoro")`, `autoStartBreaks`, `autoStartFocus`, `countUpMode`, notification & sound toggles).
- Verified with `Tests/Phase4GoalsPomodoroTests.swift` (3 tests).

### Phase 5 — Native macOS Companion, Mini-Timer, Idle, Reminders, Autotracker & Settings
- Created `FloatingMiniTimerView` (`Window("Mini Timer", id: "mini-timer")`, `⇧⌘M`) with always-on-top pin (`NSWindow.Level.floating`), Pause/Stop, and quick-start input.
- Upgraded `MenuBarLabelView` (optional project/description beside duration) and `MenuBarPopoverView` (Favorites/Recent quick resume + Mini-Timer button).
- Added `IdleDetectionManager` (`CGEventSource.secondsSinceLastEventType` HID inactivity — zero Accessibility/Screen Recording permissions) & `IdleResolutionSheet` with all 4 Toggl actions (`Discard & continue`, `Discard`, `Keep`, `Add as new entry`).
- Added `ReminderManager` workday weekday schedule notifications (`UNUserNotificationCenter`).
- Added strictly opt-in `ActivityTrackerManager` (`NSWorkspace` >10s spans, zero keystrokes/screenshots, customizable bundle exclusions, keyword `AutotrackerRule` matching, and 1-click activity history purge).
- Added `SystemIntegrationManager` (`showDockIcon` via `NSApp` guarded safely for CLI tests + `SMAppService.mainApp` Login Item toggle).
- Reorganized `SettingsView` into 6 clean macOS tabs (`General`, `Timer`, `Pomodoro`, `Idle & Reminders`, `Activity`, `Data`).
- Verified with `Tests/Phase5SystemIntegrationTests.swift` (3 tests).

### Phase 6 — Final QA, Packaging & Visual Inspection
- Fixed two real release-runtime bugs caught on live launch: tolerant production `Goal` enum decoding (`At least`/`Daily`) and safe `NSApp != nil` guard in `SystemIntegrationManager.applyDockIconPolicy()`.
- Fixed two visual layout bugs caught in PNG screenshot review: greedy `Color.clear` vertical expansion in `WeekTimelineGridView` weekday header and standalone window background fill in `PomodoroPopoverView`.
- Verified **129 tests across 25 suites passing** in `./scripts/run-qa-tests.sh` (`0.081s`), `100.0 / 100` feature parity in `replica/features.csv` via `parity.py`, valid codesigned ARM64 release `TimeStamp.app`, and intact production DB (`36 timeEntries`, `1 goal`, `2 projects`, `4 clients`, `4 tags`, `1 task`).


---

## Phase 7 — Idle Detection Bug Fix (D-IDLE-01)

**Date:** 2026-11-27  
**Trigger:** Manual Acceptance Test 1 — false idle-resolution sheet fired immediately (0m) after starting a timer.

### Changes
- **`Sources/Core/System/IdleDetectionManager.swift`**
  - Added `timerSessionStartedAt: Date?` private property.
  - Added `notifyTimerStarted(at:)` public method.
  - `startMonitoring()` now wires `timerManager.onTimerSessionStarted` callback.
  - `evaluateIdleState()` caps raw HID idle seconds to `min(rawHIDSeconds, secondsSinceSessionStart)`.
  - `dismissPrompt()` clears `timerSessionStartedAt`.

- **`Sources/Core/Timer/TimerManager.swift`**
  - Added `onTimerSessionStarted: ((Date) -> Void)?` callback property.
  - `start()`, `resume()`, `restoreActiveSession()` all invoke the callback.

- **`Tests/Phase5SystemIntegrationTests.swift`**
  - Updated Path A test to backdate entry and call `notifyTimerStarted` correctly.
  - Added 3 new regression tests (D-IDLE-01 suite).

### Test Result
**132/132 tests passing** (25 suites, 0.085s, exit code 0).  
3 net new regression tests added.

### Release Build
Rebuilt `TimeStamp.app` from clean release target.


---

## Phase 8 — CoreGraphics `kCGAnyInputEventType` Fix & Idle Diagnostics (`BUG-08`)

**Date:** 2026-11-28  
**Trigger:** Regression reported during Manual QA — idle prompt fired after `10m` (`00:10:31`) despite continuous Mac usage.

### Root Cause
`IdleDetectionManager` passed `eventType: .null` (`0`) instead of `kCGAnyInputEventType` (`((CGEventType)(~0))` = `0xFFFFFFFF`) to `CGEventSource.secondsSinceLastEventType`. D-IDLE-01 clamped against `sessionAge` without fixing `.null`, delaying the false trigger from `0s` to `idleThresholdMinutes` (`10m`).

### Changes
- **`Sources/Core/System/IdleDetectionManager.swift`**
  - Added `IdleDetectionManager.anyInputEventType = CGEventType(rawValue: ~0 as UInt32)!` (`kCGAnyInputEventType`).
  - Added injectable `inputEventIdleProvider: ((CGEventType) -> TimeInterval)?` (backward-compatible with `idleSecondsProvider`).
  - Switched live CoreGraphics call from `.null` to `Self.anyInputEventType`.
  - Preserved session-start baseline, restored-session launch baseline, pause/resume handling, `keepIdleTime` resolution floor, `onTimerSessionEnded` cleanup, and added `SleepWakeMonitor` hooks (`handleSystemWillSleep` / `handleSystemDidWake`).
  - Added `IdleDiagnosticsSnapshot`, privacy-safe `os.Logger` + rolling `~/Library/Logs/TimeStamp/idle-diagnostics.log` logging (zero keystrokes/screenshots/entry descriptions).
- **`Sources/Core/Timer/TimerManager.swift`**
  - Added `onTimerSessionEnded` callback invoked on `stop()` and `discard()`.
- **`Sources/Views/Common/IdleDiagnosticsView.swift`**, **`IdleAndRemindersSettingsView.swift`**, **`TimeStampApp.swift`**, **`AppNotifications.swift`**
  - Added real-time 1-second verification HUD showing seconds since last input (`kCGAnyInputEventType` + mouse/click/key/scroll breakdown), configured threshold, timer state, idle classification, decision reason, and copyable poll log.
- **`Tests/Phase5SystemIntegrationTests.swift`**
  - Added `SimulatedInputClock` and regression tests for all 10 scenarios + diagnostics integrity.

### Verification
- **Automated suite:** `./scripts/run-qa-tests.sh` -> **138/138 tests in 25 suites passed** (`0.152s`, exit code `0`).
- **Live CoreGraphics SDK check:** Confirmed `.null` read `15856s–15890s` while `anyInput (~0)` read `0.004s–31.34s` on this Mac.
- **Release build:** Clean release binary built and bundled into `TimeStamp.app`.


---

## Feature — Manual Goal Priority & Drag-and-Drop Reordering

**Date:** 2026-11-29  
**Architecture:** Strict separation between manual priority ordering (`GoalPriorityManager`, `Goal.priorityOrder`) and goal progression calculations (`PersistenceStore.progress(for:)` / `entryMatchesGoal`).

### Changes
- **`Sources/Models/Goal.swift`**
  - Added `priorityOrder: Int` persisted via `Codable` and backward-compatible decoding (`needsPriorityMigration` detects legacy JSON entries lacking `priorityOrder`).
- **`Sources/Core/Goals/GoalPriorityManager.swift`**
  - Dedicated manager owning manual ordering (`orderedGoals`, `migrateAndNormalizeIfNeeded`, `append`/bottom insert, `remove`/normalize, `moveGoal(toInsertionIndex:)`, `moveGoal(toPriorityIndex:)`, `moveGoalUp`, `moveGoalDown`, `moveGoalToTop`, `moveGoalToBottom`, `canMoveUp`, `canMoveDown`, `priorityNumber`).
  - Zero coupling to goal progress, completion status, recurrence dates, or active timers.
- **`Sources/Models/PersistenceStore.swift`**
  - Safe load-time migration preserving existing array order and persisting assigned `0..<count` priorities without altering unrelated goal fields.
  - Added `orderedGoals` and priority-manipulation methods (`reorderGoal`, `moveGoal`, `moveGoalUp`, `moveGoalDown`, `moveGoalToTop`, `moveGoalToBottom`, `canMoveGoalUp`, `canMoveGoalDown`, `priorityNumber`).
- **`Sources/Views/Common/GoalsCardView.swift`**, **`EntriesListView.swift`**, **`DashboardView.swift`**
  - Added subtle 6-dot drag grip + monospaced priority number (`1, 2, 3...`), smooth macOS vertical drag-and-drop with magenta insertion bar, accidental `KEEP GOING` drag guard, context-menu priority actions (`Move to Top/Up/Down/Bottom`), and keyboard/VoiceOver accessibility actions.
  - Rendered `GoalsCardView` consistently in Full Workspace (`EntriesListView`, `DashboardView`) as well as `CompactTrackerView`.
- **`Tests/GoalPriorityTests.swift`**
  - Added 14+ test scenarios covering all ordering, drag-and-drop, persistence/restart, legacy migration, conflict prevention, cross-workspace consistency, and strict progression/completion/timer/edit independence invariants.


---

## Feature — Goal Streaks, Historical Period Records, Statistics & Celebrations

**Date:** 2026-11-29  
**Reference Research:** `replica/research/goal-streak-behavior.md` (grounded in `docs.toggl.com/goals-in-toggl-2.0` and `replica/research/goals-behavior.md`).  
**Architecture:** Three strictly decoupled engines under `Sources/Core/Goals/`:
1. `GoalPriorityManager` — manual visual display order (`priorityOrder`) only.
2. `GoalProgressCalculator` — period entry matching & progress computation only.
3. `GoalStreakManager` — period boundaries, downtime reconciliation, persistent `GoalPeriodRecord` history, streaks/rates, and one-time celebrations only.

### Changes
- **`Sources/Models/Goal.swift`**, **`Sources/Models/GoalPeriodRecord.swift`**
  - Added backward-compatible `configVersion`, `isArchived`, and `archivedAt` to `Goal`.
  - Created `GoalPeriodRecord` & `GoalFilterSnapshot` storing `goalId`, local calendar `periodKey`, `periodStart`, `periodEnd`, `cadence`, `targetType`, `targetDuration`, `actualDuration`, `outcome` (`in_progress`, `success`, `missed`, `over_limit`, `not_applicable`), `completedAt`, `goalConfigVersion`, and `isFinalized`.
- **`Sources/Core/Goals/GoalProgressCalculator.swift`**, **`Sources/Core/Goals/GoalStreakManager.swift`**
  - Extracted pure progress calculation (`GoalProgressCalculator`) supporting configurable `firstWeekday`.
  - Implemented `GoalStreakManager` with Daily / Weekday (Mon–Fri skipping Sat/Sun) / Weekly (configurable Monday/Sunday/Saturday week start) evaluation, `At least` (`actual >= target`) vs `Less than` (`actual <= target` confirmed only on period close, `.overLimit` if `actual > target`), downtime backfill, historical config-version preservation on goal edits, entry edit/delete recalculation, DST/timezone local calendar keying, archive & endDate cutoffs, and deduplication.
- **`Sources/Models/PersistenceStore.swift`**
  - Persisted `goalPeriodRecords` and `celebratedPeriodKeys` atomically with backward-compatible JSON decoding and zero fake/sample streak seeding.
  - Added `archiveGoal`, `unarchiveGoal`, `archivedGoals`, `reconcileGoalPeriodRecords`, `streakInfo`, `recentPeriodHistory`, `checkAndMarkCelebration`, and injectable `nowProvider` clock.
- **`Sources/Views/Common/GoalsCardView.swift`**, **`GoalStatisticsView.swift`**, **`GoalCelebrationView.swift`**, **`GoalEditorSheet.swift`**, **`GeneralAndAccountSettingsView.swift`**, **`TimeStampApp.swift`**
  - Integrated compact per-row `🔥 N` streak badge (with muted `0` empty state), `"UNDER LIMIT"` badge for ongoing `Less than` goals, inline expandable consistency drawer, full `GoalStatisticsView` sheet (active + archived goals, visual outcome grid, historical snapshots, empty/insufficient-history state), Settings toggles (`goalCelebrationsEnabled`, `goalFirstWeekday`), and subtle non-blocking `GoalCelebrationBannerView` with `ImageRenderer` PNG share card export.
- **`Tests/GoalStreakTests.swift`**
  - Added 17 tests across all 24 specified scenarios + celebration & PNG share card checks.

### Verification
- **Automated QA Suite:** `./scripts/run-qa-tests.sh` -> **168/168 tests across 27 suites passed** (`0.218s`, exit code `0`).
- **Feature Parity Check:** `python3 .agents/skills/replica-diff/parity.py replica/features.csv` -> `83.8 / 100`, Goals `100.0` (`4` features).
- **Release Bundle & Restart Check:** Rebuilt (`swift build -c release`, `36.30s`), signed (`codesign --verify` valid), backed up production DB (`pre_goal_streaks_release_20261129_120849.json`), verified live launch & restart invariance (`SHA-256: 9d7a6e9494c204b64b5f8641cc7f8140c6ec71bf92a27b5c1cf0e91f19a30d02` identical across restart, `22/22` unique period records, `0` fake seeded streaks, priorities `0..4` intact).
- **Visual Renders Inspected (Dark & Light):** `compact_streaks_dark.png`, `compact_streaks_light.png`, `goal_statistics_dark.png`, `goal_statistics_light.png`, `goal_streak_share_card.png`, `goal_celebration_banner_dark.png`.


---

## Feature Extension — Monthly Goals (`Every month`) & Weekly Selected Days

**Date:** 2026-11-29  
**Reference Research:** Updated `replica/research/goal-streak-behavior.md` Section 5 (documenting official Toggl Track docs for Monthly calendar windows, leap years, and Weekly active-day filtering).  
**Architectural Preservation:** Kept strict independence across `GoalPriorityManager` (manual `priorityOrder`), `GoalProgressCalculator` (progress & schedule matching), and `GoalStreakManager` (calendar boundaries, historical `GoalPeriodRecord`s, streaks, and celebrations).

### Changes
- **`Sources/Models/Goal.swift` & `Sources/Models/GoalPeriodRecord.swift`**
  - Added `GoalCadence.monthly` (`"Monthly"` with backward-compatible `"every month"` / `"monthly"` decoding) and `"monthly_YYYY-MM-01"` period keys.
  - Added backward-compatible `selectedWeekdays: [Int]` (Foundation `1...7`), `effectiveSelectedWeekdays`, `normalizeSelectedWeekdays`, and `selectedWeekdaysSummary` to `Goal` and `GoalFilterSnapshot`, normalizing `[1,2,3,4,5,6,7]` and missing/`[]` uniformly as "All 7 days".
- **`Sources/Core/Goals/GoalProgressCalculator.swift` & `Sources/Core/Goals/GoalStreakManager.swift`**
  - Added `entryMatchesSchedule` so `.weekly` goals with custom `selectedWeekdays` exclude entries/live timers logged on unselected weekdays while `.daily`, `.weekdays`, and `.monthly` preserve their calendar rules.
  - Added calendar-accurate `.monthly` intervals (`28`/`29`/`30`/`31` days including leap-year Feb 29), month-end finalization (no premature `.monthly` `Less than` completion mid-month), `streakUnitLabel` `"month"` / `"months"`, and boundary-checked finalized record preservation (`periodStart`/`periodEnd` + `recalculateDates` recalculation on entry edits/deletes).
- **`Sources/Models/PersistenceStore.swift`**
  - Added `defaultCalendar` parameter (`calendar: Calendar = .current` default) used consistently across `load()`, `saveGoal()`, `saveTimeEntry()`, `deleteTimeEntry()`, `reconcileGoalPeriodRecords()`, `streakInfo()`, `recentPeriodHistory()`, and `checkAndMarkCelebration()`.
- **`Sources/Views/Goals/GoalEditorSheet.swift`, `GoalsCardView.swift`, `GoalStatisticsView.swift`**
  - Exposed `"every month"` in cadence picker, conditional `ACTIVE DAYS IN WEEK` pills (`M T W T F S S` + `"Weekdays only"` / `"All 7 days"`, min 1 day guard) when `cadence == .weekly`, subtitle weekday summary, and `"MMMM yyyy"` monthly period labels in `GoalStatisticsView`.
- **`Tests/GoalStreakTests.swift`**
  - Expanded suite to **21 tests (29 scenarios)** covering consecutive monthly streaks, leap/non-leap February boundaries, Mon/Wed/Fri weekly filtering (completed + live active entries + missed unselected-only weeks), backward-compatible decoding, edit snapshot versioning across restart, and priority independence.

### Verification
- **Automated QA Suite:** `./scripts/run-qa-tests.sh` -> **172/172 tests across 27 suites passed** (`0.259s`, exit code `0`).
- **Release Build & Signature:** `swift build -c release` (`38.61s`, exit code `0`) -> deployed to `TimeStamp.app`, signed (`codesign --verify --deep --strict` valid), launched cleanly (`PID 24089`), zero recent crash reports (`~/Library/Logs/DiagnosticReports/`).
- **Production Data Invariance:** Backed up DB to `~/Library/Application Support/TimeStamp/backups/pre_monthly_weekdays_release_20261129_152851.json`; verified `SHA-256: f853da22d891da3f643bda177c403cb139855a48b387b5966c54f54d81c2aae1` unchanged across launch with all `5` goals, priorities `0..4`, `22` period records, and `1` celebration intact.
- **Visual Renders Inspected (Dark & Light):** `compact_monthly_mwf_dark.png`, `compact_monthly_mwf_light.png`, `goal_editor_weekly_days_dark.png`, `goal_statistics_monthly_dark.png`.


---

## Bug Fix — Top Timer Countdown Display & Bidirectional Pomodoro Synchronization (`BUG-09`)

**Date:** 2026-11-29  
**Architecture:** Introduced `PomodoroSessionCoordinator` (`Sources/Core/Pomodoro/PomodoroSessionCoordinator.swift`) with explicit `SyncOrigin` routing, `isSynchronizing` reentrancy protection, idempotent `finalizedSessionIds` finalization, `ExistingTimerConflictPolicy`, shared `nowProvider` timestamps, and shared `topBarDisplayText(timerManager:pomodoro:compact:)` source of truth.

### Changes
- **`Sources/Core/Pomodoro/PomodoroSessionCoordinator.swift`** *(new)*
  - Bidirectional coordinator synchronizing `Start`, `Pause`, `Resume`, `Stop`, `Skip`, `Reset`, `Discard`, and `Restart` between `PomodoroManager` and `TimerManager` without circular singleton dependencies or recursive callbacks.
  - Exposes `PomodoroSessionSnapshot` and `topBarDisplayText` so top timer bar, floating mini-timer, menu bar popover, and Pomodoro window read the exact same countdown (`MM:SS`) during an active focus session while normal `TimeEntry` recording still tracks real elapsed productive time.
- **`Sources/Models/TimeEntry.swift` & `Sources/Models/PersistenceStore.swift`**
  - Added backward-compatible `pomodoroSessionId: UUID?` on `TimeEntry` (`decodeIfPresent` / `encodeIfPresent`) and optional `activePomodoroSession: PomodoroSessionSnapshot?` in `PersistenceStore` for restart consistency without duplicating active entries.
- **`Sources/Core/Timer/TimerManager.swift` & `Sources/Core/Pomodoro/PomodoroManager.swift`**
  - Added coordinator notifications from `TimerManager.pause()`, `resume()`, `stop()`, `discard()` and explicit `stop()`, conflict-safe `start(..., conflictPolicy:)`, non-incrementing early manual stop (`.manuallyStopped`, no break auto-transition), exact-elapsed natural completion, and break isolation.
- **`Sources/Views/Timer/ActiveTimerBar.swift`, `FloatingMiniTimerView.swift`, `MenuBarPopoverView.swift`, `MenuBarLabelView.swift`, `PomodoroPopoverView.swift`**
  - Switched top bar, mini-timer, and menu bar popover to `PomodoroSessionCoordinator.topBarDisplayText`.
  - Added dedicated `Stop` button (`pomodoro.stop()`) to `PomodoroPopoverView` & Menu Bar Pomodoro banner, fixed `pomodoro.isPaused` button toggle bug in `PomodoroPopoverView`, added paused menu bar indicator, and added active-timer conflict confirmation dialog when starting Pomodoro while an unlinked normal timer is running.
- **`Tests/PomodoroSyncTests.swift`** *(new)*
  - Added 6 comprehensive `@Test` suites covering 25m/26m synced countdown displays across simulated time progression, bidirectional Pause/Resume freeze & continuity, bidirectional early Stop (normal timer & Pomodoro) with single elapsed entry + non-incremented count, repeated-Stop idempotency, break isolation, non-overlapping conflict policies, restart consistency, and Goals/Priority/Streak preservation.

### Verification
- **Automated QA Suite:** `./scripts/run-qa-tests.sh` -> **178/178 tests across 28 suites passed** (`0.261s`, exit code `0`).
- **Release Build & Signing:** `swift build -c release` (`37.80s`, exit code `0`) -> deployed to `TimeStamp.app`, signed (`codesign --verify --deep --strict` valid), launched cleanly (`PID 32948`).
- **Production Data Invariance:** Backed up production DB (`~/Library/Application Support/TimeStamp/backups/pre_pomodoro_sync_fix_20261129_185511.json`); confirmed `SHA-256: 99f0bf51cd40701618ee8f00e073aaa32d201a9e4af5c58d0112dc8a2df86108` intact (`61` entries, `0` active entries, `5` goals `priorityOrder` `0..4`).
- **Visual Renders Inspected:** `pomodoro_sync_top_and_window_dark.png` (showing synchronized `24:00` in both Pomodoro & Top Bar + `TODAY TOTAL 0:01:00` + explicit Pomodoro Stop button) and `pomodoro_sync_menubar_dark.png`.
- **Manual macOS Acceptance Testing (`TimeStamp.app` Release Build, 2026-11-29):**
  - **TEST A — Countdown Synchronization: PASS** (Top timer and Pomodoro countdown displayed matching remaining time and remained synchronized).
  - **TEST B — Stop from Top Timer: PASS** (Red Stop button in the main timer bar stopped Pomodoro simultaneously and saved the linked time entry).
  - **TEST C — Stop from Pomodoro: PASS** (Stop button in Pomodoro stopped the normal timer simultaneously and saved the linked time entry).
  - **BUG-09 Closed:** All manual sync acceptance checks verified cleanly with zero source modifications and `178/178` automated tests preserved.

---

## 2026-11-30 — BUG-10: Compact Tracker Window Sizing & Edge-to-Edge Layout Fix

### Problem Resolved
Switching from Full Workspace (`800×867`) to Compact Tracker left the outer `NSWindow` wide while `CompactTrackerView` sat horizontally centered inside a `maxWidth: 600` constraint, creating large empty dark margins on both left and right sides. Stale AppKit `"NSWindow Frame main-AppWindow-1"` autosave values also caused Full Workspace widths to leak back into Compact Mode on switch or relaunch.

### Architecture & Code Changes
- **`Sources/App/WorkspaceWindowController.swift`** *(new)*
  - Added pure value-type `WorkspaceWindowMetrics` (`compactDefaultContentSize = 460×720`, `compactMinContentSize = 390×520`, `compactMaxContentSize = 640×10000`, `fullDefaultContentSize = 1080×740`, `fullMinContentSize = 800×580`) with top-left anchored `targetOuterFrame` calculations and visible screen clamping so mode transitions never drift off-screen or leak stale sizes.
  - Added `@MainActor WorkspaceWindowController` (`window.isRestorable = false`, `didBecomeKeyNotification` + `didEndLiveResizeNotification` observers with reentrancy guards `isSettlingTransition` / `isApplyingProgrammaticLayout`, per-mode `ts_compactContentWidth/Height` and `ts_fullContentWidth/Height` `UserDefaults` persistence, and delayed post-transition verification) plus `WorkspaceWindowAccessor`.
- **`Sources/Views/Tracker/CompactTrackerView.swift` & `Sources/App/TimeStampApp.swift`**
  - Removed `maxWidth: 600` layout caps; expanded Compact Tracker root and scroll content stacks to `.frame(maxWidth: .infinity)` inside `RootWorkspaceContainer` with `.defaultSize(width: 460, height: 720)` and `WorkspaceWindowAccessor`.
- **`Sources/Views/Calendar/CalendarTimelineView.swift` & `Sources/Views/Entries/EntriesListView.swift`**
  - Passed `isCompact: true` into `CalendarTimelineView` from `CompactTrackerView`, adding a clean 2-row compact calendar toolbar header for narrow Compact windows without disturbing Full Workspace.
  - Prevented mid-word wrapping of `Time Entries`, `Group`, `Filter`, and `+ Log Time` at `800pt` minimum Full Workspace width.
- **`Tests/WindowLayoutTests.swift`** *(new)*
  - Added 3 `@Test` suites covering `WorkspaceWindowMetrics` clamping, live `NSWindow` shrinking from stale `800×867`, `0.0pt` drift across 20 consecutive Compact↔Full transitions, manual resize retention (`540×680`), and 100% `NSHostingView` width fill at `390pt`, `460pt`, and `600pt`.

### Verification
- **Automated QA Suite:** `./scripts/run-qa-tests.sh` -> **181/181 tests across 29 suites passed** (`0.414s`, exit code `0`).
- **Release Build & Signing:** `swift build -c release` (`39.18s`, exit code `0`) -> deployed & signed `TimeStamp.app` (`codesign --verify --deep --strict` valid).
- **Live macOS `TimeStamp.app` Window Bounds & Captures:**
  - Compact Mode launch (against stale `800×867` autosave frame) -> `460×720` (`replica/output/screenshots/compact_after_dark.png`).
  - Full Workspace -> `1080×740` (`replica/output/screenshots/workspace_after_dark.png`).
  - Return to Compact Mode -> `460×720` (`defaults read com.timestamp.desktop`: `ts_compactContentWidth = 460`, `ts_compactContentHeight = 720`, `ts_fullContentWidth = 1080`, `ts_fullContentHeight = 740`).
- **Additional Visual Renders:** Light Mode Compact (`460×720`, `compact_after_light.png`), Resized Dark Compact (`560×720`, `compact_after_resized_560_dark.png`), and Compact Calendar (`460×720`, `compact_after_calendar_dark.png`) fill width cleanly with zero blank outer gutters.
- **Production Data Safety:** Backup written to `~/Library/Application Support/TimeStamp/backups/pre_window_sizing_fix_20261130_124915.json`; existing goals, period records, and tracked entries preserved untouched.

---

## 2026-12-01 — UI Refinement: Centered Workspace Header & Clean Goal Cards

### Goals
1. Remove visual project/client clutter from Goal cards (`GoalsCardView.swift`) to match Toggl Track's clean presentation while preserving every internal goal association, calculation, streak, and priority control.
2. Add a horizontally centered `Workspace` title to the top header of the Full Workspace window (`WorkspaceWindowController.swift`, `TimeStampApp.swift`) without increasing window height, overlapping traffic lights/toolbar controls, or altering Compact Tracker.

### Code Changes
- **`Sources/Views/Common/GoalsCardView.swift`**
  - Removed inline colored project indicator dot, project name (`project.name`), and inline client suffix (`[client.name]`) from `goalRow(...)` so each row displays strictly: priority handle (`1..5`), goal ring/icon, goal title (expanding across available width with `.help(goal.title)` tooltip), progress/cadence subtitle, `🔥` streak badge, `COMPLETED`/`KEEP GOING`/`UNDER LIMIT`/`OVER LIMIT` status, and progress bar.
  - Added `.fixedSize(horizontal: true, vertical: false)` on the streak badge and trailing status action pill so long goal titles use remaining horizontal width cleanly without compressing badges.
  - Preserved all internal `Goal` model fields, `PersistenceStore` links, `isTimerMatching`, `handleKeepGoing`, progress math, streak tracking, and drag-and-drop / context-menu priority ordering untouched.
- **`Sources/App/WorkspaceWindowController.swift` & `Sources/App/TimeStampApp.swift`**
  - Reused existing titlebar hosting mechanism (`syncWorkspaceHeaderTitle(on:colorScheme:)`) so the centered `"Workspace"` title renders cleanly in **both** Full Workspace and Compact Tracker modes inside macOS `NSTitlebarView`.
  - Pinned horizontally to `titlebarView.centerXAnchor` (with leading clearance from `zoomButton.trailingAnchor` / traffic-light buttons) and vertically to `closeButton.centerYAnchor` so it stays dead-center across Compact (`390..600pt`) and Full Workspace (`800..1320pt`) resizes with zero extra window height, zero second bar, and zero hit-testing interference.
  - Preserved Compact Tracker's existing layout and bounds while forwarding `@Environment(\.colorScheme)` and `@AppStorage("appTheme")` from `RootWorkspaceContainer` via `WorkspaceWindowAccessor` across Dark, Light, and System themes.
- **`Tests/WindowLayoutTests.swift`**
  - Updated `"Centered Workspace header aligns horizontally on resize and is visible in both Compact and Full modes"` verifying Compact (`390pt`, `460pt`, `600pt`) and Full (`800pt`, `1080pt`, `1320pt`) horizontal centering (`abs(midX - bar.midX) <= 1.5`), pass-through hit testing, zero overlap with `zoomButton`, `0pt` height expansion, Dark/Light/System appearance sync, and Compact↔Full toggle preservation.
  - Added `"Goal cards hide project & client names while keeping internal project matching, progress, streaks & priority intact"` verifying rendered `GoalsCardView` text via `ImageRenderer` + macOS `Vision` OCR alongside goal-project matching, streak count, and manual priority ordering assertions.

### Verification
- **Automated QA Suite:** `./scripts/run-qa-tests.sh` -> **183/183 tests across 29 suites passed** (`0.665s`, exit code `0`).
- **Release Build & Signing:** `swift build -c release` (`38.95s`, exit code `0`) -> deployed & signed `TimeStamp.app` (`codesign --verify --deep --strict`: valid on disk, satisfies Designated Requirement).
- **Live macOS `TimeStamp.app` Visual Captures Inspected:**
  - Compact Tracker Dark (`448×866`, `compact_clean_goals_dark.png`), Compact Min-Width Dark (`390×720`, `compact_header_dark_390.png`), & Compact Light (`460×720`, `compact_clean_goals_light.png`): centered `"Workspace"` inside titlebar cleanly separated from traffic lights, full goal titles (`Eng Voca For Use 35 Minutes`, `Academic Deep 3 Hourse`, etc.) alongside `🔥 3` and `COMPLETED`/`KEEP GOING`.
  - Full Workspace Dark (`1080×740`, `workspace_header_dark_1080.png`), Resized Dark (`800×632`, `workspace_header_dark_800.png`), & Full Light (`1080×740`, `workspace_header_light_1080.png`): centered `"Workspace"` aligned cleanly with traffic lights & clean project-free Goal cards.
- **Production Data Safety:** Backup created at `~/Library/Application Support/TimeStamp/backups/pre_workspace_header_ui_20261201_194121.json`; `timestamp_store.json` verified identical (`SHA-256: 217d9e81801a802c78f13934fcdf5e3cc4af2b9989845153cda11f645493f397`), and user window/theme preferences restored cleanly (`isFullWorkspace = 0`, `appTheme = system`, `448×866` / `1264×858`).

---

## 2026-12-02 — Interactive Multi-Series Goal Daily Investment Line Chart

### Feature Overview
Upgraded the Goal Statistics & Streaks sheet with a read-only, interactive multi-series Swift Charts line graph visualizing day-by-day time invested across each qualifying project associated with a goal (positioned directly below the Goal Statistics & Streaks hero summary card and above Current Period Progress).

### Architecture & Code Changes
- **`Sources/Core/Goals/GoalInvestmentCalculator.swift`** *(new)*
  - Added pure read-only analytics engine supporting `GoalInvestmentRange` (`Last 7 Days` default, `Last 30 Days`, `Last 90 Days`, `All Time`), `GoalInvestmentSeries`, `GoalInvestmentPoint`, `GoalInvestmentDaySummary`, and `GoalInvestmentSnapshot`.
  - Reuses `GoalProgressCalculator.entryMatchesCriteria` and cadence weekday filtering cleanly; groups qualifying entries by `projectId` (or single `"No Project"` `#8E8E93` series for unassigned goals), never generating artificial zero series or showing projects with zero time in the selected range.
  - Reuses exact `Project.colorHex` (`Color(hex:)`) as the single source of truth across lines, point markers, legend pills, and tooltips.
  - Splits midnight-crossing entries and active timers proportionally across local calendar days, deduplicates by `entry.id` and `pomodoroSessionId`, represents zero-investment days explicitly (`0s`), computes `TOTAL INVESTMENT`, `DAILY AVERAGE` (including zero days), and half-window `TREND` (`Improving`/`Declining`/`Stable`), and keeps full underlying `dailySummaries` when long All-Time spans use weekly chart buckets.
- **`Sources/Views/Goals/GoalInvestmentChartCardView.swift`** *(new)*
  - Implemented native Swift Charts multi-series `LineMark` + circular `PointMark` visualization with monotone curves, dynamic minute/hour Y-axis ticks, adaptive calendar X-axis labels, and horizontal gridlines.
  - Added segmented Date-Range picker (`Last 7 Days` / `Last 30 Days` / `Last 90 Days` / `All Time`), 3 metric summary cards (`TOTAL INVESTMENT`, `DAILY AVERAGE`, `TREND`), interactive multi-select project filter legend, live `.onContinuousHover` crosshair (`RuleMark`) + point halo highlight + floating date tooltip with exact recorded durations, and click-to-pin selected day entry details drawer (`Clear` button).
- **`Sources/Views/Goals/GoalStatisticsView.swift` & `Sources/Models/PersistenceStore.swift`**
  - Embedded `GoalInvestmentChartCardView(goal: goal).id(goal.id)` strictly below `heroSummaryCard` and above `currentPeriodCard` inside the existing scrollable `GoalStatisticsView` (`630×720`), leaving all existing summary/streak/progress/history cards and `archiveGoal` intact.
  - Added read-only `PersistenceStore.investmentSnapshot(...)` delegation helper.
- **`Tests/GoalInvestmentChartTests.swift`** *(new)*
  - Added 7 comprehensive `@Test` suites covering all 14+ test scenarios: single-project exact color, multi-project 3-line & unused-project omission, unassigned `"No Project"` goal, multiple entries per day, zero-investment days, exact tooltip precision formatting, legend solo/compare filtering, all 4 date ranges + All Time >120d weekly buckets with daily preservation, midnight crossing, timezone shifts (`Asia/Tokyo` vs `America/Los_Angeles`), live active timer inclusion, Pomodoro `pomodoroSessionId` deduplication, disk restart + custom color persistence, Dark/Light `GoalStatisticsView` `ImageRenderer` snapshots, and zero mutation to streak/progress/priority state.

### Verification
- **Automated QA Suite:** `./scripts/run-qa-tests.sh` -> **190/190 tests across 30 suites passed** (`0.681s`, zero compiler warnings, exit code `0`).
- **Debug & Release Builds + Signing:** `swift build` (`0.19s`) and `swift build -c release` (`43.04s`, exit code `0`) succeeded -> deployed to signed `TimeStamp.app` (`codesign --verify --deep --strict`: valid on disk / satisfies Designated Requirement) and launched (`PID 23454`).
- **Real DB & Visual Captures Inspected:**
  - Production DB renders (`Eng Voca For Use 35 Minutes` Dark & Light: `goal_stats_prod_vocab_dark.png`, `goal_stats_prod_vocab_light.png`; `Academic Deep 3 Hourse` showing only `DS` `#30D158` Dark: `goal_stats_prod_academic_dark.png`).
  - Multi-project 3-series renders (`EngVocaForUse` `#30D158`, `IELTS Listening` `#FF453A`, `English Grammar` `#5C3BFE`: `goal_stats_multiproject_dark.png`, `goal_stats_multiproject_light.png`) plus crosshair & floating tooltip (`December 1, 2026`, exact durations + pinned entry drawer) in Dark & Light (`goal_chart_tooltip_pinned_dark.png`, `goal_chart_tooltip_pinned_light.png`).
- **Production Data Safety:** Pre-change backup created at `~/Library/Application Support/TimeStamp/backups/pre_goal_linechart_20261202_115346.json` (`SHA-256: fbc3068fb6cdd14fae16876baf3071b26c5f43545ab84292420c3bac74607fa3`).

---

## 2026-12-04 — Canonical Start-Date Midnight Attribution & Completed-Only Historical Analytics (`BUG-11`)

### Root Causes Identified
1. **Pause/Resume `startDate` Mutation:** `TimerManager.resumeInternal(at:)` previously overwrote `entry.startDate = now` while leaving prior duration in `accumulatedDuration`, with no `[TimeEntrySegment]` records.
2. **Inconsistent Midnight & Running-Timer Attribution:** `GoalInvestmentCalculator` previously split cross-midnight entries and blended provisional active duration with saved history, while `WeeklyActivityChartView` lacked `endDate != nil` filtering, `DailyProgressCardView` included unfinished running timers, and `GoalStreakManager.reconcileRecords` lacked an `isOpen` check before passing `activeEntry`.

### Code & Aggregation Changes
- **`Sources/Core/Date/DateHelper.swift`**
  - Added shared canonical reporting helpers (`reportingDay(for:calendar:)`, `completedEntries(in:)`, `completedEntries(in:onDay:calendar:)`, `totalCompletedDuration(in:onDay:calendar:)`) attributing 100% of every completed entry to its original `startDate` calendar day with duplicate ID / `pomodoroSessionId` protection.
- **`Sources/Models/TimeEntry.swift`, `Sources/Core/Timer/TimerManager.swift`, `Sources/Core/System/IdleDetectionManager.swift`, `Sources/Views/Entries/EntryEditSheet.swift`, `Sources/Views/Calendar/DayTimelineGridView.swift`, & `Sources/Views/Calendar/WeekTimelineGridView.swift`**
  - Added backward-compatible `TimeEntrySegment` + `segments` tracking (`currentSegmentStartDate`, `effectiveDuration(at:)`, `syncCompletedRange(start:end:)`) preserving original `entry.startDate` across pause/resume and idle trim cycles, plus phase-aligned 1s ticks and shared `lastTickTimestamp`.
- **`Sources/Core/Goals/GoalInvestmentCalculator.swift`, `Sources/Views/Goals/GoalInvestmentChartCardView.swift`, `Sources/Models/PersistenceStore.swift`, & `Sources/Core/Goals/GoalStreakManager.swift`**
  - Updated `GoalInvestmentCalculator` (`buildPersistedBase` + `buildSnapshot(from:)`) to aggregate strictly completed entries (`DateHelper.completedEntries`) attributed 100% to `entry.startDate`, exclude unfinished running timers by default (`includeLiveTimer = false`), keep floor formatting (`.rounded(.down)`), and compute Total Investment, Daily Average, Trend, and tooltips purely from saved entries (refreshing immediately on Stop via `PersistedInvestmentMemoizer`).
  - Guarded `GoalStreakManager.reconcileRecords` with `isOpen` so closed historical periods never include active running entries across midnight.
- **`Sources/Views/Dashboard/DailyProgressCardView.swift`, `Sources/Views/Dashboard/WeeklyActivityChartView.swift`, `Sources/Views/Entries/EntriesListView.swift`, `Sources/Views/Tracker/CompactTrackerView.swift`, `Sources/Views/Reports/ReportsView.swift`, `Sources/Views/Reports/ReportsDailyBarChartView.swift`, & `Sources/Views/Reports/ReportsWeeklyMatrixView.swift`**
  - Unified all analytics, Dashboard Today's Progress / Weekly Activity, Timer & Entries history, and Reports views onto `DateHelper`'s single completed-entry / original `startDate` attribution pipeline.
- **`Tests/GoalInvestmentChartTests.swift`, `Tests/DashboardTests.swift`, `Tests/DateHelperTests.swift`, `Tests/GoalEngineTests.swift`, `Tests/GoalsAndStorageRepairTests.swift`, & `Tests/WindowLayoutTests.swift`**
  - Added deterministic fixed-clock tests `15a`–`15d` and `testDashboardCanonicalStartDateAttributionAndRunningExclusion` covering all 13 Toggl-style midnight/restart/idle/multi-project/consistency scenarios.

### Verification
- **Automated QA Suite:** `./scripts/run-qa-tests.sh` -> **195/195 tests across 30 suites passed** (`47.968s`, exit code `0`).
- **Debug & Release Builds + Signing:** `swift build` (`0.19s`) and `swift build -c release` (`42.14s`, exit code `0`) -> copied & codesigned `TimeStamp.app` (`codesign --verify --deep --strict`: valid) -> launched cleanly (`PID 26091`).
- **Production Data Safety:** Backup stored at `~/Library/Application Support/TimeStamp/backups/pre_toggl_attribution_20261204_010126.json`; `timestamp_store.json` verified untouched (`SHA-256: e0a173fcae0704c06bbbcef9d9a47a3b66ad246e0155ee7a4f6c881a09a40a16`).

---

## 2026-12-04 — Toggl Track-Style Grouped Time Entries

### Feature Overview
Implemented clean Toggl Track-style same-day time-entry grouping across both Compact Tracker and Full Workspace (`EntriesListView`), collapsing entries that share calendar reporting day, normalized description, and stable `projectId` into expandable count-badged rows while keeping every individual `TimeEntry` record untouched in storage.

### Code Changes
- **`Sources/Core/Date/EntryGroupingHelper.swift`**
  - Added `EntryGroupingMode` (`.projectAndDescription` for Toggl list grouping by `DateHelper.reportingDay`, trimmed description, and stable `projectId`; `.exactAttributes` retained for backward-compatible `groupSimilar`).
  - Added `date`, `normalizedDescription`, `uniqueTagIds`, `uniqueTaskIds`, `billableEntryCount`, `hasMixedBillableStatus`, and `hasAnyFavorite` metadata helpers on `GroupedEntryItem`, plus stable group IDs independent of child entry IDs so deletions/edits inside an expanded group keep expansion intact.
- **`Sources/Views/Entries/EntriesListView.swift`**
  - Changed `@AppStorage("groupSimilarEntries")` default from `false` to `true`, synced `dayGroups` to `store.defaultCalendar`, exposed pure `filterCompletedEntries(...)` pipeline, and replaced legacy `groupedEntryRow` with `GroupedEntryHeaderRow` + indented child accent rail showing count badge (`2`), project/client/task/tag distinctions, billable/mixed-billable indicator (`$` / `$ 1/2`), summed duration, hover Play trigger, and full child `TimeEntryRowView` editing/deletion/undo when expanded.
- **`Tests/GroupedEntriesTests.swift`** *(new)*
  - Added 6 comprehensive `@Test` cases covering all 12 scenarios (2 & 4+ grouped entries, differing descriptions, distinct project UUIDs with shared names, empty/whitespace descriptions, cross-day & midnight `startDate` grouping, collapsed/expanded Light & Dark Vision OCR verification, individual edit/delete/undo stability, search & filter accuracy, and zero duplicate calculations).

### Verification
- **Automated QA Suite:** `./scripts/run-qa-tests.sh` -> **201/201 tests across 31 suites passed** (`1.245s`, exit code `0`).
- **Debug & Release Builds + Signing:** `swift build` (`0.21s`) and `swift build -c release` (`46.48s`, exit code `0`) -> copied & codesigned `TimeStamp.app` (`codesign --verify --deep --strict`: valid) -> launched cleanly (`PID 35643`).
- **Production Data Safety:** `timestamp_store.json` verified untouched (`SHA-256: 40736aa3f24de5d71a9caa217dda31457514eec724adfc38e4846b780bd7a560`).

---

## 2026-12-04 — Group-Level Description Editing

### Feature Overview
Implemented group-level description creation and editing for Toggl-style grouped time entries using the existing `EntryEditSheet` editor, atomically persisting description updates across all constituent `TimeEntry` records without merging database rows or disturbing timestamps, projects, tasks, tags, or billable attributes.

### Code Changes
- **`Sources/Models/PersistenceStore.swift`**
  - Extracted `writeSnapshotToDisk() throws` from `save()` and added `@discardableResult public func updateGroupDescription(entryIds: [UUID], newDescription: String) -> Bool` to trim and update `entryDescription` + `updatedAt` across all matching records atomically, rolling back in-memory mutations if disk persistence fails.
- **`Sources/Core/Date/EntryGroupingHelper.swift`**
  - Added `public static func groupIdentifier(reportingDay: Date, projectId: UUID?, description: String) -> String` and reused it inside `EntryGroupingHelper.group(...)` for deterministic group key construction.
- **`Sources/Views/Entries/EntryEditSheet.swift`**
  - Added `EntryEditMode.editGroupDescription(GroupedEntryItem)`, optional `onGroupDescriptionSaved` callback, auto-focused `Description` input (`@FocusState`), mode-specific headers/save titles (`"Add Group Description"` / `"Edit Group Description"` / `"Save Description"`), read-only group summary card (`count entries`, project, total duration, metadata preservation note), and `.editGroupDescription` persistence handling.
- **`Sources/Views/Entries/EntriesListView.swift`**
  - Added `@State public var selectedGroupForDescriptionEdit: GroupedEntryItem?` sheet presentation (preserving `expandedGroupIds` across renames via `EntryGroupingHelper.groupIdentifier(...)`), clickable `+ Add description` pill (without duplicate `(No description)` text when empty) / existing description button with hover pencil affordance in `GroupedEntryHeaderRow`, and context-menu actions (`Add description...` / `Edit group description...`).
- **`Tests/GroupedEntriesTests.swift` & `Tests/WindowLayoutTests.swift`**
  - Added test `"11-12. Group-level add/edit description updates all records atomically, preserves metadata & survives restart; individual description edit regroups cleanly"` covering Dark/Light empty group rendering (verifying `+ Add description` present and `(No description)` hidden), non-empty description rendering (no `+ Add description` or `(No description)`), Dark/Light `EntryEditSheet(.editGroupDescription)` OCR, atomic multi-entry add/edit + metadata preservation, cold store reload, read-only disk failure rollback, and single-child regrouping.
  - Updated `extractRenderedText(from:)` in `Tests/GroupedEntriesTests.swift` and `Tests/WindowLayoutTests.swift` to use `.fast` recognition + CoreML CPU `MLComputeDevice` (`renderer.scale = 2.0` Retina rendering) so Vision OCR runs deterministically without blocking on `ANECompilerService`.

### Verification
- **Automated QA Suite:** `./scripts/run-qa-tests.sh` -> **202/202 tests across 31 suites passed** (`0.945s`, exit code `0`).
- **Debug & Release Builds + Signing:** `swift build` (`0.20s`) and `swift build -c release` (`44.96s`, exit code `0`) -> copied & codesigned `TimeStamp.app` (`codesign --verify --deep --strict`: valid) -> launched cleanly (`PID 40172`).
- **Production Data Safety:** `timestamp_store.json` verified untouched (`SHA-256: 4bf9e393edf580b7387d88d80b3fa7863f0203540cd47a67ab498ea08536421a`).
