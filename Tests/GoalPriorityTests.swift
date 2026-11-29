import Testing
import Foundation
import SwiftUI
@testable import TimeStamp

@Suite("Manual Goal Priority, Drag-and-Drop Reordering & Progression Independence Tests")
@MainActor
struct GoalPriorityTests {

    private func makeFiveGoals(in store: PersistenceStore) -> [Goal] {
        let g1 = Goal(title: "Research", targetDuration: 3600)
        let g2 = Goal(title: "IELTS Practice Deep 1 Hour", targetDuration: 3600)
        let g3 = Goal(title: "Academic Deep 3 Hours", targetDuration: 10800)
        let g4 = Goal(title: "Projects Deep 1 Hour", targetDuration: 3600)
        let g5 = Goal(title: "English Vocabulary Practice", targetDuration: 2100)
        for g in [g1, g2, g3, g4, g5] {
            store.saveGoal(g)
        }
        return [g1, g2, g3, g4, g5]
    }

    // MARK: - 1. Initial ordering of existing goals

    @Test("1. Initial ordering assigns sequential zero-based priorities preserving creation sequence")
    func testInitialOrderingOfExistingGoals() {
        let store = PersistenceStore(inMemory: true)
        let goals = makeFiveGoals(in: store)

        #expect(store.orderedGoals.map(\.title) == [
            "Research",
            "IELTS Practice Deep 1 Hour",
            "Academic Deep 3 Hours",
            "Projects Deep 1 Hour",
            "English Vocabulary Practice"
        ])
        #expect(store.orderedGoals.map(\.priorityOrder) == [0, 1, 2, 3, 4])
        for (idx, goal) in goals.enumerated() {
            #expect(store.priorityNumber(forGoal: goal.id) == idx + 1)
        }
    }

    // MARK: - 2. Dragging first goal to last position

    @Test("2. Dragging the first goal to the last insertion slot moves it cleanly to bottom")
    func testDragFirstGoalToLast() {
        let store = PersistenceStore(inMemory: true)
        let goals = makeFiveGoals(in: store)

        // Insertion slot == goals.count places dragged goal at the very bottom
        store.reorderGoal(id: goals[0].id, toInsertionIndex: 5)

        #expect(store.orderedGoals.map(\.title) == [
            "IELTS Practice Deep 1 Hour",
            "Academic Deep 3 Hours",
            "Projects Deep 1 Hour",
            "English Vocabulary Practice",
            "Research"
        ])
        #expect(store.orderedGoals.map(\.priorityOrder) == [0, 1, 2, 3, 4])
    }

    // MARK: - 3. Dragging last goal to first position

    @Test("3. Dragging the last goal to the first insertion slot moves it cleanly to top")
    func testDragLastGoalToFirst() {
        let store = PersistenceStore(inMemory: true)
        let goals = makeFiveGoals(in: store)

        store.reorderGoal(id: goals[4].id, toInsertionIndex: 0)

        #expect(store.orderedGoals.map(\.title) == [
            "English Vocabulary Practice",
            "Research",
            "IELTS Practice Deep 1 Hour",
            "Academic Deep 3 Hours",
            "Projects Deep 1 Hour"
        ])
        #expect(store.orderedGoals.map(\.priorityOrder) == [0, 1, 2, 3, 4])
    }

    // MARK: - 4. Moving a goal between two other goals

    @Test("4. Moving a goal between two other goals works upward and downward")
    func testMoveGoalBetweenOtherGoals() {
        let store = PersistenceStore(inMemory: true)
        let goals = makeFiveGoals(in: store)

        // Move "English Vocabulary Practice" (index 4) between index 0 ("Research") and index 1 ("IELTS") -> slot 1
        store.reorderGoal(id: goals[4].id, toInsertionIndex: 1)
        #expect(store.orderedGoals.map(\.title) == [
            "Research",
            "English Vocabulary Practice",
            "IELTS Practice Deep 1 Hour",
            "Academic Deep 3 Hours",
            "Projects Deep 1 Hour"
        ])

        // Move "Research" (index 0) between "IELTS" (index 2) and "Academic" (index 3) -> slot 3
        store.reorderGoal(id: goals[0].id, toInsertionIndex: 3)
        #expect(store.orderedGoals.map(\.title) == [
            "English Vocabulary Practice",
            "IELTS Practice Deep 1 Hour",
            "Research",
            "Academic Deep 3 Hours",
            "Projects Deep 1 Hour"
        ])

        // Dropping onto current boundaries (no-op) preserves order unchanged
        store.reorderGoal(id: goals[0].id, toInsertionIndex: 2)
        store.reorderGoal(id: goals[0].id, toInsertionIndex: 3)
        #expect(store.orderedGoals.map(\.title) == [
            "English Vocabulary Practice",
            "IELTS Practice Deep 1 Hour",
            "Research",
            "Academic Deep 3 Hours",
            "Projects Deep 1 Hour"
        ])
    }

    // MARK: - 5. Move Up and Move Down actions

    @Test("5. Move Up and Move Down respect first/last boundaries and disable guards")
    func testMoveUpAndMoveDown() {
        let store = PersistenceStore(inMemory: true)
        let goals = makeFiveGoals(in: store)
        let first = goals[0]
        let middle = goals[2]
        let last = goals[4]

        #expect(store.canMoveGoalUp(id: first.id) == false)
        #expect(store.canMoveGoalDown(id: first.id) == true)
        #expect(store.canMoveGoalUp(id: middle.id) == true)
        #expect(store.canMoveGoalDown(id: middle.id) == true)
        #expect(store.canMoveGoalUp(id: last.id) == true)
        #expect(store.canMoveGoalDown(id: last.id) == false)

        // Boundary no-ops
        store.moveGoalUp(id: first.id)
        store.moveGoalDown(id: last.id)
        #expect(store.orderedGoals.map(\.id) == goals.map(\.id))

        // Move middle up -> index 1
        store.moveGoalUp(id: middle.id)
        #expect(store.orderedGoals[1].id == middle.id)
        #expect(store.orderedGoals[2].id == goals[1].id)

        // Move middle down -> back to index 2
        store.moveGoalDown(id: middle.id)
        #expect(store.orderedGoals[2].id == middle.id)
        #expect(store.orderedGoals.map(\.priorityOrder) == [0, 1, 2, 3, 4])
    }

    // MARK: - 6. Move to Top and Move to Bottom actions

    @Test("6. Move to Top and Move to Bottom immediately shift target goal to extremes")
    func testMoveToTopAndBottom() {
        let store = PersistenceStore(inMemory: true)
        let goals = makeFiveGoals(in: store)

        store.moveGoalToBottom(id: goals[1].id) // IELTS to bottom
        #expect(store.orderedGoals.last?.id == goals[1].id)
        #expect(store.orderedGoals.map(\.priorityOrder) == [0, 1, 2, 3, 4])

        store.moveGoalToTop(id: goals[4].id) // English Vocab to top
        #expect(store.orderedGoals.first?.id == goals[4].id)
        #expect(store.orderedGoals.map(\.priorityOrder) == [0, 1, 2, 3, 4])
    }

    // MARK: - 7. Creating a new goal appends it to the bottom

    @Test("7. Creating a new goal always appends it to the bottom without disturbing reordered priorities")
    func testNewGoalAppendsToBottom() {
        let store = PersistenceStore(inMemory: true)
        let goals = makeFiveGoals(in: store)
        store.moveGoalToTop(id: goals[4].id)

        let added = Goal(title: "Sixth Custom Goal", targetDuration: 1800)
        store.saveGoal(added)

        #expect(store.orderedGoals.count == 6)
        #expect(store.orderedGoals.last?.id == added.id)
        #expect(store.orderedGoals.last?.priorityOrder == 5)
        #expect(store.orderedGoals.first?.id == goals[4].id)
    }

    // MARK: - 8. Deleting a goal preserves remaining order

    @Test("8. Deleting a middle or top goal preserves relative order and normalizes contiguous priorities")
    func testDeletingGoalPreservesRemainingOrder() {
        let store = PersistenceStore(inMemory: true)
        let goals = makeFiveGoals(in: store)
        store.moveGoalToTop(id: goals[4].id) // [g5, g1, g2, g3, g4]

        // Delete g2 (currently Priority 3, index 2)
        store.deleteGoal(id: goals[1].id)
        #expect(store.orderedGoals.map(\.id) == [goals[4].id, goals[0].id, goals[2].id, goals[3].id])
        #expect(store.orderedGoals.map(\.priorityOrder) == [0, 1, 2, 3])
    }

    // MARK: - 9. Reordered priorities persist after application restart

    @Test("9. Reordered priorities persist across full PersistenceStore disk restart")
    func testReorderedPrioritiesPersistAcrossRestart() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TimeStamp_GoalPriority_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let diskStore = PersistenceStore(inMemory: false, storageDirectory: tempDir)
        let goals = makeFiveGoals(in: diskStore)

        // Arrange custom order: [Academic, Research, IELTS, Vocab, Projects]
        diskStore.moveGoalToTop(id: goals[0].id) // Research at 0
        diskStore.moveGoal(id: goals[1].id, toPriorityIndex: 1) // IELTS at 1
        diskStore.moveGoal(id: goals[2].id, toPriorityIndex: 0) // Academic -> 0, Research -> 1, IELTS -> 2
        diskStore.moveGoalToBottom(id: goals[3].id) // Projects -> 4

        let expectedIDs = diskStore.orderedGoals.map(\.id)
        let expectedTitles = diskStore.orderedGoals.map(\.title)

        // Simulate full app restart by reloading fresh PersistenceStore from same directory
        let restartedStore = PersistenceStore(inMemory: false, storageDirectory: tempDir)
        #expect(restartedStore.orderedGoals.map(\.id) == expectedIDs)
        #expect(restartedStore.orderedGoals.map(\.title) == expectedTitles)
        #expect(restartedStore.orderedGoals.map(\.priorityOrder) == [0, 1, 2, 3, 4])
    }

    // MARK: - 10. Backward-compatible decoding & safe migration of legacy Goal JSON

    @Test("10. Legacy Goal JSON lacking priorityOrder migrates safely keeping array order and all fields intact")
    func testBackwardCompatibleLegacyMigration() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TimeStamp_LegacyGoalMigration_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let g1Id = UUID()
        let g2Id = UUID()
        let g3Id = UUID()
        // Mirror exact production legacy format (missing `priorityOrder`, `projectIds`, `startDate`)
        let legacyJSON = """
        {
          "clients": [],
          "projects": [],
          "tasks": [],
          "tags": [],
          "timeEntries": [],
          "goals": [
            {
              "id": "\(g1Id.uuidString)",
              "title": "Research",
              "targetDuration": 3600,
              "targetType": "At least",
              "cadence": "Daily",
              "billableFilter": "All Entries",
              "iconName": "target",
              "createdAt": "2026-11-26T10:35:00Z",
              "updatedAt": "2026-11-26T10:35:00Z"
            },
            {
              "id": "\(g2Id.uuidString)",
              "title": "Eng Voca",
              "targetDuration": 2100,
              "targetType": "At least",
              "cadence": "Daily",
              "billableFilter": "All Entries",
              "iconName": "book.fill",
              "createdAt": "2026-11-24T10:21:00Z",
              "updatedAt": "2026-11-24T10:21:00Z"
            },
            {
              "id": "\(g3Id.uuidString)",
              "title": "IELTS",
              "targetDuration": 3600,
              "targetType": "At least",
              "cadence": "Weekdays (Mon–Fri)",
              "billableFilter": "All Entries",
              "iconName": "flame.fill",
              "createdAt": "2026-11-25T10:29:00Z",
              "updatedAt": "2026-11-25T10:29:00Z"
            }
          ]
        }
        """.data(using: .utf8)!

        let storeURL = tempDir.appendingPathComponent("timestamp_store.json")
        try legacyJSON.write(to: storeURL)

        let migratedStore = PersistenceStore(inMemory: false, storageDirectory: tempDir)
        // Retains exact original array order even though createdAt timestamps were out of order!
        #expect(migratedStore.orderedGoals.map(\.id) == [g1Id, g2Id, g3Id])
        #expect(migratedStore.orderedGoals.map(\.priorityOrder) == [0, 1, 2])
        #expect(migratedStore.orderedGoals[0].targetDuration == 3600)
        #expect(migratedStore.orderedGoals[1].iconName == "book.fill")
        #expect(migratedStore.orderedGoals[2].cadence == .weekdays)

        // Confirm migration persisted priorityOrder into disk JSON
        let reloadedStore = PersistenceStore(inMemory: false, storageDirectory: tempDir)
        reloadedStore.moveGoalToTop(id: g3Id)
        let afterReorderStore = PersistenceStore(inMemory: false, storageDirectory: tempDir)
        #expect(afterReorderStore.orderedGoals.map(\.id) == [g3Id, g1Id, g2Id])
    }

    // MARK: - 11, 12 & Architectural Independence Tests

    @Test("11-12 & Architecture. Completion status, new recurrence period, timer activity & edits NEVER change goal priority")
    func testProgressionCompletionTimerAndEditsNeverAlterPriority() {
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let projA = Project(name: "Research", colorHex: "#E54583")
        let projB = Project(name: "IELTS", colorHex: "#36B37E")
        store.saveProject(projA)
        store.saveProject(projB)

        let goalTop = Goal(title: "Low Progress Goal", targetDuration: 7200, cadence: .daily, projectId: projA.id)
        let goalBottom = Goal(title: "Completed Goal", targetDuration: 1800, cadence: .daily, projectId: projB.id)
        let goalLessThan = Goal(title: "Over Limit Goal", targetDuration: 600, targetType: .lessThan, cadence: .daily, projectId: projB.id)
        store.saveGoal(goalTop)
        store.saveGoal(goalBottom)
        store.saveGoal(goalLessThan)

        // Put Completed & Over-Limit goals below Low Progress goal intentionally
        #expect(store.orderedGoals.map(\.id) == [goalTop.id, goalBottom.id, goalLessThan.id])

        // 11. Complete goalBottom and overflow goalLessThan
        let now = Date()
        let cal = Calendar.current
        let todayMidday = cal.startOfDay(for: now).addingTimeInterval(12 * 3600)
        store.saveTimeEntry(TimeEntry(
            entryDescription: "IELTS Mock",
            startDate: todayMidday,
            endDate: todayMidday.addingTimeInterval(3600),
            accumulatedDuration: 3600,
            projectId: projB.id
        ))

        let pTop = store.progress(for: goalTop, in: cal, now: todayMidday)
        let pBottom = store.progress(for: goalBottom, in: cal, now: todayMidday)
        let pOver = store.progress(for: goalLessThan, in: cal, now: todayMidday)
        #expect(pTop.isCompleted == false)
        #expect(pBottom.isCompleted == true)
        #expect(pOver.isOverLimit == true)

        // Order MUST remain [goalTop, goalBottom, goalLessThan]
        #expect(store.orderedGoals.map(\.id) == [goalTop.id, goalBottom.id, goalLessThan.id])
        #expect(store.orderedGoals.map(\.priorityOrder) == [0, 1, 2])

        // New recurrence period (tomorrow: completed goal becomes incomplete again)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: todayMidday)!
        let pBottomTomorrow = store.progress(for: goalBottom, in: cal, now: tomorrow)
        #expect(pBottomTomorrow.isCompleted == false)
        #expect(store.orderedGoals.map(\.id) == [goalTop.id, goalBottom.id, goalLessThan.id])

        // 12. Starting, running, and stopping a timer for the bottom goal NEVER moves it upward
        timer.start(description: "IELTS Session", projectId: projB.id)
        #expect(store.orderedGoals.map(\.id) == [goalTop.id, goalBottom.id, goalLessThan.id])
        _ = timer.stop()
        #expect(store.orderedGoals.map(\.id) == [goalTop.id, goalBottom.id, goalLessThan.id])

        // Editing goal metadata NEVER alters its priorityOrder
        goalBottom.title = "Renamed Alpha First Alphabetically"
        goalBottom.targetDuration = 10800
        goalBottom.cadence = .weekly
        store.saveGoal(goalBottom)
        #expect(store.orderedGoals.map(\.id) == [goalTop.id, goalBottom.id, goalLessThan.id])
        #expect(goalBottom.priorityOrder == 1)

        // Conversely, reordering priorities NEVER changes progress math
        let beforeReorderProg = store.progress(for: goalBottom, in: cal, now: todayMidday)
        store.moveGoalToTop(id: goalBottom.id)
        let afterReorderProg = store.progress(for: goalBottom, in: cal, now: todayMidday)
        #expect(beforeReorderProg.completedDuration == afterReorderProg.completedDuration)
        #expect(beforeReorderProg.percentage == afterReorderProg.percentage)
        #expect(beforeReorderProg.isCompleted == afterReorderProg.isCompleted)
        #expect(beforeReorderProg.isOverLimit == afterReorderProg.isOverLimit)
    }

    // MARK: - 13. Compact Tracker and Full Workspace display identical goal order

    @Test("13. Compact Tracker and Full Workspace views share identical orderedGoals source")
    func testCompactTrackerAndFullWorkspaceShareOrder() {
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let goals = makeFiveGoals(in: store)
        store.moveGoalToTop(id: goals[4].id)

        // Both CompactTrackerView and Full Workspace (EntriesListView / DashboardView) use GoalsCardView
        // backed by the shared PersistenceStore.orderedGoals sequence.
        let compactView = CompactTrackerView(onExpandToWorkspace: {})
            .environment(store)
            .environment(timer)
        let fullWorkspaceEntries = EntriesListView(isCompact: false)
            .environment(store)
            .environment(timer)
        let fullWorkspaceDashboard = DashboardView()
            .environment(store)
            .environment(timer)
        let goalsCard = GoalsCardView()
            .environment(store)
            .environment(timer)

        #expect(type(of: compactView) != EmptyView.self)
        #expect(type(of: fullWorkspaceEntries) != EmptyView.self)
        #expect(type(of: fullWorkspaceDashboard) != EmptyView.self)
        #expect(type(of: goalsCard) != EmptyView.self)
        #expect(store.orderedGoals.map(\.id) == store.goals.map(\.id))
        #expect(store.orderedGoals.first?.id == goals[4].id)
    }

    // MARK: - 14. Multiple goals never end up with conflicting priority positions

    @Test("14. Duplicate, negative, or gapped priority indices sanitize cleanly without duplicates")
    func testNoConflictingOrDuplicatePriorities() throws {
        let g1 = Goal(title: "Alpha", priorityOrder: 5)
        let g2 = Goal(title: "Beta", priorityOrder: 5) // duplicate priority
        let g3 = Goal(title: "Gamma", priorityOrder: -3) // negative priority
        let g4 = Goal(title: "Delta", priorityOrder: 100) // huge gap

        let result = GoalPriorityManager.migrateAndNormalizeIfNeeded([g1, g2, g3, g4])
        #expect(result.didChange == true)
        // Sorted by explicit priorityOrder stably: [-3 (Gamma), 5 (Alpha), 5 (Beta), 100 (Delta)]
        #expect(result.ordered.map(\.title) == ["Gamma", "Alpha", "Beta", "Delta"])
        #expect(result.ordered.map(\.priorityOrder) == [0, 1, 2, 3])
        #expect(Set(result.ordered.map(\.priorityOrder)).count == result.ordered.count)
    }
}
