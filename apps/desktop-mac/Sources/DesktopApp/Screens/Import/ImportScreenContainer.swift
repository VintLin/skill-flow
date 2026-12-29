import CryptoKit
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

enum LocalScanBatchAction: Equatable {
    case takeover
    case `import`
    case cleanup
    case ignore
}

struct LocalScanDriftConfirmation: Equatable, Identifiable {
    let id: String
    let cardId: String
    let cardTitle: String
    let driftedSkillTitles: [String]
}

struct LocalScanBatchReviewConfirmation: Equatable, Identifiable {
    struct Item: Equatable, Identifiable {
        var id: String { cardId }
        let cardId: String
        let cardTitle: String
        let warningCount: Int
        let driftedSkillTitles: [String]
    }

    let id: String
    let isOverlap: Bool
    let items: [Item]
}

@MainActor
@Observable
final class ImportScreenState {
    var searchText: String = ""
    var placeholderIndex: Int = 0
    var localChoiceByItemId: [String: String] = [:]
    var localVariantByCardAndSkillId: [String: [String: String]] = [:]
    var securityReviewCardId: String?
    var driftConfirmation: LocalScanDriftConfirmation?
    var batchReviewConfirmation: LocalScanBatchReviewConfirmation?
    var localSubMode: ImportLocalSubMode = .agentScan
    var selectedFolderPath: String?
    var folderLocalMode: LocalImportMode = .live
    var localScanTakeoverModeByItemId: [String: LocalScanTakeoverMode] = [:]
    var selectedLocalScanCardIds: Set<String> = []
    var isRunningLocalScanBatch: Bool = false
    var localScanBatchAction: LocalScanBatchAction?
    var localScanBatchCompletedCount: Int = 0
    var localScanBatchTotalCount: Int = 0
    var localScanCardPhases: [String: GroupOperationQueue.Phase] = [:]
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
    private struct PendingSingleLocalScanApproval {
        let cardId: String
        let action: String
        let selections: [ResolveLocalScanGroupSelectionPayload]
        let scanRevision: String?
        let commitStrategy: String?
        let displayName: String
        let autoTag: String?
        let gitUpstreamLocator: String?
        let acknowledgedSecurityDigest: String?
        let driftedSkillTitles: [String]
    }

    private var securityReviewContinuation: CheckedContinuation<Bool, Never>?
    private var driftConfirmationContinuation: CheckedContinuation<Bool, Never>?
    private var batchReviewContinuation: CheckedContinuation<Bool, Never>?
    private var pendingSingleApproval: PendingSingleLocalScanApproval?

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

    func ignoreLocalScanCard(_ card: ImportViewModel.Card) async -> Bool {
        let currentDraft = draft(for: card)
        let hasOccurrenceMetadata = resolvedLocalDetectedSkills(for: card).contains { !$0.occurrences.isEmpty }
        let selections = resolveLocalScanGroupSelections(
            for: card,
            draft: currentDraft,
            action: "ignore",
            driftConfirmed: true
        )
        guard !selections.isEmpty else {
            // Fail closed for occurrence-backed cards (e.g. unresolved conflicts or empty selection).
            if hasOccurrenceMetadata {
                return false
            }
            // Fallback ONLY for legacy/synthetic cards without occurrence metadata.
            let candidates = matchingExternalCandidates(for: card)
            if !candidates.isEmpty {
                ignoreExternalCandidates(candidates)
                screenState.selectedLocalScanCardIds.remove(card.id)
                return true
            }
            return false
        }
        let request = ResolveLocalScanGroupRequest(
            operationId: "local-ignore-\(UUID().uuidString)",
            scanRevision: mainViewModel.latestLocalScanRevision ?? card.localScanRevision,
            groupId: card.id,
            action: "ignore",
            commitStrategy: nil,
            displayName: card.title,
            autoTag: nil,
            gitUpstreamLocator: nil,
            selections: selections,
            acknowledgedSecurityDigest: nil,
            allowDriftCleanup: nil
        )
        let outcome = await mainViewModel.resolveLocalScanGroup(request, silentToast: true)
        if case .succeeded(_, let hasRemainingGroup, _) = outcome {
            if !hasRemainingGroup {
                state.importState.draftsByItemId.removeValue(forKey: card.id)
                screenState.selectedLocalScanCardIds.remove(card.id)
            }
            return true
        }
        return false
    }

    func isLocalScanCardSelected(_ cardId: String) -> Bool {
        screenState.selectedLocalScanCardIds.contains(cardId)
    }

    func toggleLocalScanCardSelection(_ cardId: String) {
        guard !screenState.isRunningLocalScanBatch else { return }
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
            let selectedSkillIds = ImportSkillSelectionResolver.selectedSkillIds(
                for: card.skills,
                draft: draft(for: card)
            )
            if !card.skills.isEmpty && selectedSkillIds.isEmpty {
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
        guard !screenState.isRunningLocalScanBatch else { return }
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

    func ignoreSelectedLocalScanCards(from cards: [ImportViewModel.Card]) async {
        guard !screenState.isRunningLocalScanBatch else { return }
        let targets = selectedLocalScanCards(from: cards)
        guard !targets.isEmpty else { return }
        screenState.isRunningLocalScanBatch = true
        screenState.localScanBatchAction = .ignore
        screenState.localScanBatchCompletedCount = 0
        screenState.localScanBatchTotalCount = targets.count
        for card in targets {
            screenState.localScanCardPhases[card.id] = .queued
        }
        defer {
            screenState.isRunningLocalScanBatch = false
            screenState.localScanBatchAction = nil
            screenState.localScanBatchCompletedCount = 0
            screenState.localScanBatchTotalCount = 0
            for card in targets {
                screenState.localScanCardPhases.removeValue(forKey: card.id)
            }
        }
        var succeededCount = 0
        for card in targets {
            screenState.localScanCardPhases[card.id] = .running
            let latest = latestCard(id: card.id, fallback: card)
            let ok = await ignoreLocalScanCard(latest)
            screenState.localScanCardPhases.removeValue(forKey: card.id)
            screenState.localScanBatchCompletedCount += 1
            if ok {
                succeededCount += 1
            }
        }
        if succeededCount > 0 {
            mainViewModel.showToast(
                style: .neutral,
                text: mainViewModel.localizedText("home.external_takeover.ignore_success", ["\(succeededCount)"])
            )
            await mainViewModel.loadLocalImportGroups(path: nil, force: true, silent: true)
        }
    }

    func cleanableOverlapCards(from cards: [ImportViewModel.Card]) -> [ImportViewModel.Card] {
        selectedLocalScanCards(from: cards).filter { card in
            guard card.isOverlapWithManagedGroup else { return false }
            let selections = resolveLocalScanGroupSelections(
                for: card,
                draft: draft(for: card),
                action: "cleanup",
                driftConfirmed: false
            )
            return !selections.isEmpty
        }
    }

    func actionablePrimaryLocalScanCards(from cards: [ImportViewModel.Card]) -> [ImportViewModel.Card] {
        selectedLocalScanCards(from: cards).filter { card in
            !draft(for: card).enabledTargetIds.isEmpty
        }
    }

    func importSelectedLocalScanCards(from cards: [ImportViewModel.Card], isOverlap: Bool = false) async {
        guard !screenState.isRunningLocalScanBatch else { return }
        let targets = actionablePrimaryLocalScanCards(from: cards)
        guard !targets.isEmpty else { return }

        // Consolidated pre-flight batch confirmation: collect all security warnings and local drift items
        // across the selected cards and ask the user ONCE instead of popping one modal per card.
        var reviewItems: [LocalScanBatchReviewConfirmation.Item] = []
        var preApprovedSnapshots: [String: (securityDigest: String?, driftedSkills: Set<String>)] = [:]
        for card in targets {
            let latest = latestCard(id: card.id, fallback: card)
            let currentDraft = draft(for: latest)
            let scan = effectiveSecurityScan(for: latest)
            if scan?.status == "failed" {
                continue
            }
            let warningCount = (scan?.requiresReview == true) ? max(1, scan?.warningCount ?? 1) : 0
            let digest = warningCount > 0 ? (computedSecurityDigest(for: latest, draft: currentDraft) ?? latest.localSecurityDigest) : nil
            let isL1 = latest.localProvenance?.tier == "L1" || latest.localProvenance?.tier == "L1-installed"
            let drifted = isL1 ? driftedSelectedSkillTitles(for: latest, draft: currentDraft) : []
            if warningCount > 0 || !drifted.isEmpty {
                reviewItems.append(
                    LocalScanBatchReviewConfirmation.Item(
                        cardId: latest.id,
                        cardTitle: latest.title,
                        warningCount: warningCount,
                        driftedSkillTitles: drifted
                    )
                )
                preApprovedSnapshots[latest.id] = (securityDigest: digest, driftedSkills: Set(drifted))
            }
        }
        if !reviewItems.isEmpty {
            let approved = await requestBatchReviewConfirmation(isOverlap: isOverlap, items: reviewItems)
            guard approved else { return }
        }

        screenState.isRunningLocalScanBatch = true
        screenState.localScanBatchAction = isOverlap ? .takeover : .import
        screenState.localScanBatchCompletedCount = 0
        screenState.localScanBatchTotalCount = targets.count
        for card in targets {
            screenState.localScanCardPhases[card.id] = .queued
        }
        defer {
            screenState.isRunningLocalScanBatch = false
            screenState.localScanBatchAction = nil
            screenState.localScanBatchCompletedCount = 0
            screenState.localScanBatchTotalCount = 0
            for card in targets {
                screenState.localScanCardPhases.removeValue(forKey: card.id)
            }
        }
        var anyMutated = false
        for card in targets {
            screenState.localScanCardPhases[card.id] = .running
            let latest = latestCard(id: card.id, fallback: card)
            let currentDraft = draft(for: latest)
            let snapshot = preApprovedSnapshots[latest.id]
            let currentDigest = computedSecurityDigest(for: latest, draft: currentDraft) ?? latest.localSecurityDigest
            let securityPreApproved = snapshot?.securityDigest != nil && snapshot?.securityDigest == currentDigest
            let currentDrifted = driftedSelectedSkillTitles(for: latest, draft: currentDraft)
            let driftPreApproved = !(snapshot?.driftedSkills.isEmpty ?? true)
                && Set(currentDrifted).isSubset(of: snapshot?.driftedSkills ?? [])
            let ok = await executeLocalScanCardAction(
                latest,
                isBatch: true,
                acknowledgeSecurityWarnings: securityPreApproved,
                driftConfirmed: driftPreApproved
            )
            screenState.localScanCardPhases.removeValue(forKey: card.id)
            screenState.localScanBatchCompletedCount += 1
            if ok {
                anyMutated = true
                screenState.selectedLocalScanCardIds.remove(card.id)
            }
        }
        if anyMutated {
            await mainViewModel.loadLocalImportGroups(path: nil, force: true, silent: true)
        }
    }

    func cleanupSelectedOverlapCards(from cards: [ImportViewModel.Card]) async {
        guard !screenState.isRunningLocalScanBatch else { return }
        let targets = cleanableOverlapCards(from: cards)
        guard !targets.isEmpty else { return }
        screenState.isRunningLocalScanBatch = true
        screenState.localScanBatchAction = .cleanup
        screenState.localScanBatchCompletedCount = 0
        screenState.localScanBatchTotalCount = targets.count
        for card in targets {
            screenState.localScanCardPhases[card.id] = .queued
        }
        defer {
            screenState.isRunningLocalScanBatch = false
            screenState.localScanBatchAction = nil
            screenState.localScanBatchCompletedCount = 0
            screenState.localScanBatchTotalCount = 0
            for card in targets {
                screenState.localScanCardPhases.removeValue(forKey: card.id)
            }
        }
        var anySucceeded = false
        for card in targets {
            screenState.localScanCardPhases[card.id] = .running
            let latest = latestCard(id: card.id, fallback: card)
            let ok = await cleanupOverlapLocalScanCard(latest)
            screenState.localScanCardPhases.removeValue(forKey: card.id)
            screenState.localScanBatchCompletedCount += 1
            if ok {
                anySucceeded = true
                screenState.selectedLocalScanCardIds.remove(card.id)
            }
        }
        if anySucceeded {
            mainViewModel.showToast(
                style: .success,
                text: mainViewModel.localizedText("toast.import.cleanup_success", [])
            )
            await mainViewModel.loadLocalImportGroups(path: nil, force: true, silent: true)
        }
    }

    private func cleanupOverlapLocalScanCard(_ card: ImportViewModel.Card) async -> Bool {
        let currentDraft = draft(for: card)
        let selectedSkillIds = Set(ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: currentDraft))
        guard card.skills.isEmpty || !selectedSkillIds.isEmpty else {
            return false
        }
        let selections = resolveLocalScanGroupSelections(
            for: card,
            draft: currentDraft,
            action: "cleanup",
            driftConfirmed: false
        )
        if selections.isEmpty {
            let drifted = driftedSelectedSkillTitles(for: card, draft: currentDraft)
            if !drifted.isEmpty {
                mainViewModel.showToast(
                    style: .neutral,
                    text: mainViewModel.localizedText("import.local.cleanup.drift_skipped", [card.title])
                )
            } else {
                mainViewModel.showToast(
                    style: .error,
                    text: mainViewModel.localizedText("toast.import.failed", ["Local skill candidate metadata is unavailable."])
                )
            }
            return false
        }

        let request = ResolveLocalScanGroupRequest(
            operationId: "local-cleanup-\(UUID().uuidString)",
            scanRevision: mainViewModel.latestLocalScanRevision ?? card.localScanRevision,
            groupId: card.id,
            action: "cleanup",
            commitStrategy: "cleanup-only",
            displayName: card.title,
            autoTag: nil,
            gitUpstreamLocator: nil,
            selections: selections,
            acknowledgedSecurityDigest: nil,
            allowDriftCleanup: false
        )
        let outcome = await mainViewModel.resolveLocalScanGroup(request, silentToast: true)
        switch outcome {
        case .succeeded(_, let hasRemainingGroup, _):
            if !hasRemainingGroup {
                state.importState.draftsByItemId.removeValue(forKey: card.id)
            }
            return true
        case .failed(_, let message):
            mainViewModel.showToast(
                style: .error,
                text: mainViewModel.localizedText("toast.import.failed", [message])
            )
            return false
        }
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
        reconcilePendingConfirmations(validCardIds: Set(cachedCardsById.keys))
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
        if card.provider == "local" {
            let relevant = selectedDetectedVariants(for: card, draft: draft(for: card))
            if relevant.isEmpty {
                return nil
            }
            let scans = relevant.compactMap(\.securityScan)
            if let aggregated = ImportLogic.aggregateSecurityScans(scans) {
                return aggregated
            }
            return card.securityScan
        }
        if let choice = selectedLocalChoice(for: card), let choiceScan = choice.securityScan {
            return choiceScan
        }
        return card.securityScan
    }

    func computedSecurityDigest(for card: ImportViewModel.Card, draft: ImportDraftState) -> String? {
        let variants = selectedDetectedVariants(for: card, draft: draft)
        let requiringReview: [(key: String, scan: SecurityScanSummaryViewData)] = variants.compactMap { variant in
            guard let scan = variant.securityScan,
                  scan.status == "warnings" || scan.status == "partial" || scan.warningCount > 0 || scan.coverage == "partial" else {
                return nil
            }
            let variantId = variant.variantId ?? variant.id
            let hash = variant.contentHash ?? scan.rootContentHash
            return (key: "\(variantId):\(hash)", scan: scan)
        }.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }

        if requiringReview.isEmpty {
            return nil
        }
        var combined = ""
        for entry in requiringReview {
            combined += "\(entry.key)\u{0}\(entry.scan.status)\u{0}\(entry.scan.coverage)\u{0}\(entry.scan.warningCount)\u{0}\(entry.scan.noteCount)\u{0}\(entry.scan.rootContentHash)\n"
        }
        let digest = SHA256.hash(data: Data(combined.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "sec:\(hex.prefix(24))"
    }

    private func selectedDetectedVariants(
        for card: ImportViewModel.Card,
        draft: ImportDraftState
    ) -> [LocalImportDetectedSkill] {
        let detected = resolvedLocalDetectedSkills(for: card).filter(\.importable)
        if !card.skills.isEmpty {
            let selectedSkillIds = Set(ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: draft))
            // P0-1: Empty selection MUST select ZERO skills, never fall back to all.
            guard !selectedSkillIds.isEmpty else {
                return []
            }
            let perSkillChoices = screenState.localVariantByCardAndSkillId[card.id] ?? [:]
            let fallbackChoice = selectedLocalChoice(for: card)
            var result: [LocalImportDetectedSkill] = []
            for skill in card.skills where selectedSkillIds.contains(skill.id) {
                let skillVariants = detected.filter { ($0.skillId ?? $0.title) == skill.id }
                if skillVariants.isEmpty { continue }
                if skillVariants.count == 1 {
                    result.append(skillVariants[0])
                } else if let chosenVariantId = perSkillChoices[skill.id],
                          let matched = skillVariants.first(where: { ($0.variantId ?? $0.id) == chosenVariantId }) {
                    result.append(matched)
                } else if let fallbackChoice,
                          let matched = skillVariants.first(where: {
                              $0.variantId == fallbackChoice.id || $0.localPath == fallbackChoice.locator
                          }) {
                    result.append(matched)
                } else {
                    // Fail closed: an unresolved multi-variant conflict on a selected skill cannot be skipped silently.
                    return []
                }
            }
            return result
        }
        if let choice = selectedLocalChoice(for: card),
           let matched = detected.first(where: { $0.variantId == choice.id || $0.localPath == choice.locator }) {
            return [matched]
        }
        return detected
    }

    private func driftedSelectedSkillTitles(
        for card: ImportViewModel.Card,
        draft: ImportDraftState
    ) -> [String] {
        let variants = selectedDetectedVariants(for: card, draft: draft)
        var seen = Set<String>()
        var titles: [String] = []
        for variant in variants where variant.matchKind == "name-drift" {
            if seen.insert(variant.title).inserted {
                titles.append(variant.title)
            }
        }
        return titles
    }

    private func resolveLocalScanGroupSelections(
        for card: ImportViewModel.Card,
        draft: ImportDraftState,
        action: String,
        driftConfirmed: Bool
    ) -> [ResolveLocalScanGroupSelectionPayload] {
        let variants = selectedDetectedVariants(for: card, draft: draft)
        guard !variants.isEmpty else { return [] }

        var selections: [ResolveLocalScanGroupSelectionPayload] = []
        for variant in variants {
            // Cleanup only removes exact duplicates unless explicitly authorized.
            if action == "cleanup" && variant.matchKind == "name-drift" && !driftConfirmed {
                continue
            }
            let occurrenceIds = variant.occurrences.map(\.occurrenceId)
            guard !occurrenceIds.isEmpty,
                  let contentHash = variant.contentHash?.nonEmpty else {
                continue
            }
            let skillId = variant.skillId ?? variant.title
            let variantId = variant.variantId ?? "\(skillId):\(contentHash)"
            let matchedSourceId = variant.matchedSourceId?.nonEmpty
                ?? card.localProvenance?.matchedSourceId?.nonEmpty
            let isDrift = variant.matchKind == "name-drift"
            let driftDecision: String? = (action == "takeover" && isDrift && driftConfirmed)
                ? "use-installed"
                : nil
            selections.append(
                ResolveLocalScanGroupSelectionPayload(
                    skillId: skillId,
                    variantId: variantId,
                    candidateId: variant.candidateId,
                    occurrenceIds: occurrenceIds,
                    expectedContentHash: contentHash,
                    deployTargetIds: (action == "cleanup" || action == "ignore") ? [] : draft.enabledTargetIds,
                    matchedSourceId: matchedSourceId,
                    matchedLeafId: variant.matchedLeafId,
                    matchKind: variant.matchKind,
                    driftDecision: driftDecision
                )
            )
        }
        return selections
    }

    @discardableResult
    private func executeLocalScanCardAction(
        _ card: ImportViewModel.Card,
        isBatch: Bool,
        acknowledgeSecurityWarnings: Bool = false,
        driftConfirmed: Bool = false
    ) async -> Bool {
        if card.isInstalledLocally {
            if !isBatch {
                mainViewModel.showImportAlreadyExistsToast()
            }
            return false
        }
        if card.requiresLocalVariantSelection && selectedLocalChoice(for: card) == nil {
            if !isBatch {
                mainViewModel.showImportLocalVariantRequiredToast()
            }
            return false
        }
        let currentDraft = draft(for: card)
        let selectedSkillIds = ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: currentDraft)
        if !card.skills.isEmpty && selectedSkillIds.isEmpty {
            return false
        }
        // P0-3: Takeover / Import require at least one deployment target so external copies are never cleared without replacement.
        if currentDraft.enabledTargetIds.isEmpty {
            if !isBatch {
                mainViewModel.showToast(
                    style: .error,
                    text: mainViewModel.localizedText("toast.import.failed", ["Select at least one target Agent."])
                )
            }
            return false
        }

        let isL1InstalledMatch = card.localProvenance?.tier == "L1"
            || card.localProvenance?.tier == "L1-installed"
        let action = isL1InstalledMatch ? "takeover" : "import"
        let detected = resolvedLocalDetectedSkills(for: card)
        let hasOccurrenceMetadata = detected.contains { !$0.occurrences.isEmpty }
        let baseSelections = resolveLocalScanGroupSelections(
            for: card,
            draft: currentDraft,
            action: action,
            driftConfirmed: false
        )
        if hasOccurrenceMetadata && baseSelections.isEmpty {
            if !isBatch {
                mainViewModel.showToast(
                    style: .error,
                    text: mainViewModel.localizedText("toast.import.failed", ["Resolve all selected skill variants before continuing."])
                )
            }
            return false
        }

        let normalizedStrategy = Self.normalizedAbsorbCommitStrategy(
            raw: card.localCommitStrategy,
            matchedSourceId: baseSelections.first?.matchedSourceId
        )
        let gitLocator = !isL1InstalledMatch
            ? LocalScanTakeoverMode.resolvableGitLocator(from: card.localProvenance)
            : nil
        let driftedTitles = action == "takeover"
            ? driftedSelectedSkillTitles(for: card, draft: currentDraft)
            : []

        // 1. Security scan check (aggregates ALL selected skills/variants; binds approval to immutable snapshot)
        var approvedSecurityDigest: String?
        if let securityScan = effectiveSecurityScan(for: card) {
            if securityScan.status == "failed" {
                mainViewModel.showImportSecurityScanFailedToast()
                return false
            }
            if securityScan.requiresReview {
                let digest = computedSecurityDigest(for: card, draft: currentDraft) ?? card.localSecurityDigest
                if acknowledgeSecurityWarnings {
                    approvedSecurityDigest = digest
                } else if isBatch {
                    let approved = await requestSecurityReviewConfirmation(for: card)
                    guard approved else { return false }
                    approvedSecurityDigest = digest
                } else {
                    if hasOccurrenceMetadata {
                        pendingSingleApproval = PendingSingleLocalScanApproval(
                            cardId: card.id,
                            action: action,
                            selections: baseSelections,
                            scanRevision: mainViewModel.latestLocalScanRevision ?? card.localScanRevision,
                            commitStrategy: normalizedStrategy,
                            displayName: card.title,
                            autoTag: card.localAutoTag,
                            gitUpstreamLocator: gitLocator,
                            acknowledgedSecurityDigest: digest,
                            driftedSkillTitles: driftedTitles
                        )
                    }
                    screenState.securityReviewCardId = card.id
                    return false
                }
            }
        }

        // 2. Name-drift confirmation check for overlap takeover
        var confirmedDrift = driftConfirmed
        if action == "takeover" && !driftedTitles.isEmpty && !confirmedDrift {
            if isBatch {
                confirmedDrift = await requestDriftConfirmation(for: card, driftedSkillTitles: driftedTitles)
                guard confirmedDrift else { return false }
            } else {
                if hasOccurrenceMetadata {
                    pendingSingleApproval = PendingSingleLocalScanApproval(
                        cardId: card.id,
                        action: action,
                        selections: baseSelections,
                        scanRevision: mainViewModel.latestLocalScanRevision ?? card.localScanRevision,
                        commitStrategy: normalizedStrategy,
                        displayName: card.title,
                        autoTag: card.localAutoTag,
                        gitUpstreamLocator: gitLocator,
                        acknowledgedSecurityDigest: approvedSecurityDigest,
                        driftedSkillTitles: driftedTitles
                    )
                }
                screenState.driftConfirmation = LocalScanDriftConfirmation(
                    id: UUID().uuidString,
                    cardId: card.id,
                    cardTitle: card.title,
                    driftedSkillTitles: driftedTitles
                )
                return false
            }
        }

        // 3. Submit unified group-level resolution; legacy fallback is ONLY for synthetic fixtures lacking occurrences.
        if !hasOccurrenceMetadata {
            return await absorbLocalScanCardLegacy(card)
        }

        let finalSelections = confirmedDrift
            ? baseSelections.map { selection in
                ResolveLocalScanGroupSelectionPayload(
                    skillId: selection.skillId,
                    variantId: selection.variantId,
                    candidateId: selection.candidateId,
                    occurrenceIds: selection.occurrenceIds,
                    expectedContentHash: selection.expectedContentHash,
                    deployTargetIds: selection.deployTargetIds,
                    matchedSourceId: selection.matchedSourceId,
                    matchedLeafId: selection.matchedLeafId,
                    matchKind: selection.matchKind,
                    driftDecision: selection.matchKind == "name-drift" ? "use-installed" : selection.driftDecision
                )
            }
            : baseSelections

        return await submitResolvedLocalScanRequest(
            cardId: card.id,
            action: action,
            selections: finalSelections,
            scanRevision: mainViewModel.latestLocalScanRevision ?? card.localScanRevision,
            commitStrategy: normalizedStrategy,
            displayName: card.title,
            autoTag: card.localAutoTag,
            gitUpstreamLocator: gitLocator,
            acknowledgedSecurityDigest: approvedSecurityDigest
        )
    }

    @discardableResult
    private func submitResolvedLocalScanRequest(
        cardId: String,
        action: String,
        selections: [ResolveLocalScanGroupSelectionPayload],
        scanRevision: String?,
        commitStrategy: String?,
        displayName: String,
        autoTag: String?,
        gitUpstreamLocator: String?,
        acknowledgedSecurityDigest: String?
    ) async -> Bool {
        let request = ResolveLocalScanGroupRequest(
            operationId: "local-\(action)-\(UUID().uuidString)",
            scanRevision: scanRevision,
            groupId: cardId,
            action: action,
            commitStrategy: commitStrategy,
            displayName: displayName,
            autoTag: autoTag,
            gitUpstreamLocator: gitUpstreamLocator,
            selections: selections,
            acknowledgedSecurityDigest: acknowledgedSecurityDigest,
            allowDriftCleanup: nil
        )
        let outcome = await mainViewModel.resolveLocalScanGroup(request, silentToast: true)
        switch outcome {
        case .succeeded(_, let hasRemainingGroup, _):
            if !hasRemainingGroup {
                state.importState.draftsByItemId.removeValue(forKey: cardId)
            }
            mainViewModel.showToast(
                style: .success,
                text: mainViewModel.localizedText("toast.import.success", [])
            )
            return true
        case .failed(_, let message):
            mainViewModel.showToast(
                style: .error,
                text: mainViewModel.localizedText("toast.import.failed", [message])
            )
            return false
        }
    }

    private func reconcilePendingConfirmations(validCardIds: Set<String>) {
        if let pendingSecurityId = screenState.securityReviewCardId, !validCardIds.contains(pendingSecurityId) {
            cancelSecurityReview()
        }
        if let pendingDrift = screenState.driftConfirmation, !validCardIds.contains(pendingDrift.cardId) {
            cancelDriftConfirmation()
        }
        if let pendingBatch = screenState.batchReviewConfirmation,
           pendingBatch.items.contains(where: { !validCardIds.contains($0.cardId) }) {
            cancelBatchReviewConfirmation()
        }
    }

    private func requestBatchReviewConfirmation(
        isOverlap: Bool,
        items: [LocalScanBatchReviewConfirmation.Item]
    ) async -> Bool {
        batchReviewContinuation?.resume(returning: false)
        batchReviewContinuation = nil
        screenState.batchReviewConfirmation = LocalScanBatchReviewConfirmation(
            id: UUID().uuidString,
            isOverlap: isOverlap,
            items: items
        )
        return await withCheckedContinuation { continuation in
            batchReviewContinuation = continuation
        }
    }

    func confirmBatchReviewConfirmation() {
        screenState.batchReviewConfirmation = nil
        let continuation = batchReviewContinuation
        batchReviewContinuation = nil
        continuation?.resume(returning: true)
    }

    func cancelBatchReviewConfirmation() {
        screenState.batchReviewConfirmation = nil
        let continuation = batchReviewContinuation
        batchReviewContinuation = nil
        continuation?.resume(returning: false)
    }

    private func requestSecurityReviewConfirmation(for card: ImportViewModel.Card) async -> Bool {
        // Cancel any stale waiter before presenting a new review modal.
        securityReviewContinuation?.resume(returning: false)
        securityReviewContinuation = nil
        screenState.securityReviewCardId = card.id
        return await withCheckedContinuation { continuation in
            securityReviewContinuation = continuation
        }
    }

    private func requestDriftConfirmation(
        for card: ImportViewModel.Card,
        driftedSkillTitles: [String]
    ) async -> Bool {
        driftConfirmationContinuation?.resume(returning: false)
        driftConfirmationContinuation = nil
        screenState.driftConfirmation = LocalScanDriftConfirmation(
            id: UUID().uuidString,
            cardId: card.id,
            cardTitle: card.title,
            driftedSkillTitles: driftedSkillTitles
        )
        return await withCheckedContinuation { continuation in
            driftConfirmationContinuation = continuation
        }
    }

    func confirmDriftConfirmation() {
        screenState.driftConfirmation = nil
        if let continuation = driftConfirmationContinuation {
            driftConfirmationContinuation = nil
            continuation.resume(returning: true)
            return
        }
        if let pending = pendingSingleApproval {
            pendingSingleApproval = nil
            let confirmedSelections = pending.selections.map { selection in
                ResolveLocalScanGroupSelectionPayload(
                    skillId: selection.skillId,
                    variantId: selection.variantId,
                    candidateId: selection.candidateId,
                    occurrenceIds: selection.occurrenceIds,
                    expectedContentHash: selection.expectedContentHash,
                    deployTargetIds: selection.deployTargetIds,
                    matchedSourceId: selection.matchedSourceId,
                    matchedLeafId: selection.matchedLeafId,
                    matchKind: selection.matchKind,
                    driftDecision: selection.matchKind == "name-drift" ? "use-installed" : selection.driftDecision
                )
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.submitResolvedLocalScanRequest(
                    cardId: pending.cardId,
                    action: pending.action,
                    selections: confirmedSelections,
                    scanRevision: pending.scanRevision,
                    commitStrategy: pending.commitStrategy,
                    displayName: pending.displayName,
                    autoTag: pending.autoTag,
                    gitUpstreamLocator: pending.gitUpstreamLocator,
                    acknowledgedSecurityDigest: pending.acknowledgedSecurityDigest
                )
            }
        }
    }

    func cancelDriftConfirmation() {
        screenState.driftConfirmation = nil
        pendingSingleApproval = nil
        if let continuation = driftConfirmationContinuation {
            driftConfirmationContinuation = nil
            continuation.resume(returning: false)
        }
    }

    func batchManageableLocalScanCards(from cards: [ImportViewModel.Card]) -> [ImportViewModel.Card] {
        selectableLocalScanCards(from: cards).filter { card in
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
            _ = await executeLocalScanCardAction(
                card,
                isBatch: false,
                acknowledgeSecurityWarnings: acknowledgeSecurityWarnings
            )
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

    @discardableResult
    private func absorbLocalScanCardLegacy(_ card: ImportViewModel.Card) async -> Bool {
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
                sourcePath: target.sourcePath,
                silentToast: true
            )
            if !ok {
                allSucceeded = false
                break
            }
        }

        if allSucceeded {
            state.importState.draftsByItemId.removeValue(forKey: card.id)
            mainViewModel.showToast(
                style: .success,
                text: mainViewModel.localizedText("toast.import.success", [])
            )
        }
        return allSucceeded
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
            let selectedSkillIds = Set(ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: draft))
            if !card.skills.isEmpty && selectedSkillIds.isEmpty {
                return []
            }
            let matchedDetected = detectedSkills.first { $0.variantId == choice.id || $0.localPath == choice.locator }
            if !card.skills.isEmpty,
               let skillId = matchedDetected?.skillId,
               !selectedSkillIds.contains(skillId) {
                return []
            }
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
        // P0-1: Empty selection MUST return zero targets, never fall back to all skills.
        if !card.skills.isEmpty && selectedSkillIds.isEmpty {
            return []
        }
        var seenCandidateIds = Set<String>()
        var results: [LocalScanAbsorbTarget] = []

        for detected in detectedSkills where detected.importable {
            if !card.skills.isEmpty, let skillId = detected.skillId, !selectedSkillIds.contains(skillId) {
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

        if card.provider == "local" {
            _ = await executeLocalScanCardAction(card, isBatch: false)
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
        pendingSingleApproval = nil
        if let continuation = securityReviewContinuation {
            securityReviewContinuation = nil
            continuation.resume(returning: false)
        }
    }

    func openSecurityReview(for card: ImportViewModel.Card) {
        let scan = effectiveSecurityScan(for: card)
        guard (scan?.warningCount ?? 0) > 0 || scan?.requiresReview == true else { return }
        if card.provider == "local" {
            let currentDraft = draft(for: card)
            let isL1InstalledMatch = card.localProvenance?.tier == "L1"
                || card.localProvenance?.tier == "L1-installed"
            let action = isL1InstalledMatch ? "takeover" : "import"
            let hasOccurrenceMetadata = resolvedLocalDetectedSkills(for: card).contains { !$0.occurrences.isEmpty }
            if hasOccurrenceMetadata {
                let selections = resolveLocalScanGroupSelections(
                    for: card,
                    draft: currentDraft,
                    action: action,
                    driftConfirmed: false
                )
                guard !selections.isEmpty, !currentDraft.enabledTargetIds.isEmpty else {
                    return
                }
                let normalizedStrategy = Self.normalizedAbsorbCommitStrategy(
                    raw: card.localCommitStrategy,
                    matchedSourceId: selections.first?.matchedSourceId
                )
                let gitLocator = !isL1InstalledMatch
                    ? LocalScanTakeoverMode.resolvableGitLocator(from: card.localProvenance)
                    : nil
                let digest = computedSecurityDigest(for: card, draft: currentDraft) ?? card.localSecurityDigest
                let driftedTitles = action == "takeover"
                    ? driftedSelectedSkillTitles(for: card, draft: currentDraft)
                    : []
                pendingSingleApproval = PendingSingleLocalScanApproval(
                    cardId: card.id,
                    action: action,
                    selections: selections,
                    scanRevision: mainViewModel.latestLocalScanRevision ?? card.localScanRevision,
                    commitStrategy: normalizedStrategy,
                    displayName: card.title,
                    autoTag: card.localAutoTag,
                    gitUpstreamLocator: gitLocator,
                    acknowledgedSecurityDigest: digest,
                    driftedSkillTitles: driftedTitles
                )
            }
        }
        screenState.securityReviewCardId = card.id
    }

    func continueSecurityReview() async {
        guard let card = securityReviewCard else {
            cancelSecurityReview()
            return
        }
        screenState.securityReviewCardId = nil
        if effectiveSecurityScan(for: card)?.status == "failed" {
            pendingSingleApproval = nil
            if let continuation = securityReviewContinuation {
                securityReviewContinuation = nil
                continuation.resume(returning: false)
            }
            mainViewModel.showImportSecurityScanFailedToast()
            return
        }
        if let continuation = securityReviewContinuation {
            securityReviewContinuation = nil
            continuation.resume(returning: true)
            return
        }
        // If we captured an immutable single-card approval snapshot, transition directly to drift confirmation or submit!
        if let pending = pendingSingleApproval, pending.cardId == card.id {
            if pending.action == "takeover" && !pending.driftedSkillTitles.isEmpty {
                screenState.driftConfirmation = LocalScanDriftConfirmation(
                    id: UUID().uuidString,
                    cardId: pending.cardId,
                    cardTitle: pending.displayName,
                    driftedSkillTitles: pending.driftedSkillTitles
                )
                return
            }
            pendingSingleApproval = nil
            _ = await submitResolvedLocalScanRequest(
                cardId: pending.cardId,
                action: pending.action,
                selections: pending.selections,
                scanRevision: pending.scanRevision,
                commitStrategy: pending.commitStrategy,
                displayName: pending.displayName,
                autoTag: pending.autoTag,
                gitUpstreamLocator: pending.gitUpstreamLocator,
                acknowledgedSecurityDigest: pending.acknowledgedSecurityDigest
            )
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
        let detected = resolvedLocalDetectedSkills(for: card)
        if let matched = detected.first(where: { $0.variantId == choiceId || $0.id == choiceId }),
           let skillId = matched.skillId {
            var map = screenState.localVariantByCardAndSkillId[card.id] ?? [:]
            map[skillId] = choiceId
            screenState.localVariantByCardAndSkillId[card.id] = map
        } else if let choice = card.localChoices.first(where: { $0.id == choiceId }),
                  let matched = detected.first(where: { $0.localPath == choice.locator }),
                  let skillId = matched.skillId {
            var map = screenState.localVariantByCardAndSkillId[card.id] ?? [:]
            map[skillId] = matched.variantId ?? choiceId
            screenState.localVariantByCardAndSkillId[card.id] = map
        }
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
