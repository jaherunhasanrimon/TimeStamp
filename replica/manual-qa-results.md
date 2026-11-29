# TimeStamp — Manual macOS Acceptance QA Results

**Build Under Test:** `TimeStamp.app` (Release build, `com.timestamp.desktop`, `arm64`)  
**Started:** 2026-11-26  
**Rule:** Source code frozen during manual acceptance testing; production data preserved.

---

## Live QA Checklist

| # | Acceptance Test | Status | Notes / Classification |
| :-: | :--- | :---: | :--- |
| 1 | Timer start, pause, stop and resume | **IN PROGRESS** | Active timer continuous run (>12 min without false idle popup) verified on live `TimeStamp.app` (`BUG-08` fix working); confirm start/pause/stop/resume cycle to mark full Test 1 PASS. |
| 2 | Manual time entry | **NOT TESTED** | — |
| 3 | Project and task creation | **NOT TESTED** | — |
| 4 | Tag creation and selection | **NOT TESTED** | — |
| 5 | Billable tracking | **NOT TESTED** | — |
| 6 | Goal creation and Keep Going | **NOT TESTED** | — |
| 7a | Pomodoro & normal timer synchronization (`TEST A` countdown, `TEST B` top-bar Stop, `TEST C` Pomodoro Stop) | **PASS** | **Manually verified 2026-11-29 on actual macOS `TimeStamp.app` release build:** `TEST A`, `TEST B`, and `TEST C` passed; `BUG-09` closed. (`178/178` automated tests preserved.) |
| 7b | Pomodoro break phases, auto-transitions, count-up & sound/notifications | **NOT TESTED** | Live break countdown, `autoStartBreaks`/`autoStartFocus`, count-up toggle & completion sound playback still require interactive QA. |
| 8 | Calendar editing and drag-and-drop | **NOT TESTED** | — |
| 9 | Reports and exports | **NOT TESTED** | — |
| 10 | Menu bar controls | **NOT TESTED** | — |
| 11 | Floating mini-timer | **NOT TESTED** | — |
| 12 | Global shortcuts | **NOT TESTED** | — |
| 13 | Notifications | **NOT TESTED** | — |
| 14a | Idle detection (12-minute active usage — no false triggers) | **PASS** | **Verified 2026-11-28 on actual macOS `TimeStamp.app` release build:** Actively used Mac for >12 min with normal timer running; zero false idle-resolution dialogs appeared, timer continued correctly, previous issue not reproduced. Diagnostic logging preserved. |
| 14b | Idle detection (genuine inactivity prompt & 4 actions) | **PENDING** | Genuine inactivity wait past threshold + verifying all 4 resolution actions (`Discard idle time & continue`, `Discard idle time`, `Keep idle time`, `Add as new entry`) pending separate verification. |
| 15 | Light and dark modes | **NOT TESTED** | — |
| 16 | Application restart and data persistence | **NOT TESTED** | — |

---

## Detailed Findings & Failure Log

### Test 1 — Timer Start, Pause, Stop and Resume

**Classification:** Code Defect  
**Severity:** High (blocks basic timer usage)  
**Status:** Fixed — requires manual re-verification

**Observed failure:**  
Immediately after clicking the Play button to start a timer, the idle-resolution sheet appeared with the message "You were inactive for 0m". This occurred within the first ~22 seconds of a fresh timer session.

**Root cause:**  
`IdleDetectionManager.evaluateIdleState()` queried `CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .null)` and compared the raw value directly against the idle threshold. This raw HID reading is a system-wide counter that accumulates regardless of whether a TimeStamp timer is running. If the user's Mac had been idle (or if they interacted with the app launcher rather than the mouse/keyboard), the system HID counter could already exceed the threshold the moment the timer starts.

**Fix applied (D-IDLE-01):**  
- Added `timerSessionStartedAt: Date?` to `IdleDetectionManager`.  
- `evaluateIdleState` now computes `effectiveIdleSeconds = min(rawHIDSeconds, secondsSinceSessionStart)`. Idle time that predates the timer session start is excluded.  
- Added `notifyTimerStarted(at:)` public method which records the session start date and dismisses any lingering stale prompt.  
- `IdleDetectionManager.startMonitoring()` wires an `onTimerSessionStarted` callback into `TimerManager` to avoid a singleton initialisation cycle.  
- `TimerManager.start()` and `resume()` fire `onTimerSessionStarted` to reset the baseline.  
- `TimerManager.restoreActiveSession()` fires `onTimerSessionStarted(Date())` on launch so that a restored running session is also protected.

**Files changed:**  
- `Sources/Core/System/IdleDetectionManager.swift`  
- `Sources/Core/Timer/TimerManager.swift`  
- `Tests/Phase5SystemIntegrationTests.swift` (3 new regression tests added; Path A existing test updated)

**Test suite:** 132/132 passing (exit code 0)

---

### Test 1 Follow-Up Regression — False Trigger After 10 Minutes of Active Usage (`BUG-08`)

**Classification:** Code Defect (`CGEventType.null` instead of `kCGAnyInputEventType`)  
**Severity:** Critical (breaks continuous tracking past idle threshold)  
**Status:** Active-Usage Verification **PASS** (2026-11-28, actual macOS `TimeStamp.app`); Genuine Inactivity Test **PENDING**

**Observed failure:**  
With active timer `"Research"` running cleanly past 10 minutes (`00:10:31` in UI, `10m` idle threshold) during continuous Mac usage, the idle-resolution sheet triggered `"You were inactive for 10m"`.

**Root cause:**  
`IdleDetectionManager` queried `CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .null)`. On macOS, `.null` (`0`) measures elapsed time since the last null event (~4+ hours / `15,856s+` live on this Mac), NOT user keyboard/mouse/scroll input. D-IDLE-01 only clamped `min(rawIdle, sessionAge)`, which hid the broken sensor until `sessionAge >= 10m` and then guaranteed a false trigger at `10m`.

**Fix applied:**  
- Replaced `.null` with `IdleDetectionManager.anyInputEventType = CGEventType(rawValue: ~0 as UInt32)!` (`kCGAnyInputEventType`, `0xFFFFFFFF`), verified live on macOS (`0.004s–31.3s` vs `.null` `15856s`).  
- Preserved session-start clamping, wake floor (`SleepWakeMonitor`), resolution floor (`keepIdleTime`), restored-session startup baseline, and `onTimerSessionEnded` cleanup.  
- Added diagnostic logging (`os.Logger` + `~/Library/Logs/TimeStamp/idle-diagnostics.log`) and live `IdleDiagnosticsView` HUD (`Settings -> Idle & Reminders` and `Timer -> Idle Diagnostics...`). *(Temporary diagnostic logging intentionally kept active for remaining genuine-idle QA.)*

**Automated verification (deterministic simulated clock):**  
All **138/138 tests in 25 suites** pass (including 10 dedicated idle scenarios covering mouse move, key press, mouse click, 15m active usage, 15m pre-timer idle, 10m genuine idle, last-input delta math, pause/resume, sleep/wake, and Pomodoro independence).

**Interactive macOS Verification Results (`TimeStamp.app` Release Build, 2026-11-28):**  
- **12-Minute Active-Usage Idle Detection Test — PASS:** Verified on the actual macOS `TimeStamp.app` release build. Mac was used actively for >12 minutes while a normal TimeStamp timer ran continuously. No false idle-resolution dialog appeared, the timer continued tracking accurately, and the previous 10-minute false-trigger regression was not reproduced.
- **Genuine Inactivity Trigger & 4-Option Resolution Test — PENDING:** Separate physical test leaving the Mac genuinely inactive past the configured threshold and exercising all four resolution actions remains pending.


---

### Test 7 — Pomodoro Countdown & Bidirectional Stop/Pause Synchronization (`BUG-09`)

**Classification:** Code Defect (Top Bar Elapsed Display + Unidirectional Stop + Missing Stop Button / Paused Toggle Bug)  
**Severity:** Critical (Broken UI synchronization & orphaned Pomodoro sessions)  
**Status:** **CLOSED — RESOLVED (Manually Verified PASS on `TimeStamp.app` Release Build, 2026-11-29)**

**Automated & Offscreen Verification Preserved (2026-11-29):**
- `./scripts/run-qa-tests.sh` -> **178/178 tests across 28 suites passed** (`0.261s`, exit code `0`), including 6 tests in `Tests/PomodoroSyncTests.swift`.
- `swift build -c release` (`37.80s`) -> deployed & signed `TimeStamp.app` (`codesign --verify` valid), launched cleanly (`PID 32948`).
- Production data preserved (`SHA-256: 99f0bf51cd40701618ee8f00e073aaa32d201a9e4af5c58d0112dc8a2df86108`, backup `pre_pomodoro_sync_fix_20261129_185511.json`).
- Offscreen visual renders (`pomodoro_sync_top_and_window_dark.png`, `pomodoro_sync_menubar_dark.png`) confirmed synchronized `24:00` countdown in top bar, Pomodoro window, and Menu Bar popover alongside internal elapsed `TODAY TOTAL 0:01:00`.

**Manual macOS Acceptance Test Results (`TimeStamp.app` Release Build, 2026-11-29):**
- **TEST A — Countdown Synchronization: PASS**
  - Verified on actual macOS `TimeStamp.app`: Top timer and Pomodoro countdown displayed the exact same remaining time and stayed synchronized throughout focus countdown.
- **TEST B — Stop from Top Timer: PASS**
  - Verified on actual macOS `TimeStamp.app`: Clicking the red Stop button in the main timer bar stopped Pomodoro simultaneously and saved the linked time entry accurately.
- **TEST C — Stop from Pomodoro: PASS**
  - Verified on actual macOS `TimeStamp.app`: Clicking Stop inside the Pomodoro interface stopped the normal timer simultaneously and saved the linked time entry accurately.
- **BUG-09 Closed:** Pomodoro and normal timer synchronization verified PASS without modifying source code or production data. *(Note: Standalone Pomodoro break transitions, auto-starts, count-up display & sound alerts remain tracked separately under item `7b` as NOT TESTED.)*
