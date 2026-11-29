import Foundation

/// Pure calculator for real-time and period Goal progress evaluation.
///
/// Architectural separation invariant:
/// - Calculates tracked time vs goal target ONLY.
/// - Never reads or mutates `Goal.priorityOrder` (`GoalPriorityManager`).
/// - Never maintains or mutates historical streak state (`GoalStreakManager`).
public enum GoalProgressCalculator {

    /// Checks whether a `TimeEntry` satisfies a goal filter specification.
    public static func entryMatchesCriteria(
        entry: TimeEntry,
        projectId: UUID?,
        projectIds: [UUID] = [],
        clientId: UUID?,
        taskId: UUID?,
        tagIds: [UUID],
        billableFilter: GoalBillableFilter,
        projects: [Project]
    ) -> Bool {
        let allowedProjectIds = projectIds.isEmpty ? (projectId.map { [$0] } ?? []) : projectIds
        if !allowedProjectIds.isEmpty {
            guard let entryProjectId = entry.projectId,
                  allowedProjectIds.contains(entryProjectId) else { return false }
        } else if let cId = clientId {
            guard let entryProjectId = entry.projectId,
                  let proj = projects.first(where: { $0.id == entryProjectId }),
                  proj.clientId == cId else { return false }
        }

        if let tId = taskId {
            guard entry.taskId == tId else { return false }
        }

        if !tagIds.isEmpty {
            guard entry.tagIds.contains(where: { tagIds.contains($0) }) else { return false }
        }

        switch billableFilter {
        case .all:
            break
        case .billableOnly:
            guard entry.isBillable else { return false }
        case .nonBillableOnly:
            guard !entry.isBillable else { return false }
        }

        return true
    }

    /// Evaluates whether an entry's start weekday matches the configured schedule of a goal.
    /// For `.weekly` goals with custom `selectedWeekdays`, unselected days are excluded.
    public static func entryMatchesSchedule(
        entry: TimeEntry,
        cadence: GoalCadence,
        selectedWeekdays: [Int],
        calendar: Calendar
    ) -> Bool {
        guard cadence == .weekly else { return true }
        let normalized = Goal.normalizeSelectedWeekdays(selectedWeekdays)
        guard !normalized.isEmpty else { return true }
        let weekday = calendar.component(.weekday, from: entry.startDate)
        return normalized.contains(weekday)
    }

    /// Computes live progress toward `goal` inside the period containing `now`.
    public static func progress(
        for goal: Goal,
        entries: [TimeEntry],
        projects: [Project],
        in calendar: Calendar = .current,
        firstWeekday: Int = 2,
        now: Date = Date(),
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0
    ) -> (completedDuration: TimeInterval, percentage: Double, isCompleted: Bool, isOverLimit: Bool) {
        let (intervalStart, intervalEnd, isWeekendSkip): (Date, Date, Bool) = {
            switch goal.cadence {
            case .daily:
                let start = calendar.startOfDay(for: now)
                let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
                return (start, end, false)

            case .weekdays:
                if calendar.isDateInWeekend(now) {
                    return (now, now, true)
                } else {
                    let start = calendar.startOfDay(for: now)
                    let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
                    return (start, end, false)
                }

            case .weekly:
                var cal = calendar
                cal.firstWeekday = (1...7).contains(firstWeekday) ? firstWeekday : 2
                let start = startOfWeek(for: now, calendar: cal)
                let end = cal.date(byAdding: .day, value: 7, to: start) ?? now
                return (start, end, false)

            case .monthly:
                let start = startOfMonth(for: now, calendar: calendar)
                let end = calendar.date(byAdding: .month, value: 1, to: start) ?? now
                return (start, end, false)
            }
        }()

        if isWeekendSkip {
            return (0, 0, false, false)
        }

        // Respect goal active date window using day boundaries
        let evalDay = calendar.startOfDay(for: now)
        if evalDay < calendar.startOfDay(for: goal.startDate) {
            return (0, 0, false, false)
        }
        if let goalEnd = goal.endDate, evalDay > calendar.startOfDay(for: goalEnd) {
            return (0, 0, false, false)
        }

        var completedTotal: TimeInterval = 0
        for entry in entries {
            guard entry.endDate != nil else { continue }
            guard entry.startDate >= intervalStart && entry.startDate < intervalEnd else { continue }
            guard entryMatchesSchedule(
                entry: entry,
                cadence: goal.cadence,
                selectedWeekdays: goal.selectedWeekdays,
                calendar: calendar
            ) else { continue }
            if entryMatchesCriteria(
                entry: entry,
                projectId: goal.projectId,
                projectIds: goal.effectiveProjectIds,
                clientId: goal.clientId,
                taskId: goal.taskId,
                tagIds: goal.tagIds,
                billableFilter: goal.billableFilter,
                projects: projects
            ) {
                completedTotal += entry.effectiveDuration
            }
        }

        // Add live running/paused active timer contribution once (never double-counted with completed entries)
        if let active = activeEntry,
           active.endDate == nil,
           active.startDate >= intervalStart && active.startDate < intervalEnd,
           !entries.contains(where: { $0.id == active.id && $0.endDate != nil }),
           entryMatchesSchedule(
               entry: active,
               cadence: goal.cadence,
               selectedWeekdays: goal.selectedWeekdays,
               calendar: calendar
           ),
           entryMatchesCriteria(
               entry: active,
               projectId: goal.projectId,
               projectIds: goal.effectiveProjectIds,
               clientId: goal.clientId,
               taskId: goal.taskId,
               tagIds: goal.tagIds,
               billableFilter: goal.billableFilter,
               projects: projects
           ) {
            completedTotal += activeDuration
        }

        let target = max(1.0, goal.targetDuration)
        switch goal.targetType {
        case .atLeast:
            let pct = min(1.0, completedTotal / target)
            let isDone = completedTotal >= target
            return (completedTotal, pct, isDone, false)

        case .lessThan:
            let pct = completedTotal / target
            let isOverLimit = completedTotal > target
            let isDone = !isOverLimit
            return (completedTotal, pct, isDone, isOverLimit)
        }
    }

    /// Computes exact start-of-week `Date` honoring `calendar.firstWeekday` without locale drift.
    public static func startOfWeek(for date: Date, calendar: Calendar) -> Date {
        let dayStart = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: dayStart)
        let diff = (weekday - calendar.firstWeekday + 7) % 7
        return calendar.date(byAdding: .day, value: -diff, to: dayStart) ?? dayStart
    }

    /// Computes exact first day (00:00 local time) of the calendar month containing `date`.
    public static func startOfMonth(for date: Date, calendar: Calendar) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: comps) ?? calendar.startOfDay(for: date)
    }
}
