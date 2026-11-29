import Foundation

/// Pure calculation & reconciliation engine for Goal Streaks & Consistency Tracking.
///
/// Architectural separation invariants:
/// - Completely independent of `GoalPriorityManager` — never reads or writes `priorityOrder`.
/// - Completely independent of `TimerManager` — accepts optional `activeEntry` / `activeDuration` snapshots by value.
/// - Never mutates `Goal`, `TimeEntry`, or `PersistenceStore` internals directly.
///
/// Streak & period evaluation rules:
/// - **Current streak**: consecutive `.success` periods walking backwards from the most recent
///   evaluable period. An `.inProgress` current period NEVER breaks an existing streak prematurely.
/// - **Best streak**: longest contiguous run of `.success` periods ever recorded for the goal.
/// - **At least** (`targetType == .atLeast`): succeeds as soon as `actualDuration >= targetDuration`.
/// - **Less than** (`targetType == .lessThan`): succeeds when `actualDuration <= targetDuration` ONCE the
///   period boundary has closed; exceeds limit (`.overLimit`) immediately if `actualDuration > targetDuration`.
/// - **Weekday cadence**: weekends (Sat/Sun) are `.notApplicable` and never increment or break streaks.
/// - **Weekly cadence**: honors configured `firstWeekday` (`1` = Sunday, `2` = Monday, ..., `7` = Saturday).
/// - **History preservation**: closed `GoalPeriodRecord` entries keep their recorded `targetDuration`,
///   `targetType`, `cadence`, `goalConfigVersion`, and `filterSnapshot` even after the goal is later edited.
public enum GoalStreakManager {

    // MARK: - Aggregated Streak Statistics Model

    public struct StreakInfo: Equatable {
        public let currentStreak: Int
        public let bestStreak: Int
        public let totalSuccessful: Int
        public let totalCompletedPeriods: Int
        public let totalMissed: Int
        public let totalEvaluated: Int
        public let successRate: Double
        public let lastSuccessfulPeriod: GoalPeriodRecord?
        public let lastFailedPeriod: GoalPeriodRecord?
        public let currentPeriodOutcome: GoalPeriodOutcome
        public let currentPeriodRecord: GoalPeriodRecord?

        public init(
            currentStreak: Int = 0,
            bestStreak: Int = 0,
            totalSuccessful: Int = 0,
            totalCompletedPeriods: Int = 0,
            totalMissed: Int = 0,
            totalEvaluated: Int = 0,
            successRate: Double = 0,
            lastSuccessfulPeriod: GoalPeriodRecord? = nil,
            lastFailedPeriod: GoalPeriodRecord? = nil,
            currentPeriodOutcome: GoalPeriodOutcome = .inProgress,
            currentPeriodRecord: GoalPeriodRecord? = nil
        ) {
            self.currentStreak = currentStreak
            self.bestStreak = bestStreak
            self.totalSuccessful = totalSuccessful
            self.totalCompletedPeriods = totalCompletedPeriods
            self.totalMissed = totalMissed
            self.totalEvaluated = totalEvaluated
            self.successRate = successRate
            self.lastSuccessfulPeriod = lastSuccessfulPeriod
            self.lastFailedPeriod = lastFailedPeriod
            self.currentPeriodOutcome = currentPeriodOutcome
            self.currentPeriodRecord = currentPeriodRecord
        }
    }

    // MARK: - Week & Calendar Helpers

    /// Returns a copy of `calendar` configured with `firstWeekday` (`1...7`).
    public static func configuredCalendar(_ calendar: Calendar = .current, firstWeekday: Int = 2) -> Calendar {
        var cal = calendar
        cal.firstWeekday = (1...7).contains(firstWeekday) ? firstWeekday : 2
        return cal
    }

    /// Exact local midnight start of the period containing `date` for `cadence`.
    public static func periodInterval(
        containing date: Date,
        cadence: GoalCadence,
        firstWeekday: Int = 2,
        calendar: Calendar = .current
    ) -> (start: Date, end: Date, isApplicableDay: Bool) {
        let cal = configuredCalendar(calendar, firstWeekday: firstWeekday)
        switch cadence {
        case .daily:
            let start = cal.startOfDay(for: date)
            let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
            return (start, end, true)

        case .weekdays:
            let start = cal.startOfDay(for: date)
            let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
            return (start, end, !cal.isDateInWeekend(start))

        case .weekly:
            let start = GoalProgressCalculator.startOfWeek(for: date, calendar: cal)
            let end = cal.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86400)
            return (start, end, true)

        case .monthly:
            let start = GoalProgressCalculator.startOfMonth(for: date, calendar: cal)
            let end = cal.date(byAdding: .month, value: 1, to: start) ?? start.addingTimeInterval(28 * 86400)
            return (start, end, true)
        }
    }

    /// Generates chronological cadence periods between `goal.startDate` and the active cutoff date.
    ///
    /// - Excludes periods strictly prior to `goal.startDate`.
    /// - Respects `goal.endDate` (`UNTIL`) and `goal.archivedAt` (`isArchived`).
    /// - Skips weekends automatically on `.weekdays` cadence.
    public static func generatePeriods(
        for goal: Goal,
        through now: Date,
        firstWeekday: Int = 2,
        calendar: Calendar = .current
    ) -> [(start: Date, end: Date)] {
        let cal = configuredCalendar(calendar, firstWeekday: firstWeekday)

        // Determine inclusive calendar upper day boundary respecting archive & endDate cutoffs.
        var upperDate = now
        if let endDate = goal.endDate, endDate < upperDate {
            upperDate = endDate
        }
        if goal.isArchived, let archivedAt = goal.archivedAt, archivedAt < upperDate {
            upperDate = archivedAt
        }

        let startDay = cal.startOfDay(for: goal.startDate)
        let upperDay = cal.startOfDay(for: upperDate)
        guard upperDay >= startDay else {
            return []
        }

        var periods: [(start: Date, end: Date)] = []

        switch goal.cadence {
        case .daily:
            var current = startDay
            while current <= upperDay {
                guard let next = cal.date(byAdding: .day, value: 1, to: current), next > current else { break }
                periods.append((start: current, end: next))
                current = next
            }

        case .weekdays:
            var current = startDay
            while current <= upperDay {
                guard let next = cal.date(byAdding: .day, value: 1, to: current), next > current else { break }
                if !cal.isDateInWeekend(current) {
                    periods.append((start: current, end: next))
                }
                current = next
            }

        case .weekly:
            var weekStart = GoalProgressCalculator.startOfWeek(for: startDay, calendar: cal)
            while weekStart <= upperDay {
                guard let weekEnd = cal.date(byAdding: .day, value: 7, to: weekStart), weekEnd > weekStart else { break }
                if weekEnd > startDay {
                    periods.append((start: weekStart, end: weekEnd))
                }
                weekStart = weekEnd
            }

        case .monthly:
            var monthStart = GoalProgressCalculator.startOfMonth(for: startDay, calendar: cal)
            while monthStart <= upperDay {
                guard let monthEnd = cal.date(byAdding: .month, value: 1, to: monthStart), monthEnd > monthStart else { break }
                if monthEnd > startDay {
                    periods.append((start: monthStart, end: monthEnd))
                }
                monthStart = monthEnd
            }
        }

        return periods
    }

    // MARK: - Duration Calculation

    /// Computes total duration of entries matching `filter` (and scheduled weekdays when `.weekly`) inside `[periodStart, periodEnd)`.
    /// Optionally adds live `activeEntry` + `activeDuration` without double-counting completed entries.
    public static func totalDuration(
        in period: (start: Date, end: Date),
        entries: [TimeEntry],
        projects: [Project],
        filter: GoalFilterSnapshot,
        cadence: GoalCadence = .daily,
        calendar: Calendar = .current,
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0
    ) -> TimeInterval {
        var total: TimeInterval = 0
        for entry in entries {
            guard entry.endDate != nil else { continue }
            guard entry.startDate >= period.start && entry.startDate < period.end else { continue }
            guard GoalProgressCalculator.entryMatchesSchedule(
                entry: entry,
                cadence: cadence,
                selectedWeekdays: filter.selectedWeekdays,
                calendar: calendar
            ) else { continue }
            if GoalProgressCalculator.entryMatchesCriteria(
                entry: entry,
                projectId: filter.projectIds.first,
                projectIds: filter.projectIds,
                clientId: filter.clientId,
                taskId: filter.taskId,
                tagIds: filter.tagIds,
                billableFilter: filter.billableFilter,
                projects: projects
            ) {
                total += entry.effectiveDuration
            }
        }

        if let active = activeEntry,
           active.endDate == nil,
           active.startDate >= period.start && active.startDate < period.end,
           !entries.contains(where: { $0.id == active.id && $0.endDate != nil }),
           GoalProgressCalculator.entryMatchesSchedule(
               entry: active,
               cadence: cadence,
               selectedWeekdays: filter.selectedWeekdays,
               calendar: calendar
           ),
           GoalProgressCalculator.entryMatchesCriteria(
               entry: active,
               projectId: filter.projectIds.first,
               projectIds: filter.projectIds,
               clientId: filter.clientId,
               taskId: filter.taskId,
               tagIds: filter.tagIds,
               billableFilter: filter.billableFilter,
               projects: projects
           ) {
            total += activeDuration
        }

        return total
    }

    // MARK: - Period Outcome Evaluation

    /// Evaluates outcome for a single period according to verified At-Least / Less-Than rules.
    ///
    /// - `"At least"`: `actualDuration >= targetDuration` -> `.success` (even mid-period);
    ///   otherwise `.inProgress` if period is still open, `.missed` if closed.
    /// - `"Less than"`: `actualDuration > targetDuration` -> `.overLimit` (even mid-period);
    ///   otherwise `actualDuration <= targetDuration` stays `.inProgress` while open and becomes
    ///   `.success` only when closed (`!isOpen`).
    public static func evaluatePeriod(
        actualDuration: TimeInterval,
        targetDuration: TimeInterval,
        targetType: GoalTargetType,
        isOpen: Bool
    ) -> GoalPeriodOutcome {
        let target = max(1.0, targetDuration)

        switch targetType {
        case .atLeast:
            if actualDuration >= target {
                return .success
            }
            return isOpen ? .inProgress : .missed

        case .lessThan:
            if actualDuration > target {
                return .overLimit
            }
            return isOpen ? .inProgress : .success
        }
    }

    // MARK: - Reconciliation (Downtime Recovery, Historical Snapshot Preservation & Deduplication)

    /// Reconciles persisted `GoalPeriodRecord` entries for a single `Goal` against current `entries` and `now`.
    ///
    /// Key guarantees:
    /// 1. **Downtime recovery**: fills all elapsed closed periods since `goal.startDate` that weren't recorded yet.
    /// 2. **Historical config preservation**: existing closed records (`periodEnd <= now` / `isFinalized`)
    ///    retain their historical `targetDuration`, `targetType`, `cadence`, `goalConfigVersion`, and `filterSnapshot`
    ///    even after the goal is later edited, while still recalculating `actualDuration` if past entries were edited/deleted.
    /// 3. **Current open period updates**: if `goal` is edited today, today's open period uses the updated config.
    /// 4. **Archive & end-date safety**: stops generating new missed periods after `endDate` or `archivedAt`,
    ///    and marks an unfinished period interrupted by archiving as `.notApplicable` (preserving prior streak).
    /// 5. **Deduplication**: never emits duplicate records for the same `(goalId, periodKey)`.
    public static func reconcileRecords(
        for goal: Goal,
        existingRecords: [GoalPeriodRecord],
        entries: [TimeEntry],
        projects: [Project],
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0,
        includeActiveInOutput: Bool = false,
        recalculateClosedRecords: Bool = false,
        recalculateDates: [Date] = [],
        firstWeekday: Int = 2,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [GoalPeriodRecord] {
        let cal = configuredCalendar(calendar, firstWeekday: firstWeekday)

        // Index existing records by `periodKey`, deduplicating any accidental repeats safely.
        var existingByKey: [String: GoalPeriodRecord] = [:]
        var orderedExisting: [GoalPeriodRecord] = []
        for rec in existingRecords where rec.goalId == goal.id {
            let normalizedKey = rec.periodKey
            if let current = existingByKey[normalizedKey] {
                // Keep finalized or higher-version record when deduplicating
                if (rec.isFinalized && !current.isFinalized) || rec.goalConfigVersion > current.goalConfigVersion {
                    existingByKey[normalizedKey] = rec
                }
            } else {
                existingByKey[normalizedKey] = rec
                orderedExisting.append(rec)
            }
        }

        let periods = generatePeriods(
            for: goal,
            through: now,
            firstWeekday: firstWeekday,
            calendar: cal
        )

        var reconciledByKey: [String: GoalPeriodRecord] = [:]

        // Preserve finalized historical records belonging strictly to an earlier cadence
        // strictly prior to the active cadence window (no future leakage, no double-counting overlap).
        let startDay = cal.startOfDay(for: goal.startDate)
        let priorCadenceCeiling = periods.first?.start ?? cal.startOfDay(for: now)
        let expectedKeys = Set(periods.map {
            GoalPeriodRecord.makePeriodKey(periodStart: $0.start, cadence: goal.cadence, calendar: cal)
        })
        for legacyRec in orderedExisting where !expectedKeys.contains(legacyRec.periodKey) {
            if legacyRec.cadence != goal.cadence,
               (legacyRec.isFinalized || legacyRec.periodEnd <= now),
               legacyRec.periodStart >= startDay,
               legacyRec.periodEnd <= priorCadenceCeiling {
                let touchesModifiedDate = recalculateDates.contains {
                    $0 >= legacyRec.periodStart && $0 < legacyRec.periodEnd
                }
                if legacyRec.isFinalized && !recalculateClosedRecords && !touchesModifiedDate {
                    reconciledByKey[legacyRec.periodKey] = legacyRec
                    continue
                }
                var updated = legacyRec
                let filter = legacyRec.filterSnapshot ?? GoalFilterSnapshot(goal: goal)
                updated.actualDuration = totalDuration(
                    in: (legacyRec.periodStart, legacyRec.periodEnd),
                    entries: entries,
                    projects: projects,
                    filter: filter,
                    cadence: legacyRec.cadence,
                    calendar: cal,
                    activeEntry: includeActiveInOutput ? activeEntry : nil,
                    activeDuration: includeActiveInOutput ? activeDuration : 0
                )
                let newOutcome = evaluatePeriod(
                    actualDuration: updated.actualDuration,
                    targetDuration: updated.targetDuration,
                    targetType: updated.targetType,
                    isOpen: false
                )
                updated.outcome = newOutcome
                updated.completedAt = resolvedCompletedAt(
                    outcome: newOutcome,
                    existingCompletedAt: legacyRec.completedAt,
                    periodStart: updated.periodStart,
                    periodEnd: updated.periodEnd,
                    entries: entries,
                    filter: filter,
                    cadence: updated.cadence,
                    calendar: cal,
                    projects: projects,
                    fallbackDate: updated.periodEnd
                )
                updated.isFinalized = true
                reconciledByKey[updated.periodKey] = updated
            }
        }

        let effectiveCloseRef: Date = {
            if goal.isArchived, let archivedAt = goal.archivedAt, archivedAt < now {
                return archivedAt
            }
            return now
        }()

        for period in periods {
            let key = GoalPeriodRecord.makePeriodKey(periodStart: period.start, cadence: goal.cadence, calendar: cal)
            let isPeriodClosed = period.end <= effectiveCloseRef
            let isOpen = !isPeriodClosed
            let priorRecord = existingByKey[key]
            let touchesModifiedDate = recalculateDates.contains { $0 >= period.start && $0 < period.end }

            // Preserve already-finalized historical records verbatim unless entries in that period
            // were modified/deleted, period boundaries changed (timezone/week-start shift), or
            // explicit closed-period recalculation was requested.
            if let prior = priorRecord,
               prior.isFinalized,
               isPeriodClosed,
               abs(prior.periodStart.timeIntervalSince(period.start)) < 1,
               abs(prior.periodEnd.timeIntervalSince(period.end)) < 1,
               !recalculateClosedRecords,
               !touchesModifiedDate {
                reconciledByKey[key] = prior
                continue
            }

            // Preserve closed historical record's original rule & filter snapshot so goal edits
            // never rewrite past closed days/weeks retroactively.
            let useHistoricalConfig = (priorRecord != nil && (priorRecord!.isFinalized || isPeriodClosed))
            let effectiveCadence = useHistoricalConfig ? priorRecord!.cadence : goal.cadence
            let effectiveTargetType = useHistoricalConfig ? priorRecord!.targetType : goal.targetType
            let effectiveTargetDuration = useHistoricalConfig ? priorRecord!.targetDuration : goal.targetDuration
            let effectiveVersion = useHistoricalConfig ? priorRecord!.goalConfigVersion : goal.configVersion
            let effectiveFilter = (useHistoricalConfig ? priorRecord!.filterSnapshot : nil) ?? GoalFilterSnapshot(goal: goal)

            let duration = totalDuration(
                in: period,
                entries: entries,
                projects: projects,
                filter: effectiveFilter,
                cadence: effectiveCadence,
                calendar: cal,
                activeEntry: includeActiveInOutput ? activeEntry : nil,
                activeDuration: includeActiveInOutput ? activeDuration : 0
            )

            var outcome = evaluatePeriod(
                actualDuration: duration,
                targetDuration: effectiveTargetDuration,
                targetType: effectiveTargetType,
                isOpen: isOpen
            )

            // If the goal was archived during an incomplete open period, mark that interrupted period
            // `.notApplicable` instead of penalizing or prematurely succeeding before close.
            if goal.isArchived && isOpen && outcome == .inProgress {
                outcome = .notApplicable
            }

            let completedAt = resolvedCompletedAt(
                outcome: outcome,
                existingCompletedAt: priorRecord?.completedAt,
                periodStart: period.start,
                periodEnd: period.end,
                entries: entries,
                filter: effectiveFilter,
                cadence: effectiveCadence,
                calendar: cal,
                projects: projects,
                fallbackDate: min(effectiveCloseRef, period.end)
            )

            reconciledByKey[key] = GoalPeriodRecord(
                goalId: goal.id,
                periodKey: key,
                periodStart: period.start,
                periodEnd: period.end,
                cadence: effectiveCadence,
                targetType: effectiveTargetType,
                targetDuration: effectiveTargetDuration,
                actualDuration: duration,
                outcome: outcome,
                completedAt: completedAt,
                goalConfigVersion: effectiveVersion,
                filterSnapshot: effectiveFilter,
                isFinalized: isPeriodClosed || goal.isArchived,
                calendar: cal
            )
        }

        return reconciledByKey.values.sorted { $0.periodStart < $1.periodStart }
    }

    /// Reconciles ALL goals' persistent records in a store-safe, deduplicated array (excluding running live duration on disk).
    public static func reconcileAllRecords(
        goals: [Goal],
        existingRecords: [GoalPeriodRecord],
        entries: [TimeEntry],
        projects: [Project],
        recalculateClosedRecords: Bool = false,
        recalculateDates: [Date] = [],
        firstWeekday: Int = 2,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [GoalPeriodRecord] {
        var result: [GoalPeriodRecord] = []
        let activeGoalIds = Set(goals.map(\.id))

        for goal in goals {
            let recs = reconcileRecords(
                for: goal,
                existingRecords: existingRecords,
                entries: entries,
                projects: projects,
                includeActiveInOutput: false,
                recalculateClosedRecords: recalculateClosedRecords,
                recalculateDates: recalculateDates,
                firstWeekday: firstWeekday,
                now: now,
                calendar: calendar
            )
            result.append(contentsOf: recs)
        }

        // Clean up orphan records only for deleted goals (archived goals remain in `goals`)
        return result.filter { activeGoalIds.contains($0.goalId) }
    }

    private static func resolvedCompletedAt(
        outcome: GoalPeriodOutcome,
        existingCompletedAt: Date?,
        periodStart: Date,
        periodEnd: Date,
        entries: [TimeEntry],
        filter: GoalFilterSnapshot,
        cadence: GoalCadence,
        calendar: Calendar,
        projects: [Project],
        fallbackDate: Date
    ) -> Date? {
        guard outcome == .success else { return nil }
        if let existing = existingCompletedAt {
            return existing
        }
        // Derive deterministic completion timestamp from the latest matching completed entry end date inside the period.
        let matchingEnds = entries.compactMap { entry -> Date? in
            guard let end = entry.endDate,
                  entry.startDate >= periodStart && entry.startDate < periodEnd else { return nil }
            guard GoalProgressCalculator.entryMatchesSchedule(
                entry: entry,
                cadence: cadence,
                selectedWeekdays: filter.selectedWeekdays,
                calendar: calendar
            ) else { return nil }
            guard GoalProgressCalculator.entryMatchesCriteria(
                entry: entry,
                projectId: filter.projectIds.first,
                projectIds: filter.projectIds,
                clientId: filter.clientId,
                taskId: filter.taskId,
                tagIds: filter.tagIds,
                billableFilter: filter.billableFilter,
                projects: projects
            ) else { return nil }
            return end
        }
        return matchingEnds.max() ?? fallbackDate
    }

    // MARK: - Streak Calculation from Period Records

    /// Computes full streak analytics from a goal's chronological `GoalPeriodRecord` sequence.
    public static func calculateStreakInfo(
        from records: [GoalPeriodRecord],
        goal: Goal? = nil,
        now: Date = Date(),
        firstWeekday: Int = 2,
        calendar: Calendar = .current
    ) -> StreakInfo {
        let sorted = records.sorted { $0.periodStart < $1.periodStart }

        // Determine current period outcome, accounting for weekends / ended / archived states
        let resolvedCurrentOutcome: GoalPeriodOutcome = {
            if let g = goal {
                let cal = configuredCalendar(calendar, firstWeekday: firstWeekday)
                let nowDay = cal.startOfDay(for: now)
                if g.isArchived { return .notApplicable }
                if nowDay < cal.startOfDay(for: g.startDate) { return .notApplicable }
                if let end = g.endDate, nowDay > cal.startOfDay(for: end) { return .notApplicable }
                if g.cadence == .weekdays && cal.isDateInWeekend(now) { return .notApplicable }
                let currentBoundary = periodInterval(containing: now, cadence: g.cadence, firstWeekday: firstWeekday, calendar: cal)
                if let matchingCurrent = sorted.last(where: { $0.periodStart == currentBoundary.start }) {
                    return matchingCurrent.outcome
                }
            }
            return sorted.last?.outcome ?? .notApplicable
        }()

        let currentRecord = sorted.last { rec in
            if let g = goal {
                let currentBoundary = periodInterval(containing: now, cadence: g.cadence, firstWeekday: firstWeekday, calendar: calendar)
                return rec.periodStart == currentBoundary.start
            }
            return true
        } ?? sorted.last

        guard !sorted.isEmpty else {
            return StreakInfo(currentPeriodOutcome: resolvedCurrentOutcome)
        }

        // Only closed or explicitly decided outcomes (.success, .missed, .overLimit) count toward streaks & statistics.
        // `.inProgress` and `.notApplicable` neither inflate totals nor break existing streaks.
        let evaluableRecords = sorted.filter {
            $0.outcome == .success || $0.outcome == .missed || $0.outcome == .overLimit
        }

        let closedCompletedPeriods = sorted.filter {
            $0.isFinalized && ($0.outcome == .success || $0.outcome == .missed || $0.outcome == .overLimit)
        }.count

        guard !evaluableRecords.isEmpty else {
            return StreakInfo(
                currentPeriodOutcome: resolvedCurrentOutcome,
                currentPeriodRecord: currentRecord
            )
        }

        let totalSuccessful = evaluableRecords.filter { $0.outcome == .success }.count
        let totalMissed = evaluableRecords.filter { $0.outcome.countsAsFailure }.count
        let totalEvaluated = evaluableRecords.count
        let totalCompletedPeriods = max(closedCompletedPeriods, totalEvaluated)
        let successRate = totalEvaluated > 0 ? Double(totalSuccessful) / Double(totalEvaluated) : 0

        var bestStreak = 0
        var run = 0
        for rec in evaluableRecords {
            if rec.outcome == .success {
                run += 1
                bestStreak = max(bestStreak, run)
            } else {
                run = 0
            }
        }

        var currentStreak = 0
        for rec in evaluableRecords.reversed() {
            if rec.outcome == .success {
                currentStreak += 1
            } else {
                break
            }
        }

        let lastSuccessful = evaluableRecords.last { $0.outcome == .success }
        let lastFailed = evaluableRecords.last { $0.outcome.countsAsFailure }

        return StreakInfo(
            currentStreak: currentStreak,
            bestStreak: bestStreak,
            totalSuccessful: totalSuccessful,
            totalCompletedPeriods: totalCompletedPeriods,
            totalMissed: totalMissed,
            totalEvaluated: totalEvaluated,
            successRate: successRate,
            lastSuccessfulPeriod: lastSuccessful,
            lastFailedPeriod: lastFailed,
            currentPeriodOutcome: resolvedCurrentOutcome,
            currentPeriodRecord: currentRecord
        )
    }

    // MARK: - Convenience Query APIs

    /// Computes live streak statistics for a goal using stored records + live entry/timer evaluation.
    public static func streakInfo(
        for goal: Goal,
        existingRecords: [GoalPeriodRecord] = [],
        entries: [TimeEntry],
        projects: [Project],
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0,
        firstWeekday: Int = 2,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> StreakInfo {
        let records = reconcileRecords(
            for: goal,
            existingRecords: existingRecords,
            entries: entries,
            projects: projects,
            activeEntry: activeEntry,
            activeDuration: activeDuration,
            includeActiveInOutput: true,
            firstWeekday: firstWeekday,
            now: now,
            calendar: calendar
        )
        return calculateStreakInfo(
            from: records,
            goal: goal,
            now: now,
            firstWeekday: firstWeekday,
            calendar: calendar
        )
    }

    /// Returns chronological period history (most recent `limit` periods) for statistics visualization.
    public static func recentPeriodHistory(
        for goal: Goal,
        existingRecords: [GoalPeriodRecord] = [],
        entries: [TimeEntry],
        projects: [Project],
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0,
        limit: Int = 30,
        firstWeekday: Int = 2,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [GoalPeriodRecord] {
        let records = reconcileRecords(
            for: goal,
            existingRecords: existingRecords,
            entries: entries,
            projects: projects,
            activeEntry: activeEntry,
            activeDuration: activeDuration,
            includeActiveInOutput: true,
            firstWeekday: firstWeekday,
            now: now,
            calendar: calendar
        )
        return Array(records.suffix(max(1, limit)))
    }

    // MARK: - Celebration Eligibility

    /// Evaluates whether an "At least" goal should trigger its one-time per-period completion celebration.
    ///
    /// Rules enforced:
    /// - Respects user `celebrationsEnabled` preference.
    /// - Triggers ONLY for `.atLeast` goals (never prematurely mid-period for `.lessThan`).
    /// - Checks active date window (`startDate...endDate`), `!goal.isArchived`, and skips weekends on `.weekdays`.
    /// - Returns deterministic `periodKey` so callers persist `celebratedPeriodKeys` and never repeat across updates or restarts.
    public static func shouldCelebrate(
        for goal: Goal,
        currentPeriodDuration: TimeInterval,
        celebratedPeriodKeys: Set<String>,
        celebrationsEnabled: Bool = true,
        firstWeekday: Int = 2,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (shouldCelebrate: Bool, periodKey: String) {
        let cal = configuredCalendar(calendar, firstWeekday: firstWeekday)
        let boundary = periodInterval(containing: now, cadence: goal.cadence, firstWeekday: firstWeekday, calendar: cal)
        let recordKey = GoalPeriodRecord.makePeriodKey(periodStart: boundary.start, cadence: goal.cadence, calendar: cal)
        let periodKey = "\(goal.id.uuidString)_\(recordKey)"

        guard celebrationsEnabled,
              !goal.isArchived,
              goal.targetType == .atLeast,
              boundary.isApplicableDay else {
            return (false, periodKey)
        }

        let evalDay = cal.startOfDay(for: now)
        guard evalDay >= cal.startOfDay(for: goal.startDate) else {
            return (false, periodKey)
        }
        if let end = goal.endDate, evalDay > cal.startOfDay(for: end) {
            return (false, periodKey)
        }

        guard !celebratedPeriodKeys.contains(periodKey) else {
            return (false, periodKey)
        }

        let target = max(1.0, goal.targetDuration)
        return (currentPeriodDuration >= target, periodKey)
    }

    /// Human-readable unit suffix matching goal cadence (`day`, `weekday`, `week`, `month`).
    public static func streakUnitLabel(for cadence: GoalCadence, count: Int) -> String {
        switch cadence {
        case .daily: return count == 1 ? "day" : "days"
        case .weekdays: return count == 1 ? "weekday" : "weekdays"
        case .weekly: return count == 1 ? "week" : "weeks"
        case .monthly: return count == 1 ? "month" : "months"
        }
    }
}
