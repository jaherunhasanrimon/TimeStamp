import Foundation
import SwiftUI

/// Date-range presets supported by the Goal Daily Time Investment analytics chart.
public enum GoalInvestmentRange: String, CaseIterable, Identifiable, Sendable {
    case last7Days = "Last 7 Days"
    case last30Days = "Last 30 Days"
    case last90Days = "Last 90 Days"
    case allTime = "All Time"

    public var id: String { rawValue }

    public var compactLabel: String {
        switch self {
        case .last7Days: return "7D"
        case .last30Days: return "30D"
        case .last90Days: return "90D"
        case .allTime: return "All"
        }
    }

    public var fixedDayCount: Int? {
        switch self {
        case .last7Days: return 7
        case .last30Days: return 30
        case .last90Days: return 90
        case .allTime: return nil
        }
    }
}

/// Y-axis unit chosen dynamically from plotted durations & range magnitude.
public enum GoalInvestmentDisplayUnit: String, Equatable, Sendable {
    case minutes
    case hours
}

/// Trend comparing the second half of the selected window against the first half.
public enum GoalInvestmentTrendDirection: String, Equatable, Sendable {
    case improving = "Improving"
    case declining = "Declining"
    case stable = "Stable"
}

public struct GoalInvestmentTrend: Equatable, Sendable {
    public let direction: GoalInvestmentTrendDirection
    public let percentageChange: Double
    public let firstHalfAverageSeconds: TimeInterval
    public let secondHalfAverageSeconds: TimeInterval

    public var formattedBadgeText: String {
        switch direction {
        case .improving:
            let pct = Int(round(max(0, percentageChange)))
            return pct > 0 ? "+\(pct)%" : "Up"
        case .declining:
            let pct = Int(round(abs(percentageChange)))
            return "-\(pct)%"
        case .stable:
            return "Stable"
        }
    }
}

/// Distinct series metadata (one per active project in range, or `"No Project"`).
public struct GoalInvestmentSeries: Identifiable, Equatable, Sendable {
    public let id: String
    public let projectId: UUID?
    public let name: String
    public let colorHex: String
    public let persistedDuration: TimeInterval
    public let liveDuration: TimeInterval
    public let totalDuration: TimeInterval

    public var hasLiveContribution: Bool { liveDuration > 0.01 }

    public var color: Color {
        Color(hex: colorHex)
    }

    public init(
        id: String,
        projectId: UUID?,
        name: String,
        colorHex: String,
        persistedDuration: TimeInterval,
        liveDuration: TimeInterval = 0
    ) {
        self.id = id
        self.projectId = projectId
        self.name = name
        self.colorHex = colorHex
        self.persistedDuration = max(0, persistedDuration)
        self.liveDuration = max(0, liveDuration)
        self.totalDuration = self.persistedDuration + self.liveDuration
    }
}

/// Individual plotted point on a series line.
public struct GoalInvestmentPoint: Identifiable, Equatable, Sendable {
    public let id: String
    public let seriesId: String
    public let seriesName: String
    public let colorHex: String
    public let date: Date
    public let bucketEndDate: Date
    public let durationSeconds: TimeInterval

    public func yValue(in unit: GoalInvestmentDisplayUnit) -> Double {
        switch unit {
        case .minutes: return durationSeconds / 60.0
        case .hours: return durationSeconds / 3600.0
        }
    }
}

public struct GoalInvestmentDayBreakdown: Identifiable, Equatable, Sendable {
    public var id: String { seriesId }
    public let seriesId: String
    public let projectId: UUID?
    public let name: String
    public let colorHex: String
    public let persistedDurationSeconds: TimeInterval
    public let liveDurationSeconds: TimeInterval
    public let durationSeconds: TimeInterval

    public var hasLiveContribution: Bool { liveDurationSeconds > 0.01 }

    public var color: Color {
        Color(hex: colorHex)
    }

    public init(
        seriesId: String,
        projectId: UUID?,
        name: String,
        colorHex: String,
        persistedDurationSeconds: TimeInterval,
        liveDurationSeconds: TimeInterval = 0
    ) {
        self.seriesId = seriesId
        self.projectId = projectId
        self.name = name
        self.colorHex = colorHex
        self.persistedDurationSeconds = max(0, persistedDurationSeconds)
        self.liveDurationSeconds = max(0, liveDurationSeconds)
        self.durationSeconds = self.persistedDurationSeconds + self.liveDurationSeconds
    }
}

/// Underlying exact daily (or aggregated All-Time bucket) summary used by hover tooltips, click inspection, and tests.
public struct GoalInvestmentDaySummary: Identifiable, Equatable {
    public var id: Date { date }
    public let date: Date
    public let bucketEndDate: Date
    public let isWeeklyAggregated: Bool
    public let totalDuration: TimeInterval
    public let persistedDuration: TimeInterval
    public let liveDuration: TimeInterval
    public let breakdowns: [GoalInvestmentDayBreakdown]
    public let matchingEntries: [TimeEntry]

    public var hasLiveContribution: Bool { liveDuration > 0.01 }

    public init(
        date: Date,
        bucketEndDate: Date,
        isWeeklyAggregated: Bool,
        persistedDuration: TimeInterval,
        liveDuration: TimeInterval = 0,
        breakdowns: [GoalInvestmentDayBreakdown],
        matchingEntries: [TimeEntry]
    ) {
        self.date = date
        self.bucketEndDate = bucketEndDate
        self.isWeeklyAggregated = isWeeklyAggregated
        self.persistedDuration = max(0, persistedDuration)
        self.liveDuration = max(0, liveDuration)
        self.totalDuration = self.persistedDuration + self.liveDuration
        self.breakdowns = breakdowns
        self.matchingEntries = matchingEntries
    }
}

public struct GoalInvestmentSnapshot: Equatable {
    public let goalId: UUID
    public let range: GoalInvestmentRange
    public let rangeStart: Date
    public let rangeEnd: Date
    public let snapshotTimestamp: Date
    public let calendarDayCount: Int
    public let includesLiveTimer: Bool
    /// All series that have qualifying tracked time (> 0s) inside the selected date range.
    public let series: [GoalInvestmentSeries]
    /// Filtered series currently visible on the chart.
    public let visibleSeries: [GoalInvestmentSeries]
    /// Series points across the plotted display buckets (including explicit 0s for inactive days).
    public let displayPoints: [GoalInvestmentPoint]
    /// Always-daily underlying records across `[rangeStart, rangeEnd)` (never lost even when display buckets aggregate long All-Time spans).
    public let dailySummaries: [GoalInvestmentDaySummary]
    /// Buckets aligned 1-to-1 with `displayPoints` X-axis dates for interactive hover/click lookup.
    public let displayBuckets: [GoalInvestmentDaySummary]
    public let usesWeeklyBuckets: Bool
    public let displayUnit: GoalInvestmentDisplayUnit
    public let totalDuration: TimeInterval
    public let totalPersistedDuration: TimeInterval
    public let totalLiveDuration: TimeInterval
    public let dailyAverageSeconds: TimeInterval
    public let trend: GoalInvestmentTrend

    public var hasLiveContribution: Bool { totalLiveDuration > 0.01 }

    public var isEmpty: Bool {
        series.isEmpty || totalDuration <= 0
    }
}

/// Pure, read-only calculator building daily multi-series time investment analytics for a `Goal`.
///
/// Design & data integrity guarantees:
/// - Reuses `GoalProgressCalculator.entryMatchesCriteria` and schedule filtering cleanly.
/// - Reuses exact `Project.colorHex` without generating random or separate chart-only colors.
/// - Never creates artificial project series or shows projects with zero qualifying entries in range.
/// - Attributes 100% of every completed entry strictly to its original `startDate` local calendar day (`DateHelper.reportingDay`) — never splitting across midnight.
/// - Excludes unfinished running/paused timers from saved historical analytics by default (`includeLiveTimer = false`), matching Toggl Track reporting.
/// - Prevents duplicate counting across repeated entry IDs or shared `pomodoroSessionId` values.
public enum GoalInvestmentCalculator {
    public static let unassignedSeriesId = "no-project"
    public static let unassignedSeriesName = "No Project"
    /// Neutral semantic-friendly hex matching `ReportsDailyBarChartView` for unassigned entries.
    public static let unassignedColorHex = "#8E8E93"
    /// Daily granularity is preserved up to 120 calendar days; longer All-Time ranges aggregate into calendar weeks cleanly on chart while retaining full `dailySummaries`.
    public static let maxDailyChartBuckets = 120

    /// Immutable persisted-only aggregation cache keyed to `(goal, range, selectedSeriesIds, calendar, todayStart)`.
    /// Reused across 1-second active timer ticks so live updates perform O(1) active-segment overlay without scanning history.
    public struct PersistedBaseData: Equatable {
        public let goal: Goal
        public let range: GoalInvestmentRange
        public let selectedSeriesIds: Set<String>?
        public let calendar: Calendar
        public let todayStart: Date
        public let tomorrowStart: Date
        public let projects: [Project]
        public let projectMap: [UUID: Project]
        public let rangeStart: Date
        public let allDays: [Date]
        public let daySeriesPersisted: [Date: [String: TimeInterval]]
        public let dayMatchingPersistedEntries: [Date: [TimeEntry]]
        public let seenEntryIds: Set<UUID>
        public let seenPomodoroSessionIds: Set<UUID>
    }

    public static func buildPersistedBase(
        for goal: Goal,
        range: GoalInvestmentRange,
        selectedSeriesIds: Set<String>? = nil,
        entries: [TimeEntry],
        projects: [Project],
        calendar: Calendar = .current,
        todayStart: Date? = nil,
        now: Date = Date()
    ) -> PersistedBaseData {
        let projectMap = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        let resolvedTodayStart = todayStart ?? calendar.startOfDay(for: now)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: resolvedTodayStart) ?? resolvedTodayStart.addingTimeInterval(86400)
        let endDateCutoffDay = goal.endDate.map { calendar.startOfDay(for: $0) }

        // 1. Collect deduplicated qualifying completed entries ONLY (attributed strictly to original startDate day)
        var daySeriesPersisted: [Date: [String: TimeInterval]] = [:]
        var dayMatchingPersistedEntries: [Date: [TimeEntry]] = [:]
        var seenEntryIds = Set<UUID>()
        var seenPomodoroSessionIds = Set<UUID>()
        var earliestQualifyingDay: Date? = nil

        for entry in DateHelper.completedEntries(in: entries) {
            seenEntryIds.insert(entry.id)
            if let pomoId = entry.pomodoroSessionId {
                seenPomodoroSessionIds.insert(pomoId)
            }

            guard GoalProgressCalculator.entryMatchesCriteria(
                entry: entry,
                projectId: goal.projectId,
                projectIds: goal.effectiveProjectIds,
                clientId: goal.clientId,
                taskId: goal.taskId,
                tagIds: goal.tagIds,
                billableFilter: goal.billableFilter,
                projects: projects
            ) else {
                continue
            }

            let dayStart = DateHelper.reportingDay(for: entry, calendar: calendar)
            let seconds = max(0, entry.effectiveDuration)
            guard seconds > 0 else { continue }
            guard dayStart < tomorrowStart else { continue }
            if let cutoff = endDateCutoffDay, dayStart > cutoff {
                continue
            }
            guard qualifiesForGoalSchedule(dayStart: dayStart, goal: goal, calendar: calendar) else {
                continue
            }

            let seriesKey = seriesIdentifier(for: entry.projectId)
            daySeriesPersisted[dayStart, default: [:]][seriesKey, default: 0] += seconds
            if !(dayMatchingPersistedEntries[dayStart]?.contains(where: { $0.id == entry.id }) ?? false) {
                dayMatchingPersistedEntries[dayStart, default: []].append(entry)
            }
            if earliestQualifyingDay == nil || dayStart < earliestQualifyingDay! {
                earliestQualifyingDay = dayStart
            }
        }

        // 2. Determine calendar window [rangeStart, tomorrowStart)
        let rangeStart: Date = {
            if let days = range.fixedDayCount {
                return calendar.date(byAdding: .day, value: -(days - 1), to: resolvedTodayStart) ?? resolvedTodayStart
            } else {
                if let earliest = earliestQualifyingDay {
                    return min(earliest, resolvedTodayStart)
                }
                return resolvedTodayStart
            }
        }()

        let allDays = buildDaySequence(from: rangeStart, toExclusive: tomorrowStart, calendar: calendar)

        return PersistedBaseData(
            goal: goal,
            range: range,
            selectedSeriesIds: selectedSeriesIds,
            calendar: calendar,
            todayStart: resolvedTodayStart,
            tomorrowStart: tomorrowStart,
            projects: projects,
            projectMap: projectMap,
            rangeStart: rangeStart,
            allDays: allDays.isEmpty ? [resolvedTodayStart] : allDays,
            daySeriesPersisted: daySeriesPersisted,
            dayMatchingPersistedEntries: dayMatchingPersistedEntries,
            seenEntryIds: seenEntryIds,
            seenPomodoroSessionIds: seenPomodoroSessionIds
        )
    }

    public static func buildSnapshot(
        for goal: Goal,
        range: GoalInvestmentRange,
        selectedSeriesIds: Set<String>? = nil,
        entries: [TimeEntry],
        projects: [Project],
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0,
        includeLiveTimer: Bool = false,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> GoalInvestmentSnapshot {
        let base = buildPersistedBase(
            for: goal,
            range: range,
            selectedSeriesIds: selectedSeriesIds,
            entries: entries,
            projects: projects,
            calendar: calendar,
            now: now
        )
        return buildSnapshot(
            from: base,
            activeEntry: activeEntry,
            activeDuration: activeDuration,
            includeLiveTimer: includeLiveTimer,
            now: now
        )
    }

    /// Combines immutable persisted historical totals attributed strictly to each entry's original `startDate`
    /// local calendar day. Following Toggl-style historical reporting, unfinished active timers (`endDate == nil`)
    /// are excluded by default (`includeLiveTimer = false`) until stopped and persisted.
    public static func buildSnapshot(
        from base: PersistedBaseData,
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0,
        includeLiveTimer: Bool = false,
        now: Date = Date()
    ) -> GoalInvestmentSnapshot {
        let goal = base.goal
        let calendar = base.calendar
        let endDateCutoffDay = goal.endDate.map { calendar.startOfDay(for: $0) }

        var daySeriesLive: [Date: [String: TimeInterval]] = [:]
        var activeEntryByDay: [Date: TimeEntry] = [:]
        var effectiveRangeStart = base.rangeStart
        var effectiveAllDays = base.allDays

        if includeLiveTimer,
           let active = activeEntry,
           active.endDate == nil,
           !base.seenEntryIds.contains(active.id) {
            let duplicatePomodoro = active.pomodoroSessionId.map { base.seenPomodoroSessionIds.contains($0) } ?? false
            let resolvedActiveDuration = activeDuration > 0 ? activeDuration : active.effectiveDuration(at: now)
            if !duplicatePomodoro && resolvedActiveDuration > 0 && GoalProgressCalculator.entryMatchesCriteria(
                entry: active,
                projectId: goal.projectId,
                projectIds: goal.effectiveProjectIds,
                clientId: goal.clientId,
                taskId: goal.taskId,
                tagIds: goal.tagIds,
                billableFilter: goal.billableFilter,
                projects: base.projects
            ) {
                let dayStart = DateHelper.reportingDay(for: active, calendar: calendar)
                if dayStart < base.tomorrowStart,
                   (endDateCutoffDay == nil || dayStart <= endDateCutoffDay!),
                   qualifiesForGoalSchedule(dayStart: dayStart, goal: goal, calendar: calendar) {
                    let seriesKey = seriesIdentifier(for: active.projectId)
                    daySeriesLive[dayStart, default: [:]][seriesKey, default: 0] += resolvedActiveDuration
                    activeEntryByDay[dayStart] = active

                    if base.range == .allTime && dayStart < effectiveRangeStart {
                        effectiveRangeStart = dayStart
                        let rebuiltDays = buildDaySequence(from: effectiveRangeStart, toExclusive: base.tomorrowStart, calendar: calendar)
                        if !rebuiltDays.isEmpty {
                            effectiveAllDays = rebuiltDays
                        }
                    }
                }
            }
        }

        // Identify ONLY series that have qualifying tracked time (> 0s) inside this selected window
        var persistedBySeries: [String: TimeInterval] = [:]
        var liveBySeries: [String: TimeInterval] = [:]
        for day in effectiveAllDays {
            if let perPersisted = base.daySeriesPersisted[day] {
                for (sid, secs) in perPersisted where secs > 0 {
                    persistedBySeries[sid, default: 0] += secs
                }
            }
            if let perLive = daySeriesLive[day] {
                for (sid, secs) in perLive where secs > 0 {
                    liveBySeries[sid, default: 0] += secs
                }
            }
        }

        let activeKeys = Set(persistedBySeries.keys).union(liveBySeries.keys)
        let orderedSeriesIds = sortSeriesIdentifiers(
            Array(activeKeys),
            goal: goal,
            projectMap: base.projectMap
        )

        let allSeries: [GoalInvestmentSeries] = orderedSeriesIds.compactMap { sid in
            let persisted = persistedBySeries[sid] ?? 0
            let live = liveBySeries[sid] ?? 0
            guard persisted + live > 0 else { return nil }
            let projId = projectUUID(fromSeriesId: sid)
            let project = projId.flatMap { base.projectMap[$0] }
            return GoalInvestmentSeries(
                id: sid,
                projectId: projId,
                name: project?.name ?? unassignedSeriesName,
                colorHex: project?.colorHex ?? unassignedColorHex,
                persistedDuration: persisted,
                liveDuration: live
            )
        }

        // Resolve active project filter (if filter is nil/empty or has no overlap, show all active series)
        let visibleSeries: [GoalInvestmentSeries] = {
            guard let filter = base.selectedSeriesIds, !filter.isEmpty else {
                return allSeries
            }
            let filtered = allSeries.filter { filter.contains($0.id) }
            return filtered.isEmpty ? allSeries : filtered
        }()
        let visibleIds = Set(visibleSeries.map(\.id))
        let seriesById = Dictionary(uniqueKeysWithValues: visibleSeries.map { ($0.id, $0) })

        // Build exact daily summaries across all days in range (filtered by visibleSeries)
        let dailySummaries: [GoalInvestmentDaySummary] = effectiveAllDays.map { day in
            let nextDay = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86400)
            let perPersisted = base.daySeriesPersisted[day] ?? [:]
            let perLive = daySeriesLive[day] ?? [:]

            let breakdowns: [GoalInvestmentDayBreakdown] = visibleSeries.map { series in
                GoalInvestmentDayBreakdown(
                    seriesId: series.id,
                    projectId: series.projectId,
                    name: series.name,
                    colorHex: series.colorHex,
                    persistedDurationSeconds: perPersisted[series.id] ?? 0,
                    liveDurationSeconds: perLive[series.id] ?? 0
                )
            }
            let dayPersisted = breakdowns.reduce(0.0) { $0 + $1.persistedDurationSeconds }
            let dayLive = breakdowns.reduce(0.0) { $0 + $1.liveDurationSeconds }

            var entriesForDay = (base.dayMatchingPersistedEntries[day] ?? [])
                .filter { visibleIds.contains(seriesIdentifier(for: $0.projectId)) }
            if let liveEntry = activeEntryByDay[day],
               visibleIds.contains(seriesIdentifier(for: liveEntry.projectId)),
               !entriesForDay.contains(where: { $0.id == liveEntry.id }) {
                entriesForDay.append(liveEntry)
            }
            entriesForDay.sort { $0.startDate > $1.startDate }

            return GoalInvestmentDaySummary(
                date: day,
                bucketEndDate: nextDay,
                isWeeklyAggregated: false,
                persistedDuration: dayPersisted,
                liveDuration: dayLive,
                breakdowns: breakdowns,
                matchingEntries: entriesForDay
            )
        }

        // Decide chart display buckets (daily for <=120 days; clean weekly buckets for ultra-long All-Time ranges)
        let usesWeeklyBuckets = (base.range == .allTime && effectiveAllDays.count > maxDailyChartBuckets)
        let displayBuckets: [GoalInvestmentDaySummary] = usesWeeklyBuckets
            ? aggregateWeeklyBuckets(from: dailySummaries, visibleSeries: visibleSeries, calendar: calendar)
            : dailySummaries

        var displayPoints: [GoalInvestmentPoint] = []
        var maxPointDuration: TimeInterval = 0
        for bucket in displayBuckets {
            for breakdown in bucket.breakdowns {
                let seriesMeta = seriesById[breakdown.seriesId]
                maxPointDuration = max(maxPointDuration, breakdown.durationSeconds)
                displayPoints.append(
                    GoalInvestmentPoint(
                        id: "\(Int(bucket.date.timeIntervalSince1970))|\(breakdown.seriesId)",
                        seriesId: breakdown.seriesId,
                        seriesName: seriesMeta?.name ?? breakdown.name,
                        colorHex: seriesMeta?.colorHex ?? breakdown.colorHex,
                        date: bucket.date,
                        bucketEndDate: bucket.bucketEndDate,
                        durationSeconds: breakdown.durationSeconds
                    )
                )
            }
        }

        let displayUnit: GoalInvestmentDisplayUnit = {
            if maxPointDuration >= 5400 {
                return .hours
            }
            if (base.range == .last90Days || base.range == .allTime), maxPointDuration >= 3600 {
                return .hours
            }
            return .minutes
        }()

        let totalPersisted = dailySummaries.reduce(0.0) { $0 + $1.persistedDuration }
        let totalLive = dailySummaries.reduce(0.0) { $0 + $1.liveDuration }
        let totalDuration = totalPersisted + totalLive
        let calendarDayCount = max(1, dailySummaries.count)
        let dailyAverageSeconds = totalDuration / Double(calendarDayCount)
        let trend = computeTrend(from: dailySummaries)

        return GoalInvestmentSnapshot(
            goalId: goal.id,
            range: base.range,
            rangeStart: effectiveRangeStart,
            rangeEnd: base.tomorrowStart,
            snapshotTimestamp: now,
            calendarDayCount: calendarDayCount,
            includesLiveTimer: includeLiveTimer && totalLive > 0.01,
            series: allSeries,
            visibleSeries: visibleSeries,
            displayPoints: displayPoints,
            dailySummaries: dailySummaries,
            displayBuckets: displayBuckets,
            usesWeeklyBuckets: usesWeeklyBuckets,
            displayUnit: displayUnit,
            totalDuration: totalDuration,
            totalPersistedDuration: totalPersisted,
            totalLiveDuration: totalLive,
            dailyAverageSeconds: dailyAverageSeconds,
            trend: trend
        )
    }

    private static func buildDaySequence(
        from start: Date,
        toExclusive end: Date,
        calendar: Calendar
    ) -> [Date] {
        var days: [Date] = []
        var cursor = start
        while cursor < end {
            days.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        return days
    }

    // MARK: - Formatting Helpers

    /// Formats recorded seconds with full precision (using floor to match `TimeCalculator` with zero rounding skips).
    public static func formatTooltipDuration(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        if clamped == 0 {
            return "0 minutes"
        }
        let hours = clamped / 3600
        let remainingAfterHours = clamped % 3600
        let mins = remainingAfterHours / 60
        let secs = remainingAfterHours % 60

        if hours == 0 {
            if secs == 0 {
                return mins == 1 ? "1 minute" : "\(mins) minutes"
            }
            return mins > 0 ? "\(mins)m \(secs)s" : "\(secs)s"
        }

        let totalMinutes = clamped / 60
        if secs == 0 {
            if totalMinutes <= 120 {
                return "\(totalMinutes) minutes (\(DateHelper.formatHumanDuration(TimeInterval(clamped))))"
            }
            return "\(hours)h \(mins)m"
        }
        return "\(hours)h \(mins)m \(secs)s"
    }

    /// Compact summary format preserving exact recorded seconds when under 10 minutes (`2m 15s`) so live ticks increment monotonically.
    public static func formatMetricDuration(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        if clamped == 0 {
            return "0m"
        }
        let hours = clamped / 3600
        let mins = (clamped % 3600) / 60
        let secs = clamped % 60

        if hours > 0 {
            return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h"
        }
        if mins > 0 {
            return (secs > 0 && mins < 10) ? "\(mins)m \(secs)s" : "\(mins)m"
        }
        return "\(secs)s"
    }

    // MARK: - Private Calculation Helpers

    private static func seriesIdentifier(for projectId: UUID?) -> String {
        if let pid = projectId {
            return "project:\(pid.uuidString)"
        }
        return unassignedSeriesId
    }

    private static func projectUUID(fromSeriesId id: String) -> UUID? {
        guard id.hasPrefix("project:") else { return nil }
        return UUID(uuidString: String(id.dropFirst("project:".count)))
    }

    private static func sortSeriesIdentifiers(
        _ ids: [String],
        goal: Goal,
        projectMap: [UUID: Project]
    ) -> [String] {
        let configuredOrder = Dictionary(
            uniqueKeysWithValues: goal.effectiveProjectIds.enumerated().map { ("project:\($1.uuidString)", $0) }
        )
        return ids.sorted { lhs, rhs in
            if lhs == unassignedSeriesId { return false }
            if rhs == unassignedSeriesId { return true }
            if let lo = configuredOrder[lhs], let ro = configuredOrder[rhs] {
                return lo < ro
            }
            if configuredOrder[lhs] != nil { return true }
            if configuredOrder[rhs] != nil { return false }
            let lname = projectUUID(fromSeriesId: lhs).flatMap { projectMap[$0]?.name } ?? ""
            let rname = projectUUID(fromSeriesId: rhs).flatMap { projectMap[$0]?.name } ?? ""
            return lname.localizedCaseInsensitiveCompare(rname) == .orderedAscending
        }
    }

    private static func qualifiesForGoalSchedule(
        dayStart: Date,
        goal: Goal,
        calendar: Calendar
    ) -> Bool {
        switch goal.cadence {
        case .daily, .monthly:
            return true
        case .weekdays:
            return !calendar.isDateInWeekend(dayStart)
        case .weekly:
            let normalized = Goal.normalizeSelectedWeekdays(goal.selectedWeekdays)
            guard !normalized.isEmpty else { return true }
            let weekday = calendar.component(.weekday, from: dayStart)
            return normalized.contains(weekday)
        }
    }

    private static func aggregateWeeklyBuckets(
        from dailySummaries: [GoalInvestmentDaySummary],
        visibleSeries: [GoalInvestmentSeries],
        calendar: Calendar
    ) -> [GoalInvestmentDaySummary] {
        var cal = calendar
        cal.firstWeekday = 2

        let grouped = Dictionary(grouping: dailySummaries) { day in
            GoalProgressCalculator.startOfWeek(for: day.date, calendar: cal)
        }

        return grouped.keys.sorted().map { weekStart in
            let days = (grouped[weekStart] ?? []).sorted { $0.date < $1.date }
            let weekEnd = cal.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart.addingTimeInterval(7 * 86400)

            var persistedTotals: [String: TimeInterval] = [:]
            var liveTotals: [String: TimeInterval] = [:]
            var entries: [TimeEntry] = []
            var seenIds = Set<UUID>()

            for d in days {
                for b in d.breakdowns {
                    persistedTotals[b.seriesId, default: 0] += b.persistedDurationSeconds
                    liveTotals[b.seriesId, default: 0] += b.liveDurationSeconds
                }
                for e in d.matchingEntries where !seenIds.contains(e.id) {
                    seenIds.insert(e.id)
                    entries.append(e)
                }
            }

            let breakdowns = visibleSeries.map { series in
                GoalInvestmentDayBreakdown(
                    seriesId: series.id,
                    projectId: series.projectId,
                    name: series.name,
                    colorHex: series.colorHex,
                    persistedDurationSeconds: persistedTotals[series.id] ?? 0,
                    liveDurationSeconds: liveTotals[series.id] ?? 0
                )
            }

            return GoalInvestmentDaySummary(
                date: weekStart,
                bucketEndDate: weekEnd,
                isWeeklyAggregated: true,
                persistedDuration: breakdowns.reduce(0.0) { $0 + $1.persistedDurationSeconds },
                liveDuration: breakdowns.reduce(0.0) { $0 + $1.liveDurationSeconds },
                breakdowns: breakdowns,
                matchingEntries: entries.sorted { $0.startDate > $1.startDate }
            )
        }
    }

    private static func computeTrend(from dailySummaries: [GoalInvestmentDaySummary]) -> GoalInvestmentTrend {
        let count = dailySummaries.count
        guard count >= 2 else {
            let avg = dailySummaries.first?.totalDuration ?? 0
            return GoalInvestmentTrend(
                direction: .stable,
                percentageChange: 0,
                firstHalfAverageSeconds: avg,
                secondHalfAverageSeconds: avg
            )
        }

        let splitIdx = count / 2
        let firstHalf = Array(dailySummaries[0..<splitIdx])
        let secondHalf = Array(dailySummaries[splitIdx..<count])

        let firstAvg = firstHalf.reduce(0.0) { $0 + $1.totalDuration } / Double(firstHalf.count)
        let secondAvg = secondHalf.reduce(0.0) { $0 + $1.totalDuration } / Double(secondHalf.count)

        if firstAvg <= 0.01 && secondAvg <= 0.01 {
            return GoalInvestmentTrend(direction: .stable, percentageChange: 0, firstHalfAverageSeconds: 0, secondHalfAverageSeconds: 0)
        }
        if firstAvg <= 0.01 && secondAvg > 0.01 {
            return GoalInvestmentTrend(direction: .improving, percentageChange: 100.0, firstHalfAverageSeconds: 0, secondHalfAverageSeconds: secondAvg)
        }
        if secondAvg <= 0.01 && firstAvg > 0.01 {
            return GoalInvestmentTrend(direction: .declining, percentageChange: -100.0, firstHalfAverageSeconds: firstAvg, secondHalfAverageSeconds: 0)
        }

        let pct = ((secondAvg - firstAvg) / firstAvg) * 100.0
        let direction: GoalInvestmentTrendDirection
        if pct >= 5.0 {
            direction = .improving
        } else if pct <= -5.0 {
            direction = .declining
        } else {
            direction = .stable
        }
        return GoalInvestmentTrend(
            direction: direction,
            percentageChange: pct,
            firstHalfAverageSeconds: firstAvg,
            secondHalfAverageSeconds: secondAvg
        )
    }
}
