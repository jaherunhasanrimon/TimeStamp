import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

private struct GoalRowFramePreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Crisp 6-dot vertical drag grip indicator built with DesignSystem tokens.
private struct GoalDragHandleView: View {
    let priorityNumber: Int
    let isHovered: Bool
    let isDragging: Bool

    var body: some View {
        HStack(spacing: 4) {
            VStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 2.5) {
                        Circle().frame(width: 2.5, height: 2.5)
                        Circle().frame(width: 2.5, height: 2.5)
                    }
                }
            }
            .foregroundStyle(isDragging ? AppColors.togglMagenta : Color.secondary)
            .opacity(isDragging ? 1.0 : (isHovered ? 0.9 : 0.42))

            Text("\(priorityNumber)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(isDragging ? AppColors.togglMagenta : Color.secondary.opacity(0.85))
                .frame(minWidth: 12, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .padding(.trailing, 2)
        .contentShape(Rectangle())
    }
}

/// Toggl Track Collapsible Goals Card with Manual Priority & Drag-and-Drop Reordering.
/// Features:
/// 1. Manual priority display order via `GoalPriorityManager` (`priorityOrder` ascending)
/// 2. Native macOS drag-and-drop vertical reordering with clear insertion indicator & animation
/// 3. Context-menu & keyboard-accessible Move Up / Move Down / Move to Top / Move to Bottom controls
/// 4. Independent live goal progress calculated without modifying or depending on `priorityOrder`
/// 5. KEEP GOING timer launch with accidental-drag guard & duplicate timer prevention
public struct GoalsCardView: View {
    @Environment(PersistenceStore.self) private var store
    @Environment(TimerManager.self) private var timerManager

    @State private var isCollapsed: Bool = false
    @State private var isCreatingGoal: Bool = false
    @State private var goalToEdit: Goal? = nil
    @State private var statsGoalId: UUID? = nil
    @State private var isShowingAllStatsSheet: Bool = false
    @State private var expandedStatsGoalId: UUID? = nil

    // Drag-and-drop state (UI-only, never alters progression state)
    @State private var draggingGoalId: UUID? = nil
    @State private var dragTranslationY: CGFloat = 0
    @State private var targetInsertionIndex: Int? = nil
    @State private var rowFrames: [UUID: CGRect] = [:]
    @State private var hoveredHandleGoalId: UUID? = nil
    @State private var dragSuppressionDeadline: Date = .distantPast
    @FocusState private var focusedHandleGoalId: UUID?

    private static let reorderCoordinateSpace = "GoalsReorderCoordinateSpace"

    public init() {}

    private var orderedGoals: [Goal] {
        store.orderedGoals
    }

    private var completedGoalsCount: Int {
        let activeDuration = timerManager.activeEntry != nil ? timerManager.currentDuration : 0
        return orderedGoals.filter { goal in
            let prog = store.progress(
                for: goal,
                activeEntry: timerManager.activeEntry,
                activeDuration: activeDuration
            )
            if goal.targetType == .lessThan {
                let outcome = store.streakInfo(
                    for: goal,
                    activeEntry: timerManager.activeEntry,
                    activeDuration: activeDuration
                ).currentPeriodOutcome
                return outcome == .success
            }
            return prog.isCompleted
        }.count
    }

    public var body: some View {
        let goals = orderedGoals

        VStack(spacing: 0) {
            // Header: Goals (completed/total) with + and ^ chevron
            HStack {
                Text(goals.isEmpty ? "Goals" : "Goals (\(completedGoalsCount)/\(goals.count))")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.primary)

                Spacer()

                HStack(spacing: 12) {
                    if !goals.isEmpty || !store.archivedGoals.isEmpty {
                        Button(action: {
                            statsGoalId = goals.first?.id ?? store.archivedGoals.first?.id
                            if statsGoalId != nil {
                                isShowingAllStatsSheet = true
                            }
                        }) {
                            Image(systemName: "chart.bar.xaxis")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("View goal streaks & consistency statistics")
                        .accessibilityLabel("View goal streaks and statistics")
                    }

                    // + Button to Add New Goal
                    Button(action: {
                        isCreatingGoal = true
                    }) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColors.togglMagenta)
                    }
                    .buttonStyle(.plain)
                    .help("Create new goal")
                    .accessibilityLabel("Create new goal")

                    // Collapse Chevron Toggle
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isCollapsed.toggle()
                        }
                    }) {
                        Image(systemName: isCollapsed ? "chevron.down" : "chevron.up")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(isCollapsed ? "Expand goals" : "Collapse goals")
                    .accessibilityLabel(isCollapsed ? "Expand goals" : "Collapse goals")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if !isCollapsed {
                if goals.isEmpty {
                    VStack(spacing: 8) {
                        Text("No active goals")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 12) {
                            Button("Add a goal") {
                                isCreatingGoal = true
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColors.togglMagenta)

                            if !store.archivedGoals.isEmpty {
                                Button("View archived (\(store.archivedGoals.count))") {
                                    statsGoalId = store.archivedGoals.first?.id
                                    if statsGoalId != nil {
                                        isShowingAllStatsSheet = true
                                    }
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(goals.enumerated()), id: \.element.id) { index, goal in
                            if index > 0 {
                                Divider()
                                    .overlay(AppColors.border.opacity(0.6))
                            }

                            goalRow(
                                goal: goal,
                                index: index,
                                totalCount: goals.count,
                                orderedGoals: goals
                            )
                            .overlay(alignment: .top) {
                                if activeVisibleInsertionSlot(orderedGoals: goals) == index {
                                    insertionIndicatorLine
                                        .offset(y: index == 0 ? 1 : -1)
                                }
                            }
                            .overlay(alignment: .bottom) {
                                if index == goals.count - 1,
                                   activeVisibleInsertionSlot(orderedGoals: goals) == goals.count {
                                    insertionIndicatorLine
                                        .offset(y: -2)
                                }
                            }
                        }
                    }
                    .coordinateSpace(name: Self.reorderCoordinateSpace)
                    .onPreferenceChange(GoalRowFramePreferenceKey.self) { frames in
                        rowFrames = frames
                    }
                    .animation(.interactiveSpring(response: 0.24, dampingFraction: 0.84), value: goals.map(\.id))
                }
            }
        }
        .background(AppColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppColors.border, lineWidth: 1)
        )
        .sheet(isPresented: $isCreatingGoal) {
            GoalEditorSheet(mode: .create)
        }
        .sheet(item: $goalToEdit) { goal in
            GoalEditorSheet(mode: .edit(goal))
        }
        .sheet(isPresented: $isShowingAllStatsSheet) {
            if let initialId = statsGoalId ?? orderedGoals.first?.id ?? store.archivedGoals.first?.id {
                GoalStatisticsView(initialGoalId: initialId)
            }
        }
        .onDisappear {
            draggingGoalId = nil
            dragTranslationY = 0
            targetInsertionIndex = nil
            hoveredHandleGoalId = nil
        }
    }

    // MARK: - Drag & Insertion Helpers

    private var insertionIndicatorLine: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(AppColors.togglMagenta)
                .frame(width: 6, height: 6)

            Rectangle()
                .fill(AppColors.togglMagenta)
                .frame(height: 2)

            Circle()
                .fill(AppColors.togglMagenta)
                .frame(width: 6, height: 6)
        }
        .padding(.horizontal, 10)
        .allowsHitTesting(false)
    }

    private func activeVisibleInsertionSlot(orderedGoals: [Goal]) -> Int? {
        guard let draggedId = draggingGoalId,
              let slot = targetInsertionIndex,
              let sourceIdx = orderedGoals.firstIndex(where: { $0.id == draggedId }) else {
            return nil
        }
        if slot == sourceIdx || slot == sourceIdx + 1 {
            return nil
        }
        return slot
    }

    private func computeInsertionSlot(forDragging goalId: UUID, translationY: CGFloat, orderedGoals: [Goal]) -> Int {
        guard let sourceFrame = rowFrames[goalId] else {
            return orderedGoals.firstIndex(where: { $0.id == goalId }) ?? 0
        }
        let draggedMidY = sourceFrame.midY + translationY
        for (idx, candidate) in orderedGoals.enumerated() {
            guard let frame = rowFrames[candidate.id] else { continue }
            if draggedMidY < frame.midY {
                return idx
            }
        }
        return orderedGoals.count
    }

    private func makeRowDragGesture(
        for goal: Goal,
        orderedGoals: [Goal],
        minimumDistance: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .named(Self.reorderCoordinateSpace))
            .onChanged { value in
                guard orderedGoals.count > 1 else { return }
                if draggingGoalId == nil {
                    draggingGoalId = goal.id
                    #if canImport(AppKit)
                    NSCursor.closedHand.set()
                    #endif
                }
                guard draggingGoalId == goal.id else { return }
                dragTranslationY = value.translation.height
                dragSuppressionDeadline = Date().addingTimeInterval(0.30)
                targetInsertionIndex = computeInsertionSlot(
                    forDragging: goal.id,
                    translationY: value.translation.height,
                    orderedGoals: orderedGoals
                )
            }
            .onEnded { value in
                guard draggingGoalId == goal.id else { return }
                let finalSlot = computeInsertionSlot(
                    forDragging: goal.id,
                    translationY: value.translation.height,
                    orderedGoals: orderedGoals
                )
                dragSuppressionDeadline = Date().addingTimeInterval(0.20)
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    store.reorderGoal(id: goal.id, toInsertionIndex: finalSlot)
                    draggingGoalId = nil
                    dragTranslationY = 0
                    targetInsertionIndex = nil
                }
                #if canImport(AppKit)
                NSCursor.arrow.set()
                #endif
            }
    }

    // MARK: - Goal Row

    @ViewBuilder
    private func goalRow(
        goal: Goal,
        index: Int,
        totalCount: Int,
        orderedGoals: [Goal]
    ) -> some View {
        let activeDuration = timerManager.activeEntry != nil ? timerManager.currentDuration : 0
        let progress = store.progress(
            for: goal,
            activeEntry: timerManager.activeEntry,
            activeDuration: activeDuration
        )
        let streak = store.streakInfo(
            for: goal,
            activeEntry: timerManager.activeEntry,
            activeDuration: activeDuration
        )
        let isStatsExpanded = (expandedStatsGoalId == goal.id)
        let isMatchingTimerActive = isTimerMatching(goal: goal)
        let isBeingDragged = (draggingGoalId == goal.id)
        let canMoveUp = index > 0
        let canMoveDown = index < totalCount - 1
        let priorityNumber = index + 1

        VStack(spacing: 6) {
            HStack(spacing: 10) {
                // Subtle Drag Handle + Priority Number (Primary Reorder Handle)
                GoalDragHandleView(
                    priorityNumber: priorityNumber,
                    isHovered: hoveredHandleGoalId == goal.id,
                    isDragging: isBeingDragged
                )
                .focusable()
                .focused($focusedHandleGoalId, equals: goal.id)
                .onMoveCommand { direction in
                    switch direction {
                    case .up:
                        if canMoveUp {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                store.moveGoalUp(id: goal.id)
                            }
                        }
                    case .down:
                        if canMoveDown {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                store.moveGoalDown(id: goal.id)
                            }
                        }
                    default:
                        break
                    }
                }
                .onHover { hovering in
                    hoveredHandleGoalId = hovering ? goal.id : (hoveredHandleGoalId == goal.id ? nil : hoveredHandleGoalId)
                    #if canImport(AppKit)
                    if draggingGoalId == nil {
                        if hovering && totalCount > 1 {
                            NSCursor.openHand.set()
                        } else if !hovering {
                            NSCursor.arrow.set()
                        }
                    }
                    #endif
                }
                .highPriorityGesture(makeRowDragGesture(for: goal, orderedGoals: orderedGoals, minimumDistance: 4))
                .help(totalCount > 1 ? "Drag to reorder priority (Up/Down arrows when focused)" : "Priority 1")
                .accessibilityLabel("Priority \(priorityNumber) of \(totalCount), \(goal.title). Drag handle.")
                .accessibilityHint(totalCount > 1 ? "Use Up or Down arrow keys or actions to change priority order" : "")

                // Circular Bronze / Gold / Success / OverLimit Icon Badge
                ZStack {
                    let isConfirmedCompleted = progress.isCompleted && !(goal.targetType == .lessThan && streak.currentPeriodOutcome == .inProgress)
                    let strokeColor: Color = {
                        if progress.isOverLimit {
                            return AppColors.destructive
                        } else if isConfirmedCompleted {
                            return AppColors.success
                        } else {
                            return AppColors.goalGold
                        }
                    }()

                    Circle()
                        .stroke(strokeColor, lineWidth: 1.5)
                        .frame(width: 26, height: 26)

                    let iconImage: String = {
                        if progress.isOverLimit {
                            return "exclamationmark"
                        } else if isConfirmedCompleted {
                            return "checkmark"
                        } else {
                            return goal.iconName
                        }
                    }()

                    Image(systemName: iconImage)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(strokeColor)
                }

                // Title & Duration Progress
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(goal.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)

                        if let pId = goal.projectId, let project = store.project(for: pId) {
                            Circle()
                                .fill(Color(hex: project.colorHex))
                                .frame(width: 6, height: 6)
                            Text(project.name)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if let cId = goal.clientId, let client = store.client(for: cId) {
                            Text("[\(client.name)]")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    let cadenceSuffix: String = {
                        if let summary = goal.selectedWeekdaysSummary {
                            return "\(goal.cadence.rawValue) · \(summary)"
                        }
                        return goal.cadence.rawValue
                    }()

                    Text("\(DateHelper.formatHumanDuration(progress.completedDuration)) / \(goal.targetType.rawValue) \(DateHelper.formatHumanDuration(goal.targetDuration)) (\(cadenceSuffix))")
                        .font(.system(size: 11))
                        .foregroundStyle(progress.isOverLimit ? AppColors.destructive : Color.secondary)
                }

                Spacer(minLength: 4)

                // Compact Streak Badge (🔥 N when active streak > 0, muted empty indicator when 0)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        expandedStatsGoalId = (expandedStatsGoalId == goal.id) ? nil : goal.id
                    }
                } label: {
                    streakBadge(for: goal, streak: streak)
                }
                .buttonStyle(.plain)
                .help(
                    streak.currentStreak > 0
                        ? "Current streak: \(streak.currentStreak) \(GoalStreakManager.streakUnitLabel(for: goal.cadence, count: streak.currentStreak)) (Best: \(streak.bestStreak)) — click to view stats"
                        : "No active streak yet — click to view consistency stats"
                )
                .accessibilityLabel(
                    streak.currentStreak > 0
                        ? "Streak \(streak.currentStreak) \(GoalStreakManager.streakUnitLabel(for: goal.cadence, count: streak.currentStreak))"
                        : "No streak yet"
                )

                // Action Pill: OVER LIMIT, UNDER LIMIT (open less-than), COMPLETED, or KEEP GOING
                if progress.isOverLimit {
                    Text("OVER LIMIT")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(AppColors.destructive)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(AppColors.destructive.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                } else if goal.targetType == .lessThan && streak.currentPeriodOutcome == .inProgress {
                    Text("UNDER LIMIT")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(AppColors.goalGold)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(AppColors.goalGold.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .help("Under ceiling so far — confirmed successful only when period closes")
                } else if progress.isCompleted {
                    Text("COMPLETED")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(AppColors.success)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(AppColors.success.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                } else {
                    Button(action: {
                        // Guard against accidental activation while or right after dragging
                        guard draggingGoalId == nil && Date() >= dragSuppressionDeadline else { return }
                        handleKeepGoing(for: goal)
                    }) {
                        HStack(spacing: 4) {
                            if isMatchingTimerActive && timerManager.isRunning {
                                Circle()
                                    .fill(AppColors.togglMagenta)
                                    .frame(width: 6, height: 6)
                                Text("TRACKING")
                            } else {
                                Text("KEEP GOING")
                            }
                        }
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isMatchingTimerActive ? AppColors.togglMagenta : Color.primary.opacity(0.9))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(isMatchingTimerActive ? AppColors.togglMagenta.opacity(0.14) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .help("Track time for this goal")
                }
            }

            // Progress Bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(AppColors.insetBackground)
                        .frame(height: 3)

                    let fillColor: Color = {
                        if progress.isOverLimit {
                            return AppColors.destructive
                        } else if progress.isCompleted && !(goal.targetType == .lessThan && streak.currentPeriodOutcome == .inProgress) {
                            return AppColors.success
                        } else {
                            return AppColors.goalGold
                        }
                    }()

                    RoundedRectangle(cornerRadius: 2)
                        .fill(fillColor)
                        .frame(width: max(0, min(geo.size.width, geo.size.width * CGFloat(progress.percentage))), height: 3)
                }
            }
            .frame(height: 3)

            // Expandable Inline Streak & Consistency Summary Section
            if isStatsExpanded {
                inlineStatsDrawer(goal: goal, streak: streak)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            isBeingDragged
                ? AppColors.secondaryCardBackground
                : (focusedHandleGoalId == goal.id ? AppColors.secondaryCardBackground.opacity(0.45) : Color.clear)
        )
        .clipShape(RoundedRectangle(cornerRadius: isBeingDragged ? 8 : 0))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isBeingDragged ? AppColors.togglMagenta.opacity(0.65) : Color.clear, lineWidth: 1)
        )
        .shadow(color: isBeingDragged ? Color.black.opacity(0.22) : Color.clear, radius: 8, y: 3)
        .scaleEffect(isBeingDragged ? 1.015 : 1.0)
        .offset(y: isBeingDragged ? dragTranslationY : 0)
        .zIndex(isBeingDragged ? 10 : 0)
        .opacity(draggingGoalId != nil && !isBeingDragged ? 0.92 : 1.0)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: GoalRowFramePreferenceKey.self,
                    value: [goal.id: proxy.frame(in: .named(Self.reorderCoordinateSpace))]
                )
            }
        )
        .simultaneousGesture(makeRowDragGesture(for: goal, orderedGoals: orderedGoals, minimumDistance: 10))
        .contextMenu {
            Button("Track Time (Keep Going)") {
                handleKeepGoing(for: goal)
            }

            Button {
                statsGoalId = goal.id
                isShowingAllStatsSheet = true
            } label: {
                Label("Streak & Statistics...", systemImage: "flame")
            }

            Button("Edit Goal...") {
                goalToEdit = goal
            }

            Divider()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.moveGoalToTop(id: goal.id)
                }
            } label: {
                Label("Move to Top", systemImage: "arrow.up.to.line")
            }
            .disabled(!canMoveUp)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.moveGoalUp(id: goal.id)
                }
            } label: {
                Label("Move Up", systemImage: "arrow.up")
            }
            .disabled(!canMoveUp)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.moveGoalDown(id: goal.id)
                }
            } label: {
                Label("Move Down", systemImage: "arrow.down")
            }
            .disabled(!canMoveDown)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.moveGoalToBottom(id: goal.id)
                }
            } label: {
                Label("Move to Bottom", systemImage: "arrow.down.to.line")
            }
            .disabled(!canMoveDown)

            Divider()

            Button {
                store.archiveGoal(id: goal.id)
            } label: {
                Label("Archive Goal", systemImage: "archivebox")
            }

            Button("Delete Goal", role: .destructive) {
                store.deleteGoal(id: goal.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            if canMoveUp {
                Button("Move \(goal.title) to priority 1") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.moveGoalToTop(id: goal.id)
                    }
                }
                Button("Move \(goal.title) up to priority \(priorityNumber - 1)") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.moveGoalUp(id: goal.id)
                    }
                }
            }
            if canMoveDown {
                Button("Move \(goal.title) down to priority \(priorityNumber + 1)") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.moveGoalDown(id: goal.id)
                    }
                }
                Button("Move \(goal.title) to bottom") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.moveGoalToBottom(id: goal.id)
                    }
                }
            }
        }
    }

    // MARK: - Streak UI Components

    @ViewBuilder
    private func streakBadge(for goal: Goal, streak: GoalStreakManager.StreakInfo) -> some View {
        let isExpanded = (expandedStatsGoalId == goal.id)
        if streak.currentStreak > 0 {
            HStack(spacing: 3) {
                Text("🔥")
                    .font(.system(size: 10))
                Text("\(streak.currentStreak)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(hex: "#FF9F0A"))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color(hex: "#FF9F0A").opacity(isExpanded ? 0.22 : 0.13))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color(hex: "#FF9F0A").opacity(isExpanded ? 0.65 : 0.35), lineWidth: 0.8)
            )
        } else {
            HStack(spacing: 3) {
                Image(systemName: "flame")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary.opacity(0.65))
                Text("0")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.8))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(AppColors.insetBackground.opacity(isExpanded ? 1.0 : 0.75))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(AppColors.border.opacity(isExpanded ? 1.0 : 0.6), lineWidth: 0.8)
            )
        }
    }

    @ViewBuilder
    private func inlineStatsDrawer(goal: Goal, streak: GoalStreakManager.StreakInfo) -> some View {
        let activeDuration = timerManager.activeEntry != nil ? timerManager.currentDuration : 0
        let recent = store.recentPeriodHistory(
            for: goal,
            limit: 14,
            activeEntry: timerManager.activeEntry,
            activeDuration: activeDuration
        )
        let currentUnit = GoalStreakManager.streakUnitLabel(for: goal.cadence, count: streak.currentStreak)
        let bestUnit = GoalStreakManager.streakUnitLabel(for: goal.cadence, count: streak.bestStreak)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("🔥 \(streak.currentStreak) \(currentUnit)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(streak.currentStreak > 0 ? Color(hex: "#FF9F0A") : .secondary)

                Text("🏆 Best: \(streak.bestStreak) \(bestUnit)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    statsGoalId = goal.id
                    isShowingAllStatsSheet = true
                } label: {
                    HStack(spacing: 3) {
                        Text("History")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppColors.togglMagenta)
                }
                .buttonStyle(.plain)
            }

            if streak.totalEvaluated == 0 && recent.filter({ $0.actualDuration > 0 }).isEmpty {
                Text("No completed periods yet — complete your first period to build consistency history.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 12) {
                    Text("Rate: \(streak.totalEvaluated > 0 ? "\(Int((streak.successRate * 100).rounded()))%" : "—")")
                    Text("Won: \(streak.totalSuccessful)")
                        .foregroundStyle(AppColors.success)
                    Text("Missed: \(streak.totalMissed)")
                        .foregroundStyle(streak.totalMissed > 0 ? AppColors.destructive : .secondary)
                    Spacer()
                }
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)

                HStack(spacing: 3) {
                    ForEach(recent) { rec in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(miniBlockColor(for: rec.outcome))
                            .frame(height: 6)
                    }
                }
            }
        }
        .padding(8)
        .background(AppColors.insetBackground.opacity(0.8))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(AppColors.border.opacity(0.7), lineWidth: 0.8)
        )
    }

    private func miniBlockColor(for outcome: GoalPeriodOutcome) -> Color {
        switch outcome {
        case .success: return AppColors.success
        case .missed, .overLimit: return AppColors.destructive
        case .inProgress: return AppColors.goalGold.opacity(0.38)
        case .notApplicable: return Color.secondary.opacity(0.22)
        }
    }

    private func isTimerMatching(goal: Goal) -> Bool {
        guard let active = timerManager.activeEntry else { return false }
        return store.entryMatchesGoal(
            entry: active,
            projectId: goal.projectId,
            projectIds: goal.effectiveProjectIds,
            clientId: goal.clientId,
            taskId: goal.taskId,
            tagIds: goal.tagIds,
            billableFilter: goal.billableFilter
        )
    }

    private func handleKeepGoing(for goal: Goal) {
        if let active = timerManager.activeEntry {
            let matches = store.entryMatchesGoal(
                entry: active,
                projectId: goal.projectId,
                projectIds: goal.effectiveProjectIds,
                clientId: goal.clientId,
                taskId: goal.taskId,
                tagIds: goal.tagIds,
                billableFilter: goal.billableFilter
            )

            if matches {
                // If paused, resume it
                if timerManager.isPaused {
                    timerManager.resume()
                }
                // Already tracking this goal; prevent duplicate sessions
                return
            } else {
                // Different timer running: stop and switch to this goal
                _ = timerManager.stop()
            }
        }

        // Start new timer associated with this goal
        timerManager.start(
            description: goal.title,
            projectId: goal.effectiveProjectIds.first,
            taskId: goal.taskId,
            tagIds: goal.tagIds,
            isBillable: (goal.billableFilter == .billableOnly)
        )
    }
}
