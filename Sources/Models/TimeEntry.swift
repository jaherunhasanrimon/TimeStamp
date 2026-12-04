import Foundation
import Observation

/// Represents a single contiguous active tracking interval `[startDate, endDate ?? now]`
/// within a `TimeEntry`, preserving exact timestamps across pause/resume cycles and midnight boundaries.
public struct TimeEntrySegment: Codable, Equatable, Sendable {
    public var startDate: Date
    public var endDate: Date?

    public init(startDate: Date, endDate: Date? = nil) {
        self.startDate = startDate
        self.endDate = endDate
    }

    public func duration(at now: Date) -> TimeInterval {
        let end = endDate ?? now
        return max(0, end.timeIntervalSince(startDate))
    }
}

@Observable
public final class TimeEntry: Identifiable, Codable, Equatable {
    public static func == (lhs: TimeEntry, rhs: TimeEntry) -> Bool {
        lhs.id == rhs.id &&
        lhs.entryDescription == rhs.entryDescription &&
        lhs.startDate == rhs.startDate &&
        lhs.endDate == rhs.endDate &&
        lhs.accumulatedDuration == rhs.accumulatedDuration &&
        lhs.isPaused == rhs.isPaused &&
        lhs.projectId == rhs.projectId &&
        lhs.taskId == rhs.taskId &&
        lhs.tagIds == rhs.tagIds &&
        lhs.isBillable == rhs.isBillable &&
        lhs.isFavorite == rhs.isFavorite &&
        lhs.pomodoroSessionId == rhs.pomodoroSessionId &&
        lhs.segments == rhs.segments
    }
    public let id: UUID
    public var entryDescription: String
    public var startDate: Date
    public var endDate: Date?
    public var accumulatedDuration: TimeInterval
    public var isPaused: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var projectId: UUID?
    public var taskId: UUID?
    public var tagIds: [UUID]
    public var isBillable: Bool
    public var isFavorite: Bool
    public var pomodoroSessionId: UUID?
    public var segments: [TimeEntrySegment]

    public var isRunning: Bool {
        endDate == nil && !isPaused
    }

    /// Start date of the currently open tracking segment when `segments` are recorded; falls back to `startDate`.
    public var currentSegmentStartDate: Date {
        segments.last(where: { $0.endDate == nil })?.startDate ?? startDate
    }

    public var effectiveDuration: TimeInterval {
        effectiveDuration(at: Date())
    }

    /// Computes exact effective duration evaluated at an explicit `now` timestamp snapshot.
    public func effectiveDuration(at now: Date) -> TimeInterval {
        if let endDate = endDate {
            if accumulatedDuration > 0 {
                return accumulatedDuration
            } else if !segments.isEmpty {
                return segments.reduce(0.0) { $0 + $1.duration(at: endDate) }
            } else {
                return max(0, endDate.timeIntervalSince(startDate))
            }
        } else if isPaused {
            return accumulatedDuration
        } else {
            return accumulatedDuration + max(0, now.timeIntervalSince(currentSegmentStartDate))
        }
    }

    /// Resets explicit segments to match a manually edited contiguous range `[start, end]`.
    public func syncCompletedRange(start: Date, end: Date) {
        let clampedEnd = max(start, end)
        self.startDate = start
        self.endDate = clampedEnd
        self.accumulatedDuration = clampedEnd.timeIntervalSince(start)
        self.isPaused = false
        self.segments = [TimeEntrySegment(startDate: start, endDate: clampedEnd)]
    }

    public init(
        id: UUID = UUID(),
        entryDescription: String = "",
        startDate: Date = Date(),
        endDate: Date? = nil,
        accumulatedDuration: TimeInterval = 0,
        isPaused: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        projectId: UUID? = nil,
        taskId: UUID? = nil,
        tagIds: [UUID] = [],
        isBillable: Bool = false,
        isFavorite: Bool = false,
        pomodoroSessionId: UUID? = nil,
        segments: [TimeEntrySegment] = []
    ) {
        self.id = id
        self.entryDescription = entryDescription
        self.startDate = startDate
        self.endDate = endDate
        self.accumulatedDuration = accumulatedDuration
        self.isPaused = isPaused
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.projectId = projectId
        self.taskId = taskId
        self.tagIds = tagIds
        self.isBillable = isBillable
        self.isFavorite = isFavorite
        self.pomodoroSessionId = pomodoroSessionId
        self.segments = segments
    }

    enum CodingKeys: String, CodingKey {
        case id
        case entryDescription
        case startDate
        case endDate
        case accumulatedDuration
        case isPaused
        case createdAt
        case updatedAt
        case projectId
        case taskId
        case tagIds
        case isBillable
        case isFavorite
        case pomodoroSessionId
        case segments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.entryDescription = try container.decode(String.self, forKey: .entryDescription)
        self.startDate = try container.decode(Date.self, forKey: .startDate)
        self.endDate = try container.decodeIfPresent(Date.self, forKey: .endDate)
        self.accumulatedDuration = try container.decode(TimeInterval.self, forKey: .accumulatedDuration)
        self.isPaused = try container.decode(Bool.self, forKey: .isPaused)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        self.projectId = try container.decodeIfPresent(UUID.self, forKey: .projectId)
        self.taskId = try container.decodeIfPresent(UUID.self, forKey: .taskId)
        self.tagIds = try container.decodeIfPresent([UUID].self, forKey: .tagIds) ?? []
        self.isBillable = try container.decodeIfPresent(Bool.self, forKey: .isBillable) ?? false
        self.isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        self.pomodoroSessionId = try container.decodeIfPresent(UUID.self, forKey: .pomodoroSessionId)
        self.segments = try container.decodeIfPresent([TimeEntrySegment].self, forKey: .segments) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(entryDescription, forKey: .entryDescription)
        try container.encode(startDate, forKey: .startDate)
        try container.encode(endDate, forKey: .endDate)
        try container.encode(accumulatedDuration, forKey: .accumulatedDuration)
        try container.encode(isPaused, forKey: .isPaused)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(projectId, forKey: .projectId)
        try container.encode(taskId, forKey: .taskId)
        try container.encode(tagIds, forKey: .tagIds)
        try container.encode(isBillable, forKey: .isBillable)
        try container.encode(isFavorite, forKey: .isFavorite)
        try container.encodeIfPresent(pomodoroSessionId, forKey: .pomodoroSessionId)
        if !segments.isEmpty {
            try container.encode(segments, forKey: .segments)
        }
    }
}
