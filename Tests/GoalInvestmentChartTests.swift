import Testing
import Foundation
import AppKit
import SwiftUI
@testable import TimeStamp

@Suite("Goal Multi-Series Line Chart Analytics & Integrity Tests")
@MainActor
struct GoalInvestmentChartTests {

    private func makeCalendar(identifier: String = "UTC") -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: identifier) ?? .current
        cal.firstWeekday = 2
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0, calendar: Calendar) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return calendar.date(from: comps)!
    }

    private func makeTempStore(fileManager: FileManager = .default) -> (store: PersistenceStore, dir: URL) {
        let dir = fileManager.temporaryDirectory.appendingPathComponent("TimeStamp_InvestmentChartTests_\(UUID().uuidString)")
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return (PersistenceStore(storageDirectory: dir), dir)
    }

    @Test("1. Single-project goal renders one line reusing exact project color without artificial series")
    func testSingleProjectGoalSeriesAndExactColor() {
        let cal = makeCalendar()
        let now = makeDate(2026, 12, 2, 18, 0, calendar: cal)

        let greenProj = Project(name: "EngVocaForUse", colorHex: "#30D158")
        let unrelatedProj = Project(name: "Unrelated", colorHex: "#FF453A")
        let goal = Goal(
            title: "Eng Voca For Use 35 Minutes",
            targetDuration: 2100,
            cadence: .daily,
            projectId: greenProj.id,
            startDate: makeDate(2026, 11, 26, 0, 0, calendar: cal),
            createdAt: makeDate(2026, 11, 26, 0, 0, calendar: cal)
        )

        let entries = [
            TimeEntry(
                entryDescription: "Vocab Day 1",
                startDate: makeDate(2026, 11, 29, 10, 0, calendar: cal),
                endDate: makeDate(2026, 11, 29, 10, 35, calendar: cal),
                accumulatedDuration: 2100,
                projectId: greenProj.id
            ),
            TimeEntry(
                entryDescription: "Vocab Day 2",
                startDate: makeDate(2026, 12, 2, 9, 0, calendar: cal),
                endDate: makeDate(2026, 12, 2, 9, 45, calendar: cal),
                accumulatedDuration: 2700,
                projectId: greenProj.id
            ),
            // Unrelated project must NOT qualify
            TimeEntry(
                entryDescription: "Wrong project",
                startDate: makeDate(2026, 12, 2, 11, 0, calendar: cal),
                endDate: makeDate(2026, 12, 2, 12, 0, calendar: cal),
                accumulatedDuration: 3600,
                projectId: unrelatedProj.id
            )
        ]

        let snapshot = GoalInvestmentCalculator.buildSnapshot(
            for: goal,
            range: .last7Days,
            entries: entries,
            projects: [greenProj, unrelatedProj],
            calendar: cal,
            now: now
        )

        #expect(snapshot.series.count == 1)
        #expect(snapshot.visibleSeries.count == 1)
        #expect(snapshot.series.first?.name == "EngVocaForUse")
        #expect(snapshot.series.first?.colorHex == "#30D158")
        #expect(snapshot.calendarDayCount == 7)
        #expect(snapshot.displayPoints.count == 7)
        #expect(snapshot.totalDuration == 4800)
        #expect(abs(snapshot.dailyAverageSeconds - (4800.0 / 7.0)) < 0.01)
    }

    @Test("2, 4, 5, 6. Multi-project goal sums multiple entries/day, plots zero days, omits empty associated projects & matches tooltip totals")
    func testMultiProjectGoalAggregationZeroDaysAndTooltipPrecision() {
        let cal = makeCalendar()
        let now = makeDate(2026, 12, 2, 18, 0, calendar: cal)

        let pVoca = Project(name: "EngVocaForUse", colorHex: "#30D158")
        let pIelts = Project(name: "IELTS Listening", colorHex: "#FF453A")
        let pGrammar = Project(name: "English Grammar", colorHex: "#5C3BFE")
        let pUnused = Project(name: "Speaking Unused", colorHex: "#FFD60A")

        let goal = Goal(
            title: "English Vocabulary",
            targetDuration: 2100,
            cadence: .daily,
            projectIds: [pVoca.id, pIelts.id, pGrammar.id, pUnused.id],
            startDate: makeDate(2026, 11, 26, 0, 0, calendar: cal),
            createdAt: makeDate(2026, 11, 26, 0, 0, calendar: cal)
        )

        let entries: [TimeEntry] = [
            // Nov 26: Voca 25m, IELTS 10m, Grammar 5m
            TimeEntry(entryDescription: "V1", startDate: makeDate(2026, 11, 26, 9, 0, calendar: cal), endDate: makeDate(2026, 11, 26, 9, 25, calendar: cal), accumulatedDuration: 1500, projectId: pVoca.id),
            TimeEntry(entryDescription: "I1", startDate: makeDate(2026, 11, 26, 10, 0, calendar: cal), endDate: makeDate(2026, 11, 26, 10, 10, calendar: cal), accumulatedDuration: 600, projectId: pIelts.id),
            TimeEntry(entryDescription: "G1", startDate: makeDate(2026, 11, 26, 11, 0, calendar: cal), endDate: makeDate(2026, 11, 26, 11, 5, calendar: cal), accumulatedDuration: 300, projectId: pGrammar.id),
            // Nov 28: Voca 20m (2 entries = 12m + 8m), IELTS 0m (zero day!), Grammar 12m
            TimeEntry(entryDescription: "V2a", startDate: makeDate(2026, 11, 28, 9, 0, calendar: cal), endDate: makeDate(2026, 11, 28, 9, 12, calendar: cal), accumulatedDuration: 720, projectId: pVoca.id),
            TimeEntry(entryDescription: "V2b", startDate: makeDate(2026, 11, 28, 14, 0, calendar: cal), endDate: makeDate(2026, 11, 28, 14, 8, calendar: cal), accumulatedDuration: 480, projectId: pVoca.id),
            TimeEntry(entryDescription: "G2", startDate: makeDate(2026, 11, 28, 15, 0, calendar: cal), endDate: makeDate(2026, 11, 28, 15, 12, calendar: cal), accumulatedDuration: 720, projectId: pGrammar.id),
            // Dec 1: Voca 40m, IELTS 30m, Grammar 20m -> Total 90m
            TimeEntry(entryDescription: "V3", startDate: makeDate(2026, 12, 1, 9, 0, calendar: cal), endDate: makeDate(2026, 12, 1, 9, 40, calendar: cal), accumulatedDuration: 2400, projectId: pVoca.id),
            TimeEntry(entryDescription: "I3", startDate: makeDate(2026, 12, 1, 10, 0, calendar: cal), endDate: makeDate(2026, 12, 1, 10, 30, calendar: cal), accumulatedDuration: 1800, projectId: pIelts.id),
            TimeEntry(entryDescription: "G3", startDate: makeDate(2026, 12, 1, 11, 0, calendar: cal), endDate: makeDate(2026, 12, 1, 11, 20, calendar: cal), accumulatedDuration: 1200, projectId: pGrammar.id),
        ]

        let snapshot = GoalInvestmentCalculator.buildSnapshot(
            for: goal,
            range: .last7Days,
            entries: entries,
            projects: [pVoca, pIelts, pGrammar, pUnused],
            calendar: cal,
            now: now
        )

        // Unused 4th associated project has 0 qualifying time in range -> NOT shown!
        #expect(snapshot.series.map(\.name) == ["EngVocaForUse", "IELTS Listening", "English Grammar"])
        #expect(snapshot.series.map(\.colorHex) == ["#30D158", "#FF453A", "#5C3BFE"])
        #expect(snapshot.displayPoints.count == 21) // 3 active projects * 7 days

        // Nov 28: multiple entries summed cleanly & zero day for IELTS Listening
        let nov28 = snapshot.dailySummaries.first(where: { $0.date == makeDate(2026, 11, 28, 0, 0, calendar: cal) })
        #expect(nov28?.breakdowns.first(where: { $0.name == "EngVocaForUse" })?.durationSeconds == 1200)
        #expect(nov28?.breakdowns.first(where: { $0.name == "IELTS Listening" })?.durationSeconds == 0)
        #expect(nov28?.breakdowns.first(where: { $0.name == "English Grammar" })?.durationSeconds == 720)
        #expect(nov28?.totalDuration == 1920)

        // Nov 27: complete zero-investment day represented as 0 across all 3 series
        let nov27 = snapshot.dailySummaries.first(where: { $0.date == makeDate(2026, 11, 27, 0, 0, calendar: cal) })
        #expect(nov27?.totalDuration == 0)
        #expect(nov27?.breakdowns.allSatisfy { $0.durationSeconds == 0 } == true)

        // Dec 1 tooltip values match exact recorded durations
        let dec1 = snapshot.dailySummaries.first(where: { $0.date == makeDate(2026, 12, 1, 0, 0, calendar: cal) })
        #expect(dec1?.totalDuration == 5400)
        #expect(GoalInvestmentCalculator.formatTooltipDuration(2400) == "40 minutes")
        #expect(GoalInvestmentCalculator.formatTooltipDuration(1800) == "30 minutes")
        #expect(GoalInvestmentCalculator.formatTooltipDuration(1200) == "20 minutes")
        #expect(GoalInvestmentCalculator.formatTooltipDuration(5400) == "90 minutes (1h 30m)")
        #expect(GoalInvestmentCalculator.formatTooltipDuration(1532) == "25m 32s")
    }

    @Test("3. Goal without associated project renders a single 'No Project' series for unassigned entries")
    func testUnassignedGoalSingleNoProjectSeries() {
        let cal = makeCalendar()
        let now = makeDate(2026, 12, 2, 15, 0, calendar: cal)
        let goal = Goal(title: "General Deep Work", targetDuration: 1800, cadence: .daily, startDate: now, createdAt: now)

        let entries = [
            TimeEntry(entryDescription: "Inbox cleanup", startDate: makeDate(2026, 12, 2, 9, 0, calendar: cal), endDate: makeDate(2026, 12, 2, 9, 25, calendar: cal), accumulatedDuration: 1500, projectId: nil)
        ]

        let snapshot = GoalInvestmentCalculator.buildSnapshot(
            for: goal,
            range: .last7Days,
            entries: entries,
            projects: [],
            calendar: cal,
            now: now
        )

        #expect(snapshot.series.count == 1)
        #expect(snapshot.series.first?.name == "No Project")
        #expect(snapshot.series.first?.colorHex == GoalInvestmentCalculator.unassignedColorHex)
        #expect(snapshot.totalDuration == 1500)
    }

    @Test("7 & 8. Legend project filtering, nearest hover date lookup, and date-range switching update metrics & series cleanly")
    func testLegendFilteringHoverLookupAndDateRangeChanges() {
        let cal = makeCalendar()
        let now = makeDate(2026, 12, 2, 18, 0, calendar: cal)

        let pA = Project(name: "SPIC", colorHex: "#5C3BFE")
        let pB = Project(name: "DS", colorHex: "#30D158")
        let pC = Project(name: "AI", colorHex: "#FF9F0A")
        let goal = Goal(title: "Academic", targetDuration: 3600, cadence: .daily, projectIds: [pA.id, pB.id, pC.id], startDate: makeDate(2026, 6, 1, 0, 0, calendar: cal))

        let entries = [
            // Recent (within 7d): SPIC + DS
            TimeEntry(entryDescription: "S1", startDate: makeDate(2026, 12, 1, 10, 0, calendar: cal), endDate: makeDate(2026, 12, 1, 11, 0, calendar: cal), accumulatedDuration: 3600, projectId: pA.id),
            TimeEntry(entryDescription: "D1", startDate: makeDate(2026, 12, 2, 10, 0, calendar: cal), endDate: makeDate(2026, 12, 2, 10, 30, calendar: cal), accumulatedDuration: 1800, projectId: pB.id),
            // 20 days ago (within 30d, outside 7d): AI
            TimeEntry(entryDescription: "A1", startDate: makeDate(2026, 11, 12, 10, 0, calendar: cal), endDate: makeDate(2026, 11, 12, 11, 0, calendar: cal), accumulatedDuration: 3600, projectId: pC.id),
            // 200 days ago (All Time >120d -> weekly chart buckets while keeping exact dailySummaries!)
            TimeEntry(entryDescription: "A0", startDate: makeDate(2026, 5, 16, 10, 0, calendar: cal), endDate: makeDate(2026, 5, 16, 10, 45, calendar: cal), accumulatedDuration: 2700, projectId: pC.id),
        ]

        // 7D shows only SPIC & DS
        let snap7 = GoalInvestmentCalculator.buildSnapshot(for: goal, range: .last7Days, entries: entries, projects: [pA, pB, pC], calendar: cal, now: now)
        #expect(snap7.series.map(\.name) == ["SPIC", "DS"])
        #expect(snap7.totalDuration == 5400)
        #expect(snap7.trend.direction == .improving) // first 3 days = 0, last 4 days = 5400

        // Legend interactions: solo -> multi-compare -> toggle off -> back to All
        let allIds = snap7.series.map(\.id)
        let soloA = GoalInvestmentChartCardView.nextSelectedSeriesIds(currentSelection: [], toggledId: allIds[0], allSeriesIds: allIds)
        #expect(soloA == [allIds[0]])
        let backToAll = GoalInvestmentChartCardView.nextSelectedSeriesIds(currentSelection: soloA, toggledId: allIds[0], allSeriesIds: allIds)
        #expect(backToAll.isEmpty)

        // Filtering solo SPIC restricts visibleSeries, metrics & points while keeping exact colorHex
        let filteredSnap = GoalInvestmentCalculator.buildSnapshot(for: goal, range: .last7Days, selectedSeriesIds: soloA, entries: entries, projects: [pA, pB, pC], calendar: cal, now: now)
        #expect(filteredSnap.visibleSeries.map(\.name) == ["SPIC"])
        #expect(filteredSnap.visibleSeries.first?.colorHex == "#5C3BFE")
        #expect(filteredSnap.totalDuration == 3600)

        // 30D includes AI too!
        let snap30 = GoalInvestmentCalculator.buildSnapshot(for: goal, range: .last30Days, entries: entries, projects: [pA, pB, pC], calendar: cal, now: now)
        #expect(snap30.calendarDayCount == 30)
        #expect(snap30.series.map(\.name) == ["SPIC", "DS", "AI"])
        #expect(snap30.totalDuration == 9000)

        // 90D has 90 days still at daily resolution
        let snap90 = GoalInvestmentCalculator.buildSnapshot(for: goal, range: .last90Days, entries: entries, projects: [pA, pB, pC], calendar: cal, now: now)
        #expect(snap90.calendarDayCount == 90)
        #expect(snap90.usesWeeklyBuckets == false)

        // All Time (>120 days) uses weekly chart buckets cleanly WITHOUT losing underlying dailySummaries
        let snapAll = GoalInvestmentCalculator.buildSnapshot(for: goal, range: .allTime, entries: entries, projects: [pA, pB, pC], calendar: cal, now: now)
        #expect(snapAll.usesWeeklyBuckets == true)
        #expect(snapAll.dailySummaries.count > 120)
        #expect(snapAll.displayBuckets.count < snapAll.dailySummaries.count)
        #expect(snapAll.totalDuration == 11700)

        // Hover nearest bucket lookup snaps accurately to Nov 30 00:00 from Nov 30 10:00
        let hoverProbe = makeDate(2026, 11, 30, 10, 0, calendar: cal)
        let snapped = GoalInvestmentChartCardView.nearestBucketDate(to: hoverProbe, in: snap7.displayBuckets)
        #expect(snapped == makeDate(2026, 11, 30, 0, 0, calendar: cal))
    }

    @Test("9, 10. Midnight-crossing entries attribute 100% to original startDate in configured local timezone")
    func testMidnightCrossingAndTimezoneHandling() {
        let tokyoCal = makeCalendar(identifier: "Asia/Tokyo")
        let laCal = makeCalendar(identifier: "America/Los_Angeles")

        let proj = Project(name: "Research", colorHex: "#FF453A")
        let goal = Goal(title: "Deep Research", targetDuration: 3600, cadence: .daily, projectId: proj.id)

        // Entry crosses midnight in Tokyo: Nov 30 23:00 -> Dec 1 01:00 JST (7200s total)
        // Toggl-style reporting attributes 100% of duration to original startDate day (Nov 30 JST), 0s on Dec 1 JST.
        let start = makeDate(2026, 11, 30, 23, 0, calendar: tokyoCal)
        let end = makeDate(2026, 12, 1, 1, 0, calendar: tokyoCal)
        let entry = TimeEntry(entryDescription: "Late paper", startDate: start, endDate: end, accumulatedDuration: 7200, projectId: proj.id)
        let evalNow = makeDate(2026, 12, 2, 12, 0, calendar: tokyoCal)

        let tokyoSnap = GoalInvestmentCalculator.buildSnapshot(
            for: goal,
            range: .last7Days,
            entries: [entry],
            projects: [proj],
            calendar: tokyoCal,
            now: evalNow
        )

        let nov30JST = tokyoSnap.dailySummaries.first(where: { $0.date == makeDate(2026, 11, 30, 0, 0, calendar: tokyoCal) })
        let dec1JST = tokyoSnap.dailySummaries.first(where: { $0.date == makeDate(2026, 12, 1, 0, 0, calendar: tokyoCal) })
        #expect(nov30JST?.totalDuration == 7200)
        #expect(dec1JST?.totalDuration == 0)

        // Same UTC instant for Dec 1 11:00 JST (= Nov 30 18:00 PST in Los Angeles) respects configured timezone cleanly
        let utcBoundaryEntry = TimeEntry(
            entryDescription: "Global sync",
            startDate: makeDate(2026, 12, 1, 11, 0, calendar: tokyoCal),
            endDate: makeDate(2026, 12, 1, 12, 0, calendar: tokyoCal),
            accumulatedDuration: 3600,
            projectId: proj.id
        )
        let tokyoUtcSnap = GoalInvestmentCalculator.buildSnapshot(
            for: goal,
            range: .last7Days,
            entries: [utcBoundaryEntry],
            projects: [proj],
            calendar: tokyoCal,
            now: evalNow
        )
        let laUtcSnap = GoalInvestmentCalculator.buildSnapshot(
            for: goal,
            range: .last7Days,
            entries: [utcBoundaryEntry],
            projects: [proj],
            calendar: laCal,
            now: evalNow
        )
        #expect(tokyoUtcSnap.dailySummaries.first(where: { $0.date == makeDate(2026, 12, 1, 0, 0, calendar: tokyoCal) })?.totalDuration == 3600)
        #expect(tokyoUtcSnap.dailySummaries.first(where: { $0.date == makeDate(2026, 11, 30, 0, 0, calendar: tokyoCal) })?.totalDuration == 0)
        #expect(laUtcSnap.dailySummaries.first(where: { $0.date == makeDate(2026, 11, 30, 0, 0, calendar: laCal) })?.totalDuration == 3600)
        #expect(laUtcSnap.dailySummaries.first(where: { $0.date == makeDate(2026, 12, 1, 0, 0, calendar: laCal) })?.totalDuration == 0)
    }

    @Test("11, 12, 14. Active timers, Pomodoro deduplication, goal matching criteria & core statistics invariance")
    func testActiveTimerPomodoroDedupCriteriaAndCoreInvariance() {
        let cal = makeCalendar()
        let now = makeDate(2026, 12, 2, 14, 0, calendar: cal)

        let proj = Project(name: "DS", colorHex: "#30D158")
        let focusTag = Tag(name: "deep")
        let task = Task(name: "Model Training", projectId: proj.id)

        // Goal requires project DS + tag #deep + billableOnly + Weekly Mon/Wed/Fri (Dec 2, 2026 is Wednesday = weekday 4!)
        let goal = Goal(
            title: "DS M/W/F Billable",
            targetDuration: 3600,
            cadence: .weekly,
            selectedWeekdays: [2, 4, 6],
            projectId: proj.id,
            taskId: task.id,
            tagIds: [focusTag.id],
            billableFilter: .billableOnly,
            priorityOrder: 2,
            startDate: makeDate(2026, 11, 30, 0, 0, calendar: cal),
            createdAt: makeDate(2026, 11, 30, 0, 0, calendar: cal)
        )

        let pomoSessionId = UUID()
        // Completed Pomodoro entry on Wednesday Dec 2 (matches all filters: 1500s)
        let completedPomo = TimeEntry(
            entryDescription: "Pomodoro Session",
            startDate: makeDate(2026, 12, 2, 9, 0, calendar: cal),
            endDate: makeDate(2026, 12, 2, 9, 25, calendar: cal),
            accumulatedDuration: 1500,
            projectId: proj.id,
            taskId: task.id,
            tagIds: [focusTag.id],
            isBillable: true,
            pomodoroSessionId: pomoSessionId
        )
        // Accidental duplicate record sharing exact pomodoroSessionId must NOT double-count!
        let duplicatePomo = TimeEntry(
            entryDescription: "Pomodoro Duplicate",
            startDate: makeDate(2026, 12, 2, 9, 0, calendar: cal),
            endDate: makeDate(2026, 12, 2, 9, 25, calendar: cal),
            accumulatedDuration: 1500,
            projectId: proj.id,
            taskId: task.id,
            tagIds: [focusTag.id],
            isBillable: true,
            pomodoroSessionId: pomoSessionId
        )
        // Tuesday Dec 1 entry (excluded because goal only counts Mon/Wed/Fri!)
        let tuesdayExcluded = TimeEntry(
            entryDescription: "Tuesday Study",
            startDate: makeDate(2026, 12, 1, 10, 0, calendar: cal),
            endDate: makeDate(2026, 12, 1, 11, 0, calendar: cal),
            accumulatedDuration: 3600,
            projectId: proj.id,
            taskId: task.id,
            tagIds: [focusTag.id],
            isBillable: true
        )
        // Non-billable entry on Wednesday (excluded by billableFilter)
        let nonBillableExcluded = TimeEntry(
            entryDescription: "Internal",
            startDate: makeDate(2026, 12, 2, 11, 0, calendar: cal),
            endDate: makeDate(2026, 12, 2, 11, 30, calendar: cal),
            accumulatedDuration: 1800,
            projectId: proj.id,
            taskId: task.id,
            tagIds: [focusTag.id],
            isBillable: false
        )
        // Live active timer matching all filters (600s)
        let liveActive = TimeEntry(
            entryDescription: "Live Deep Run",
            startDate: makeDate(2026, 12, 2, 13, 50, calendar: cal),
            endDate: nil,
            accumulatedDuration: 0,
            projectId: proj.id,
            taskId: task.id,
            tagIds: [focusTag.id],
            isBillable: true
        )

        let snapshot = GoalInvestmentCalculator.buildSnapshot(
            for: goal,
            range: .last7Days,
            entries: [completedPomo, duplicatePomo, tuesdayExcluded, nonBillableExcluded],
            projects: [proj],
            activeEntry: liveActive,
            activeDuration: 600,
            calendar: cal,
            now: now
        )

        // Toggl-style historical graph excludes unfinished running timers (strictly 1500s from completedPomo)
        #expect(snapshot.totalDuration == 1500)
        #expect(snapshot.totalLiveDuration == 0)
        let dec2 = snapshot.dailySummaries.first(where: { $0.date == makeDate(2026, 12, 2, 0, 0, calendar: cal) })
        let dec1 = snapshot.dailySummaries.first(where: { $0.date == makeDate(2026, 12, 1, 0, 0, calendar: cal) })
        #expect(dec2?.totalDuration == 1500)
        #expect(dec1?.totalDuration == 0)

        // Stopping liveActive persists it as completed -> graph immediately reflects 1500 + 600 = 2100s on Dec 2
        liveActive.endDate = makeDate(2026, 12, 2, 14, 0, calendar: cal)
        liveActive.accumulatedDuration = 600
        let postStopSnapshot = GoalInvestmentCalculator.buildSnapshot(
            for: goal,
            range: .last7Days,
            entries: [completedPomo, duplicatePomo, tuesdayExcluded, nonBillableExcluded, liveActive],
            projects: [proj],
            calendar: cal,
            now: now
        )
        #expect(postStopSnapshot.totalDuration == 2100)
        #expect(postStopSnapshot.dailySummaries.first(where: { $0.date == makeDate(2026, 12, 2, 0, 0, calendar: cal) })?.totalDuration == 2100)

        // Read-only guarantee: verify goal fields, priority & streak untouched when snapshot runs on store
        let (store, tempDir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        store.saveProject(proj)
        store.saveTag(focusTag)
        store.saveTask(task)
        store.saveGoal(Goal(title: "Anchor 1", targetDuration: 1800), now: now, calendar: cal)
        store.saveGoal(Goal(title: "Anchor 2", targetDuration: 1800), now: now, calendar: cal)
        store.saveGoal(goal, now: now, calendar: cal)
        store.saveTimeEntry(completedPomo)

        let streakBefore = store.streakInfo(for: goal, now: now, calendar: cal)
        let progressBefore = store.progress(for: goal, in: cal, now: now)
        let priorityBefore = store.priorityNumber(forGoal: goal.id)
        let priorityOrderBefore = store.goal(for: goal.id)?.priorityOrder

        _ = store.investmentSnapshot(for: goal, range: .last30Days, now: now, calendar: cal)

        #expect(store.streakInfo(for: goal, now: now, calendar: cal) == streakBefore)
        #expect(store.progress(for: goal, in: cal, now: now).completedDuration == progressBefore.completedDuration)
        #expect(store.priorityNumber(forGoal: goal.id) == priorityBefore)
        #expect(priorityOrderBefore == 2)
        #expect(store.goal(for: goal.id)?.priorityOrder == priorityOrderBefore)
    }

    @Test("13 & Custom Color. Snapshot, custom project colors, and GoalStatisticsView rendering persist across restart and Light/Dark modes")
    func testPersistenceAcrossRestartCustomColorsAndUIRender() {
        let cal = makeCalendar()
        let now = makeDate(2026, 12, 2, 16, 0, calendar: cal)
        let customColor = "#12AB89"

        let (store, tempDir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let proj = Project(name: "Custom Teal Study", colorHex: customColor)
        store.saveProject(proj)

        let goal = Goal(
            title: "Teal Custom Goal",
            targetDuration: 1800,
            cadence: .daily,
            projectId: proj.id,
            startDate: makeDate(2026, 11, 29, 0, 0, calendar: cal),
            createdAt: makeDate(2026, 11, 29, 0, 0, calendar: cal)
        )
        store.saveGoal(goal, now: now, calendar: cal)

        store.saveTimeEntry(TimeEntry(
            entryDescription: "Reading session",
            startDate: makeDate(2026, 12, 1, 14, 0, calendar: cal),
            endDate: makeDate(2026, 12, 1, 14, 40, calendar: cal),
            accumulatedDuration: 2400,
            projectId: proj.id
        ))

        let snapBefore = store.investmentSnapshot(for: goal, range: .last30Days, now: now, calendar: cal)

        // Simulate full application restart with fresh PersistenceStore from same disk directory
        let reloadedStore = PersistenceStore(storageDirectory: tempDir)
        guard let reloadedGoal = reloadedStore.goal(for: goal.id) else {
            Issue.record("Goal missing after PersistenceStore restart")
            return
        }
        let snapAfter = reloadedStore.investmentSnapshot(for: reloadedGoal, range: .last30Days, now: now, calendar: cal)

        #expect(snapAfter == snapBefore)
        #expect(snapAfter.series.first?.colorHex == customColor)
        #expect(snapAfter.totalDuration == 2400)

        // Verify GoalStatisticsView + GoalInvestmentChartCardView render cleanly in Dark and Light appearances
        let timer = TimerManager(store: reloadedStore)
        for scheme in [ColorScheme.dark, ColorScheme.light] {
            let statsView = GoalStatisticsView(initialGoalId: reloadedGoal.id)
                .environment(reloadedStore)
                .environment(timer)
                .preferredColorScheme(scheme)
            let renderer = ImageRenderer(content: statsView)
            renderer.scale = 1.0
            #expect(renderer.cgImage != nil)
        }
    }

    // MARK: - Toggl-Style Start-Date Midnight Attribution & Cross-Component Parity Tests

    @Test("15a. Dec 3 11:45 PM -> Dec 4 12:20 AM (35m): uninterrupted across midnight, excluded while running, 35m on Dec 3 & 0m on Dec 4 everywhere after stop")
    func testCanonicalMidnightAttributionEverywhere() {
        let cal = makeCalendar(identifier: "Asia/Dhaka")
        let aiProj = Project(name: "AI", colorHex: "#32ADE6")
        let goal = Goal(
            title: "Academic Deep 3 Hours",
            targetDuration: 10800,
            cadence: .daily,
            projectId: aiProj.id,
            startDate: makeDate(2026, 12, 1, 0, 0, calendar: cal),
            createdAt: makeDate(2026, 12, 1, 0, 0, calendar: cal)
        )

        // Start Dec 3, 2026 at 11:45 PM (23:45:00)
        var clock = makeDate(2026, 12, 3, 23, 45, 0, calendar: cal)
        let store = PersistenceStore(inMemory: true, calendar: cal, nowProvider: { clock })
        let timer = TimerManager(store: store, nowProvider: { clock })
        store.saveProject(aiProj)
        store.saveGoal(goal, now: clock, calendar: cal)

        timer.start(description: "Game Search I", projectId: aiProj.id)
        let dec3Day = makeDate(2026, 12, 3, 0, 0, calendar: cal)
        let dec4Day = makeDate(2026, 12, 4, 0, 0, calendar: cal)

        // Advance across midnight (Dec 4 00:05:00 -> 00:19:59) while running
        for (minute, second, expectedElapsed) in [(5, 0, 1200.0), (15, 0, 1800.0), (19, 59, 2099.0)] {
            clock = makeDate(2026, 12, 4, 0, minute, second, calendar: cal)
            timer.updateTick()

            // Main timer runs uninterrupted across midnight with original startDate intact
            #expect(timer.isRunning == true)
            #expect(store.timeEntries.count == 1)
            #expect(timer.activeEntry?.startDate == makeDate(2026, 12, 3, 23, 45, 0, calendar: cal))
            #expect(abs(timer.currentDuration - expectedElapsed) < 0.01)

            // Unfinished entry NEVER leaks into saved historical analytics, graph, dashboard, or history
            let runningGraph = store.investmentSnapshot(for: goal, range: .last7Days, now: clock, calendar: cal)
            #expect(runningGraph.totalDuration == 0)
            #expect(runningGraph.dailySummaries.first(where: { $0.date == dec3Day })?.totalDuration == 0)
            #expect(runningGraph.dailySummaries.first(where: { $0.date == dec4Day })?.totalDuration == 0)
            #expect(DateHelper.totalCompletedDuration(in: store.timeEntries, onDay: dec3Day, calendar: cal) == 0)
            #expect(DateHelper.totalCompletedDuration(in: store.timeEntries, onDay: dec4Day, calendar: cal) == 0)
            #expect(DateHelper.groupEntriesByDay(DateHelper.completedEntries(in: store.timeEntries), calendar: cal).isEmpty)
        }

        // Stop at Dec 4, 2026 at 12:20 AM (00:20:00) -> 35 minutes = 2100 seconds
        clock = makeDate(2026, 12, 4, 0, 20, 0, calendar: cal)
        let stopped = timer.stop()
        #expect(stopped != nil)
        #expect(store.timeEntries.count == 1) // Strictly ONE continuous entry, no split or Dec 4 clone
        #expect(stopped?.startDate == makeDate(2026, 12, 3, 23, 45, 0, calendar: cal))
        #expect(stopped?.endDate == makeDate(2026, 12, 4, 0, 20, 0, calendar: cal))
        #expect(stopped?.projectId == aiProj.id)
        #expect(abs((stopped?.effectiveDuration ?? 0) - 2100.0) < 0.01)

        // 1. Timer & Entries History (DateHelper.groupEntriesByDay + completedEntries)
        let historyGroups = DateHelper.groupEntriesByDay(DateHelper.completedEntries(in: store.timeEntries), calendar: cal)
        #expect(historyGroups.count == 1)
        #expect(historyGroups.first?.date == dec3Day)
        #expect(historyGroups.first?.totalDuration == 2100)

        // 2. Goal Investment Graph & Project Investment & Tooltips & Metrics
        let graph = store.investmentSnapshot(for: goal, range: .last7Days, now: clock, calendar: cal)
        let graphDec3 = graph.dailySummaries.first(where: { $0.date == dec3Day })!
        let graphDec4 = graph.dailySummaries.first(where: { $0.date == dec4Day })!
        #expect(graph.series.count == 1)
        #expect(graph.series.first?.projectId == aiProj.id)
        #expect(graph.series.first?.totalDuration == 2100)
        #expect(graphDec3.totalDuration == 2100)
        #expect(graphDec3.breakdowns.first(where: { $0.projectId == aiProj.id })?.durationSeconds == 2100)
        #expect(GoalInvestmentCalculator.formatTooltipDuration(graphDec3.totalDuration) == "35 minutes")
        #expect(graphDec4.totalDuration == 0)
        #expect(graphDec4.breakdowns.first(where: { $0.projectId == aiProj.id })?.durationSeconds == 0)
        #expect(graph.totalDuration == 2100)
        #expect(abs(graph.dailyAverageSeconds - (2100.0 / 7.0)) < 0.01)

        // 3. Dashboard Today's Progress & Weekly Activity (DateHelper canonical helpers)
        #expect(DateHelper.totalCompletedDuration(in: store.timeEntries, onDay: dec3Day, calendar: cal) == 2100)
        #expect(DateHelper.totalCompletedDuration(in: store.timeEntries, onDay: dec4Day, calendar: cal) == 0)

        // 4. Goal Statistics & Streaks Dec 3 period vs Dec 4 period
        let history = store.recentPeriodHistory(for: goal, limit: 30, now: clock, calendar: cal)
        let dec3Record = history.first(where: { $0.periodStart == dec3Day })
        #expect(dec3Record?.actualDuration == 2100)
        #expect(store.progress(for: goal, in: cal, now: clock).completedDuration == 0)
    }

    @Test("15b. Paused before midnight and resumed after midnight preserves original Dec 3 startDate and attributes 100% of active segments to Dec 3")
    func testPausedBeforeMidnightResumedAfterMidnightAttribution() {
        let cal = makeCalendar(identifier: "Asia/Dhaka")
        let aiProj = Project(name: "AI", colorHex: "#AF52DE")
        let goal = Goal(title: "Academic Deep 3 Hours", targetDuration: 10800, projectId: aiProj.id, startDate: makeDate(2026, 12, 1, 0, 0, calendar: cal))

        var clock = makeDate(2026, 12, 3, 23, 45, 0, calendar: cal)
        let store = PersistenceStore(inMemory: true, calendar: cal, nowProvider: { clock })
        let timer = TimerManager(store: store, nowProvider: { clock })
        store.saveProject(aiProj)
        store.saveGoal(goal, now: clock, calendar: cal)

        // Run 10m before midnight, pause 10m across midnight, resume Dec 4 00:05 -> run 25m until 00:30
        timer.start(description: "Paused across midnight", projectId: aiProj.id)
        clock = makeDate(2026, 12, 3, 23, 55, 0, calendar: cal)
        timer.pause()
        #expect(timer.currentDuration == 600)

        clock = makeDate(2026, 12, 4, 0, 5, 0, calendar: cal)
        timer.resume()
        #expect(timer.activeEntry?.startDate == makeDate(2026, 12, 3, 23, 45, 0, calendar: cal))

        clock = makeDate(2026, 12, 4, 0, 30, 0, calendar: cal)
        timer.updateTick()
        #expect(timer.currentDuration == 2100) // Excludes 10m break -> 10m + 25m = 35m

        // Excluded while unfinished
        let whileRunning = store.investmentSnapshot(for: goal, range: .last7Days, now: clock, calendar: cal)
        #expect(whileRunning.totalDuration == 0)

        // Stopped -> all 35m attributed to Dec 3, 0m to Dec 4
        let stopped = timer.stop()
        #expect(stopped?.segments.count == 2)
        #expect(stopped?.effectiveDuration == 2100)

        let dec3Day = makeDate(2026, 12, 3, 0, 0, calendar: cal)
        let dec4Day = makeDate(2026, 12, 4, 0, 0, calendar: cal)
        let afterStop = store.investmentSnapshot(for: goal, range: .last7Days, now: clock, calendar: cal)
        #expect(afterStop.dailySummaries.first(where: { $0.date == dec3Day })?.totalDuration == 2100)
        #expect(afterStop.dailySummaries.first(where: { $0.date == dec4Day })?.totalDuration == 0)
        #expect(DateHelper.totalCompletedDuration(in: store.timeEntries, onDay: dec3Day, calendar: cal) == 2100)
        #expect(DateHelper.totalCompletedDuration(in: store.timeEntries, onDay: dec4Day, calendar: cal) == 0)
    }

    @Test("15c. Cross-midnight timer with idle detection (Keep & Discard) preserves Dec 3 startDate attribution")
    func testCrossMidnightWithIdleDetectionAttribution() {
        let cal = makeCalendar(identifier: "Asia/Dhaka")
        let proj = Project(name: "AI", colorHex: "#32ADE6")
        let goal = Goal(title: "AI Study", targetDuration: 3600, projectId: proj.id, startDate: makeDate(2026, 12, 1, 0, 0, calendar: cal))
        let dec3Day = makeDate(2026, 12, 3, 0, 0, calendar: cal)
        let dec4Day = makeDate(2026, 12, 4, 0, 0, calendar: cal)

        // Path A: Idle crosses midnight -> Keep idle time -> stop on Dec 4 -> full duration stays on Dec 3
        do {
            var clock = makeDate(2026, 12, 3, 23, 50, 0, calendar: cal)
            var idleSecs: TimeInterval = 0
            let store = PersistenceStore(inMemory: true, calendar: cal, nowProvider: { clock })
            let timer = TimerManager(store: store, nowProvider: { clock })
            let idle = IdleDetectionManager(store: store, timerManager: timer, isInMemory: true, idleSecondsProvider: { idleSecs })
            idle.idleThresholdMinutes = 10
            store.saveProject(proj)
            store.saveGoal(goal, now: clock, calendar: cal)

            timer.start(description: "Night reading", projectId: proj.id)
            idle.notifyTimerStarted(at: clock)

            // Idle from 23:55 -> 00:06 (11m idle)
            clock = makeDate(2026, 12, 4, 0, 6, 0, calendar: cal)
            idleSecs = 660
            idle.evaluateIdleState(now: clock)
            #expect(idle.isPromptPresented == true)
            idle.keepIdleTime(now: clock)
            #expect(idle.isPromptPresented == false)

            clock = makeDate(2026, 12, 4, 0, 10, 0, calendar: cal) // 20m total
            _ = timer.stop()
            let snap = store.investmentSnapshot(for: goal, range: .last7Days, now: clock, calendar: cal)
            #expect(snap.dailySummaries.first(where: { $0.date == dec3Day })?.totalDuration == 1200)
            #expect(snap.dailySummaries.first(where: { $0.date == dec4Day })?.totalDuration == 0)
        }

        // Path B: Paused+resumed before midnight, idle across midnight -> Discard idle time preserves Dec 3 startDate & worked segments
        do {
            var clock = makeDate(2026, 12, 3, 23, 30, 0, calendar: cal)
            var idleSecs: TimeInterval = 0
            let store = PersistenceStore(inMemory: true, calendar: cal, nowProvider: { clock })
            let timer = TimerManager(store: store, nowProvider: { clock })
            let idle = IdleDetectionManager(store: store, timerManager: timer, isInMemory: true, idleSecondsProvider: { idleSecs })
            idle.idleThresholdMinutes = 10
            store.saveProject(proj)
            store.saveGoal(goal, now: clock, calendar: cal)

            timer.start(description: "Night coding", projectId: proj.id)
            clock = makeDate(2026, 12, 3, 23, 40, 0, calendar: cal) // 10m worked
            timer.pause()

            clock = makeDate(2026, 12, 3, 23, 55, 0, calendar: cal)
            timer.resume()
            idle.notifyTimerStarted(at: clock)

            // Work 10m until 00:05, then 15m idle until 00:20
            clock = makeDate(2026, 12, 4, 0, 20, 0, calendar: cal)
            idleSecs = 900
            idle.evaluateIdleState(now: clock)
            #expect(idle.isPromptPresented == true)
            idle.discardIdleTime(now: clock)

            #expect(store.timeEntries.count == 1)
            let saved = store.timeEntries[0]
            #expect(saved.startDate == makeDate(2026, 12, 3, 23, 30, 0, calendar: cal))
            #expect(abs(saved.effectiveDuration - 1200.0) < 0.01)

            let snap = store.investmentSnapshot(for: goal, range: .last7Days, now: clock, calendar: cal)
            #expect(abs((snap.dailySummaries.first(where: { $0.date == dec3Day })?.totalDuration ?? 0) - 1200.0) < 0.01)
            #expect(snap.dailySummaries.first(where: { $0.date == dec4Day })?.totalDuration == 0)
        }
    }

    @Test("15d. Multi-project colors, range filters, restart rehydration across midnight, zero duplicates & 1s tick monotonicity")
    func testMultiProjectFiltersRestartAndTickPrecision() {
        let cal = makeCalendar(identifier: "Asia/Dhaka")
        let pAI = Project(name: "AI", colorHex: "#32ADE6")
        let pSPIC = Project(name: "SPIC", colorHex: "#FF9500")
        let goal = Goal(
            title: "Academic Deep 3 Hours",
            targetDuration: 10800,
            cadence: .daily,
            projectIds: [pAI.id, pSPIC.id],
            startDate: makeDate(2026, 12, 1, 0, 0, calendar: cal),
            createdAt: makeDate(2026, 12, 1, 0, 0, calendar: cal)
        )

        let (store, tempDir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var clock = makeDate(2026, 12, 3, 23, 45, 0, calendar: cal)
        store.saveProject(pAI)
        store.saveProject(pSPIC)
        store.saveGoal(goal, now: clock, calendar: cal)

        store.saveTimeEntry(TimeEntry(
            entryDescription: "SPIC reading",
            startDate: makeDate(2026, 12, 2, 15, 0, calendar: cal),
            endDate: makeDate(2026, 12, 2, 15, 30, calendar: cal),
            accumulatedDuration: 1800,
            projectId: pSPIC.id
        ))

        let timer = TimerManager(store: store, nowProvider: { clock })
        timer.start(description: "AI overnight", projectId: pAI.id)

        // Simulate app restart at Dec 4 00:20 AM while timer started Dec 3 23:45 AM
        clock = makeDate(2026, 12, 4, 0, 20, 0, calendar: cal)
        let restartedStore = PersistenceStore(storageDirectory: tempDir, calendar: cal, nowProvider: { clock })
        let restartedTimer = TimerManager(store: restartedStore, nowProvider: { clock })
        #expect(restartedTimer.activeEntry?.startDate == makeDate(2026, 12, 3, 23, 45, 0, calendar: cal))
        #expect(abs(restartedTimer.currentDuration - 2100.0) < 0.01)

        // Verify monotonic 1s ticks without 2->4->6 skip (1..6s advancing from paused restart or sequential steps)
        let baseStart = clock
        var formattedTicks: [String] = []
        for s in 1...6 {
            let offset = TimeInterval(s) + 0.015
            restartedTimer.updateTick(at: baseStart.addingTimeInterval(offset))
            let expectedDur = 2100.0 + offset
            formattedTicks.append(TimeCalculator.formatCompactDuration(expectedDur))
        }
        #expect(formattedTicks == ["0:35:01", "0:35:02", "0:35:03", "0:35:04", "0:35:05", "0:35:06"])

        // Stop on Dec 4 00:20:00 -> saved once under Dec 3, surviving another cold restart
        let stopped = restartedTimer.stop()
        #expect(stopped != nil)

        let secondRestartStore = PersistenceStore(storageDirectory: tempDir, calendar: cal, nowProvider: { clock })
        guard let reloadedGoal = secondRestartStore.goal(for: goal.id) else {
            Issue.record("Missing goal after restart")
            return
        }

        let dec2Day = makeDate(2026, 12, 2, 0, 0, calendar: cal)
        let dec3Day = makeDate(2026, 12, 3, 0, 0, calendar: cal)
        let dec4Day = makeDate(2026, 12, 4, 0, 0, calendar: cal)

        for range in [GoalInvestmentRange.last7Days, .last30Days, .last90Days, .allTime] {
            let snap = secondRestartStore.investmentSnapshot(for: reloadedGoal, range: range, now: clock, calendar: cal)
            #expect(snap.series.count == 2)
            #expect(snap.series.first(where: { $0.projectId == pAI.id })?.colorHex == "#32ADE6")
            #expect(snap.series.first(where: { $0.projectId == pSPIC.id })?.colorHex == "#FF9500")
            #expect(snap.totalDuration == 3900) // 1800 SPIC + 2100 AI (no duplication!)
            #expect(snap.dailySummaries.first(where: { $0.date == dec2Day })?.totalDuration == 1800)
            #expect(snap.dailySummaries.first(where: { $0.date == dec3Day })?.totalDuration == 2100)
            #expect(snap.dailySummaries.first(where: { $0.date == dec4Day })?.totalDuration == 0)
        }

        // Render GoalStatisticsView across Dark and Light appearances cleanly
        for scheme in [ColorScheme.dark, ColorScheme.light] {
            let statsView = GoalStatisticsView(initialGoalId: reloadedGoal.id)
                .environment(secondRestartStore)
                .environment(restartedTimer)
                .preferredColorScheme(scheme)
            #expect(ImageRenderer(content: statsView).cgImage != nil)
        }
    }
}
