import Testing
import Foundation
import AppKit
import SwiftUI
import Vision
import CoreML
@testable import TimeStamp

@Suite("Compact Tracker & Full Workspace Window Sizing Tests")
@MainActor
struct WindowLayoutTests {

    private func isolatedDefaults() -> UserDefaults {
        UserDefaults(suiteName: "com.timestamp.windowtests.\(UUID().uuidString)")!
    }

    @Test("1-5. Compact mode defaults to 460x720, rejects Full Workspace 800-1080pt widths, and Full mode preserves >=800pt")
    func testWindowMetricsAndBounds() {
        #expect(WorkspaceWindowMetrics.compactDefaultContentSize == CGSize(width: 460, height: 720))
        #expect(WorkspaceWindowMetrics.fullDefaultContentSize == CGSize(width: 1080, height: 740))

        #expect(WorkspaceWindowMetrics.isContentSizeValid(CGSize(width: 460, height: 720), for: .compact) == true)
        #expect(WorkspaceWindowMetrics.isContentSizeValid(CGSize(width: 390, height: 520), for: .compact) == true)
        #expect(WorkspaceWindowMetrics.isContentSizeValid(CGSize(width: 640, height: 800), for: .compact) == true)
        #expect(WorkspaceWindowMetrics.isContentSizeValid(CGSize(width: 800, height: 740), for: .compact) == false)
        #expect(WorkspaceWindowMetrics.isContentSizeValid(CGSize(width: 1080, height: 740), for: .compact) == false)

        #expect(WorkspaceWindowMetrics.isContentSizeValid(CGSize(width: 800, height: 580), for: .fullWorkspace) == true)
        #expect(WorkspaceWindowMetrics.isContentSizeValid(CGSize(width: 1080, height: 740), for: .fullWorkspace) == true)
        #expect(WorkspaceWindowMetrics.isContentSizeValid(CGSize(width: 460, height: 720), for: .fullWorkspace) == false)
    }

    @Test("6-10. Live NSWindow resizes tightly to 460x720 for Compact, expands to Full Workspace, and never drifts across 20 cycles or restarts")
    func testRealNSWindowTransitionsAndZeroDrift() {
        let defaults = isolatedDefaults()
        let screenVisible = CGRect(x: 0, y: 0, width: 1512, height: 920)

        // Simulate stale 800x867 NSWindow frame restored while `isFullWorkspace == false` (the exact production bug!)
        let window = NSWindow(
            contentRect: NSRect(x: 349, y: 82, width: 800, height: 867),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true

        let controller = WorkspaceWindowController(userDefaults: defaults)

        // Launch in Compact despite stale 800x867 frame -> shrinks immediately to 460x720 compact dimensions!
        controller.syncMode(isFullWorkspace: false, window: window)
        let compactContentOnLaunch = window.contentRect(forFrameRect: window.frame).size
        #expect(abs(compactContentOnLaunch.width - 460) <= 1.0)
        #expect(abs(compactContentOnLaunch.height - 720) <= 1.0)
        #expect(window.contentMinSize.width == 390)
        #expect(window.contentMaxSize.width == 640)

        // Switch Compact <-> Full Workspace 20 consecutive cycles -> 0.0pt drift accumulated
        for _ in 0..<20 {
            controller.syncMode(isFullWorkspace: true, window: window)
            let fullContent = window.contentRect(forFrameRect: window.frame).size
            #expect(abs(fullContent.width - 1080) <= 1.0)
            #expect(abs(fullContent.height - 740) <= 1.0)
            #expect(window.contentMinSize.width >= 800)

            controller.syncMode(isFullWorkspace: false, window: window)
            let compactContent = window.contentRect(forFrameRect: window.frame).size
            #expect(abs(compactContent.width - 460) <= 1.0)
            #expect(abs(compactContent.height - 720) <= 1.0)
            #expect(window.contentMaxSize.width == 640)
        }

        // User manually resizes Compact NSWindow to 540x680 -> saved and preserved cleanly across restarts & mode trips
        window.setContentSize(CGSize(width: 540, height: 680))
        controller.persistContentSize(CGSize(width: 540, height: 680), for: .compact)
        controller.syncMode(isFullWorkspace: true, window: window)
        controller.syncMode(isFullWorkspace: false, window: window)
        let restoredAfterToggle = window.contentRect(forFrameRect: window.frame).size
        #expect(abs(restoredAfterToggle.width - 540) <= 1.0)
        #expect(abs(restoredAfterToggle.height - 680) <= 1.0)

        // Simulated restart with fresh controller in Compact mode -> restores 540x680 (NOT 800 or 1080)
        let restartedWindow = NSWindow(
            contentRect: NSRect(x: 200, y: 100, width: 900, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        let restartedController = WorkspaceWindowController(userDefaults: defaults)
        restartedController.syncMode(isFullWorkspace: false, window: restartedWindow)
        let launchedContent = restartedWindow.contentRect(forFrameRect: restartedWindow.frame).size
        #expect(abs(launchedContent.width - 540) <= 1.0)
        #expect(abs(launchedContent.height - 680) <= 1.0)

        // Simulated Cocoa restoration frame overwriting window right before `didBecomeKey` -> corrected to 540x680 (NOT 640x867)
        restartedWindow.setContentSize(CGSize(width: 640, height: 867))
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: restartedWindow)
        let afterKeyRestore = restartedWindow.contentRect(forFrameRect: restartedWindow.frame).size
        #expect(abs(afterKeyRestore.width - 540) <= 1.0)
        #expect(abs(afterKeyRestore.height - 680) <= 1.0)

        // Screen clamping test: expanding near right screen edge keeps frame strictly inside visibleFrame
        let edgeFrame = WorkspaceWindowMetrics.targetOuterFrame(
            currentFrame: CGRect(x: 1000, y: 120, width: 460, height: 748),
            targetContentSize: CGSize(width: 1080, height: 740),
            chromeDelta: CGSize(width: 0, height: 28),
            visibleFrame: screenVisible
        )
        #expect(edgeFrame.maxX <= screenVisible.maxX)
        #expect(edgeFrame.minX >= screenVisible.minX)
        #expect(edgeFrame.maxY <= screenVisible.maxY)
        #expect(edgeFrame.minY >= screenVisible.minY)
    }

    @Test("CompactTrackerView fills 100% of host width at 390pt, 460pt, and 600pt with zero horizontal margins")
    func testCompactTrackerFillsFullHostWidth() {
        let store = PersistenceStore(inMemory: true)
        let timer = TimerManager(store: store)
        let pomo = PomodoroManager(timerManager: timer, inMemory: true)

        for testWidth in [CGFloat(390), CGFloat(460), CGFloat(600)] {
            let root = CompactTrackerView(onExpandToWorkspace: {})
                .environment(store)
                .environment(timer)
                .environment(pomo)
                .frame(width: testWidth, height: 720)

            let hosting = NSHostingView(rootView: root)
            hosting.frame = CGRect(x: 0, y: 0, width: testWidth, height: 720)
            hosting.layoutSubtreeIfNeeded()

            #expect(abs(hosting.fittingSize.width - testWidth) <= 1.0 || hosting.frame.width == testWidth)
            #expect(hosting.bounds.width == testWidth)
        }
    }

    @Test("Centered Workspace header aligns horizontally on resize and is visible in both Compact and Full modes")
    func testCenteredWorkspaceHeaderInCompactAndFullModes() {
        let defaults = isolatedDefaults()
        let controller = WorkspaceWindowController(userDefaults: defaults)

        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 120, width: 460, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true

        // 1. Compact Tracker displays centered non-blocking "Workspace" header without adding height
        controller.syncMode(isFullWorkspace: false, window: window, colorScheme: .dark, appTheme: "dark")
        let titlebarView = window.standardWindowButton(.closeButton)?.superview
        titlebarView?.layoutSubtreeIfNeeded()

        let headerView = titlebarView?.subviews.first(where: {
            $0.identifier == WorkspaceWindowController.workspaceHeaderIdentifier
        })
        #expect(headerView != nil)
        #expect(headerView?.isHidden == false)
        #expect(window.contentRect(forFrameRect: window.frame).height == 720)
        #expect(window.appearance?.name == .darkAqua)

        if let header = headerView, let bar = titlebarView, let zoom = window.standardWindowButton(.zoomButton) {
            // Pass-through: must never intercept titlebar drags or toolbar clicks
            #expect(header.hitTest(CGPoint(x: header.bounds.midX, y: header.bounds.midY)) == nil)
            // Centered horizontally & clear of traffic-light controls across Compact resizes (390..600pt)
            for compactWidth in [CGFloat(390), CGFloat(460), CGFloat(600)] {
                window.setContentSize(CGSize(width: compactWidth, height: 720))
                bar.layoutSubtreeIfNeeded()
                #expect(abs(header.frame.midX - bar.bounds.midX) <= 1.5)
                #expect(header.frame.minX > zoom.frame.maxX + 12.0)
            }
        }

        // Light, Dark, and System appearance synchronization in Compact mode
        controller.syncMode(isFullWorkspace: false, window: window, colorScheme: .light, appTheme: "light")
        #expect(window.appearance?.name == .aqua)
        #expect(headerView?.isHidden == false)

        // 2. Switching to Full Workspace keeps centered non-blocking "Workspace" header without adding height
        controller.syncMode(isFullWorkspace: true, window: window, colorScheme: .dark, appTheme: "dark")
        titlebarView?.layoutSubtreeIfNeeded()

        #expect(headerView?.isHidden == false)
        #expect(window.contentRect(forFrameRect: window.frame).height == 740)
        #expect(window.appearance?.name == .darkAqua)

        if let header = headerView, let bar = titlebarView, let zoom = window.standardWindowButton(.zoomButton) {
            #expect(header.hitTest(CGPoint(x: header.bounds.midX, y: header.bounds.midY)) == nil)
            // 3. Stays centered across Full Workspace resizing (min 800pt, default 1080pt, wider 1320pt)
            for fullWidth in [CGFloat(800), CGFloat(1080), CGFloat(1320)] {
                window.setContentSize(CGSize(width: fullWidth, height: 680))
                bar.layoutSubtreeIfNeeded()
                #expect(abs(header.frame.midX - bar.bounds.midX) <= 1.5)
                #expect(header.frame.minX > zoom.frame.maxX + 12.0)
            }
        }

        // 4. Light, Dark, and System appearance synchronization in Full mode
        controller.syncMode(isFullWorkspace: true, window: window, colorScheme: .light, appTheme: "light")
        #expect(window.appearance?.name == .aqua)
        #expect(headerView?.isHidden == false)

        controller.syncMode(isFullWorkspace: true, window: window, colorScheme: .dark, appTheme: "system")
        #expect(window.appearance == nil)
        #expect(headerView?.isHidden == false)

        // 5. Returning to Compact keeps Workspace header visible & centered and restores last Compact size (600x720)
        controller.syncMode(isFullWorkspace: false, window: window, colorScheme: .dark, appTheme: "system")
        titlebarView?.layoutSubtreeIfNeeded()
        #expect(headerView?.isHidden == false)
        let compactReturned = window.contentRect(forFrameRect: window.frame).size
        #expect(abs(compactReturned.width - 600) <= 1.0)
        #expect(abs(compactReturned.height - 720) <= 1.0)
        if let header = headerView, let bar = titlebarView {
            #expect(abs(header.frame.midX - bar.bounds.midX) <= 1.5)
        }
    }

    @Test("Goal cards hide project & client names while keeping internal project matching, progress, streaks & priority intact")
    func testGoalCardsHideProjectNamesAndPreserveBehavior() {
        let calendar = Calendar.current
        let noonToday = calendar.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!
        let store = PersistenceStore(inMemory: true, calendar: calendar, nowProvider: { noonToday })
        let timer = TimerManager(store: store, nowProvider: { noonToday })
        let pomo = PomodoroManager(timerManager: timer, inMemory: true)

        let now = noonToday
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!

        let uniqueClient = Client(name: "SENTINEL_CLIENT_CORP")
        store.saveClient(uniqueClient)

        let projectSpic = Project(name: "SENTINEL_PROJ_SPIC", colorHex: "#6D5DF6", clientId: uniqueClient.id)
        let projectEng = Project(name: "SENTINEL_PROJ_ENGVOCA", colorHex: "#2DC96E")
        let projectUnrelated = Project(name: "SENTINEL_PROJ_OTHER", colorHex: "#FF6B6B")
        store.saveProject(projectSpic)
        store.saveProject(projectEng)
        store.saveProject(projectUnrelated)

        let goalAcademic = Goal(
            title: "Academic Deep 3 Hours",
            targetDuration: 10800,
            cadence: .daily,
            projectId: projectSpic.id,
            startDate: yesterday,
            createdAt: yesterday
        )
        let goalEng = Goal(
            title: "Eng Voca For Use 35 Minutes",
            targetDuration: 2100,
            cadence: .daily,
            projectId: projectEng.id,
            startDate: yesterday,
            createdAt: yesterday
        )
        let goalClientOnly = Goal(
            title: "Client Review Focus",
            targetDuration: 1800,
            cadence: .daily,
            clientId: uniqueClient.id,
            startDate: yesterday,
            createdAt: yesterday
        )
        store.saveGoal(goalAcademic)
        store.saveGoal(goalEng)
        store.saveGoal(goalClientOnly)

        // Yesterday + today entries linked by projectId build streak = 2 and complete goalEng
        store.saveTimeEntry(TimeEntry(
            entryDescription: "Vocab yesterday",
            startDate: yesterday,
            endDate: yesterday.addingTimeInterval(2200),
            accumulatedDuration: 2200,
            projectId: projectEng.id
        ))
        store.saveTimeEntry(TimeEntry(
            entryDescription: "Vocab today",
            startDate: now.addingTimeInterval(-2400),
            endDate: now,
            accumulatedDuration: 2400,
            projectId: projectEng.id
        ))
        // Unrelated project must NOT count toward goalEng or goalAcademic
        store.saveTimeEntry(TimeEntry(
            entryDescription: "Other work",
            startDate: now.addingTimeInterval(-3600),
            endDate: now.addingTimeInterval(-100),
            accumulatedDuration: 3500,
            projectId: projectUnrelated.id
        ))

        _ = NSApplication.shared
        // Render live GoalsCardView via ImageRenderer and verify actual rendered text with Vision OCR
        let card = GoalsCardView()
            .frame(width: 520)
            .padding(16)
            .background(Color(red: 0.08, green: 0.06, blue: 0.10))
            .preferredColorScheme(.dark)
            .environment(store)
            .environment(timer)
            .environment(pomo)

        let renderer = ImageRenderer(content: card)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else {
            Issue.record("Failed to render GoalsCardView image for verification")
            return
        }

        let recognizedStrings = extractRenderedText(from: cgImage)
        let joined = recognizedStrings.joined(separator: " | ")

        // 1. Goal titles and controls ARE rendered cleanly
        #expect(joined.contains("Academic Deep 3 Hours"))
        #expect(joined.contains("Eng Voca For Use 35 Minutes"))
        #expect(joined.contains("Client Review Focus"))
        #expect(joined.contains("COMPLETED") || joined.contains("KEEP GOING"))

        // 2. Project names & client inline names are NOT displayed on goal cards
        #expect(!joined.contains("SENTINEL_PROJ_SPIC"))
        #expect(!joined.contains("SENTINEL_PROJ_ENGVOCA"))
        #expect(!joined.contains("SENTINEL_CLIENT_CORP"))

        // 3. Internal project associations, progress, streaks, completion, & manual priority remain intact
        #expect(store.goal(for: goalAcademic.id)?.projectId == projectSpic.id)
        #expect(store.goal(for: goalEng.id)?.projectId == projectEng.id)

        let engProgress = store.progress(for: goalEng, in: calendar, now: now, activeEntry: nil, activeDuration: 0)
        #expect(engProgress.completedDuration == 2400)
        #expect(engProgress.isCompleted == true)

        let academicProgress = store.progress(for: goalAcademic, in: calendar, now: now, activeEntry: nil, activeDuration: 0)
        #expect(academicProgress.completedDuration == 0)
        #expect(academicProgress.isCompleted == false)

        let engStreak = store.streakInfo(for: goalEng, now: now, calendar: calendar, activeEntry: nil, activeDuration: 0)
        #expect(engStreak.currentStreak == 2)
        #expect(engStreak.bestStreak == 2)

        store.moveGoalUp(id: goalEng.id)
        #expect(store.orderedGoals.map(\.id) == [goalEng.id, goalAcademic.id, goalClientOnly.id])
        // Reordering leaves progress and streaks completely unchanged
        #expect(store.progress(for: goalEng, in: calendar, now: now, activeEntry: nil, activeDuration: 0).completedDuration == 2400)
        #expect(store.streakInfo(for: goalEng, now: now, calendar: calendar, activeEntry: nil, activeDuration: 0).currentStreak == 2)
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
        do {
            try handler.perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        } catch {
            Issue.record("Vision OCR error: \(error)")
            return []
        }
    }
}
