import Foundation
import Observation

private actor ImportPreviewLimiter {
    private var availablePermits: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(maxConcurrent: Int) {
        availablePermits = max(1, maxConcurrent)
    }

    func acquire() async {
        if availablePermits > 0 {
            availablePermits -= 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            availablePermits += 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}

@MainActor
@Observable
final class ImportScreenState {
    var searchText: String = ""
    var placeholderIndex: Int = 0
    var localChoiceByItemId: [String: String] = [:]
    var securityReviewCardId: String?
    var localSubMode: ImportLocalSubMode = .agentScan
    var selectedFolderPath: String?
    var folderLocalMode: LocalImportMode = .live
    var localScanTakeoverModeByItemId: [String: LocalScanTakeoverMode] = [:]
    var selectedLocalScanCardIds: Set<String> = []
    var isRunningLocalScanBatch: Bool = false
    var ignoredLocalPaths: Set<String> = []
}

@MainActor
final class ImportScreenContainer {
    struct Snapshot {
        let searchPhase: ImportLoadPhase
        let submittedQuery: String
        let content: [ImportViewModel.Card]
        let importingGroupId: String?
        let importPhases: [String: GroupOperationQueue.Phase]
    }

    private struct SnapshotCacheKey: Equatable {
        let localeIdentifier: String
        let importMutationRevision: UInt64
        let targetIds: [String]
        let importingGroupId: String?
        let importPhases: [String: GroupOperationQueue.Phase]
        let ignoredLocalPaths: Set<String>
    }

    private let state: DesktopAppState
    private let mainViewModel: MainViewModel
    private let recommendations: [ImportRecommendationEntry]
    private let previewLimiter = ImportPreviewLimiter(maxConcurrent: 2)
    private var cachedSnapshotKey: SnapshotCacheKey?
    private var cachedSnapshot: Snapshot?
    private var cachedCardsById: [String: ImportViewModel.Card] = [:]
    private var ignoredPathsRefreshTask: Task<Void, Never>?

    let screenState = ImportScreenState()

    init(
        state: DesktopAppState,
        mainViewModel: MainViewModel,
        recommendationsProvider: @escaping () -> [ImportRecommendationEntry] = { ImportRecommendationLoader.load() }
    ) {
        self.state = state
        self.mainViewModel = mainViewModel
        self.recommendations = recommendationsProvider()
        refreshIgnoredLocalPaths()
    }

    /// Resolves the latest rescanned `ImportViewModel.Card` by stable ID at action time so
    /// closures captured across `.equatable()` view skips never submit stale hashes/payloads.
    func latestCard(id: String, fallback: ImportViewModel.Card) -> ImportViewModel.Card {
        if let folderItem = mainViewModel.localFolderPreviewItem,
           folderItem.id == id,
           let folderCard = localFolderPreviewCard(locale: .current) {
            return folderCard
        }
        return cachedCardsById[id] ?? fallback
    }

    func refreshIgnoredLocalPaths() {
        ignoredPathsRefreshTask?.cancel()
        ignoredPathsRefreshTask = Task { @MainActor [weak self] in
            let loadedPaths = await Task.detached(priority: .utility) { @Sendable in
                let dispositions = DesktopWorkspaceMemoryStore.makeShared().externalCandidateDispositions
                var paths = Set<String>()
                paths.reserveCapacity(dispositions.count)
                for disposition in dispositions.values where disposition.disposition == "ignored" {
                    paths.insert(disposition.realPath)
                }
                return paths
            }.value
            guard !Task.isCancelled, let self else { return }
            if self.screenState.ignoredLocalPaths != loadedPaths {
                self.screenState.ignoredLocalPaths = loadedPaths
            }
        }
    }

    var isActive: Bool {
        guard case .importPage = state.view.currentRoute else {
            return false
        }
        return true
    }

    var importPageMode: ImportPageMode {
        mainViewModel.importPageMode
    }

    var externalSkillCandidates: [SourceManagement.ExternalSkillCandidate] {
        mainViewModel.externalSkillCandidates
    }

    func setImportPageMode(_ mode: ImportPageMode) {
        mainViewModel.importPageMode = mode
    }

    var localSubMode: ImportLocalSubMode {
        screenState.localSubMode
    }

    func setLocalSubMode(_ mode: ImportLocalSubMode) {
        screenState.localSubMode = mode
    }

    func selectAgentScanMode() {
        screenState.localSubMode = .agentScan
        mainViewModel.importPageMode = .localScan
        if !mainViewModel.importSubmittedQuery.isEmpty || !screenState.searchText.isEmpty {
            Task { await clearSearch() }
        }
    }

    func selectLocalImportMode() {
        screenState.localSubMode = .importFolder
        mainViewModel.importPageMode = .localScan
        if !mainViewModel.importSubmittedQuery.isEmpty || !screenState.searchText.isEmpty {
            Task { await clearSearch() }
        }
    }

    var folderLocalMode: LocalImportMode {
        screenState.folderLocalMode
    }

    func setFolderLocalMode(_ mode: LocalImportMode) {
        screenState.folderLocalMode = mode
        mainViewModel.updateLocalFolderMode(mode)
    }

    var localFolderPreviewPhase: ImportLoadPhase {
        mainViewModel.localFolderPreviewPhase
    }

    func localFolderPreviewCard(locale: Locale) -> ImportViewModel.Card? {
        guard let item = mainViewModel.localFolderPreviewItem else { return nil }
        return ImportViewModel.card(
            from: item,
            locale: locale,
            targetVisibility: .settingsVisible(mainViewModel.importPageTargetIds),
            submittedQuery: ""
        )
    }

    func chooseLocalFolder(_ path: String) async {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let recommendedMode = LocalImportMode.recommended(for: trimmed)
        screenState.selectedFolderPath = trimmed
        screenState.folderLocalMode = recommendedMode
        screenState.localSubMode = .importFolder
        mainViewModel.importPageMode = .localScan
        screenState.searchText = ""
        if !mainViewModel.importSubmittedQuery.isEmpty {
            await mainViewModel.submitImportSearch("")
        }
        await mainViewModel.previewLocalFolder(path: trimmed, localMode: recommendedMode)
    }

    func localScanTakeoverMode(for cardId: String) -> LocalScanTakeoverMode {
        screenState.localScanTakeoverModeByItemId[cardId] ?? .absorb
    }

    func setLocalScanTakeoverMode(_ mode: LocalScanTakeoverMode, for cardId: String) {
        screenState.localScanTakeoverModeByItemId[cardId] = mode
    }

    func observeLocalScanCard(_ card: ImportViewModel.Card) async {
        let candidates = matchingExternalCandidates(for: card)
        if !candidates.isEmpty {
            await observeExternalCandidates(candidates)
            return
        }
        let paths = Array(localPaths(forCardId: card.id, fallbackLocator: card.locator)).sorted()
        guard !paths.isEmpty else { return }
        if await mainViewModel.observeLocalPaths(paths, displayName: card.title) {
            await mainViewModel.loadLocalImportGroups(path: nil, force: true)
        }
    }

    func ignoreLocalScanCard(_ card: ImportViewModel.Card) {
        let candidates = matchingExternalCandidates(for: card)
        if !candidates.isEmpty {
            ignoreExternalCandidates(candidates)
            return
        }
        let paths = Array(localPaths(forCardId: card.id, fallbackLocator: card.locator)).sorted()
        screenState.ignoredLocalPaths.formUnion(paths)
        let cardId = card.id
        Task.detached(priority: .utility) { @Sendable in
            let now = ISO8601DateFormatter().string(from: Date())
            let store = DesktopWorkspaceMemoryStore.makeShared()
            for path in paths {
                _ = store.saveExternalCandidateDisposition(
                    ExternalCandidateDisposition(
                        candidateId: "\(cardId):\(path)",
                        realPath: path,
                        contentHash: "local-ignore:\(path)",
                        disposition: "ignored",
                        updatedAt: now
                    )
                )
            }
        }
        mainViewModel.localImportGroups.removeAll { $0.id == card.id }
        screenState.selectedLocalScanCardIds.remove(card.id)
    }

    func isLocalScanCardSelected(_ cardId: String) -> Bool {
        screenState.selectedLocalScanCardIds.contains(cardId)
    }

    func toggleLocalScanCardSelection(_ cardId: String) {
        if screenState.selectedLocalScanCardIds.contains(cardId) {
            screenState.selectedLocalScanCardIds.remove(cardId)
        } else {
            screenState.selectedLocalScanCardIds.insert(cardId)
        }
    }

    func selectableLocalScanCards(from cards: [ImportViewModel.Card]) -> [ImportViewModel.Card] {
        cards.filter { card in
            guard card.provider == "local", !card.isInstalledLocally else { return false }
            if card.requiresLocalVariantSelection && selectedLocalChoice(for: card) == nil {
                return false
            }
            let scan = effectiveSecurityScan(for: card)
            if scan?.status == "failed" { return false }
            return true
        }
    }

    func selectedLocalScanCards(from cards: [ImportViewModel.Card]) -> [ImportViewModel.Card] {
        selectableLocalScanCards(from: cards).filter { screenState.selectedLocalScanCardIds.contains($0.id) }
    }

    func isAllLocalScanCardsSelected(from cards: [ImportViewModel.Card]) -> Bool {
        let selectable = selectableLocalScanCards(from: cards)
        guard !selectable.isEmpty else { return false }
        return selectable.allSatisfy { screenState.selectedLocalScanCardIds.contains($0.id) }
    }

    func toggleSelectAllLocalScanCards(from cards: [ImportViewModel.Card]) {
        let selectable = selectableLocalScanCards(from: cards)
        guard !selectable.isEmpty else { return }
        if isAllLocalScanCardsSelected(from: cards) {
            for card in selectable {
                screenState.selectedLocalScanCardIds.remove(card.id)
            }
        } else {
            for card in selectable {
                screenState.selectedLocalScanCardIds.insert(card.id)
            }
        }
    }

    func ignoreSelectedLocalScanCards(from cards: [ImportViewModel.Card]) {
        let targets = selectedLocalScanCards(from: cards)
        for card in targets {
            ignoreLocalScanCard(card)
        }
    }

    func importSelectedLocalScanCards(from cards: [ImportViewModel.Card]) async {
        guard !screenState.isRunningLocalScanBatch else { return }
        let targets = selectedLocalScanCards(from: cards)
        guard !targets.isEmpty else { return }
        screenState.isRunningLocalScanBatch = true
        defer { screenState.isRunningLocalScanBatch = false }
        for card in targets {
            let latest = latestCard(id: card.id, fallback: card)
            await handleImportAction(for: latest)
            if mainViewModel.importDisplayGroups.first(where: { $0.id == card.id })?.isInstalledLocally != false {
                screenState.selectedLocalScanCardIds.remove(card.id)
            }
        }
    }

    func cleanupSelectedOverlapCards(from cards: [ImportViewModel.Card]) async {
        guard !screenState.isRunningLocalScanBatch else { return }
        let targets = selectedLocalScanCards(from: cards).filter(\.isOverlapWithManagedGroup)
        guard !targets.isEmpty else { return }
        screenState.isRunningLocalScanBatch = true
        defer { screenState.isRunningLocalScanBatch = false }
        var anySucceeded = false
        for card in targets {
            let latest = latestCard(id: card.id, fallback: card)
            if await cleanupOverlapLocalScanCard(latest) {
                anySucceeded = true
                screenState.selectedLocalScanCardIds.remove(card.id)
            }
        }
        if anySucceeded {
            await mainViewModel.loadLocalImportGroups(path: nil, force: true)
        }
    }

    private func cleanupOverlapLocalScanCard(_ card: ImportViewModel.Card) async -> Bool {
        let currentDraft = draft(for: card)
        let targets = resolveLocalScanAbsorbTargets(for: card, draft: currentDraft)
        guard !targets.isEmpty else {
            mainViewModel.showToast(
                style: .error,
                text: mainViewModel.localizedText("toast.import.failed", ["Local skill candidate metadata is unavailable."])
            )
            return false
        }

        var allSucceeded = true
        for target in targets {
            guard let matchedSourceId = target.matchedSourceId ?? card.localProvenance?.matchedSourceId?.nonEmpty else {
                mainViewModel.showToast(
                    style: .error,
                    text: mainViewModel.localizedText("toast.import.failed", ["Matched managed group identifier is unavailable."])
                )
                allSucceeded = false
                break
            }
            let ok = await mainViewModel.absorbLocalScanSkill(
                groupId: card.id,
                candidateId: target.candidateId,
                expectedContentHash: target.expectedContentHash,
                targetIds: [],
                commitStrategy: "cleanup-only",
                autoTag: nil,
                matchedSourceId: matchedSourceId,
                matchKind: target.matchKind,
                sourcePath: target.sourcePath
            )
            if !ok {
                allSucceeded = false
                break
            }
        }

        if allSucceeded {
            state.importState.draftsByItemId.removeValue(forKey: card.id)
        }
        return allSucceeded
    }

    func observeExternalCandidates(_ candidates: [SourceManagement.ExternalSkillCandidate]) async {
        for candidate in candidates {
            await mainViewModel.observeExternalCandidate(candidate)
        }
        await mainViewModel.loadLocalImportGroups(path: nil, force: true)
    }

    func ignoreExternalCandidates(_ candidates: [SourceManagement.ExternalSkillCandidate]) {
        screenState.ignoredLocalPaths.formUnion(candidates.map(\.path))
        for candidate in candidates {
            mainViewModel.ignoreExternalCandidate(candidate)
        }
    }

    func rescanLocalDiscovery() async {
        refreshIgnoredLocalPaths()
        await mainViewModel.rescanLocalDiscovery()
    }

    func refreshSelectedLocalFolder() async {
        guard let path = screenState.selectedFolderPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            return
        }
        await mainViewModel.previewLocalFolder(path: path, localMode: screenState.folderLocalMode)
    }

    func matchingExternalCandidates(for card: ImportViewModel.Card) -> [SourceManagement.ExternalSkillCandidate] {
        let candidatePaths = localPaths(forCardId: card.id, fallbackLocator: card.locator)
        return mainViewModel.externalSkillCandidates.filter { candidate in
            candidatePaths.contains(candidate.path)
                || candidate.displayName.caseInsensitiveCompare(card.title) == .orderedSame
                || candidate.title.caseInsensitiveCompare(card.title) == .orderedSame
        }
    }

    var localDiscoveryBadgeCount: Int {
        let ignoredPaths = ignoredLocalCandidatePaths()
        let localItems = mainViewModel.localImportGroups.filter {
            !$0.isInstalledLocally && !isIgnoredLocalGroup($0, ignoredPaths: ignoredPaths)
        }
        if !localItems.isEmpty {
            return localItems.count
        }
        return Set(mainViewModel.externalSkillCandidates.map { $0.displayName.lowercased() }).count
    }

    private func localPaths(forCardId cardId: String, fallbackLocator: String) -> Set<String> {
        let item = mainViewModel.importDisplayGroups.first(where: { $0.id == cardId })
        var paths = Set(item?.localImport?.detectedSkills.map(\.localPath) ?? [])
        if !fallbackLocator.isEmpty {
            paths.insert(fallbackLocator)
        }
        return paths
    }

    private func ignoredLocalCandidatePaths() -> Set<String> {
        screenState.ignoredLocalPaths
    }

    private func isIgnoredLocalGroup(_ item: ImportGroupItem, ignoredPaths: Set<String>) -> Bool {
        guard item.provider == "local", !ignoredPaths.isEmpty else { return false }
        let detected = item.localImport?.detectedSkills
        if let detected, !detected.isEmpty {
            return detected.allSatisfy { ignoredPaths.contains($0.localPath) }
        }
        guard !item.locator.isEmpty else { return false }
        return ignoredPaths.contains(item.locator)
    }

    func snapshot(locale: Locale) -> Snapshot? {
        guard isActive else {
            return nil
        }
        let isLocalScanMode = mainViewModel.importSubmittedQuery.isEmpty && mainViewModel.importPageMode == .localScan
        let ignoredPaths = isLocalScanMode ? ignoredLocalCandidatePaths() : []
        let targetIds = mainViewModel.importPageTargetIds
        let importingGroupId = mainViewModel.importingImportGroupId
        let importPhases = mainViewModel.importOperationPhases
        let cacheKey = SnapshotCacheKey(
            localeIdentifier: locale.identifier,
            importMutationRevision: mainViewModel.importMutationRevision,
            targetIds: targetIds,
            importingGroupId: importingGroupId,
            importPhases: importPhases,
            ignoredLocalPaths: ignoredPaths
        )
        if cachedSnapshotKey == cacheKey, let cachedSnapshot {
            return cachedSnapshot
        }

        let rawItems = isLocalScanMode
            ? mainViewModel.importDisplayGroups.filter { !isIgnoredLocalGroup($0, ignoredPaths: ignoredPaths) }
            : mainViewModel.importDisplayGroups
        let viewModel = ImportViewModel(
            items: rawItems,
            locale: locale,
            targetVisibility: .settingsVisible(targetIds),
            submittedQuery: mainViewModel.importSubmittedQuery,
            recommendations: recommendations
        )
        let effectivePhase: ImportLoadPhase =
            isLocalScanMode
                ? mainViewModel.localImportScanPhase
                : mainViewModel.importSearchPhase
        let built = Snapshot(
            searchPhase: effectivePhase,
            submittedQuery: mainViewModel.importSubmittedQuery,
            content: viewModel.content,
            importingGroupId: importingGroupId,
            importPhases: importPhases
        )
        cachedSnapshotKey = cacheKey
        cachedSnapshot = built
        cachedCardsById = Dictionary(built.content.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return built
    }

    nonisolated static func resolvedExistingLocalDirectoryPath(from query: String) -> String? {
        var trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.count >= 2)
            || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'") && trimmed.count >= 2) {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.hasPrefix("/") || trimmed.hasPrefix("~") else { return nil }
        let expanded = NSString(string: trimmed).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return nil
        }
        return expanded
    }

    func submitSearch(_ query: String) async {
        if let localDirectory = Self.resolvedExistingLocalDirectoryPath(from: query) {
            await chooseLocalFolder(localDirectory)
            return
        }
        await mainViewModel.submitImportSearch(query)
    }

    func clearSearch() async {
        screenState.searchText = ""
        await mainViewModel.submitImportSearch("")
    }

    func submitDirectLocator(_ locator: String) async {
        if let localDirectory = Self.resolvedExistingLocalDirectoryPath(from: locator) {
            await chooseLocalFolder(localDirectory)
            return
        }
        screenState.searchText = locator
        await mainViewModel.submitImportSearch(locator)
    }

    func prefetchGroupSkillDetailsIfNeeded(_ groupId: String) async {
        await previewLimiter.acquire()
        guard !Task.isCancelled else {
            await previewLimiter.release()
            return
        }
        await mainViewModel.previewImportGroupIfNeeded(groupId)
        await previewLimiter.release()
    }

    func importLocalDirectory(_ path: String) async {
        screenState.searchText = path
        await mainViewModel.loadLocalImportGroups(path: path)
        mainViewModel.importPageMode = .localScan
    }

    func effectiveSecurityScan(for card: ImportViewModel.Card) -> SecurityScanSummaryViewData? {
        if let choice = selectedLocalChoice(for: card), let choiceScan = choice.securityScan {
            return choiceScan
        }
        if card.provider == "local" {
            let detected = resolvedLocalDetectedSkills(for: card)
            let draft = draft(for: card)
            let selectedSkillIds = Set(ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: draft))
            let relevant = detected.filter { skill in
                guard skill.importable else { return false }
                if !selectedSkillIds.isEmpty, let skillId = skill.skillId {
                    return selectedSkillIds.contains(skillId)
                }
                return true
            }
            let scans = relevant.compactMap(\.securityScan)
            if let aggregated = ImportLogic.aggregateSecurityScans(scans) {
                return aggregated
            }
        }
        return card.securityScan
    }

    func batchManageableLocalScanCards(from cards: [ImportViewModel.Card]) -> [ImportViewModel.Card] {
        cards.filter { card in
            guard !card.isInstalledLocally else { return false }
            guard localScanTakeoverMode(for: card.id) == .absorb else { return false }
            guard !card.requiresLocalVariantSelection else { return false }
            let scan = effectiveSecurityScan(for: card)
            if scan?.requiresReview == true || scan?.status == "failed" || (scan?.warningCount ?? 0) > 0 {
                return false
            }
            return true
        }
    }

    func manageAllLocalScanCards(_ cards: [ImportViewModel.Card]) async {
        for card in batchManageableLocalScanCards(from: cards) {
            await handleImportAction(for: card)
        }
    }

    func importGroup(_ card: ImportViewModel.Card, acknowledgeSecurityWarnings: Bool = false) async {
        if effectiveSecurityScan(for: card)?.status == "failed" {
            mainViewModel.showImportSecurityScanFailedToast()
            return
        }

        if card.provider == "local" {
            let mode = localScanTakeoverMode(for: card.id)
            if mode == .observe {
                await observeLocalScanCard(card)
                return
            }
            let isL1InstalledMatch = card.localProvenance?.tier == "L1"
                || card.localProvenance?.tier == "L1-installed"
            if !isL1InstalledMatch,
               let gitLocator = LocalScanTakeoverMode.resolvableGitLocator(from: card.localProvenance) {
                let beforeSourceIds = Set(mainViewModel.sourceIds)
                await absorbLocalScanCard(card)
                let createdLocalIds = mainViewModel.sourceIds.filter { !beforeSourceIds.contains($0) }
                if !createdLocalIds.isEmpty {
                    _ = await mainViewModel.convertLocalSourcesToGitDirect(
                        gitLocator: gitLocator,
                        localSourceIds: createdLocalIds
                    )
                }
                return
            }
            await absorbLocalScanCard(card)
            return
        }

        let initialDraft = draft(for: card)
        var importCard = card

        if card.needsSkillDetails {
            await mainViewModel.previewImportGroupIfNeeded(card.id)
            if let refreshedCard = refreshedImportCard(for: card) {
                importCard = refreshedCard
            }
        }

        let choice = selectedLocalChoice(for: importCard)
        let locator = choice?.locator ?? importCard.locator
        let selectedSkills = selectedSkillsForImport(for: importCard, draft: initialDraft)
        let skillSelectionMode = skillSelectionModeForImport(for: importCard)
        let draft = draft(for: importCard)
        let resolvedLocalMode: String? = {
            if importCard.provider == "local-folder" {
                return screenState.folderLocalMode.rawValue
            }
            return importCard.localMode
        }()

        await mainViewModel.importImportGroup(
            groupId: importCard.id,
            locator: locator,
            selectedSkills: selectedSkills,
            skillSelectionMode: skillSelectionMode,
            enabledTargets: draft.enabledTargetIds,
            acknowledgeSecurityWarnings: acknowledgeSecurityWarnings,
            localMode: resolvedLocalMode
        )

        if mainViewModel.importDisplayGroups.first(where: { $0.id == card.id })?.isInstalledLocally == true
            || mainViewModel.localFolderPreviewItem?.id == card.id && mainViewModel.localFolderPreviewItem?.isInstalledLocally == true {
            state.importState.draftsByItemId.removeValue(forKey: card.id)
        }
    }

    private struct LocalScanAbsorbTarget {
        let candidateId: String
        let expectedContentHash: String
        let sourcePath: String?
        let matchedSourceId: String?
        let matchKind: String?
    }

    private func resolvedLocalDetectedSkills(for card: ImportViewModel.Card) -> [LocalImportDetectedSkill] {
        if !card.localDetectedSkills.isEmpty {
            return card.localDetectedSkills
        }
        return mainViewModel.importDisplayGroups.first(where: { $0.id == card.id })?.localImport?.detectedSkills ?? []
    }

    private func absorbLocalScanCard(_ card: ImportViewModel.Card) async {
        let currentDraft = draft(for: card)
        let targets = resolveLocalScanAbsorbTargets(for: card, draft: currentDraft)
        guard !targets.isEmpty else {
            mainViewModel.showToast(
                style: .error,
                text: mainViewModel.localizedText("toast.import.failed", ["Local skill candidate metadata is unavailable."])
            )
            return
        }

        var allSucceeded = true
        for target in targets {
            let normalizedStrategy = Self.normalizedAbsorbCommitStrategy(
                raw: card.localCommitStrategy,
                matchedSourceId: target.matchedSourceId
            )
            let ok = await mainViewModel.absorbLocalScanSkill(
                groupId: card.id,
                candidateId: target.candidateId,
                expectedContentHash: target.expectedContentHash,
                targetIds: currentDraft.enabledTargetIds,
                commitStrategy: normalizedStrategy,
                autoTag: card.localAutoTag,
                matchedSourceId: target.matchedSourceId,
                matchKind: target.matchKind,
                sourcePath: target.sourcePath
            )
            if !ok {
                allSucceeded = false
                break
            }
        }

        if allSucceeded {
            state.importState.draftsByItemId.removeValue(forKey: card.id)
        }
    }

    private func resolveLocalScanAbsorbTargets(
        for card: ImportViewModel.Card,
        draft: ImportDraftState
    ) -> [LocalScanAbsorbTarget] {
        let detectedSkills = resolvedLocalDetectedSkills(for: card)
        let externalCandidates = matchingExternalCandidates(for: card)
        let choice = selectedLocalChoice(for: card)

        if card.requiresLocalVariantSelection {
            guard let choice else { return [] }
            let matchedDetected = detectedSkills.first { $0.localPath == choice.locator }
            let matchedExternal = externalCandidates.first { $0.path == choice.locator }
            guard let candidateId = choice.candidateId?.nonEmpty
                ?? matchedDetected?.candidateId?.nonEmpty
                ?? matchedExternal?.id.nonEmpty,
                  let contentHash = choice.contentHash?.nonEmpty
                ?? matchedDetected?.contentHash?.nonEmpty
                ?? matchedExternal?.contentHash.nonEmpty else {
                return []
            }
            return [
                LocalScanAbsorbTarget(
                    candidateId: candidateId,
                    expectedContentHash: contentHash,
                    sourcePath: choice.locator.nonEmpty,
                    matchedSourceId: choice.matchedSourceId?.nonEmpty
                        ?? matchedDetected?.matchedSourceId?.nonEmpty
                        ?? card.localProvenance?.matchedSourceId?.nonEmpty,
                    matchKind: choice.matchKind?.nonEmpty
                        ?? matchedDetected?.matchKind?.nonEmpty
                        ?? card.localProvenance?.matchKind?.nonEmpty
                )
            ]
        }

        let selectedSkillIds = Set(ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: draft))
        var seenCandidateIds = Set<String>()
        var results: [LocalScanAbsorbTarget] = []

        for detected in detectedSkills where detected.importable {
            if !selectedSkillIds.isEmpty, let skillId = detected.skillId, !selectedSkillIds.contains(skillId) {
                continue
            }
            let matchingChoice = (choice?.locator == detected.localPath) ? choice : nil
            let matchingExternal = externalCandidates.first { $0.path == detected.localPath }
            guard let candidateId = detected.candidateId?.nonEmpty
                ?? matchingChoice?.candidateId?.nonEmpty
                ?? matchingExternal?.id.nonEmpty,
                  let contentHash = detected.contentHash?.nonEmpty
                ?? matchingChoice?.contentHash?.nonEmpty
                ?? matchingExternal?.contentHash.nonEmpty,
                  seenCandidateIds.insert(candidateId).inserted else {
                continue
            }
            results.append(
                LocalScanAbsorbTarget(
                    candidateId: candidateId,
                    expectedContentHash: contentHash,
                    sourcePath: detected.localPath.nonEmpty,
                    matchedSourceId: detected.matchedSourceId?.nonEmpty
                        ?? matchingChoice?.matchedSourceId?.nonEmpty
                        ?? card.localProvenance?.matchedSourceId?.nonEmpty,
                    matchKind: detected.matchKind?.nonEmpty
                        ?? matchingChoice?.matchKind?.nonEmpty
                        ?? card.localProvenance?.matchKind?.nonEmpty
                )
            )
        }

        if !results.isEmpty {
            return results
        }

        if let choice,
           let candidateId = choice.candidateId?.nonEmpty,
           let contentHash = choice.contentHash?.nonEmpty {
            return [
                LocalScanAbsorbTarget(
                    candidateId: candidateId,
                    expectedContentHash: contentHash,
                    sourcePath: choice.locator.nonEmpty,
                    matchedSourceId: choice.matchedSourceId?.nonEmpty ?? card.localProvenance?.matchedSourceId?.nonEmpty,
                    matchKind: choice.matchKind?.nonEmpty ?? card.localProvenance?.matchKind?.nonEmpty
                )
            ]
        }

        for candidate in externalCandidates where seenCandidateIds.insert(candidate.id).inserted {
            guard !candidate.contentHash.isEmpty else { continue }
            results.append(
                LocalScanAbsorbTarget(
                    candidateId: candidate.id,
                    expectedContentHash: candidate.contentHash,
                    sourcePath: candidate.path.nonEmpty,
                    matchedSourceId: card.localProvenance?.matchedSourceId?.nonEmpty,
                    matchKind: card.localProvenance?.matchKind?.nonEmpty
                )
            )
        }
        return results
    }

    private static func normalizedAbsorbCommitStrategy(
        raw: String?,
        matchedSourceId: String?
    ) -> String? {
        switch raw {
        case "attach-existing", "link-to-installed":
            return matchedSourceId != nil ? "attach-existing" : "single-group"
        case "single-group", "group-source":
            return "single-group"
        case "individual-sources-with-tag":
            return "individual-sources-with-tag"
        case nil:
            return matchedSourceId != nil ? "attach-existing" : nil
        default:
            return nil
        }
    }

    func handleImportAction(for card: ImportViewModel.Card) async {
        if mainViewModel.isImportingImportGroup(card.id) {
            if mainViewModel.isQueuedImportGroup(card.id) {
                mainViewModel.showOperationAlreadyQueuedToast()
            } else {
                mainViewModel.showImportInProgressToast()
            }
            return
        }

        if card.isInstalledLocally {
            mainViewModel.showImportAlreadyExistsToast()
            return
        }

        if card.provider == "local", localScanTakeoverMode(for: card.id) == .observe {
            await observeLocalScanCard(card)
            return
        }

        if card.requiresLocalVariantSelection && selectedLocalChoice(for: card) == nil {
            mainViewModel.showImportLocalVariantRequiredToast()
            return
        }

        if card.preparationStatus == "preparing" {
            mainViewModel.showImportPreparationInProgressToast()
            return
        }

        if let securityScan = effectiveSecurityScan(for: card) {
            if securityScan.status == "failed" {
                mainViewModel.showImportSecurityScanFailedToast()
                return
            }
            if securityScan.requiresReview {
                screenState.securityReviewCardId = card.id
                return
            }
        }

        await importGroup(card)
    }

    var securityReviewCard: ImportViewModel.Card? {
        guard let id = screenState.securityReviewCardId else { return nil }
        if let folderCard = localFolderPreviewCard(locale: .current), folderCard.id == id {
            return folderCard
        }
        return snapshot(locale: .current)?.content.first(where: { $0.id == id })
    }

    func cancelSecurityReview() {
        screenState.securityReviewCardId = nil
    }

    func openSecurityReview(for card: ImportViewModel.Card) {
        let scan = effectiveSecurityScan(for: card)
        guard (scan?.warningCount ?? 0) > 0 || scan?.requiresReview == true else { return }
        screenState.securityReviewCardId = card.id
    }

    func continueSecurityReview() async {
        guard let card = securityReviewCard else {
            screenState.securityReviewCardId = nil
            return
        }
        screenState.securityReviewCardId = nil
        if effectiveSecurityScan(for: card)?.status == "failed" {
            mainViewModel.showImportSecurityScanFailedToast()
            return
        }
        await importGroup(card, acknowledgeSecurityWarnings: true)
    }

    func targetLabel(for targetId: String) -> String {
        mainViewModel.importTargetLabel(for: targetId)
    }

    func configurationSaveState(for card: ImportViewModel.Card) -> SaveState {
        mainViewModel.configurationSaveState(for: card)
    }

    func retryConfiguration(for card: ImportViewModel.Card) {
        mainViewModel.retryConfiguration(for: card)
    }

    func draft(for card: ImportViewModel.Card) -> ImportDraftState {
        if card.isInstalledLocally,
           let installedDraft = mainViewModel.importConfigurationDraft(for: card) {
            return installedDraft
        }
        return state.importState.draftsByItemId[card.id]
            ?? ImportDraftState(
                selectedSkills: card.skills.map(\.selection),
                enabledTargetIds: card.targets.filter(\.selectedByDefault).map(\.id)
            )
    }

    func selectedSkillsForImport(for card: ImportViewModel.Card) -> [ImportSkillSelection] {
        selectedSkillsForImport(for: card, draft: draft(for: card))
    }

    private func selectedSkillsForImport(
        for card: ImportViewModel.Card,
        draft: ImportDraftState
    ) -> [ImportSkillSelection] {
        guard let choice = selectedLocalChoice(for: card),
              !choice.selectedSkills.isEmpty else {
            return ImportSkillSelectionResolver.selectedSkills(from: draft, for: card)
        }

        return ImportSkillSelectionResolver.selectedSkills(from: choice.selectedSkills, matching: draft)
    }

    func skillSelectionModeForImport(for card: ImportViewModel.Card) -> ImportSkillSelectionMode {
        if state.importState.draftsByItemId[card.id] != nil {
            return .selected
        }
        if card.selectedLocalChoiceId != nil {
            return .selected
        }
        if screenState.localChoiceByItemId[card.id] != nil {
            return .selected
        }
        return .all
    }

    func selectedLocalChoice(for card: ImportViewModel.Card) -> LocalImportChoice? {
        if let selectedChoiceId = screenState.localChoiceByItemId[card.id] ?? card.selectedLocalChoiceId {
            return card.localChoices.first { $0.id == selectedChoiceId }
        }
        if card.requiresLocalVariantSelection {
            return nil
        }
        return card.localChoices.first
    }

    func setLocalChoice(_ choiceId: String, for card: ImportViewModel.Card) {
        screenState.localChoiceByItemId[card.id] = choiceId
    }

    func setSkill(_ skillId: String, enabled: Bool, for card: ImportViewModel.Card) {
        let current = draft(for: card)
        let selectedIds = Set(ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: current))
        let nextSelectedIds: [String]

        if enabled {
            nextSelectedIds = card.skills.map(\.id).filter { selectedIds.union([skillId]).contains($0) }
        } else {
            nextSelectedIds = card.skills.map(\.id).filter { selectedIds.subtracting([skillId]).contains($0) }
        }

        let nextDraft = ImportDraftState(
            selectedSkills: card.skills.filter { nextSelectedIds.contains($0.id) }.map(\.selection),
            enabledTargetIds: current.enabledTargetIds
        )
        persistDraft(nextDraft, for: card)
    }

    func toggleAllSkills(for card: ImportViewModel.Card) {
        let current = draft(for: card)
        let selectedIds = ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: current)
        let nextSelectedIds = selectedIds.count == card.skills.count ? [] : card.skills.map(\.id)

        let nextDraft = ImportDraftState(
            selectedSkills: card.skills.filter { nextSelectedIds.contains($0.id) }.map(\.selection),
            enabledTargetIds: current.enabledTargetIds
        )
        persistDraft(nextDraft, for: card)
    }

    func setTarget(_ targetId: String, enabled: Bool, for card: ImportViewModel.Card) {
        guard !isLockedTarget(targetId, for: card) else {
            return
        }
        let current = draft(for: card)
        let visibleTargetIds = Set(card.targets.map(\.id))
        let hiddenTargetIds = card.isInstalledLocally
            ? current.enabledTargetIds.filter { !visibleTargetIds.contains($0) }
            : []
        let enabledTargetIds = Set(current.enabledTargetIds)
        let nextVisibleTargetIds: [String]

        if enabled {
            nextVisibleTargetIds = card.targets.map(\.id).filter { enabledTargetIds.union([targetId]).contains($0) }
        } else {
            nextVisibleTargetIds = card.targets.map(\.id).filter { enabledTargetIds.subtracting([targetId]).contains($0) }
        }

        let nextDraft = ImportDraftState(
            selectedSkills: current.selectedSkills,
            enabledTargetIds: hiddenTargetIds + nextVisibleTargetIds
        )
        persistDraft(nextDraft, for: card)
    }

    func toggleAllTargets(for card: ImportViewModel.Card) {
        let current = draft(for: card)
        let visibleTargetIds = Set(card.targets.map(\.id))
        let hiddenTargetIds = card.isInstalledLocally
            ? current.enabledTargetIds.filter { !visibleTargetIds.contains($0) }
            : []
        let lockedTargetIds = Set(card.targets.filter(\.isLocked).map(\.id))
        let editableTargetIds = card.targets.map(\.id).filter { !lockedTargetIds.contains($0) }
        let selectedTargetIds = Set(current.enabledTargetIds)
        let editableSelectedCount = editableTargetIds.filter { selectedTargetIds.contains($0) }.count
        let nextEditableTargetIds = editableSelectedCount == editableTargetIds.count ? [] : editableTargetIds
        let nextVisibleTargetIds = card.targets.map(\.id).filter {
            lockedTargetIds.contains($0) || nextEditableTargetIds.contains($0)
        }

        let nextDraft = ImportDraftState(
            selectedSkills: current.selectedSkills,
            enabledTargetIds: hiddenTargetIds + nextVisibleTargetIds
        )
        persistDraft(nextDraft, for: card)
    }

    func handleTargetToggle(_ targetId: String, enabled: Bool, for card: ImportViewModel.Card) {
        if isLockedTarget(targetId, for: card) {
            mainViewModel.showImportLocalSourceTargetLockedToast(targetId: targetId)
            return
        }
        setTarget(targetId, enabled: enabled, for: card)
    }

    private func isLockedTarget(_ targetId: String, for card: ImportViewModel.Card) -> Bool {
        card.targets.first(where: { $0.id == targetId })?.isLocked ?? false
    }

    private func persistDraft(_ draft: ImportDraftState, for card: ImportViewModel.Card) {
        guard card.isInstalledLocally else {
            state.importState.draftsByItemId[card.id] = draft
            return
        }

        mainViewModel.saveImportConfiguration(for: card, draft: draft)
    }

    private func refreshedImportCard(for card: ImportViewModel.Card) -> ImportViewModel.Card? {
        if let item = mainViewModel.localFolderPreviewItem, item.id == card.id {
            return ImportViewModel.card(
                from: item,
                locale: Locale.current,
                targetVisibility: .settingsVisible(mainViewModel.importPageTargetIds),
                submittedQuery: ""
            )
        }
        return mainViewModel.importDisplayGroups
            .first { $0.id == card.id }
            .map {
                ImportViewModel.card(
                    from: $0,
                    locale: Locale.current,
                    targetVisibility: .settingsVisible(mainViewModel.importPageTargetIds),
                    submittedQuery: mainViewModel.importSubmittedQuery
                )
            }
    }

}
