import SwiftUI

/// Comprehensive Goal Consistency & Streak Statistics View.
///
/// Displays genuine persisted & calculated consistency metrics for both active and archived goals:
/// 1. Current Streak (🔥 + cadence unit)
/// 2. Best Streak (🏆 + cadence unit)
/// 3. Success Rate (% or empty state when no closed periods exist)
/// 4. Total Successful Periods & Total Missed Periods
/// 5. Current Period Progress & Status
/// 6. Chronological Visual History Grid + Detailed Period Log (with historical target snapshot)
///
/// Never fabricates sample streaks or mock statistics when history is unavailable.
public struct GoalStatisticsView: View {
    @Environment(PersistenceStore.self) private var store
    @Environment(TimerManager.self) private var timerManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedGoalId: UUID
    @State private var inspectedRecord: GoalPeriodRecord? = nil

    public init(initialGoalId: UUID) {
        self._selectedGoalId = State(initialValue: initialGoalId)
    }

    private var allSelectableGoals: [Goal] {
        store.orderedGoals + store.archivedGoals
    }

    private var selectedGoal: Goal? {
        allSelectableGoals.first { $0.id == selectedGoalId } ?? allSelectableGoals.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider().overlay(AppColors.border)

            if let goal = selectedGoal {
                let tickNow = timerManager.activeEntry != nil ? timerManager.lastTickTimestamp : store.nowProvider()
                let activeDuration = timerManager.activeEntry != nil ? timerManager.currentDuration : 0
                let stats = store.streakInfo(
                    for: goal,
                    now: tickNow,
                    activeEntry: timerManager.activeEntry,
                    activeDuration: activeDuration
                )
                let progress = store.progress(
                    for: goal,
                    now: tickNow,
                    activeEntry: timerManager.activeEntry,
                    activeDuration: activeDuration
                )
                let history = store.recentPeriodHistory(
                    for: goal,
                    limit: 30,
                    now: tickNow,
                    activeEntry: timerManager.activeEntry,
                    activeDuration: activeDuration
                )

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        heroSummaryCard(goal: goal, stats: stats)
                        GoalInvestmentChartCardView(goal: goal)
                            .id(goal.id)
                        currentPeriodCard(goal: goal, progress: progress, outcome: stats.currentPeriodOutcome)
                        historyVisualizationCard(goal: goal, stats: stats, history: history)
                    }
                    .padding(14)
                }

                Divider().overlay(AppColors.border)

                footerBar(goal: goal)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "flame")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary.opacity(0.6))
                    Text("No Goals Configured Yet")
                        .font(AppTypography.subheading)
                    Text("Create a daily, weekday, or weekly goal to begin tracking genuine streak consistency.")
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            }
        }
        .frame(width: 630, height: 720)
        .background(AppColors.background)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("GOAL STATISTICS & STREAKS")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.8)

                if allSelectableGoals.count > 1, let current = selectedGoal {
                    Menu {
                        ForEach(store.orderedGoals) { g in
                            Button {
                                selectedGoalId = g.id
                                inspectedRecord = nil
                            } label: {
                                Text(g.title)
                            }
                        }
                        if !store.archivedGoals.isEmpty {
                            Divider()
                            ForEach(store.archivedGoals) { g in
                                Button {
                                    selectedGoalId = g.id
                                    inspectedRecord = nil
                                } label: {
                                    Text("\(g.title) (Archived)")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(current.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AppColors.insetBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(AppColors.border, lineWidth: 1)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                } else if let g = selectedGoal {
                    Text(g.title)
                        .font(AppTypography.subheading)
                }
            }

            Spacer()

            Button(action: { dismiss() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close statistics")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(AppColors.cardBackground)
    }

    // MARK: - Hero Metrics Card

    @ViewBuilder
    private func heroSummaryCard(goal: Goal, stats: GoalStreakManager.StreakInfo) -> some View {
        let currentUnit = GoalStreakManager.streakUnitLabel(for: goal.cadence, count: stats.currentStreak)
        let bestUnit = GoalStreakManager.streakUnitLabel(for: goal.cadence, count: stats.bestStreak)

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .stroke(AppColors.goalGold, lineWidth: 1.5)
                        .frame(width: 28, height: 28)
                    Image(systemName: goal.iconName)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AppColors.goalGold)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(goal.title)
                            .font(.system(size: 14, weight: .bold))
                            .lineLimit(1)

                        if goal.isArchived {
                            statusTag(text: "ARCHIVED", color: .secondary)
                        } else if let end = goal.endDate,
                                  Calendar.current.startOfDay(for: Date()) > Calendar.current.startOfDay(for: end) {
                            statusTag(text: "ENDED", color: AppColors.warning)
                        }
                    }

                    let subtitleCadence = goal.selectedWeekdaysSummary.map { "\(goal.cadence.rawValue) (\($0))" } ?? goal.cadence.rawValue
                    Text("\(goal.targetType.rawValue) \(DateHelper.formatHumanDuration(goal.targetDuration)) • \(subtitleCadence)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            // Primary Headline Streak Readout (Matches Spec Example)
            HStack(spacing: 12) {
                metricBox(
                    emoji: "🔥",
                    title: "Current streak",
                    value: stats.currentStreak > 0 ? "\(stats.currentStreak) \(currentUnit)" : "0 \(currentUnit)",
                    accentColor: stats.currentStreak > 0 ? Color(hex: "#FF9F0A") : .secondary,
                    isMuted: stats.currentStreak == 0
                )

                metricBox(
                    emoji: "🏆",
                    title: "Best streak",
                    value: stats.bestStreak > 0 ? "\(stats.bestStreak) \(bestUnit)" : "0 \(bestUnit)",
                    accentColor: stats.bestStreak > 0 ? AppColors.goalGold : .secondary,
                    isMuted: stats.bestStreak == 0
                )
            }

            // Secondary Counts Row
            HStack(spacing: 10) {
                compactMetricCell(
                    label: "Success rate",
                    value: stats.totalEvaluated > 0 ? "\(Int((stats.successRate * 100).rounded()))%" : "—"
                )
                compactMetricCell(
                    label: "Successful periods",
                    value: "\(stats.totalSuccessful)",
                    valueColor: stats.totalSuccessful > 0 ? AppColors.success : .primary
                )
                compactMetricCell(
                    label: "Missed periods",
                    value: "\(stats.totalMissed)",
                    valueColor: stats.totalMissed > 0 ? AppColors.destructive : .primary
                )
            }

            if stats.lastSuccessfulPeriod != nil || stats.lastFailedPeriod != nil {
                HStack(spacing: 16) {
                    if let lastWin = stats.lastSuccessfulPeriod {
                        Label("Last hit: \(Self.shortDateFormatter.string(from: lastWin.periodStart))", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AppColors.success)
                    }
                    if let lastFail = stats.lastFailedPeriod {
                        Label("Last miss: \(Self.shortDateFormatter.string(from: lastFail.periodStart))", systemImage: "xmark.circle.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AppColors.destructive)
                    }
                }
            }
        }
        .padding(14)
        .background(AppColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppColors.border, lineWidth: 1))
    }

    // MARK: - Current Period Progress Card

    @ViewBuilder
    private func currentPeriodCard(
        goal: Goal,
        progress: (completedDuration: TimeInterval, percentage: Double, isCompleted: Bool, isOverLimit: Bool),
        outcome: GoalPeriodOutcome
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CURRENT PERIOD PROGRESS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                outcomeBadge(outcome: outcome, goal: goal, progress: progress)
            }

            if outcome == .notApplicable {
                let reason: String = {
                    if goal.isArchived {
                        return "Goal is archived. Historical streaks remain preserved."
                    } else if goal.cadence == .weekdays && Calendar.current.isDateInWeekend(Date()) {
                        return "Weekend pause — weekday streak continues uninterrupted on Monday."
                    } else {
                        return "Outside configured goal active date range."
                    }
                }()
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("\(DateHelper.formatHumanDuration(progress.completedDuration)) / \(goal.targetType.rawValue) \(DateHelper.formatHumanDuration(goal.targetDuration))")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    Spacer()
                    Text("\(Int(min(999, progress.percentage * 100)))%")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(progressBarColor(outcome: outcome, progress: progress))
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(AppColors.insetBackground)
                            .frame(height: 6)

                        RoundedRectangle(cornerRadius: 3)
                            .fill(progressBarColor(outcome: outcome, progress: progress))
                            .frame(width: max(0, min(geo.size.width, geo.size.width * CGFloat(min(1.0, progress.percentage)))), height: 6)
                    }
                }
                .frame(height: 6)

                if goal.targetType == .lessThan && outcome == .inProgress {
                    let remaining = max(0, goal.targetDuration - progress.completedDuration)
                    Text("\(DateHelper.formatHumanDuration(remaining)) buffer remaining — confirmed successful when period closes.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(AppColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppColors.border, lineWidth: 1))
    }

    // MARK: - Period History Visualization Card

    @ViewBuilder
    private func historyVisualizationCard(
        goal: Goal,
        stats: GoalStreakManager.StreakInfo,
        history: [GoalPeriodRecord]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("HISTORICAL PERIOD RESULTS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !history.isEmpty {
                    Text("Last \(history.count) \(history.count == 1 ? "period" : "periods")")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            if stats.totalEvaluated == 0 && history.filter({ $0.actualDuration > 0 }).isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary.opacity(0.6))
                    Text("Insufficient History Yet")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Complete your first \(goal.cadence.displayName) period to populate verified consistency tiles and success rate analytics.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                // Visual Tile Strip (chronological left -> right)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 10), spacing: 5) {
                    ForEach(history) { rec in
                        let isSelected = inspectedRecord?.id == rec.id
                        Button {
                            inspectedRecord = (isSelected ? nil : rec)
                        } label: {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(colorForOutcome(rec.outcome))
                                .frame(height: 20)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(isSelected ? Color.primary : Color.clear, lineWidth: 1.5)
                                )
                                .overlay {
                                    if rec.outcome == .success {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(.white)
                                    } else if rec.outcome.countsAsFailure {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(.white)
                                    } else if rec.outcome == .inProgress {
                                        Circle()
                                            .fill(AppColors.goalGold)
                                            .frame(width: 5, height: 5)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .help("\(Self.shortDateFormatter.string(from: rec.periodStart)): \(DateHelper.formatHumanDuration(rec.actualDuration)) / \(rec.targetType.rawValue) \(DateHelper.formatHumanDuration(rec.targetDuration)) (\(outcomeLabel(rec.outcome)))")
                    }
                }

                // Legend
                HStack(spacing: 12) {
                    legendItem(color: AppColors.success, label: "Success")
                    legendItem(color: AppColors.destructive, label: "Missed / Over")
                    legendItem(color: AppColors.goalGold.opacity(0.28), label: "In Progress")
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

                Divider().overlay(AppColors.border.opacity(0.6))

                // Detailed chronological list (most recent first)
                VStack(spacing: 6) {
                    ForEach(history.reversed().prefix(12)) { rec in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(dotColorForOutcome(rec.outcome))
                                .frame(width: 7, height: 7)

                            Text(periodLabel(for: rec))
                                .font(.system(size: 11, weight: .medium))
                                .frame(width: 115, alignment: .leading)

                            Text("\(DateHelper.formatHumanDuration(rec.actualDuration)) / \(rec.targetType.rawValue) \(DateHelper.formatHumanDuration(rec.targetDuration))")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)

                            if rec.goalConfigVersion > 1 {
                                Text("v\(rec.goalConfigVersion)")
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(AppColors.insetBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: 3))
                            }

                            Spacer()

                            Text(outcomeLabel(rec.outcome))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(textColorForOutcome(rec.outcome))
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 6)
                        .background(inspectedRecord?.id == rec.id ? AppColors.secondaryCardBackground : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
        }
        .padding(14)
        .background(AppColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppColors.border, lineWidth: 1))
    }

    // MARK: - Footer

    @ViewBuilder
    private func footerBar(goal: Goal) -> some View {
        HStack {
            if goal.isArchived {
                Button {
                    store.unarchiveGoal(id: goal.id)
                } label: {
                    Label("Restore Goal", systemImage: "arrow.uturn.backward.circle")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    store.archiveGoal(id: goal.id)
                } label: {
                    Label("Archive Goal", systemImage: "archivebox")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .help("Archive goal while preserving all streak history")
            }

            Spacer()

            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
                .tint(AppColors.togglMagenta)
        }
        .padding(14)
        .background(AppColors.cardBackground)
    }

    // MARK: - UI Helpers

    private func statusTag(text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    private func metricBox(emoji: String, title: String, value: String, accentColor: Color, isMuted: Bool) -> some View {
        HStack(spacing: 10) {
            Text(emoji)
                .font(.system(size: 20))
                .opacity(isMuted ? 0.45 : 1.0)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(isMuted ? Color.secondary : accentColor)
            }
            Spacer()
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(AppColors.insetBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func compactMetricCell(label: String, value: String, valueColor: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .foregroundStyle(valueColor)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.insetBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func outcomeBadge(
        outcome: GoalPeriodOutcome,
        goal: Goal,
        progress: (completedDuration: TimeInterval, percentage: Double, isCompleted: Bool, isOverLimit: Bool)
    ) -> some View {
        switch outcome {
        case .success:
            statusTag(text: "COMPLETED", color: AppColors.success)
        case .overLimit:
            statusTag(text: "OVER LIMIT", color: AppColors.destructive)
        case .missed:
            statusTag(text: "MISSED", color: AppColors.destructive)
        case .inProgress:
            if goal.targetType == .lessThan {
                statusTag(text: "ON TRACK", color: AppColors.goalGold)
            } else {
                statusTag(text: "IN PROGRESS", color: AppColors.goalGold)
            }
        case .notApplicable:
            statusTag(text: goal.isArchived ? "ARCHIVED" : "PAUSED", color: .secondary)
        }
    }

    private func progressBarColor(
        outcome: GoalPeriodOutcome,
        progress: (completedDuration: TimeInterval, percentage: Double, isCompleted: Bool, isOverLimit: Bool)
    ) -> Color {
        if outcome == .overLimit || progress.isOverLimit { return AppColors.destructive }
        if outcome == .success { return AppColors.success }
        return AppColors.goalGold
    }

    private func colorForOutcome(_ outcome: GoalPeriodOutcome) -> Color {
        switch outcome {
        case .success: return AppColors.success
        case .missed, .overLimit: return AppColors.destructive
        case .inProgress: return AppColors.goalGold.opacity(0.28)
        case .notApplicable: return Color.secondary.opacity(0.2)
        }
    }

    private func dotColorForOutcome(_ outcome: GoalPeriodOutcome) -> Color {
        switch outcome {
        case .success: return AppColors.success
        case .missed, .overLimit: return AppColors.destructive
        case .inProgress: return AppColors.goalGold
        case .notApplicable: return .secondary
        }
    }

    private func textColorForOutcome(_ outcome: GoalPeriodOutcome) -> Color {
        switch outcome {
        case .success: return AppColors.success
        case .missed, .overLimit: return AppColors.destructive
        case .inProgress: return AppColors.goalGold
        case .notApplicable: return .secondary
        }
    }

    private func outcomeLabel(_ outcome: GoalPeriodOutcome) -> String {
        switch outcome {
        case .success: return "Success"
        case .missed: return "Missed"
        case .overLimit: return "Over Limit"
        case .inProgress: return "In Progress"
        case .notApplicable: return "N/A"
        }
    }

    private func legendItem(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(label)
        }
    }

    private func periodLabel(for rec: GoalPeriodRecord) -> String {
        switch rec.cadence {
        case .weekly:
            let endInclusive = Calendar.current.date(byAdding: .day, value: -1, to: rec.periodEnd) ?? rec.periodStart
            return "\(Self.shortDateFormatter.string(from: rec.periodStart)) – \(Self.shortDateFormatter.string(from: endInclusive))"
        case .monthly:
            return Self.monthYearFormatter.string(from: rec.periodStart)
        case .daily, .weekdays:
            return Self.mediumDateFormatter.string(from: rec.periodStart)
        }
    }

    private static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    private static let mediumDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d"
        return f
    }()
}
