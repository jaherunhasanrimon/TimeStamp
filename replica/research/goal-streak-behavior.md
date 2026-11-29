# Toggl Track Goal Streaks & Consistency Reference Behavior

**Reference Sources:**
- Official Toggl Track documentation (`https://docs.toggl.com/goals-in-toggl-2.0`, Toggl Track Help Center — *Goals in Toggl Track*)
- Existing verified TimeStamp baseline: [`goals-behavior.md`](goals-behavior.md)

Where official Toggl public documentation summarizes behavior briefly or omits internal implementation details (or covers features not present on free desktop views, such as full historical statistics breakdowns and shareable celebration cards), each section below explicitly distinguishes **Verified from Toggl Docs** vs **TimeStamp Reconstruction / Engineering Inference**.

---

## 1. How Toggl Calculates Current Streaks

- **Verified from Toggl Docs:**
  - Goals display a progress indicator and continuous **streak counter** counting the consecutive number of recurrence periods (days, weekdays, or weeks) where the user successfully satisfied the goal's target.
  - Only matching time entries within each recurrence period (filtered by project/client/task/tag/billable settings) count toward that period's outcome.
- **TimeStamp Reconstruction:**
  - Walking backwards chronologically through evaluable periods up to the latest closed period (plus the current period once satisfied for `At least` goals), `currentStreak` counts unbroken `.success` outcomes until a `.missed` or `.overLimit` outcome is encountered.
  - Non-applicable periods (e.g., weekends on `.weekdays` cadence, or days outside `[startDate, endDate]`) are skipped cleanly without adding to or breaking the chain.

---

## 2. How Best Streaks Are Calculated

- **Verified from Toggl Docs:**
  - Toggl Track's Timer Goal row prominently surfaces the active streak on the Goal item; public Toggl documentation does not expose an elaborate "All-Time Best Streak" analytical equation on the web sidebar.
- **TimeStamp Reconstruction (Independent Enhancement):**
  - `bestStreak` scans all chronological `GoalPeriodRecord` entries for a goal from creation to present and records the maximum contiguous run of `.success` periods ever achieved (`max(bestStreak, currentRun)`).
  - When `currentStreak` later resets to `0` after a missed period, `bestStreak` remains preserved in historical records.

---

## 3. When a Streak Increases

- **Verified from Toggl Docs:**
  - **At least goals:** The current period transitions to successful as soon as logged matching duration reaches or exceeds the target (`actualDuration >= targetDuration`). In Toggl, completed progress bars turn green and reflect the extended streak.
  - **Less than goals:** Progress remains valid only while staying under/at the ceiling (`actualDuration <= targetDuration`), and final confirmation occurs only when the period finishes without crossing the limit.
- **TimeStamp Implementation Rule:**
  - An **At least** goal increments the visible streak upon hitting `actualDuration >= targetDuration` in the active period (once per period, never twice in the same period).
  - A **Less than** goal NEVER prematurely increments the streak while the current period is still running; it increments only once the period boundary closes with `actualDuration <= targetDuration`.

---

## 4. When a Streak Resets

- **Verified from Toggl Docs:**
  - Missing the target for a completed recurrence period breaks the consecutive chain and resets `currentStreak` back to `0`.
  - Exceeding the maximum limit of a **Less than** goal immediately fails that period (`Over Limit`), breaking the streak.
  - In Toggl Track, editing core parameters of an active goal is disallowed (users create a new goal instead, resetting the streak).
- **TimeStamp Improvement Over Toggl:**
  - Missing a closed daily/weekday/weekly period resets `currentStreak = 0` while preserving historical `.missed`/`.overLimit` records and `bestStreak`.
  - Unlike Toggl, TimeStamp permits editing goal targets; historical closed `GoalPeriodRecord` entries preserve the `targetDuration`, `targetType`, `cadence`, `filterSnapshot`, and `goalConfigVersion` active during those closed periods so edits do not retroactively falsify past weeks/days.

---

## 5. Daily, Weekday, Weekly (Selected Days), and Monthly Goal Streak Behavior

| Cadence | Evaluation Unit | Reset / Break Boundary | Non-Working / Boundary Rule | Source Basis |
| :--- | :--- | :--- | :--- | :--- |
| **Daily** (`Every day`) | Each local calendar day (`00:00` → next day `00:00`) | Midnight local time | Missing any single day breaks streak | Verified (Toggl Docs) |
| **Weekday** (`Every weekday`) | Each Monday–Friday individually | Midnight ending each weekday | **Sat & Sun are skipped** (`.notApplicable`); weekend days neither increment nor break a Mon–Fri streak | Verified (Toggl Docs) |
| **Weekly** (`Every week`) | Full 7-day calendar week anchored to user's configured `firstWeekday` | End of configured week | Default Monday (`2`), configurable (`1` Sun, `7` Sat); supports optional **Selected Days** (`selectedWeekdays`, e.g., Mon/Wed/Fri) where unselected days' time entries & live timers are excluded while the weekly evaluation window stays the full week | Toggl 2.0 Goal Spec + Standard Calendar Alignment |
| **Monthly** (`Every month`) | Exact local calendar month (`1st 00:00` → next month `1st 00:00`) | First midnight of following month | Handles 28, 29 (leap year e.g., Feb 2024), 30, and 31-day months via `Calendar.date(byAdding: .month, value: 1, to:)`; `"Less than"` monthly goals finalize `.success` only after month end | Toggl 2.0 Goal Spec |

All calendar arithmetic uses local `Calendar.date(byAdding: .day/.month, ...)` and weekday-offset boundaries rather than fixed `86,400s` or `30d` durations, ensuring exact 23-hour/25-hour Daylight Saving Time days, leap-year February boundaries, and timezone resilience.

### Selected Days for Weekly Goals — Evaluation Semantics
- When a Weekly goal specifies a custom weekday subset (`selectedWeekdays`, e.g. Mon/Wed/Fri):
  - Only entries whose `startDate` local weekday is inside `selectedWeekdays` contribute toward weekly tracked duration (for both live progress bars and persisted `GoalPeriodRecord` totals).
  - Unselected days (e.g., Tuesday, Thursday, Saturday, Sunday) never count toward the weekly target — even if a timer runs or entries match the same project/tags.
  - Because `GoalFilterSnapshot` stores `selectedWeekdays`, editing active weekdays later never retroactively invalidates closed historical weeks.
  - Streaks extend per consecutive successful **week** (evaluated at the weekly period boundary), and missing a week (including logging only on excluded weekdays) resets the weekly streak to `0`.

---

## 6. How "Less Than" Goals Are Evaluated

- **Verified from Toggl Docs:**
  - Designed to enforce an upper cap (e.g., *"Spend less than 1 hour in meetings daily"*).
  - Staying at or under target (`actualDuration <= targetDuration`) satisfies the ceiling; exceeding it flags the goal as failed / **Over Limit**.
- **Critical Timing Rule:**
  - While the current period is still in progress and `actualDuration <= targetDuration`, the outcome MUST remain `.inProgress` — NOT `.success` — because additional matching time entries could still push the period over limit before it closes.
  - Only after `periodEnd <= now` is `.success` confirmed.
  - Conversely, if `actualDuration > targetDuration` while the period is still open, it immediately evaluates as `.overLimit` (unless later corrected by editing/deleting the offending entry before period close).

---

## 7. How an Incomplete Current Period Is Treated

- **Verified from Toggl Docs:**
  - At the start of a new day/week, before the day ends, having `0h` tracked for an **At least** goal does **not** erase yesterday's completed streak. Your prior `currentStreak` remains intact while today's progress bar fills.
- **TimeStamp Rule:**
  - An unfinished current period with unmet target is classified `.inProgress` and is excluded from the backward streak-break check.
  - If today later closes without hitting the target, rollover reconciliation marks yesterday `.missed` and resets `currentStreak` to `0`.

---

## 8. Creating a Goal Partway Through a Period

- **Verified from Toggl Docs (`goals-behavior.md` §7):**
  - Newly created goals evaluate against matching entries within the **current active recurrence period** (e.g., today for daily, current week for weekly).
  - Periods strictly **before** the goal's `startDate` / creation day are **never** backfilled as missed or fabricated into historical streaks.
- **Example (Mid-Period Weekly Creation):**
  - If a Weekly goal (Mon–Sun) is created on Wednesday, the current week is the first period (`[Mon, NextMon)`). Prior closed weeks do not count as missed (`0 missed`, `0 streak`). If the user hits the weekly target by Sunday, that week counts as `.success` (`streak = 1`).
  - Newly created goals always start with `0` missed historical periods and empty historical rate until at least one evaluable outcome completes.

---

## 9. How Edited or Deleted Time Entries Affect Previous Goal Results

- **Inferred / Deterministic Persistence Model:**
  - Because `GoalPeriodRecord` stores tracked totals per `(goalId, periodKey)` derived from actual `TimeEntry` rows, editing a past entry's duration/project/tags/billable flag or deleting a past entry automatically triggers period reconciliation for affected periods.
  - Crucially, closed historical periods recalculate `actualDuration` and `outcome` using that **period's preserved historical configuration snapshot** (`targetDuration`, `targetType`, filter criteria, `goalConfigVersion`), rather than silently imposing a newer goal target edited weeks later.
  - Removing or shortening an entry in a past day so it drops below target transitions that record from `.success` → `.missed` and recomputes `currentStreak` and `bestStreak` accurately. Deleting a **Goal** never deletes underlying `TimeEntry` rows.

---

## 10. Goal End Dates and Archiving

- **Verified from Toggl Docs (`UNTIL` end date & archiving):**
  - Goals with an `endDate` (`UNTIL`) stop tracking new periods once `nowDay > startOfDay(for: endDate)`.
  - Past periods up to `endDate` remain permanently recorded; elapsed days *after* `endDate` are `.notApplicable` and do not break the final streak achieved before expiration.
  - **Archiving (`isArchived` / `archivedAt`):** Archiving removes a goal from the active compact tracker checklist while preserving all historical `GoalPeriodRecord` rows, current/best streak statistics, and success-rate history for inspection in Goal Statistics (and restoration if unarchived).
