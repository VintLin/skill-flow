import Observation
import SwiftUI

@MainActor
final class HomeScreenContainer {
    struct HomeSortKey {
        let pinRank: Int
        let tagRank: Int
        let name: String
    }

    private struct VisibleCardsCacheKey: Equatable {
        let groupCardsRevision: UInt64
        let cardCount: Int
        let firstCardId: String?
        let lastCardId: String?
        let snapshotRevision: UInt64
        let statusFilterId: String
        let sourceTypeFilterId: String
        let agentFilterId: String?
        let pinnedSourceIds: [String]
    }

    private struct AuthorGroupedCardsCacheKey: Equatable {
        let groupCardsRevision: UInt64
        let cardCount: Int
        let firstCardId: String?
        let lastCardId: String?
        let localeIdentifier: String
    }

    private let state: DesktopAppState
    private let groupTagController: GroupTagController
    private let workspaceMemoryStore: DesktopWorkspaceMemoryStore
    private var persistViewPreferencesTask: Task<Void, Never>?
    private var visibleCardsCacheKey: VisibleCardsCacheKey?
    private var cachedVisibleCards: [GroupCardModel] = []
    private var authorGroupedCardsCacheKey: AuthorGroupedCardsCacheKey?
    private var cachedAuthorGroupedCards: [GroupCardModel] = []
    let viewModel: HomeViewModel
    let mainViewModel: MainViewModel
    let settingsViewModel: SettingsViewModel
    let importContainer: ImportScreenContainer
    let detailContainer: DetailScreenContainer
    let navigation: MainView.NavigationActions

    init(
        state: DesktopAppState,
        mainViewModel: MainViewModel,
        groupTagController: GroupTagController,
        settingsViewModel: SettingsViewModel,
        importContainer: ImportScreenContainer,
        detailContainer: DetailScreenContainer,
        workspaceMemoryStore: DesktopWorkspaceMemoryStore = .makeShared()
    ) {
        self.state = state
        self.groupTagController = groupTagController
        self.workspaceMemoryStore = workspaceMemoryStore
        let storedPrefs = workspaceMemoryStore.loadViewPreferences()
        state.view.homeLayout = storedPrefs.homeLayout
        state.view.homeGroupingMode = storedPrefs.homeGroupingMode
        state.view.collapsedAuthorKeys = Set(storedPrefs.collapsedAuthorKeys.map { $0.lowercased() })
        self.viewModel = HomeViewModel(state: state, workspaceMemoryStore: workspaceMemoryStore)
        self.mainViewModel = mainViewModel
        self.settingsViewModel = settingsViewModel
        self.importContainer = importContainer
        self.detailContainer = detailContainer
        self.navigation = MainView.NavigationActions(
            showHome: { [weak state] in
                state?.view.currentRoute = .home
            },
            showDetail: { [weak state] sourceId in
                state?.view.currentRoute = .detail(sourceId: sourceId)
            },
            showImportPage: { [weak state] in
                state?.view.currentRoute = .importPage
            },
            showVirtualGroupOrganizer: { [weak state] selectedGroupId in
                state?.view.currentRoute = .virtualGroupOrganizer(selectedGroupId: selectedGroupId)
            },
            showUsage: { [weak state] in
                state?.view.currentRoute = .usage
            },
            showSettings: { [weak state] in
                state?.view.currentRoute = .settings
            }
        )
        self.mainViewModel.bindRouteState(state)
        observeMainViewModelState()
    }

    func showImportPage() async {
        state.view.currentRoute = .importPage
        let query = ImportLocatorParser.normalize(mainViewModel.searchQuery)
        guard !query.isEmpty else {
            await importContainer.clearSearch()
            return
        }
        await importContainer.submitDirectLocator(query)
    }

    func visibleGroupCards(locale: Locale) -> [GroupCardModel] {
        return mainViewModel.filteredHomeGroupCards(locale: locale).filter { card in
            groupTagController.matchesHomeFilter(
                sourceId: card.id,
                sourceIds: mainViewModel.sourceIds,
                locale: locale
            )
        }
    }

    func homeTagSnapshot(locale: Locale) -> GroupTagController.HomeSnapshot {
        groupTagController.homeSnapshot(sourceIds: mainViewModel.sourceIds, locale: locale)
    }

    func visibleGroupCards(
        from cards: [GroupCardModel],
        snapshot: GroupTagController.HomeSnapshot
    ) -> [GroupCardModel] {
        let pinned = mainViewModel.pinnedSourceIds
        let cacheKey = VisibleCardsCacheKey(
            groupCardsRevision: mainViewModel.groupCardsCacheRevision,
            cardCount: cards.count,
            firstCardId: cards.first?.id,
            lastCardId: cards.last?.id,
            snapshotRevision: snapshot.revision,
            statusFilterId: mainViewModel.selectedHomeStatusFilterId,
            sourceTypeFilterId: mainViewModel.selectedHomeSourceTypeFilterId,
            agentFilterId: mainViewModel.effectiveSelectedHomeAgentFilterId,
            pinnedSourceIds: pinned
        )
        if snapshot.revision > 0, visibleCardsCacheKey == cacheKey {
            return cachedVisibleCards
        }
        let filtered = cards.filter { card in
            snapshot.contains(sourceId: card.id)
                && mainViewModel.matchesHomeSidebarFilters(card)
        }
        let sorted = Self.sortedHomeGroupCards(
            filtered,
            snapshot: snapshot,
            pinnedSourceIds: pinned
        )
        if snapshot.revision > 0 {
            visibleCardsCacheKey = cacheKey
            cachedVisibleCards = sorted
        }
        return sorted
    }

    static func sortedHomeGroupCards(
        _ cards: [GroupCardModel],
        snapshot: GroupTagController.HomeSnapshot,
        pinnedSourceIds: [String]
    ) -> [GroupCardModel] {
        let sortKeys = makeHomeSortKeys(
            for: cards,
            snapshot: snapshot,
            pinnedSourceIds: pinnedSourceIds,
            nameKey: homeNameSortKey
        )

        return cards.sorted { lhs, rhs in
            guard let left = sortKeys[lhs.id], let right = sortKeys[rhs.id] else {
                return lhs.id.localizedCaseInsensitiveCompare(rhs.id) == .orderedAscending
            }
            if left.pinRank != right.pinRank {
                return left.pinRank < right.pinRank
            }

            if left.tagRank != right.tagRank {
                return left.tagRank < right.tagRank
            }

            if left.name != right.name {
                return left.name < right.name
            }

            return lhs.id.localizedCaseInsensitiveCompare(rhs.id) == .orderedAscending
        }
    }

    static func makeHomeSortKeys(
        for cards: [GroupCardModel],
        snapshot: GroupTagController.HomeSnapshot,
        pinnedSourceIds: [String],
        nameKey: (String) -> String
    ) -> [String: HomeSortKey] {
        var pinRanks: [String: Int] = [:]
        for (index, sourceId) in pinnedSourceIds.enumerated() where pinRanks[sourceId] == nil {
            pinRanks[sourceId] = index
        }

        var keys: [String: HomeSortKey] = [:]
        keys.reserveCapacity(cards.count)
        for card in cards {
            keys[card.id] = HomeSortKey(
                pinRank: pinRanks[card.id] ?? Int.max,
                tagRank: firstTagRank(for: card.id, snapshot: snapshot),
                name: nameKey(card.title)
            )
        }
        return keys
    }

    var homeGroupingMode: HomeGroupingMode {
        state.view.homeGroupingMode
    }

    var collapsedAuthorKeys: Set<String> {
        state.view.collapsedAuthorKeys
    }

    func setHomeGroupingMode(_ mode: HomeGroupingMode) {
        guard state.view.homeGroupingMode != mode else { return }
        state.view.homeGroupingMode = mode
        persistViewPreferencesUpdate { preferences in
            preferences.homeGroupingMode = mode
        }
    }

    func toggleAuthorSectionCollapsed(_ authorKey: String) {
        let normalized = AuthorGroupingResolver.normalizedAuthorKey(authorKey)
        if state.view.collapsedAuthorKeys.contains(normalized) {
            state.view.collapsedAuthorKeys.remove(normalized)
        } else {
            state.view.collapsedAuthorKeys.insert(normalized)
        }
        let updatedKeys = Array(state.view.collapsedAuthorKeys).sorted()
        persistViewPreferencesUpdate { preferences in
            preferences.collapsedAuthorKeys = updatedKeys
        }
    }

    func reloadViewPreferences() {
        let storedPrefs = workspaceMemoryStore.loadViewPreferences()
        state.view.homeLayout = storedPrefs.homeLayout
        state.view.lastAgentViewId = storedPrefs.lastAgentViewId
        state.view.collapsedMatrixGroupIds = Set(storedPrefs.collapsedMatrixGroupIds)
        state.view.homeGroupingMode = storedPrefs.homeGroupingMode
        state.view.collapsedAuthorKeys = Set(
            storedPrefs.collapsedAuthorKeys.map { AuthorGroupingResolver.normalizedAuthorKey($0) }
        )
    }

    func flushPendingViewPreferencesPersistence() async {
        await persistViewPreferencesTask?.value
    }

    private func persistViewPreferencesUpdate(_ transform: @escaping @Sendable (inout DesktopViewPreferences) -> Void) {
        let store = workspaceMemoryStore
        let previous = persistViewPreferencesTask
        persistViewPreferencesTask = Task.detached(priority: .utility) {
            await previous?.value
            store.updateViewPreferences(transform)
        }
    }

    func cachedAuthorGroupedCards(
        from cards: [GroupCardModel],
        locale: Locale
    ) -> [GroupCardModel] {
        let cacheKey = AuthorGroupedCardsCacheKey(
            groupCardsRevision: mainViewModel.groupCardsCacheRevision,
            cardCount: cards.count,
            firstCardId: cards.first?.id,
            lastCardId: cards.last?.id,
            localeIdentifier: locale.identifier
        )
        if authorGroupedCardsCacheKey == cacheKey {
            return cachedAuthorGroupedCards
        }
        let grouped = Self.authorGroupedCards(from: cards, locale: locale)
        authorGroupedCardsCacheKey = cacheKey
        cachedAuthorGroupedCards = grouped
        return grouped
    }

    /// Aggregates repo cards sharing the same author into a single GroupCardModel per author
    /// containing all of that author's skills. Sources without a resolved author, virtual groups,
    /// and legacy frozen collections remain standalone repo/group cards.
    static func authorGroupedCards(
        from cards: [GroupCardModel],
        locale: Locale = .current
    ) -> [GroupCardModel] {
        enum BucketEntry {
            case author(String)
            case passthrough(GroupCardModel)
        }

        var authorBuckets: [String: (handle: String, members: [GroupCardModel])] = [:]
        var orderedEntries: [BucketEntry] = []

        for card in cards {
            if card.isVirtualGroup || card.isLegacyFrozenCollection {
                orderedEntries.append(.passthrough(card))
                continue
            }
            if let rawAuthor = card.resolvedAuthor,
               let handle = AuthorGroupingResolver.normalizedAuthorHandle(rawAuthor) {
                let key = AuthorGroupingResolver.normalizedAuthorKey(handle)
                if var existing = authorBuckets[key] {
                    existing.members.append(card)
                    authorBuckets[key] = existing
                } else {
                    authorBuckets[key] = (handle: handle, members: [card])
                    orderedEntries.append(.author(key))
                }
            } else {
                orderedEntries.append(.passthrough(card))
            }
        }

        var result: [GroupCardModel] = []
        result.reserveCapacity(orderedEntries.count)

        for entry in orderedEntries {
            switch entry {
            case .passthrough(let card):
                result.append(card)
            case .author(let key):
                guard let bucket = authorBuckets[key], !bucket.members.isEmpty else { continue }
                result.append(makeAuthorGroupCard(handle: bucket.handle, members: bucket.members, locale: locale))
            }
        }

        // Keep pinned cards first while preserving relative order within pinned and unpinned sets.
        let pinned = result.filter(\.isPinned)
        let unpinned = result.filter { !$0.isPinned }
        return pinned + unpinned
    }

    private static func makeAuthorGroupCard(
        handle: String,
        members: [GroupCardModel],
        locale: Locale
    ) -> GroupCardModel {
        let showsSkillSourceTitles = members.count > 1
        var combinedSkills: [GroupCardSkill] = []
        combinedSkills.reserveCapacity(members.reduce(0) { $0 + $1.skills.count })
        for member in members {
            for skill in member.skills {
                combinedSkills.append(
                    GroupCardSkill(
                        id: skill.id,
                        label: skill.label,
                        description: skill.description,
                        isEnabled: skill.isEnabled,
                        sourceId: skill.sourceId ?? member.id,
                        sourceTitle: showsSkillSourceTitles ? (skill.sourceTitle ?? member.title) : skill.sourceTitle,
                        highlightQuery: skill.highlightQuery,
                        privateNote: skill.privateNote
                    )
                )
            }
        }

        let enabledSkillCount = combinedSkills.filter(\.isEnabled).count
        let skillSelection: SelectionState
        if combinedSkills.isEmpty || enabledSkillCount == 0 {
            skillSelection = .empty
        } else if enabledSkillCount == combinedSkills.count {
            skillSelection = .full
        } else {
            skillSelection = .partial
        }

        let controllableMembers = members.filter { !$0.isExternalOwnership }
        let targetTemplates = controllableMembers.first?.targets ?? []
        let aggregatedTargets: [GroupCardTarget] = targetTemplates.map { template in
            let states = controllableMembers.map { member -> TargetSelectionTriState in
                member.targets.first(where: { $0.id == template.id })?.selectionState ?? .none
            }
            let resolvedState: TargetSelectionTriState
            if states.allSatisfy({ $0 == .all }) {
                resolvedState = .all
            } else if states.allSatisfy({ $0 == .none }) {
                resolvedState = .none
            } else {
                resolvedState = .partial
            }
            return GroupCardTarget(
                id: template.id,
                label: template.label,
                shortLabel: template.shortLabel,
                isEnabled: resolvedState != .none,
                selectionState: resolvedState
            )
        }

        let targetSelection: SelectionState
        if aggregatedTargets.isEmpty {
            targetSelection = .empty
        } else {
            let allCount = aggregatedTargets.filter { $0.selectionState == .all }.count
            let partialCount = aggregatedTargets.filter { $0.selectionState == .partial }.count
            if allCount == aggregatedTargets.count {
                targetSelection = .full
            } else if allCount == 0 && partialCount == 0 {
                targetSelection = .empty
            } else {
                targetSelection = .partial
            }
        }

        let health: String
        if members.contains(where: { $0.health.uppercased() == "ERROR" }) {
            health = "ERROR"
        } else if members.contains(where: { $0.health.uppercased() == "WARNING" }) {
            health = "WARNING"
        } else {
            health = members.first?.health ?? "HEALTHY"
        }

        let saveState: SaveState
        if let saving = members.first(where: { $0.saveState.phase == .saving }) {
            saveState = saving.saveState
        } else if let failed = members.first(where: { $0.saveState.phase == .failed }) {
            saveState = failed.saveState
        } else if let saved = members.first(where: { $0.saveState.phase == .saved }) {
            saveState = saved.saveState
        } else {
            saveState = SaveState(phase: .idle, detail: nil)
        }

        let downloadCounts = members.compactMap(\.stats.downloadCount)
        let starCounts = members.compactMap(\.stats.starCount)
        let ownerSlug = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
        let allGitHub = members.allSatisfy {
            ($0.stats.githubURL?.lowercased().contains("github.com") == true)
                || $0.sourceLocator.lowercased().contains("github.com")
        }
        let githubURL: String? = members.count == 1
            ? members[0].stats.githubURL
            : (allGitHub && !ownerSlug.isEmpty ? "https://github.com/\(ownerSlug)" : nil)

        let byline: String = members.count == 1
            ? members[0].title
            : L10n.string("home.grouping.author_counts", locale: locale, arguments: [members.count, combinedSkills.count])

        let isExternalOnly = controllableMembers.isEmpty && members.allSatisfy(\.isExternalOwnership)

        return GroupCardModel(
            id: AuthorGroupingResolver.authorGroupId(for: handle),
            title: handle,
            showsRecentlyUpdatedIndicator: members.contains(where: \.showsRecentlyUpdatedIndicator),
            originalDisplayName: handle,
            byline: byline,
            headerMetaLine: isExternalOnly ? members.first?.headerMetaLine : nil,
            groupPath: members.count == 1 ? members[0].groupPath : nil,
            sourceKind: "author-group",
            sourceLocator: members.count == 1 ? members[0].sourceLocator : "author://\(ownerSlug)",
            isPinned: members.contains(where: \.isPinned),
            health: health,
            warningCount: members.reduce(0) { $0 + $1.warningCount },
            errorCount: members.reduce(0) { $0 + $1.errorCount },
            updateStatus: members.first(where: { $0.updateStatus != nil })?.updateStatus,
            skillSelection: skillSelection,
            targetSelection: targetSelection,
            stats: GroupCardStats(
                downloadCount: downloadCounts.isEmpty ? nil : downloadCounts.reduce(0, +),
                starCount: starCounts.isEmpty ? nil : starCounts.reduce(0, +),
                githubURL: githubURL,
                localPath: members.count == 1 ? members[0].stats.localPath : nil
            ),
            skillsLoading: members.contains(where: \.skillsLoading),
            targetsLoading: members.contains(where: \.targetsLoading),
            skills: combinedSkills,
            targets: aggregatedTargets,
            saveState: saveState,
            privateNote: members.count == 1 ? members[0].privateNote : nil,
            resolvedAuthor: handle,
            memberSourceIds: members.map(\.id),
            localMode: members.count == 1 ? members[0].localMode : nil,
            availability: members.count == 1 ? members[0].availability : nil,
            duplicateLeafs: members.flatMap(\.duplicateLeafs),
            virtualGroupMeta: nil,
            movedOutLeafCount: members.reduce(0) { $0 + $1.movedOutLeafCount },
            movedOutGroups: [],
            legacyFrozenCollection: false,
            isExternalOwnership: isExternalOnly
        )
    }

    static func authorGroupedSections(
        from cards: [GroupCardModel],
        collapsedAuthorKeys: Set<String>
    ) -> [HomeAuthorSection] {
        let normalizedCollapsed = Set(collapsedAuthorKeys.map { AuthorGroupingResolver.normalizedAuthorKey($0) })
        var pinnedCards: [GroupCardModel] = []
        var authorBuckets: [String: (display: String, cards: [GroupCardModel])] = [:]
        var authorOrder: [String] = []
        var standaloneCards: [GroupCardModel] = []

        for card in cards {
            if card.isPinned {
                pinnedCards.append(card)
                continue
            }
            if card.isVirtualGroup || card.isLegacyFrozenCollection {
                standaloneCards.append(card)
                continue
            }
            if let author = card.resolvedAuthor,
               let normalizedDisplay = AuthorGroupingResolver.normalizedAuthorHandle(author) {
                let key = AuthorGroupingResolver.normalizedAuthorKey(normalizedDisplay)
                if var existing = authorBuckets[key] {
                    existing.cards.append(card)
                    authorBuckets[key] = existing
                } else {
                    authorBuckets[key] = (normalizedDisplay, [card])
                    authorOrder.append(key)
                }
            } else {
                standaloneCards.append(card)
            }
        }

        var sections: [HomeAuthorSection] = []
        if !pinnedCards.isEmpty {
            sections.append(
                HomeAuthorSection(
                    id: "section:pinned",
                    kind: .pinned,
                    authorHandle: nil,
                    cards: pinnedCards,
                    isCollapsed: false
                )
            )
        }

        let sortedAuthorKeys = authorOrder.sorted { lhs, rhs in
            let leftDisplay = authorBuckets[lhs]?.display ?? lhs
            let rightDisplay = authorBuckets[rhs]?.display ?? rhs
            return leftDisplay.localizedCaseInsensitiveCompare(rightDisplay) == .orderedAscending
        }
        for key in sortedAuthorKeys {
            guard let bucket = authorBuckets[key] else { continue }
            sections.append(
                HomeAuthorSection(
                    id: "author:\(key)",
                    kind: .author(key),
                    authorHandle: bucket.display,
                    cards: bucket.cards,
                    isCollapsed: normalizedCollapsed.contains(key)
                )
            )
        }

        if !standaloneCards.isEmpty {
            sections.append(
                HomeAuthorSection(
                    id: "section:standalone",
                    kind: .standalone,
                    authorHandle: nil,
                    cards: standaloneCards,
                    isCollapsed: false
                )
            )
        }

        return sections
    }

    func groupTags(for sourceId: String, locale: Locale) -> [GroupTagDisplayItem] {
        groupTagController.resolvedTags(forSourceId: sourceId, locale: locale)
    }

    func availableHomeTags(locale: Locale) -> [GroupTagDisplayItem] {
        groupTagController.availableHomeTags(sourceIds: mainViewModel.sourceIds, locale: locale)
    }

    func selectedHomeTagFilterKey(locale: Locale) -> String? {
        groupTagController.effectiveSelectedHomeFilterKey(sourceIds: mainViewModel.sourceIds, locale: locale)
    }

    func setSelectedHomeTagFilterKey(_ key: String?) {
        groupTagController.setSelectedHomeFilterKey(key)
    }

    func moveHomeTag(
        sourceTagID: String,
        targetTagID: String,
        placement: HomeTagMovePlacement,
        visibleTagIDs: [String]? = nil
    ) {
        groupTagController.moveHomeTag(
            sourceTagID: sourceTagID,
            targetTagID: targetTagID,
            placement: placement,
            visibleTagIDs: visibleTagIDs
        )
    }

    func hasCustomHomeTagOrder() -> Bool {
        groupTagController.hasCustomHomeTagOrder()
    }

    func resetHomeTagOrder() {
        groupTagController.resetHomeTagOrder()
    }

    func homeAgentFilterOptions() -> [HomeAgentFilterOption] {
        mainViewModel.homeAgentFilterOptions
    }

    func homeAgentFilterOptions(from cards: [GroupCardModel]) -> [HomeAgentFilterOption] {
        mainViewModel.homeAgentFilterOptions(from: cards)
    }

    func selectedHomeAgentFilterId() -> String? {
        mainViewModel.selectedHomeAgentFilterId
    }

    func setSelectedHomeAgentFilter(_ targetId: String?) {
        mainViewModel.setSelectedHomeAgentFilter(targetId)
    }

    func moveHomeAgent(
        sourceId: String,
        targetId: String,
        placement: HomeTagMovePlacement,
        visibleTargetIds: [String]
    ) {
        settingsViewModel.moveVisibleAgent(
            sourceId: sourceId,
            targetId: targetId,
            placement: placement,
            visibleTargetIds: visibleTargetIds
        )
    }

    func homeStatusFilterOptions() -> [HomeSidebarFilterOption] {
        mainViewModel.homeStatusFilterOptions
    }

    func homeStatusFilterOptions(from cards: [GroupCardModel]) -> [HomeSidebarFilterOption] {
        mainViewModel.homeStatusFilterOptions(from: cards)
    }

    func selectedHomeStatusFilterId() -> String {
        mainViewModel.selectedHomeStatusFilterId
    }

    func setSelectedHomeStatusFilter(_ filterId: String) {
        mainViewModel.setSelectedHomeStatusFilter(filterId)
    }

    func homeSourceTypeFilterOptions() -> [HomeSidebarFilterOption] {
        mainViewModel.homeSourceTypeFilterOptions
    }

    func homeSourceTypeFilterOptions(from cards: [GroupCardModel]) -> [HomeSidebarFilterOption] {
        mainViewModel.homeSourceTypeFilterOptions(from: cards)
    }

    func selectedHomeSourceTypeFilterId() -> String {
        mainViewModel.selectedHomeSourceTypeFilterId
    }

    func setSelectedHomeSourceTypeFilter(_ filterId: String) {
        mainViewModel.setSelectedHomeSourceTypeFilter(filterId)
    }

    func isHomeSidebarSectionExpanded(_ sectionId: String) -> Bool {
        state.view.expandedHomeSidebarSectionIds.contains(sectionId)
    }

    func toggleHomeSidebarSection(_ sectionId: String) {
        if state.view.expandedHomeSidebarSectionIds.contains(sectionId) {
            state.view.expandedHomeSidebarSectionIds.remove(sectionId)
        } else {
            state.view.expandedHomeSidebarSectionIds.insert(sectionId)
        }
    }

    struct ProjectScopePartitions: Equatable {
        let available: [RecentProjectScopeItem]
        let unavailable: [RecentProjectScopeItem]
    }

    static let unavailableProjectsSectionId = "unavailableProjects"

    func recentProjectScopes() -> [RecentProjectScopeItem] {
        mainViewModel.recentProjectScopes
    }

    func partitionedRecentProjectScopes() -> ProjectScopePartitions {
        Self.partitionProjectScopes(mainViewModel.recentProjectScopes)
    }

    static func partitionProjectScopes(_ projects: [RecentProjectScopeItem]) -> ProjectScopePartitions {
        var available: [RecentProjectScopeItem] = []
        var unavailable: [RecentProjectScopeItem] = []
        for item in projects {
            if item.isAvailable {
                available.append(item)
            } else {
                unavailable.append(item)
            }
        }
        return ProjectScopePartitions(available: available, unavailable: unavailable)
    }

    func isUnavailableProjectsExpanded() -> Bool {
        isHomeSidebarSectionExpanded(Self.unavailableProjectsSectionId)
    }

    func toggleUnavailableProjectsExpanded() {
        toggleHomeSidebarSection(Self.unavailableProjectsSectionId)
    }

    func selectProjectScope(_ scope: ProjectScopeSelection) async {
        await mainViewModel.selectProjectScope(scope)
    }

    func enabledGroupCount(forProjectId projectId: String) -> Int {
        mainViewModel.enabledGroupCount(forProjectId: projectId)
    }

    func refreshProjectScopes() async {
        await mainViewModel.refreshProjectScopes()
    }

    func handleHomeSearchSubmit(_ query: String) async -> Bool {
        let locator = ImportLocatorParser.normalize(query)
        guard !locator.isEmpty else {
            return false
        }

        state.view.currentRoute = .importPage
        await importContainer.submitDirectLocator(locator)
        return true
    }

    func tagSuggestions(for sourceId: String, locale: Locale) -> [GroupTagDisplayItem] {
        groupTagController.tagSuggestions(
            sourceIds: mainViewModel.sourceIds,
            excluding: sourceId,
            locale: locale
        )
    }

    func canAddTag(for sourceId: String, locale: Locale) -> Bool {
        groupTagController.canAddTag(forSourceId: sourceId, locale: locale)
    }

    func hasTags(for sourceId: String, locale: Locale) -> Bool {
        groupTagController.hasTags(forSourceId: sourceId, locale: locale)
    }

    func canAddTag(forSourceIds sourceIds: [String], locale: Locale) -> Bool {
        groupTagController.canAddTag(forSourceIds: sourceIds, locale: locale)
    }

    func tagSuggestions(forSourceIds memberSourceIds: [String], locale: Locale) -> [GroupTagDisplayItem] {
        groupTagController.tagSuggestions(
            sourceIds: mainViewModel.sourceIds,
            forMemberSourceIds: memberSourceIds,
            locale: locale
        )
    }

    func addCustomTag(_ title: String, accent: DesktopAccentColor?, toSourceId sourceId: String, locale: Locale) -> GroupTagMutationResult {
        let result = groupTagController.addCustomTag(title, accent: accent, toSourceId: sourceId, locale: locale)
        if let message = result.toastMessage(locale: locale) {
            mainViewModel.presentToast(message: message)
        }
        return result
    }

    func addCustomTag(_ title: String, accent: DesktopAccentColor?, toSourceIds sourceIds: [String], locale: Locale) -> GroupTagMutationResult {
        let result = groupTagController.addCustomTag(title, accent: accent, toSourceIds: sourceIds, locale: locale)
        if let message = result.toastMessage(locale: locale) {
            mainViewModel.presentToast(message: message)
        }
        return result
    }

    func addCustomTag(_ title: String, toSourceIds sourceIds: [String], locale: Locale) {
        _ = addCustomTag(title, accent: nil, toSourceIds: sourceIds, locale: locale)
    }

    func removeCustomTag(_ tagID: String, fromSourceId sourceId: String, locale: Locale) {
        let result = groupTagController.removeCustomTag(tagID, fromSourceId: sourceId, locale: locale)
        if let message = result.toastMessage(locale: locale) {
            mainViewModel.presentToast(message: message)
        }
    }

    func removeCustomTag(_ tagID: String, fromSourceIds sourceIds: [String], locale: Locale) {
        let result = groupTagController.removeCustomTag(tagID, fromSourceIds: sourceIds, locale: locale)
        if let message = result.toastMessage(locale: locale) {
            mainViewModel.presentToast(message: message)
        }
    }

    func makeView() -> HomeScreen {
        HomeScreen(
            container: self,
            importContainer: importContainer,
            detailContainer: detailContainer,
            homeViewModel: viewModel,
            mainViewModel: mainViewModel,
            settingsViewModel: settingsViewModel
        )
    }

    func bootstrapIfNeeded() async {
        if case .idle = mainViewModel.loadState, await mainViewModel.bootstrap() {
            Task(priority: .utility) { [cache = settingsViewModel.cacheMaintenance] in
                await cache.checkAfterBootstrap()
            }
        }

        syncFoundationState()
    }

    private func syncFoundationState() {
        state.workspace.sourceIds = mainViewModel.sourceIds

        if let selectedSourceId = mainViewModel.selectedSourceId,
           mainViewModel.sourceIds.contains(selectedSourceId) {
            state.view.selectedSourceId = selectedSourceId
        }
    }

    private func observeMainViewModelState() {
        withObservationTracking {
            _ = mainViewModel.sourceIds
            _ = mainViewModel.selectedSourceId
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.syncFoundationState()
                self?.observeMainViewModelState()
            }
        }
    }

    private static func firstTagRank(for sourceId: String, snapshot: GroupTagController.HomeSnapshot) -> Int {
        guard let firstTag = snapshot.tagsBySourceID[sourceId]?.first else {
            return Int.max
        }
        return snapshot.tagRankByID[firstTag.id] ?? Int.max - 1
    }

    private static var homeNameSortKeyCache: [String: String] = [:]

    private static func homeNameSortKey(_ title: String) -> String {
        if let cached = homeNameSortKeyCache[title] {
            return cached
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let key: String
        if trimmed.utf8.allSatisfy({ $0 < 0x80 }) {
            key = trimmed.lowercased()
        } else {
            let latin = trimmed.applyingTransform(.mandarinToLatin, reverse: false) ?? trimmed
            let stripped = latin.applyingTransform(.stripCombiningMarks, reverse: false) ?? latin
            key = stripped.folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
        }
        if homeNameSortKeyCache.count >= 2048 {
            homeNameSortKeyCache.removeAll(keepingCapacity: true)
        }
        homeNameSortKeyCache[title] = key
        return key
    }
}
