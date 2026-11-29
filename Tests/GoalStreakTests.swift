import Testing
import Foundation
import SwiftUI
@testable import TimeStamp

@Suite("Goal Streaks, Consistency History, Celebrations & Architectural Separation Tests")
@MainActor
struct GoalStreakTests {

    // MARK: - Deterministic Calendar Helpers

    private func makeCalendar(identifier: String = "America/New_York", firstWeekday: Int = 2) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: identifier) ?? .current
        cal.firstWeekday = firstWeekday
        return cal
    }

    private func date(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 12,
        minute: Int = 0,
        calendar: Calendar
    ) -> Date {
        var comps = DateComponents()
        comps.timeZone = calendar.timeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps)!
    }

    private func addEntry(
        in store: PersistenceStore,
        start: Date,
        durationSeconds: TimeInterval,
        project: Project? = nil,
        taskId: UUID? = nil,
        tagIds: [UUID] = [],
        isBillable: Bool = false,
        description: String = "Tracked Session"
    ) -> TimeEntry {
        let entry = TimeEntry(
            entryDescription: description,
            startDate: start,
            endDate: start.addingTimeInterval(durationSeconds),
            accumulatedDuration: durationSeconds,
            projectId: project?.id,
            taskId: taskId,
            tagIds: tagIds,
            isBillable: isBillable
        )
        store.saveTimeEntry(entry)
        return entry
    }

    // MARK: - 1. First successful daily period

    @Test("1. First successful daily period yields streak 1 and preserves zero misses")
    func testFirstSuccessfulDailyPeriod() {
        let cal = makeCalendar()
        let day1 = date(year: 2026, month: 11, day: 10, hour: 12, calendar: cal)
        let simNow = day1.addingTimeInterval(3600)
        let store = PersistenceStore(inMemory: true, nowProvider: { simNow })
        let proj = Project(name: "Research", colorHex: "#E54583")
        store.saveProject(proj)

        let goal = Goal(title: "Research", targetDuration: 3600, cadence: .daily, projectId: proj.id, startDate: day1, createdAt: day1)
        store.saveGoal(goal, now: simNow, calendar: cal)
        _ = addEntry(in: store, start: day1.addingTimeInterval(-7200), durationSeconds: 3600, project: proj)

        let info = store.streakInfo(for: goal, now: simNow, calendar: cal)
        #expect(info.currentStreak == 1)
        #expect(info.bestStreak == 1)
        #expect(info.totalSuccessful == 1)
        #expect(info.totalMissed == 0)
        #expect(info.successRate == 1.0)
        #expect(info.currentPeriodOutcome == .success)
    }

    // MARK: - 2. Two consecutive successful daily periods

    @Test("2. Two consecutive successful daily periods increment streak to 2")
    func testTwoConsecutiveSuccessfulDailyPeriods() {
        let cal = makeCalendar()
        let day1 = date(year: 2026, month: 11, day: 10, hour: 10, calendar: cal)
        let day2 = date(year: 2026, month: 11, day: 11, hour: 10, calendar: cal)
        let evalNow = date(year: 2026, month: 11, day: 11, hour: 15, calendar: cal)
        let store = PersistenceStore(inMemory: true, nowProvider: { evalNow })

        let goal = Goal(title: "Daily Deep Work", targetDuration: 3600, cadence: .daily, startDate: day1, createdAt: day1)
        store.saveGoal(goal, now: day1, calendar: cal)
        _ = addEntry(in: store, start: day1, durationSeconds: 3600)
        _ = addEntry(in: store, start: day2, durationSeconds: 4200)

        let info = store.streakInfo(for: goal, now: evalNow, calendar: cal)
        #expect(info.currentStreak == 2)
        #expect(info.bestStreak == 2)
        #expect(info.totalSuccessful == 2)
        #expect(info.totalMissed == 0)
        #expect(info.successRate == 1.0)
    }

    // MARK: - 3. Five consecutive successful daily periods

    @Test("3. Five consecutive successful daily periods compute streak 5 and full success rate")
    func testFiveConsecutiveSuccessfulDailyPeriods() {
        let cal = makeCalendar()
        let start = date(year: 2026, month: 11, day: 1, hour: 10, calendar: cal)
        let evalNow = cal.date(byAdding: .day, value: 4, to: start)!.addingTimeInterval(3600)
        let store = PersistenceStore(inMemory: true, nowProvider: { evalNow })
        let goal = Goal(title: "5 Day Sprint", targetDuration: 1800, cadence: .daily, startDate: start, createdAt: start)
        store.saveGoal(goal, now: start, calendar: cal)

        for offset in 0..<5 {
            let d = cal.date(byAdding: .day, value: offset, to: start)!
            _ = addEntry(in: store, start: d, durationSeconds: 2000)
        }

        let info = store.streakInfo(for: goal, now: evalNow, calendar: cal)
        #expect(info.currentStreak == 5)
        #expect(info.bestStreak == 5)
        #expect(info.totalSuccessful == 5)
        #expect(info.totalCompletedPeriods == 5)
        #expect(info.totalMissed == 0)
        #expect(info.successRate == 1.0)
    }

    // MARK: - 4 & 5. Missing one daily period resets streak & best streak remains preserved

    @Test("4-5. Missing one daily period resets current streak while preserving best streak")
    func testMissedDailyPeriodResetsStreakPreservingBest() {
        let cal = makeCalendar()
        let day1 = date(year: 2026, month: 11, day: 1, hour: 10, calendar: cal)
        let day6Morning = date(year: 2026, month: 11, day: 6, hour: 9, calendar: cal)
        let day7Evening = date(year: 2026, month: 11, day: 7, hour: 18, calendar: cal)
        var simNow = day6Morning
        let store = PersistenceStore(inMemory: true, nowProvider: { simNow })

        let goal = Goal(title: "Study", targetDuration: 3600, cadence: .daily, startDate: day1, createdAt: day1)
        store.saveGoal(goal, now: day1, calendar: cal)

        // Days 1..4 successful (streak = 4)
        for offset in 0..<4 {
            _ = addEntry(in: store, start: cal.date(byAdding: .day, value: offset, to: day1)!, durationSeconds: 3600)
        }
        // Day 5 missed (only 15m logged)
        _ = addEntry(in: store, start: cal.date(byAdding: .day, value: 4, to: day1)!, durationSeconds: 900)

        let infoAfterReset = store.streakInfo(for: goal, now: day6Morning, calendar: cal)
        #expect(infoAfterReset.currentStreak == 0)
        #expect(infoAfterReset.bestStreak == 4)
        #expect(infoAfterReset.lastFailedPeriod != nil)
        #expect(infoAfterReset.lastSuccessfulPeriod != nil)

        // Day 6 & Day 7 successful (new streak = 2, best stays 4)
        simNow = day7Evening
        _ = addEntry(in: store, start: cal.date(byAdding: .day, value: 5, to: day1)!, durationSeconds: 3600)
        _ = addEntry(in: store, start: cal.date(byAdding: .day, value: 6, to: day1)!, durationSeconds: 3600)

        let infoRebuilt = store.streakInfo(for: goal, now: day7Evening, calendar: cal)
        #expect(infoRebuilt.currentStreak == 2)
        #expect(infoRebuilt.bestStreak == 4)
        #expect(infoRebuilt.totalSuccessful == 6)
        #expect(infoRebuilt.totalMissed == 1)
        #expect(abs(infoRebuilt.successRate - (6.0 / 7.0)) < 0.001)
    }

    // MARK: - 6. Weekday streak skips weekends correctly

    @Test("6. Weekday streak skips Saturday & Sunday cleanly without breaking chain")
    func testWeekdayStreakSkipsWeekends() {
        let cal = makeCalendar()
        // Nov 12 2026 = Thursday, Nov 13 = Friday, Nov 14 = Sat, Nov 15 = Sun, Nov 16 = Monday
        let thursday = date(year: 2026, month: 11, day: 12, hour: 10, calendar: cal)
        let friday = date(year: 2026, month: 11, day: 13, hour: 10, calendar: cal)
        let saturday = date(year: 2026, month: 11, day: 14, hour: 15, calendar: cal)
        let monday = date(year: 2026, month: 11, day: 16, hour: 10, calendar: cal)
        let wednesday = date(year: 2026, month: 11, day: 18, hour: 9, calendar: cal)

        var simNow = saturday
        let store = PersistenceStore(inMemory: true, nowProvider: { simNow })
        let goal = Goal(title: "Weekday Focus", targetDuration: 3600, cadence: .weekdays, startDate: thursday, createdAt: thursday)
        store.saveGoal(goal, now: thursday, calendar: cal)

        _ = addEntry(in: store, start: thursday, durationSeconds: 3600)
        _ = addEntry(in: store, start: friday, durationSeconds: 3600)

        let satInfo = store.streakInfo(for: goal, now: saturday, calendar: cal)
        #expect(satInfo.currentStreak == 2)
        #expect(satInfo.totalMissed == 0)
        #expect(satInfo.currentPeriodOutcome == .notApplicable)

        simNow = date(year: 2026, month: 11, day: 16, hour: 18, calendar: cal)
        _ = addEntry(in: store, start: monday, durationSeconds: 3600)
        let monInfo = store.streakInfo(for: goal, now: simNow, calendar: cal)
        #expect(monInfo.currentStreak == 3)
        #expect(monInfo.totalMissed == 0)

        simNow = wednesday
        let wedInfo = store.streakInfo(for: goal, now: wednesday, calendar: cal)
        #expect(wedInfo.currentStreak == 0)
        #expect(wedInfo.bestStreak == 3)
        #expect(wedInfo.totalMissed == 1)
    }

    // MARK: - 7 & 8. Weekly streak across consecutive weeks & different week-start days

    @Test("7-8. Weekly streak works across consecutive weeks and honors Monday vs Sunday vs Saturday week starts")
    func testWeeklyStreakAndConfiguredWeekStartDays() {
        let calMon = makeCalendar(firstWeekday: 2)
        let monW1 = date(year: 2026, month: 11, day: 2, hour: 10, calendar: calMon)
        let thuW1 = date(year: 2026, month: 11, day: 5, hour: 10, calendar: calMon)
        let tueW2 = date(year: 2026, month: 11, day: 10, hour: 10, calendar: calMon)
        let satW2 = date(year: 2026, month: 11, day: 14, hour: 10, calendar: calMon)
        let monW3 = date(year: 2026, month: 11, day: 16, hour: 9, calendar: calMon)

        let storeMon = PersistenceStore(inMemory: true, firstWeekday: 2, calendar: calMon, nowProvider: { monW3 })
        let weeklyGoal = Goal(title: "Weekly Sprint", targetDuration: 7200, cadence: .weekly, startDate: monW1, createdAt: monW1)
        storeMon.saveGoal(weeklyGoal, now: monW1, calendar: calMon)

        _ = addEntry(in: storeMon, start: monW1, durationSeconds: 3600)
        _ = addEntry(in: storeMon, start: thuW1, durationSeconds: 3600)
        _ = addEntry(in: storeMon, start: tueW2, durationSeconds: 3600)
        _ = addEntry(in: storeMon, start: satW2, durationSeconds: 3600)

        let infoMon = storeMon.streakInfo(for: weeklyGoal, now: monW3, calendar: calMon)
        #expect(infoMon.currentStreak == 2)
        #expect(infoMon.bestStreak == 2)
        #expect(infoMon.currentPeriodOutcome == .inProgress)

        let calSun = makeCalendar(firstWeekday: 1)
        let sunWeek1Start = date(year: 2026, month: 11, day: 1, hour: 10, calendar: calSun)
        let sunEvalNow = date(year: 2026, month: 11, day: 15, hour: 10, calendar: calSun)
        let storeSun = PersistenceStore(inMemory: true, firstWeekday: 1, calendar: calSun, nowProvider: { sunEvalNow })
        let sunGoal = Goal(title: "Sunday Start Weekly", targetDuration: 7200, cadence: .weekly, startDate: sunWeek1Start, createdAt: sunWeek1Start)
        storeSun.saveGoal(sunGoal, now: sunWeek1Start, calendar: calSun)

        let satNov7 = date(year: 2026, month: 11, day: 7, hour: 14, calendar: calSun)
        let sunNov8 = date(year: 2026, month: 11, day: 8, hour: 14, calendar: calSun)
        _ = addEntry(in: storeSun, start: satNov7, durationSeconds: 3600)
        _ = addEntry(in: storeSun, start: sunNov8, durationSeconds: 3600)

        let infoSun = storeSun.streakInfo(for: sunGoal, now: sunEvalNow, calendar: calSun)
        #expect(infoSun.totalSuccessful == 0)
        #expect(infoSun.totalMissed == 2)

        let monNov9 = date(year: 2026, month: 11, day: 9, hour: 10, calendar: calMon)
        let storeMonCheck = PersistenceStore(inMemory: true, firstWeekday: 2, calendar: calMon, nowProvider: { monNov9 })
        let monStart = date(year: 2026, month: 11, day: 2, hour: 0, calendar: calMon)
        let monGoalCheck = Goal(title: "Monday Start Check", targetDuration: 7200, cadence: .weekly, startDate: monStart, createdAt: monStart)
        storeMonCheck.saveGoal(monGoalCheck, now: monStart, calendar: calMon)
        _ = addEntry(in: storeMonCheck, start: satNov7, durationSeconds: 3600)
        _ = addEntry(in: storeMonCheck, start: sunNov8, durationSeconds: 3600)

        let infoMonCheck = storeMonCheck.streakInfo(for: monGoalCheck, now: monNov9, calendar: calMon)
        #expect(infoMonCheck.currentStreak == 1)
        #expect(infoMonCheck.totalSuccessful == 1)

        let calSat = makeCalendar(firstWeekday: 7)
        let satBoundary = GoalStreakManager.periodInterval(containing: sunNov8, cadence: .weekly, firstWeekday: 7, calendar: calSat)
        #expect(calSat.component(.weekday, from: satBoundary.start) == 7)
    }

    // MARK: - 9, 10, 11. At least & Less than goals evaluation + premature protection

    @Test("9-11. At least vs Less than evaluation respects boundary conditions and never succeeds prematurely mid-period")
    func testAtLeastAndLessThanEvaluationRules() {
        let cal = makeCalendar()
        let day1 = date(year: 2026, month: 11, day: 10, hour: 10, calendar: cal)
        let day1Afternoon = date(year: 2026, month: 11, day: 10, hour: 16, calendar: cal)
        let day2Morning = date(year: 2026, month: 11, day: 11, hour: 9, calendar: cal)
        let day2 = date(year: 2026, month: 11, day: 11, hour: 10, calendar: cal)
        let day2Afternoon = date(year: 2026, month: 11, day: 11, hour: 15, calendar: cal)

        var simNow = day1Afternoon
        let store = PersistenceStore(inMemory: true, nowProvider: { simNow })

        let atLeastGoal = Goal(title: "Study", targetDuration: 3600, targetType: .atLeast, cadence: .daily, startDate: day1, createdAt: day1)
        let lessThanGoal = Goal(title: "Meetings Limit", targetDuration: 3600, targetType: .lessThan, cadence: .daily, startDate: day1, createdAt: day1)
        store.saveGoal(atLeastGoal, now: day1Afternoon, calendar: cal)
        store.saveGoal(lessThanGoal, now: day1Afternoon, calendar: cal)

        _ = addEntry(in: store, start: day1, durationSeconds: 3600)

        let atLeastMid = store.streakInfo(for: atLeastGoal, now: day1Afternoon, calendar: cal)
        let lessThanMid = store.streakInfo(for: lessThanGoal, now: day1Afternoon, calendar: cal)
        #expect(atLeastMid.currentPeriodOutcome == .success)
        #expect(atLeastMid.currentStreak == 1)
        #expect(lessThanMid.currentPeriodOutcome == .inProgress)
        #expect(lessThanMid.currentStreak == 0)

        simNow = day2Morning
        let lessThanAfterClose = store.streakInfo(for: lessThanGoal, now: day2Morning, calendar: cal)
        #expect(lessThanAfterClose.currentStreak == 1)
        #expect(lessThanAfterClose.currentPeriodOutcome == .inProgress)

        simNow = day2Afternoon
        _ = addEntry(in: store, start: day2, durationSeconds: 3601)
        let lessThanOver = store.streakInfo(for: lessThanGoal, now: day2Afternoon, calendar: cal)
        #expect(lessThanOver.currentPeriodOutcome == .overLimit)
        #expect(lessThanOver.currentStreak == 0)
        #expect(lessThanOver.bestStreak == 1)
        #expect(lessThanOver.totalMissed == 1)
    }

    // MARK: - 12. Incomplete current period never prematurely resets streak

    @Test("12. Incomplete current period keeps prior streak intact until period closes")
    func testIncompleteCurrentPeriodDoesNotResetStreakPrematurely() {
        let cal = makeCalendar()
        let day1 = date(year: 2026, month: 11, day: 10, hour: 10, calendar: cal)
        let day2 = date(year: 2026, month: 11, day: 11, hour: 10, calendar: cal)
        let day3JustStarted = date(year: 2026, month: 11, day: 12, hour: 0, minute: 1, calendar: cal)
        let store = PersistenceStore(inMemory: true, nowProvider: { day3JustStarted })

        let goal = Goal(title: "Coding", targetDuration: 3600, targetType: .atLeast, cadence: .daily, startDate: day1, createdAt: day1)
        store.saveGoal(goal, now: day1, calendar: cal)
        _ = addEntry(in: store, start: day1, durationSeconds: 3600)
        _ = addEntry(in: store, start: day2, durationSeconds: 3600)

        let info = store.streakInfo(for: goal, now: day3JustStarted, calendar: cal)
        #expect(info.currentStreak == 2)
        #expect(info.totalMissed == 0)
        #expect(info.currentPeriodOutcome == .inProgress)
    }

    // MARK: - 13. Newly created goal history

    @Test("13. Newly created goal ignores periods before creation and handles mid-week start cleanly")
    func testNewlyCreatedGoalHistory() {
        let cal = makeCalendar()
        let oldDay = date(year: 2026, month: 10, day: 15, hour: 10, calendar: cal)
        let creationDay = date(year: 2026, month: 11, day: 18, hour: 14, calendar: cal) // Wednesday
        let store = PersistenceStore(inMemory: true, nowProvider: { creationDay })
        let proj = Project(name: "Research", colorHex: "#0A84FF")
        store.saveProject(proj)

        _ = addEntry(in: store, start: oldDay, durationSeconds: 7200, project: proj)

        let freshDailyGoal = Goal(title: "New Daily Goal", targetDuration: 3600, cadence: .daily, projectId: proj.id, createdAt: creationDay)
        store.saveGoal(freshDailyGoal, now: creationDay, calendar: cal)

        let infoDaily = store.streakInfo(for: freshDailyGoal, now: creationDay.addingTimeInterval(60), calendar: cal)
        #expect(infoDaily.currentStreak == 0)
        #expect(infoDaily.bestStreak == 0)
        #expect(infoDaily.totalMissed == 0)
        #expect(infoDaily.totalCompletedPeriods == 0)
        #expect(infoDaily.currentPeriodOutcome == .inProgress)

        let midWeekGoal = Goal(title: "Mid-Week Weekly", targetDuration: 7200, cadence: .weekly, projectId: proj.id, createdAt: creationDay)
        store.saveGoal(midWeekGoal, now: creationDay, calendar: cal)
        let historyWeekly = store.recentPeriodHistory(for: midWeekGoal, now: creationDay, calendar: cal)
        #expect(historyWeekly.count == 1)
        #expect(historyWeekly.first?.outcome == .inProgress)
    }

    // MARK: - 14 & 15. Goal end-date behavior & Archived goal history

    @Test("14-15. Goal endDate and Archiving preserve completed streak history without post-cutoff misses")
    func testGoalEndDateAndArchivedHistoryPreservation() {
        let cal = makeCalendar()
        let nov1 = date(year: 2026, month: 11, day: 1, hour: 10, calendar: cal)
        let nov2 = date(year: 2026, month: 11, day: 2, hour: 10, calendar: cal)
        let nov3 = date(year: 2026, month: 11, day: 3, hour: 10, calendar: cal)
        let nov3ArchiveTime = date(year: 2026, month: 11, day: 3, hour: 12, calendar: cal)
        let nov10 = date(year: 2026, month: 11, day: 10, hour: 15, calendar: cal)

        var simNow = nov3ArchiveTime
        let store = PersistenceStore(inMemory: true, nowProvider: { simNow })

        let boundedGoal = Goal(title: "Short Sprint", targetDuration: 3600, cadence: .daily, startDate: nov1, endDate: nov3, createdAt: nov1)
        store.saveGoal(boundedGoal, now: nov3ArchiveTime, calendar: cal)
        _ = addEntry(in: store, start: nov1, durationSeconds: 3600)
        _ = addEntry(in: store, start: nov2, durationSeconds: 3600)
        _ = addEntry(in: store, start: nov3, durationSeconds: 3600)

        simNow = nov10
        let infoPastEnd = store.streakInfo(for: boundedGoal, now: nov10, calendar: cal)
        #expect(infoPastEnd.currentStreak == 3)
        #expect(infoPastEnd.bestStreak == 3)
        #expect(infoPastEnd.totalMissed == 0)
        #expect(infoPastEnd.currentPeriodOutcome == .notApplicable)

        simNow = nov3ArchiveTime
        let archProj = Project(name: "Habit Only", colorHex: "#30D158")
        store.saveProject(archProj)
        let archivableGoal = Goal(title: "Archivable Habit", targetDuration: 3600, cadence: .daily, projectId: archProj.id, startDate: nov1, createdAt: nov1)
        store.saveGoal(archivableGoal, now: nov3ArchiveTime, calendar: cal)
        _ = addEntry(in: store, start: nov1, durationSeconds: 3600, project: archProj)
        _ = addEntry(in: store, start: nov2, durationSeconds: 3600, project: archProj)
        store.reconcileGoalPeriodRecords(now: nov3ArchiveTime, calendar: cal)
        store.archiveGoal(id: archivableGoal.id, at: nov3ArchiveTime, calendar: cal)

        #expect(store.orderedGoals.contains(where: { $0.id == archivableGoal.id }) == false)
        #expect(store.archivedGoals.contains(where: { $0.id == archivableGoal.id }) == true)
        #expect(store.timeEntries.count == 5)

        simNow = nov10
        let archivedInfo = store.streakInfo(for: archivableGoal, now: nov10, calendar: cal)
        #expect(archivedInfo.currentStreak == 2)
        #expect(archivedInfo.bestStreak == 2)
        #expect(archivedInfo.totalMissed == 0)
        #expect(archivedInfo.currentPeriodOutcome == .notApplicable)

        store.deleteGoal(id: boundedGoal.id)
        #expect(store.timeEntries.count == 5)
    }

    // MARK: - 16. Application restart, persistent storage & downtime reconciliation

    @Test("16. Persistent GoalPeriodRecord history and streaks survive full disk restart and downtime recovery")
    func testAppRestartPersistenceAndDowntimeReconciliation() {
        let cal = makeCalendar()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TimeStamp_StreakRestart_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let day1 = date(year: 2026, month: 11, day: 1, hour: 10, calendar: cal)
        let day2 = date(year: 2026, month: 11, day: 2, hour: 10, calendar: cal)
        let day3 = date(year: 2026, month: 11, day: 3, hour: 10, calendar: cal)
        let day4Morning = date(year: 2026, month: 11, day: 4, hour: 8, calendar: cal)
        let day5 = date(year: 2026, month: 11, day: 5, hour: 15, calendar: cal)

        let diskStore = PersistenceStore(inMemory: false, storageDirectory: tempDir, nowProvider: { day4Morning })
        let goal = Goal(title: "Persisted Streak", targetDuration: 3600, cadence: .daily, startDate: day1, createdAt: day1)
        diskStore.saveGoal(goal, now: day4Morning, calendar: cal)
        _ = addEntry(in: diskStore, start: day1, durationSeconds: 3600)
        _ = addEntry(in: diskStore, start: day2, durationSeconds: 3600)
        _ = addEntry(in: diskStore, start: day3, durationSeconds: 3600)
        diskStore.reconcileGoalPeriodRecords(now: day4Morning, calendar: cal)

        let restartedDay4 = PersistenceStore(inMemory: false, storageDirectory: tempDir, nowProvider: { day4Morning })
        let reloadedGoal = restartedDay4.goal(for: goal.id)!
        #expect(restartedDay4.storedPeriodRecords(for: goal.id).count == 4)

        let infoAfterRestart = restartedDay4.streakInfo(for: reloadedGoal, now: day4Morning, calendar: cal)
        #expect(infoAfterRestart.currentStreak == 3)
        #expect(infoAfterRestart.bestStreak == 3)

        restartedDay4.nowProvider = { day5 }
        restartedDay4.reconcileGoalPeriodRecords(now: day5, calendar: cal)
        let reconciledAfterDowntime = restartedDay4.storedPeriodRecords(for: goal.id)
        #expect(reconciledAfterDowntime.count == 5)

        let infoAfterDowntime = restartedDay4.streakInfo(for: reloadedGoal, now: day5, calendar: cal)
        #expect(infoAfterDowntime.currentStreak == 0)
        #expect(infoAfterDowntime.bestStreak == 3)
        #expect(infoAfterDowntime.totalMissed == 1)
    }

    // MARK: - 17 & 18. Edited & Deleted entries recalculate outcomes + Historical config preservation

    @Test("17-18. Editing or deleting past entries recalculates period outcomes while preserving historical goal target configs")
    func testEditedAndDeletedEntriesRecalculateWithHistoricalConfigPreservation() {
        let cal = makeCalendar()
        let day1 = date(year: 2026, month: 11, day: 1, hour: 10, calendar: cal)
        let day2 = date(year: 2026, month: 11, day: 2, hour: 10, calendar: cal)
        let day3 = date(year: 2026, month: 11, day: 3, hour: 12, calendar: cal)
        let store = PersistenceStore(inMemory: true, nowProvider: { day3 })

        let goal = Goal(title: "Flexible Study", targetDuration: 3600, cadence: .daily, startDate: day1, createdAt: day1)
        store.saveGoal(goal, now: day3, calendar: cal)
        let e1 = addEntry(in: store, start: day1, durationSeconds: 3600)
        let e2 = addEntry(in: store, start: day2, durationSeconds: 5400)

        store.reconcileGoalPeriodRecords(now: day3, calendar: cal)
        #expect(store.streakInfo(for: goal, now: day3, calendar: cal).currentStreak == 2)

        goal.targetDuration = 7200
        store.saveGoal(goal, now: day3, calendar: cal)
        #expect(goal.configVersion == 2)

        let historyAfterGoalEdit = store.storedPeriodRecords(for: goal.id)
        let recDay1 = historyAfterGoalEdit.first { $0.periodKey.hasSuffix("2026-11-01") }
        let recDay2 = historyAfterGoalEdit.first { $0.periodKey.hasSuffix("2026-11-02") }
        #expect(recDay1?.targetDuration == 3600)
        #expect(recDay1?.goalConfigVersion == 1)
        #expect(recDay1?.outcome == .success)
        #expect(recDay2?.targetDuration == 3600)
        #expect(recDay2?.outcome == .success)
        #expect(store.streakInfo(for: goal, now: day3, calendar: cal).currentStreak == 2)

        e2.accumulatedDuration = 1800
        e2.endDate = e2.startDate.addingTimeInterval(1800)
        store.saveTimeEntry(e2)
        store.reconcileGoalPeriodRecords(now: day3, calendar: cal)
        let afterEditInfo = store.streakInfo(for: goal, now: day3, calendar: cal)
        #expect(afterEditInfo.currentStreak == 0)
        #expect(afterEditInfo.bestStreak == 1)
        #expect(afterEditInfo.totalMissed == 1)

        store.deleteTimeEntry(id: e1.id)
        store.reconcileGoalPeriodRecords(now: day3, calendar: cal)
        let afterDeleteInfo = store.streakInfo(for: goal, now: day3, calendar: cal)
        #expect(afterDeleteInfo.totalSuccessful == 0)
        #expect(afterDeleteInfo.totalMissed == 2)

        _ = store.undoLastDelete()
        store.reconcileGoalPeriodRecords(now: day3, calendar: cal)
        #expect(store.streakInfo(for: goal, now: day3, calendar: cal).totalSuccessful == 1)
    }

    // MARK: - 19. Active timer does not double-count duration

    @Test("19. Active timer contributes cleanly to live streak evaluation without double-counting upon stop")
    func testActiveTimerNoDoubleCounting() {
        let cal = Calendar.current
        let todayMidday = cal.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let proj = Project(name: "Deep Work", colorHex: "#36B37E")
        store.saveProject(proj)

        let goal = Goal(title: "Focus 1h", targetDuration: 3600, cadence: .daily, projectId: proj.id, startDate: todayMidday, createdAt: todayMidday)
        store.saveGoal(goal)

        _ = addEntry(in: store, start: todayMidday, durationSeconds: 2400, project: proj)

        timer.start(description: "Focus 1h", projectId: proj.id)
        timer.activeEntry?.startDate = todayMidday.addingTimeInterval(2500)

        let liveInfo = store.streakInfo(
            for: goal,
            now: todayMidday.addingTimeInterval(4000),
            calendar: cal,
            activeEntry: timer.activeEntry,
            activeDuration: 1500
        )
        #expect(liveInfo.currentPeriodRecord?.actualDuration == 3900)
        #expect(liveInfo.currentPeriodOutcome == .success)
        #expect(liveInfo.currentStreak == 1)

        let stopped = timer.stop()
        #expect(stopped != nil)
        let expectedTotal = 2400.0 + (stopped?.effectiveDuration ?? 0)
        let postStopRecord = store.streakInfo(for: goal, now: Date(), calendar: cal).currentPeriodRecord
        #expect(abs((postStopRecord?.actualDuration ?? 0) - expectedTotal) < 1.0)
    }

    // MARK: - 20, 21, 22. Strict Architectural Separation (Priority vs Progress vs Streaks)

    @Test("20-22. Priority ordering, progress calculation, and streak calculation remain strictly independent")
    func testStrictArchitecturalSeparationBetweenPriorityProgressAndStreaks() {
        let cal = makeCalendar()
        let day1 = date(year: 2026, month: 11, day: 10, hour: 10, calendar: cal)
        let day2 = date(year: 2026, month: 11, day: 11, hour: 10, calendar: cal)
        let evalNow = day2.addingTimeInterval(3600)
        let store = PersistenceStore(inMemory: true, nowProvider: { evalNow })

        let projA = Project(name: "Research", colorHex: "#E54583")
        let projB = Project(name: "Vocab", colorHex: "#36B37E")
        store.saveProject(projA)
        store.saveProject(projB)

        let goal1 = Goal(title: "Priority One", targetDuration: 7200, cadence: .daily, projectId: projA.id, startDate: day1, createdAt: day1)
        let goal2 = Goal(title: "Priority Two", targetDuration: 1800, cadence: .daily, projectId: projB.id, startDate: day1, createdAt: day1)
        store.saveGoal(goal1, now: evalNow, calendar: cal)
        store.saveGoal(goal2, now: evalNow, calendar: cal)
        #expect(store.orderedGoals.map(\.id) == [goal1.id, goal2.id])

        _ = addEntry(in: store, start: day1, durationSeconds: 1800, project: projB)
        _ = addEntry(in: store, start: day2, durationSeconds: 1800, project: projB)
        store.reconcileGoalPeriodRecords(now: evalNow, calendar: cal)

        #expect(store.streakInfo(for: goal2, now: evalNow, calendar: cal).currentStreak == 2)
        #expect(store.streakInfo(for: goal1, now: evalNow, calendar: cal).currentStreak == 0)

        #expect(store.orderedGoals.map(\.id) == [goal1.id, goal2.id])
        #expect(store.orderedGoals.map(\.priorityOrder) == [0, 1])

        let preReorderStreak = store.streakInfo(for: goal2, now: evalNow, calendar: cal)
        let preReorderProgress = store.progress(for: goal2, in: cal, now: evalNow)
        store.moveGoalToTop(id: goal2.id)

        #expect(store.orderedGoals.map(\.id) == [goal2.id, goal1.id])
        let postReorderStreak = store.streakInfo(for: goal2, now: evalNow, calendar: cal)
        let postReorderProgress = store.progress(for: goal2, in: cal, now: evalNow)
        #expect(postReorderStreak == preReorderStreak)
        #expect(postReorderProgress.completedDuration == preReorderProgress.completedDuration)
        #expect(postReorderProgress.isCompleted == preReorderProgress.isCompleted)
    }

    // MARK: - 23. Duplicate period prevention

    @Test("23. Repeated reconciliations and duplicate period records deduplicate cleanly by periodKey")
    func testDuplicatePeriodPrevention() {
        let cal = makeCalendar()
        let day1 = date(year: 2026, month: 11, day: 10, hour: 10, calendar: cal)
        let evalNow = day1.addingTimeInterval(3600)
        let store = PersistenceStore(inMemory: true, nowProvider: { evalNow })
        let goal = Goal(title: "No Duplicates", targetDuration: 1800, cadence: .daily, startDate: day1, createdAt: day1)
        store.saveGoal(goal, now: evalNow, calendar: cal)
        _ = addEntry(in: store, start: day1, durationSeconds: 2000)

        let existingDup1 = GoalPeriodRecord(
            goalId: goal.id,
            periodStart: cal.startOfDay(for: day1),
            periodEnd: cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day1))!,
            cadence: .daily,
            targetType: .atLeast,
            targetDuration: 1800,
            actualDuration: 1000,
            outcome: .missed,
            isFinalized: false,
            calendar: cal
        )
        let existingDup2 = GoalPeriodRecord(
            goalId: goal.id,
            periodStart: cal.startOfDay(for: day1),
            periodEnd: cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day1))!,
            cadence: .daily,
            targetType: .atLeast,
            targetDuration: 1800,
            actualDuration: 2000,
            outcome: .success,
            isFinalized: true,
            calendar: cal
        )

        let reconciled = GoalStreakManager.reconcileRecords(
            for: goal,
            existingRecords: [existingDup1, existingDup2],
            entries: store.timeEntries,
            projects: store.projects,
            now: evalNow,
            calendar: cal
        )
        #expect(reconciled.count == 1)
        #expect(reconciled.first?.outcome == .success)

        for _ in 0..<5 {
            store.reconcileGoalPeriodRecords(now: evalNow, calendar: cal)
        }
        #expect(store.storedPeriodRecords(for: goal.id).count == 1)
    }

    // MARK: - 24. Time-zone and daylight-saving boundaries

    @Test("24. Timezone and DST Spring-Forward (23h) / Fall-Back (25h) days maintain exact period boundaries without duplicates or drift")
    func testTimezoneAndDaylightSavingBoundaries() {
        let nyCal = makeCalendar(identifier: "America/New_York", firstWeekday: 2)
        let springForwardEve = date(year: 2026, month: 3, day: 7, hour: 10, calendar: nyCal)
        let springForwardLate = date(year: 2026, month: 3, day: 8, hour: 22, minute: 30, calendar: nyCal)
        let springForwardNext = date(year: 2026, month: 3, day: 9, hour: 10, calendar: nyCal)
        let evalSpring = springForwardNext.addingTimeInterval(7200)

        let springStore = PersistenceStore(inMemory: true, calendar: nyCal, nowProvider: { evalSpring })
        let dstGoal = Goal(title: "DST Resilience", targetDuration: 3600, cadence: .daily, startDate: springForwardEve, createdAt: springForwardEve)
        springStore.saveGoal(dstGoal, now: evalSpring, calendar: nyCal)

        _ = addEntry(in: springStore, start: springForwardEve, durationSeconds: 3600)
        _ = addEntry(in: springStore, start: springForwardLate, durationSeconds: 3600)
        _ = addEntry(in: springStore, start: springForwardNext, durationSeconds: 3600)

        let infoSpring = springStore.streakInfo(for: dstGoal, now: evalSpring, calendar: nyCal)
        #expect(infoSpring.currentStreak == 3)
        #expect(infoSpring.totalMissed == 0)

        let recs = springStore.recentPeriodHistory(for: dstGoal, now: evalSpring, calendar: nyCal)
        #expect(recs.count == 3)
        #expect(recs[1].periodEnd.timeIntervalSince(recs[1].periodStart) == 23 * 3600)

        let fallBack = date(year: 2026, month: 11, day: 1, hour: 10, calendar: nyCal)
        let evalFall = fallBack.addingTimeInterval(7200)
        let fallStore = PersistenceStore(inMemory: true, calendar: nyCal, nowProvider: { evalFall })
        let fallGoal = Goal(title: "DST Fall Back", targetDuration: 3600, cadence: .daily, startDate: fallBack, createdAt: fallBack)
        fallStore.saveGoal(fallGoal, now: evalFall, calendar: nyCal)
        let fallRecs = fallStore.recentPeriodHistory(for: fallGoal, now: evalFall, calendar: nyCal)
        #expect(fallRecs.count == 1)
        #expect(fallRecs[0].periodEnd.timeIntervalSince(fallRecs[0].periodStart) == 25 * 3600)

        let dhakaCal = makeCalendar(identifier: "Asia/Dhaka", firstWeekday: 2)
        let dhakaMidnight = date(year: 2026, month: 11, day: 29, hour: 0, minute: 0, calendar: dhakaCal)
        let localKey = GoalPeriodRecord.makePeriodKey(periodStart: dhakaMidnight, cadence: .daily, calendar: dhakaCal)
        #expect(localKey == "daily_2026-11-29")
    }

    // MARK: - Bonus Integration: Celebration One-Time Rules, Less Than Suppression & Share PNG

    @Test("Celebration triggers once per At Least period, survives restart without repeating, honors prefs, suppresses Less Than, and renders PNG")
    func testCelebrationRulesRestartPersistenceAndSharePNG() {
        let cal = makeCalendar()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TimeStamp_Celebration_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = date(year: 2026, month: 11, day: 29, hour: 14, calendar: cal)
        let diskStore = PersistenceStore(inMemory: false, storageDirectory: tempDir, nowProvider: { now })

        let atLeastGoal = Goal(title: "Deep Focus", targetDuration: 3600, targetType: .atLeast, cadence: .daily, startDate: now, createdAt: now)
        let lessThanGoal = Goal(title: "Admin Cap", targetDuration: 3600, targetType: .lessThan, cadence: .daily, startDate: now, createdAt: now)
        diskStore.saveGoal(atLeastGoal, now: now, calendar: cal)
        diskStore.saveGoal(lessThanGoal, now: now, calendar: cal)

        let prefOff = diskStore.checkAndMarkCelebration(for: atLeastGoal, currentPeriodDuration: 3600, celebrationsEnabled: false, now: now, calendar: cal)
        #expect(prefOff == false)

        let lessThanTrig = diskStore.checkAndMarkCelebration(for: lessThanGoal, currentPeriodDuration: 900, celebrationsEnabled: true, now: now, calendar: cal)
        #expect(lessThanTrig == false)

        let firstTrig = diskStore.checkAndMarkCelebration(for: atLeastGoal, currentPeriodDuration: 3600, celebrationsEnabled: true, now: now, calendar: cal)
        #expect(firstTrig == true)

        let repeatSamePeriod = diskStore.checkAndMarkCelebration(for: atLeastGoal, currentPeriodDuration: 7200, celebrationsEnabled: true, now: now.addingTimeInterval(1800), calendar: cal)
        #expect(repeatSamePeriod == false)

        let restarted = PersistenceStore(inMemory: false, storageDirectory: tempDir, nowProvider: { now })
        let restartedRepeat = restarted.checkAndMarkCelebration(for: atLeastGoal, currentPeriodDuration: 7200, celebrationsEnabled: true, now: now.addingTimeInterval(3600), calendar: cal)
        #expect(restartedRepeat == false)

        let stats = GoalStreakManager.StreakInfo(currentStreak: 4, bestStreak: 9, currentPeriodOutcome: .success)
        let payload = GoalCelebrationPayload(goal: atLeastGoal, trackedDuration: 4200, streakInfo: stats)
        let pngData = GoalStreakShareRenderer.renderPNGData(for: payload)
        #expect(pngData != nil)
        #expect((pngData?.count ?? 0) > 1000)
        if let bytes = pngData {
            #expect(bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47)
        }
    }

    // MARK: - 25. Monthly Goals: Consecutive Months, Missed Months & Period Finalization

    @Test("25. Monthly goals track calendar months, extend consecutive monthly streaks, reset on missed months, and finalize Less than at month end")
    func testMonthlyGoalsConsecutiveAndMissedAndFinalization() {
        let cal = makeCalendar()
        let sep10 = date(year: 2026, month: 9, day: 10, hour: 10, calendar: cal)
        let oct15 = date(year: 2026, month: 10, day: 15, hour: 10, calendar: cal)
        let nov05 = date(year: 2026, month: 11, day: 5, hour: 10, calendar: cal)
        let dec10MidMonth = date(year: 2026, month: 12, day: 10, hour: 14, calendar: cal)
        let jan05NextYear = date(year: 2027, month: 1, day: 5, hour: 9, calendar: cal)

        var simNow = dec10MidMonth
        let store = PersistenceStore(inMemory: true, calendar: cal, nowProvider: { simNow })

        let projWork = Project(name: "Deep Monthly", colorHex: "#5C3BFE")
        let projMeet = Project(name: "Meetings Monthly", colorHex: "#FF9F0A")
        store.saveProject(projWork)
        store.saveProject(projMeet)

        // Monthly At least 10h (36000s) starting Sep 2026
        let monthlyAtLeast = Goal(
            title: "Monthly Deep Work",
            targetDuration: 36000,
            targetType: .atLeast,
            cadence: .monthly,
            projectId: projWork.id,
            startDate: sep10,
            createdAt: sep10
        )
        // Monthly Less than 5h (18000s) ceiling
        let monthlyLessThan = Goal(
            title: "Monthly Meetings Cap",
            targetDuration: 18000,
            targetType: .lessThan,
            cadence: .monthly,
            projectId: projMeet.id,
            startDate: sep10,
            createdAt: sep10
        )
        store.saveGoal(monthlyAtLeast, now: dec10MidMonth, calendar: cal)
        store.saveGoal(monthlyLessThan, now: dec10MidMonth, calendar: cal)

        _ = addEntry(in: store, start: sep10, durationSeconds: 36000, project: projWork)
        _ = addEntry(in: store, start: oct15, durationSeconds: 38000, project: projWork)
        _ = addEntry(in: store, start: nov05, durationSeconds: 36000, project: projWork)

        _ = addEntry(in: store, start: sep10, durationSeconds: 10800, project: projMeet)
        _ = addEntry(in: store, start: oct15, durationSeconds: 14400, project: projMeet)
        _ = addEntry(in: store, start: nov05, durationSeconds: 9000, project: projMeet)

        // In Dec 10 (open incomplete 4th month): prior 3 closed months yield streak = 3 without Dec failing prematurely!
        let decInfoAtLeast = store.streakInfo(for: monthlyAtLeast, now: dec10MidMonth, calendar: cal)
        #expect(decInfoAtLeast.currentStreak == 3)
        #expect(decInfoAtLeast.bestStreak == 3)
        #expect(decInfoAtLeast.currentPeriodOutcome == .inProgress)
        #expect(GoalStreakManager.streakUnitLabel(for: .monthly, count: decInfoAtLeast.currentStreak) == "months")

        // Monthly Less than ALSO stays .inProgress in open Dec (does not prematurely increment to 4 before Jan 1!)
        let decInfoLessThan = store.streakInfo(for: monthlyLessThan, now: dec10MidMonth, calendar: cal)
        #expect(decInfoLessThan.currentStreak == 3)
        #expect(decInfoLessThan.currentPeriodOutcome == .inProgress)

        // Advance past Dec 31 to Jan 5 (Dec was missed for At least, Dec stayed under limit for Less than!)
        simNow = jan05NextYear
        let janInfoAtLeast = store.streakInfo(for: monthlyAtLeast, now: jan05NextYear, calendar: cal)
        #expect(janInfoAtLeast.currentStreak == 0)
        #expect(janInfoAtLeast.bestStreak == 3)
        #expect(janInfoAtLeast.totalMissed == 1)
        #expect(janInfoAtLeast.totalSuccessful == 3)

        let janInfoLessThan = store.streakInfo(for: monthlyLessThan, now: jan05NextYear, calendar: cal)
        #expect(janInfoLessThan.currentStreak == 4)
        #expect(janInfoLessThan.currentPeriodOutcome == .inProgress)
    }

    // MARK: - 26. Monthly February & Leap-Year Boundaries

    @Test("26. Monthly goals handle 29-day leap-year February (2024) and 28-day non-leap February (2025) accurately")
    func testMonthlyFebruaryAndLeapYearBoundaries() {
        let cal = makeCalendar()
        // 2024 is a leap year (Feb has 29 days); 2025 is non-leap (Feb has 28 days)
        let jan15_2024 = date(year: 2024, month: 1, day: 15, hour: 12, calendar: cal)
        let feb29_2024_late = date(year: 2024, month: 2, day: 29, hour: 22, calendar: cal)
        let mar15_2024 = date(year: 2024, month: 3, day: 15, hour: 12, calendar: cal)

        let eval2024 = date(year: 2024, month: 4, day: 2, hour: 10, calendar: cal)
        let leapStore = PersistenceStore(inMemory: true, calendar: cal, nowProvider: { eval2024 })
        let leapGoal = Goal(title: "Leap Year Monthly", targetDuration: 3600, cadence: .monthly, startDate: jan15_2024, createdAt: jan15_2024)
        leapStore.saveGoal(leapGoal, now: eval2024, calendar: cal)

        _ = addEntry(in: leapStore, start: jan15_2024, durationSeconds: 3600)
        // Entry on Feb 29 (leap day!) MUST count inside February 2024, NOT March 2024!
        _ = addEntry(in: leapStore, start: feb29_2024_late, durationSeconds: 3600)
        _ = addEntry(in: leapStore, start: mar15_2024, durationSeconds: 3600)

        let history2024 = leapStore.recentPeriodHistory(for: leapGoal, now: eval2024, calendar: cal)
        let feb2024Rec = history2024.first { $0.periodKey == "monthly_2024-02-01" }
        #expect(feb2024Rec != nil)
        #expect(feb2024Rec?.actualDuration == 3600)
        #expect(feb2024Rec?.outcome == .success)
        // Feb 1 2024 .. Mar 1 2024 = exactly 29 calendar days (not 28 or 30!)
        if let febRec = feb2024Rec {
            let dayCount = cal.dateComponents([.day], from: febRec.periodStart, to: febRec.periodEnd).day
            #expect(dayCount == 29)
        }
        #expect(leapStore.streakInfo(for: leapGoal, now: eval2024, calendar: cal).currentStreak == 3)

        // Check non-leap February 2025 has exactly 28 calendar days
        let feb01_2025 = date(year: 2025, month: 2, day: 1, hour: 12, calendar: cal)
        let eval2025 = date(year: 2025, month: 3, day: 5, hour: 12, calendar: cal)
        let nonLeapStore = PersistenceStore(inMemory: true, calendar: cal, nowProvider: { eval2025 })
        let nonLeapGoal = Goal(title: "Non-Leap Monthly", targetDuration: 3600, cadence: .monthly, startDate: feb01_2025, createdAt: feb01_2025)
        nonLeapStore.saveGoal(nonLeapGoal, now: eval2025, calendar: cal)
        _ = addEntry(in: nonLeapStore, start: date(year: 2025, month: 2, day: 28, hour: 18, calendar: cal), durationSeconds: 3600)

        let feb2025Rec = nonLeapStore.recentPeriodHistory(for: nonLeapGoal, now: eval2025, calendar: cal)
            .first { $0.periodKey == "monthly_2025-02-01" }
        #expect(feb2025Rec?.outcome == .success)
        if let f25 = feb2025Rec {
            let dayCount25 = cal.dateComponents([.day], from: f25.periodStart, to: f25.periodEnd).day
            #expect(dayCount25 == 28)
        }
    }

    // MARK: - 27 & 28. Weekly Goals with Selected Weekdays & Excluded Day Filtering

    @Test("27-28. Weekly goals with Mon/Wed/Fri selected exclude Tue/Thu/Sat/Sun time in progress, live timer & weekly streaks")
    func testWeeklySelectedWeekdaysAndExcludedDays() {
        let cal = makeCalendar(firstWeekday: 2)
        // Week 1: Mon Nov 2 .. Sun Nov 8; Week 2: Mon Nov 9 .. Sun Nov 15; Week 3 starts Mon Nov 16
        let monW1 = date(year: 2026, month: 11, day: 2, hour: 10, calendar: cal)
        let tueW1 = date(year: 2026, month: 11, day: 3, hour: 10, calendar: cal)
        let wedW1 = date(year: 2026, month: 11, day: 4, hour: 10, calendar: cal)
        let friW1 = date(year: 2026, month: 11, day: 6, hour: 10, calendar: cal)
        let satW1 = date(year: 2026, month: 11, day: 7, hour: 10, calendar: cal)

        let monW2 = date(year: 2026, month: 11, day: 9, hour: 10, calendar: cal)
        let tueW2 = date(year: 2026, month: 11, day: 10, hour: 10, calendar: cal)
        let friW2 = date(year: 2026, month: 11, day: 13, hour: 10, calendar: cal)

        let tueW3 = date(year: 2026, month: 11, day: 17, hour: 10, calendar: cal)
        let monW4 = date(year: 2026, month: 11, day: 23, hour: 9, calendar: cal)

        var simNow = friW2.addingTimeInterval(3600)
        let store = PersistenceStore(inMemory: true, firstWeekday: 2, calendar: cal, nowProvider: { simNow })
        let proj = Project(name: "MWF Gym & Prep", colorHex: "#36B37E")
        store.saveProject(proj)

        // Mon (2), Wed (4), Fri (6) selected -> target = 3h (10800s) per week
        let mwfGoal = Goal(
            title: "MWF Focus",
            targetDuration: 10800,
            targetType: .atLeast,
            cadence: .weekly,
            selectedWeekdays: [2, 4, 6],
            projectId: proj.id,
            startDate: monW1,
            createdAt: monW1
        )
        store.saveGoal(mwfGoal, now: simNow, calendar: cal)

        // Week 1: Mon 1h + Wed 1h + Fri 1h = 3h (target met!), PLUS 5h on excluded Tue + Sat (MUST NOT inflate!)
        _ = addEntry(in: store, start: monW1, durationSeconds: 3600, project: proj)
        _ = addEntry(in: store, start: tueW1, durationSeconds: 14400, project: proj) // Excluded Tuesday 4h
        _ = addEntry(in: store, start: wedW1, durationSeconds: 3600, project: proj)
        _ = addEntry(in: store, start: friW1, durationSeconds: 3600, project: proj)
        _ = addEntry(in: store, start: satW1, durationSeconds: 3600, project: proj)  // Excluded Saturday 1h

        let w1Prog = store.progress(for: mwfGoal, in: cal, now: satW1)
        #expect(w1Prog.completedDuration == 10800) // Strictly Mon + Wed + Fri = 3h, NOT 8h!
        #expect(w1Prog.isCompleted == true)

        // Also test live active timer started on excluded Tuesday MUST NOT contribute!
        let tuesdayActive = TimeEntry(entryDescription: "Unselected Tuesday Timer", startDate: tueW2, projectId: proj.id)
        let tueProgWithActive = store.progress(
            for: mwfGoal,
            in: cal,
            now: tueW2,
            activeEntry: tuesdayActive,
            activeDuration: 7200
        )
        _ = addEntry(in: store, start: monW2, durationSeconds: 5400, project: proj) // 1.5h on Mon W2
        #expect(tueProgWithActive.completedDuration == 0)

        // Complete Week 2 on Friday (1.5h + 1.5h = 3h) + ensure Tuesday completed entry is also excluded
        _ = addEntry(in: store, start: tueW2, durationSeconds: 7200, project: proj) // Excluded Tue W2 2h
        _ = addEntry(in: store, start: friW2, durationSeconds: 5400, project: proj) // Included Fri W2 1.5h

        let infoW2 = store.streakInfo(for: mwfGoal, now: simNow, calendar: cal)
        #expect(infoW2.currentStreak == 2)
        #expect(infoW2.bestStreak == 2)
        #expect(infoW2.currentPeriodRecord?.actualDuration == 10800) // Strictly 5400 + 5400!

        // Week 3: log 5h ONLY on excluded Tuesday W3 -> Week 3 ends with 0 counted hours -> MISSED (streak resets to 0)!
        simNow = monW4
        _ = addEntry(in: store, start: tueW3, durationSeconds: 18000, project: proj)
        store.reconcileGoalPeriodRecords(now: monW4, calendar: cal)

        let infoW4 = store.streakInfo(for: mwfGoal, now: monW4, calendar: cal)
        #expect(infoW4.currentStreak == 0)
        #expect(infoW4.bestStreak == 2)
        #expect(infoW4.totalMissed == 1)
        #expect(infoW4.totalSuccessful == 2)
    }

    // MARK: - 29. Historical Compatibility, Backward-Compatible Codable, Restart & Priority Independence

    @Test("29. Backward-compatible Codable, restart persistence, edited selectedWeekdays config preservation & priority independence")
    func testMonthlyAndWeeklySelectedDaysHistoricalCompatibilityAndRestart() throws {
        let cal = makeCalendar(firstWeekday: 2)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TimeStamp_CompatRecurrence_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Verify legacy Goal & GoalPeriodRecord JSON without `selectedWeekdays` decode cleanly and preserve values
        let legacyWeeklyId = UUID()
        let legacyJSON = """
        {
          "clients": [],
          "projects": [],
          "tasks": [],
          "tags": [],
          "timeEntries": [],
          "goals": [
            {
              "id": "\(legacyWeeklyId.uuidString)",
              "title": "Legacy Weekly Goal",
              "targetDuration": 3600,
              "targetType": "At least",
              "cadence": "Weekly",
              "billableFilter": "All Entries",
              "iconName": "target",
              "priorityOrder": 0,
              "startDate": "2026-10-05T12:00:00Z",
              "createdAt": "2026-10-05T12:00:00Z",
              "updatedAt": "2026-10-05T12:00:00Z"
            }
          ],
          "goalPeriodRecords": [
            {
              "goalId": "\(legacyWeeklyId.uuidString)",
              "periodKey": "weekly_2026-10-05",
              "periodStart": "2026-10-05T04:00:00Z",
              "periodEnd": "2026-10-12T04:00:00Z",
              "cadence": "Weekly",
              "targetType": "At least",
              "targetDuration": 3600,
              "actualDuration": 4000,
              "outcome": "success",
              "goalConfigVersion": 1,
              "filterSnapshot": {
                "projectIds": [],
                "tagIds": [],
                "billableFilter": "All Entries"
              },
              "isFinalized": true
            }
          ]
        }
        """.data(using: .utf8)!
        try legacyJSON.write(to: tempDir.appendingPathComponent("timestamp_store.json"))

        let oct14 = date(year: 2026, month: 10, day: 14, hour: 12, calendar: cal)
        let loadedStore = PersistenceStore(inMemory: false, storageDirectory: tempDir, calendar: cal, nowProvider: { oct14 })
        let legacyGoal = loadedStore.goal(for: legacyWeeklyId)!
        #expect(legacyGoal.effectiveSelectedWeekdays == Set(1...7))
        #expect(legacyGoal.selectedWeekdays.isEmpty)
        #expect(loadedStore.storedPeriodRecords(for: legacyWeeklyId).first?.outcome == .success)

        // 2. Also verify decoding `Every month` strings and persisting custom Monthly + MWF goals across restart
        let monthlyJSON = "\"every month\"".data(using: .utf8)!
        #expect(try JSONDecoder().decode(GoalCadence.self, from: monthlyJSON) == .monthly)

        let mwfGoal = Goal(
            title: "MWF Weekly Custom",
            targetDuration: 3600,
            cadence: .weekly,
            selectedWeekdays: [2, 4, 6],
            startDate: date(year: 2026, month: 10, day: 5, hour: 10, calendar: cal),
            createdAt: date(year: 2026, month: 10, day: 5, hour: 10, calendar: cal)
        )
        let monthlyGoal = Goal(
            title: "Monthly Habit",
            targetDuration: 7200,
            cadence: .monthly,
            startDate: date(year: 2026, month: 9, day: 1, hour: 10, calendar: cal),
            createdAt: date(year: 2026, month: 9, day: 1, hour: 10, calendar: cal)
        )
        loadedStore.saveGoal(mwfGoal, now: oct14, calendar: cal)
        loadedStore.saveGoal(monthlyGoal, now: oct14, calendar: cal)
        // Custom priority order: Monthly Habit at top (priority 0), MWF at 2, Legacy at 1
        loadedStore.moveGoalToTop(id: monthlyGoal.id)
        #expect(loadedStore.orderedGoals.map(\.id) == [monthlyGoal.id, legacyWeeklyId, mwfGoal.id])

        // Log Sep 2026 + Oct 2026 entries + Mon Oct 5 & Wed Oct 7
        _ = addEntry(in: loadedStore, start: date(year: 2026, month: 9, day: 20, hour: 10, calendar: cal), durationSeconds: 7200)
        _ = addEntry(in: loadedStore, start: date(year: 2026, month: 10, day: 5, hour: 10, calendar: cal), durationSeconds: 3600)
        _ = addEntry(in: loadedStore, start: date(year: 2026, month: 10, day: 7, hour: 10, calendar: cal), durationSeconds: 3600)
        loadedStore.reconcileGoalPeriodRecords(now: oct14, calendar: cal)

        // Simulate full disk restart
        let restarted = PersistenceStore(inMemory: false, storageDirectory: tempDir, calendar: cal, nowProvider: { oct14 })
        #expect(restarted.orderedGoals.map(\.id) == [monthlyGoal.id, legacyWeeklyId, mwfGoal.id])
        #expect(restarted.goal(for: mwfGoal.id)?.selectedWeekdays == [2, 4, 6])
        #expect(restarted.goal(for: monthlyGoal.id)?.cadence == .monthly)
        #expect(restarted.streakInfo(for: restarted.goal(for: monthlyGoal.id)!, now: oct14, calendar: cal).currentStreak == 2)

        // Editing MWF weekdays later on Week 2 preserves closed Week 1 snapshot ([2, 4, 6]) without retroactive mutation!
        let editedMWF = restarted.goal(for: mwfGoal.id)!
        editedMWF.selectedWeekdays = [3, 5] // Switch to Tue/Thu going forward
        restarted.saveGoal(editedMWF, now: oct14, calendar: cal)
        #expect(editedMWF.configVersion >= 2)
        let closedWeek1 = restarted.storedPeriodRecords(for: mwfGoal.id).first { $0.periodKey == "weekly_2026-10-05" }
        #expect(closedWeek1?.filterSnapshot?.selectedWeekdays == [2, 4, 6])
        #expect(closedWeek1?.outcome == .success)

        // Manual priority order remained untouched through all recurrence & streak updates
        #expect(restarted.orderedGoals.map(\.id) == [monthlyGoal.id, legacyWeeklyId, mwfGoal.id])
    }
}
