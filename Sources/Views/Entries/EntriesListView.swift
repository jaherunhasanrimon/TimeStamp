import SwiftUI

public struct EntriesListView: View {
    @Binding private var externalFilter: EntryFilter
    @State private var localFilter: EntryFilter = .none
    private let isExternalBinding: Bool
    public let isCompact: Bool

    @Environment(PersistenceStore.self) private var store
    @Environment(TimerManager.self) private var timerManager

    @AppStorage("groupSimilarEntries") private var groupSimilarEntries: Bool = true

    @State private var searchText: String = ""
    @State private var expandedGroupIds: Set<String> = []
    @State public var selectedEntryForEdit: TimeEntry?
    @State public var selectedGroupForDescriptionEdit: GroupedEntryItem?
    @State public var isLogSheetPresented: Bool = false
    @State private var showUndoToast: Bool = false
    @State private var undoTimerTask: _Concurrency.Task<Void, Never>? = nil

    public init(
        filter: Binding<EntryFilter>? = nil,
        isCompact: Bool = false,
        initialExpandedGroupIds: Set<String> = [],
        initialSearchText: String = ""
    ) {
        if let filter = filter {
            self._externalFilter = filter
            self.isExternalBinding = true
        } else {
            self._externalFilter = .constant(.none)
            self.isExternalBinding = false
        }
        self.isCompact = isCompact
        self._expandedGroupIds = State(initialValue: initialExpandedGroupIds)
        self._searchText = State(initialValue: initialSearchText)
    }

    private var activeFilterBinding: Binding<EntryFilter> {
        isExternalBinding ? $externalFilter : $localFilter
    }

    private var currentFilter: EntryFilter {
        activeFilterBinding.wrappedValue
    }

    private var filteredEntries: [TimeEntry] {
        Self.filterCompletedEntries(
            entries: store.timeEntries,
            projects: store.projects,
            clients: store.clients,
            tags: store.tags,
            filter: currentFilter,
            searchText: searchText
        )
    }

    /// Pure filtering pipeline shared between live UI and regression tests.
    public static func filterCompletedEntries(
        entries: [TimeEntry],
        projects: [Project],
        clients: [Client],
        tags: [Tag],
        filter: EntryFilter,
        searchText: String
    ) -> [TimeEntry] {
        var result = DateHelper.completedEntries(in: entries)

        switch filter {
        case .none:
            break
        case .project(let projectId):
            result = result.filter { $0.projectId == projectId }
        case .client(let clientId):
            let clientProjectIds = Set(projects.filter { $0.clientId == clientId }.map { $0.id })
            result = result.filter { entry in
                guard let pId = entry.projectId else { return false }
                return clientProjectIds.contains(pId)
            }
        case .tag(let tagId):
            result = result.filter { $0.tagIds.contains(tagId) }
        case .billableOnly:
            result = result.filter { $0.isBillable }
        case .nonBillableOnly:
            result = result.filter { !$0.isBillable }
        }

        let q = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            result = result.filter { entry in
                if entry.entryDescription.lowercased().contains(q) { return true }
                if let pId = entry.projectId, let proj = projects.first(where: { $0.id == pId }) {
                    if proj.name.lowercased().contains(q) { return true }
                    if let cId = proj.clientId, let client = clients.first(where: { $0.id == cId }),
                       client.name.lowercased().contains(q) { return true }
                }
                for tagId in entry.tagIds {
                    if let tag = tags.first(where: { $0.id == tagId }),
                       tag.name.lowercased().contains(q) { return true }
                }
                return false
            }
        }

        return result
    }

    private var dayGroups: [DayGroup] {
        DateHelper.groupEntriesByDay(filteredEntries, calendar: store.defaultCalendar)
    }

    private var filterDescription: String {
        switch currentFilter {
        case .none:
            return ""
        case .project(let id):
            let name = store.projects.first(where: { $0.id == id })?.name ?? "Project"
            return "Project: \(name)"
        case .client(let id):
            let name = store.clients.first(where: { $0.id == id })?.name ?? "Client"
            return "Client: \(name)"
        case .tag(let id):
            let name = store.tags.first(where: { $0.id == id })?.name ?? "Tag"
            return "Tag: #\(name)"
        case .billableOnly:
            return "Billable Only"
        case .nonBillableOnly:
            return "Non-Billable Only"
        }
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if !isCompact {
                    fullToolbarHeader
                } else if !DateHelper.completedEntries(in: store.timeEntries).isEmpty {
                    compactFilterStrip
                }

                // Active Filter Pill Bar
                if currentFilter != .none {
                    HStack {
                        HStack(spacing: AppSpacing.xs) {
                            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(AppColors.brandAccent)

                            Text(filterDescription)
                                .font(AppTypography.caption)
                                .foregroundStyle(.primary)

                            Button {
                                activeFilterBinding.wrappedValue = .none
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .padding(2)
                            }
                            .buttonStyle(.plain)
                            .help("Clear filter")
                        }
                        .padding(.horizontal, AppSpacing.sm)
                        .padding(.vertical, 3)
                        .background(AppColors.brandAccent.opacity(0.12))
                        .clipShape(Capsule())

                        Spacer()
                    }
                    .padding(.horizontal, isCompact ? 0 : AppSpacing.lg)
                    .padding(.bottom, AppSpacing.sm)
                }

                // Favorites Strip when starred items exist
                if !store.favoriteEntries.isEmpty && searchText.isEmpty && currentFilter == .none {
                    favoritesBar
                }

                if !isCompact {
                    Divider()
                }

                // List Content (CompactTrackerView wraps us in its own ScrollView)
                if filteredEntries.isEmpty {
                    if !isCompact && !store.orderedGoals.isEmpty {
                        ScrollView {
                            VStack(spacing: AppSpacing.md) {
                                GoalsCardView()
                                emptyStateView
                            }
                            .padding(AppSpacing.lg)
                        }
                    } else {
                        emptyStateView
                    }
                } else if isCompact {
                    dayGroupsStack
                        .padding(.top, 4)
                } else {
                    ScrollView {
                        VStack(spacing: AppSpacing.md) {
                            if !store.orderedGoals.isEmpty {
                                GoalsCardView()
                            }
                            dayGroupsStack
                        }
                        .padding(AppSpacing.lg)
                    }
                }
            }
            .background(AppColors.background)

            // Non-blocking Undo Delete Toast
            if showUndoToast, let deleted = store.lastDeletedEntry {
                HStack(spacing: 12) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("Deleted “\(deleted.entryDescription.isEmpty ? "Time entry" : deleted.entryDescription)”")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                    Button("Undo") {
                        performUndoDelete()
                    }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppColors.togglMagenta)
                    .buttonStyle(.plain)

                    Button {
                        withAnimation { showUndoToast = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(AppColors.secondaryCardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(AppColors.border, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.3), radius: 10, y: 4)
                .padding(.horizontal, isCompact ? 4 : 24)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(item: $selectedEntryForEdit) { entry in
            EntryEditSheet(mode: .edit(entry))
        }
        .sheet(item: $selectedGroupForDescriptionEdit) { group in
            EntryEditSheet(mode: .editGroupDescription(group)) { editedGroup, savedDescription in
                if expandedGroupIds.contains(editedGroup.id) {
                    expandedGroupIds.remove(editedGroup.id)
                    let updatedGroupId = EntryGroupingHelper.groupIdentifier(
                        reportingDay: editedGroup.date,
                        projectId: editedGroup.representative.projectId,
                        description: savedDescription
                    )
                    expandedGroupIds.insert(updatedGroupId)
                }
            }
        }
    }

    @ViewBuilder
    private var fullToolbarHeader: some View {
        HStack(spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Time Entries")
                    .font(AppTypography.heading)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: true, vertical: false)

                Text("\(filteredEntries.count) logged sessions\(currentFilter != .none || !searchText.isEmpty ? " (filtered)" : "")")
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // Search Bar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Search entries...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(AppTypography.body)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(minWidth: 130, idealWidth: 185, maxWidth: 220)
            .background(AppColors.insetBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusSmall))
            .overlay(
                RoundedRectangle(cornerRadius: AppSpacing.radiusSmall)
                    .stroke(AppColors.border, lineWidth: 0.8)
            )

            // Group Similar Toggle
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    groupSimilarEntries.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: groupSimilarEntries ? "rectangle.stack.fill" : "rectangle.stack")
                        .font(.system(size: 11))
                    Text("Group")
                        .font(AppTypography.label)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(groupSimilarEntries ? AppColors.togglMagenta.opacity(0.14) : AppColors.secondaryCardBackground)
                .foregroundStyle(groupSimilarEntries ? AppColors.togglMagenta : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusSmall))
            }
            .buttonStyle(.plain)
            .help("Group similar time entries on the same day")

            filterMenu
                .fixedSize(horizontal: true, vertical: false)

            Button {
                isLogSheetPresented = true
            } label: {
                HStack(spacing: AppSpacing.xs) {
                    Image(systemName: "plus")
                    Text("Log Time")
                }
                .font(AppTypography.label)
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppColors.brandAccent)
            .help("Log past time")
            .sheet(isPresented: $isLogSheetPresented) {
                EntryEditSheet(mode: .manualLog(
                    initialProjectId: timerManager.retainedProjectId,
                    initialTaskId: timerManager.retainedTaskId
                ))
            }
        }
        .padding(.horizontal, AppSpacing.lg)
        .padding(.vertical, AppSpacing.md)
        .background(AppColors.background)
    }

    @ViewBuilder
    private var compactFilterStrip: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Search...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(AppColors.insetBackground)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            Button {
                groupSimilarEntries.toggle()
            } label: {
                Image(systemName: groupSimilarEntries ? "rectangle.stack.fill" : "rectangle.stack")
                    .font(.system(size: 11))
                    .foregroundStyle(groupSimilarEntries ? AppColors.togglMagenta : .secondary)
                    .padding(6)
                    .background(AppColors.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Group similar entries")

            filterMenu
        }
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var filterMenu: some View {
        Menu {
            Button {
                activeFilterBinding.wrappedValue = .none
            } label: {
                if currentFilter == .none {
                    Label("All Entries", systemImage: "checkmark")
                } else {
                    Text("All Entries")
                }
            }

            Divider()
            Text("Billable")
            Button {
                activeFilterBinding.wrappedValue = .billableOnly
            } label: {
                if currentFilter == .billableOnly {
                    Label("Billable Only", systemImage: "checkmark")
                } else {
                    Text("Billable Only")
                }
            }
            Button {
                activeFilterBinding.wrappedValue = .nonBillableOnly
            } label: {
                if currentFilter == .nonBillableOnly {
                    Label("Non-Billable Only", systemImage: "checkmark")
                } else {
                    Text("Non-Billable Only")
                }
            }

            if !store.projects.isEmpty {
                Divider()
                Text("Projects")
                ForEach(store.projects.filter { !$0.isArchived }) { project in
                    Button {
                        activeFilterBinding.wrappedValue = .project(project.id)
                    } label: {
                        if currentFilter == .project(project.id) {
                            Label(project.name, systemImage: "checkmark")
                        } else {
                            Text(project.name)
                        }
                    }
                }
            }

            if !store.clients.isEmpty {
                Divider()
                Text("Clients")
                ForEach(store.clients) { client in
                    Button {
                        activeFilterBinding.wrappedValue = .client(client.id)
                    } label: {
                        if currentFilter == .client(client.id) {
                            Label(client.name, systemImage: "checkmark")
                        } else {
                            Text(client.name)
                        }
                    }
                }
            }

            if !store.tags.isEmpty {
                Divider()
                Text("Tags")
                ForEach(store.tags) { tag in
                    Button {
                        activeFilterBinding.wrappedValue = .tag(tag.id)
                    } label: {
                        if currentFilter == .tag(tag.id) {
                            Label("#\(tag.name)", systemImage: "checkmark")
                        } else {
                            Text("#\(tag.name)")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: AppSpacing.xs) {
                Image(systemName: currentFilter == .none ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .foregroundStyle(currentFilter == .none ? Color.primary : AppColors.togglMagenta)
                if !isCompact {
                    Text("Filter")
                }
            }
            .font(AppTypography.label)
        }
        .menuStyle(.borderedButton)
    }

    @ViewBuilder
    private var favoritesBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(AppColors.goalGold)
                    Text("FAVORITES")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                }

                ForEach(store.favoriteEntries) { fav in
                    let proj = fav.projectId.flatMap { store.project(for: $0) }
                    Button {
                        timerManager.continueEntry(fav)
                    } label: {
                        HStack(spacing: 5) {
                            if let p = proj {
                                Circle()
                                    .fill(Color(hex: p.colorHex))
                                    .frame(width: 6, height: 6)
                            }
                            Text(fav.entryDescription.isEmpty ? (proj?.name ?? "Favorite") : fav.entryDescription)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            Image(systemName: "play.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(AppColors.togglMagenta)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(AppColors.cardBackground)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(AppColors.border, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, isCompact ? 0 : AppSpacing.lg)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var dayGroupsStack: some View {
        LazyVStack(alignment: .leading, spacing: AppSpacing.lg) {
            ForEach(dayGroups) { group in
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    DayGroupHeaderView(date: group.date, totalDuration: group.totalDuration)

                    if groupSimilarEntries {
                        let groupedItems = EntryGroupingHelper.group(
                            group.entries,
                            by: .projectAndDescription,
                            calendar: store.defaultCalendar
                        )
                        VStack(spacing: AppSpacing.xs) {
                            ForEach(groupedItems) { item in
                                if item.isGroup {
                                    groupedEntryRow(item: item)
                                } else {
                                    entryRowView(for: item.representative)
                                }
                            }
                        }
                    } else {
                        VStack(spacing: AppSpacing.xs) {
                            ForEach(group.entries) { entry in
                                entryRowView(for: entry)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func entryRowView(for entry: TimeEntry) -> some View {
        TimeEntryRowView(
            entry: entry,
            onEdit: {
                selectedEntryForEdit = entry
            },
            onDelete: {
                deleteWithUndo(entry: entry)
            }
        )
    }

    @ViewBuilder
    private func groupedEntryRow(item: GroupedEntryItem) -> some View {
        let isExpanded = expandedGroupIds.contains(item.id)
        let toggleExpanded: () -> Void = {
            withAnimation(.easeInOut(duration: 0.15)) {
                if isExpanded {
                    expandedGroupIds.remove(item.id)
                } else {
                    expandedGroupIds.insert(item.id)
                }
            }
        }
        let accentColorHex = item.representative.projectId.flatMap { store.project(for: $0)?.colorHex } ?? "#8E8E93"

        VStack(spacing: 4) {
            GroupedEntryHeaderRow(
                item: item,
                isExpanded: isExpanded,
                onToggleExpand: toggleExpanded,
                onEditDescription: {
                    selectedGroupForDescriptionEdit = item
                },
                onContinue: {
                    timerManager.continueEntry(item.representative)
                }
            )

            if isExpanded {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color(hex: accentColorHex).opacity(0.42))
                        .frame(width: 2)
                        .padding(.vertical, 4)

                    VStack(spacing: 3) {
                        ForEach(item.entries) { subEntry in
                            entryRowView(for: subEntry)
                        }
                    }
                }
                .padding(.leading, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func deleteWithUndo(entry: TimeEntry) {
        withAnimation {
            store.deleteTimeEntry(id: entry.id)
            showUndoToast = true
        }
        undoTimerTask?.cancel()
        undoTimerTask = _Concurrency.Task {
            try? await _Concurrency.Task.sleep(for: .seconds(6))
            guard !_Concurrency.Task.isCancelled else { return }
            await MainActor.run {
                withAnimation {
                    showUndoToast = false
                    store.clearUndoBuffer()
                }
            }
        }
    }

    private func performUndoDelete() {
        undoTimerTask?.cancel()
        withAnimation {
            _ = store.undoLastDelete()
            showUndoToast = false
        }
    }

    private var emptyStateView: some View {
        Group {
            if currentFilter != .none || !searchText.isEmpty {
                TogglEmptyStateView(
                    style: .binoculars(
                        title: "No entries found in the selected period",
                        subtitle: "There's no activity matching your current search or filters.",
                        buttonTitle: "Clear filters",
                        onAction: {
                            searchText = ""
                            activeFilterBinding.wrappedValue = .none
                        }
                    )
                )
            } else {
                TogglEmptyStateView(style: .letsGetTracking)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, isCompact ? 16 : 40)
    }
}

private struct GroupedEntryHeaderRow: View {
    @Environment(PersistenceStore.self) private var store

    let item: GroupedEntryItem
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onEditDescription: () -> Void
    let onContinue: () -> Void

    @State private var isHovered: Bool = false
    @State private var isDescriptionHovered: Bool = false

    private var project: Project? {
        guard let pid = item.representative.projectId else { return nil }
        return store.project(for: pid)
    }

    private var client: Client? {
        guard let p = project, let cid = p.clientId else { return nil }
        return store.client(for: cid)
    }

    var body: some View {
        let desc = item.normalizedDescription
        let uniqueTasks = item.uniqueTaskIds
        let uniqueTags = item.uniqueTagIds

        HStack(spacing: 10) {
            Button(action: onToggleExpand) {
                Text("\(item.count)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(isExpanded ? Color.white : Color.primary)
                    .frame(width: 22, height: 22)
                    .background(isExpanded ? AppColors.togglMagenta : AppColors.secondaryCardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(isExpanded ? Color.clear : AppColors.border.opacity(0.8), lineWidth: 0.7)
                    )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .help(isExpanded ? "Collapse group" : "Expand \(item.count) entries")
            .accessibilityIdentifier("GroupedEntryToggle_\(item.id)")

            VStack(alignment: .leading, spacing: 3) {
                Button(action: onEditDescription) {
                    HStack(spacing: 6) {
                        if desc.isEmpty {
                            Text("+ Add description")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(isDescriptionHovered ? AppColors.togglMagenta : .secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 1.5)
                                .background(
                                    isDescriptionHovered
                                        ? AppColors.togglMagenta.opacity(0.14)
                                        : AppColors.secondaryCardBackground
                                )
                                .clipShape(Capsule())
                                .fixedSize(horizontal: true, vertical: false)
                        } else {
                            Text(desc)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)

                            if isDescriptionHovered || isHovered {
                                Image(systemName: "pencil")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(isDescriptionHovered ? AppColors.togglMagenta : .secondary)
                            }
                        }
                    }
                    .padding(.vertical, 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isDescriptionHovered = hovering
                }
                .help(desc.isEmpty ? "Add description for all \(item.count) entries" : "Edit description for all \(item.count) entries")
                .accessibilityIdentifier("GroupedEntryDescriptionButton_\(item.id)")

                HStack(spacing: 5) {
                    if let proj = project {
                        Circle()
                            .fill(Color(hex: proj.colorHex))
                            .frame(width: 7, height: 7)
                        Text(proj.name)
                            .font(.system(size: 12))
                            .foregroundStyle(Color(hex: proj.colorHex))
                            .lineLimit(1)

                        if uniqueTasks.count == 1, let task = store.task(for: uniqueTasks[0]) {
                            Text("• \(task.name)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if uniqueTasks.count > 1 {
                            Text("• \(uniqueTasks.count) tasks")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }

                        if let client = client {
                            Text("• \(client.name)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text("• No Project")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    if !uniqueTags.isEmpty {
                        ForEach(uniqueTags.prefix(2), id: \.self) { tagId in
                            if let tag = store.tags.first(where: { $0.id == tagId }) {
                                Text("#\(tag.name)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color(hex: tag.colorHex).opacity(0.9))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Color(hex: tag.colorHex).opacity(0.15))
                                    .clipShape(Capsule())
                            }
                        }
                        if uniqueTags.count > 2 {
                            Text("+\(uniqueTags.count - 2)")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                if item.hasAnyFavorite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(AppColors.goalGold)
                }

                if item.hasMixedBillableStatus {
                    Text("$ \(item.billableEntryCount)/\(item.count)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AppColors.billable)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(AppColors.billable.opacity(0.14))
                        .clipShape(Capsule())
                        .help("\(item.billableEntryCount) of \(item.count) entries billable")
                } else if item.billableEntryCount == item.count {
                    Text("$")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AppColors.billable)
                }

                Text(TimeCalculator.formatDuration(item.totalDuration))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Color.primary)

                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary.opacity(0.75))

                if isHovered {
                    Button(action: onContinue) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 22, height: 22)
                            .background(AppColors.togglMagenta)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Continue tracking")
                    .transition(.opacity)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(isHovered ? AppColors.secondaryCardBackground : AppColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isExpanded ? AppColors.togglMagenta.opacity(0.45) : AppColors.border.opacity(0.8), lineWidth: 0.8)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .onTapGesture(perform: onToggleExpand)
        .contextMenu {
            Button(desc.isEmpty ? "Add description..." : "Edit group description...") {
                onEditDescription()
            }
            Button(isExpanded ? "Collapse group" : "Expand group (\(item.count) entries)") {
                onToggleExpand()
            }
            Divider()
            Button("Continue tracking") {
                onContinue()
            }
        }
        .accessibilityIdentifier("GroupedEntryRow_\(item.id)")
    }
}
