import SwiftUI
import Charts

/// Interactive Multi-Series Daily Time Investment Card embedded inside `GoalStatisticsView`.
///
/// Visualizes tracked investment day-by-day across each qualifying project associated with the goal,
/// reusing exact project colors from `Project.colorHex`, supporting live hover crosshairs & tooltips,
/// click-to-pin date entry inspection, legend filtering, and adaptive date ranges (`Last 7 Days`..`All Time`).
public struct GoalInvestmentChartCardView: View {
    public let goal: Goal

    @Environment(PersistenceStore.self) private var store

    @State private var selectedRange: GoalInvestmentRange
    @State private var selectedSeriesIds: Set<String> = []
    @State private var hoveredBucketDate: Date?
    @State private var pinnedBucketDate: Date?
    @State private var persistedCache = PersistedInvestmentMemoizer()

    public init(
        goal: Goal,
        initialRange: GoalInvestmentRange = .last7Days,
        initialHoveredDate: Date? = nil,
        initialPinnedDate: Date? = nil
    ) {
        self.goal = goal
        self._selectedRange = State(initialValue: initialRange)
        self._hoveredBucketDate = State(initialValue: initialHoveredDate)
        self._pinnedBucketDate = State(initialValue: initialPinnedDate)
    }

    private func buildCurrentSnapshot() -> GoalInvestmentSnapshot {
        let evalNow = store.nowProvider()
        let base = persistedCache.baseData(
            for: goal,
            range: selectedRange,
            selectedSeriesIds: selectedSeriesIds,
            entries: store.timeEntries,
            projects: store.projects,
            calendar: store.defaultCalendar,
            now: evalNow
        )
        return GoalInvestmentCalculator.buildSnapshot(
            from: base,
            activeEntry: nil,
            activeDuration: 0,
            includeLiveTimer: false,
            now: evalNow
        )
    }

    private func activeBucket(in currentSnapshot: GoalInvestmentSnapshot) -> GoalInvestmentDaySummary? {
        guard let targetDate = hoveredBucketDate ?? pinnedBucketDate else { return nil }
        return currentSnapshot.displayBuckets.first(where: { $0.date == targetDate })
    }

    private func pointsBySeries(for currentSnapshot: GoalInvestmentSnapshot) -> [String: [GoalInvestmentPoint]] {
        Dictionary(grouping: currentSnapshot.displayPoints, by: \.seriesId)
    }

    private func yUpperBound(for currentSnapshot: GoalInvestmentSnapshot) -> Double {
        let maxVal = currentSnapshot.displayPoints.map { $0.yValue(in: currentSnapshot.displayUnit) }.max() ?? 0
        switch currentSnapshot.displayUnit {
        case .minutes:
            return max(15.0, ceil((maxVal * 1.18) / 5.0) * 5.0)
        case .hours:
            return max(1.0, ceil((maxVal * 1.18) * 2.0) / 2.0)
        }
    }

    private func xDomainBounds(for currentSnapshot: GoalInvestmentSnapshot) -> ClosedRange<Date>? {
        guard let first = currentSnapshot.displayBuckets.first?.date,
              let last = currentSnapshot.displayBuckets.last?.date else {
            return nil
        }
        let padSeconds: TimeInterval = currentSnapshot.usesWeeklyBuckets ? 86400 * 2.5 : 3600 * 10
        return first.addingTimeInterval(-padSeconds)...last.addingTimeInterval(padSeconds)
    }

    public var body: some View {
        let currentSnapshot = buildCurrentSnapshot()
        let currentActiveBucket = activeBucket(in: currentSnapshot)

        VStack(alignment: .leading, spacing: 10) {
            headerSection(snapshot: currentSnapshot)

            summaryMetricsRow(snapshot: currentSnapshot)

            if !currentSnapshot.series.isEmpty {
                interactiveLegend(snapshot: currentSnapshot)
            }

            if currentSnapshot.isEmpty {
                emptyChartState(range: selectedRange)
            } else {
                chartSection(snapshot: currentSnapshot, activeBucket: currentActiveBucket)
            }

            if let pinnedDate = pinnedBucketDate,
               let pinnedSummary = currentSnapshot.displayBuckets.first(where: { $0.date == pinnedDate }) {
                pinnedDayEntriesDrawer(summary: pinnedSummary)
            }
        }
        .padding(12)
        .background(AppColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppColors.border, lineWidth: 1))
        .animation(.easeInOut(duration: 0.2), value: selectedRange)
        .animation(.easeInOut(duration: 0.2), value: selectedSeriesIds)
        .onChange(of: selectedRange) { _, _ in
            hoveredBucketDate = nil
            pinnedBucketDate = nil
        }
    }

    // MARK: - Header & Date-Range Controls

    @ViewBuilder
    private func headerSection(snapshot: GoalInvestmentSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("DAILY TIME INVESTMENT")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .tracking(0.6)

                    Text(subtitleRangeText(for: snapshot))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary.opacity(0.85))
                }

                Spacer()

                dateRangeSelector
            }
        }
    }

    private var dateRangeSelector: some View {
        HStack(spacing: 2) {
            ForEach(GoalInvestmentRange.allCases) { range in
                let isSelected = (selectedRange == range)
                Button {
                    selectedRange = range
                } label: {
                    Text(range.rawValue)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(isSelected ? AppColors.capsuleActiveThumb : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(isSelected ? AppColors.border.opacity(0.9) : Color.clear, lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityIdentifier("GoalInvestmentRange_\(range.rawValue)")
            }
        }
        .padding(3)
        .background(AppColors.insetBackground)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(AppColors.border.opacity(0.75), lineWidth: 0.8))
    }

    // MARK: - Summary Metrics (Total Investment, Daily Average, Trend)

    @ViewBuilder
    private func summaryMetricsRow(snapshot: GoalInvestmentSnapshot) -> some View {
        HStack(spacing: 10) {
            metricCard(
                label: "TOTAL INVESTMENT",
                value: GoalInvestmentCalculator.formatMetricDuration(snapshot.totalDuration),
                detail: snapshot.series.count == 1
                    ? "1 project"
                    : "\(snapshot.visibleSeries.count) \(snapshot.visibleSeries.count == 1 ? "project" : "projects")",
                valueColor: .primary
            )

            metricCard(
                label: "DAILY AVERAGE",
                value: GoalInvestmentCalculator.formatMetricDuration(snapshot.dailyAverageSeconds),
                detail: "across \(snapshot.calendarDayCount) \(snapshot.calendarDayCount == 1 ? "day" : "days")",
                valueColor: .primary
            )

            metricCard(
                label: "TREND",
                value: snapshot.trend.direction.rawValue,
                detail: snapshot.trend.formattedBadgeText,
                valueColor: trendColor(for: snapshot.trend.direction),
                trendIcon: trendIconName(for: snapshot.trend.direction)
            )
        }
    }

    private func metricCard(
        label: String,
        value: String,
        detail: String,
        valueColor: Color,
        trendIcon: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .tracking(0.5)

            HStack(spacing: 5) {
                if let icon = trendIcon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(valueColor)
                }
                Text(value)
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
            }

            Text(detail)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.insetBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Interactive Color-Synced Project Legend

    @ViewBuilder
    private func interactiveLegend(snapshot: GoalInvestmentSnapshot) -> some View {
        let allIds = snapshot.series.map(\.id)
        let isShowingAll = selectedSeriesIds.isEmpty || selectedSeriesIds.count == allIds.count

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if snapshot.series.count > 1 {
                    Button {
                        selectedSeriesIds.removeAll()
                    } label: {
                        Text("All (\(snapshot.series.count))")
                            .font(.system(size: 10, weight: isShowingAll ? .semibold : .medium))
                            .foregroundStyle(isShowingAll ? Color.primary : Color.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(isShowingAll ? AppColors.secondaryCardBackground : AppColors.insetBackground)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(isShowingAll ? AppColors.togglMagenta.opacity(0.75) : AppColors.border.opacity(0.65), lineWidth: 0.9)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("GoalLegendAllButton")
                }

                ForEach(snapshot.series) { series in
                    let isSelected = isShowingAll || selectedSeriesIds.contains(series.id)
                    Button {
                        guard snapshot.series.count > 1 else { return }
                        selectedSeriesIds = Self.nextSelectedSeriesIds(
                            currentSelection: selectedSeriesIds,
                            toggledId: series.id,
                            allSeriesIds: allIds
                        )
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(series.color)
                                .frame(width: 8, height: 8)
                                .opacity(isSelected ? 1.0 : 0.4)

                            Text(series.name)
                                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                .lineLimit(1)

                            Text(GoalInvestmentCalculator.formatMetricDuration(series.totalDuration))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(isSelected ? AppColors.secondaryCardBackground.opacity(0.85) : AppColors.insetBackground.opacity(0.65))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? series.color.opacity(0.7) : AppColors.border.opacity(0.55), lineWidth: 0.9)
                        )
                        .opacity(isSelected ? 1.0 : 0.6)
                    }
                    .buttonStyle(.plain)
                    .help(snapshot.series.count > 1 ? "Click to filter by \(series.name) or compare selected projects" : series.name)
                    .accessibilityIdentifier("GoalLegendSeries_\(series.name)")
                }
            }
            .padding(.vertical, 1)
        }
    }

    // MARK: - Interactive Multi-Series Swift Chart

    @ViewBuilder
    private func chartSection(snapshot: GoalInvestmentSnapshot, activeBucket: GoalInvestmentDaySummary?) -> some View {
        let groupedPoints = pointsBySeries(for: snapshot)
        let chartYUpperBound = yUpperBound(for: snapshot)
        let chartXDomain = xDomainBounds(for: snapshot)
        let desiredXCount: Int = {
            switch snapshot.range {
            case .last7Days: return 7
            case .last30Days: return 6
            case .last90Days: return 6
            case .allTime: return min(6, max(2, snapshot.displayBuckets.count))
            }
        }()

        ZStack {
            Chart {
                ForEach(snapshot.visibleSeries) { series in
                    let pts = groupedPoints[series.id] ?? []
                    ForEach(pts) { pt in
                        LineMark(
                            x: .value("Date", pt.date),
                            y: .value("Time", pt.yValue(in: snapshot.displayUnit))
                        )
                        .foregroundStyle(by: .value("Series", series.id))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

                        PointMark(
                            x: .value("Date", pt.date),
                            y: .value("Time", pt.yValue(in: snapshot.displayUnit))
                        )
                        .foregroundStyle(by: .value("Series", series.id))
                        .symbol(.circle)
                        .symbolSize(
                            activeBucket?.date == pt.date
                                ? 74
                                : (snapshot.displayBuckets.count > 45 ? 16 : 32)
                        )
                    }
                }

                if let active = activeBucket {
                    RuleMark(x: .value("Selected Date", active.date))
                        .foregroundStyle(AppColors.togglMagenta.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))

                    ForEach(active.breakdowns) { breakdown in
                        let yVal = snapshot.displayUnit == .hours
                            ? (breakdown.durationSeconds / 3600.0)
                            : (breakdown.durationSeconds / 60.0)
                        PointMark(
                            x: .value("Date", active.date),
                            y: .value("Time", yVal)
                        )
                        .foregroundStyle(by: .value("Series", breakdown.seriesId))
                        .symbol(.circle)
                        .symbolSize(145)
                        .opacity(0.28)
                    }
                }
            }
            .chartForegroundStyleScale(
                domain: snapshot.visibleSeries.map(\.id),
                range: snapshot.visibleSeries.map(\.color)
            )
            .chartLegend(.hidden)
            .chartYScale(domain: 0...chartYUpperBound)
            .modifier(OptionalChartXScale(domain: chartXDomain))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7))
                        .foregroundStyle(AppColors.border.opacity(0.5))
                    AxisValueLabel {
                        if let numeric = value.as(Double.self) {
                            Text(formatYAxisValue(numeric, unit: snapshot.displayUnit))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: desiredXCount)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                        .foregroundStyle(AppColors.border.opacity(0.28))
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(formatXAxisDate(date, snapshot: snapshot))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let anchor = proxy.plotFrame {
                        let plotFrame = geo[anchor]
                        ZStack(alignment: .topLeading) {
                            Color.clear
                                .contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let location):
                                        let relX = location.x - plotFrame.minX
                                        guard relX >= -12 && relX <= plotFrame.width + 12 else {
                                            hoveredBucketDate = nil
                                            return
                                        }
                                        let clampedX = min(max(0, relX), plotFrame.width)
                                        if let rawDate = proxy.value(atX: clampedX, as: Date.self),
                                           let nearest = Self.nearestBucketDate(to: rawDate, in: snapshot.displayBuckets) {
                                            hoveredBucketDate = nearest
                                        }
                                    case .ended:
                                        hoveredBucketDate = nil
                                    }
                                }
                                .simultaneousGesture(
                                    SpatialTapGesture().onEnded { value in
                                        let relX = value.location.x - plotFrame.minX
                                        guard relX >= -12 && relX <= plotFrame.width + 12 else { return }
                                        let clampedX = min(max(0, relX), plotFrame.width)
                                        if let rawDate = proxy.value(atX: clampedX, as: Date.self),
                                           let nearest = Self.nearestBucketDate(to: rawDate, in: snapshot.displayBuckets) {
                                            pinnedBucketDate = (pinnedBucketDate == nearest ? nil : nearest)
                                        }
                                    }
                                )

                            if let active = activeBucket,
                               let xOffsetInPlot = proxy.position(forX: active.date) {
                                let crosshairX = plotFrame.minX + xOffsetInPlot
                                let placeOnLeft = crosshairX > plotFrame.midX
                                let tooltipWidth: CGFloat = 208
                                let rawLeftX = placeOnLeft
                                    ? (crosshairX - tooltipWidth - 10)
                                    : (crosshairX + 10)
                                let clampedLeftX = min(
                                    max(plotFrame.minX + 2, rawLeftX),
                                    max(plotFrame.minX + 2, plotFrame.maxX - tooltipWidth - 2)
                                )

                                hoverTooltipCard(for: active, isPinned: pinnedBucketDate == active.date && hoveredBucketDate == nil)
                                    .frame(width: tooltipWidth, alignment: .leading)
                                    .offset(
                                        x: clampedLeftX,
                                        y: plotFrame.minY + 4
                                    )
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
            }
            .frame(height: 176)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .background(AppColors.insetBackground.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppColors.border.opacity(0.65), lineWidth: 0.8)
        )
    }

    // MARK: - Interactive Tooltip

    @ViewBuilder
    private func hoverTooltipCard(for summary: GoalInvestmentDaySummary, isPinned: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(tooltipDateTitle(for: summary))
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.primary)
                Spacer()
                if isPinned {
                    Text("PINNED")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(AppColors.togglMagenta)
                }
            }

            Divider().overlay(AppColors.border.opacity(0.65))

            VStack(alignment: .leading, spacing: 3) {
                ForEach(summary.breakdowns) { breakdown in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(breakdown.color)
                            .frame(width: 7, height: 7)
                        Text(breakdown.name)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(GoalInvestmentCalculator.formatTooltipDuration(breakdown.durationSeconds))
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(breakdown.durationSeconds > 0 ? Color.primary : Color.secondary)
                    }
                }
            }

            Divider().overlay(AppColors.border.opacity(0.65))

            HStack {
                Text("Total investment:")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(GoalInvestmentCalculator.formatTooltipDuration(summary.totalDuration))
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(AppColors.togglMagenta)
            }
        }
        .padding(9)
        .background(AppColors.popoverBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(AppColors.border, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.28), radius: 8, y: 3)
    }

    // MARK: - Pinned Day Entries Drawer

    @ViewBuilder
    private func pinnedDayEntriesDrawer(summary: GoalInvestmentDaySummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("SELECTED: \(tooltipDateTitle(for: summary).uppercased())")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    pinnedBucketDate = nil
                } label: {
                    Text("Clear")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppColors.togglMagenta)
                }
                .buttonStyle(.plain)
            }

            if summary.matchingEntries.isEmpty {
                Text("Zero qualifying investment recorded on this date.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(summary.matchingEntries.prefix(6)) { entry in
                    let project = entry.projectId.flatMap { store.project(for: $0) }
                    let colorHex = project?.colorHex ?? GoalInvestmentCalculator.unassignedColorHex
                    let projName = project?.name ?? GoalInvestmentCalculator.unassignedSeriesName
                    let desc = entry.entryDescription.trimmingCharacters(in: .whitespacesAndNewlines)

                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: colorHex))
                            .frame(width: 7, height: 7)

                        Text(desc.isEmpty ? projName : desc)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)

                        if !desc.isEmpty {
                            Text("· \(projName)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Text(GoalInvestmentCalculator.formatTooltipDuration(entry.effectiveDuration))
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(10)
        .background(AppColors.insetBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(AppColors.border.opacity(0.8), lineWidth: 0.8))
    }

    // MARK: - Empty State

    private func emptyChartState(range: GoalInvestmentRange) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 22))
                .foregroundStyle(.secondary.opacity(0.6))
            Text("No Qualifying Activity")
                .font(.system(size: 12, weight: .semibold))
            Text("No entries matched this goal during \(range.rawValue). Track matching sessions or switch date range.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.vertical, 12)
        .background(AppColors.insetBackground.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Pure Testable Helpers

    /// Selects nearest plotted X-axis bucket to a hovered or tapped date.
    public static func nearestBucketDate(to target: Date, in buckets: [GoalInvestmentDaySummary]) -> Date? {
        buckets.min {
            abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target))
        }?.date
    }

    /// Computes next project filter selection when a user clicks a legend item.
    /// - Single click from `"All"` focuses solely on that project.
    /// - Clicking additional projects builds a comparison set.
    /// - Clicking the last remaining project returns to `"All"` (empty filter set).
    public static func nextSelectedSeriesIds(
        currentSelection: Set<String>,
        toggledId: String,
        allSeriesIds: [String]
    ) -> Set<String> {
        let allSet = Set(allSeriesIds)
        guard allSet.count > 1 else { return [] }

        if currentSelection.isEmpty || currentSelection == allSet {
            return [toggledId]
        }
        var next = currentSelection
        if next.contains(toggledId) {
            next.remove(toggledId)
            return next.isEmpty ? [] : next
        } else {
            next.insert(toggledId)
            return next == allSet ? [] : next
        }
    }

    // MARK: - Formatting & Styling Helpers

    private func subtitleRangeText(for snapshot: GoalInvestmentSnapshot) -> String {
        let lastInclusive = Calendar.current.date(byAdding: .day, value: -1, to: snapshot.rangeEnd) ?? snapshot.rangeStart
        let startStr = Self.compactRangeFormatter.string(from: snapshot.rangeStart)
        let endStr = Self.compactRangeFormatter.string(from: lastInclusive)
        if snapshot.usesWeeklyBuckets {
            return "\(startStr) – \(endStr) • Weekly buckets"
        }
        return "\(startStr) – \(endStr)"
    }

    private func tooltipDateTitle(for summary: GoalInvestmentDaySummary) -> String {
        if summary.isWeeklyAggregated {
            let endInclusive = Calendar.current.date(byAdding: .day, value: -1, to: summary.bucketEndDate) ?? summary.date
            return "\(Self.compactRangeFormatter.string(from: summary.date)) – \(Self.compactRangeFormatter.string(from: endInclusive))"
        }
        return Self.fullTooltipDateFormatter.string(from: summary.date)
    }

    private func formatYAxisValue(_ val: Double, unit: GoalInvestmentDisplayUnit) -> String {
        switch unit {
        case .minutes:
            return "\(Int(round(val)))m"
        case .hours:
            if abs(val - round(val)) < 0.05 {
                return "\(Int(round(val)))h"
            }
            return String(format: "%.1fh", val)
        }
    }

    private func formatXAxisDate(_ date: Date, snapshot: GoalInvestmentSnapshot) -> String {
        if snapshot.usesWeeklyBuckets || snapshot.calendarDayCount > 150 {
            return Self.monthYearShortFormatter.string(from: date)
        }
        return Self.axisDateFormatter.string(from: date)
    }

    private func trendColor(for direction: GoalInvestmentTrendDirection) -> Color {
        switch direction {
        case .improving: return AppColors.success
        case .declining: return AppColors.destructive
        case .stable: return .secondary
        }
    }

    private func trendIconName(for direction: GoalInvestmentTrendDirection) -> String {
        switch direction {
        case .improving: return "arrow.up.right"
        case .declining: return "arrow.down.right"
        case .stable: return "arrow.right"
        }
    }

    private static let axisDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    private static let monthYearShortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM ''yy"
        return f
    }()

    private static let compactRangeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    private static let fullTooltipDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMMM d, yyyy"
        return f
    }()
}

private final class PersistedInvestmentMemoizer {
    private struct CacheKey: Equatable {
        let goal: Goal
        let range: GoalInvestmentRange
        let selectedSeriesIds: Set<String>
        let todayStart: Date
        let completedCount: Int
        let completedSignature: Int
        let projectCount: Int
        let projectSignature: Int
    }

    private var lastKey: CacheKey?
    private var cachedBase: GoalInvestmentCalculator.PersistedBaseData?

    func baseData(
        for goal: Goal,
        range: GoalInvestmentRange,
        selectedSeriesIds: Set<String>,
        entries: [TimeEntry],
        projects: [Project],
        calendar: Calendar,
        now: Date
    ) -> GoalInvestmentCalculator.PersistedBaseData {
        let todayStart = calendar.startOfDay(for: now)

        var completedCount = 0
        var entryHasher = Hasher()
        for entry in entries where entry.endDate != nil {
            completedCount += 1
            entryHasher.combine(entry.id)
            entryHasher.combine(entry.updatedAt)
            entryHasher.combine(entry.startDate)
            entryHasher.combine(entry.endDate)
            entryHasher.combine(entry.accumulatedDuration)
            entryHasher.combine(entry.projectId)
            entryHasher.combine(entry.taskId)
            entryHasher.combine(entry.tagIds)
            entryHasher.combine(entry.isBillable)
            entryHasher.combine(entry.segments.count)
        }

        var projectHasher = Hasher()
        for project in projects {
            projectHasher.combine(project.id)
            projectHasher.combine(project.name)
            projectHasher.combine(project.colorHex)
            projectHasher.combine(project.clientId)
        }

        let key = CacheKey(
            goal: goal,
            range: range,
            selectedSeriesIds: selectedSeriesIds,
            todayStart: todayStart,
            completedCount: completedCount,
            completedSignature: entryHasher.finalize(),
            projectCount: projects.count,
            projectSignature: projectHasher.finalize()
        )

        if let cachedBase, lastKey == key {
            return cachedBase
        }

        let built = GoalInvestmentCalculator.buildPersistedBase(
            for: goal,
            range: range,
            selectedSeriesIds: selectedSeriesIds.isEmpty ? nil : selectedSeriesIds,
            entries: entries,
            projects: projects,
            calendar: calendar,
            todayStart: todayStart,
            now: now
        )
        self.lastKey = key
        self.cachedBase = built
        return built
    }
}

private struct OptionalChartXScale: ViewModifier {
    let domain: ClosedRange<Date>?

    func body(content: Content) -> some View {
        if let domain {
            content.chartXScale(domain: domain)
        } else {
            content
        }
    }
}
