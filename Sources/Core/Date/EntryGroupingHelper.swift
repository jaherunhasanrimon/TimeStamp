import Foundation

/// Strategy used when collapsing same-day entries for presentation.
public enum EntryGroupingMode: Sendable {
    /// Toggl Track standard list grouping: same calendar day + normalized description + stable project ID.
    case projectAndDescription
    /// Strict attribute matching: also separates differing task, sorted tags, and billable flag.
    case exactAttributes
}

/// Represents either a single entry row or a collapsible Toggl-style group of entries on the same calendar day.
public struct GroupedEntryItem: Identifiable {
    public let id: String
    public let date: Date
    public let entries: [TimeEntry]
    public var representative: TimeEntry { entries[0] }
    public var isGroup: Bool { entries.count > 1 }
    public var count: Int { entries.count }

    public var totalDuration: TimeInterval {
        entries.reduce(0.0) { $0 + $1.effectiveDuration }
    }

    public var normalizedDescription: String {
        representative.entryDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Unique tags across all entries in the group, preserving order of appearance.
    public var uniqueTagIds: [UUID] {
        var seen = Set<UUID>()
        var ordered: [UUID] = []
        for entry in entries {
            for tagId in entry.tagIds where seen.insert(tagId).inserted {
                ordered.append(tagId)
            }
        }
        return ordered
    }

    /// Unique task IDs referenced by entries in this group.
    public var uniqueTaskIds: [UUID] {
        var seen = Set<UUID>()
        var ordered: [UUID] = []
        for entry in entries {
            if let taskId = entry.taskId, seen.insert(taskId).inserted {
                ordered.append(taskId)
            }
        }
        return ordered
    }

    public var billableEntryCount: Int {
        entries.filter(\.isBillable).count
    }

    public var hasMixedBillableStatus: Bool {
        billableEntryCount > 0 && billableEntryCount < entries.count
    }

    public var hasAnyFavorite: Bool {
        entries.contains(where: \.isFavorite)
    }

    public init(id: String, date: Date? = nil, entries: [TimeEntry]) {
        self.id = id
        self.date = date ?? entries.first?.startDate ?? Date()
        self.entries = entries
    }
}

public enum EntryGroupingHelper {
    /// Returns the deterministic group identifier for a Toggl-style `(reportingDay, projectId, description)` group.
    public static func groupIdentifier(reportingDay: Date, projectId: UUID?, description: String) -> String {
        let dayBucketKey = Int(reportingDay.timeIntervalSince1970)
        let normalizedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectKey = projectId?.uuidString ?? "no-project"
        return "\(dayBucketKey)|\(projectKey)|\(normalizedDescription)"
    }

    /// Groups entries by local reporting day (`DateHelper.reportingDay`), normalized description,
    /// and stable `projectId` (or strict attribute set when `mode == .exactAttributes`).
    /// Never merges or mutates underlying `TimeEntry` database records.
    public static func group(
        _ entries: [TimeEntry],
        by mode: EntryGroupingMode = .projectAndDescription,
        calendar: Calendar = .current
    ) -> [GroupedEntryItem] {
        var buckets: [String: (date: Date, entries: [TimeEntry])] = [:]
        var orderedKeys: [String] = []

        for entry in entries.sorted(by: { $0.startDate > $1.startDate }) {
            let reportingDay = DateHelper.reportingDay(for: entry, calendar: calendar)
            let dayBucketKey = Int(reportingDay.timeIntervalSince1970)
            let normalizedDescription = entry.entryDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            let projectKey = entry.projectId?.uuidString ?? "no-project"

            let key: String
            switch mode {
            case .projectAndDescription:
                key = groupIdentifier(
                    reportingDay: reportingDay,
                    projectId: entry.projectId,
                    description: normalizedDescription
                )
            case .exactAttributes:
                let tagsKey = entry.tagIds.map(\.uuidString).sorted().joined(separator: ",")
                key = "\(dayBucketKey)|\(normalizedDescription)|\(projectKey)|\(entry.taskId?.uuidString ?? "nil")|\(tagsKey)|\(entry.isBillable)"
            }

            if buckets[key] == nil {
                orderedKeys.append(key)
                buckets[key] = (date: reportingDay, entries: [entry])
            } else {
                buckets[key]?.entries.append(entry)
            }
        }

        return orderedKeys.compactMap { key in
            guard let bucket = buckets[key], !bucket.entries.isEmpty else { return nil }
            return GroupedEntryItem(id: key, date: bucket.date, entries: bucket.entries)
        }
    }

    /// Strict same-day metadata grouping helper retained for backward compatibility with exact-attribute callers.
    public static func groupSimilar(_ entries: [TimeEntry], calendar: Calendar = .current) -> [GroupedEntryItem] {
        group(entries, by: .exactAttributes, calendar: calendar)
    }
}
