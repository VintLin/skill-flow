import AppKit
import SwiftUI

struct VirtualGroupOrganizerLeafKey: Hashable, Sendable {
    let sourceId: String
    let relativePath: String
}

struct VirtualGroupOrganizerSelectedMember: Identifiable, Equatable, Sendable {
    var id: String { "\(source.sourceId)::\(leaf.relativePath)::\(leaf.id)" }
    let source: VirtualGroupCatalogSource
    let leaf: VirtualGroupCatalogLeaf
    let isFromWholeSource: Bool
}

struct VirtualGroupOrganizerDraft: Equatable, Sendable {
    var groupId: String?
    var displayName: String
    var wholeSourceIds: Set<String>
    var includedLeafKeys: Set<VirtualGroupOrganizerLeafKey>
    var excludedOriginLeafKeys: Set<VirtualGroupOrganizerLeafKey>
    var preservedMissingLeafKeys: Set<VirtualGroupOrganizerLeafKey>
    var includeExceptions: Bool

    init(
        groupId: String? = nil,
        displayName: String = "",
        wholeSourceIds: Set<String> = [],
        includedLeafKeys: Set<VirtualGroupOrganizerLeafKey> = [],
        excludedOriginLeafKeys: Set<VirtualGroupOrganizerLeafKey> = [],
        preservedMissingLeafKeys: Set<VirtualGroupOrganizerLeafKey> = [],
        includeExceptions: Bool = false
    ) {
        self.groupId = groupId
        self.displayName = displayName
        self.wholeSourceIds = wholeSourceIds
        self.includedLeafKeys = includedLeafKeys
        self.excludedOriginLeafKeys = excludedOriginLeafKeys
        self.preservedMissingLeafKeys = preservedMissingLeafKeys
        self.includeExceptions = includeExceptions
    }

    static func emptyNew() -> VirtualGroupOrganizerDraft {
        VirtualGroupOrganizerDraft(groupId: nil, displayName: "")
    }

    static func from(group: VirtualGroupRecordPayload, catalog: VirtualGroupCatalogPayload) -> VirtualGroupOrganizerDraft {
        var wholeSources = Set<String>()
        var included = Set<VirtualGroupOrganizerLeafKey>()
        var excluded = Set<VirtualGroupOrganizerLeafKey>()
        var preservedMissing = Set<VirtualGroupOrganizerLeafKey>()

        for source in catalog.sources where source.eligible {
            let isWhole = source.rule?.defaultGroupId == group.id
            if isWhole {
                wholeSources.insert(source.sourceId)
            }
            let visiblePaths = Set(source.leafs.map(\.relativePath))
            for leaf in source.leafs {
                let key = VirtualGroupOrganizerLeafKey(sourceId: source.sourceId, relativePath: leaf.relativePath)
                if leaf.ownerGroupId == group.id {
                    included.insert(key)
                } else if isWhole {
                    // Explicitly excluded or owned by another group; keep out unless user re-selects.
                    if let explicitOwner = source.rule?.leafOwners[leaf.relativePath], explicitOwner == nil {
                        excluded.insert(key)
                    }
                }
            }
            for (relativePath, ownerGroupId) in source.rule?.leafOwners ?? [:] {
                if ownerGroupId == group.id, !visiblePaths.contains(relativePath) {
                    preservedMissing.insert(
                        VirtualGroupOrganizerLeafKey(sourceId: source.sourceId, relativePath: relativePath)
                    )
                }
            }
        }

        return VirtualGroupOrganizerDraft(
            groupId: group.id,
            displayName: group.displayName,
            wholeSourceIds: wholeSources,
            includedLeafKeys: included,
            excludedOriginLeafKeys: excluded,
            preservedMissingLeafKeys: preservedMissing,
            includeExceptions: false
        )
    }

    func isWholeSourceSelected(_ sourceId: String) -> Bool {
        wholeSourceIds.contains(sourceId)
    }

    func isLeafSelected(
        _ leaf: VirtualGroupCatalogLeaf,
        in source: VirtualGroupCatalogSource
    ) -> Bool {
        let key = VirtualGroupOrganizerLeafKey(sourceId: source.sourceId, relativePath: leaf.relativePath)
        if excludedOriginLeafKeys.contains(key) {
            return false
        }
        if includedLeafKeys.contains(key) {
            return true
        }
        if wholeSourceIds.contains(source.sourceId) {
            if let owner = leaf.ownerGroupId, owner != groupId, !includeExceptions {
                return false
            }
            return true
        }
        return false
    }

    mutating func toggleWholeSource(_ source: VirtualGroupCatalogSource) {
        if wholeSourceIds.contains(source.sourceId) {
            wholeSourceIds.remove(source.sourceId)
            excludedOriginLeafKeys = excludedOriginLeafKeys.filter { $0.sourceId != source.sourceId }
            includedLeafKeys = includedLeafKeys.filter { $0.sourceId != source.sourceId }
        } else {
            wholeSourceIds.insert(source.sourceId)
            excludedOriginLeafKeys = excludedOriginLeafKeys.filter { $0.sourceId != source.sourceId }
            for leaf in source.leafs {
                let ownedByOther = leaf.ownerGroupId != nil && leaf.ownerGroupId != groupId
                if !ownedByOther || includeExceptions {
                    includedLeafKeys.insert(
                        VirtualGroupOrganizerLeafKey(sourceId: source.sourceId, relativePath: leaf.relativePath)
                    )
                }
            }
        }
    }

    mutating func toggleLeaf(_ leaf: VirtualGroupCatalogLeaf, in source: VirtualGroupCatalogSource) {
        let key = VirtualGroupOrganizerLeafKey(sourceId: source.sourceId, relativePath: leaf.relativePath)
        let currentlySelected = isLeafSelected(leaf, in: source)
        if currentlySelected {
            includedLeafKeys.remove(key)
            if wholeSourceIds.contains(source.sourceId) {
                excludedOriginLeafKeys.insert(key)
            }
        } else {
            excludedOriginLeafKeys.remove(key)
            includedLeafKeys.insert(key)
        }
    }

    mutating func removeMember(sourceId: String, relativePath: String) {
        let key = VirtualGroupOrganizerLeafKey(sourceId: sourceId, relativePath: relativePath)
        includedLeafKeys.remove(key)
        if wholeSourceIds.contains(sourceId) {
            excludedOriginLeafKeys.insert(key)
        }
    }

    func selectedMembers(in catalog: VirtualGroupCatalogPayload) -> [VirtualGroupOrganizerSelectedMember] {
        var result: [VirtualGroupOrganizerSelectedMember] = []
        for source in catalog.sources where source.eligible {
            let isWhole = wholeSourceIds.contains(source.sourceId)
            for leaf in source.leafs where isLeafSelected(leaf, in: source) {
                result.append(
                    VirtualGroupOrganizerSelectedMember(
                        source: source,
                        leaf: leaf,
                        isFromWholeSource: isWhole
                    )
                )
            }
        }
        return result
    }

    func hasOtherGroupExceptionsInWholeSources(in catalog: VirtualGroupCatalogPayload) -> Bool {
        for source in catalog.sources where wholeSourceIds.contains(source.sourceId) {
            if source.leafs.contains(where: { $0.ownerGroupId != nil && $0.ownerGroupId != groupId }) {
                return true
            }
        }
        return false
    }

    static func nextUntitledGroupName(existingNames: [String], baseName: String) -> String {
        let trimmedBase = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = trimmedBase.isEmpty ? "Untitled Group" : trimmedBase
        let existingLower = Set(existingNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        if !existingLower.contains(fallback.lowercased()) {
            return fallback
        }
        var suffix = 2
        while existingLower.contains("\(fallback) \(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(fallback) \(suffix)"
    }

    func canSave(in catalog: VirtualGroupCatalogPayload) -> Bool {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedName.isEmpty
    }

    /// Returns `true` only when the confirmed catalog has zero ownership rules
    /// (no whole-source rules, no explicit leaf owners including missing paths,
    /// and no currently owned leaves) referencing `groupId`.
    static func isConfirmedRulelessEmptyGroup(_ groupId: String, in catalog: VirtualGroupCatalogPayload) -> Bool {
        for source in catalog.sources {
            if source.rule?.defaultGroupId == groupId {
                return false
            }
            if let leafOwners = source.rule?.leafOwners,
               leafOwners.values.contains(where: { $0 == groupId }) {
                return false
            }
            if source.leafs.contains(where: { $0.ownerGroupId == groupId }) {
                return false
            }
        }
        return true
    }

    func buildRenameOnlyInput() -> VirtualGroupUpsertInput? {
        guard let groupId, !groupId.isEmpty else { return nil }
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }
        return VirtualGroupUpsertInput(groupId: groupId, displayName: trimmedName)
    }

    /// Merges a rename into any pending or previously failed full-membership upsert for the same group
    /// so renaming after a failed membership save never drops the unpersisted membership edits.
    static func mergeRename(
        displayName: String,
        groupId: String,
        pending: VirtualGroupUpsertInput?,
        lastFailed: VirtualGroupUpsertInput?
    ) -> VirtualGroupUpsertInput {
        let baseFull = [pending, lastFailed]
            .compactMap { $0 }
            .first { $0.groupId == groupId && ($0.wholeSourceIds != nil || $0.leafRefs != nil) }
        if let baseFull {
            return VirtualGroupUpsertInput(
                groupId: baseFull.groupId,
                displayName: displayName,
                wholeSourceIds: baseFull.wholeSourceIds,
                leafRefs: baseFull.leafRefs,
                explicitOriginLeafRefs: baseFull.explicitOriginLeafRefs,
                includeExceptions: baseFull.includeExceptions
            )
        }
        return VirtualGroupUpsertInput(groupId: groupId, displayName: displayName)
    }

    /// Combines a failed in-flight upsert with any newer queued edit so retry never loses
    /// either the failed membership changes or a rename queued while the save was in flight.
    static func combineForRetry(
        failed: VirtualGroupUpsertInput,
        newerPending: VirtualGroupUpsertInput?
    ) -> VirtualGroupUpsertInput {
        guard let newerPending else { return failed }
        if newerPending.wholeSourceIds != nil || newerPending.leafRefs != nil {
            return newerPending
        }
        if failed.groupId == newerPending.groupId,
           failed.wholeSourceIds != nil || failed.leafRefs != nil {
            return VirtualGroupUpsertInput(
                groupId: failed.groupId,
                displayName: newerPending.displayName ?? failed.displayName,
                wholeSourceIds: failed.wholeSourceIds,
                leafRefs: failed.leafRefs,
                explicitOriginLeafRefs: failed.explicitOriginLeafRefs,
                includeExceptions: failed.includeExceptions
            )
        }
        return newerPending
    }

    func buildUpsertInput(in catalog: VirtualGroupCatalogPayload) -> VirtualGroupUpsertInput {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sortedWholeSourceIds = wholeSourceIds.sorted()
        var leafRefs: [VirtualGroupLeafRefPayload] = []
        var explicitOriginLeafRefs: [VirtualGroupLeafRefPayload] = []
        var emittedLeafKeys = Set<VirtualGroupOrganizerLeafKey>()

        for source in catalog.sources where source.eligible {
            let isWhole = wholeSourceIds.contains(source.sourceId)
            for leaf in source.leafs {
                let key = VirtualGroupOrganizerLeafKey(sourceId: source.sourceId, relativePath: leaf.relativePath)
                if isWhole {
                    if excludedOriginLeafKeys.contains(key) {
                        explicitOriginLeafRefs.append(
                            VirtualGroupLeafRefPayload(
                                sourceId: source.sourceId,
                                leafId: leaf.id,
                                relativePath: leaf.relativePath
                            )
                        )
                    } else if includedLeafKeys.contains(key) {
                        let wasExplicitlyExcluded = source.rule?.leafOwners[leaf.relativePath].map { $0 == nil } ?? false
                        let ownedByOther = leaf.ownerGroupId != nil && leaf.ownerGroupId != groupId && !includeExceptions
                        if wasExplicitlyExcluded || ownedByOther {
                            // Re-claim a leaf previously returned to origin or owned by another group.
                            leafRefs.append(
                                VirtualGroupLeafRefPayload(
                                    sourceId: source.sourceId,
                                    leafId: leaf.id,
                                    relativePath: leaf.relativePath
                                )
                            )
                            emittedLeafKeys.insert(key)
                        }
                    }
                } else if includedLeafKeys.contains(key) {
                    leafRefs.append(
                        VirtualGroupLeafRefPayload(
                            sourceId: source.sourceId,
                            leafId: leaf.id,
                            relativePath: leaf.relativePath
                        )
                    )
                    emittedLeafKeys.insert(key)
                }
            }
        }

        let sortedPreserved = preservedMissingLeafKeys.sorted {
            if $0.sourceId != $1.sourceId { return $0.sourceId < $1.sourceId }
            return $0.relativePath < $1.relativePath
        }
        for key in sortedPreserved where !emittedLeafKeys.contains(key) {
            leafRefs.append(
                VirtualGroupLeafRefPayload(
                    sourceId: key.sourceId,
                    leafId: nil,
                    relativePath: key.relativePath
                )
            )
        }

        return VirtualGroupUpsertInput(
            groupId: groupId,
            displayName: trimmedName,
            wholeSourceIds: sortedWholeSourceIds,
            leafRefs: leafRefs,
            explicitOriginLeafRefs: explicitOriginLeafRefs.isEmpty ? nil : explicitOriginLeafRefs,
            includeExceptions: includeExceptions ? true : nil
        )
    }
}

struct VirtualGroupOrganizerScreen: View {
    enum Selection: Equatable {
        case none
        case virtualGroup(String)
        case legacyCollection(String)
    }

    enum AutoSaveState: Equatable {
        case idle
        case saving
        case saved(movedFromGroupName: String?)
        case failed
    }

    @Environment(\.locale) private var locale

    @Bindable var viewModel: MainViewModel
    let initialSelectedGroupId: String?
    @Binding var searchQuery: String
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let onOpenDetail: (String) -> Void

    @State private var selection: Selection = .none
    @State private var draft = VirtualGroupOrganizerDraft.emptyNew()
    @State private var onlyUngrouped = false
    @State private var expandedSourceIds: Set<String> = []
    @State private var isDissolveConfirmPresented = false
    @State private var groupPendingDissolve: VirtualGroupRecordPayload?
    @State private var legacyPreview: LegacyCollectionUpgradePreview?
    @State private var isLoadingLegacyPreview = false
    @State private var hasInitializedSelection = false
    @State private var isCreatingGroup = false
    @State private var autoSaveState: AutoSaveState = .idle
    @State private var pendingAutoSaveInput: VirtualGroupUpsertInput?
    @State private var lastFailedAutoSaveInput: VirtualGroupUpsertInput?
    @State private var pendingMovedFromGroupName: String?
    @State private var autoSaveWorkerTask: Task<Void, Never>?
    @State private var renameDebounceTask: Task<Void, Never>?
    @State private var lastCommittedDisplayName: String = ""
    @FocusState private var isNameFieldFocused: Bool

    private var catalog: VirtualGroupCatalogPayload {
        viewModel.virtualGroupCatalog
    }

    private var groupNameById: [String: String] {
        var map = Dictionary(uniqueKeysWithValues: catalog.virtualGroups.map { ($0.id, $0.displayName) })
        if let activeId = draft.groupId,
           let liveName = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty {
            map[activeId] = liveName
        }
        return map
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            leftSidebar
                .frame(width: 224)
            rightWorkbench
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: initialSelectedGroupId ?? "__none__") {
            await loadCatalogAndSyncSelection(preferGroupId: initialSelectedGroupId)
        }
        .onChange(of: isNameFieldFocused) { _, focused in
            if !focused {
                commitNameEditIfNeeded()
            }
        }
        .onDisappear {
            renameDebounceTask?.cancel()
            renameDebounceTask = nil
            commitNameEditIfNeeded()
        }
        .confirmationDialog(
            t("virtual_group.dissolve.confirm.title"),
            isPresented: $isDissolveConfirmPresented,
            titleVisibility: .visible
        ) {
            Button(t("virtual_group.action.dissolve"), role: .destructive) {
                guard let targetGroup = groupPendingDissolve else { return }
                groupPendingDissolve = nil
                Task {
                    await deleteOrDissolveGroup(targetGroup, silentToast: false)
                }
            }
            Button(t("settings.action.cancel"), role: .cancel) {
                groupPendingDissolve = nil
            }
        } message: {
            Text(t("virtual_group.dissolve.confirm.message"))
        }
    }

    // MARK: - Left Sidebar

    private var leftSidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Task { await createNewGroup() }
            } label: {
                HStack(spacing: 6) {
                    if isCreatingGroup {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(t("virtual_group.organizer.new_group"))
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(AppTheme.pageBackground(for: theme))
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(AppTheme.brand(for: accent, in: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .disabled(isCreatingGroup)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(t("virtual_group.organizer.my_groups"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .textCase(.uppercase)

                        if catalog.virtualGroups.isEmpty {
                            Text(t("virtual_group.organizer.empty_groups"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                                .padding(.vertical, 8)
                        } else {
                            ForEach(catalog.virtualGroups) { group in
                                let isSelected = selection == .virtualGroup(group.id)
                                let count = displayedMemberCount(forGroupId: group.id)
                                let title = displayedGroupTitle(for: group)
                                Button {
                                    Task { await switchToVirtualGroup(group) }
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(title)
                                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                            .foregroundStyle(
                                                isSelected
                                                    ? AppTheme.brand(for: accent, in: theme)
                                                    : AppTheme.textPrimary(for: theme)
                                            )
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Spacer(minLength: 4)
                                        Text("\(count)")
                                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(
                                                isSelected
                                                    ? AppTheme.brand(for: accent, in: theme)
                                                    : AppTheme.textMuted(for: theme)
                                            )
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                isSelected
                                                    ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.20 : 0.12)
                                                    : AppTheme.documentBlock(for: theme)
                                            )
                                            .clipShape(Capsule())
                                    }
                                    .padding(.horizontal, 10)
                                    .frame(height: 34)
                                    .background(
                                        isSelected
                                            ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.16 : 0.10)
                                            : Color.clear
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay {
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(AppTheme.brand(for: accent, in: theme).opacity(0.32), lineWidth: 0.5)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(t("virtual_group.organizer.rename")) {
                                        Task {
                                            await switchToVirtualGroup(group)
                                            isNameFieldFocused = true
                                        }
                                    }
                                    if count > 0 {
                                        Button(t("virtual_group.organizer.open_detail")) {
                                            Task {
                                                guard await flushPendingAutoSave() else { return }
                                                onOpenDetail(group.id)
                                            }
                                        }
                                    }
                                    Divider()
                                    if canDirectlyDeleteEmptyGroup(group.id) {
                                        Button(t("virtual_group.organizer.delete_empty"), role: .destructive) {
                                            Task { await deleteOrDissolveGroup(group, silentToast: true) }
                                        }
                                    } else {
                                        Button(t("virtual_group.action.dissolve_ellipsis"), role: .destructive) {
                                            groupPendingDissolve = group
                                            isDissolveConfirmPresented = true
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !catalog.legacyCollections.isEmpty {
                        Rectangle()
                            .fill(AppTheme.border(for: theme))
                            .frame(height: 0.5)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(t("virtual_group.organizer.legacy_section"))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.statusWarning(for: theme))
                                    .textCase(.uppercase)
                                Text("\(catalog.legacyCollections.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(AppTheme.statusWarning(for: theme))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.20 : 0.14))
                                    .clipShape(Capsule())
                            }

                            ForEach(catalog.legacyCollections) { legacy in
                                let isSelected = selection == .legacyCollection(legacy.id)
                                Button {
                                    Task {
                                        guard await flushPendingAutoSave() else { return }
                                        selectLegacyCollection(legacy.id)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(legacy.displayName)
                                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                                .foregroundStyle(AppTheme.textPrimary(for: theme))
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            Text(t("virtual_group.legacy.badge"))
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(AppTheme.statusWarning(for: theme))
                                        }
                                        Spacer(minLength: 4)
                                        Text("\(legacy.memberCount)")
                                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(AppTheme.textMuted(for: theme))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected
                                            ? AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.16 : 0.10)
                                            : Color.clear
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay {
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(AppTheme.statusWarning(for: theme).opacity(0.35), lineWidth: 0.5)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    // MARK: - Right Workbench

    @ViewBuilder
    private var rightWorkbench: some View {
        VStack(alignment: .leading, spacing: 0) {
            if viewModel.isLoadingVirtualGroupCatalog && catalog.sources.isEmpty && catalog.virtualGroups.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text(t("common.loading.groups"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch selection {
                case .none:
                    emptyOrganizerWorkbench
                case .virtualGroup:
                    virtualGroupWorkbench
                case .legacyCollection(let collectionId):
                    legacyUpgradeWorkbench(collectionId: collectionId)
                }
            }
        }
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private var emptyOrganizerWorkbench: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(AppTheme.textMuted(for: theme))
            VStack(spacing: 6) {
                Text(t("virtual_group.organizer.empty_state_title"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Text(t("virtual_group.organizer.empty_state_subtitle"))
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            Button {
                Task { await createNewGroup() }
            } label: {
                HStack(spacing: 6) {
                    if isCreatingGroup {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(t("virtual_group.organizer.new_group"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(AppTheme.pageBackground(for: theme))
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(AppTheme.brand(for: accent, in: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .disabled(isCreatingGroup)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Mode A: Virtual Group Two-Column Workbench

    private var virtualGroupWorkbench: some View {
        let selectedMembers = draft.selectedMembers(in: catalog)
        let filteredSources = filteredEligibleSources()
        let activeGroupRecord = draft.groupId.flatMap { id in
            catalog.virtualGroups.first(where: { $0.id == id })
        }

        return VStack(alignment: .leading, spacing: 0) {
            // Top bar: group name input + member count + detail / delete / dissolve actions
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    TextField(t("virtual_group.organizer.name_placeholder"), text: $draft.displayName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .focused($isNameFieldFocused)
                        .onSubmit {
                            commitNameEditIfNeeded()
                            isNameFieldFocused = false
                        }
                        .onChange(of: draft.displayName) { _, newValue in
                            scheduleDebouncedNameSave(newValue)
                        }
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .frame(maxWidth: 320)
                .background(AppTheme.pageBackground(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isNameFieldFocused
                                ? AppTheme.brand(for: accent, in: theme).opacity(0.55)
                                : AppTheme.cardBorder(for: theme),
                            lineWidth: isNameFieldFocused ? 1 : 0.5
                        )
                }

                Text(t("virtual_group.organizer.member_count", selectedMembers.count))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.11))
                    .clipShape(Capsule())

                Spacer(minLength: 8)

                if let groupId = draft.groupId {
                    if !selectedMembers.isEmpty {
                        Button {
                            Task {
                                guard await flushPendingAutoSave() else { return }
                                onOpenDetail(groupId)
                            }
                        } label: {
                            Text(t("virtual_group.organizer.open_detail"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary(for: theme))
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(AppTheme.documentBlock(for: theme))
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                                }
                        }
                        .buttonStyle(.plain)
                    }

                    if let activeGroupRecord {
                        if canDirectlyDeleteEmptyGroup(groupId) {
                            Button {
                                Task { await deleteOrDissolveGroup(activeGroupRecord, silentToast: true) }
                            } label: {
                                Text(t("virtual_group.organizer.delete_empty"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.statusError(for: theme))
                                    .padding(.horizontal, 10)
                                    .frame(height: 30)
                                    .background(AppTheme.statusError(for: theme).opacity(theme == .dark ? 0.14 : 0.09))
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 7)
                                            .stroke(AppTheme.statusError(for: theme).opacity(0.28), lineWidth: 0.5)
                                    }
                            }
                            .buttonStyle(.plain)
                            .disabled(isCreatingGroup)
                        } else {
                            Button {
                                groupPendingDissolve = activeGroupRecord
                                isDissolveConfirmPresented = true
                            } label: {
                                Text(t("virtual_group.action.dissolve"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.statusError(for: theme))
                                    .padding(.horizontal, 10)
                                    .frame(height: 30)
                                    .background(AppTheme.statusError(for: theme).opacity(theme == .dark ? 0.14 : 0.09))
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 7)
                                            .stroke(AppTheme.statusError(for: theme).opacity(0.28), lineWidth: 0.5)
                                    }
                            }
                            .buttonStyle(.plain)
                            .disabled(isCreatingGroup)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Rectangle()
                .fill(AppTheme.border(for: theme))
                .frame(height: 0.5)

            // Two columns: Left Source/Skill Pool, Right Selected Members
            HStack(alignment: .top, spacing: 0) {
                sourcePoolColumn(sources: filteredSources)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Rectangle()
                    .fill(AppTheme.border(for: theme))
                    .frame(width: 0.5)

                selectedMembersColumn(members: selectedMembers)
                    .frame(width: 280)
                    .frame(maxHeight: .infinity)
            }

            Rectangle()
                .fill(AppTheme.border(for: theme))
                .frame(height: 0.5)

            // Footer bar: zero-copy promise + live auto-save status (no Create/Save button)
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                    Text(t("virtual_group.organizer.promise"))
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                autoSaveStatusView
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var autoSaveStatusView: some View {
        switch autoSaveState {
        case .saving:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.68)
                Text(t("virtual_group.organizer.autosave_saving"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
        case .saved(let movedFromGroupName):
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.statusSuccess(for: theme))
                if let movedFromGroupName {
                    Text(t("virtual_group.organizer.autosave_moved_from", movedFromGroupName))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .lineLimit(1)
                } else {
                    Text(t("virtual_group.organizer.autosave_saved"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
            }
        case .failed:
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.statusError(for: theme))
                    Text(t("virtual_group.organizer.autosave_failed"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppTheme.statusError(for: theme))
                }
                Button {
                    retryLastFailedAutoSave()
                } label: {
                    Text(t("virtual_group.organizer.retry_save"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.11))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        case .idle:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.textMuted(for: theme).opacity(0.75))
                Text(t("virtual_group.organizer.autosave_saved"))
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme).opacity(0.85))
            }
        }
    }

    private func sourcePoolColumn(sources: [VirtualGroupCatalogSource]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(t("virtual_group.organizer.pool_title"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    Text(t("virtual_group.organizer.only_ungrouped"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                    Toggle("", isOn: $onlyUngrouped)
                        .labelsHidden()
                        .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: accent))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if draft.hasOtherGroupExceptionsInWholeSources(in: catalog) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.statusWarning(for: theme))
                    Text(t("virtual_group.organizer.include_exceptions"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                    Spacer(minLength: 6)
                    Toggle("", isOn: Binding(
                        get: { draft.includeExceptions },
                        set: { newValue in
                            draft.includeExceptions = newValue
                            enqueueAutoSave()
                        }
                    ))
                        .labelsHidden()
                        .toggleStyle(SkillFlowSwitchToggleStyle(theme: theme, accent: accent))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.12 : 0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            if sources.isEmpty {
                VStack(spacing: 6) {
                    Text(t("virtual_group.organizer.pool_empty"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(sources) { source in
                            sourcePoolCard(source)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
            }
        }
    }

    private func sourcePoolCard(_ source: VirtualGroupCatalogSource) -> some View {
        let isExpanded = expandedSourceIds.contains(source.sourceId) || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isWhole = draft.isWholeSourceSelected(source.sourceId)
        let visibleLeafs = filteredLeafs(for: source)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    if expandedSourceIds.contains(source.sourceId) {
                        expandedSourceIds.remove(source.sourceId)
                    } else {
                        expandedSourceIds.insert(source.sourceId)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .frame(width: 12)
                        Text(source.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if source.isLiveLocalSource {
                            pillBadge("LIVE", color: AppTheme.brand(for: accent, in: theme))
                        }
                        if source.isHiddenInHome {
                            pillBadge(t("virtual_group.organizer.hidden_in_home"), color: AppTheme.textMuted(for: theme))
                        }
                        if source.isMissingAvailability {
                            pillBadge(t("group_card.status.folder_missing"), color: AppTheme.statusWarning(for: theme))
                        }
                        Text("\(source.totalLeafCount)")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 6)

                Button {
                    draft.toggleWholeSource(source)
                    enqueueAutoSave()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isWhole ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(
                                isWhole
                                    ? AppTheme.brand(for: accent, in: theme)
                                    : AppTheme.textMuted(for: theme)
                            )
                        Text(t("virtual_group.organizer.whole_source_rule"))
                            .font(.system(size: 11, weight: isWhole ? .semibold : .medium))
                            .foregroundStyle(
                                isWhole
                                    ? AppTheme.brand(for: accent, in: theme)
                                    : AppTheme.textMuted(for: theme)
                            )
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        isWhole
                            ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.11)
                            : AppTheme.pageBackground(for: theme)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                isWhole
                                    ? AppTheme.brand(for: accent, in: theme).opacity(0.35)
                                    : AppTheme.cardBorder(for: theme),
                                lineWidth: 0.5
                            )
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            if isExpanded && !visibleLeafs.isEmpty {
                Rectangle()
                    .fill(AppTheme.border(for: theme))
                    .frame(height: 0.5)

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(visibleLeafs) { leaf in
                        let isSelected = draft.isLeafSelected(leaf, in: source)
                        let key = VirtualGroupOrganizerLeafKey(sourceId: source.sourceId, relativePath: leaf.relativePath)
                        let isExplicitOrigin = isWhole && draft.excludedOriginLeafKeys.contains(key)
                        let otherOwnerName: String? = {
                            guard let ownerId = leaf.ownerGroupId, ownerId != draft.groupId else { return nil }
                            return groupNameById[ownerId] ?? ownerId
                        }()

                        Button {
                            let movedFrom = !isSelected ? otherOwnerName : nil
                            draft.toggleLeaf(leaf, in: source)
                            enqueueAutoSave(movedFromGroupName: movedFrom)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(
                                        isSelected
                                            ? AppTheme.brand(for: accent, in: theme)
                                            : AppTheme.textMuted(for: theme).opacity(0.75)
                                    )

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(leaf.displayTitle)
                                        .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    if !leaf.description.isEmpty {
                                        Text(leaf.description)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(AppTheme.textMuted(for: theme))
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }

                                Spacer(minLength: 6)

                                if isExplicitOrigin {
                                    pillBadge(
                                        t("virtual_group.organizer.return_to_origin"),
                                        color: AppTheme.textMuted(for: theme)
                                    )
                                } else if !isSelected, let otherOwnerName {
                                    pillBadge(
                                        t("virtual_group.organizer.in_other_group", otherOwnerName),
                                        color: AppTheme.statusWarning(for: theme)
                                    )
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                isSelected
                                    ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.12 : 0.07)
                                    : Color.clear
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(
                            (!isSelected && otherOwnerName != nil)
                                ? t("virtual_group.organizer.in_other_group_hint", otherOwnerName ?? "")
                                : ""
                        )
                    }
                }
                .padding(6)
            }
        }
        .background(AppTheme.documentBlock(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func selectedMembersColumn(members: [VirtualGroupOrganizerSelectedMember]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(t("virtual_group.organizer.selected_title"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Spacer()
                Text("\(members.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if members.isEmpty {
                VStack(spacing: 6) {
                    Text(t("virtual_group.organizer.selected_empty_title"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                    Text(t("virtual_group.organizer.selected_empty_subtitle"))
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(members) { member in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(member.leaf.displayTitle)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    HStack(spacing: 5) {
                                        Text(member.source.displayName)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(AppTheme.textMuted(for: theme))
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        if member.isFromWholeSource {
                                            pillBadge(
                                                t("virtual_group.organizer.whole_source_badge"),
                                                color: AppTheme.brand(for: accent, in: theme)
                                            )
                                        }
                                    }
                                }
                                Spacer(minLength: 4)
                                Button {
                                    draft.removeMember(
                                        sourceId: member.source.sourceId,
                                        relativePath: member.leaf.relativePath
                                    )
                                    enqueueAutoSave()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(AppTheme.textMuted(for: theme))
                                        .frame(width: 22, height: 22)
                                        .background(AppTheme.pageBackground(for: theme))
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                                .help(t("virtual_group.organizer.remove_member_help"))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(AppTheme.documentBlock(for: theme))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    // MARK: - Mode B: Legacy Collection Upgrade Preview

    private func legacyUpgradeWorkbench(collectionId: String) -> some View {
        let legacyItem = catalog.legacyCollections.first(where: { $0.id == collectionId })

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(legacyPreview?.displayName ?? legacyItem?.displayName ?? collectionId)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                        pillBadge(t("virtual_group.legacy.badge"), color: AppTheme.statusWarning(for: theme))
                    }
                    Text(t("virtual_group.upgrade.subtitle"))
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                Spacer(minLength: 8)
            }
            .padding(16)

            Rectangle()
                .fill(AppTheme.border(for: theme))
                .frame(height: 0.5)

            if isLoadingLegacyPreview {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(t("virtual_group.upgrade.loading_preview"))
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let preview = legacyPreview, preview.collectionId == collectionId {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        upgradeSummaryCard(
                            title: t("virtual_group.upgrade.live_reference_title"),
                            count: preview.liveReferenceCount,
                            color: AppTheme.statusSuccess(for: theme),
                            icon: "link"
                        )
                        upgradeSummaryCard(
                            title: t("virtual_group.upgrade.local_copy_title"),
                            count: preview.localCopyCount,
                            color: AppTheme.statusWarning(for: theme),
                            icon: "folder.badge.plus"
                        )
                    }

                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(preview.members) { member in
                                HStack(spacing: 10) {
                                    Image(systemName: member.isLiveReference ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(
                                            member.isLiveReference
                                                ? AppTheme.statusSuccess(for: theme)
                                                : AppTheme.statusWarning(for: theme)
                                        )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(member.relativePath == "." ? member.sourceId : member.relativePath)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Text(member.sourceId)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(AppTheme.textMuted(for: theme))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    pillBadge(
                                        t(member.isLiveReference ? "virtual_group.upgrade.member.live" : "virtual_group.upgrade.member.local_copy"),
                                        color: member.isLiveReference
                                            ? AppTheme.statusSuccess(for: theme)
                                            : AppTheme.statusWarning(for: theme)
                                    )
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(AppTheme.documentBlock(for: theme))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(spacing: 8) {
                    Text(t("virtual_group.upgrade.preview_empty"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                    Button {
                        Task { await loadLegacyPreview(collectionId: collectionId) }
                    } label: {
                        Text(t("import.action.retry_prepare"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.11))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Rectangle()
                .fill(AppTheme.border(for: theme))
                .frame(height: 0.5)

            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "shield.checkmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.statusSuccess(for: theme))
                    Text(t("virtual_group.upgrade.safety_note"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                let canConfirm = legacyPreview?.collectionId == collectionId && !viewModel.isSavingVirtualGroup
                Button {
                    Task {
                        if let upgraded = await viewModel.upgradeLegacyCollection(collectionId: collectionId) {
                            legacyPreview = nil
                            selectVirtualGroup(upgraded.group)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isSavingVirtualGroup {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.75)
                        }
                        Text(t("virtual_group.upgrade.confirm_action"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(canConfirm ? AppTheme.pageBackground(for: theme) : AppTheme.textMuted(for: theme))
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .background(canConfirm ? AppTheme.brand(for: accent, in: theme) : AppTheme.documentBlock(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(!canConfirm)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func upgradeSummaryCard(title: String, count: Int, color: Color, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(count)")
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(color.opacity(theme == .dark ? 0.14 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .stroke(color.opacity(0.28), lineWidth: 0.5)
        }
    }

    // MARK: - Helpers

    private func pillBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(theme == .dark ? 0.18 : 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(color.opacity(0.28), lineWidth: 0.5)
            }
            .fixedSize()
    }

    private func displayedGroupTitle(for group: VirtualGroupRecordPayload) -> String {
        if case .virtualGroup(let activeId) = selection, activeId == group.id {
            let trimmed = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return group.displayName
    }

    private func displayedMemberCount(forGroupId groupId: String) -> Int {
        if case .virtualGroup(let activeId) = selection, activeId == groupId {
            return draft.selectedMembers(in: catalog).count
        }
        let hasActiveDraft = {
            if case .virtualGroup = selection { return true }
            return false
        }()
        return catalog.sources.reduce(0) { sum, source in
            sum + source.leafs.filter { leaf in
                guard leaf.ownerGroupId == groupId else { return false }
                if hasActiveDraft && draft.isLeafSelected(leaf, in: source) {
                    return false
                }
                return true
            }.count
        }
    }

    private func filteredEligibleSources() -> [VirtualGroupCatalogSource] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return catalog.sources.filter { source in
            guard source.eligible else { return false }
            let leafs = filteredLeafs(for: source)
            if !query.isEmpty {
                let sourceMatches = source.displayName.lowercased().contains(query)
                    || source.sourceId.lowercased().contains(query)
                    || source.locator.lowercased().contains(query)
                if sourceMatches {
                    return !onlyUngrouped || !leafs.isEmpty || source.leafs.isEmpty
                }
                return !leafs.isEmpty
            }
            if onlyUngrouped {
                return !leafs.isEmpty
            }
            return true
        }
    }

    private func filteredLeafs(for source: VirtualGroupCatalogSource) -> [VirtualGroupCatalogLeaf] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sourceMatchesQuery = !query.isEmpty && (
            source.displayName.lowercased().contains(query)
                || source.sourceId.lowercased().contains(query)
        )
        return source.leafs.filter { leaf in
            if onlyUngrouped {
                let isInOtherGroup = leaf.ownerGroupId != nil && leaf.ownerGroupId != draft.groupId
                if isInOtherGroup && !draft.isLeafSelected(leaf, in: source) {
                    return false
                }
            }
            if !query.isEmpty && !sourceMatchesQuery {
                return leaf.displayTitle.lowercased().contains(query)
                    || leaf.linkName.lowercased().contains(query)
                    || leaf.description.lowercased().contains(query)
            }
            return true
        }
    }

    private func loadCatalogAndSyncSelection(preferGroupId: String?) async {
        _ = await viewModel.loadVirtualGroupCatalog()
        let loaded = viewModel.virtualGroupCatalog
        if expandedSourceIds.isEmpty {
            expandedSourceIds = Set(loaded.sources.prefix(3).map(\.sourceId))
        }
        if let preferGroupId, !preferGroupId.isEmpty {
            if let group = loaded.virtualGroups.first(where: { $0.id == preferGroupId }) {
                selectVirtualGroup(group)
                hasInitializedSelection = true
                return
            }
            if loaded.legacyCollections.contains(where: { $0.id == preferGroupId }) {
                selectLegacyCollection(preferGroupId)
                hasInitializedSelection = true
                return
            }
        }
        if !hasInitializedSelection {
            hasInitializedSelection = true
            if let first = loaded.virtualGroups.first {
                selectVirtualGroup(first)
            } else if let firstLegacy = loaded.legacyCollections.first {
                selectLegacyCollection(firstLegacy.id)
            } else {
                selection = .none
            }
        } else if case .virtualGroup(let id) = selection,
                  let refreshed = loaded.virtualGroups.first(where: { $0.id == id }),
                  autoSaveWorkerTask == nil,
                  pendingAutoSaveInput == nil {
            draft = .from(group: refreshed, catalog: loaded)
            lastCommittedDisplayName = refreshed.displayName
        }
    }

    private func canDirectlyDeleteEmptyGroup(_ groupId: String) -> Bool {
        guard autoSaveWorkerTask == nil,
              pendingAutoSaveInput == nil,
              lastFailedAutoSaveInput == nil else {
            return false
        }
        return VirtualGroupOrganizerDraft.isConfirmedRulelessEmptyGroup(groupId, in: catalog)
    }

    private func createNewGroup() async {
        guard !isCreatingGroup else { return }
        isCreatingGroup = true
        defer { isCreatingGroup = false }

        guard await flushPendingAutoSave() else { return }
        let existingNames = viewModel.virtualGroupCatalog.virtualGroups.map(\.displayName)
        let defaultName = VirtualGroupOrganizerDraft.nextUntitledGroupName(
            existingNames: existingNames,
            baseName: t("virtual_group.organizer.default_name")
        )
        let input = VirtualGroupUpsertInput(displayName: defaultName)
        if let created = await viewModel.upsertVirtualGroup(input, silentToast: true) {
            selectVirtualGroup(created)
            autoSaveState = .saved(movedFromGroupName: nil)
            isNameFieldFocused = true
        }
    }

    private func switchToVirtualGroup(_ group: VirtualGroupRecordPayload) async {
        if case .virtualGroup(let activeId) = selection, activeId == group.id {
            return
        }
        guard await flushPendingAutoSave() else { return }
        let refreshed = viewModel.virtualGroupCatalog.virtualGroups.first(where: { $0.id == group.id }) ?? group
        selectVirtualGroup(refreshed)
    }

    private func selectVirtualGroup(_ group: VirtualGroupRecordPayload) {
        renameDebounceTask?.cancel()
        renameDebounceTask = nil
        selection = .virtualGroup(group.id)
        legacyPreview = nil
        draft = .from(group: group, catalog: catalog)
        lastCommittedDisplayName = group.displayName
        autoSaveState = .idle
        lastFailedAutoSaveInput = nil
        // Auto-expand sources that contribute to this group
        for source in catalog.sources where source.rule?.defaultGroupId == group.id
            || source.leafs.contains(where: { $0.ownerGroupId == group.id }) {
            expandedSourceIds.insert(source.sourceId)
        }
    }

    private func deleteOrDissolveGroup(_ group: VirtualGroupRecordPayload, silentToast: Bool) async {
        renameDebounceTask?.cancel()
        renameDebounceTask = nil
        if draft.groupId == group.id {
            pendingAutoSaveInput = nil
            lastFailedAutoSaveInput = nil
            await autoSaveWorkerTask?.value
        } else {
            guard await flushPendingAutoSave() else { return }
        }
        if silentToast {
            guard let refreshedCatalog = await viewModel.loadVirtualGroupCatalog() else {
                return
            }
            guard VirtualGroupOrganizerDraft.isConfirmedRulelessEmptyGroup(group.id, in: refreshedCatalog) else {
                groupPendingDissolve = group
                isDissolveConfirmPresented = true
                return
            }
        }
        let dissolved = await viewModel.dissolveVirtualGroup(groupId: group.id, silentToast: silentToast)
        if dissolved {
            if let first = viewModel.virtualGroupCatalog.virtualGroups.first {
                selectVirtualGroup(first)
            } else if let firstLegacy = viewModel.virtualGroupCatalog.legacyCollections.first {
                selectLegacyCollection(firstLegacy.id)
            } else {
                selection = .none
                draft = .emptyNew()
                lastCommittedDisplayName = ""
                autoSaveState = .idle
            }
        }
    }

    private func selectLegacyCollection(_ collectionId: String) {
        renameDebounceTask?.cancel()
        renameDebounceTask = nil
        selection = .legacyCollection(collectionId)
        legacyPreview = nil
        Task {
            await loadLegacyPreview(collectionId: collectionId)
        }
    }

    private func loadLegacyPreview(collectionId: String) async {
        isLoadingLegacyPreview = true
        defer { isLoadingLegacyPreview = false }
        legacyPreview = await viewModel.previewLegacyCollectionUpgrade(collectionId: collectionId)
    }

    private func scheduleDebouncedNameSave(_ newValue: String) {
        guard case .virtualGroup(let activeId) = selection, draft.groupId == activeId else { return }
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != lastCommittedDisplayName else {
            renameDebounceTask?.cancel()
            renameDebounceTask = nil
            return
        }
        renameDebounceTask?.cancel()
        renameDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            commitNameEditIfNeeded()
        }
    }

    private func commitNameEditIfNeeded() {
        renameDebounceTask?.cancel()
        renameDebounceTask = nil
        guard case .virtualGroup(let activeId) = selection, draft.groupId == activeId else { return }
        let trimmed = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if !lastCommittedDisplayName.isEmpty {
                draft.displayName = lastCommittedDisplayName
            }
            return
        }
        guard trimmed != lastCommittedDisplayName else { return }
        enqueueNameOnlyAutoSave(displayName: trimmed, groupId: activeId)
    }

    private func enqueueNameOnlyAutoSave(displayName: String, groupId: String) {
        pendingAutoSaveInput = VirtualGroupOrganizerDraft.mergeRename(
            displayName: displayName,
            groupId: groupId,
            pending: pendingAutoSaveInput,
            lastFailed: lastFailedAutoSaveInput
        )
        lastFailedAutoSaveInput = nil
        autoSaveState = .saving
        startAutoSaveWorkerIfNeeded()
    }

    private func enqueueAutoSave(movedFromGroupName: String? = nil) {
        guard case .virtualGroup(let activeId) = selection, draft.groupId == activeId else { return }
        var effectiveDraft = draft
        let trimmed = effectiveDraft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let fallback = lastCommittedDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fallback.isEmpty else { return }
            effectiveDraft.displayName = fallback
        } else {
            effectiveDraft.displayName = trimmed
        }
        let input = effectiveDraft.buildUpsertInput(in: catalog)
        pendingAutoSaveInput = input
        lastFailedAutoSaveInput = nil
        if let movedFromGroupName {
            pendingMovedFromGroupName = movedFromGroupName
        }
        autoSaveState = .saving
        startAutoSaveWorkerIfNeeded()
    }

    private func startAutoSaveWorkerIfNeeded() {
        guard autoSaveWorkerTask == nil else { return }
        autoSaveWorkerTask = Task { @MainActor in
            while let input = pendingAutoSaveInput {
                pendingAutoSaveInput = nil
                let movedNotice = pendingMovedFromGroupName
                pendingMovedFromGroupName = nil
                autoSaveState = .saving
                let saved = await viewModel.upsertVirtualGroup(input, silentToast: true)
                if let saved {
                    if draft.groupId == saved.id {
                        lastCommittedDisplayName = saved.displayName
                    }
                    if pendingAutoSaveInput == nil,
                       case .virtualGroup(let activeId) = selection,
                       activeId == saved.id,
                       let refreshed = viewModel.virtualGroupCatalog.virtualGroups.first(where: { $0.id == saved.id }) {
                        let typedName = draft.displayName
                        draft = .from(group: refreshed, catalog: viewModel.virtualGroupCatalog)
                        if isNameFieldFocused {
                            draft.displayName = typedName
                        }
                    }
                    autoSaveState = .saved(movedFromGroupName: movedNotice)
                } else {
                    // Preserve both failed membership changes and any rename/edit queued while saving.
                    lastFailedAutoSaveInput = VirtualGroupOrganizerDraft.combineForRetry(
                        failed: input,
                        newerPending: pendingAutoSaveInput
                    )
                    pendingAutoSaveInput = nil
                    autoSaveState = .failed
                    break
                }
            }
            autoSaveWorkerTask = nil
        }
    }

    @discardableResult
    private func flushPendingAutoSave() async -> Bool {
        commitNameEditIfNeeded()
        if let task = autoSaveWorkerTask {
            await task.value
        }
        return autoSaveState != .failed && lastFailedAutoSaveInput == nil
    }

    private func retryLastFailedAutoSave() {
        guard let input = lastFailedAutoSaveInput else { return }
        lastFailedAutoSaveInput = nil
        pendingAutoSaveInput = input
        autoSaveState = .saving
        startAutoSaveWorkerIfNeeded()
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}
