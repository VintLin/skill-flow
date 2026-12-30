import AppKit
import Observation
import SwiftUI

enum DetailRouteBootstrap {
    @MainActor
    static func applySelections(
        state: DetailScreenState,
        sourceId: String,
        detail: DetailViewModel?
    ) {
        if state.detailShowsGroupOverviewByGroup[sourceId] == nil {
            state.detailShowsGroupOverviewByGroup[sourceId] = true
        }
        guard let detail else {
            return
        }
        let availableSkillIds = Set(detail.skills.map(\.id))
        if availableSkillIds.isEmpty {
            if let removedSkillId = state.detailSkillIdByGroup.removeValue(forKey: sourceId) {
                state.detailDocumentTabIdBySkill.removeValue(forKey: removedSkillId)
            }
            state.pendingDetailSkillIdByGroup.removeValue(forKey: sourceId)
            state.detailShowsGroupOverviewByGroup[sourceId] = true
            state.detailSelectedTreeItemIdByGroup.removeValue(forKey: sourceId)
            state.detailHoveredItemIdByGroup.removeValue(forKey: sourceId)
            return
        }
        if let pendingSkillId = state.pendingDetailSkillIdByGroup[sourceId],
           !availableSkillIds.contains(pendingSkillId) {
            state.pendingDetailSkillIdByGroup.removeValue(forKey: sourceId)
        }
        if let selectedSkillId = state.detailSkillIdByGroup[sourceId],
           !availableSkillIds.contains(selectedSkillId) {
            state.detailDocumentTabIdBySkill.removeValue(forKey: selectedSkillId)
            state.detailSkillIdByGroup[sourceId] = preferredDetailSkillId(for: detail)
            state.detailSelectedTreeItemIdByGroup.removeValue(forKey: sourceId)
        } else if state.detailSkillIdByGroup[sourceId] == nil {
            state.detailSkillIdByGroup[sourceId] = preferredDetailSkillId(for: detail)
        }
        if state.detailDocumentTabIdByGroup[sourceId] == nil {
            state.detailDocumentTabIdByGroup[sourceId] = detail.groupDocuments.first?.id
        }
        for skill in detail.skills where state.detailDocumentTabIdBySkill[skill.id] == nil {
            state.detailDocumentTabIdBySkill[skill.id] = skill.documents.first?.id
        }
        if state.detailSelectedTreeItemIdByGroup[sourceId] == nil,
           state.detailShowsGroupOverviewByGroup[sourceId] == false,
           let selectedSkillId = state.detailSkillIdByGroup[sourceId] ?? preferredDetailSkillId(for: detail),
           let treeItemId = detail.fileTree.skillRootItemId(for: selectedSkillId) {
            state.detailSelectedTreeItemIdByGroup[sourceId] = treeItemId
        }
    }

    @MainActor
    static func displayedDetailSkill(
        state: DetailScreenState,
        sourceId: String,
        detail: DetailViewModel?
    ) -> DetailViewModel.DetailSkill? {
        guard let detail else {
            return nil
        }

        let selectedId = state.pendingDetailSkillIdByGroup[sourceId]
            ?? state.detailSkillIdByGroup[sourceId]
            ?? preferredDetailSkillId(for: detail)

        if state.detailSkillIdByGroup[sourceId] == nil, let selectedId {
            state.detailSkillIdByGroup[sourceId] = selectedId
        }

        return detail.skills.first(where: { $0.id == selectedId }) ?? detail.skills.first
    }

    @MainActor
    static func isSkillContentLoading(
        state: DetailScreenState,
        sourceId: String,
        detail: DetailViewModel?
    ) -> Bool {
        if state.pendingDetailSkillIdByGroup[sourceId] != nil {
            return true
        }
        guard state.detailShowsGroupOverviewByGroup[sourceId] != true else {
            return false
        }
        return detail == nil
    }

    @MainActor
    static func selectedSidebarItemId(state: DetailScreenState, sourceId: String) -> String {
        if state.detailShowsGroupOverviewByGroup[sourceId] ?? false {
            return detailGroupItemId(groupId: sourceId)
        }
        if let skillId = state.pendingDetailSkillIdByGroup[sourceId] ?? state.detailSkillIdByGroup[sourceId] {
            return detailSkillItemId(skillId: skillId)
        }
        return detailGroupItemId(groupId: sourceId)
    }

    @MainActor
    static func isSidebarSkillSelected(
        state: DetailScreenState,
        sourceId: String,
        skillId: String
    ) -> Bool {
        guard state.detailShowsGroupOverviewByGroup[sourceId] != true else {
            return false
        }
        return (state.pendingDetailSkillIdByGroup[sourceId] ?? state.detailSkillIdByGroup[sourceId]) == skillId
    }

    @MainActor
    static func selectGroupOverview(
        state: DetailScreenState,
        sourceId: String,
        detail: DetailViewModel?
    ) {
        if state.detailSkillIdByGroup[sourceId] == nil, let detail {
            state.detailSkillIdByGroup[sourceId] = preferredDetailSkillId(for: detail)
        }
        state.pendingDetailSkillIdByGroup[sourceId] = nil
        state.detailSkillSelectionTokenByGroup[sourceId] = nextSelectionToken(
            state.detailSkillSelectionTokenByGroup[sourceId]
        )
        state.detailShowsGroupOverviewByGroup[sourceId] = true
        state.detailSelectedTreeItemIdByGroup[sourceId] = nil
    }

    private static func preferredDetailSkillId(for detail: DetailViewModel) -> String? {
        detail.skills.first(where: \.isEnabled)?.id ?? detail.skills.first?.id
    }

    private static func nextSelectionToken(_ current: UInt64?) -> UInt64 {
        (current ?? 0) &+ 1
    }

    private static func detailGroupItemId(groupId: String) -> String {
        "group:\(groupId)"
    }

    private static func detailSkillItemId(skillId: String) -> String {
        "skill:\(skillId)"
    }
}

struct DetailScreen: View {
    @Environment(\.locale) private var locale
    @State private var isEditingTags = false
    @State private var noteDraft = ""
    @State private var noteKey = ""
    @State private var linkedSourceToUninstall: VirtualGroupSourceSummary?

    private let detailHeaderMinHeight: CGFloat = DetailSidebarLayout.headerMinHeight
    private let detailToggleWidth: CGFloat = 34
    private let detailToggleHeight: CGFloat = 34
    private let detailAgentItemHeight: CGFloat = 34
    private let detailAgentIconSize: CGFloat = 20
    private let detailHeaderTitleSize: CGFloat = 21
    private let detailHeaderMetaSize: CGFloat = 12
    private let detailSidebarTitleSize: CGFloat = 13
    private let detailSidebarMetaSize: CGFloat = 11

    let container: DetailScreenContainer
    @Bindable var screenState: DetailScreenState
    let sidebarWidth: CGFloat
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let updateButtonRotation: Double

    init(
        container: DetailScreenContainer,
        sidebarWidth: CGFloat,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        updateButtonRotation: Double
    ) {
        self.container = container
        self.screenState = container.screenState
        self.sidebarWidth = sidebarWidth
        self.theme = theme
        self.accent = accent
        self.updateButtonRotation = updateButtonRotation
    }

    var body: some View {
        Group {
            if let sourceId = container.sourceId {
                let detail = container.viewModel
                let fallbackRow = container.fallbackRow

                HStack(alignment: .top, spacing: 14) {
                    detailSidebar(
                        groupId: sourceId,
                        detail: detail,
                        fallbackRow: fallbackRow
                    )
                    detailMain(groupId: sourceId, detail: detail, fallbackRow: fallbackRow)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .task(id: sourceId) {
                    await container.enterDetail(sourceId: sourceId)
                }
                .onChange(of: container.detailRevision) {
                    container.reconcileDetailSelection(sourceId: sourceId)
                }
            } else {
                EmptyView()
            }
        }
    }

    private func detailSidebar(
        groupId: String,
        detail: DetailViewModel?,
        fallbackRow: SourceRow?
    ) -> some View {
        let skills = detail?.skills ?? []
        let filter = DetailSkillListFilter(
            query: screenState.skillSearchQueryByGroup[groupId] ?? "",
            mode: screenState.skillFilterModeByGroup[groupId] ?? .all
        )
        let filterCounts = filter.counts(for: skills)
        let filteredSkills = filter.filteredSkills(from: skills)
        let isConfigurationReadOnly = detail?.saveState.phase == .readOnly
        let selectedItemId = DetailRouteBootstrap.selectedSidebarItemId(state: screenState, sourceId: groupId)

        return VStack(alignment: .leading, spacing: 0) {
            if !skills.isEmpty {
                detailSkillMiniFilterBar(
                    groupId: groupId,
                    counts: filterCounts,
                    filteredSkillIds: filteredSkills.map(\.id),
                    isConfigurationReadOnly: isConfigurationReadOnly
                )
                Rectangle()
                    .fill(AppTheme.border(for: theme))
                    .frame(height: 0.5)
            }

            ScrollView {
                ZStack(alignment: .topLeading) {
                    if let indicatorFrame = detailIndicatorFrame(itemId: selectedItemId, skillIds: filteredSkills.map(\.id)) {
                        RoundedRectangle(cornerRadius: 999)
                            .fill(AppTheme.brand(for: accent, in: theme))
                            .frame(width: 4, height: indicatorFrame.height)
                            .offset(x: 0, y: indicatorFrame.minY)
                            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: selectedItemId)
                    }

                    LazyVStack(alignment: .leading, spacing: 0) {
                        detailGroupListRow(
                            groupId: groupId,
                            detail: detail,
                            fallbackRow: fallbackRow,
                            isConfigurationReadOnly: isConfigurationReadOnly
                        )
                        detailSkillsLabelRow
                        if filteredSkills.isEmpty && !skills.isEmpty {
                            Text(t("detail.filter.empty"))
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 18)
                        } else {
                            ForEach(filteredSkills) { skill in
                                detailSkillListRow(
                                    groupId: groupId,
                                    skill: skill,
                                    showsSourceSubtitle: detail?.isAggregatedGroup == true || detail?.isLegacyFrozenCollection == true,
                                    isConfigurationReadOnly: isConfigurationReadOnly
                                )
                            }
                        }
                    }
                    .padding(.leading, 14)
                }
                .padding(.vertical, 6)
            }
            .scrollIndicators(.never)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(minWidth: sidebarWidth, maxWidth: sidebarWidth, maxHeight: .infinity, alignment: .topLeading)
        .background(AppTheme.surface(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func detailSkillMiniFilterBar(
        groupId: String,
        counts: DetailSkillListFilter.Counts,
        filteredSkillIds: [String],
        isConfigurationReadOnly: Bool
    ) -> some View {
        let queryBinding = Binding<String>(
            get: { screenState.skillSearchQueryByGroup[groupId] ?? "" },
            set: { screenState.skillSearchQueryByGroup[groupId] = $0 }
        )
        let modeBinding = Binding<DetailSkillFilterMode>(
            get: { screenState.skillFilterModeByGroup[groupId] ?? .all },
            set: { screenState.skillFilterModeByGroup[groupId] = $0 }
        )

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                    TextField(t("detail.filter.search_placeholder"), text: queryBinding)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                    if !(screenState.skillSearchQueryByGroup[groupId] ?? "").isEmpty {
                        Button {
                            screenState.skillSearchQueryByGroup[groupId] = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(AppTheme.pageBackground(for: theme))
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                }

                Menu {
                    Button(t("detail.filter.select_filtered")) {
                        Task { await container.setSkillsEnabled(filteredSkillIds, enabled: true, sourceId: groupId) }
                    }
                    .disabled(isConfigurationReadOnly || filteredSkillIds.isEmpty)

                    Button(t("detail.filter.clear_filtered")) {
                        Task { await container.setSkillsEnabled(filteredSkillIds, enabled: false, sourceId: groupId) }
                    }
                    .disabled(isConfigurationReadOnly || filteredSkillIds.isEmpty)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: 26, height: 26)
                        .background(AppTheme.pageBackground(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                        }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .frame(width: 26, height: 26)
                .help(t("detail.filter.quick_actions"))
            }

            SkillFlowSegmentedControl(
                selection: modeBinding,
                options: [
                    .init(value: DetailSkillFilterMode.all, title: t("detail.filter.all", counts.all)),
                    .init(value: DetailSkillFilterMode.enabled, title: t("detail.filter.enabled", counts.enabled)),
                    .init(value: DetailSkillFilterMode.disabled, title: t("detail.filter.disabled", counts.disabled)),
                ],
                theme: theme,
                accent: accent,
                size: .compact
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func detailMain(
        groupId: String,
        detail: DetailViewModel?,
        fallbackRow: SourceRow?
    ) -> some View {
        let selectedSkill = selectedDetailSkill(for: groupId, detail: detail)
        let showingGroupOverview = isShowingGroupOverview(groupId)
        let isSkillLoading = DetailRouteBootstrap.isSkillContentLoading(
            state: screenState,
            sourceId: groupId,
            detail: detail
        )

        return VStack(alignment: .leading, spacing: 0) {
            if showingGroupOverview {
                detailGroupHeader(
                    detail: detail,
                    fallbackTitle: detailFallbackTitle(sourceId: groupId, fallbackRow: fallbackRow)
                )
            } else {
                detailSkillHeader(skill: selectedSkill, fallbackGroupId: groupId)
            }

            if let saveState = detail?.saveState, saveState.phase != .idle {
                configurationStatus(saveState, sourceId: groupId)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if showingGroupOverview {
                        detailGroupOverview(
                            groupId: groupId,
                            detail: detail,
                            isConfigurationReadOnly: detail?.saveState.phase == .readOnly
                        )
                    } else if isSkillLoading {
                        detailSkillLoadingPlaceholder()
                    } else if let selectedSkill {
                        detailSkillOverview(groupId: groupId, skill: selectedSkill)
                    } else if detail == nil {
                        detailSkillLoadingPlaceholder()
                    } else {
                        emptyState(title: t("detail.empty.no_skill_title"), subtitle: t("detail.empty.no_skill.subtitle"))
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.never)
            .background(AppTheme.detailBodyBackground(for: theme))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppTheme.detailBodyBackground(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            isEditingTags = false
        }
        .task(id: "\(groupId):\(selectedSkill?.id ?? "group")") {
            if showingGroupOverview {
                guard detail?.isAggregatedGroup != true else { return }
                let leafIds = detail?.skills.map(\.id) ?? []
                guard !leafIds.isEmpty else { return }
                await container.inspectGroupSecurity(sourceId: groupId, leafIds: leafIds)
            } else if let selectedSkill {
                await container.inspectSkillSecurity(
                    sourceId: selectedSkill.memberSourceId ?? groupId,
                    leafId: selectedSkill.id
                )
            }
        }
        .overlay {
            if let target = linkedSourceToUninstall {
                ZStack {
                    Color.black.opacity(theme == .dark ? 0.35 : 0.18)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            linkedSourceToUninstall = nil
                        }

                    SourceDeleteConfirmationDialog(
                        title: t("virtual_group.linked_source.uninstall.confirm_title"),
                        message: t(
                            "virtual_group.linked_source.uninstall.confirm_message",
                            target.displayName,
                            detail?.title ?? groupId,
                            target.assignedLeafCount
                        ),
                        sourceLocator: target.locator,
                        isManagedLocalSource: target.kind.lowercased() == "local" && !target.isLiveLocalSource,
                        theme: theme,
                        accent: accent,
                        locale: locale,
                        onCancel: {
                            linkedSourceToUninstall = nil
                        },
                        onConfirm: { disposition in
                            linkedSourceToUninstall = nil
                            Task {
                                await container.onDeleteLinkedSource?(target.sourceId, disposition)
                            }
                        }
                    )
                    .frame(maxWidth: 380)
                    .shadow(color: AppTheme.softShadow(for: theme), radius: 18, y: 8)
                }
                .transition(.opacity)
            }
        }
        .alert(
            t("detail.ai.note.overwrite.title"),
            isPresented: Binding(
                get: { screenState.pendingNoteOverwrite != nil },
                set: { if !$0 { container.cancelPendingNoteOverwrite() } }
            )
        ) {
            Button(t("detail.ai.note.overwrite.confirm"), role: .destructive) {
                Task { await container.confirmPendingNoteOverwrite() }
            }
            Button(t("settings.action.cancel"), role: .cancel) {
                container.cancelPendingNoteOverwrite()
            }
        } message: {
            Text(t("detail.ai.note.overwrite.message"))
        }
        .confirmationDialog(
            t("detail.document.unsaved.title"),
            isPresented: Binding(
                get: { screenState.isUnsavedLeaveConfirmPresented },
                set: { if !$0 { container.cancelUnsavedLeave() } }
            ),
            titleVisibility: .visible
        ) {
            Button(t("detail.document.unsaved.discard"), role: .destructive) {
                container.confirmDiscardAndLeave()
            }
            Button(t("settings.action.cancel"), role: .cancel) {
                container.cancelUnsavedLeave()
            }
        } message: {
            Text(t("detail.document.unsaved.message"))
        }
    }

    private func securityReviewSection(groupId: String, leafId: String) -> some View {
        DetailSecurityReviewSection(
            groupId: groupId,
            leafId: leafId,
            scanState: container.securityScanState(for: leafId),
            theme: theme,
            accent: accent,
            locale: locale,
            onRetry: {
                Task { await container.retrySkillSecurity(sourceId: groupId, leafId: leafId) }
            }
        )
    }

    private func configurationStatus(_ saveState: SaveState, sourceId: String) -> some View {
        let statusText: String
        switch saveState.phase {
        case .idle:
            statusText = ""
        case .saving:
            statusText = t("common.status.applying")
        case .pending:
            statusText = t("configuration.status.pending")
        case .saved:
            statusText = t("configuration.status.saved")
        case .failed:
            statusText = saveState.detail ?? t("toast.save.failed", "")
        case .conflicted:
            statusText = saveState.detail ?? t("configuration.status.conflicted")
        case .readOnly:
            statusText = t("configuration.status.read_only")
        }

        return HStack(spacing: 8) {
            Text(statusText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .lineLimit(2)

            Spacer(minLength: 0)

            if saveState.phase == .failed || saveState.phase == .conflicted {
                Button(t("import.action.retry_prepare")) {
                    container.retryConfiguration(sourceId: sourceId)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppTheme.documentBlock(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    private func detailGroupOverview(
        groupId: String,
        detail: DetailViewModel?,
        isConfigurationReadOnly: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            detailTagRail(groupId: groupId)
            if detail?.isAuthorGroup != true {
                detailNoteSection(sourceId: groupId)
            }
            if let detail, !detail.isAggregatedGroup,
               let associationGroup = container.localGitAssociationForSource?(groupId) {
                DetailLocalGitAssociationBanner(
                    group: associationGroup,
                    isConverting: container.convertingLocalGitAssociationId?() == associationGroup.id,
                    theme: theme,
                    accent: accent,
                    locale: locale,
                    onConvert: {
                        Task {
                            await container.onConvertLocalGitAssociation?(associationGroup)
                        }
                    }
                )
            }
            if let detail, !detail.isAggregatedGroup, !detail.movedOutGroups.isEmpty {
                detailMovedOutGroupsBanner(detail: detail)
            }
            if let detail, !detail.skills.isEmpty, !detail.isAggregatedGroup {
                detailGroupSecuritySummaryRow(groupId: groupId, detail: detail)
            }
            detailAgentRail(
                groupId: groupId,
                detail: detail,
                isLoading: detail == nil,
                isConfigurationReadOnly: isConfigurationReadOnly
            )

            if let detail, detail.isAggregatedGroup {
                detailLinkedSourcesSection(detail: detail)
            }

            if let detail, !detail.groupDocuments.isEmpty {
                detailGroupDocuments(detail, groupId: groupId)
            } else if detail?.isAuthorGroup != true {
                detailGroupDocumentsLoadingPlaceholder()
            }
        }
    }

    private func detailMovedOutGroupsBanner(detail: DetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                Text(t("virtual_group.detail.moved_out_banner", detail.movedOutLeafCount))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
            }

            WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(detail.movedOutGroups) { group in
                    Button {
                        container.onOpenGroupDetail?(group.groupId)
                    } label: {
                        HStack(spacing: 4) {
                            Text(group.displayName)
                                .font(.system(size: 11, weight: .semibold))
                            Text("(\(group.count))")
                                .font(.system(size: 10.5, design: .monospaced))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.16 : 0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(AppTheme.brand(for: accent, in: theme).opacity(0.28), lineWidth: 0.5)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.documentBlock(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func detailLinkedSourcesSection(detail: DetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(t("virtual_group.detail.linked_sources"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .textCase(.uppercase)
                Text("\(detail.virtualGroupSources.count)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }

            if detail.virtualGroupSources.isEmpty {
                Text(t("virtual_group.detail.linked_sources_empty"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.documentBlock(for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(detail.virtualGroupSources) { source in
                        detailLinkedSourceRow(source)
                    }
                }
            }
        }
    }

    private func detailLinkedSourceRow(_ source: VirtualGroupSourceSummary) -> some View {
        let repoURL = resolvedRepoURL(from: source.locator)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(source.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if source.isLiveLocalSource {
                        detailPillBadge("LIVE", color: AppTheme.brand(for: accent, in: theme))
                    } else {
                        detailPillBadge(source.kind.uppercased(), color: AppTheme.textMuted(for: theme))
                    }

                    if source.isWholeSource {
                        detailPillBadge(
                            t("virtual_group.detail.whole_source_included"),
                            color: AppTheme.brand(for: accent, in: theme)
                        )
                    }

                    if source.isMissingAvailability {
                        detailPillBadge(
                            t("group_card.status.folder_missing"),
                            color: AppTheme.statusWarning(for: theme)
                        )
                    }
                }

                Text(
                    t(
                        "virtual_group.detail.linked_source_count",
                        source.assignedLeafCount,
                        source.totalLeafCount
                    )
                )
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.textMuted(for: theme))
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if let repoURL {
                    linkedSourceActionButton(
                        title: t("virtual_group.linked_source.open_repo"),
                        systemName: "arrow.up.right.square",
                        color: AppTheme.textPrimary(for: theme)
                    ) {
                        openExternalURL(repoURL)
                    }
                }

                if let checkoutPath = source.checkoutPath, !checkoutPath.isEmpty {
                    linkedSourceActionButton(
                        title: t("detail.live.reveal_in_finder"),
                        systemName: "folder",
                        color: AppTheme.textPrimary(for: theme)
                    ) {
                        openPath(checkoutPath)
                    }
                }

                if source.isMissingAvailability, container.onRelocateLinkedSource != nil {
                    linkedSourceActionButton(
                        title: t("group_card.action.locate_folder"),
                        systemName: "folder.badge.questionmark",
                        color: AppTheme.statusWarning(for: theme)
                    ) {
                        presentRelocateLinkedSourcePanel(sourceId: source.sourceId)
                    }
                }

                if container.onUpdateLinkedSource != nil {
                    linkedSourceActionButton(
                        title: t("group_card.action.update"),
                        systemName: "arrow.clockwise",
                        color: AppTheme.brand(for: accent, in: theme)
                    ) {
                        Task {
                            await container.onUpdateLinkedSource?(source.sourceId)
                        }
                    }
                }

                if container.onDeleteLinkedSource != nil {
                    linkedSourceActionButton(
                        title: t("group_card.action.delete"),
                        systemName: "trash",
                        color: AppTheme.statusError(for: theme)
                    ) {
                        linkedSourceToUninstall = source
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(AppTheme.documentBlock(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
    }

    private func linkedSourceActionButton(
        title: String,
        systemName: String,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemName)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(AppTheme.pageBackground(for: theme))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
    }

    private func detailPillBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(theme == .dark ? 0.18 : 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(color.opacity(0.30), lineWidth: 0.5)
            }
            .fixedSize()
    }

    private func resolvedRepoURL(from locator: String) -> String? {
        let trimmed = locator.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") {
            return trimmed
        }
        if trimmed.hasPrefix("git@github.com:") {
            let repo = trimmed
                .replacingOccurrences(of: "git@github.com:", with: "")
                .replacingOccurrences(of: ".git", with: "")
            return "https://github.com/\(repo)"
        }
        return nil
    }

    private func presentRelocateLinkedSourcePanel(sourceId: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = t("group_card.action.locate_folder.panel_prompt")

        guard panel.runModal() == .OK, let path = panel.url?.path else {
            return
        }

        Task {
            await container.onRelocateLinkedSource?(sourceId, path)
        }
    }

    @ViewBuilder
    private func detailGroupSecuritySummaryRow(groupId: String, detail: DetailViewModel) -> some View {
        let states = detail.skills.map { (skill: $0, state: container.securityScanState(for: $0.id)) }
        let loadedReports = states.compactMap { item -> (DetailViewModel.DetailSkill, SecurityScanReportViewData)? in
            if case .loaded(let report) = item.state {
                return (item.skill, report)
            }
            return nil
        }
        let flaggedSkill = loadedReports.first { $0.1.warningCount > 0 || $0.1.isReviewRequired }?.0
        let totalWarnings = loadedReports.reduce(0) { $0 + $1.1.warningCount }

        if totalWarnings > 0 {
            HStack(spacing: 8) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.statusWarning(for: theme))
                Text(t("security.scan.group.warnings", totalWarnings))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Spacer(minLength: 0)
                if let flaggedSkill {
                    Button {
                        screenState.detailShowsGroupOverviewByGroup[groupId] = false
                        screenState.detailSkillIdByGroup[groupId] = flaggedSkill.id
                    } label: {
                        HStack(spacing: 4) {
                            Text(t("security.scan.group.inspect_skill"))
                                .font(.system(size: 11, weight: .semibold))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(AppTheme.documentBlock(for: theme))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func detailSkillOverview(groupId: String, skill: DetailViewModel.DetailSkill) -> some View {
        let isDocumentLoading = screenState.pendingDetailDocumentIdBySkill[skill.id] != nil
        let selectedSkillDocument = selectedDocument(for: skill)
        _ = screenState.detailDocumentLoadRevision

        return VStack(alignment: .leading, spacing: 12) {
            detailNoteSection(sourceId: skill.memberSourceId ?? groupId, leafId: skill.id)
            securityReviewSection(groupId: groupId, leafId: skill.id)
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(skill.documents) { document in
                            documentTabChip(
                                title: Self.localizedDocumentTitle(document, locale: locale),
                                isSelected: selectedSkillDocument?.id == document.id,
                                externalURL: document.externalURL
                            ) {
                                scheduleSkillDocumentSelection(skillId: skill.id, documentId: document.id)
                            }
                        }
                    }
                }

                detailContentCard {
                    if isDocumentLoading {
                        detailDocumentLoadingPlaceholder()
                    } else if let document = selectedSkillDocument {
                        if let resolvedDocument = resolvedSkillDocument(sourceId: groupId, document: document) {
                            if container.isEditing(resolvedDocument) {
                                VStack(alignment: .leading, spacing: 8) {
                                    TextEditor(text: Binding(
                                        get: { container.editingDraft(for: resolvedDocument) },
                                        set: { container.updateEditingDraft($0) }
                                    ))
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(minHeight: 280)
                                    .textSelection(.enabled)

                                    HStack {
                                        if let error = screenState.editingDocumentError {
                                            Text(error)
                                                .font(.system(size: 11))
                                                .foregroundStyle(Color.red)
                                                .lineLimit(2)
                                        }
                                        Spacer()
                                        Button(t("detail.document.discard")) {
                                            container.discardEditing()
                                        }
                                        .disabled(screenState.isSavingDocument)
                                        Button(t("detail.document.save")) {
                                            Task {
                                                await container.saveEditingDocument(
                                                    sourceId: groupId,
                                                    leafId: skill.id,
                                                    document: resolvedDocument
                                                )
                                            }
                                        }
                                        .keyboardShortcut("s", modifiers: .command)
                                        .disabled(screenState.isSavingDocument)
                                    }
                                }
                            } else {
                                let isLiveSource = container.viewModel?.isLiveLocalSource == true
                                VStack(alignment: .leading, spacing: 8) {
                                    detailDocumentContent(
                                        sourceId: skill.memberSourceId ?? groupId,
                                        leafId: skill.id,
                                        document: resolvedDocument
                                    )
                                    if isLiveSource {
                                        HStack(spacing: 8) {
                                            Text(t("detail.live.readonly_notice"))
                                                .font(.system(size: 11))
                                                .foregroundStyle(AppTheme.textMuted(for: theme))
                                            Spacer(minLength: 8)
                                            Button {
                                                revealInFinder(resolvedDocument.path)
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: "folder")
                                                        .font(.system(size: 10.5, weight: .semibold))
                                                    Text(t("detail.live.reveal_in_finder"))
                                                        .font(.system(size: 11, weight: .semibold))
                                                }
                                                .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                                                .padding(.horizontal, 8)
                                                .frame(height: 24)
                                                .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.12))
                                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    } else if resolvedDocument.isEditable {
                                        Button(t("detail.document.edit")) {
                                            container.beginEditing(resolvedDocument)
                                        }
                                        .keyboardShortcut("e", modifiers: .command)
                                        .disabled(screenState.isSavingDocument)
                                    } else if let reason = resolvedDocument.readOnlyReason {
                                        Text(reason)
                                            .font(.system(size: 11))
                                            .foregroundStyle(AppTheme.textMuted(for: theme))
                                    }
                                }
                            }
                        } else {
                            detailDocumentLoadingPlaceholder()
                        }
                    } else {
                        Text(skill.documentContent)
                            .font(.system(size: 11, weight: .regular, design: .monospaced))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .task(id: selectedSkillDocument?.renderCacheKey) {
            guard let selectedSkillDocument, !selectedSkillDocument.isLoaded else {
                return
            }
            await container.loadDocument(
                sourceId: groupId,
                documentId: selectedSkillDocument.id,
                renderCacheKey: selectedSkillDocument.renderCacheKey
            )
        }
    }

    private func detailNoteSection(sourceId: String, leafId: String? = nil) -> some View {
        let key = DetailScreenContainer.privateNoteKey(sourceId: sourceId, leafId: leafId)
        let persistedNote = container.privateNote(sourceId: sourceId, leafId: leafId)
        let noteSource = container.privateNoteSource(sourceId: sourceId, leafId: leafId)
        let isDrafting = container.isDraftingNote(sourceId: sourceId, leafId: leafId)
        let isFillingMissing = leafId == nil && container.isFillingMissingNotes(sourceId: sourceId)
        let showsAIActions = container.hasAIModelsSupport && (leafId != nil || container.viewModel?.isAggregatedGroup != true)
        return DetailResizableNoteSection(
            noteKey: key,
            title: t(leafId == nil ? "detail.note.group_title" : "detail.note.skill_title"),
            placeholder: t("detail.note.placeholder"),
            saveTitle: t("detail.note.save"),
            savedTitle: t("configuration.status.saved"),
            persistedText: persistedNote,
            noteSource: noteSource,
            aiSourceBadgeTitle: t("detail.ai.note.source_ai"),
            aiDraftTitle: persistedNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? t("detail.ai.note.draft")
                : t("detail.ai.note.regenerate"),
            aiDraftingTitle: t("detail.ai.note.drafting"),
            aiFillMissingTitle: t("detail.ai.note.fill_missing"),
            aiFillingTitle: t("detail.ai.note.filling"),
            cancelTitle: t("detail.ai.translate.cancel"),
            isDraftingWithAI: isDrafting,
            isFillingMissingNotes: isFillingMissing,
            draft: Binding(
                get: {
                    if noteKey != key { return persistedNote }
                    return noteDraft
                },
                set: {
                    noteKey = key
                    noteDraft = String($0.prefix(4_000))
                }
            ),
            theme: theme,
            accent: accent,
            onSyncKey: {
                guard noteKey != key else { return }
                noteKey = key
                noteDraft = persistedNote
            },
            onSave: { value in
                let saved = container.savePrivateNote(value, sourceId: sourceId, leafId: leafId)
                if saved {
                    let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    noteKey = key
                    noteDraft = normalized
                }
                return saved
            },
            onDraftWithAI: showsAIActions ? { hasUnsavedDraft, currentDraft in
                Task {
                    await container.draftPrivateNote(
                        sourceId: sourceId,
                        leafId: leafId,
                        hasUnsavedDraft: hasUnsavedDraft,
                        unsavedDraftText: hasUnsavedDraft ? currentDraft : nil
                    )
                }
            } : nil,
            onCancelDraftWithAI: showsAIActions ? {
                container.cancelPrivateNoteDraft(sourceId: sourceId, leafId: leafId)
            } : nil,
            onFillMissingNotes: (showsAIActions && leafId == nil) ? {
                Task { await container.fillMissingGroupNotes(sourceId: sourceId) }
            } : nil,
            onCancelFillMissingNotes: (showsAIActions && leafId == nil) ? {
                container.cancelFillMissingGroupNotes(sourceId: sourceId)
            } : nil
        )
    }

    private func detailContentCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .background(AppTheme.documentBlock(for: theme))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func detailGroupHeader(
        detail: DetailViewModel?,
        fallbackTitle: String
    ) -> some View {
        let isUpdating = container.isUpdatingCurrentGroup

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                detailHeaderTitleRow(
                    title: detail?.title ?? fallbackTitle,
                    author: detail?.author ?? "@unknown",
                    originalDisplayName: detail?.originalDisplayName
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 0)

                detailHeaderActionButtons(
                    sourceId: container.sourceId,
                    detail: detail,
                    title: detail?.title ?? fallbackTitle,
                    originalDisplayName: detail?.originalDisplayName ?? fallbackTitle,
                    isUpdating: isUpdating
                )
            }

            detailHeaderMetadataRow(stats: detail?.groupStats ?? emptyStats, skillCount: detail?.skills.count)
        }
        .padding(14)
        .frame(height: detailHeaderMinHeight, alignment: .center)
        .background(AppTheme.detailHeaderBackground(for: theme))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppTheme.detailHeaderBottomBorder(for: theme))
                .frame(height: 1)
        }
    }

    private func detailHeaderActionButtons(
        sourceId: String?,
        detail: DetailViewModel?,
        title: String,
        originalDisplayName: String,
        isUpdating: Bool
    ) -> some View {
        HStack(spacing: 8) {
            if let sourceId, detail?.isVirtualGroup == true, let onEdit = container.onEditVirtualGroupMembers {
                Button {
                    onEdit(sourceId)
                } label: {
                    HStack(spacing: 5) {
                        actionIcon(.groupEditor, size: 12)
                            .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                        Text(t("virtual_group.detail.edit_members"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.11))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(AppTheme.brand(for: accent, in: theme).opacity(0.32), lineWidth: 0.5)
                    }
                }
                .buttonStyle(.plain)
            } else if let sourceId, detail?.isLegacyFrozenCollection == true, let onUpgrade = container.onUpgradeLegacyCollection {
                Button {
                    onUpgrade(sourceId)
                } label: {
                    HStack(spacing: 5) {
                        actionIcon(.groupEditor, size: 12)
                            .foregroundStyle(AppTheme.statusWarning(for: theme))
                        Text(t("virtual_group.action.upgrade_legacy"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.statusWarning(for: theme))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.18 : 0.11))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(AppTheme.statusWarning(for: theme).opacity(0.32), lineWidth: 0.5)
                    }
                }
                .buttonStyle(.plain)
            }

            if container.onRenameGroup != nil, let sourceId, detail?.isAuthorGroup != true {
                detailHeaderIconButton(systemName: "pencil", help: t("group_card.action.rename")) {
                    container.onRenameGroup?(sourceId, title, originalDisplayName)
                }
            }

            detailHeaderIconButton(actionIcon: .update,
                help: detail?.isAggregatedGroup == true
                    ? t("virtual_group.action.update_linked_sources")
                    : t("group_card.action.update"),
                isUpdating: isUpdating
            ) {
                Task { await container.updateCurrentGroup() }
            }
        }
        .frame(height: 32, alignment: .topTrailing)
    }

    private func detailHeaderIconButton(
        systemName: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .background(AppTheme.toolbarButtonBackground(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
        }
        .help(help)
    }

    private func detailHeaderIconButton(
        actionIcon icon: ActionIcon,
        help: String,
        isUpdating: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            actionIcon(icon, size: 14)
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .rotationEffect(.degrees(updateButtonRotation))
                .frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .background(
            isUpdating
                ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.24 : 0.18)
                : AppTheme.toolbarButtonBackground(for: theme)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    isUpdating ? AppTheme.brand(for: accent, in: theme).opacity(0.45) : AppTheme.cardBorder(for: theme),
                    lineWidth: 0.5
                )
        }
        .animation(.easeInOut(duration: 0.24), value: isUpdating)
        .help(help)
    }

    private func detailHeaderTitleRow(
        title: String,
        author: String,
        originalDisplayName: String? = nil
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                Text(title)
                    .font(.system(size: detailHeaderTitleSize, weight: .regular))
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let originalNameHelpText = DetailScreen.originalNameHelpText(
                    title: title,
                    originalDisplayName: originalDisplayName,
                    locale: locale
                ) {
                    OriginalNameInfoIcon(text: originalNameHelpText, theme: theme)
                }
            }

            Text(t("detail.meta.by", author))
                .font(.system(size: detailHeaderMetaSize, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .lineLimit(1)
        }
    }

    static func originalNameHelpText(title: String, originalDisplayName: String?, locale: Locale) -> String? {
        guard let original = originalDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !original.isEmpty else {
            return nil
        }
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedTitle != original else {
            return nil
        }
        return original
    }

    private func detailHeaderMetadataRow(stats: GroupCardStats, skillCount: Int?) -> some View {
        HStack(spacing: 10) {
            if container.viewModel?.isAuthorGroup == true {
                detailPillBadge(t("home.grouping.author_badge"), color: AppTheme.brand(for: accent, in: theme))
            } else if container.viewModel?.isVirtualGroup == true {
                detailPillBadge(t("virtual_group.badge"), color: AppTheme.brand(for: accent, in: theme))
            } else if container.viewModel?.isLegacyFrozenCollection == true {
                detailPillBadge(t("virtual_group.legacy.badge"), color: AppTheme.statusWarning(for: theme))
            } else if container.viewModel?.isLiveLocalSource == true {
                Text("LIVE")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.18 : 0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(AppTheme.brand(for: accent, in: theme).opacity(0.30), lineWidth: 0.5)
                    }
            }
            if let skillCount {
                detailStatItem(icon: .skills, text: formattedCount(skillCount))
            }
            if let downloadCount = stats.downloadCount {
                detailStatItem(icon: .downloads, text: formattedCount(downloadCount))
            }
            if let starCount = stats.starCount {
                detailStatItem(icon: .star, text: formattedCount(starCount))
            }
            if let githubURL = stats.githubURL {
                Button {
                    openExternalURL(githubURL)
                } label: {
                    detailStatIcon(.github)
                }
                .buttonStyle(.plain)
                .help(githubURL)
            }
            if let localPath = stats.localPath ?? container.viewModel?.groupPath {
                Button {
                    openPath(localPath)
                } label: {
                    detailStatIcon(.localFile)
                }
                .buttonStyle(.plain)
                .help(localPath)
            }
            Spacer(minLength: 0)
        }
        .frame(height: detailHeaderMetaSize + 4, alignment: .leading)
    }

    private var emptyStats: GroupCardStats {
        .init(downloadCount: nil, starCount: nil, githubURL: nil, localPath: nil)
    }

    private func detailSkillHeader(skill: DetailViewModel.DetailSkill?, fallbackGroupId: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            detailHeaderTitleRow(title: skill?.title ?? fallbackGroupId, author: skill?.author ?? "@unknown")
            detailInfoRow(version: skill?.version, documentContent: skill?.documentContent, fontSize: detailHeaderMetaSize)
        }
        .padding(14)
        .frame(height: detailHeaderMinHeight, alignment: .center)
        .background(AppTheme.detailHeaderBackground(for: theme))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppTheme.detailHeaderBottomBorder(for: theme))
                .frame(height: 1)
        }
    }

    private func detailGroupListRow(
        groupId: String,
        detail: DetailViewModel?,
        fallbackRow: SourceRow?,
        isConfigurationReadOnly: Bool
    ) -> some View {
        let isSelected = isShowingGroupOverview(groupId)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(detail?.title ?? detailFallbackTitle(sourceId: groupId, fallbackRow: fallbackRow))
                    .font(.system(size: detailSidebarTitleSize, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? AppTheme.brand(for: accent, in: theme) : AppTheme.textPrimary(for: theme))
                    .lineLimit(1)
                Text(t("detail.meta.by", detail?.author ?? "@unknown"))
                    .font(.system(size: detailSidebarMetaSize, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            detailToggleButton(
                selection: detail?.skillSelection ?? .empty,
                isDisabled: isConfigurationReadOnly
            ) {
                Task { await container.toggleAllSkills(sourceId: groupId) }
            }
        }
        .frame(height: DetailSidebarLayout.groupRowHeight)
        .contentShape(Rectangle())
        .desktopRowHover(theme: theme, accent: accent, isEnabled: true, isSelected: isSelected)
        .onTapGesture {
            selectGroupOverview(groupId: groupId, detail: detail)
        }
    }

    private var detailSkillsLabelRow: some View {
        HStack {
            Rectangle()
                .fill(AppTheme.border(for: theme))
                .frame(height: 1)
        }
        .frame(height: DetailSidebarLayout.skillDividerHeight)
    }

    private func detailSkillListRow(
        groupId: String,
        skill: DetailViewModel.DetailSkill,
        showsSourceSubtitle: Bool = false,
        isConfigurationReadOnly: Bool
    ) -> some View {
        let isPending = screenState.pendingDetailSkillIdByGroup[groupId] == skill.id
        let isSelected = DetailRouteBootstrap.isSidebarSkillSelected(
            state: screenState,
            sourceId: groupId,
            skillId: skill.id
        )

        let skillNote = container.privateNote(sourceId: groupId, leafId: skill.id)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(skill.title)
                        .font(.system(size: detailSidebarTitleSize, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? AppTheme.brand(for: accent, in: theme) : AppTheme.textPrimary(for: theme))
                        .lineLimit(1)

                    if !skillNote.isEmpty {
                        Image(systemName: "note.text")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AppTheme.textMuted(for: theme).opacity(0.85))
                            .help(skillNote)
                    }
                }

                if showsSourceSubtitle, let sourceTitle = skill.sourceTitle, !sourceTitle.isEmpty {
                    Text(sourceTitle)
                        .font(.system(size: detailSidebarMetaSize, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    detailInfoRow(version: skill.version, documentContent: skill.documentContent, fontSize: detailSidebarMetaSize)
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)

            Spacer(minLength: 10)

            Button {
                Task { await container.setSkillEnabled(skill.id, enabled: !skill.isEnabled, sourceId: groupId) }
            } label: {
                Text(skill.isEnabled ? t("common.selection.on") : t("common.selection.off"))
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: detailToggleWidth, height: detailToggleHeight)
                    .background(AppTheme.selectionControlFill(skill.isEnabled ? .full : .empty, for: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(AppTheme.selectionControlText(skill.isEnabled ? .full : .empty, for: theme))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(isConfigurationReadOnly)
            .desktopMotionChip(
                kind: .switch,
                theme: theme,
                accent: accent,
                isEnabled: !isConfigurationReadOnly,
                isSelected: skill.isEnabled
            )
        }
        .frame(height: DetailSidebarLayout.skillRowHeight)
        .opacity(isPending ? 0.72 : 1)
        .contentShape(Rectangle())
        .desktopRowHover(theme: theme, accent: accent, isEnabled: !isPending, isSelected: isSelected)
        .onTapGesture {
            scheduleSkillSelection(groupId: groupId, skill: skill)
        }
    }

    @ViewBuilder
    private func detailInfoRow(version: String?, documentContent: String?, fontSize: CGFloat) -> some View {
        let items = DetailInfoLayout.headerItems(version: version, documentContent: documentContent, locale: locale)

        HStack(spacing: 10) {
            if items.isEmpty {
                Text(" ")
                    .font(.system(size: fontSize, weight: .regular))
                    .foregroundStyle(.clear)
            } else {
                ForEach(items) { item in
                    detailInfoItem(item, fontSize: fontSize)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: fontSize + 4, alignment: .leading)
    }

    @ViewBuilder
    private func detailInfoItem(_ item: DetailInfoLayout.Item, fontSize: CGFloat) -> some View {
        HStack(spacing: 4) {
            if let image = item.icon.image {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .frame(width: fontSize, height: fontSize)
            }
            Text(item.text)
                .font(.system(size: fontSize, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .lineLimit(1)
        }
    }

    private static let decimalNumberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    private static let lightEnabledAgentIconNSColor = NSColor(deviceRed: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0, alpha: 1)
    private static let lightDisabledAgentIconNSColor = NSColor(deviceRed: 100.0 / 255.0, green: 116.0 / 255.0, blue: 139.0 / 255.0, alpha: 1)
    private static let darkEnabledAgentIconNSColor = NSColor(deviceRed: 241.0 / 255.0, green: 245.0 / 255.0, blue: 249.0 / 255.0, alpha: 1)
    private static let darkDisabledAgentIconNSColor = NSColor(deviceRed: 148.0 / 255.0, green: 163.0 / 255.0, blue: 184.0 / 255.0, alpha: 1)

    private func formattedCount(_ value: Int) -> String {
        Self.decimalNumberFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private func detailStatItem(icon: DetailHeaderStatIcon, text: String) -> some View {
        HStack(spacing: 4) {
            detailStatIcon(icon)
            Text(text)
                .font(.system(size: detailHeaderMetaSize, weight: .medium))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        }
    }

    @ViewBuilder
    private func detailStatIcon(_ icon: DetailHeaderStatIcon) -> some View {
        if let image = icon.image {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .frame(width: 11, height: 11)
        }
    }

    private func detailGroupDocuments(_ detail: DetailViewModel, groupId: String) -> some View {
        let isDocumentLoading = screenState.pendingDetailDocumentIdByGroup[groupId] != nil
        let selectedDocument = selectedGroupDocumentDescriptor(for: detail, groupId: groupId)
        _ = screenState.detailDocumentLoadRevision

        return VStack(alignment: .leading, spacing: 10) {
            Text(t("detail.section.documents"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .textCase(.uppercase)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(detail.groupDocuments) { document in
                        documentTabChip(
                            title: Self.localizedDocumentTitle(document, locale: locale),
                            isSelected: selectedGroupDocumentDescriptor(for: detail, groupId: groupId)?.id == document.id,
                            externalURL: document.externalURL
                        ) {
                            scheduleGroupDocumentSelection(groupId: groupId, documentId: document.id)
                        }
                    }
                }
            }

            if isDocumentLoading {
                detailContentCard {
                    detailDocumentLoadingPlaceholder()
                }
            } else if let selectedDocument {
                if selectedDocument.id == detail.groupDocuments.first?.id {
                    detailFileTreeCard(groupId: groupId, detail: detail)
                } else if let resolvedDocument = container.groupDocument(
                    sourceId: groupId,
                    documentId: selectedDocument.id,
                    renderCacheKey: selectedDocument.renderCacheKey
                ) {
                    detailContentCard {
                        detailDocumentContent(
                            sourceId: groupId,
                            leafId: nil,
                            document: resolvedDocument
                        )
                    }
                } else {
                    detailContentCard {
                        detailDocumentLoadingPlaceholder()
                    }
                }
            }
        }
        .task(id: selectedDocument?.renderCacheKey) {
            guard let selectedDocument,
                  selectedDocument.id != detail.groupDocuments.first?.id
            else {
                return
            }
            await container.loadDocument(
                sourceId: groupId,
                documentId: selectedDocument.id,
                renderCacheKey: selectedDocument.renderCacheKey
            )
        }
    }

    private func detailAgentRail(
        groupId: String,
        detail: DetailViewModel?,
        isLoading: Bool = false,
        isConfigurationReadOnly: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("common.section.agents"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .textCase(.uppercase)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    detailToggleButton(
                        selection: detail?.targetSelection ?? .empty,
                        isLoading: isLoading,
                        isDisabled: isConfigurationReadOnly
                    ) {
                        Task { await container.toggleAllTargets(sourceId: groupId) }
                    }

                    ForEach(detail?.targets ?? []) { target in
                        let isPartial = target.selectionState == .partial
                        let isFullyOn = target.selectionState == .all
                        let isActive = target.selectionState != .none
                        let enabledPillFill = theme == .dark
                            ? Color(red: 38.0 / 255.0, green: 38.0 / 255.0, blue: 43.0 / 255.0)
                            : Color.white
                        let enabledPillBorder = theme == .dark
                            ? Color.white.opacity(0.14)
                            : Color.black.opacity(0.11)
                        let offOpacity: Double = theme == .dark ? 0.42 : 0.35
                        Button {
                            Task {
                                await container.setTargetEnabled(
                                    target.id,
                                    enabled: !isFullyOn,
                                    expectedCurrentEnabled: isFullyOn,
                                    sourceId: groupId
                                )
                            }
                        } label: {
                            HStack(spacing: 8) {
                                let foreground = agentIconForeground(isEnabled: true)
                                if let asset = AgentIconLibrary.renderAsset(
                                    for: target.id,
                                    foreground: foreground,
                                    isEnabled: isActive,
                                    theme: theme,
                                    cropToVisibleBounds: true
                                ) {
                                    Image(nsImage: asset.image)
                                        .renderingMode(asset.usesTemplateRendering ? .template : .original)
                                        .resizable()
                                        .interpolation(.high)
                                        .scaledToFit()
                                        .foregroundStyle(Color(nsColor: foreground))
                                        .opacity(isFullyOn ? 1.0 : (isPartial ? 0.85 : offOpacity))
                                        .frame(width: detailAgentIconSize, height: detailAgentIconSize)
                                } else {
                                    Text(target.shortLabel.uppercased())
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                                        .opacity(isActive ? 1.0 : offOpacity)
                                        .frame(width: detailAgentIconSize, height: detailAgentIconSize)
                                }

                                Text(target.label)
                                    .font(.system(size: 11, weight: isFullyOn ? .semibold : .medium))
                                    .foregroundStyle(
                                        isActive
                                            ? AppTheme.textPrimary(for: theme)
                                            : AppTheme.textMuted(for: theme)
                                    )
                                    .lineLimit(1)

                                if isPartial {
                                    Circle()
                                        .fill(AppTheme.statusWarning(for: theme))
                                        .frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(height: detailAgentItemHeight)
                            .background(isActive ? enabledPillFill : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay {
                                if isPartial {
                                    RoundedRectangle(cornerRadius: 9)
                                        .stroke(
                                            AppTheme.statusWarning(for: theme).opacity(0.62),
                                            style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                                        )
                                } else if isFullyOn {
                                    RoundedRectangle(cornerRadius: 9)
                                        .stroke(enabledPillBorder, lineWidth: 0.8)
                                }
                            }
                            .shadow(
                                color: isActive ? Color.black.opacity(theme == .dark ? 0.28 : 0.06) : .clear,
                                radius: 1.5,
                                x: 0,
                                y: 1
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isConfigurationReadOnly)
                        .help(isPartial ? t("virtual_group.agent.partial_tooltip", target.label) : target.label)
                        .desktopMotionChip(
                            kind: .pill,
                            theme: theme,
                            accent: accent,
                            isEnabled: !isConfigurationReadOnly,
                            isSelected: isFullyOn
                        )
                    }

                    if isLoading {
                        ForEach(Array(DetailLoadingLayout.groupAgentPlaceholderWidths.enumerated()), id: \.offset) { _, width in
                            RoundedRectangle(cornerRadius: 10)
                                .fill(AppTheme.documentBlock(for: theme))
                                .frame(width: width, height: detailAgentItemHeight)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.5)
                                }
                        }
                    }
                }
            }
        }
    }

    private func detailTagRail(groupId: String) -> some View {
        let candidates = container.tagSuggestionCandidates(for: groupId)
        let selectedIds = container.selectedTagSuggestionIds(for: groupId)
        let isSuggesting = container.isSuggestingTags(for: groupId)
        let showsAISuggestButton = container.isTagSuggestionsEnabled && container.viewModel?.isAggregatedGroup != true

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(t("common.section.tags"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .textCase(.uppercase)

                Spacer(minLength: 8)

                if showsAISuggestButton {
                    aiActionPillButton(
                        title: isSuggesting ? t("detail.ai.tags.suggesting") : t("detail.ai.tags.suggest"),
                        isLoading: isSuggesting,
                        isDisabled: isSuggesting
                    ) {
                        Task { await container.requestGroupTagSuggestions(sourceId: groupId) }
                    }
                }
            }

            EditableGroupTagSection(
                theme: theme,
                accent: accent,
                controlHeight: detailAgentItemHeight,
                cornerRadius: 10,
                inputWidth: 72,
                tagItems: container.groupTags(for: groupId, locale: locale),
                suggestions: container.tagSuggestions(for: groupId, locale: locale),
                canAddMore: container.canAddTag(for: groupId, locale: locale),
                isEditing: isEditingTags,
                isDeleteMode: false,
                onEditingChange: { isEditingTags = $0 },
                onCreate: { title, itemAccent in
                    container.addCustomTag(title, accent: itemAccent, toSourceId: groupId, locale: locale)
                },
                onDelete: { item in
                    container.removeCustomTag(item.id, fromSourceId: groupId, locale: locale)
                },
                onSelect: nil
            )

            if !candidates.isEmpty {
                detailTagSuggestionTray(
                    groupId: groupId,
                    candidates: candidates,
                    selectedIds: selectedIds
                )
            }
        }
    }

    private func detailTagSuggestionTray(
        groupId: String,
        candidates: [AiTagSuggestionItem],
        selectedIds: Set<String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
                Text(t("detail.ai.tags.candidates_title"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                Spacer(minLength: 8)
                Button(t("detail.ai.tags.dismiss")) {
                    container.dismissTagSuggestions(sourceId: groupId)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(AppTheme.textMuted(for: theme))

                Button {
                    _ = container.applySelectedTagSuggestions(sourceId: groupId, locale: locale)
                } label: {
                    Text(t("detail.ai.tags.apply"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.pageBackground(for: theme))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(AppTheme.aiAccentForeground(for: accent, in: theme))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(selectedIds.isEmpty)
                .opacity(selectedIds.isEmpty ? 0.45 : 1)
            }

            WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(candidates) { candidate in
                    let isSelected = selectedIds.contains(candidate.id)
                    let tagColor = AppTheme.brand(for: candidate.accent, in: theme)
                    Button {
                        container.toggleTagSuggestionSelection(sourceId: groupId, suggestionId: candidate.id)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isSelected ? tagColor : AppTheme.textMuted(for: theme))
                            Text("#\(candidate.title)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(isSelected ? tagColor : AppTheme.textMuted(for: theme))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(
                                    isSelected
                                        ? tagColor.opacity(theme == .dark ? 0.22 : 0.13)
                                        : AppTheme.pageBackground(for: theme)
                                )
                        )
                        .overlay {
                            Capsule()
                                .stroke(
                                    isSelected
                                        ? tagColor.opacity(theme == .dark ? 0.50 : 0.34)
                                        : AppTheme.cardBorder(for: theme),
                                    lineWidth: 0.7
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.aiAccentBackground(for: accent, in: theme).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(AppTheme.aiAccentBorder(for: accent, in: theme), lineWidth: 0.6)
        }
    }

    private func aiActionPillButton(
        title: String,
        systemName: String = "sparkles",
        isLoading: Bool = false,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .frame(width: 11, height: 11)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(AppTheme.aiAccentBackground(for: accent, in: theme))
            .clipShape(Capsule())
            .overlay {
                Capsule()
                    .stroke(AppTheme.aiAccentBorder(for: accent, in: theme), lineWidth: 0.6)
            }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled && !isLoading ? 0.5 : 1)
    }

    private func detailGroupDocumentsLoadingPlaceholder() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("detail.section.documents"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .textCase(.uppercase)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(DetailLoadingLayout.groupDocumentTabPlaceholderWidths.enumerated()), id: \.offset) { _, width in
                        RoundedRectangle(cornerRadius: 8)
                            .fill(AppTheme.documentBlock(for: theme))
                            .frame(width: width, height: detailAgentItemHeight)
                    }
                }
            }

            detailContentCard {
                detailDocumentLoadingPlaceholder(lineCount: DetailLoadingLayout.groupDocumentLineCount)
            }
        }
    }

    private struct FlattenedFileTreeRow: Identifiable {
        let item: DetailViewModel.FileTreeItem
        let depth: Int
        let ancestryHasTrailingSiblings: [Bool]
        let isLast: Bool
        var id: String { item.id }
    }

    private func flattenedVisibleFileTreeRows(
        items: [DetailViewModel.FileTreeItem],
        collapsedIds: Set<String>
    ) -> [FlattenedFileTreeRow] {
        var result: [FlattenedFileTreeRow] = []
        func append(_ nodes: [DetailViewModel.FileTreeItem], depth: Int, ancestry: [Bool]) {
            let lastIndex = nodes.count - 1
            for (index, node) in nodes.enumerated() {
                let isLast = depth == 0 ? true : (index == lastIndex)
                result.append(
                    FlattenedFileTreeRow(
                        item: node,
                        depth: depth,
                        ancestryHasTrailingSiblings: ancestry,
                        isLast: isLast
                    )
                )
                if node.isDirectory && !collapsedIds.contains(node.id) && !node.children.isEmpty {
                    append(node.children, depth: depth + 1, ancestry: ancestry + [!isLast])
                }
            }
        }
        append(items, depth: 0, ancestry: [])
        return result
    }

    private func detailFileTreeCard(groupId: String, detail: DetailViewModel) -> some View {
        let collapsedIds = Set(screenState.detailCollapsedTreeItemIdsByGroup[groupId] ?? [])
        let rows = flattenedVisibleFileTreeRows(items: detail.fileTree, collapsedIds: collapsedIds)
        return detailContentCard {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { row in
                    detailFileTreeFlatRow(
                        groupId: groupId,
                        detail: detail,
                        row: row
                    )
                }
            }
        }
    }

    private func detailFileTreeFlatRow(
        groupId: String,
        detail: DetailViewModel,
        row: FlattenedFileTreeRow
    ) -> some View {
        let item = row.item
        let isSelected = detailIsTreeItemSelected(groupId: groupId, item: item, detail: detail)
        let isSkillRoot = item.isSkillRoot && item.skillId != nil
        let showsSkillLink = isSkillRoot || item.isSkillDocument
        let indicatorColor = isSelected
            ? AppTheme.brand(for: accent, in: theme)
            : AppTheme.textMuted(for: theme).opacity(0.45)

        return Button {
            handleTreeItemSelection(groupId: groupId, item: item, detail: detail)
        } label: {
            HStack(spacing: 0) {
                ForEach(Array(row.ancestryHasTrailingSiblings.enumerated()), id: \.offset) { _, hasTrailingSibling in
                    detailTreeVerticalGuide(isVisible: hasTrailingSibling)
                }

                detailTreeNodeLead(depth: row.depth, isLast: row.isLast)

                HStack(spacing: DetailTreeLayout.contentSpacing) {
                    Image(systemName: item.isDirectory ? "folder.fill" : "doc.text")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isSkillRoot ? AppTheme.brand(for: accent, in: theme) : AppTheme.textMuted(for: theme))
                        .frame(
                            width: DetailTreeLayout.iconColumnWidth,
                            alignment: .leading
                        )

                    Text(item.title)
                        .font(.system(size: 11, weight: showsSkillLink ? .semibold : .regular))
                        .foregroundStyle(isSelected ? AppTheme.brand(for: accent, in: theme) : AppTheme.textPrimary(for: theme))
                        .lineLimit(1)
                }
                .padding(.trailing, DetailTreeLayout.rowTrailingPadding)
                .frame(height: DetailTreeLayout.rowHeight, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(
                            isSelected
                                ? AppTheme.brand(for: accent, in: theme).opacity(theme == .dark ? 0.22 : 0.16)
                                : Color.clear
                        )
                )
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 999)
                        .fill(indicatorColor)
                        .frame(width: 2, height: 16)
                        .opacity(isSelected ? 1 : 0)
                        .padding(.leading, 4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .desktopRowHover(theme: theme, accent: accent, isEnabled: true, isSelected: isSelected)
    }

    @ViewBuilder
    private func detailDocumentContent(
        sourceId: String,
        leafId: String?,
        document: DetailViewModel.DocumentTab
    ) -> some View {
        let canTranslate = container.hasAIModelsSupport && DetailScreenContainer.isTranslatableDocument(document)
        let translation = canTranslate ? container.translationResult(sourceId: sourceId, document: document) : nil
        let isShowingTranslation = canTranslate && container.isShowingTranslation(documentId: document.id) && translation != nil
        let isTranslating = canTranslate && container.isTranslatingDocument(documentId: document.id)

        VStack(alignment: .leading, spacing: 10) {
            if canTranslate {
                detailDocumentTranslationBar(
                    sourceId: sourceId,
                    leafId: leafId,
                    document: document,
                    translation: translation,
                    isShowingTranslation: isShowingTranslation,
                    isTranslating: isTranslating
                )
            }

            if isShowingTranslation, let translation {
                let parsedTranslation = DetailDocumentParser.parseTranslatedDocument(
                    translation.translatedContent,
                    fallbackMetadata: document.metadata
                )
                let translatedDocument = DetailViewModel.DocumentTab(
                    id: document.id,
                    title: document.title,
                    path: document.isMarkdown ? document.path : "\(document.path).md",
                    metadata: parsedTranslation.metadata,
                    content: parsedTranslation.body,
                    renderCacheKey: "\(document.renderCacheKey)::ai-translation::\(translation.targetLanguage)::\(translation.contentHash)::\(screenState.translationRenderRevision)",
                    externalURL: document.externalURL,
                    isLoaded: true,
                    isEditable: false,
                    readOnlyReason: nil,
                    contentHash: translation.contentHash
                )
                MarkdownDocumentView(model: .init(document: translatedDocument), theme: theme)
                    .equatable()
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if document.isMarkdown || document.isYAML {
                MarkdownDocumentView(model: .init(document: document), theme: theme)
                    .equatable()
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(document.content)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
    }

    private func detailDocumentTranslationBar(
        sourceId: String,
        leafId: String?,
        document: DetailViewModel.DocumentTab,
        translation: AiDocumentTranslationResult?,
        isShowingTranslation: Bool,
        isTranslating: Bool
    ) -> some View {
        HStack(spacing: 8) {
            if isShowingTranslation, let translation {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(t("detail.ai.translate.provenance", translation.modelId))
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                    if translation.fromCache {
                        Text("· \(t("detail.ai.translate.cached"))")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    }
                }
                .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(AppTheme.aiAccentBackground(for: accent, in: theme))
                .clipShape(Capsule())
                .overlay {
                    Capsule()
                        .stroke(AppTheme.aiAccentBorder(for: accent, in: theme), lineWidth: 0.6)
                }
            }

            Spacer(minLength: 8)

            if isTranslating {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.78)
                    Text(t("detail.ai.translate.translating"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
                    Button {
                        container.cancelDocumentTranslation(documentId: document.id)
                    } label: {
                        Text(t("detail.ai.translate.cancel"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(AppTheme.pageBackground(for: theme))
                            .clipShape(Capsule())
                            .overlay {
                                Capsule()
                                    .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(.plain)
                }
            } else if isShowingTranslation {
                Button {
                    Task {
                        await container.retranslateDocument(
                            sourceId: sourceId,
                            leafId: leafId,
                            document: document
                        )
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(t("detail.ai.translate.retranslate"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(AppTheme.pageBackground(for: theme))
                    .clipShape(Capsule())
                    .overlay {
                        Capsule()
                            .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.6)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    Task {
                        await container.toggleOrTranslateDocument(
                            sourceId: sourceId,
                            leafId: leafId,
                            document: document
                        )
                    }
                } label: {
                    Text(t("detail.ai.translate.original"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(AppTheme.aiAccentBackground(for: accent, in: theme))
                        .clipShape(Capsule())
                        .overlay {
                            Capsule()
                                .stroke(AppTheme.aiAccentBorder(for: accent, in: theme), lineWidth: 0.6)
                        }
                }
                .buttonStyle(.plain)
            } else {
                aiActionPillButton(title: t("detail.ai.translate.button")) {
                    Task {
                        await container.toggleOrTranslateDocument(
                            sourceId: sourceId,
                            leafId: leafId,
                            document: document
                        )
                    }
                }
            }
        }
    }

    private func selectedDocument(for skill: DetailViewModel.DetailSkill) -> DetailViewModel.DocumentTab? {
        let selectedId = screenState.pendingDetailDocumentIdBySkill[skill.id]
            ?? screenState.detailDocumentTabIdBySkill[skill.id]
            ?? skill.documents.first?.id
        return skill.documents.first(where: { $0.id == selectedId }) ?? skill.documents.first
    }

    private func resolvedSkillDocument(
        sourceId: String,
        document: DetailViewModel.DocumentTab
    ) -> DetailViewModel.DocumentTab? {
        if document.isLoaded {
            return document
        }
        return container.groupDocument(
            sourceId: sourceId,
            documentId: document.id,
            renderCacheKey: document.renderCacheKey
        )
    }

    private func selectedGroupDocumentDescriptor(
        for detail: DetailViewModel,
        groupId: String
    ) -> DetailViewModel.DocumentDescriptor? {
        let selectedId = screenState.pendingDetailDocumentIdByGroup[groupId]
            ?? screenState.detailDocumentTabIdByGroup[groupId]
            ?? detail.groupDocuments.first?.id
        return detail.groupDocuments.first(where: { $0.id == selectedId }) ?? detail.groupDocuments.first
    }

    private func detailGroupItemId(_ groupId: String) -> String {
        "group:\(groupId)"
    }

    private func detailSkillItemId(_ skillId: String) -> String {
        "skill:\(skillId)"
    }

    private func detailIndicatorFrame(itemId: String?, skillIds: [String]) -> CGRect? {
        if let itemId, itemId.hasPrefix("skill:") {
            let skillId = itemId.replacingOccurrences(of: "skill:", with: "")
            guard skillIds.contains(skillId) else { return nil }
        }
        return DetailSidebarLayout.indicatorFrame(itemId: itemId, skillIds: skillIds)
    }

    private func openPath(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.open(url)
    }

    private func revealInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    private func openExternalURL(_ rawValue: String) {
        guard let url = URL(string: rawValue) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func agentIconForeground(isEnabled: Bool) -> NSColor {
        switch theme {
        case .light:
            return isEnabled ? Self.lightEnabledAgentIconNSColor : Self.lightDisabledAgentIconNSColor
        case .dark:
            return isEnabled ? Self.darkEnabledAgentIconNSColor : Self.darkDisabledAgentIconNSColor
        }
    }

    private func preferredDetailSkillId(for detail: DetailViewModel) -> String? {
        detail.skills.first(where: \.isEnabled)?.id ?? detail.skills.first?.id
    }

    private func isShowingGroupOverview(_ groupId: String) -> Bool {
        screenState.detailShowsGroupOverviewByGroup[groupId] ?? false
    }

    private func selectGroupOverview(groupId: String, detail: DetailViewModel?) {
        DetailRouteBootstrap.selectGroupOverview(
            state: screenState,
            sourceId: groupId,
            detail: detail
        )
    }

    private func selectedDetailSkill(for groupId: String, detail: DetailViewModel?) -> DetailViewModel.DetailSkill? {
        DetailRouteBootstrap.displayedDetailSkill(
            state: screenState,
            sourceId: groupId,
            detail: detail
        )
    }

    private func scheduleSkillSelection(groupId: String, skill: DetailViewModel.DetailSkill) {
        if screenState.detailSkillIdByGroup[groupId] == skill.id,
           screenState.detailShowsGroupOverviewByGroup[groupId] == false {
            return
        }
        screenState.pendingDetailSkillIdByGroup[groupId] = skill.id
        let token = nextSelectionToken(screenState.detailSkillSelectionTokenByGroup[groupId])
        screenState.detailSkillSelectionTokenByGroup[groupId] = token

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(DetailSidebarLayout.selectionTransitionDelayMilliseconds))
            guard screenState.detailSkillSelectionTokenByGroup[groupId] == token else { return }
            screenState.detailSkillIdByGroup[groupId] = skill.id
            screenState.detailShowsGroupOverviewByGroup[groupId] = false
            if let detail = container.viewModel,
               let treeItemId = detail.fileTree.skillRootItemId(for: skill.id) {
                screenState.detailSelectedTreeItemIdByGroup[groupId] = treeItemId
                expandTreePath(groupId: groupId, itemId: treeItemId, detail: detail)
            }
            if screenState.detailDocumentTabIdBySkill[skill.id] == nil {
                screenState.detailDocumentTabIdBySkill[skill.id] = skill.documents.first?.id
            }
            screenState.pendingDetailSkillIdByGroup[groupId] = nil
        }
    }

    private func detailIsTreeItemExpanded(groupId: String, itemId: String, defaultExpanded: Bool) -> Bool {
        let collapsedIds = Set(screenState.detailCollapsedTreeItemIdsByGroup[groupId] ?? [])
        return defaultExpanded && !collapsedIds.contains(itemId)
    }

    private func detailIsTreeItemSelected(
        groupId: String,
        item: DetailViewModel.FileTreeItem,
        detail: DetailViewModel
    ) -> Bool {
        guard !isShowingGroupOverview(groupId) else {
            return false
        }
        if screenState.detailSelectedTreeItemIdByGroup[groupId] == item.id {
            return true
        }
        guard let selectedSkill = selectedDetailSkill(for: groupId, detail: detail),
              item.skillId == selectedSkill.id
        else {
            return false
        }
        return true
    }

    private func handleTreeItemSelection(groupId: String, item: DetailViewModel.FileTreeItem, detail: DetailViewModel) {
            screenState.detailSelectedTreeItemIdByGroup[groupId] = item.id

        if let skillId = item.skillId,
           let skill = detail.skills.first(where: { $0.id == skillId }),
           (item.isSkillRoot || item.isSkillDocument) {
            expandTreePath(groupId: groupId, itemId: item.id, detail: detail)
            scheduleSkillSelection(groupId: groupId, skill: skill)
            if item.isSkillDocument,
               let document = skill.documents.first(where: { $0.path == item.path }) {
                scheduleSkillDocumentSelection(skillId: skill.id, documentId: document.id)
            }
            return
        }

        guard item.isDirectory else {
            return
        }

        var collapsedIds = Set(screenState.detailCollapsedTreeItemIdsByGroup[groupId] ?? [])
        if collapsedIds.contains(item.id) {
            collapsedIds.remove(item.id)
        } else {
            collapsedIds.insert(item.id)
        }
        screenState.detailCollapsedTreeItemIdsByGroup[groupId] = Array(collapsedIds)
    }

    private func detailTreeVerticalGuide(isVisible: Bool) -> some View {
        ZStack(alignment: .leading) {
            Color.clear
            if isVisible {
                Rectangle()
                    .fill(AppTheme.border(for: theme).opacity(0.7))
                    .frame(width: 1, height: DetailTreeLayout.rowHeight)
                    .offset(x: DetailTreeLayout.guideStrokeOffset, y: 0)
            }
        }
        .frame(width: DetailTreeLayout.guideColumnWidth, height: DetailTreeLayout.rowHeight)
    }

    private func detailTreeNodeLead(depth: Int, isLast: Bool) -> some View {
        return ZStack(alignment: .leading) {
            Color.clear

            if depth > 0 {
                Rectangle()
                    .fill(AppTheme.border(for: theme).opacity(0.7))
                    .frame(width: 1, height: isLast ? DetailTreeLayout.rowHeight / 2 : DetailTreeLayout.rowHeight)
                    .offset(x: DetailTreeLayout.guideStrokeOffset, y: isLast ? -(DetailTreeLayout.rowHeight / 4) : 0)

                Rectangle()
                    .fill(AppTheme.border(for: theme).opacity(0.7))
                    .frame(width: DetailTreeLayout.branchLineWidth(for: depth), height: 1)
                    .offset(x: DetailTreeLayout.guideStrokeOffset, y: 0)
            }
        }
        .frame(width: DetailTreeLayout.nodeLeadWidth(for: depth), height: DetailTreeLayout.rowHeight)
    }

    private func expandTreePath(groupId: String, itemId: String, detail: DetailViewModel) {
        guard let pathIds = detail.fileTree.pathIds(to: itemId) else {
            return
        }
        var collapsedIds = Set(screenState.detailCollapsedTreeItemIdsByGroup[groupId] ?? [])
        for pathId in pathIds {
            collapsedIds.remove(pathId)
        }
        screenState.detailCollapsedTreeItemIdsByGroup[groupId] = Array(collapsedIds)
    }

    private func scheduleSkillDocumentSelection(skillId: String, documentId: String) {
        let currentId = screenState.detailDocumentTabIdBySkill[skillId]
        if currentId == documentId, screenState.pendingDetailDocumentIdBySkill[skillId] == nil {
            return
        }
        screenState.pendingDetailDocumentIdBySkill[skillId] = documentId
        let token = nextSelectionToken(screenState.detailDocumentSelectionTokenBySkill[skillId])
        screenState.detailDocumentSelectionTokenBySkill[skillId] = token

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            guard screenState.detailDocumentSelectionTokenBySkill[skillId] == token else { return }
            screenState.detailDocumentTabIdBySkill[skillId] = documentId
            screenState.pendingDetailDocumentIdBySkill[skillId] = nil
        }
    }

    private func scheduleGroupDocumentSelection(groupId: String, documentId: String) {
        let currentId = screenState.detailDocumentTabIdByGroup[groupId]
        if currentId == documentId, screenState.pendingDetailDocumentIdByGroup[groupId] == nil {
            return
        }
        screenState.pendingDetailDocumentIdByGroup[groupId] = documentId
        let token = nextSelectionToken(screenState.detailDocumentSelectionTokenByGroup[groupId])
        screenState.detailDocumentSelectionTokenByGroup[groupId] = token

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            guard screenState.detailDocumentSelectionTokenByGroup[groupId] == token else { return }
            screenState.detailDocumentTabIdByGroup[groupId] = documentId
            screenState.pendingDetailDocumentIdByGroup[groupId] = nil
        }
    }

    private func nextSelectionToken(_ current: UInt64?) -> UInt64 {
        (current ?? 0) &+ 1
    }

    private func detailSkillLoadingPlaceholder() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(DetailLoadingLayout.skillDocumentTabPlaceholderWidths.enumerated()), id: \.offset) { _, width in
                        RoundedRectangle(cornerRadius: 8)
                            .fill(AppTheme.documentBlock(for: theme))
                            .frame(width: width, height: detailAgentItemHeight)
                    }
                }
            }
            detailContentCard {
                detailDocumentLoadingPlaceholder(lineCount: DetailLoadingLayout.skillDocumentLineCount)
            }
        }
    }

    private func detailDocumentLoadingPlaceholder(lineCount: Int = 10) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(t("detail.loading.document"))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }

            ForEach(0..<lineCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 5)
                    .fill(AppTheme.toolbarButtonBackground(for: theme))
                    .frame(width: placeholderLineWidth(for: index), height: 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func placeholderLineWidth(for index: Int) -> CGFloat {
        let widths: [CGFloat] = [520, 460, 560, 430, 540, 390]
        return widths[index % widths.count]
    }

    private func detailFallbackTitle(sourceId: String, fallbackRow: SourceRow?) -> String {
        guard let rawLocator = fallbackRow?.locator else {
            return sourceId
        }

        let locator = rawLocator.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        guard !locator.isEmpty else {
            return sourceId
        }

        let trimmed = locator
            .replacingOccurrences(of: ".git", with: "")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let components = trimmed.split(separator: "/").map(String.init)

        if locator.hasPrefix("clawhub:"), let slug = locator.split(separator: ":").last?.split(separator: "@").first {
            return String(slug.split(separator: "/").last ?? Substring(sourceId))
        }

        if components.count >= 2, locator.contains("github.com") || locator.firstIndex(of: "/") != nil {
            return components.last ?? sourceId
        }

        return sourceId
    }

    private func detailToggleButton(
        selection: SelectionState,
        isLoading: Bool = false,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(detailSwitchText(selection))
                        .frame(width: detailToggleWidth, height: detailToggleHeight)
                        .background(detailSwitchFill(selection))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Text(detailSwitchLabel(selection))
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: detailToggleWidth, height: detailToggleHeight)
                        .background(detailSwitchFill(selection))
                        .foregroundStyle(detailSwitchText(selection))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .buttonStyle(.plain)
        .desktopMotionChip(
            kind: .switch,
            theme: theme,
            accent: accent,
            isEnabled: !isLoading && !isDisabled,
            isSelected: selection == .full
        )
        .disabled(isLoading || isDisabled)
    }

    private func detailSwitchLabel(_ selection: SelectionState) -> String {
        switch selection {
        case .empty: return t("common.selection.off")
        case .partial: return t("common.selection.partial")
        case .full: return t("common.selection.on")
        }
    }

    private func detailSwitchFill(_ selection: SelectionState) -> Color {
        AppTheme.selectionControlFill(selection, for: theme)
    }

    private func detailSwitchText(_ selection: SelectionState) -> Color {
        AppTheme.selectionControlText(selection, for: theme)
    }

    private func documentTabChip(
        title: String,
        isSelected: Bool,
        externalURL: String?,
        onSelect: @escaping () -> Void
    ) -> some View {
        ZStack(alignment: .trailing) {
            Button(action: onSelect) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 10)
                    .padding(.trailing, externalURL == nil ? 10 : 30)
                    .frame(height: detailAgentItemHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let externalURL {
                Button {
                    openExternalURL(externalURL)
                } label: {
                    actionIcon(.externalLink, size: 10)
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(isSelected ? AppTheme.brand(for: accent, in: theme).opacity(0.22) : AppTheme.documentBlock(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .desktopMotionChip(
            kind: .tab,
            theme: theme,
            accent: accent,
            isEnabled: true,
            isSelected: isSelected
        )
    }

    @ViewBuilder
    private func actionIcon(_ icon: ActionIcon, size: CGFloat, foreground: NSColor? = nil) -> some View {
        if let foreground, let image = icon.symbolImage(size: size, foreground: foreground) {
            Image(nsImage: image)
                .renderingMode(.original)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else if let image = icon.image(size: size) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }

    private func emptyState(title: String, subtitle: String, chromed: Bool = true) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
            Text(subtitle)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .modifier(EmptyStateChrome(theme: theme, enabled: chromed))
    }

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }
}

extension DetailScreen {
    static func localizedDocumentTitle(_ document: DetailViewModel.DocumentDescriptor, locale: Locale) -> String {
        if document.id == "group:filetree" {
            return L10n.string("detail.document.file_tree", locale: locale)
        }
        return document.title
    }

    static func localizedDocumentTitle(_ document: DetailViewModel.DocumentTab, locale: Locale) -> String {
        if document.id == "group:filetree" {
            return L10n.string("detail.document.file_tree", locale: locale)
        }
        return document.title
    }
}

enum DetailInfoLayout {
    struct Item: Identifiable, Equatable {
        let id: String
        let icon: DetailInfoIcon
        let text: String
    }

    private final class WordCountCache: @unchecked Sendable {
        struct Key: Hashable {
            let utf8Count: Int
            let hashA: UInt64
            let hashB: UInt64
        }

        static let shared = WordCountCache()
        private let lock = NSLock()
        private var counts: [Key: Int] = [:]

        static func makeKey(for content: String) -> Key {
            var h1: UInt64 = 0xcbf29ce484222325
            var h2: UInt64 = 0x84222325cbf29ce4
            var count = 0
            for byte in content.utf8 {
                let b = UInt64(byte)
                h1 = (h1 ^ b) &* 0x100000001b3
                h2 = ((h2 << 5) &+ h2) ^ b
                count += 1
            }
            return Key(utf8Count: count, hashA: h1, hashB: h2)
        }

        func get(_ key: Key) -> Int? {
            lock.lock()
            let value = counts[key]
            lock.unlock()
            return value
        }

        func set(_ count: Int, for key: Key) {
            lock.lock()
            if counts.count >= 256 {
                counts.removeAll(keepingCapacity: true)
            }
            counts[key] = count
            lock.unlock()
        }
    }

    static func wordCount(from content: String?) -> Int? {
        guard let content, !content.isEmpty else {
            return nil
        }
        let cacheKey = WordCountCache.makeKey(for: content)
        if let cached = WordCountCache.shared.get(cacheKey) {
            return cached == 0 ? nil : cached
        }
        var count = 0
        var inWord = false
        for scalar in content.unicodeScalars {
            let isSeparator = scalar == "#" || scalar == "`" || scalar == "*" || scalar == ">"
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
            if isSeparator {
                inWord = false
            } else if !inWord {
                count += 1
                inWord = true
            }
        }
        WordCountCache.shared.set(count, for: cacheKey)
        return count == 0 ? nil : count
    }

    static func headerItems(version: String?, documentContent: String?, locale: Locale) -> [Item] {
        var items: [Item] = []
        if let versionText = normalizedVersionText(version, locale: locale) {
            items.append(Item(id: "version", icon: .version, text: versionText))
        }
        if let wordCount = wordCount(from: documentContent) {
            items.append(Item(id: "word-count", icon: .wordCount, text: String(wordCount)))
        }
        return items
    }

    static func normalizedVersionText(_ version: String?, locale: Locale) -> String? {
        guard let version, !version.isEmpty else {
            return nil
        }
        _ = locale
        return version.lowercased().hasPrefix("v") ? version : "v\(version)"
    }
}

enum DetailSidebarLayout {
    static let headerMinHeight: CGFloat = 84
    static let groupRowHeight: CGFloat = 64
    static let skillRowHeight: CGFloat = 60
    static let skillDividerHeight: CGFloat = 10
    static let indicatorHeight: CGFloat = 36
    static let selectionTransitionDelayMilliseconds = 80

    static func indicatorFrame(itemId: String?, skillIds: [String]) -> CGRect? {
        guard let itemId else {
            return nil
        }
        if itemId.hasPrefix("group:") {
            return CGRect(
                x: 0,
                y: (groupRowHeight - indicatorHeight) / 2,
                width: 4,
                height: indicatorHeight
            )
        }
        guard itemId.hasPrefix("skill:") else {
            return nil
        }
        let skillId = itemId.replacingOccurrences(of: "skill:", with: "")
        let index = max(0, skillIds.firstIndex(of: skillId) ?? 0)
        let originY = groupRowHeight
            + skillDividerHeight
            + CGFloat(index) * skillRowHeight
            + ((skillRowHeight - indicatorHeight) / 2)
        return CGRect(x: 0, y: originY, width: 4, height: indicatorHeight)
    }

    static func sidebarVersionText(_ version: String?, locale: Locale) -> String {
        guard let version, !version.isEmpty else {
            return " "
        }
        let normalizedVersion = version.lowercased().hasPrefix("v") ? version : "v\(version)"
        return L10n.string("detail.version", locale: locale, arguments: [normalizedVersion])
    }
}

enum DetailTreeLayout {
    static let guideColumnWidth: CGFloat = 16
    static let iconColumnWidth: CGFloat = 14
    static let rowHeight: CGFloat = 28
    static let contentSpacing: CGFloat = 6
    static let rowTrailingPadding: CGFloat = 8
    static let iconColumnLeadingInset: CGFloat = 0
    static let guideStrokeOffset: CGFloat = guideColumnWidth / 2

    static func nodeLeadWidth(for depth: Int) -> CGFloat {
        let guideWidth = depth > 0 ? guideColumnWidth : 0
        return guideWidth + contentSpacing
    }

    static func branchLineWidth(for depth: Int) -> CGFloat {
        max(0, nodeLeadWidth(for: depth) - guideStrokeOffset)
    }
}

@MainActor
enum DetailInfoIcon {
    case version
    case wordCount

    var image: NSImage? {
        switch self {
        case .version:
            return DetailInfoIconLibrary.image(for: .version)
        case .wordCount:
            return DetailInfoIconLibrary.image(for: .wordCount)
        }
    }
}

@MainActor
private enum DetailHeaderStatIcon {
    case skills
    case downloads
    case star
    case github
    case localFile

    var image: NSImage? {
        switch self {
        case .skills:
            return GroupMetadataIconLibrary.image(for: .skills)
        case .downloads:
            return GroupMetadataIconLibrary.image(for: .download)
        case .star:
            return GroupMetadataIconLibrary.image(for: .star)
        case .github:
            return GroupMetadataIconLibrary.image(for: .github)
        case .localFile:
            return GroupMetadataIconLibrary.image(for: .localFile)
        }
    }
}

private extension Array where Element == FileTreeItem {
    func skillRootItemId(for skillId: String) -> String? {
        for item in self {
            if item.skillId == skillId, item.isSkillRoot {
                return item.id
            }
            if let nested = item.children.skillRootItemId(for: skillId) {
                return nested
            }
        }
        return nil
    }

    func pathIds(to targetId: String) -> [String]? {
        for item in self {
            if item.id == targetId {
                return [item.id]
            }
            if let nested = item.children.pathIds(to: targetId) {
                return [item.id] + nested
            }
        }
        return nil
    }
}

enum DetailLoadingLayout {
    static let groupAgentPlaceholderWidths: [CGFloat] = [120, 132, 118]
    static let groupDocumentTabPlaceholderWidths: [CGFloat] = [86, 98, 82]
    static let groupDocumentLineCount = 10
    static let skillDocumentTabPlaceholderWidths: [CGFloat] = [92, 84, 106]
    static let skillDocumentLineCount = 12
}

private struct DetailResizableNoteSection: View {
    let noteKey: String
    let title: String
    let placeholder: String
    let saveTitle: String
    let savedTitle: String
    let persistedText: String
    let noteSource: String?
    let aiSourceBadgeTitle: String
    let aiDraftTitle: String
    let aiDraftingTitle: String
    let aiFillMissingTitle: String
    let aiFillingTitle: String
    let cancelTitle: String
    let isDraftingWithAI: Bool
    let isFillingMissingNotes: Bool
    @Binding var draft: String
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let onSyncKey: () -> Void
    let onSave: (String) -> Bool
    let onDraftWithAI: ((Bool, String) -> Void)?
    let onCancelDraftWithAI: (() -> Void)?
    let onFillMissingNotes: (() -> Void)?
    let onCancelFillMissingNotes: (() -> Void)?

    @State private var editorHeight: CGFloat = 76
    @State private var dragStartHeight: CGFloat?
    @State private var isHoveringHandle = false
    @State private var hasPushedResizeCursor = false
    @State private var justSaved = false
    @State private var savedFeedbackTask: Task<Void, Never>?

    private var isDirty: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
            != persistedText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .textCase(.uppercase)

                if noteSource == "ai" {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(aiSourceBadgeTitle)
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(AppTheme.aiAccentBackground(for: accent, in: theme))
                    .clipShape(Capsule())
                    .overlay {
                        Capsule()
                            .stroke(AppTheme.aiAccentBorder(for: accent, in: theme), lineWidth: 0.5)
                    }
                }

                Spacer(minLength: 8)

                if isDirty {
                    Button {
                        if onSave(draft) {
                            showSavedFeedback()
                        }
                    } label: {
                        Text(saveTitle)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AppTheme.pageBackground(for: theme))
                            .padding(.horizontal, 9)
                            .frame(height: 20)
                            .background(AppTheme.brand(for: accent, in: theme))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else if justSaved {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                        Text(savedTitle)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(AppTheme.statusSuccess(for: theme))
                    .transition(.opacity)
                }

                if let onFillMissingNotes {
                    noteAIButton(
                        title: isFillingMissingNotes ? aiFillingTitle : aiFillMissingTitle,
                        isLoading: isFillingMissingNotes,
                        isDisabled: isFillingMissingNotes || isDraftingWithAI,
                        action: onFillMissingNotes
                    )
                    if isFillingMissingNotes, let onCancelFillMissingNotes {
                        noteAICancelButton(action: onCancelFillMissingNotes)
                    }
                }

                if let onDraftWithAI {
                    noteAIButton(
                        title: isDraftingWithAI ? aiDraftingTitle : aiDraftTitle,
                        isLoading: isDraftingWithAI,
                        isDisabled: isDraftingWithAI || isFillingMissingNotes,
                        action: { onDraftWithAI(isDirty, draft) }
                    )
                    if isDraftingWithAI, let onCancelDraftWithAI {
                        noteAICancelButton(action: onCancelDraftWithAI)
                    }
                }
            }
            .frame(minHeight: 20)

            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text(placeholder)
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.textMuted(for: theme).opacity(0.55))
                            .padding(.top, 2)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $draft)
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textPrimary(for: theme))
                        .scrollContentBackground(.hidden)
                        .background(Color.clear)
                        .frame(height: editorHeight)
                }

                HStack {
                    Spacer(minLength: 0)
                    Capsule()
                        .fill(
                            AppTheme.textMuted(for: theme).opacity(
                                (isHoveringHandle || dragStartHeight != nil) ? 0.55 : 0.22
                            )
                        )
                        .frame(width: 30, height: 3)
                    Spacer(minLength: 0)
                }
                .frame(height: 10)
                .contentShape(Rectangle())
                .onHover { hovering in
                    isHoveringHandle = hovering
                    updateResizeCursor(active: hovering || dragStartHeight != nil)
                }
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            let start = dragStartHeight ?? editorHeight
                            if dragStartHeight == nil {
                                dragStartHeight = start
                                updateResizeCursor(active: true)
                            }
                            editorHeight = min(320, max(56, start + value.translation.height))
                        }
                        .onEnded { _ in
                            dragStartHeight = nil
                            updateResizeCursor(active: isHoveringHandle)
                        }
                )
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.documentBlock(for: theme))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            onSyncKey()
        }
        .onChange(of: noteKey) { _, _ in
            justSaved = false
            onSyncKey()
        }
        .onChange(of: persistedText) { _, newValue in
            if draft != newValue {
                draft = newValue
            }
        }
        .onDisappear {
            savedFeedbackTask?.cancel()
            updateResizeCursor(active: false)
        }
    }

    private func noteAIButton(
        title: String,
        isLoading: Bool,
        isDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.72)
                        .frame(width: 10, height: 10)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(AppTheme.aiAccentForeground(for: accent, in: theme))
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(AppTheme.aiAccentBackground(for: accent, in: theme))
            .clipShape(Capsule())
            .overlay {
                Capsule()
                    .stroke(AppTheme.aiAccentBorder(for: accent, in: theme), lineWidth: 0.6)
            }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled && !isLoading ? 0.5 : 1)
    }

    private func noteAICancelButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(cancelTitle)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary(for: theme))
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(AppTheme.pageBackground(for: theme))
                .clipShape(Capsule())
                .overlay {
                    Capsule()
                        .stroke(AppTheme.cardBorder(for: theme), lineWidth: 0.6)
                }
        }
        .buttonStyle(.plain)
    }

    private func showSavedFeedback() {
        savedFeedbackTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) {
            justSaved = true
        }
        savedFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                justSaved = false
            }
        }
    }

    private func updateResizeCursor(active: Bool) {
        if active && !hasPushedResizeCursor {
            NSCursor.resizeUpDown.push()
            hasPushedResizeCursor = true
        } else if !active && hasPushedResizeCursor {
            NSCursor.pop()
            hasPushedResizeCursor = false
        }
    }
}

private struct DetailSecurityReviewSection: View {
    let groupId: String
    let leafId: String
    let scanState: SecurityScanViewState
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let locale: Locale
    let onRetry: () -> Void

    @State private var isExpanded = false

    private func t(_ key: String, _ arguments: CVarArg...) -> String {
        L10n.string(key, locale: locale, arguments: arguments)
    }

    private func warningCount(for report: SecurityScanReportViewData) -> Int {
        max(report.warningCount, report.findings.filter { $0.level == "warning" }.count)
    }

    private func noteCount(for report: SecurityScanReportViewData) -> Int {
        max(report.noteCount, report.findings.filter { $0.level != "warning" }.count)
    }

    private func requiresAttention(for report: SecurityScanReportViewData) -> Bool {
        warningCount(for: report) > 0 || report.isReviewRequired || report.coverage == "partial"
    }

    private var canExpand: Bool {
        switch scanState {
        case .loaded, .failed:
            return true
        case .loading, .unavailable:
            return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    guard canExpand else { return }
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        leadingStatusIcon

                        Text(t("security.scan.title"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary(for: theme))

                        statusBadgeOrText

                        Spacer(minLength: 8)

                        if canExpand {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textMuted(for: theme))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canExpand)

                if case .failed = scanState {
                    Button(t("security.scan.retry"), action: onRetry)
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.brand(for: accent, in: theme))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if isExpanded {
                expandedContent
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.documentBlock(for: theme))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onChange(of: leafId) { _, _ in
            isExpanded = false
        }
    }

    @ViewBuilder
    private var leadingStatusIcon: some View {
        switch scanState {
        case .loading:
            ProgressView()
                .controlSize(.mini)
                .frame(width: 14, height: 14)
        case .loaded(let report):
            if !requiresAttention(for: report) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.statusSuccess(for: theme))
            } else {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.statusWarning(for: theme))
            }
        case .failed, .unavailable:
            Image(systemName: "shield")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        }
    }

    @ViewBuilder
    private var statusBadgeOrText: some View {
        switch scanState {
        case .loading:
            Text(t("security.scan.scanning_short"))
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        case .unavailable:
            Text(t("security.scan.unavailable"))
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(AppTheme.textMuted(for: theme))
        case .failed:
            Text(t("security.scan.unavailable"))
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(AppTheme.statusWarning(for: theme))
        case .loaded(let report):
            let warnings = warningCount(for: report)
            let notes = noteCount(for: report)
            if !requiresAttention(for: report) {
                HStack(spacing: 5) {
                    Text(t("security.scan.clean"))
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(AppTheme.textMuted(for: theme))
                    if notes > 0 {
                        Text("·")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                        Text(t("security.scan.note_count", "\(notes)"))
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Text(warnings > 0 ? t("security.scan.warning_count", "\(warnings)") : t("security.scan.partial"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.statusWarning(for: theme))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.18 : 0.11))
                        .clipShape(Capsule())
                    if notes > 0 {
                        Text(t("security.scan.note_count", "\(notes)"))
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var expandedContent: some View {
        switch scanState {
        case .failed(let message):
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .fixedSize(horizontal: false, vertical: true)
        case .loaded(let report):
            if report.findings.isEmpty {
                Text(t("security.scan.clean_detail"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(report.findings) { finding in
                        let isWarning = finding.level == "warning"
                        let pillTint = isWarning
                            ? AppTheme.statusWarning(for: theme)
                            : AppTheme.textMuted(for: theme)
                        let pillBackground = isWarning
                            ? AppTheme.statusWarning(for: theme).opacity(theme == .dark ? 0.18 : 0.11)
                            : AppTheme.textMuted(for: theme).opacity(theme == .dark ? 0.16 : 0.10)
                        let location = finding.line > 0 ? "\(finding.file):\(finding.line)" : finding.file

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(SecurityFindingKindLocalizer.localizedLabel(for: finding.kind, locale: locale))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(pillTint)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(pillBackground)
                                    .clipShape(Capsule())
                                Text(location)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(AppTheme.textMuted(for: theme))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            if !finding.snippet.isEmpty {
                                Text(finding.snippet)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(AppTheme.textPrimary(for: theme))
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.pageBackground(for: theme))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
        case .loading, .unavailable:
            EmptyView()
        }
    }
}
