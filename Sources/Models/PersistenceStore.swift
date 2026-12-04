import Foundation
import Observation

private struct AppStorageData: Codable {
    var clients: [Client] = []
    var projects: [Project] = []
    var tasks: [Task] = []
    var tags: [Tag] = []
    var timeEntries: [TimeEntry] = []
    var goals: [Goal] = []
    /// Historical per-period goal outcomes with rule snapshots (preserves history across edits & downtime).
    var goalPeriodRecords: [GoalPeriodRecord] = []
    /// Period keys that have already triggered a celebration (prevents repeat popups).
    var celebratedPeriodKeys: [String] = []
    /// Active/paused Pomodoro session snapshot for clean restart rehydration without duplicating active entries.
    var activePomodoroSession: PomodoroSessionSnapshot? = nil

    enum CodingKeys: String, CodingKey {
        case clients, projects, tasks, tags, timeEntries, goals
        case goalPeriodRecords, celebratedPeriodKeys, activePomodoroSession
    }

    init(
        clients: [Client] = [],
        projects: [Project] = [],
        tasks: [Task] = [],
        tags: [Tag] = [],
        timeEntries: [TimeEntry] = [],
        goals: [Goal] = [],
        goalPeriodRecords: [GoalPeriodRecord] = [],
        celebratedPeriodKeys: [String] = [],
        activePomodoroSession: PomodoroSessionSnapshot? = nil
    ) {
        self.clients = clients
        self.projects = projects
        self.tasks = tasks
        self.tags = tags
        self.timeEntries = timeEntries
        self.goals = goals
        self.goalPeriodRecords = goalPeriodRecords
        self.celebratedPeriodKeys = celebratedPeriodKeys
        self.activePomodoroSession = activePomodoroSession
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.clients = try container.decodeIfPresent([Client].self, forKey: .clients) ?? []
        self.projects = try container.decodeIfPresent([Project].self, forKey: .projects) ?? []
        self.tasks = try container.decodeIfPresent([Task].self, forKey: .tasks) ?? []
        self.tags = try container.decodeIfPresent([Tag].self, forKey: .tags) ?? []
        self.timeEntries = try container.decodeIfPresent([TimeEntry].self, forKey: .timeEntries) ?? []
        self.goals = try container.decodeIfPresent([Goal].self, forKey: .goals) ?? []
        self.goalPeriodRecords = try container.decodeIfPresent([GoalPeriodRecord].self, forKey: .goalPeriodRecords) ?? []
        self.celebratedPeriodKeys = try container.decodeIfPresent([String].self, forKey: .celebratedPeriodKeys) ?? []
        self.activePomodoroSession = try container.decodeIfPresent(PomodoroSessionSnapshot.self, forKey: .activePomodoroSession)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(clients, forKey: .clients)
        try container.encode(projects, forKey: .projects)
        try container.encode(tasks, forKey: .tasks)
        try container.encode(tags, forKey: .tags)
        try container.encode(timeEntries, forKey: .timeEntries)
        try container.encode(goals, forKey: .goals)
        try container.encode(goalPeriodRecords, forKey: .goalPeriodRecords)
        try container.encode(celebratedPeriodKeys, forKey: .celebratedPeriodKeys)
        try container.encodeIfPresent(activePomodoroSession, forKey: .activePomodoroSession)
    }
}

@Observable
@MainActor
public final class PersistenceStore {
    public static let shared = PersistenceStore()

    public private(set) var clients: [Client] = []
    public private(set) var projects: [Project] = []
    public private(set) var tasks: [Task] = []
    public private(set) var tags: [Tag] = []
    public private(set) var timeEntries: [TimeEntry] = []
    public private(set) var goals: [Goal] = []
    /// Persistent historical evaluation records per `(goalId, periodKey)`.
    public private(set) var goalPeriodRecords: [GoalPeriodRecord] = []
    /// Celebrated period keys persisted to prevent repeat goal-completion celebrations.
    public private(set) var celebratedPeriodKeys: Set<String> = []
    /// Persisted active Pomodoro focus/break snapshot when running/paused.
    public private(set) var activePomodoroSession: PomodoroSessionSnapshot? = nil
    public private(set) var lastDeletedEntry: TimeEntry? = nil

    /// Configured week-start weekday (`1` = Sunday, `2` = Monday ... `7` = Saturday).
    /// Reads UserDefaults (`"goalFirstWeekday"`) for persisted stores and defaults to Monday (`2`) in isolated tests.
    public var preferredFirstWeekday: Int

    /// Clock source used for default store timestamps and period reconciliation (overrideable in tests).
    public var nowProvider: () -> Date

    /// Default calendar used by store-level goal reconciliation & evaluation (overrideable in tests).
    public var defaultCalendar: Calendar

    public let isInMemory: Bool
    private let fileURL: URL?

    public init(
        inMemory: Bool = false,
        storageDirectory: URL? = nil,
        firstWeekday: Int? = nil,
        calendar: Calendar = .current,
        nowProvider: @escaping () -> Date = { Date() }
    ) {
        self.isInMemory = inMemory
        self.defaultCalendar = calendar
        self.nowProvider = nowProvider
        if let explicitWeekday = firstWeekday, (1...7).contains(explicitWeekday) {
            self.preferredFirstWeekday = explicitWeekday
        } else if !inMemory,
                  let storedWeekday = UserDefaults.standard.object(forKey: "goalFirstWeekday") as? Int,
                  (1...7).contains(storedWeekday) {
            self.preferredFirstWeekday = storedWeekday
        } else {
            self.preferredFirstWeekday = 2 // Monday (ISO) default
        }

        if inMemory {
            self.fileURL = nil
        } else {
            let fileManager = FileManager.default
            let appDir: URL
            if let customDir = storageDirectory {
                appDir = customDir
            } else {
                let appSupportDir = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                appDir = appSupportDir.appendingPathComponent("TimeStamp", isDirectory: true)
            }
            if !fileManager.fileExists(atPath: appDir.path) {
                try? fileManager.createDirectory(at: appDir, withIntermediateDirectories: true)
            }
            self.fileURL = appDir.appendingPathComponent("timestamp_store.json")
            load()
        }
    }

    // MARK: - Persistence IO

    private func load() {
        guard !isInMemory, let fileURL = fileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(AppStorageData.self, from: data)
            self.clients = decoded.clients
            self.projects = decoded.projects
            self.tasks = decoded.tasks
            self.tags = decoded.tags
            self.timeEntries = decoded.timeEntries
            self.celebratedPeriodKeys = Set(decoded.celebratedPeriodKeys)
            self.activePomodoroSession = decoded.activePomodoroSession
            let migration = GoalPriorityManager.migrateAndNormalizeIfNeeded(decoded.goals)
            self.goals = migration.ordered
            let reconciled = GoalStreakManager.reconcileAllRecords(
                goals: self.goals,
                existingRecords: decoded.goalPeriodRecords,
                entries: self.timeEntries,
                projects: self.projects,
                firstWeekday: self.preferredFirstWeekday,
                now: self.nowProvider(),
                calendar: self.defaultCalendar
            )
            self.goalPeriodRecords = reconciled
            if migration.didChange || reconciled != decoded.goalPeriodRecords {
                save()
            }
        } catch {
            print("[PersistenceStore] Failed to load data from \(fileURL): \(error)")
        }
    }

    public func savePomodoroSessionSnapshot(_ snapshot: PomodoroSessionSnapshot?) {
        if self.activePomodoroSession == snapshot { return }
        self.activePomodoroSession = snapshot
        save()
    }

    public func save() {
        guard !isInMemory, fileURL != nil else { return }
        do {
            try writeSnapshotToDisk()
        } catch {
            print("[PersistenceStore] Failed to save data: \(error)")
        }
    }

    private func writeSnapshotToDisk() throws {
        guard !isInMemory, let fileURL = fileURL else { return }
        let storageData = AppStorageData(
            clients: self.clients,
            projects: self.projects,
            tasks: self.tasks,
            tags: self.tags,
            timeEntries: self.timeEntries,
            goals: self.goals,
            goalPeriodRecords: self.goalPeriodRecords,
            celebratedPeriodKeys: Array(self.celebratedPeriodKeys),
            activePomodoroSession: self.activePomodoroSession
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(storageData)
        try data.write(to: fileURL, options: .atomic)
    }

    /// Atomically updates `entryDescription` on all matching `entryIds` without merging individual
    /// `TimeEntry` records or altering project, timestamps, durations, tags, or billable metadata.
    /// Rolls back all in-memory changes if atomic persistence fails so partial updates never occur.
    @discardableResult
    public func updateGroupDescription(entryIds: [UUID], newDescription: String) -> Bool {
        let idSet = Set(entryIds)
        let targetIndices = timeEntries.indices.filter { idSet.contains(timeEntries[$0].id) }
        guard !targetIndices.isEmpty else { return false }

        let trimmed = newDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousState: [(index: Int, description: String, updatedAt: Date)] = targetIndices.map { idx in
            (idx, timeEntries[idx].entryDescription, timeEntries[idx].updatedAt)
        }
        let now = nowProvider()

        for idx in targetIndices {
            timeEntries[idx].entryDescription = trimmed
            timeEntries[idx].updatedAt = now
        }

        if !isInMemory {
            do {
                try writeSnapshotToDisk()
            } catch {
                for prior in previousState {
                    timeEntries[prior.index].entryDescription = prior.description
                    timeEntries[prior.index].updatedAt = prior.updatedAt
                }
                print("[PersistenceStore] Rolled back group description update after save failure: \(error)")
                return false
            }
        }

        return true
    }

    // MARK: - Client CRUD

    public func saveClient(_ client: Client) {
        if let index = clients.firstIndex(where: { $0.id == client.id }) {
            clients[index] = client
        } else {
            clients.append(client)
        }
        save()
    }

    public func deleteClient(id: UUID) {
        clients.removeAll { $0.id == id }
        // Unlink deleted client from any associated projects
        for project in projects where project.clientId == id {
            project.clientId = nil
        }
        save()
    }

    // MARK: - Project CRUD

    public func saveProject(_ project: Project) {
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index] = project
        } else {
            projects.append(project)
        }
        save()
    }

    public func deleteProject(id: UUID) {
        projects.removeAll { $0.id == id }
        // Cascade: delete child tasks
        tasks.removeAll { $0.projectId == id }
        // Unlink project from time entries
        for entry in timeEntries where entry.projectId == id {
            entry.projectId = nil
            entry.taskId = nil
        }
        // Unlink project from goals
        for goal in goals where goal.projectId == id || goal.projectIds.contains(id) {
            goal.projectIds.removeAll { $0 == id }
            if goal.projectId == id {
                goal.projectId = goal.projectIds.first
            }
        }
        save()
    }

    // MARK: - Task CRUD

    public func saveTask(_ task: Task) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.append(task)
        }
        save()
    }

    public func deleteTask(id: UUID) {
        tasks.removeAll { $0.id == id }
        // Unlink task from time entries
        for entry in timeEntries where entry.taskId == id {
            entry.taskId = nil
        }
        save()
    }

    // MARK: - Tag CRUD

    public func saveTag(_ tag: Tag) {
        if let index = tags.firstIndex(where: { $0.id == tag.id }) {
            tags[index] = tag
        } else {
            tags.append(tag)
        }
        save()
    }

    public func deleteTag(id: UUID) {
        tags.removeAll { $0.id == id }
        for entry in timeEntries {
            entry.tagIds.removeAll { $0 == id }
        }
        save()
    }

    public func tag(for id: UUID) -> Tag? {
        tags.first { $0.id == id }
    }

    // MARK: - Goal CRUD & Manual Priority Ordering

    /// Active (non-archived) goals sorted strictly by manual user priority (`priorityOrder` ascending).
    public var orderedGoals: [Goal] {
        GoalPriorityManager.orderedGoals(from: goals.filter { !$0.isArchived })
    }

    /// Archived goals preserving historical consistency & streak records.
    public var archivedGoals: [Goal] {
        goals
            .filter { $0.isArchived }
            .sorted { ($0.archivedAt ?? $0.updatedAt) > ($1.archivedAt ?? $1.updatedAt) }
    }

    public func saveGoal(_ goal: Goal, now: Date? = nil, calendar: Calendar? = nil) {
        let evalNow = now ?? nowProvider()
        let evalCalendar = calendar ?? defaultCalendar
        goal.updatedAt = evalNow
        if let latestClosed = goalPeriodRecords
            .filter({ $0.goalId == goal.id && ($0.isFinalized || $0.periodEnd <= evalNow) })
            .sorted(by: { $0.periodStart < $1.periodStart })
            .last {
            let currentFilter = GoalFilterSnapshot(goal: goal)
            let configChanged = latestClosed.targetDuration != goal.targetDuration ||
                latestClosed.targetType != goal.targetType ||
                latestClosed.cadence != goal.cadence ||
                (latestClosed.filterSnapshot != nil && latestClosed.filterSnapshot != currentFilter)
            if configChanged && goal.configVersion <= latestClosed.goalConfigVersion {
                goal.configVersion = latestClosed.goalConfigVersion + 1
            }
        }
        let activeGoals = goals.filter { !$0.isArchived }
        let archived = goals.filter { $0.isArchived && $0.id != goal.id }
        if goal.isArchived {
            let updatedActive = GoalPriorityManager.removeGoal(id: goal.id, from: activeGoals)
            self.goals = updatedActive + archived + [goal]
        } else {
            let updatedActive = GoalPriorityManager.saveGoal(goal, into: activeGoals)
            self.goals = updatedActive + archived
        }
        self.goalPeriodRecords = GoalStreakManager.reconcileAllRecords(
            goals: self.goals,
            existingRecords: self.goalPeriodRecords,
            entries: self.timeEntries,
            projects: self.projects,
            firstWeekday: self.preferredFirstWeekday,
            now: evalNow,
            calendar: evalCalendar
        )
        save()
    }

    public func deleteGoal(id: UUID) {
        let activeGoals = goals.filter { !$0.isArchived }
        let archived = goals.filter { $0.isArchived && $0.id != id }
        let updatedActive = GoalPriorityManager.removeGoal(id: id, from: activeGoals)
        self.goals = updatedActive + archived
        self.goalPeriodRecords.removeAll { $0.goalId == id }
        save()
    }

    public func archiveGoal(id: UUID, at archiveDate: Date = Date(), calendar: Calendar? = nil) {
        guard let goal = goal(for: id), !goal.isArchived else { return }
        goal.isArchived = true
        goal.archivedAt = archiveDate
        saveGoal(goal, now: archiveDate, calendar: calendar)
    }

    public func unarchiveGoal(id: UUID, now: Date? = nil, calendar: Calendar? = nil) {
        guard let goal = goal(for: id), goal.isArchived else { return }
        goal.isArchived = false
        goal.archivedAt = nil
        saveGoal(goal, now: now ?? nowProvider(), calendar: calendar)
    }

    public func goal(for id: UUID) -> Goal? {
        goals.first { $0.id == id }
    }

    /// Reorders an active goal to a drop-insertion slot (`0...orderedGoals.count`) and persists the updated order.
    public func reorderGoal(id: UUID, toInsertionIndex insertionIndex: Int) {
        let updatedActive = GoalPriorityManager.moveGoal(id: id, toInsertionIndex: insertionIndex, in: orderedGoals)
        let archived = goals.filter { $0.isArchived }
        self.goals = updatedActive + archived
        save()
    }

    /// Moves an active goal directly to a zero-based priority index and persists the updated order.
    public func moveGoal(id: UUID, toPriorityIndex targetIndex: Int) {
        let updatedActive = GoalPriorityManager.moveGoal(id: id, toPriorityIndex: targetIndex, in: orderedGoals)
        let archived = goals.filter { $0.isArchived }
        self.goals = updatedActive + archived
        save()
    }

    public func moveGoalUp(id: UUID) {
        let updatedActive = GoalPriorityManager.moveGoalUp(id: id, in: orderedGoals)
        let archived = goals.filter { $0.isArchived }
        self.goals = updatedActive + archived
        save()
    }

    public func moveGoalDown(id: UUID) {
        let updatedActive = GoalPriorityManager.moveGoalDown(id: id, in: orderedGoals)
        let archived = goals.filter { $0.isArchived }
        self.goals = updatedActive + archived
        save()
    }

    public func moveGoalToTop(id: UUID) {
        let updatedActive = GoalPriorityManager.moveGoalToTop(id: id, in: orderedGoals)
        let archived = goals.filter { $0.isArchived }
        self.goals = updatedActive + archived
        save()
    }

    public func moveGoalToBottom(id: UUID) {
        let updatedActive = GoalPriorityManager.moveGoalToBottom(id: id, in: orderedGoals)
        let archived = goals.filter { $0.isArchived }
        self.goals = updatedActive + archived
        save()
    }

    public func canMoveGoalUp(id: UUID) -> Bool {
        GoalPriorityManager.canMoveUp(id: id, in: orderedGoals)
    }

    public func canMoveGoalDown(id: UUID) -> Bool {
        GoalPriorityManager.canMoveDown(id: id, in: orderedGoals)
    }

    public func priorityNumber(forGoal id: UUID) -> Int? {
        GoalPriorityManager.priorityNumber(for: id, in: orderedGoals)
    }

    // MARK: - Goal Progress Calculation (Delegated to GoalProgressCalculator)

    /// Evaluates if a TimeEntry satisfies all criteria of a Goal
    public func entryMatchesGoal(
        entry: TimeEntry,
        projectId: UUID?,
        projectIds: [UUID] = [],
        clientId: UUID?,
        taskId: UUID?,
        tagIds: [UUID],
        billableFilter: GoalBillableFilter
    ) -> Bool {
        GoalProgressCalculator.entryMatchesCriteria(
            entry: entry,
            projectId: projectId,
            projectIds: projectIds,
            clientId: clientId,
            taskId: taskId,
            tagIds: tagIds,
            billableFilter: billableFilter,
            projects: projects
        )
    }

    /// Calculates progress towards a goal within its cadence and target type
    public func progress(
        for goal: Goal,
        in calendar: Calendar? = nil,
        now: Date = Date(),
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0
    ) -> (completedDuration: TimeInterval, percentage: Double, isCompleted: Bool, isOverLimit: Bool) {
        GoalProgressCalculator.progress(
            for: goal,
            entries: timeEntries,
            projects: projects,
            in: calendar ?? defaultCalendar,
            firstWeekday: preferredFirstWeekday,
            now: now,
            activeEntry: activeEntry,
            activeDuration: activeDuration
        )
    }

    /// Previews progress for draft criteria before creating/saving a Goal
    public func progressPreview(
        targetDuration: TimeInterval,
        targetType: GoalTargetType,
        cadence: GoalCadence,
        selectedWeekdays: [Int] = [],
        projectId: UUID?,
        projectIds: [UUID] = [],
        clientId: UUID?,
        taskId: UUID?,
        tagIds: [UUID],
        billableFilter: GoalBillableFilter,
        startDate: Date = Date(),
        endDate: Date? = nil,
        in calendar: Calendar? = nil,
        now: Date = Date()
    ) -> (matchingDuration: TimeInterval, percentage: Double, isCompleted: Bool, isOverLimit: Bool) {
        let tempGoal = Goal(
            title: "Preview",
            targetDuration: targetDuration,
            targetType: targetType,
            cadence: cadence,
            selectedWeekdays: selectedWeekdays,
            projectId: projectId,
            projectIds: projectIds,
            clientId: clientId,
            taskId: taskId,
            tagIds: tagIds,
            billableFilter: billableFilter,
            startDate: startDate,
            endDate: endDate
        )
        let p = progress(for: tempGoal, in: calendar ?? defaultCalendar, now: now)
        return (matchingDuration: p.completedDuration, percentage: p.percentage, isCompleted: p.isCompleted, isOverLimit: p.isOverLimit)
    }

    // MARK: - TimeEntry CRUD

    public func saveTimeEntry(_ entry: TimeEntry) {
        var affectedDates: [Date] = [entry.startDate]
        if let index = timeEntries.firstIndex(where: { $0.id == entry.id }) {
            affectedDates.append(timeEntries[index].startDate)
            timeEntries[index] = entry
        } else {
            timeEntries.append(entry)
        }
        // Reconcile and recalculate any period touched by this completed/edited entry
        if entry.endDate != nil {
            reconcileGoalPeriodRecords(recalculateDates: affectedDates, saveAfter: false)
        }
        save()
    }

    public func deleteTimeEntry(id: UUID) {
        var affectedDates: [Date] = []
        if let existing = timeEntries.first(where: { $0.id == id }) {
            affectedDates.append(existing.startDate)
            if existing.endDate != nil {
                self.lastDeletedEntry = existing
            }
        }
        timeEntries.removeAll { $0.id == id }
        reconcileGoalPeriodRecords(recalculateDates: affectedDates, saveAfter: false)
        save()
    }

    /// Restores the most recently deleted completed time entry
    @discardableResult
    public func undoLastDelete() -> TimeEntry? {
        guard let deleted = lastDeletedEntry else { return nil }
        lastDeletedEntry = nil
        saveTimeEntry(deleted)
        return deleted
    }

    public func clearUndoBuffer() {
        lastDeletedEntry = nil
    }

    /// Creates a persisted duplicate of a completed entry
    @discardableResult
    public func duplicateTimeEntry(_ entry: TimeEntry) -> TimeEntry {
        let now = Date()
        let copy = TimeEntry(
            entryDescription: entry.entryDescription,
            startDate: entry.startDate,
            endDate: entry.endDate,
            accumulatedDuration: entry.effectiveDuration,
            isPaused: false,
            createdAt: now,
            updatedAt: now,
            projectId: entry.projectId,
            taskId: entry.taskId,
            tagIds: entry.tagIds,
            isBillable: entry.isBillable,
            isFavorite: false
        )
        saveTimeEntry(copy)
        return copy
    }

    /// Toggles favorite status for quick-start pinning
    public func toggleFavorite(id: UUID) {
        guard let entry = timeEntries.first(where: { $0.id == id }) else { return }
        entry.isFavorite.toggle()
        entry.updatedAt = Date()
        save()
    }

    /// Deduplicated favorite entries sorted by most recent usage
    public var favoriteEntries: [TimeEntry] {
        var seenKeys: Set<String> = []
        var result: [TimeEntry] = []
        let candidates = timeEntries
            .filter { $0.isFavorite && $0.endDate != nil }
            .sorted { $0.startDate > $1.startDate }
        for entry in candidates {
            let key = "\(entry.entryDescription)|\(entry.projectId?.uuidString ?? "")|\(entry.taskId?.uuidString ?? "")|\(entry.isBillable)"
            if seenKeys.insert(key).inserted {
                result.append(entry)
            }
        }
        return result
    }

    /// Recent unique completed entries for description autocomplete suggestions
    public func recentUniqueEntries(matching query: String, limit: Int = 6) -> [TimeEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else { return [] }
        var seen: Set<String> = []
        var matches: [TimeEntry] = []
        let candidates = timeEntries
            .filter { $0.endDate != nil && !$0.entryDescription.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { $0.startDate > $1.startDate }
        for entry in candidates {
            let desc = entry.entryDescription.lowercased()
            let projName = entry.projectId.flatMap { project(for: $0)?.name.lowercased() } ?? ""
            guard desc.contains(trimmed) || projName.contains(trimmed) else { continue }
            let key = "\(entry.entryDescription)|\(entry.projectId?.uuidString ?? "")|\(entry.taskId?.uuidString ?? "")|\(entry.tagIds.map(\.uuidString).sorted().joined(separator: ","))|\(entry.isBillable)"
            if seen.insert(key).inserted {
                matches.append(entry)
                if matches.count >= limit { break }
            }
        }
        return matches
    }

    // MARK: - Utilities

    public func project(for id: UUID) -> Project? {
        projects.first { $0.id == id }
    }

    public func task(for id: UUID) -> Task? {
        tasks.first { $0.id == id }
    }

    public func client(for id: UUID) -> Client? {
        clients.first { $0.id == id }
    }

    // MARK: - Goal Streaks & Celebration

    /// Reconciles persisted `goalPeriodRecords` for all goals (fills gaps across downtime,
    /// recalculates edited/deleted entry totals using historical snapshots, and deduplicates).
    public func reconcileGoalPeriodRecords(
        now: Date? = nil,
        calendar: Calendar? = nil,
        recalculateClosedRecords: Bool = false,
        recalculateDates: [Date] = [],
        saveAfter: Bool = true
    ) {
        let evalNow = now ?? nowProvider()
        let evalCalendar = calendar ?? defaultCalendar
        let reconciled = GoalStreakManager.reconcileAllRecords(
            goals: goals,
            existingRecords: goalPeriodRecords,
            entries: timeEntries,
            projects: projects,
            recalculateClosedRecords: recalculateClosedRecords,
            recalculateDates: recalculateDates,
            firstWeekday: preferredFirstWeekday,
            now: evalNow,
            calendar: evalCalendar
        )
        if reconciled != goalPeriodRecords {
            self.goalPeriodRecords = reconciled
            if saveAfter {
                save()
            }
        }
    }

    /// Returns stored historical period records for a specific goal, ordered chronologically.
    public func storedPeriodRecords(for goalId: UUID) -> [GoalPeriodRecord] {
        goalPeriodRecords
            .filter { $0.goalId == goalId }
            .sorted { $0.periodStart < $1.periodStart }
    }

    /// Computes live streak statistics for a goal combining persisted history and optional active timer duration.
    public func streakInfo(
        for goal: Goal,
        now: Date = Date(),
        calendar: Calendar? = nil,
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0
    ) -> GoalStreakManager.StreakInfo {
        GoalStreakManager.streakInfo(
            for: goal,
            existingRecords: goalPeriodRecords,
            entries: timeEntries,
            projects: projects,
            activeEntry: activeEntry,
            activeDuration: activeDuration,
            firstWeekday: preferredFirstWeekday,
            now: now,
            calendar: calendar ?? defaultCalendar
        )
    }

    /// Returns chronological period history for a goal (statistics timeline & visualization).
    public func recentPeriodHistory(
        for goal: Goal,
        limit: Int = 30,
        now: Date = Date(),
        calendar: Calendar? = nil,
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0
    ) -> [GoalPeriodRecord] {
        GoalStreakManager.recentPeriodHistory(
            for: goal,
            existingRecords: goalPeriodRecords,
            entries: timeEntries,
            projects: projects,
            activeEntry: activeEntry,
            activeDuration: activeDuration,
            limit: limit,
            firstWeekday: preferredFirstWeekday,
            now: now,
            calendar: calendar ?? defaultCalendar
        )
    }

    /// Computes a read-only day-by-day multi-series investment snapshot for `goal` (Goals Statistics analytics).
    public func investmentSnapshot(
        for goal: Goal,
        range: GoalInvestmentRange = .last7Days,
        selectedSeriesIds: Set<String>? = nil,
        activeEntry: TimeEntry? = nil,
        activeDuration: TimeInterval = 0,
        includeLiveTimer: Bool = false,
        now: Date? = nil,
        calendar: Calendar? = nil
    ) -> GoalInvestmentSnapshot {
        GoalInvestmentCalculator.buildSnapshot(
            for: goal,
            range: range,
            selectedSeriesIds: selectedSeriesIds,
            entries: timeEntries,
            projects: projects,
            activeEntry: activeEntry,
            activeDuration: activeDuration,
            includeLiveTimer: includeLiveTimer,
            calendar: calendar ?? defaultCalendar,
            now: now ?? nowProvider()
        )
    }

    /// Checks whether a goal period completion should celebrate (first time reaching `.atLeast` target in period)
    /// and persists the period key so celebrations never repeat after updates or restarts.
    @discardableResult
    public func checkAndMarkCelebration(
        for goal: Goal,
        currentPeriodDuration: TimeInterval,
        celebrationsEnabled: Bool? = nil,
        now: Date = Date(),
        calendar: Calendar? = nil
    ) -> Bool {
        let userPrefEnabled: Bool = {
            if let explicit = celebrationsEnabled { return explicit }
            if isInMemory { return true }
            if UserDefaults.standard.object(forKey: "goalCelebrationsEnabled") == nil { return true }
            return UserDefaults.standard.bool(forKey: "goalCelebrationsEnabled")
        }()

        let result = GoalStreakManager.shouldCelebrate(
            for: goal,
            currentPeriodDuration: currentPeriodDuration,
            celebratedPeriodKeys: celebratedPeriodKeys,
            celebrationsEnabled: userPrefEnabled,
            firstWeekday: preferredFirstWeekday,
            now: now,
            calendar: calendar ?? defaultCalendar
        )
        if result.shouldCelebrate {
            celebratedPeriodKeys.insert(result.periodKey)
            save()
            return true
        }
        return false
    }

    /// Resets celebration tracking (useful for testing).
    public func resetCelebrations() {
        celebratedPeriodKeys.removeAll()
        save()
    }

    // MARK: - Safe Backup & Reset

    @discardableResult
    public func backupStore() -> URL? {
        guard !isInMemory, let fileURL = fileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        let fileManager = FileManager.default
        let appDir = fileURL.deletingLastPathComponent()
        let backupsDir = appDir.appendingPathComponent("backups", isDirectory: true)
        if !fileManager.fileExists(atPath: backupsDir.path) {
            try? fileManager.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let timestamp = formatter.string(from: Date())
        let backupURL = backupsDir.appendingPathComponent("timestamp_store_backup_\(timestamp).json")
        do {
            if fileManager.fileExists(atPath: backupURL.path) {
                try fileManager.removeItem(at: backupURL)
            }
            try fileManager.copyItem(at: fileURL, to: backupURL)
            print("[PersistenceStore] Successfully created backup at \(backupURL.path)")
            return backupURL
        } catch {
            print("[PersistenceStore] Failed to backup store: \(error)")
            return nil
        }
    }

    @discardableResult
    public func resetToCleanState(createBackup: Bool = true) -> URL? {
        var backupURL: URL? = nil
        if createBackup {
            backupURL = backupStore()
        }
        clients.removeAll()
        projects.removeAll()
        tasks.removeAll()
        tags.removeAll()
        timeEntries.removeAll()
        goals.removeAll()
        goalPeriodRecords.removeAll()
        celebratedPeriodKeys.removeAll()
        activePomodoroSession = nil
        save()
        return backupURL
    }

    public func clearAll() {
        _ = resetToCleanState(createBackup: true)
    }
}
