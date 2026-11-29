import Foundation
import Observation

public enum GoalCadence: String, Codable, CaseIterable, Identifiable {
    case daily = "Daily"
    case weekdays = "Weekdays (Mon–Fri)"
    case weekly = "Weekly"
    case monthly = "Monthly"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .daily: return "every day"
        case .weekdays: return "every weekday"
        case .weekly: return "every week"
        case .monthly: return "every month"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch raw {
        case "daily", "every day":
            self = .daily
        case "weekdays", "weekdays (mon–fri)", "weekdays (mon-fri)", "every weekday", "each weekday (mon–fri)":
            self = .weekdays
        case "weekly", "every week", "each week":
            self = .weekly
        case "monthly", "every month", "each month":
            self = .monthly
        default:
            if let exact = GoalCadence.allCases.first(where: { $0.rawValue.lowercased() == raw }) {
                self = exact
            } else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Cannot initialize GoalCadence from invalid String value \(raw)"
                )
            }
        }
    }
}

public enum GoalTargetType: String, Codable, CaseIterable, Identifiable {
    case atLeast = "At least"
    case lessThan = "Less than"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .atLeast: return "at least"
        case .lessThan: return "less than"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch raw {
        case "at least":
            self = .atLeast
        case "less than":
            self = .lessThan
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Cannot initialize GoalTargetType from invalid String value \(raw)"
            )
        }
    }
}

public enum GoalBillableFilter: String, Codable, CaseIterable, Identifiable {
    case all = "All Entries"
    case billableOnly = "Billable Only"
    case nonBillableOnly = "Non-Billable Only"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "All entries"
        case .billableOnly: return "Billable only"
        case .nonBillableOnly: return "Non-billable only"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch raw {
        case "all entries", "all":
            self = .all
        case "billable only", "billable":
            self = .billableOnly
        case "non-billable only", "non-billable", "nonbillable":
            self = .nonBillableOnly
        default:
            self = .all
        }
    }
}

@Observable
public final class Goal: Identifiable, Codable, Equatable {
    public static func == (lhs: Goal, rhs: Goal) -> Bool {
        lhs.id == rhs.id &&
        lhs.title == rhs.title &&
        lhs.targetDuration == rhs.targetDuration &&
        lhs.targetType == rhs.targetType &&
        lhs.cadence == rhs.cadence &&
        lhs.selectedWeekdays == rhs.selectedWeekdays &&
        lhs.projectId == rhs.projectId &&
        lhs.projectIds == rhs.projectIds &&
        lhs.clientId == rhs.clientId &&
        lhs.taskId == rhs.taskId &&
        lhs.tagIds == rhs.tagIds &&
        lhs.billableFilter == rhs.billableFilter &&
        lhs.iconName == rhs.iconName &&
        lhs.priorityOrder == rhs.priorityOrder &&
        lhs.configVersion == rhs.configVersion &&
        lhs.isArchived == rhs.isArchived &&
        lhs.archivedAt == rhs.archivedAt &&
        lhs.startDate == rhs.startDate &&
        lhs.endDate == rhs.endDate
    }

    public let id: UUID
    public var title: String
    public var targetDuration: TimeInterval // Target in seconds
    public var targetType: GoalTargetType
    public var cadence: GoalCadence
    /// Optional weekday subset (`1...7` Calendar weekday numbers: 1=Sun, 2=Mon, ..., 7=Sat)
    /// for `.weekly` goals. Empty (`[]`) means all 7 days of the week count toward the weekly target.
    public var selectedWeekdays: [Int]
    public var projectId: UUID? // Primary / legacy single-project association
    public var projectIds: [UUID] // Multi-project association (Toggl Track parity)
    public var clientId: UUID? // Optional client association (matches any project of client)
    public var taskId: UUID? // Optional task association
    public var tagIds: [UUID] // Optional tag filters
    public var billableFilter: GoalBillableFilter // All, Billable only, Non-billable only
    public var iconName: String
    /// Zero-based manual display priority (0 = highest priority, displayed at top).
    /// Controls visual ordering only; never used in goal progression math.
    public var priorityOrder: Int
    /// Transient flag set during decoding when legacy JSON lacked `priorityOrder`.
    public internal(set) var needsPriorityMigration: Bool = false
    /// Configuration version incremented when rule fields (`targetDuration`, `targetType`, `cadence`,
    /// or tracking filters) are edited so closed historical `GoalPeriodRecord` entries keep prior rules.
    public var configVersion: Int
    /// Soft archive state: removes goal from active tracker while preserving historical period records & streaks.
    public var isArchived: Bool
    /// Timestamp when the goal was archived (or `nil` while active).
    public var archivedAt: Date?
    public var startDate: Date
    public var endDate: Date?
    public var createdAt: Date
    public var updatedAt: Date

    /// Effective weekday set for `.weekly` goals (`Set(1...7)` when `selectedWeekdays` is empty or includes all 7 days).
    public var effectiveSelectedWeekdays: Set<Int> {
        let valid = Set(selectedWeekdays.filter { (1...7).contains($0) })
        return valid.isEmpty ? Set(1...7) : valid
    }

    /// Normalizes a weekday list to sorted unique `1...7`, returning `[]` when all 7 days (or empty) apply.
    public static func normalizeSelectedWeekdays(_ days: [Int]) -> [Int] {
        let valid = Set(days.filter { (1...7).contains($0) })
        if valid.isEmpty || valid.count == 7 {
            return []
        }
        return valid.sorted()
    }

    /// Compact human-readable weekday summary (e.g., `"Mon, Wed, Fri"`) when a `.weekly` goal filters to specific days.
    public var selectedWeekdaysSummary: String? {
        guard cadence == .weekly else { return nil }
        let normalized = Self.normalizeSelectedWeekdays(selectedWeekdays)
        guard !normalized.isEmpty else { return nil }
        let order = [2, 3, 4, 5, 6, 7, 1]
        let names = [1: "Sun", 2: "Mon", 3: "Tue", 4: "Wed", 5: "Thu", 6: "Fri", 7: "Sat"]
        let sortedLabels = order.filter { normalized.contains($0) }.compactMap { names[$0] }
        return sortedLabels.joined(separator: ", ")
    }

    /// Normalized list of tracked project IDs combining `projectIds` and legacy `projectId`.
    public var effectiveProjectIds: [UUID] {
        if !projectIds.isEmpty {
            return projectIds
        }
        return projectId.map { [$0] } ?? []
    }

    public init(
        id: UUID = UUID(),
        title: String,
        targetDuration: TimeInterval = 3600,
        targetType: GoalTargetType = .atLeast,
        cadence: GoalCadence = .daily,
        selectedWeekdays: [Int] = [],
        projectId: UUID? = nil,
        projectIds: [UUID] = [],
        clientId: UUID? = nil,
        taskId: UUID? = nil,
        tagIds: [UUID] = [],
        billableFilter: GoalBillableFilter = .all,
        iconName: String = "target",
        priorityOrder: Int = 0,
        configVersion: Int = 1,
        isArchived: Bool = false,
        archivedAt: Date? = nil,
        startDate: Date? = nil,
        endDate: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.targetDuration = targetDuration
        self.targetType = targetType
        self.cadence = cadence
        self.selectedWeekdays = Self.normalizeSelectedWeekdays(selectedWeekdays)

        if !projectIds.isEmpty {
            self.projectIds = projectIds
            self.projectId = projectId ?? projectIds.first
        } else if let pid = projectId {
            self.projectIds = [pid]
            self.projectId = pid
        } else {
            self.projectIds = []
            self.projectId = nil
        }

        self.clientId = clientId
        self.taskId = taskId
        self.tagIds = tagIds
        self.billableFilter = billableFilter
        self.iconName = iconName
        self.priorityOrder = priorityOrder
        self.needsPriorityMigration = false
        self.configVersion = max(1, configVersion)
        self.isArchived = isArchived
        self.archivedAt = archivedAt
        self.startDate = startDate ?? createdAt
        self.endDate = endDate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, title, targetDuration, targetType, cadence, selectedWeekdays
        case projectId, projectIds, clientId, taskId, tagIds, billableFilter, iconName
        case priorityOrder, configVersion, isArchived, archivedAt
        case startDate, endDate, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        targetDuration = try container.decode(TimeInterval.self, forKey: .targetDuration)
        targetType = try container.decode(GoalTargetType.self, forKey: .targetType)
        cadence = try container.decode(GoalCadence.self, forKey: .cadence)
        let decodedWeekdays = try container.decodeIfPresent([Int].self, forKey: .selectedWeekdays) ?? []
        selectedWeekdays = Self.normalizeSelectedWeekdays(decodedWeekdays)
        let decodedSingle = try container.decodeIfPresent(UUID.self, forKey: .projectId)
        let decodedMulti = try container.decodeIfPresent([UUID].self, forKey: .projectIds) ?? []
        if !decodedMulti.isEmpty {
            projectIds = decodedMulti
            projectId = decodedSingle ?? decodedMulti.first
        } else if let pid = decodedSingle {
            projectIds = [pid]
            projectId = pid
        } else {
            projectIds = []
            projectId = nil
        }
        clientId = try container.decodeIfPresent(UUID.self, forKey: .clientId)
        taskId = try container.decodeIfPresent(UUID.self, forKey: .taskId)
        tagIds = try container.decodeIfPresent([UUID].self, forKey: .tagIds) ?? []
        billableFilter = try container.decodeIfPresent(GoalBillableFilter.self, forKey: .billableFilter) ?? .all
        iconName = try container.decode(String.self, forKey: .iconName)
        if let decodedPriority = try container.decodeIfPresent(Int.self, forKey: .priorityOrder) {
            priorityOrder = decodedPriority
            needsPriorityMigration = false
        } else {
            priorityOrder = 0
            needsPriorityMigration = true
        }
        configVersion = max(1, try container.decodeIfPresent(Int.self, forKey: .configVersion) ?? 1)
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        archivedAt = try container.decodeIfPresent(Date.self, forKey: .archivedAt)
        let decodedCreatedAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        createdAt = decodedCreatedAt
        startDate = try container.decodeIfPresent(Date.self, forKey: .startDate) ?? decodedCreatedAt
        endDate = try container.decodeIfPresent(Date.self, forKey: .endDate)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(targetDuration, forKey: .targetDuration)
        try container.encode(targetType, forKey: .targetType)
        try container.encode(cadence, forKey: .cadence)
        try container.encode(selectedWeekdays, forKey: .selectedWeekdays)
        try container.encode(projectId, forKey: .projectId)
        try container.encode(projectIds, forKey: .projectIds)
        try container.encode(clientId, forKey: .clientId)
        try container.encode(taskId, forKey: .taskId)
        try container.encode(tagIds, forKey: .tagIds)
        try container.encode(billableFilter, forKey: .billableFilter)
        try container.encode(iconName, forKey: .iconName)
        try container.encode(priorityOrder, forKey: .priorityOrder)
        try container.encode(configVersion, forKey: .configVersion)
        try container.encode(isArchived, forKey: .isArchived)
        try container.encode(archivedAt, forKey: .archivedAt)
        try container.encode(startDate, forKey: .startDate)
        try container.encode(endDate, forKey: .endDate)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}
