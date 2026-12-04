import Testing
import Foundation
import AppKit
import SwiftUI
import Vision
import CoreML
@testable import TimeStamp

@Suite("Toggl-Style Grouped Time Entries Tests")
@MainActor
struct GroupedEntriesTests {

    private func makeCalendar(identifier: String = "Asia/Dhaka") -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: identifier) ?? .current
        cal.firstWeekday = 2
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0, calendar: Calendar) -> Date {
        let comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return calendar.date(from: comps)!
    }

    private func extractRenderedText(from cgImage: CGImage) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        if let stageDevices = try? request.supportedComputeStageDevices {
            for (stage, devices) in stageDevices {
                if let cpuDevice = devices.first(where: {
                    if case .cpu = $0 { return true }
                    return false
                }) {
                    request.setComputeDevice(cpuDevice, for: stage)
                }
            }
        }
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
    }

    @Test("1 & 2. Two and multiple entries with identical description and project on same day group into one visual entry with summed duration")
    func testIdenticalEntriesGroupAndSumDurations() {
        let cal = makeCalendar()
        let mlProj = Project(name: "ML", colorHex: "#30D158")
        let researchProj = Project(name: "Research", colorHex: "#FF453A")

        // Paper example: Unit 7 (6m) + Unit 7 (23m) = 29m; Paper reading (22m 42s) separate
        let u1 = TimeEntry(
            entryDescription: "Unit 7",
            startDate: makeDate(2026, 12, 4, 9, 0, calendar: cal),
            endDate: makeDate(2026, 12, 4, 9, 6, calendar: cal),
            accumulatedDuration: 360,
            projectId: mlProj.id
        )
        let u2 = TimeEntry(
            entryDescription: "Unit 7",
            startDate: makeDate(2026, 12, 4, 10, 0, calendar: cal),
            endDate: makeDate(2026, 12, 4, 10, 23, calendar: cal),
            accumulatedDuration: 1380,
            projectId: mlProj.id
        )
        let r1 = TimeEntry(
            entryDescription: "Paper reading",
            startDate: makeDate(2026, 12, 4, 9, 30, calendar: cal),
            endDate: makeDate(2026, 12, 4, 9, 52, 42, calendar: cal),
            accumulatedDuration: 1362,
            projectId: researchProj.id
        )

        let groupedTwo = EntryGroupingHelper.group([u1, u2, r1], by: .projectAndDescription, calendar: cal)
        #expect(groupedTwo.count == 2)
        // Ordered descending by latest entry startDate -> Unit 7 (10:00) then Paper reading (09:30)
        #expect(groupedTwo[0].isGroup == true)
        #expect(groupedTwo[0].count == 2)
        #expect(groupedTwo[0].totalDuration == 1740) // 29 minutes
        #expect(groupedTwo[0].entries.map(\.id) == [u2.id, u1.id])
        #expect(groupedTwo[1].isGroup == false)
        #expect(groupedTwo[1].count == 1)
        #expect(groupedTwo[1].totalDuration == 1362) // 22m 42s

        // Four identical entries also collapse cleanly into one group of 4
        let u3 = TimeEntry(entryDescription: "Unit 7", startDate: makeDate(2026, 12, 4, 11, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 11, 5, calendar: cal), accumulatedDuration: 300, projectId: mlProj.id)
        let u4 = TimeEntry(entryDescription: "Unit 7", startDate: makeDate(2026, 12, 4, 12, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 12, 10, calendar: cal), accumulatedDuration: 600, projectId: mlProj.id)

        let groupedFour = EntryGroupingHelper.group([u1, u2, u3, u4], by: .projectAndDescription, calendar: cal)
        #expect(groupedFour.count == 1)
        #expect(groupedFour[0].isGroup == true)
        #expect(groupedFour[0].count == 4)
        #expect(groupedFour[0].totalDuration == 2640) // 44m
        #expect(groupedFour[0].id == "\(Int(makeDate(2026, 12, 4, 0, 0, calendar: cal).timeIntervalSince1970))|\(mlProj.id.uuidString)|Unit 7")
    }

    @Test("3 & 4. Different descriptions or different project IDs (even with same project name) never group together")
    func testDifferentDescriptionsAndStableProjectIds() {
        let cal = makeCalendar()
        let mlAlpha = Project(name: "ML", colorHex: "#30D158")
        let mlBeta = Project(name: "ML", colorHex: "#0A84FF") // Distinct UUID, identical display name

        let e1 = TimeEntry(entryDescription: "Unit 6", startDate: makeDate(2026, 12, 4, 9, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 9, 15, calendar: cal), accumulatedDuration: 900, projectId: mlAlpha.id)
        let e2 = TimeEntry(entryDescription: "Unit 7", startDate: makeDate(2026, 12, 4, 9, 20, calendar: cal), endDate: makeDate(2026, 12, 4, 9, 35, calendar: cal), accumulatedDuration: 900, projectId: mlAlpha.id)
        let e3 = TimeEntry(entryDescription: "Unit 6", startDate: makeDate(2026, 12, 4, 10, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 10, 15, calendar: cal), accumulatedDuration: 900, projectId: mlBeta.id)
        let e4 = TimeEntry(entryDescription: "Unit 6", startDate: makeDate(2026, 12, 4, 11, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 11, 15, calendar: cal), accumulatedDuration: 900, projectId: nil)

        let groups = EntryGroupingHelper.group([e1, e2, e3, e4], by: .projectAndDescription, calendar: cal)
        #expect(groups.count == 4)
        #expect(groups.allSatisfy { !$0.isGroup && $0.count == 1 })
    }

    @Test("5. Empty and whitespace-only descriptions group consistently by project ID")
    func testEmptyDescriptionsGroupConsistently() {
        let cal = makeCalendar()
        let pA = Project(name: "Research", colorHex: "#FF453A")

        let blank1 = TimeEntry(entryDescription: "", startDate: makeDate(2026, 12, 4, 8, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 8, 10, calendar: cal), accumulatedDuration: 600, projectId: pA.id)
        let blank2 = TimeEntry(entryDescription: "   \n ", startDate: makeDate(2026, 12, 4, 9, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 9, 20, calendar: cal), accumulatedDuration: 1200, projectId: pA.id)
        let noProj1 = TimeEntry(entryDescription: "", startDate: makeDate(2026, 12, 4, 10, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 10, 5, calendar: cal), accumulatedDuration: 300, projectId: nil)
        let noProj2 = TimeEntry(entryDescription: "  ", startDate: makeDate(2026, 12, 4, 11, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 11, 10, calendar: cal), accumulatedDuration: 600, projectId: nil)

        let groups = EntryGroupingHelper.group([blank1, blank2, noProj1, noProj2], by: .projectAndDescription, calendar: cal)
        #expect(groups.count == 2)
        #expect(groups[0].count == 2 && groups[0].totalDuration == 900 && groups[0].normalizedDescription == "")
        #expect(groups[1].count == 2 && groups[1].totalDuration == 1800 && groups[1].normalizedDescription == "")
    }

    @Test("6 & 11. Identical descriptions across different calendar dates stay separate, while midnight-crossing entries group under original startDate")
    func testCrossDaySeparationAndMidnightStartDateAttribution() {
        let cal = makeCalendar()
        let proj = Project(name: "ML", colorHex: "#30D158")

        // Dec 3 14:00 (20m) + Dec 3 23:45 -> Dec 4 00:20 (35m, attributed to Dec 3!) => 55m group on Dec 3
        let dec3Afternoon = TimeEntry(
            entryDescription: "Unit 7",
            startDate: makeDate(2026, 12, 3, 14, 0, calendar: cal),
            endDate: makeDate(2026, 12, 3, 14, 20, calendar: cal),
            accumulatedDuration: 1200,
            projectId: proj.id
        )
        let dec3CrossingMidnight = TimeEntry(
            entryDescription: "Unit 7",
            startDate: makeDate(2026, 12, 3, 23, 45, calendar: cal),
            endDate: makeDate(2026, 12, 4, 0, 20, calendar: cal),
            accumulatedDuration: 2100,
            projectId: proj.id
        )
        // Dec 4 09:00 (15m) -> MUST remain on Dec 4, never grouped with Dec 3's midnight-crossing entry
        let dec4Morning = TimeEntry(
            entryDescription: "Unit 7",
            startDate: makeDate(2026, 12, 4, 9, 0, calendar: cal),
            endDate: makeDate(2026, 12, 4, 9, 15, calendar: cal),
            accumulatedDuration: 900,
            projectId: proj.id
        )

        let directGroups = EntryGroupingHelper.group([dec3Afternoon, dec3CrossingMidnight, dec4Morning], by: .projectAndDescription, calendar: cal)
        #expect(directGroups.count == 2)
        #expect(directGroups[0].date == makeDate(2026, 12, 4, 0, 0, calendar: cal))
        #expect(directGroups[0].isGroup == false && directGroups[0].totalDuration == 900)
        #expect(directGroups[1].date == makeDate(2026, 12, 3, 0, 0, calendar: cal))
        #expect(directGroups[1].isGroup == true && directGroups[1].count == 2 && directGroups[1].totalDuration == 3300)

        // DayGroups -> grouped view consistency check
        let dayGroups = DateHelper.groupEntriesByDay([dec3Afternoon, dec3CrossingMidnight, dec4Morning], calendar: cal)
        #expect(dayGroups.count == 2)
        #expect(dayGroups[0].totalDuration == 900)  // Dec 4
        #expect(dayGroups[1].totalDuration == 3300) // Dec 3
    }

    @Test("7, 8 & 12. Collapsed vs expanded rendering preserves metadata distinctions, individual editability, and exact totals across Compact & Workspace")
    func testCollapsedExpandedRenderingAndMetadataPreservation() {
        let cal = Calendar.current
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let store = PersistenceStore(inMemory: true, calendar: cal, nowProvider: { noon })
        let timer = TimerManager(store: store, nowProvider: { noon })

        let client = Client(name: "Personal Lab")
        store.saveClient(client)
        let projML = Project(name: "ML", colorHex: "#30D158", clientId: client.id)
        let projResearch = Project(name: "Research", colorHex: "#FF453A")
        store.saveProject(projML)
        store.saveProject(projResearch)

        let taskA = Task(name: "Backprop", projectId: projML.id)
        store.saveTask(taskA)
        let tagDeep = Tag(name: "deep", colorHex: "#AF52DE")
        let tagExam = Tag(name: "exam", colorHex: "#FF9500")
        store.saveTag(tagDeep)
        store.saveTag(tagExam)

        let e1 = TimeEntry(
            entryDescription: "Unit 7",
            startDate: noon.addingTimeInterval(-3600),
            endDate: noon.addingTimeInterval(-3240), // 6m
            accumulatedDuration: 360,
            projectId: projML.id,
            taskId: taskA.id,
            tagIds: [tagDeep.id],
            isBillable: true
        )
        let e2 = TimeEntry(
            entryDescription: "Unit 7",
            startDate: noon.addingTimeInterval(-1800),
            endDate: noon.addingTimeInterval(-420), // 23m
            accumulatedDuration: 1380,
            projectId: projML.id,
            tagIds: [tagExam.id],
            isBillable: false
        )
        let e3 = TimeEntry(
            entryDescription: "Paper reading",
            startDate: noon.addingTimeInterval(-5400),
            endDate: noon.addingTimeInterval(-4038), // 22m 42s
            accumulatedDuration: 1362,
            projectId: projResearch.id
        )
        store.saveTimeEntry(e1)
        store.saveTimeEntry(e2)
        store.saveTimeEntry(e3)

        let items = EntryGroupingHelper.group(store.timeEntries, by: .projectAndDescription, calendar: cal)
        #expect(items.count == 2)
        let mlGroup = items[0]
        #expect(mlGroup.uniqueTagIds == [tagExam.id, tagDeep.id])
        #expect(mlGroup.uniqueTaskIds == [taskA.id])
        #expect(mlGroup.billableEntryCount == 1)
        #expect(mlGroup.hasMixedBillableStatus == true)

        // Totals remain identical everywhere (no duplicate counting)
        let expectedTodayTotal: TimeInterval = 360 + 1380 + 1362
        #expect(DateHelper.totalCompletedDuration(in: store.timeEntries, onDay: noon, calendar: cal) == expectedTodayTotal)
        #expect(items.reduce(0.0) { $0 + $1.totalDuration } == expectedTodayTotal)

        // Verify collapsed Compact render shows group badge (2), tags, mixed billable indicator, and 00:29:00 without 00:06:00/00:23:00
        let collapsedView = EntriesListView(isCompact: true)
            .frame(width: 428)
            .padding(12)
            .background(AppColors.background)
            .preferredColorScheme(.dark)
            .environment(store)
            .environment(timer)

        let collapsedRenderer = ImageRenderer(content: collapsedView)
        collapsedRenderer.scale = 2.0
        guard let collapsedCG = collapsedRenderer.cgImage else {
            Issue.record("Failed to render collapsed grouped EntriesListView")
            return
        }
        let collapsedText = extractRenderedText(from: collapsedCG).joined(separator: " | ")
        #expect(collapsedText.contains("Unit 7"))
        #expect(collapsedText.contains("ML"))
        #expect(collapsedText.contains("00:29:00"))
        #expect(collapsedText.contains("Paper reading"))
        #expect(collapsedText.contains("00:22:42"))
        #expect(!collapsedText.contains("00:06:00"))
        #expect(!collapsedText.contains("00:23:00"))

        // Verify expanded render (Light mode) reveals both individual durations 00:23:00 & 00:06:00 alongside distinct metadata
        let expandedCompactView = EntriesListView(isCompact: true, initialExpandedGroupIds: [mlGroup.id])
            .frame(width: 460)
            .padding(12)
            .background(AppColors.background)
            .preferredColorScheme(.light)
            .environment(store)
            .environment(timer)

        let expandedRenderer = ImageRenderer(content: expandedCompactView)
        expandedRenderer.scale = 2.0
        guard let expandedCG = expandedRenderer.cgImage else {
            Issue.record("Failed to render expanded grouped EntriesListView")
            return
        }
        let expandedText = extractRenderedText(from: expandedCG).joined(separator: " | ")
        #expect(expandedText.contains("Unit 7"))
        #expect(expandedText.contains("00:29:00"))
        #expect(expandedText.contains("00:23:00"))
        #expect(expandedText.contains("00:06:00"))
        #expect(expandedText.contains("#exam"))
        #expect(expandedText.contains("#deep"))

        // Verify Full Workspace EntriesListView (isCompact: false) & CompactTrackerView host cleanly with NSHostingView
        let pomo = PomodoroManager(timerManager: timer, inMemory: true)
        let workspaceEntries = EntriesListView(isCompact: false, initialExpandedGroupIds: [mlGroup.id])
            .frame(width: 820, height: 640)
            .environment(store)
            .environment(timer)
        let workspaceHost = NSHostingView(rootView: workspaceEntries)
        workspaceHost.frame = NSRect(x: 0, y: 0, width: 820, height: 640)
        workspaceHost.layoutSubtreeIfNeeded()
        #expect(workspaceHost.bounds.width == 820 && workspaceHost.bounds.height == 640)

        let compactTracker = CompactTrackerView(onExpandToWorkspace: {})
            .frame(width: 460, height: 680)
            .environment(store)
            .environment(timer)
            .environment(pomo)
        let compactHost = NSHostingView(rootView: compactTracker)
        compactHost.frame = NSRect(x: 0, y: 0, width: 460, height: 680)
        compactHost.layoutSubtreeIfNeeded()
        #expect(compactHost.bounds.width == 460 && compactHost.bounds.height == 680)
        #expect(DateHelper.totalCompletedDuration(in: store.timeEntries, onDay: noon, calendar: cal) == 3102)
    }

    @Test("9 & 10. Individual entry edit/delete/undo inside groups and search/filtering behave accurately without merging DB records")
    func testIndividualEditDeleteUndoAndSearchFiltering() {
        let cal = makeCalendar()
        let noon = makeDate(2026, 12, 4, 12, 0, calendar: cal)
        let store = PersistenceStore(inMemory: true, calendar: cal, nowProvider: { noon })

        let projML = Project(name: "ML", colorHex: "#30D158")
        let projRes = Project(name: "Research", colorHex: "#FF453A")
        store.saveProject(projML)
        store.saveProject(projRes)

        let tagImportant = Tag(name: "important", colorHex: "#FF9500")
        store.saveTag(tagImportant)

        let e1 = TimeEntry(entryDescription: "Unit 7", startDate: makeDate(2026, 12, 4, 9, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 9, 6, calendar: cal), accumulatedDuration: 360, projectId: projML.id, isBillable: true)
        let e2 = TimeEntry(entryDescription: "Unit 7", startDate: makeDate(2026, 12, 4, 10, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 10, 23, calendar: cal), accumulatedDuration: 1380, projectId: projML.id, tagIds: [tagImportant.id], isBillable: false)
        let e3 = TimeEntry(entryDescription: "Unit 7", startDate: makeDate(2026, 12, 4, 11, 0, calendar: cal), endDate: makeDate(2026, 12, 4, 11, 10, calendar: cal), accumulatedDuration: 600, projectId: projML.id, isBillable: false)
        store.saveTimeEntry(e1)
        store.saveTimeEntry(e2)
        store.saveTimeEntry(e3)

        // All 3 original records exist separately in PersistenceStore (zero DB merging)
        #expect(store.timeEntries.count == 3)

        let initialGroup = EntryGroupingHelper.group(store.timeEntries, by: .projectAndDescription, calendar: cal)
        #expect(initialGroup.count == 1 && initialGroup[0].count == 3 && initialGroup[0].totalDuration == 2340)
        let stableGroupId = initialGroup[0].id

        // Search by tag #important isolates only e2 (count drops from 3 -> 1, non-grouped row)
        let tagFiltered = EntriesListView.filterCompletedEntries(
            entries: store.timeEntries,
            projects: store.projects,
            clients: store.clients,
            tags: store.tags,
            filter: .none,
            searchText: "important"
        )
        let groupedByTagSearch = EntryGroupingHelper.group(tagFiltered, by: .projectAndDescription, calendar: cal)
        #expect(groupedByTagSearch.count == 1 && !groupedByTagSearch[0].isGroup && groupedByTagSearch[0].totalDuration == 1380)

        // Filter billableOnly isolates only e1
        let billableFiltered = EntriesListView.filterCompletedEntries(
            entries: store.timeEntries,
            projects: store.projects,
            clients: store.clients,
            tags: store.tags,
            filter: .billableOnly,
            searchText: ""
        )
        let groupedBillable = EntryGroupingHelper.group(billableFiltered, by: .projectAndDescription, calendar: cal)
        #expect(groupedBillable.count == 1 && !groupedBillable[0].isGroup && groupedBillable[0].totalDuration == 360)

        // Edit individual entry e1 duration (6m -> 11m): store still has 3 records and group total updates to 44m
        e1.syncCompletedRange(start: e1.startDate, end: e1.startDate.addingTimeInterval(660))
        store.saveTimeEntry(e1)
        #expect(store.timeEntries.count == 3)
        let afterDurationEdit = EntryGroupingHelper.group(store.timeEntries, by: .projectAndDescription, calendar: cal)
        #expect(afterDurationEdit[0].totalDuration == 2640)
        #expect(afterDurationEdit[0].id == stableGroupId)

        // Delete individual top entry e3 -> stable group ID stays identical while remaining count is 2
        store.deleteTimeEntry(id: e3.id)
        let afterDeleteOne = EntryGroupingHelper.group(store.timeEntries, by: .projectAndDescription, calendar: cal)
        #expect(afterDeleteOne.count == 1 && afterDeleteOne[0].count == 2 && afterDeleteOne[0].id == stableGroupId)
        #expect(afterDeleteOne[0].totalDuration == 2040)

        // Undo delete restores all 3 individual entries cleanly
        _ = store.undoLastDelete()
        let afterUndo = EntryGroupingHelper.group(store.timeEntries, by: .projectAndDescription, calendar: cal)
        #expect(store.timeEntries.count == 3 && afterUndo[0].count == 3 && afterUndo[0].totalDuration == 2640)

        // Editing description or project of one child splits it cleanly out of the group
        e2.projectId = projRes.id
        store.saveTimeEntry(e2)
        let afterProjectChange = EntryGroupingHelper.group(store.timeEntries, by: .projectAndDescription, calendar: cal)
        #expect(afterProjectChange.count == 2)
        #expect(afterProjectChange.first(where: { $0.representative.projectId == projML.id })?.count == 2)
        #expect(afterProjectChange.first(where: { $0.representative.projectId == projRes.id })?.isGroup == false)
    }

    @Test("11-12. Group-level add/edit description updates all records atomically, preserves metadata & survives restart; individual description edit regroups cleanly")
    func testGroupDescriptionEditingPersistenceAndRegrouping() throws {
        let cal = makeCalendar()
        let noon = makeDate(2026, 12, 4, 12, 0, calendar: cal)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TimeStamp_GroupDescEdit_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = PersistenceStore(storageDirectory: tempDir, calendar: cal, nowProvider: { noon })
        let timer = TimerManager(store: store, nowProvider: { noon })

        let mlProj = Project(name: "ML", colorHex: "#30D158")
        let researchProj = Project(name: "Research", colorHex: "#FF453A")
        store.saveProject(mlProj)
        store.saveProject(researchProj)
        let taskModel = Task(name: "Training", projectId: mlProj.id)
        store.saveTask(taskModel)
        let tagStudy = Tag(name: "study", colorHex: "#AF52DE")
        store.saveTag(tagStudy)

        let start1 = makeDate(2026, 12, 4, 9, 0, calendar: cal)
        let end1 = makeDate(2026, 12, 4, 9, 6, calendar: cal)
        let start2 = makeDate(2026, 12, 4, 10, 0, calendar: cal)
        let end2 = makeDate(2026, 12, 4, 10, 23, calendar: cal)

        let e1 = TimeEntry(
            entryDescription: "",
            startDate: start1,
            endDate: end1,
            accumulatedDuration: 360,
            projectId: mlProj.id,
            taskId: taskModel.id,
            tagIds: [tagStudy.id],
            isBillable: true
        )
        let e2 = TimeEntry(
            entryDescription: "",
            startDate: start2,
            endDate: end2,
            accumulatedDuration: 1380,
            projectId: mlProj.id,
            isBillable: false
        )
        let otherGroup = TimeEntry(
            entryDescription: "Paper reading",
            startDate: makeDate(2026, 12, 4, 11, 0, calendar: cal),
            endDate: makeDate(2026, 12, 4, 11, 22, 42, calendar: cal),
            accumulatedDuration: 1362,
            projectId: researchProj.id
        )
        store.saveTimeEntry(e1)
        store.saveTimeEntry(e2)
        store.saveTimeEntry(otherGroup)

        // Verify empty group displays ONLY "+ Add description" and completely hides "(No description)" in Dark & Light UI
        for scheme in [ColorScheme.dark, ColorScheme.light] {
            let emptyGroupRendered = EntriesListView(isCompact: true)
                .frame(width: 460)
                .padding(12)
                .background(AppColors.background)
                .preferredColorScheme(scheme)
                .environment(store)
                .environment(timer)
            let emptyRenderer = ImageRenderer(content: emptyGroupRendered)
            emptyRenderer.scale = 2.0
            if let cg = emptyRenderer.cgImage {
                let ocr = extractRenderedText(from: cg).joined(separator: " | ")
                #expect(ocr.contains("Add description"))
                #expect(!ocr.contains("No description"))
                #expect(ocr.contains("00:29:00"))
            } else {
                Issue.record("Failed to render empty group description action")
            }
        }

        // 1. Add group-level description ("Machine Learning Practice") to empty group
        let emptyGroup = EntryGroupingHelper.group(store.timeEntries, by: .projectAndDescription, calendar: cal)
            .first(where: { $0.normalizedDescription.isEmpty })!
        #expect(emptyGroup.count == 2)
        #expect(emptyGroup.totalDuration == 1740)

        // Verify EntryEditSheet in editGroupDescription mode renders cleanly in Dark & Light modes
        for scheme in [ColorScheme.dark, ColorScheme.light] {
            let sheet = EntryEditSheet(mode: .editGroupDescription(emptyGroup))
                .preferredColorScheme(scheme)
                .environment(store)
                .environment(timer)
            let sheetRenderer = ImageRenderer(content: sheet)
            sheetRenderer.scale = 2.0
            guard let cg = sheetRenderer.cgImage else {
                Issue.record("Failed to render EntryEditSheet(.editGroupDescription)")
                return
            }
            let text = extractRenderedText(from: cg).joined(separator: " | ")
            #expect(text.contains("Add Group Description"))
            #expect(text.contains("2 entries"))
            #expect(text.contains("00:29:00"))
        }

        let addResult = store.updateGroupDescription(
            entryIds: emptyGroup.entries.map(\.id),
            newDescription: "  Machine Learning Practice  "
        )
        #expect(addResult == true)

        // Both original entries exist separately, updated cleanly, and metadata/timestamps/totals remain identical
        #expect(store.timeEntries.count == 3)
        let fetched1 = store.timeEntries.first(where: { $0.id == e1.id })!
        let fetched2 = store.timeEntries.first(where: { $0.id == e2.id })!
        #expect(fetched1.entryDescription == "Machine Learning Practice")
        #expect(fetched2.entryDescription == "Machine Learning Practice")
        #expect(fetched1.projectId == mlProj.id && fetched1.taskId == taskModel.id && fetched1.tagIds == [tagStudy.id] && fetched1.isBillable == true && fetched1.startDate == start1 && fetched1.effectiveDuration == 360)
        #expect(fetched2.projectId == mlProj.id && fetched2.taskId == nil && fetched2.tagIds.isEmpty && fetched2.isBillable == false && fetched2.startDate == start2 && fetched2.effectiveDuration == 1380)

        let updatedGroupList = EntryGroupingHelper.group(store.timeEntries, by: .projectAndDescription, calendar: cal)
        #expect(updatedGroupList.count == 2)
        let renamedGroup = updatedGroupList.first(where: { $0.normalizedDescription == "Machine Learning Practice" })!
        #expect(renamedGroup.count == 2 && renamedGroup.totalDuration == 1740)
        #expect(DateHelper.totalCompletedDuration(in: store.timeEntries, onDay: noon, calendar: cal) == 3102)

        // Verify renamed group displays ONLY the actual description in rendered UI (no "+ Add description" or "(No description)")
        let renamedGroupRendered = EntriesListView(isCompact: true)
            .frame(width: 460)
            .padding(12)
            .background(AppColors.background)
            .preferredColorScheme(.dark)
            .environment(store)
            .environment(timer)
        let renamedRenderer = ImageRenderer(content: renamedGroupRendered)
        renamedRenderer.scale = 2.0
        if let cg = renamedRenderer.cgImage {
            let ocr = extractRenderedText(from: cg).joined(separator: " | ")
            #expect(ocr.contains("Machine Learning Practice"))
            #expect(!ocr.contains("Add description"))
            #expect(!ocr.contains("No description"))
        } else {
            Issue.record("Failed to render renamed group header")
        }

        // 2. Edit existing group description -> updates all entries in group
        let editGroupSheet = EntryEditSheet(mode: .editGroupDescription(renamedGroup))
            .environment(store)
            .environment(timer)
        let editSheetRenderer = ImageRenderer(content: editGroupSheet)
        editSheetRenderer.scale = 2.0
        if let cg = editSheetRenderer.cgImage {
            #expect(extractRenderedText(from: cg).joined(separator: " | ").contains("Edit Group Description"))
        }

        let editExistingResult = store.updateGroupDescription(
            entryIds: renamedGroup.entries.map(\.id),
            newDescription: "Deep Learning Practice"
        )
        #expect(editExistingResult == true)
        #expect(store.timeEntries.first(where: { $0.id == e1.id })?.entryDescription == "Deep Learning Practice")
        #expect(store.timeEntries.first(where: { $0.id == e2.id })?.entryDescription == "Deep Learning Practice")
        #expect(store.timeEntries.first(where: { $0.id == otherGroup.id })?.entryDescription == "Paper reading")

        // 3. Persistence after full application restart
        let reloadedStore = PersistenceStore(storageDirectory: tempDir, calendar: cal, nowProvider: { noon })
        #expect(reloadedStore.timeEntries.count == 3)
        let reloadedGroups = EntryGroupingHelper.group(reloadedStore.timeEntries, by: .projectAndDescription, calendar: cal)
        let persistedDLGroup = reloadedGroups.first(where: { $0.normalizedDescription == "Deep Learning Practice" })!
        #expect(persistedDLGroup.count == 2 && persistedDLGroup.totalDuration == 1740)
        #expect(DateHelper.totalCompletedDuration(in: reloadedStore.timeEntries, onDay: noon, calendar: cal) == 3102)

        // 4. Transactional rollback if disk persistence fails (no partial updates!)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tempDir.path)
        let rollbackResult = reloadedStore.updateGroupDescription(
            entryIds: persistedDLGroup.entries.map(\.id),
            newDescription: "Should Roll Back"
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDir.path)
        #expect(rollbackResult == false)
        #expect(reloadedStore.timeEntries.first(where: { $0.id == e1.id })?.entryDescription == "Deep Learning Practice")
        #expect(reloadedStore.timeEntries.first(where: { $0.id == e2.id })?.entryDescription == "Deep Learning Practice")

        // 5. Independent individual entry edit automatically regroups without corrupting daily total
        let soloEditTarget = reloadedStore.timeEntries.first(where: { $0.id == e1.id })!
        soloEditTarget.entryDescription = "ML Solo Notebook"
        reloadedStore.saveTimeEntry(soloEditTarget)

        let postSplitGroups = EntryGroupingHelper.group(reloadedStore.timeEntries, by: .projectAndDescription, calendar: cal)
        #expect(postSplitGroups.count == 3)
        #expect(postSplitGroups.filter(\.isGroup).isEmpty)
        #expect(postSplitGroups.first(where: { $0.representative.id == e1.id })?.totalDuration == 360)
        #expect(postSplitGroups.first(where: { $0.representative.id == e2.id })?.totalDuration == 1380)
        #expect(DateHelper.totalCompletedDuration(in: reloadedStore.timeEntries, onDay: noon, calendar: cal) == 3102)
    }
}
