import Foundation
import Observation

@MainActor
@Observable
final class SourceManagement {
    struct ExternalSkillCandidate: Identifiable, Equatable, Sendable {
        let candidateId: String
        let path: String
        let displayName: String
        let title: String
        let description: String
        let contentHash: String
        let observedTargets: [String]
        let sharedRoots: [String]
        let suggestedTargetIds: [String]

        var id: String { candidateId }
    }
    private struct ScopedSourceKey: Hashable {
        let scope: ProjectScopeSelection
        let sourceId: String
    }

    enum InspectIntent: Equatable {
        case navigation
        case postCommit
    }

    enum InspectOutcome {
        case current(BridgeResponse)
        case superseded
    }

    struct WorkflowSummary: Sendable {
        enum SelectionMode: String, Sendable {
            case all
            case selected
        }

        let sourceId: String
        let sourceMetadata: SourceSummaryPayload?
        var localMode: String? { sourceMetadata?.localMode }
        var availability: String? { sourceMetadata?.availability }
        var duplicateLeafs: [DuplicateLeafPayload]? { sourceMetadata?.duplicateLeafs }
        let sourceKind: String
        let ownership: String
        let sourceDisplayName: String
        let sourceOriginalDisplayName: String
        let sourceLocator: String
        let sourceCanonicalRepo: String?
        let selectionMode: SelectionMode?
        let leafs: [LeafSummary]
        let selectedLeafIds: [String]
        let enabledTargets: [String]
        let targetLeafIdsByTarget: [String: [String]]
        let targetSelectionStateByTarget: [String: String]
        let enabledTargetsByLeafId: [String: [String]]?
        let virtualGroupMeta: VirtualGroupMeta?
        let movedOutLeafCount: Int
        let movedOutGroups: [MovedOutGroupSummary]
        let legacyFrozenCollection: Bool
        let health: String
        let warningCount: Int
        let errorCount: Int
        let updatedAt: String

        var isVirtualGroup: Bool {
            sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "virtual-group"
        }

        init(
            sourceId: String,
            sourceKind: String,
            ownership: String = "managed",
            sourceDisplayName: String,
            sourceOriginalDisplayName: String,
            sourceLocator: String,
            sourceCanonicalRepo: String?,
            selectionMode: SelectionMode?,
            leafs: [LeafSummary],
            selectedLeafIds: [String],
            enabledTargets: [String],
            targetLeafIdsByTarget: [String: [String]],
            targetSelectionStateByTarget: [String: String] = [:],
            enabledTargetsByLeafId: [String: [String]]? = nil,
            virtualGroupMeta: VirtualGroupMeta? = nil,
            movedOutLeafCount: Int = 0,
            movedOutGroups: [MovedOutGroupSummary] = [],
            legacyFrozenCollection: Bool = false,
            health: String,
            warningCount: Int,
            errorCount: Int,
            updatedAt: String,
            sourceMetadata: SourceSummaryPayload? = nil
        ) {
            self.sourceMetadata = sourceMetadata
            self.sourceId = sourceId
            self.sourceKind = sourceKind
            self.ownership = ownership
            self.sourceDisplayName = sourceDisplayName
            self.sourceOriginalDisplayName = sourceOriginalDisplayName
            self.sourceLocator = sourceLocator
            self.sourceCanonicalRepo = sourceCanonicalRepo
            self.selectionMode = selectionMode
            self.leafs = leafs
            self.selectedLeafIds = selectedLeafIds
            self.enabledTargets = enabledTargets
            self.targetLeafIdsByTarget = targetLeafIdsByTarget
            self.targetSelectionStateByTarget = targetSelectionStateByTarget
            self.enabledTargetsByLeafId = enabledTargetsByLeafId
            self.virtualGroupMeta = virtualGroupMeta
            self.movedOutLeafCount = movedOutLeafCount
            self.movedOutGroups = movedOutGroups
            self.legacyFrozenCollection = legacyFrozenCollection
            self.health = health
            self.warningCount = warningCount
            self.errorCount = errorCount
            self.updatedAt = updatedAt
        }

        func renamed(displayName: String, originalDisplayName: String) -> WorkflowSummary {
            WorkflowSummary(
                sourceId: sourceId,
                sourceKind: sourceKind,
                ownership: ownership,
                sourceDisplayName: displayName,
                sourceOriginalDisplayName: originalDisplayName,
                sourceLocator: sourceLocator,
                sourceCanonicalRepo: sourceCanonicalRepo,
                selectionMode: selectionMode,
                leafs: leafs,
                selectedLeafIds: selectedLeafIds,
                enabledTargets: enabledTargets,
                targetLeafIdsByTarget: targetLeafIdsByTarget,
                targetSelectionStateByTarget: targetSelectionStateByTarget,
                enabledTargetsByLeafId: enabledTargetsByLeafId,
                virtualGroupMeta: virtualGroupMeta,
                movedOutLeafCount: movedOutLeafCount,
                movedOutGroups: movedOutGroups,
                legacyFrozenCollection: legacyFrozenCollection,
                health: health,
                warningCount: warningCount,
                errorCount: errorCount,
                updatedAt: updatedAt,
                sourceMetadata: sourceMetadata
            )
        }

        func withTargetSelectionState(_ targetId: String, state: String) -> WorkflowSummary {
            var updatedMap = targetSelectionStateByTarget
            updatedMap[targetId] = state
            return WorkflowSummary(
                sourceId: sourceId,
                sourceKind: sourceKind,
                ownership: ownership,
                sourceDisplayName: sourceDisplayName,
                sourceOriginalDisplayName: sourceOriginalDisplayName,
                sourceLocator: sourceLocator,
                sourceCanonicalRepo: sourceCanonicalRepo,
                selectionMode: selectionMode,
                leafs: leafs,
                selectedLeafIds: selectedLeafIds,
                enabledTargets: enabledTargets,
                targetLeafIdsByTarget: targetLeafIdsByTarget,
                targetSelectionStateByTarget: updatedMap,
                enabledTargetsByLeafId: enabledTargetsByLeafId,
                virtualGroupMeta: virtualGroupMeta,
                movedOutLeafCount: movedOutLeafCount,
                movedOutGroups: movedOutGroups,
                legacyFrozenCollection: legacyFrozenCollection,
                health: health,
                warningCount: warningCount,
                errorCount: errorCount,
                updatedAt: updatedAt,
                sourceMetadata: sourceMetadata
            )
        }
    }

    struct LeafSummary: Sendable {
        let id: String
        let sourceId: String?
        let linkName: String
        let name: String
        let description: String
        let sourceTitle: String?
        let author: String?
        let metadataWarnings: [String]

        init(
            id: String,
            sourceId: String?,
            linkName: String,
            name: String,
            description: String,
            sourceTitle: String?,
            author: String? = nil,
            metadataWarnings: [String]
        ) {
            self.id = id
            self.sourceId = sourceId
            self.linkName = linkName
            self.name = name
            self.description = description
            self.sourceTitle = sourceTitle
            self.author = author
            self.metadataWarnings = metadataWarnings
        }
    }

    private let bridgeClient: BridgeClient
    private let queryFacade: any DesktopSourceQuerying
    private let mutationCoordinator: DesktopMutationCoordinator
    private weak var delegate: SourceManagementDelegate?

    private(set) var mutationRevision: UInt64 = 0
    private var allSummaries: [WorkflowSummary] = [] {
        didSet { mutationRevision &+= 1 }
    }
    @ObservationIgnored private var summariesById: [String: WorkflowSummary] = [:]
    private var detectedTargets: Set<String> = []
    private(set) var externalCandidates: [ExternalSkillCandidate] = []
    private var recentlyUpdatedSourceKeys: Set<ScopedSourceKey> = [] {
        didSet { mutationRevision &+= 1 }
    }
    private var updateStatusesBySourceId: [String: String] = [:] {
        didSet { mutationRevision &+= 1 }
    }
    private var renamedSourceDisplayNameOverridesBySourceId: [String: String] = [:]
    private var renamedSourceOriginalDisplayNameOverridesBySourceId: [String: String] = [:]

    @ObservationIgnored private var listRequestTask: Task<BridgeResponse, Error>?
    private var listRequestToken: UInt64 = 0
    private var activeListRequestToken: UInt64?
    @ObservationIgnored private var doctorRequestTask: Task<BridgeResponse, Error>?
    private var doctorRequestToken: UInt64 = 0
    private var activeDoctorRequestToken: UInt64?
    @ObservationIgnored private var inspectRequestTasksBySourceId: [ScopedSourceKey: Task<BridgeResponse, Error>] = [:]
    private var inspectRequestTokensBySourceId: [ScopedSourceKey: UInt64] = [:]
    private var inspectRequestTokenSeed: UInt64 = 0
    @ObservationIgnored private var recentlyUpdatedClearTasksBySourceId: [ScopedSourceKey: Task<Void, Never>] = [:]
    @ObservationIgnored var recentlyUpdatedIndicatorDuration: Duration = .seconds(2)

    var sourceIds: [String] {
        allSummaries.map(\.sourceId)
    }

    init(
        bridgeClient: BridgeClient,
        queryFacade: any DesktopSourceQuerying,
        mutationCoordinator: DesktopMutationCoordinator,
        delegate: SourceManagementDelegate? = nil
    ) {
        self.bridgeClient = bridgeClient
        self.queryFacade = queryFacade
        self.mutationCoordinator = mutationCoordinator
        self.delegate = delegate
    }

    func setDelegate(_ delegate: SourceManagementDelegate?) {
        self.delegate = delegate
    }

    func summary(for sourceId: String?) -> WorkflowSummary? {
        guard let sourceId = resolveSourceId(sourceId) else {
            return nil
        }
        _ = allSummaries.count
        return summariesById[sourceId]
    }

    func summaries() -> [WorkflowSummary] {
        allSummaries
    }

    func detectedTargetIds() -> Set<String> {
        detectedTargets
    }

    func updateStatus(for sourceId: String) -> String? {
        updateStatusesBySourceId[sourceId]
    }

    @discardableResult
    func checkUpdates(sourceIds: [String]? = nil, forceScan: Bool = false) async throws -> BridgeResponse {
        let response = try await bridgeClient.checkUpdates(sourceIds: sourceIds, projectIds: nil, forceScan: forceScan)
        guard let items = response.data?.value as? [String: Any],
              let rawItems = items["items"] as? [[String: Any]] else {
            return response
        }
        for item in rawItems {
            guard let sourceId = item["sourceId"] as? String,
                  let status = item["status"] as? String else { continue }
            let hasAddedSkills = (item["added"] as? [[String: Any]])?.isEmpty == false
            let hasChangedSkills = (item["changed"] as? [[String: Any]])?.isEmpty == false
            updateStatusesBySourceId[sourceId] = status == "update-available" && hasAddedSkills && !hasChangedSkills
                ? "skill-added"
                : status
        }
        return response
    }

    func recentlyUpdatedSourceIds(scope: ProjectScopeSelection) -> Set<String> {
        Set(
            recentlyUpdatedSourceKeys
                .filter { $0.scope == scope }
                .map(\.sourceId)
        )
    }

    func addRecentlyUpdatedSource(sourceId: String, scope: ProjectScopeSelection) {
        guard let key = scopedSourceKey(sourceId: sourceId, scope: scope) else { return }
        recentlyUpdatedSourceKeys.insert(key)
        scheduleRecentlyUpdatedIndicatorClear(for: key)
    }

    func isInspectRequestInFlight(for sourceId: String, scope: ProjectScopeSelection) -> Bool {
        let key = ScopedSourceKey(scope: scope, sourceId: sourceId)
        return inspectRequestTasksBySourceId[key] != nil
    }

    func invalidateInspectState(for sourceId: String) {
        let keys = Set(inspectRequestTasksBySourceId.keys)
            .union(inspectRequestTokensBySourceId.keys)
            .filter { $0.sourceId == sourceId }
        for key in keys {
            inspectRequestTasksBySourceId[key]?.cancel()
            inspectRequestTasksBySourceId.removeValue(forKey: key)
            inspectRequestTokensBySourceId.removeValue(forKey: key)
        }
    }

    func bootstrap() async throws -> [BridgeIssue] {
        let bootstrap = try await queryFacade.bootstrap()
        parseBootstrapData(bootstrap.data?.value)
        return bootstrap.warnings
    }

    @discardableResult
    func applyMutationWorkspace(_ value: Any?) -> Bool {
        guard
            let data = value as? [String: Any],
            let workspace = data["workspace"] as? [String: Any],
            workspace["summaries"] is [[String: Any]]
        else {
            return false
        }
        parseBootstrapData(workspace)
        return true
    }

    @discardableResult
    func applyUpdateWorkspace(_ value: Any?) -> Bool {
        guard
            let data = value as? [String: Any],
            let workspace = data["workspace"] as? [String: Any],
            workspace["summaries"] is [[String: Any]]
        else {
            return false
        }
        parseBootstrapData(workspace)
        return true
    }

    func refreshList() async throws -> BridgeResponse {
        let response = try await fetchListResponse()
        applyList(response)
        return response
    }

    func refreshListAfterUpdate() async throws -> BridgeResponse {
        let response = try await fetchListResponse()
        applyUpdateList(response)
        return response
    }

    func inspectSource(
        _ sourceId: String,
        scope: ProjectScopeSelection,
        intent: InspectIntent
    ) async throws -> InspectOutcome {
        try await fetchInspectResponse(sourceId: sourceId, scope: scope, intent: intent)
    }

    func runDoctor() async throws -> ([DoctorIssueRow], [BridgeIssue]) {
        let response = try await fetchDoctorResponse()
        return (parseDoctorIssues(response.data?.value), response.warnings)
    }

    func togglePinned(sourceId: String) async throws -> [String] {
        let result = try await mutationCoordinator.togglePinned(sourceId: sourceId)
        return result.pinnedSourceIds
    }

    func renameSource(sourceId: String, displayName: String) async throws -> (sourceId: String, displayName: String, originalDisplayName: String, isResetToOriginal: Bool) {
        let result = try await mutationCoordinator.renameSource(
            sourceId: sourceId,
            displayName: displayName
        )
        return (
            result.sourceId,
            result.displayName,
            result.originalDisplayName,
            result.isResetToOriginal
        )
    }

    @discardableResult
    func deleteSource(sourceId: String, disposition: SourceRemovalDisposition? = nil) async throws -> BridgeResponse {
        let response = try await bridgeClient.uninstall(sourceIds: [sourceId], disposition: disposition)
        removeStateForSource(sourceId)
        return response
    }

    func updateSourcesReturningResponse(_ sourceIds: [String], onProgress: UpdateProgressHandler? = nil) async throws -> BridgeResponse {
        let response = try await bridgeClient.updateSources(sourceIds, onProgress: onProgress)
        registerRecentlyUpdatedSources(from: response.data?.value)
        return response
    }

    func updateSelectedSource(_ sourceId: String) async throws -> BridgeResponse? {
        let result = try await mutationCoordinator.updateSelectedSource(sourceId)
        if case let .submitted(_, response) = result {
            registerRecentlyUpdatedSources(from: response.data?.value)
            return response
        }
        return nil
    }

    func applyRenamedSource(sourceId: String, displayName: String, originalDisplayName: String) {
        renamedSourceDisplayNameOverridesBySourceId[sourceId] = displayName
        renamedSourceOriginalDisplayNameOverridesBySourceId[sourceId] = originalDisplayName
        guard let existing = summary(for: sourceId) else {
            return
        }

        let renamed = existing.renamed(displayName: displayName, originalDisplayName: originalDisplayName)
        if let index = allSummaries.firstIndex(where: { $0.sourceId == sourceId }) {
            allSummaries[index] = renamed
            summariesById[sourceId] = renamed
        }
    }

    func applyUpdatedSummaryPayload(_ rawSummary: Any?) {
        guard let summaryDict = rawSummary as? [String: Any],
              let parsed = parseSummaryPayload(summaryDict) else {
            return
        }
        if let index = allSummaries.firstIndex(where: { $0.sourceId == parsed.sourceId }) {
            allSummaries[index] = parsed
            summariesById[parsed.sourceId] = parsed
        }
    }

    func setTargetSelectionState(sourceId: String, targetId: String, state: String) {
        guard let existing = summary(for: sourceId),
              let index = allSummaries.firstIndex(where: { $0.sourceId == sourceId }) else {
            return
        }
        let updated = existing.withTargetSelectionState(targetId, state: state)
        allSummaries[index] = updated
        summariesById[sourceId] = updated
    }

    func pruneStateMaps(allowedSourceIds: Set<String>) {
        let removedInspectSourceIds = Set(
            inspectRequestTasksBySourceId.keys
                .map(\.sourceId)
                .filter { !allowedSourceIds.contains($0) }
        )
        for sourceId in removedInspectSourceIds {
            invalidateInspectState(for: sourceId)
        }

        let removedRecentlyUpdatedKeys = Set(
            recentlyUpdatedSourceKeys.filter { !allowedSourceIds.contains($0.sourceId) }
        )
        for key in removedRecentlyUpdatedKeys {
            recentlyUpdatedClearTasksBySourceId[key]?.cancel()
        }
        recentlyUpdatedSourceKeys = Set(
            recentlyUpdatedSourceKeys.filter { allowedSourceIds.contains($0.sourceId) }
        )
        recentlyUpdatedClearTasksBySourceId = recentlyUpdatedClearTasksBySourceId.filter { allowedSourceIds.contains($0.key.sourceId) }
        updateStatusesBySourceId = updateStatusesBySourceId.filter { allowedSourceIds.contains($0.key) }
        renamedSourceDisplayNameOverridesBySourceId = renamedSourceDisplayNameOverridesBySourceId.filter { allowedSourceIds.contains($0.key) }
        renamedSourceOriginalDisplayNameOverridesBySourceId = renamedSourceOriginalDisplayNameOverridesBySourceId.filter { allowedSourceIds.contains($0.key) }
    }

    private func removeStateForSource(_ sourceId: String) {
        invalidateInspectState(for: sourceId)
        updateStatusesBySourceId.removeValue(forKey: sourceId)
        renamedSourceDisplayNameOverridesBySourceId.removeValue(forKey: sourceId)
        renamedSourceOriginalDisplayNameOverridesBySourceId.removeValue(forKey: sourceId)
    }

    private func resolveSourceId(_ sourceId: String?) -> String? {
        let resolved = (sourceId)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let resolved, !resolved.isEmpty else {
            return nil
        }
        return resolved
    }

    private func scopedSourceKey(sourceId: String, scope: ProjectScopeSelection? = nil) -> ScopedSourceKey? {
        guard let sourceId = resolveSourceId(sourceId) else {
            return nil
        }
        return ScopedSourceKey(scope: scope ?? .global, sourceId: sourceId)
    }

    private func normalizedTargets(_ values: [String]) -> [String] {
        AgentDisplayCatalog.orderedTargetIds(in: values, customAgents: delegate?.customAgentsForSourceManagement() ?? [])
    }

    private func uniqueSorted(_ values: [String]) -> [String] {
        Array(Set(values)).sorted()
    }

    private func normalizedUniqueValues(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var normalized: [String] = []

        for value in values {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else {
                continue
            }
            seen.insert(trimmed)
            normalized.append(trimmed)
        }

        return normalized
    }

    private func parseStringArrayMap(_ value: Any?) -> [String: [String]]? {
        guard let rawMap = value as? [String: Any], !rawMap.isEmpty else {
            return nil
        }
        var result: [String: [String]] = [:]
        for (key, rawTargets) in rawMap {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty, let targets = rawTargets as? [String] else {
                continue
            }
            result[trimmedKey] = normalizedTargets(targets)
        }
        return result.isEmpty ? nil : result
    }

    private func parseBootstrapData(_ value: Any?) {
        parseWorkspaceState(value)
        guard let data = value as? [String: Any] else { return }
        delegate?.applyProjectScopeState(data)
    }

    private func parseWorkspaceState(_ value: Any?) {
        guard let data = value as? [String: Any] else { return }

        var globalConfigurations: [String: GroupConfiguration.Configuration] = [:]
        var projectConfigurations: [String: [String: GroupConfiguration.Configuration]] = [:]

        delegate?.applyCachedGroupCardEnrichment(data)
        applyPinnedSourceIds(data)
        if let availableTargets = data["availableTargets"] as? [String] {
            detectedTargets = Set(availableTargets)
        }
        applySummaries(parseSummariesPayload(data))
        if let agentDisplayOrder = data["agentDisplayOrder"] as? [String] {
            delegate?.applyAgentDisplayOrder(agentDisplayOrder)
        }
        if data.keys.contains("externalCandidates") {
            externalCandidates = parseExternalCandidates(data["externalCandidates"])
        }

        if let initialDrafts = data["initialDrafts"] as? [String: Any] {
            for (sourceId, rawDraft) in initialDrafts {
                guard let draftObject = rawDraft as? [String: Any] else { continue }
                let selectedLeafIds = uniqueSorted(draftObject["selectedLeafIds"] as? [String] ?? [])
                let enabledTargets = normalizedTargets(draftObject["enabledTargets"] as? [String] ?? [])
                let enabledTargetsByLeafId = parseStringArrayMap(draftObject["enabledTargetsByLeafId"])
                globalConfigurations[sourceId] = GroupConfiguration.Configuration(
                    selectedLeafIds: selectedLeafIds,
                    enabledTargets: enabledTargets,
                    enabledTargetsByLeafId: enabledTargetsByLeafId
                )
            }
        }

        if let projectDrafts = data["projectDrafts"] as? [String: Any] {
            for (projectId, rawSourceDrafts) in projectDrafts {
                guard let sourceDrafts = rawSourceDrafts as? [String: Any] else { continue }
                for (sourceId, rawDraft) in sourceDrafts {
                    guard let draftObject = rawDraft as? [String: Any] else { continue }
                    let selectedLeafIds = uniqueSorted(draftObject["selectedLeafIds"] as? [String] ?? [])
                    let enabledTargets = normalizedTargets(draftObject["enabledTargets"] as? [String] ?? [])
                    let enabledTargetsByLeafId = parseStringArrayMap(draftObject["enabledTargetsByLeafId"])
                    projectConfigurations[projectId, default: [:]][sourceId] = GroupConfiguration.Configuration(
                        selectedLeafIds: selectedLeafIds,
                        enabledTargets: enabledTargets,
                        enabledTargetsByLeafId: enabledTargetsByLeafId,
                        expectedUpdatedAt: draftObject["expectedUpdatedAt"] as? String
                    )
                }
            }
        }

        delegate?.applyGroupConfigurationState(global: globalConfigurations, projects: projectConfigurations)
    }

    func observeExternalCandidate(_ candidate: ExternalSkillCandidate) async {
        do {
            let response = try await bridgeClient.adoptExternalSource(paths: [candidate.path], displayName: candidate.displayName)
            guard response.ok else { return }
        } catch {
            return
        }
        _ = DesktopWorkspaceMemoryStore.makeShared().saveExternalCandidateDisposition(
            ExternalCandidateDisposition(
                candidateId: candidate.candidateId,
                realPath: candidate.path,
                contentHash: candidate.contentHash,
                disposition: "observing",
                updatedAt: ISO8601DateFormatter().string(from: Date())
            )
        )
        externalCandidates.removeAll { $0.candidateId == candidate.candidateId }
    }

    func ignoreExternalCandidate(_ candidate: ExternalSkillCandidate) {
        _ = DesktopWorkspaceMemoryStore.makeShared().saveExternalCandidateDisposition(
            ExternalCandidateDisposition(
                candidateId: candidate.candidateId,
                realPath: candidate.path,
                contentHash: candidate.contentHash,
                disposition: "ignored",
                updatedAt: ISO8601DateFormatter().string(from: Date())
            )
        )
        externalCandidates.removeAll { $0.candidateId == candidate.candidateId }
    }

    func migrateExternalCandidate(_ candidate: ExternalSkillCandidate) async throws {
        let response = try await bridgeClient.migrateExternalSkill(
            candidateId: candidate.candidateId,
            targetIds: candidate.suggestedTargetIds,
            expectedContentHash: candidate.contentHash
        )
        guard response.ok else { throw BridgeClientError.commandFailed(response.errors.first?.message ?? "Migration failed.", response: response) }
        externalCandidates.removeAll { $0.candidateId == candidate.candidateId }
    }

    func applyScannedExternalCandidates(_ value: Any?) {
        guard let data = value as? [String: Any],
              data.keys.contains("candidates") else {
            return
        }
        externalCandidates = parseExternalCandidates(data["candidates"])
    }

    private func parseExternalCandidates(_ value: Any?) -> [ExternalSkillCandidate] {
        guard let entries = value as? [[String: Any]] else { return [] }
        let dispositions = DesktopWorkspaceMemoryStore.makeShared().externalCandidateDispositions
        return entries.compactMap { entry in
            guard let candidateId = entry["candidateId"] as? String,
                  let path = entry["path"] as? String,
                  let displayName = entry["displayName"] as? String,
                  let title = entry["title"] as? String,
                  let description = entry["description"] as? String,
                  let contentHash = entry["contentHash"] as? String else { return nil }
            let observedTargets = (entry["observedTargets"] as? [[String: Any]] ?? []).compactMap { $0["target"] as? String }
            let sharedRoots = (entry["sharedRoots"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
            let candidate = ExternalSkillCandidate(
                candidateId: candidateId,
                path: path,
                displayName: displayName,
                title: title,
                description: description,
                contentHash: contentHash,
                observedTargets: Array(Set(observedTargets)).sorted(),
                sharedRoots: Array(Set(sharedRoots)).sorted(),
                suggestedTargetIds: (entry["suggestedTargetIds"] as? [String] ?? []).sorted()
            )
            if let disposition = dispositions[candidateId],
               disposition.realPath == candidate.path,
               disposition.contentHash == candidate.contentHash {
                return nil
            }
            return candidate
        }
    }

    private func applyList(_ response: BridgeResponse) {
        if let data = response.data?.value as? [String: Any] {
            detectedTargets.removeAll()
            parseWorkspaceState(data)
            delegate?.applyProjectScopeState(data)
            return
        }
        applyListState(response)
    }

    private func applyUpdateList(_ response: BridgeResponse) {
        applyList(response)
    }

    private func applyListState(_ response: BridgeResponse) {
        let summaries = parseSummariesPayload(response.data?.value)
        if let data = response.data?.value as? [String: Any] {
            delegate?.applyCachedGroupCardEnrichment(data)
            if let availableTargets = data["availableTargets"] as? [String] {
                detectedTargets = Set(availableTargets)
                for summary in summaries {
                    detectedTargets.formUnion(summary.enabledTargets)
                }
            }
        }
        applyPinnedSourceIds(response.data?.value)
        applySummaries(summaries)
    }

    private func applyPinnedSourceIds(_ value: Any?) {
        guard
            let data = value as? [String: Any],
            let pinnedSourceIds = data["pinnedSourceIds"] as? [String]
        else {
            return
        }

        delegate?.updatePinnedSourceIds(normalizedPinnedSourceIds(pinnedSourceIds))
    }

    private func applySummaries(_ summaries: [WorkflowSummary]) {
        pruneStateMaps(allowedSourceIds: Set(summaries.map(\.sourceId)))
        summariesById = Dictionary(summaries.map { ($0.sourceId, $0) }, uniquingKeysWith: { first, _ in first })
        allSummaries = summaries
        for summary in summaries {
            detectedTargets.formUnion(summary.enabledTargets)
        }
        delegate?.applyGroupConfigurationSummaries(summaries)
        delegate?.updateSourceIds(summaries.map(\.sourceId))

        if let first = summaries.first, delegate?.selectedSourceId == nil || !(summaries.map(\.sourceId).contains(delegate?.selectedSourceId ?? "")) {
            delegate?.selectSource(first.sourceId)
        }
    }

    private func fetchListResponse() async throws -> BridgeResponse {
        if let existingTask = listRequestTask {
            return try await existingTask.value
        }

        listRequestToken &+= 1
        let token = listRequestToken
        let task = Task { try await queryFacade.list() }
        listRequestTask = task
        activeListRequestToken = token

        do {
            let response = try await task.value
            if activeListRequestToken == token {
                listRequestTask = nil
                activeListRequestToken = nil
            }
            return response
        } catch {
            if activeListRequestToken == token {
                listRequestTask = nil
                activeListRequestToken = nil
            }
            throw error
        }
    }
    private func fetchDoctorResponse() async throws -> BridgeResponse {
        if let existingTask = doctorRequestTask { return try await existingTask.value }
        doctorRequestToken &+= 1
        let token = doctorRequestToken
        let task = Task { try await bridgeClient.doctor() }
        doctorRequestTask = task
        activeDoctorRequestToken = token
        defer {
            if activeDoctorRequestToken == token {
                doctorRequestTask = nil
                activeDoctorRequestToken = nil
            }
        }
        return try await task.value
    }

    private func fetchInspectResponse(
        sourceId: String,
        scope: ProjectScopeSelection,
        intent: InspectIntent
    ) async throws -> InspectOutcome {
        let key = ScopedSourceKey(scope: scope, sourceId: sourceId)
        if intent == .navigation,
           let existingTask = inspectRequestTasksBySourceId[key],
           let token = inspectRequestTokensBySourceId[key] {
            return try await inspectOutcome(for: existingTask, key: key, token: token)
        }

        inspectRequestTokenSeed &+= 1
        let token = inspectRequestTokenSeed
        let task = Task { try await queryFacade.inspect(sourceId: sourceId, scope: key.scope) }
        inspectRequestTasksBySourceId[key] = task
        inspectRequestTokensBySourceId[key] = token

        return try await inspectOutcome(for: task, key: key, token: token)
    }

    private func inspectOutcome(
        for task: Task<BridgeResponse, Error>,
        key: ScopedSourceKey,
        token: UInt64
    ) async throws -> InspectOutcome {
        do {
            let response = try await task.value
            guard inspectRequestTokensBySourceId[key] == token else {
                return .superseded
            }
            inspectRequestTasksBySourceId.removeValue(forKey: key)
            inspectRequestTokensBySourceId.removeValue(forKey: key)
            return .current(response)
        } catch {
            guard inspectRequestTokensBySourceId[key] == token else {
                return .superseded
            }
            inspectRequestTasksBySourceId.removeValue(forKey: key)
            inspectRequestTokensBySourceId.removeValue(forKey: key)
            throw error
        }
    }

    private func registerRecentlyUpdatedSources(from value: Any?) {
        guard
            let payload = value as? [String: Any],
            let items = payload["updated"] as? [[String: Any]]
        else {
            return
        }

        for item in items {
            guard
                let sourceId = (item["sourceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !sourceId.isEmpty,
                item["changed"] as? Bool == true ||
                item["repaired"] as? Bool == true ||
                ((item["addedLeafIds"] as? [String])?.isEmpty == false) ||
                ((item["removedLeafIds"] as? [String])?.isEmpty == false) ||
                ((item["invalidatedLeafIds"] as? [String])?.isEmpty == false),
                let key = scopedSourceKey(sourceId: sourceId, scope: delegate?.currentProjectScopeForSourceManagement() ?? .global)
            else {
                continue
            }

            recentlyUpdatedSourceKeys.insert(key)
            scheduleRecentlyUpdatedIndicatorClear(for: key)
        }
    }

    private func scheduleRecentlyUpdatedIndicatorClear(for key: ScopedSourceKey) {
        recentlyUpdatedClearTasksBySourceId[key]?.cancel()
        let delay = recentlyUpdatedIndicatorDuration
        recentlyUpdatedClearTasksBySourceId[key] = Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            recentlyUpdatedSourceKeys.remove(key)
            recentlyUpdatedClearTasksBySourceId.removeValue(forKey: key)
        }
    }

    private func normalizedPinnedSourceIds(_ sourceIds: [String]) -> [String] {
        var seen = Set<String>()
        var normalized: [String] = []

        for sourceId in sourceIds {
            let trimmed = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else {
                continue
            }
            seen.insert(trimmed)
            normalized.append(trimmed)
        }

        return normalized
    }

    private func firstErrorLine(from error: Error) -> String {
        error.localizedDescription
            .split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? error.localizedDescription
    }

    private func parseSummariesPayload(_ value: Any?) -> [WorkflowSummary] {
        guard
            let data = value as? [String: Any],
            let summaries = data["summaries"] as? [[String: Any]]
        else {
            return []
        }

        return summaries.compactMap { summary in
            guard
                let source = summary["source"] as? [String: Any],
                let rawSourceId = source["id"] as? String
            else {
                return nil
            }
            let sourceId = rawSourceId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sourceId.isEmpty else {
                return nil
            }

            let kind = source["kind"] as? String ?? "unknown"
            let lock = summary["lock"] as? [String: Any]
            let rawOwnership = (source["ownership"] as? String) ?? (lock?["ownership"] as? String)
            let ownership = rawOwnership == "external" ? "external" : "managed"
            let rawSourceDisplayName = source["displayName"] as? String
            let rawSourceOriginalDisplayName = source["originalDisplayName"] as? String
            let parsedSourceDisplayName = displaySourceName(
                kind: kind,
                displayName: rawSourceDisplayName,
                originalDisplayName: rawSourceOriginalDisplayName,
                fallback: sourceId
            )
            clearRenameDisplayNameOverrideIfConfirmed(sourceId: sourceId, displayName: rawSourceDisplayName)
            clearRenameOriginalDisplayNameOverrideIfConfirmed(sourceId: sourceId, originalDisplayName: rawSourceOriginalDisplayName)
            let sourceDisplayName = renamedSourceDisplayNameOverridesBySourceId[sourceId] ?? parsedSourceDisplayName
            let sourceOriginalDisplayName = renamedSourceOriginalDisplayNameOverridesBySourceId[sourceId]
                ?? rawSourceOriginalDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? sourceDisplayName
            let sourceLocator = source["locator"] as? String ?? ""
            let sourceCanonicalRepo = [
                source["canonicalRepo"] as? String,
                source["originLocator"] as? String,
                source["locator"] as? String,
            ].compactMap { ImportRepositoryIdentity.normalizedGitHubRepo($0) }.first
            let selectionMode = (source["selectionMode"] as? String)
                .flatMap(WorkflowSummary.SelectionMode.init(rawValue:))

            let updatedAt = lock?["updatedAt"] as? String ?? "-"

            let leafs: [LeafSummary] = (summary["leafs"] as? [[String: Any]] ?? []).compactMap { leaf in
                guard let leafId = leaf["id"] as? String else {
                    return nil
                }
                return LeafSummary(
                    id: leafId,
                    sourceId: (leaf["sourceId"] as? String)?.nonEmpty,
                    linkName: leaf["linkName"] as? String ?? leafId,
                    name: leaf["name"] as? String ?? leafId,
                    description: leaf["description"] as? String ?? "",
                    sourceTitle: [
                        (leaf["sourceTitle"] as? String)?.nonEmpty,
                        (leaf["sourceLabel"] as? String)?.nonEmpty,
                        (leaf["sourceName"] as? String)?.nonEmpty,
                        (leaf["sourceDisplayName"] as? String)?.nonEmpty,
                    ].compactMap { $0 }.first,
                    author: (leaf["author"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
                    metadataWarnings: leaf["metadataWarnings"] as? [String] ?? []
                )
            }

            let bindings = summary["bindings"] as? [String: Any] ?? [:]
            let selectedLeafIds = uniqueSorted(bindings["selectedLeafIds"] as? [String] ?? [])
            let targets = bindings["targets"] as? [String: Any] ?? [:]

            var enabledTargets: [String] = []
            var targetLeafIdsByTarget: [String: [String]] = [:]
            var targetSelectionStateByTarget: [String: String] = [:]

            for (targetId, rawBinding) in targets {
                guard let binding = rawBinding as? [String: Any] else { continue }
                let leafIds = uniqueSorted(binding["leafIds"] as? [String] ?? [])
                targetLeafIdsByTarget[targetId] = leafIds
                let enabled = (binding["enabled"] as? Bool) == true
                if enabled {
                    enabledTargets.append(targetId)
                }
                if let selectionState = binding["selectionState"] as? String {
                    targetSelectionStateByTarget[targetId] = selectionState
                } else {
                    targetSelectionStateByTarget[targetId] = enabled ? "all" : "none"
                }
            }

            let enabledTargetsByLeafId = parseStringArrayMap(bindings["enabledTargetsByLeafId"])

            let virtualGroupMeta = BridgePayloadDecoder.virtualGroupMeta(from: summary["virtualGroupMeta"])
            let movedOutGroups = BridgePayloadDecoder.movedOutGroups(from: summary["movedOutGroups"])
            let movedOutLeafCount = (summary["movedOutLeafCount"] as? Int)
                ?? movedOutGroups.reduce(0) { $0 + $1.count }
            let legacyFrozenCollection = (summary["legacyFrozenCollection"] as? Bool)
                ?? (kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "collection")

            let issueCounts = summary["issueCounts"] as? [String: Int] ?? [:]
            let warningCount = issueCounts["warning"] ?? 0
            let errorCount = issueCounts["error"] ?? 0

            return WorkflowSummary(
                sourceId: sourceId,
                sourceKind: kind,
                ownership: ownership,
                sourceDisplayName: sourceDisplayName,
                sourceOriginalDisplayName: sourceOriginalDisplayName,
                sourceLocator: sourceLocator,
                sourceCanonicalRepo: sourceCanonicalRepo,
                selectionMode: selectionMode,
                leafs: leafs,
                selectedLeafIds: selectedLeafIds,
                enabledTargets: normalizedTargets(enabledTargets),
                targetLeafIdsByTarget: targetLeafIdsByTarget,
                targetSelectionStateByTarget: targetSelectionStateByTarget,
                enabledTargetsByLeafId: enabledTargetsByLeafId,
                virtualGroupMeta: virtualGroupMeta,
                movedOutLeafCount: movedOutLeafCount,
                movedOutGroups: movedOutGroups,
                legacyFrozenCollection: legacyFrozenCollection,
                health: summary["health"] as? String ?? "UNKNOWN",
                warningCount: warningCount,
                errorCount: errorCount,
                updatedAt: updatedAt,
                sourceMetadata: BridgePayloadDecoder.sourceSummary(from: source, lock: lock)
            )
        }
    }

    private func parseSummaryPayload(_ summary: [String: Any]) -> WorkflowSummary? {
        parseSummariesPayload(["summaries": [summary]]).first
    }

    private func displaySourceName(kind: String, displayName: String?, originalDisplayName: String?, fallback: String) -> String {
        let normalizedKind = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedDisplayName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOriginalDisplayName = originalDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalizedKind == "collection",
           trimmedDisplayName?.lowercased().hasPrefix("collection:") == true,
           let original = trimmedOriginalDisplayName,
           !original.isEmpty,
           !original.lowercased().hasPrefix("collection:") {
            return original
        }
        return trimmedDisplayName?.nonEmpty ?? trimmedOriginalDisplayName?.nonEmpty ?? fallback
    }

    private func clearRenameDisplayNameOverrideIfConfirmed(sourceId: String, displayName: String?) {
        guard let override = renamedSourceDisplayNameOverridesBySourceId[sourceId],
              let displayName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !displayName.isEmpty,
              displayName == override else {
            return
        }
        renamedSourceDisplayNameOverridesBySourceId.removeValue(forKey: sourceId)
    }

    private func clearRenameOriginalDisplayNameOverrideIfConfirmed(sourceId: String, originalDisplayName: String?) {
        guard let override = renamedSourceOriginalDisplayNameOverridesBySourceId[sourceId],
              let originalDisplayName = originalDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !originalDisplayName.isEmpty,
              originalDisplayName == override else {
            return
        }
        renamedSourceOriginalDisplayNameOverridesBySourceId.removeValue(forKey: sourceId)
    }

    private func parseDoctorIssues(_ value: Any?) -> [DoctorIssueRow] {
        guard let data = value as? [String: Any], let issues = data["issues"] as? [[String: Any]] else { return [] }
        return issues.enumerated().map { index, issue in
            DoctorIssueRow(
                id: "\(issue["severity"] as? String ?? "info")-\(issue["code"] as? String ?? "UNKNOWN")-\(index)",
                severity: issue["severity"] as? String ?? "info",
                code: issue["code"] as? String ?? "UNKNOWN",
                message: issue["message"] as? String ?? "No message",
                sourceId: issue["sourceId"] as? String ?? "-",
                target: issue["target"] as? String ?? "-"
            )
        }
    }

}

@MainActor
protocol SourceManagementDelegate: AnyObject {
    func showToast(style: ToastStyle, text: PresentationText)
    func updatePinnedSourceIds(_ ids: [String])
    func updateSourceIds(_ ids: [String])
    func selectSource(_ sourceId: String)
    func applyWarningsFromApplyResponse(_ warnings: [BridgeIssue])
    func applyProjectScopeState(_ data: [String: Any])
    func applyCachedGroupCardEnrichment(_ data: [String: Any])
    func applyAgentDisplayOrder(_ ids: [String])
    func applyGroupConfigurationSummaries(_ summaries: [SourceManagement.WorkflowSummary])
    func applyGroupConfigurationState(
        global: [String: GroupConfiguration.Configuration],
        projects: [String: [String: GroupConfiguration.Configuration]]
    )
    func customAgentsForSourceManagement() -> [CustomAgentDefinition]
    func currentProjectScopeForSourceManagement() -> ProjectScopeSelection
    var selectedSourceId: String? { get }
}
