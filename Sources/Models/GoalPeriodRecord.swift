import Foundation

/// Outcome of a goal evaluation for a completed or in-progress period.
public enum GoalPeriodOutcome: String, Codable, CaseIterable {
    /// Period is still ongoing (unmet "At least" goal, or under-ceiling "Less than" goal before boundary close).
    case inProgress = "in_progress"
    /// "At least" goal reached target, or closed "Less than" goal finished at/under limit (`actual <= target`).
    case success = "success"
    /// "At least" goal missed target once the period closed.
    case missed = "missed"
    /// "Less than" goal exceeded its ceiling (`actual > target`).
    case overLimit = "over_limit"
    /// Period does not apply (weekend for weekday cadence, before creation/start, after endDate/archive).
    case notApplicable = "not_applicable"

    public var countsAsFailure: Bool {
        self == .missed || self == .overLimit
    }
}

/// Snapshot of tracking filters in effect during a goal period so historical
/// entry edits/deletions re-evaluate against the rules active in that period.
public struct GoalFilterSnapshot: Codable, Equatable {
    public var projectIds: [UUID]
    public var clientId: UUID?
    public var taskId: UUID?
    public var tagIds: [UUID]
    public var billableFilter: GoalBillableFilter
    /// Optional weekday subset (`1...7`) active when the period belonged to a `.weekly` goal.
    /// Empty (`[]`) means all 7 days applied.
    public var selectedWeekdays: [Int]

    public init(
        projectIds: [UUID] = [],
        clientId: UUID? = nil,
        taskId: UUID? = nil,
        tagIds: [UUID] = [],
        billableFilter: GoalBillableFilter = .all,
        selectedWeekdays: [Int] = []
    ) {
        self.projectIds = projectIds
        self.clientId = clientId
        self.taskId = taskId
        self.tagIds = tagIds
        self.billableFilter = billableFilter
        self.selectedWeekdays = Goal.normalizeSelectedWeekdays(selectedWeekdays)
    }

    public init(goal: Goal) {
        self.projectIds = goal.effectiveProjectIds
        self.clientId = goal.clientId
        self.taskId = goal.taskId
        self.tagIds = goal.tagIds
        self.billableFilter = goal.billableFilter
        self.selectedWeekdays = Goal.normalizeSelectedWeekdays(goal.selectedWeekdays)
    }

    enum CodingKeys: String, CodingKey {
        case projectIds, clientId, taskId, tagIds, billableFilter, selectedWeekdays
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        projectIds = try container.decodeIfPresent([UUID].self, forKey: .projectIds) ?? []
        clientId = try container.decodeIfPresent(UUID.self, forKey: .clientId)
        taskId = try container.decodeIfPresent(UUID.self, forKey: .taskId)
        tagIds = try container.decodeIfPresent([UUID].self, forKey: .tagIds) ?? []
        billableFilter = try container.decodeIfPresent(GoalBillableFilter.self, forKey: .billableFilter) ?? .all
        selectedWeekdays = Goal.normalizeSelectedWeekdays(
            try container.decodeIfPresent([Int].self, forKey: .selectedWeekdays) ?? []
        )
    }
}

/// Persistent record capturing a single recurrence period's configuration, tracked total, and outcome.
///
/// Architectural invariants:
/// - Owned and persisted by `PersistenceStore`; computed purely by `GoalStreakManager`.
/// - Preserves historical `targetDuration`, `targetType`, `cadence`, `goalConfigVersion`, and
///   `filterSnapshot` on closed periods so future goal edits never corrupt past streak history.
/// - `periodKey` is anchored to local calendar components (`YYYY-MM-DD`) so timezone & DST
///   changes cannot produce duplicate records or off-by-one UTC date shifts.
public struct GoalPeriodRecord: Codable, Equatable, Identifiable {
    public var id: String { "\(goalId.uuidString)_\(periodKey)" }

    public let goalId: UUID
    public let periodKey: String
    public let periodStart: Date
    public let periodEnd: Date
    public var cadence: GoalCadence
    public var targetType: GoalTargetType
    public var targetDuration: TimeInterval
    public var actualDuration: TimeInterval
    public var outcome: GoalPeriodOutcome
    public var completedAt: Date?
    public var goalConfigVersion: Int
    public var filterSnapshot: GoalFilterSnapshot?
    public var isFinalized: Bool

    public init(
        goalId: UUID,
        periodKey: String? = nil,
        periodStart: Date,
        periodEnd: Date,
        cadence: GoalCadence,
        targetType: GoalTargetType,
        targetDuration: TimeInterval,
        actualDuration: TimeInterval,
        outcome: GoalPeriodOutcome,
        completedAt: Date? = nil,
        goalConfigVersion: Int = 1,
        filterSnapshot: GoalFilterSnapshot? = nil,
        isFinalized: Bool = false,
        calendar: Calendar = .current
    ) {
        self.goalId = goalId
        self.periodKey = periodKey ?? Self.makePeriodKey(periodStart: periodStart, cadence: cadence, calendar: calendar)
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.cadence = cadence
        self.targetType = targetType
        self.targetDuration = targetDuration
        self.actualDuration = actualDuration
        self.outcome = outcome
        self.completedAt = completedAt
        self.goalConfigVersion = max(1, goalConfigVersion)
        self.filterSnapshot = filterSnapshot
        self.isFinalized = isFinalized
    }

    enum CodingKeys: String, CodingKey {
        case goalId, periodKey, periodStart, periodEnd
        case cadence, targetType, targetDuration, actualDuration
        case outcome, completedAt, goalConfigVersion, filterSnapshot, isFinalized
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        goalId = try container.decode(UUID.self, forKey: .goalId)
        periodStart = try container.decode(Date.self, forKey: .periodStart)
        periodEnd = try container.decode(Date.self, forKey: .periodEnd)
        cadence = try container.decode(GoalCadence.self, forKey: .cadence)
        targetType = try container.decode(GoalTargetType.self, forKey: .targetType)
        targetDuration = try container.decode(TimeInterval.self, forKey: .targetDuration)
        actualDuration = try container.decode(TimeInterval.self, forKey: .actualDuration)
        outcome = try container.decode(GoalPeriodOutcome.self, forKey: .outcome)
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        goalConfigVersion = max(1, try container.decodeIfPresent(Int.self, forKey: .goalConfigVersion) ?? 1)
        filterSnapshot = try container.decodeIfPresent(GoalFilterSnapshot.self, forKey: .filterSnapshot)
        isFinalized = try container.decodeIfPresent(Bool.self, forKey: .isFinalized) ?? false
        periodKey = try container.decodeIfPresent(String.self, forKey: .periodKey)
            ?? Self.makePeriodKey(periodStart: periodStart, cadence: cadence, calendar: .current)
    }

    /// Deterministic local calendar key (`<cadence>_YYYY-MM-DD`) immune to UTC midnight shifts.
    public static func makePeriodKey(
        periodStart: Date,
        cadence: GoalCadence,
        calendar: Calendar = .current
    ) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: periodStart)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        let cadencePrefix: String
        switch cadence {
        case .daily: cadencePrefix = "daily"
        case .weekdays: cadencePrefix = "weekdays"
        case .weekly: cadencePrefix = "weekly"
        case .monthly: cadencePrefix = "monthly"
        }
        return String(format: "%@_%04d-%02d-%02d", cadencePrefix, y, m, d)
    }

    /// Local calendar `YYYY-MM-DD` key used for period & celebration deduplication.
    public static func dateKey(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }
}
