import Foundation

/// Dedicated manager for manual Goal priority ordering.
///
/// Architectural separation invariant:
/// - `priorityOrder` controls ONLY the user-arranged display order (0 = Priority 1 / top).
/// - Goal progress & completion calculations NEVER read, depend on, or modify `priorityOrder`.
/// - Starting/stopping timers, completing goals, new recurrence periods, or editing goal criteria
///   NEVER automatically reorder goals.
public enum GoalPriorityManager {

    /// Returns goals stably sorted by manual `priorityOrder` ascending (ties preserve input order).
    public static func orderedGoals(from goals: [Goal]) -> [Goal] {
        goals
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.priorityOrder != rhs.element.priorityOrder {
                    return lhs.element.priorityOrder < rhs.element.priorityOrder
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Safely migrates legacy goals lacking `priorityOrder` and normalizes contiguous `0..<count` indices.
    ///
    /// - Existing goals retain their exact current order (prioritized goals sorted by `priorityOrder`,
    ///   followed by any legacy goals without `priorityOrder` in their original order).
    /// - Never deletes, duplicates, or alters unrelated goal fields.
    public static func migrateAndNormalizeIfNeeded(_ goals: [Goal]) -> (ordered: [Goal], didChange: Bool) {
        guard !goals.isEmpty else { return ([], false) }

        var didChange = goals.contains { $0.needsPriorityMigration }

        let sorted = goals
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.needsPriorityMigration != rhs.element.needsPriorityMigration {
                    return !lhs.element.needsPriorityMigration
                }
                if !lhs.element.needsPriorityMigration,
                   lhs.element.priorityOrder != rhs.element.priorityOrder {
                    return lhs.element.priorityOrder < rhs.element.priorityOrder
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        // Detect array order mismatch, duplicate priorities, negative values, or gaps.
        if !didChange {
            for (index, goal) in sorted.enumerated() {
                if goal.priorityOrder != index || goals[index].id != goal.id {
                    didChange = true
                    break
                }
            }
        }

        for (index, goal) in sorted.enumerated() {
            goal.priorityOrder = index
            goal.needsPriorityMigration = false
        }

        return (sorted, didChange)
    }

    /// Reassigns contiguous `0..<count` `priorityOrder` values matching the current sorted sequence.
    public static func normalize(_ goals: [Goal]) -> [Goal] {
        let ordered = orderedGoals(from: goals)
        for (index, goal) in ordered.enumerated() {
            goal.priorityOrder = index
            goal.needsPriorityMigration = false
        }
        return ordered
    }

    /// Appends a newly created goal to the bottom (`priorityOrder == existing.count`), or updates
    /// an existing goal in place without disturbing its manual priority position.
    public static func saveGoal(_ goal: Goal, into existingGoals: [Goal]) -> [Goal] {
        var ordered = normalize(existingGoals)
        if let existingIndex = ordered.firstIndex(where: { $0.id == goal.id }) {
            let preservedPriority = ordered[existingIndex].priorityOrder
            goal.priorityOrder = preservedPriority
            goal.needsPriorityMigration = false
            ordered[existingIndex] = goal
            return ordered
        } else {
            goal.priorityOrder = ordered.count
            goal.needsPriorityMigration = false
            ordered.append(goal)
            return ordered
        }
    }

    /// Removes the goal with `id` and normalizes remaining `priorityOrder` values contiguously.
    public static func removeGoal(id: UUID, from existingGoals: [Goal]) -> [Goal] {
        var ordered = orderedGoals(from: existingGoals)
        ordered.removeAll { $0.id == id }
        for (index, goal) in ordered.enumerated() {
            goal.priorityOrder = index
            goal.needsPriorityMigration = false
        }
        return ordered
    }

    /// Moves a goal to an insertion boundary slot (`0...goals.count`, SwiftUI `onMove` / drop-slot semantics)
    /// and normalizes `priorityOrder` values cleanly.
    public static func moveGoal(id: UUID, toInsertionIndex insertionIndex: Int, in goals: [Goal]) -> [Goal] {
        var ordered = orderedGoals(from: goals)
        guard let sourceIndex = ordered.firstIndex(where: { $0.id == id }) else {
            return ordered
        }

        let boundedSlot = min(max(0, insertionIndex), ordered.count)
        if boundedSlot == sourceIndex || boundedSlot == sourceIndex + 1 {
            return reassignSequentialPriorities(ordered)
        }

        let item = ordered.remove(at: sourceIndex)
        let targetIndex = boundedSlot > sourceIndex ? boundedSlot - 1 : boundedSlot
        let safeTarget = min(max(0, targetIndex), ordered.count)
        ordered.insert(item, at: safeTarget)
        return reassignSequentialPriorities(ordered)
    }

    /// Moves a goal directly to a zero-based priority position (`0..<goals.count`).
    public static func moveGoal(id: UUID, toPriorityIndex targetIndex: Int, in goals: [Goal]) -> [Goal] {
        var ordered = orderedGoals(from: goals)
        guard let sourceIndex = ordered.firstIndex(where: { $0.id == id }) else {
            return ordered
        }

        let boundedTarget = min(max(0, targetIndex), max(0, ordered.count - 1))
        guard boundedTarget != sourceIndex else {
            return reassignSequentialPriorities(ordered)
        }

        let item = ordered.remove(at: sourceIndex)
        ordered.insert(item, at: boundedTarget)
        return reassignSequentialPriorities(ordered)
    }

    public static func moveGoalUp(id: UUID, in goals: [Goal]) -> [Goal] {
        let ordered = orderedGoals(from: goals)
        guard let idx = ordered.firstIndex(where: { $0.id == id }), idx > 0 else {
            return ordered
        }
        return moveGoal(id: id, toPriorityIndex: idx - 1, in: ordered)
    }

    public static func moveGoalDown(id: UUID, in goals: [Goal]) -> [Goal] {
        let ordered = orderedGoals(from: goals)
        guard let idx = ordered.firstIndex(where: { $0.id == id }), idx < ordered.count - 1 else {
            return ordered
        }
        return moveGoal(id: id, toPriorityIndex: idx + 1, in: ordered)
    }

    public static func moveGoalToTop(id: UUID, in goals: [Goal]) -> [Goal] {
        moveGoal(id: id, toPriorityIndex: 0, in: goals)
    }

    public static func moveGoalToBottom(id: UUID, in goals: [Goal]) -> [Goal] {
        let ordered = orderedGoals(from: goals)
        return moveGoal(id: id, toPriorityIndex: max(0, ordered.count - 1), in: ordered)
    }

    public static func canMoveUp(id: UUID, in goals: [Goal]) -> Bool {
        let ordered = orderedGoals(from: goals)
        guard let idx = ordered.firstIndex(where: { $0.id == id }) else { return false }
        return idx > 0
    }

    public static func canMoveDown(id: UUID, in goals: [Goal]) -> Bool {
        let ordered = orderedGoals(from: goals)
        guard let idx = ordered.firstIndex(where: { $0.id == id }) else { return false }
        return idx < ordered.count - 1
    }

    /// 1-based user-facing priority index (`1` = highest priority).
    public static func priorityNumber(for id: UUID, in goals: [Goal]) -> Int? {
        let ordered = orderedGoals(from: goals)
        guard let idx = ordered.firstIndex(where: { $0.id == id }) else { return nil }
        return idx + 1
    }

    private static func reassignSequentialPriorities(_ goals: [Goal]) -> [Goal] {
        for (index, goal) in goals.enumerated() {
            goal.priorityOrder = index
            goal.needsPriorityMigration = false
        }
        return goals
    }
}
