import Foundation
import Observation

private actor EnrichmentPrefetchLimiter {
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
final class MainViewModel: SourceManagementDelegate, ImportLogicDelegate {
    struct ProjectScopeStatusSummary: Equatable, Sendable {
        let gitStatus: String
        let gitKind: String
        let worktreeCount: Int
        let excludeStatus: String
        let overrideSupported: Bool
        let issueCount: Int
    }

    struct AgentEffectiveSkillItem: Identifiable, Equatable, Sendable {
        let id: String
        let groupTitle: String
        let skillTitle: String
        let estimatedTokens: Int?
    }

    struct AgentEffectiveSummary: Equatable, Sendable {
        let agentId: String
        let groupCount: Int
        let skillCount: Int
        let estimatedTokenCount: Int?
        let incompleteTokenEstimate: Bool
        let skills: [AgentEffectiveSkillItem]
    }

    struct AgentCopyPreview: Equatable, Sendable {
        let sourceGroupCount: Int
        let addedGroupCount: Int
        let keptGroupCount: Int
        let disabledGroupCount: Int
    }

    struct RouterTargetSummary: Equatable, Sendable {
        let target: String
        let mode: String
        let routedCount: Int
        let directCount: Int
        let usedTokens: Int
        let directEstimatedTokens: Int
        let budget: Int

        var savedTokens: Int {
            max(0, directEstimatedTokens - usedTokens)
        }
    }
    private struct ScopedSourceKey: Hashable {
        let scope: ProjectScopeSelection
        let sourceId: String
    }

    private enum DetailFreshness: Equatable {
        case absent
        case fresh
        case refreshRequired
    }

    private enum DetailProjectionError: LocalizedError {
        case invalidInspectPayload(String)

        var errorDescription: String? {
            switch self {
            case .invalidInspectPayload(let sourceId):
                return "Inspect returned an invalid payload for \(sourceId)"
            }
        }
    }

    private struct DetailProjection {
        var payload: [String: Any]?
        var freshness: DetailFreshness
    }

    enum Page: Equatable {
        case home
        case importPage
        case virtualGroupOrganizer(selectedGroupId: String? = nil)
        case usage
        case settings
        case detail(sourceId: String)
    }

    private let stateManager: AppStateManager
    private let sourceManagement: SourceManagement
    private let groupConfiguration: GroupConfiguration
    private let importLogic: ImportLogic
    private let settingsStore: DesktopSettingsStore
    private let workspaceMemoryStore: DesktopWorkspaceMemoryStore
    private var privateNotesByKey: [String: PrivateNote] {
        didSet { privateNotesRevision &+= 1 }
    }
    private var privateNotesRevision: UInt64 = 0
    @ObservationIgnored private lazy var detailLogic = DetailLogic()
    private let collectionLogic: CollectionLogic
    let bridgeClient: BridgeClient
    private let sourceMutationCommanding: any DesktopSourceMutationCommanding
    private let skillDocumentCommanding: any DesktopSkillDocumentCommanding
    private let projectCommanding: any DesktopProjectCommanding
    private let detailEnrichmentQuery: any DesktopDetailEnrichmentQuerying
    private let usageQuery: any DesktopUsageQuerying
    private let virtualGroupQuery: any DesktopVirtualGroupQuerying
    private let virtualGroupCommanding: any DesktopVirtualGroupCommanding
    private let syncCoordinator: ICloudSyncCoordinator?
    var onBootstrapPortableSync: (() async -> Void)?
    @ObservationIgnored var onSourcesImported: (([String]) -> Void)?

    var virtualGroupCatalog: VirtualGroupCatalogPayload = .empty
    var isLoadingVirtualGroupCatalog = false
    var isSavingVirtualGroup = false

    @ObservationIgnored weak var routeState: DesktopAppState?

    nonisolated private static var presentationLocale: Locale {
        let rawValue = UserDefaults.standard.string(forKey: DesktopLanguage.storageKey)
        if rawValue == nil, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return DesktopLanguage.en.locale
        }
        return DesktopLanguage(storageValue: rawValue ?? DesktopLanguage.system.rawValue).locale
    }

    @MainActor static var currentDateProvider: () -> Date = Date.init

    private static var targetOrder: [String] { AgentDisplayCatalog.defaultTargetOrder }
    private static var defaultRecentlyUpdatedIndicatorDuration: Duration { .seconds(2) }

    private let legacyPinnedSourceIdsKey = "desktop.pinnedSourceIds"
    private let pinnedSourceIdsMigrationKey = "desktop.pinnedSourceIds.migratedToRuntimePreferences"
    private var detectedTargets: Set<String> = []
    private var detailProjectionBySource: [ScopedSourceKey: DetailProjection] = [:] {
        didSet { detailProjectionRevision &+= 1 }
    }
    private var detailProjectionRevision: UInt64 = 0
    private struct DetailSnapshotCacheKey: Equatable {
        let sourceId: String
        let scope: ProjectScopeSelection
        let projectPath: String?
        let localeIdentifier: String
        let sourceRevision: UInt64
        let configRevision: UInt64
        let enrichmentRevision: UInt64
        let projectionRevision: UInt64
        let preparedRevision: UInt64
        let awaitingEnrichment: Bool
        let visibleTargetIds: [String]
        let customAgents: [CustomAgentDefinition]
    }
    @ObservationIgnored private var detailSnapshotCacheKey: DetailSnapshotCacheKey?
    @ObservationIgnored private var cachedDetailSnapshot: DetailViewModel.Snapshot?
    private var detailEnrichmentPayloadBySourceId: [String: [String: Any]] = [:] {
        didSet { detailEnrichmentRevision &+= 1 }
    }
    private var detailEnrichmentRevision: UInt64 = 0
    @ObservationIgnored private var parsedSourceSnapshotBySourceId: [String: SourceSnapshotData] = [:]
    private struct VisibleTargetsCacheKey: Equatable {
        let preferences: [AgentDisplayPreference]
        let customAgents: [CustomAgentDefinition]
        let detectedTargets: Set<String>
    }
    private struct GroupCardsCacheKey: Equatable {
        let query: String
        let scope: ProjectScopeSelection
        let localeIdentifier: String
        let sourceRevision: UInt64
        let configRevision: UInt64
        let enrichmentRevision: UInt64
        let privateNotesRevision: UInt64
        let pinnedSourceIds: [String]
        let visibleTargetIds: [String]
        let customAgents: [CustomAgentDefinition]
    }
    private struct SidebarOptionsCacheKey: Equatable {
        let cardsRevision: UInt64
        let visibleTargetIds: [String]
        let customAgents: [CustomAgentDefinition]
    }
    @ObservationIgnored private var visibleTargetsCacheKey: VisibleTargetsCacheKey?
    @ObservationIgnored private var cachedVisibleTargetIds: [String] = []
    @ObservationIgnored private var groupCardsCacheKey: GroupCardsCacheKey?
    @ObservationIgnored private var cachedGroupCards: [GroupCardModel] = []
    @ObservationIgnored private(set) var groupCardsCacheRevision: UInt64 = 0
    @ObservationIgnored private var cachedHomeAgentFilterKey: SidebarOptionsCacheKey?
    @ObservationIgnored private var cachedHomeAgentFilterOptions: [HomeAgentFilterOption] = []
    @ObservationIgnored private var cachedHomeStatusFilterRevision: UInt64?
    @ObservationIgnored private var cachedHomeStatusFilterOptions: [HomeSidebarFilterOption] = []
    @ObservationIgnored private var cachedHomeSourceTypeFilterRevision: UInt64?
    @ObservationIgnored private var cachedHomeSourceTypeFilterOptions: [HomeSidebarFilterOption] = []
    @ObservationIgnored private let enrichmentPrefetchLimiter = EnrichmentPrefetchLimiter(maxConcurrent: 2)
    @ObservationIgnored private var detailEnrichmentTasksBySourceId: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var detailEnrichmentTokensBySourceId: [String: UInt64] = [:]
    @ObservationIgnored private var detailEnrichmentTokenSeed: UInt64 = 0
    @ObservationIgnored private var refreshedDetailEnrichmentSourceIds: Set<String> = []
    @ObservationIgnored private var dirtyEnrichmentSourceIds: Set<String> = []
    @ObservationIgnored private var pendingEnrichmentPayloadsBySourceId: [String: [String: Any]] = [:]
    @ObservationIgnored private var pendingEnrichmentFlushTask: Task<Void, Never>?

    var sourceSetRevision: UInt64 {
        sourceManagement.mutationRevision
    }
    var usageSnapshot: UsageSnapshotViewData?
    var usageActivitySnapshot: UsageSnapshotViewData?
    var usageLoadState: LoadState = .idle
    var renamedSourceDisplayNameOverridesBySourceId: [String: String] = [:]
    var renamedSourceOriginalDisplayNameOverridesBySourceId: [String: String] = [:]
    private var projectScopeChangeToken: UInt64 = 0
    private var pendingProjectScopeSyncCount: Int = 0
    private var cachedSelectedProjectScope: ProjectScopeSelection = .global
    private var cachedRecentProjectScopes: [RecentProjectScopeItem] = []
    var projectScopeStatusByProjectId: [String: ProjectScopeStatusSummary] = [:]
    var syncingProjectScopeId: String?
    var agentEffectiveSummaryByKey: [String: AgentEffectiveSummary] = [:]
    var loadingAgentEffectiveKey: String?
    @ObservationIgnored private var agentEffectiveLoadTokensByKey: [String: UInt64] = [:]
    @ObservationIgnored private var agentEffectiveLoadTokenSeed: UInt64 = 0
    var isCopyingAgentConfiguration = false
    var routerSummariesByTarget: [String: RouterTargetSummary] = [:]
    var isLoadingRouterSummary = false

    var externalSkillCandidates: [SourceManagement.ExternalSkillCandidate] {
        sourceManagement.externalCandidates
    }

    func observeExternalCandidate(_ candidate: SourceManagement.ExternalSkillCandidate) async {
        await sourceManagement.observeExternalCandidate(candidate)
        _ = try? await sourceManagement.refreshList()
        notifyLocalAuthorityChangedIfSyncEnabled()
        showToast(style: .success, text: localizedText("home.external_takeover.observe_success", candidate.title))
    }

    func observeLocalPaths(_ paths: [String], displayName: String? = nil) async -> Bool {
        let normalized = Array(NSOrderedSet(array: paths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })) as? [String] ?? []
        guard !normalized.isEmpty else { return false }
        do {
            let response = try await sourceMutationCommanding.adoptExternalSource(paths: normalized, displayName: displayName)
            guard response.ok else {
                showBridgeCommandFailure(response)
                return false
            }
            _ = try? await sourceManagement.refreshList()
            externalStateWatcher?.recordCurrentFingerprint()
            notifyLocalAuthorityChangedIfSyncEnabled()
            showToast(style: .success, text: localizedText("home.external_takeover.observe_success", displayName ?? normalized[0]))
            return true
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.import.failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return false
        }
    }

    @discardableResult
    func absorbLocalScanSkill(
        groupId: String,
        candidateId: String,
        expectedContentHash: String,
        targetIds: [String],
        commitStrategy: String? = nil,
        autoTag: String? = nil,
        matchedSourceId: String? = nil,
        matchKind: String? = nil,
        sourcePath: String? = nil,
        silentToast: Bool = false
    ) async -> Bool {
        do {
            let beforeSourceIds = Set(sourceIds)
            let response = try await sourceMutationCommanding.absorbLocalScanSkill(
                candidateId: candidateId,
                expectedContentHash: expectedContentHash,
                targetIds: targetIds,
                commitStrategy: commitStrategy,
                autoTag: autoTag,
                matchedSourceId: matchedSourceId,
                matchKind: matchKind,
                sourcePath: sourcePath
            )
            guard response.ok else {
                showBridgeCommandFailure(response)
                return false
            }
            let isCleanupOnly = commitStrategy == "cleanup-only"
            if isCleanupOnly {
                localImportGroups.removeAll { $0.id == groupId }
            } else {
                importLogic.markLocalImportGroupInstalled(groupId)
            }
            await synchronizeAfterMutation(response, inspectSourceId: nil)
            applyWarningsFromApplyResponse(response.warnings)
            externalStateWatcher?.recordCurrentFingerprint()
            if !silentToast {
                showToast(
                    style: .success,
                    text: localizedText(isCleanupOnly ? "toast.import.cleanup_success" : "toast.import.success")
                )
            }
            let newlyImportedSourceIds = sourceIds.filter { !beforeSourceIds.contains($0) }
            if !newlyImportedSourceIds.isEmpty {
                onSourcesImported?(newlyImportedSourceIds)
            }
            return true
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.import.failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return false
        }
    }

    enum ResolveLocalScanGroupOutcome: Equatable {
        case succeeded(resolvedCount: Int, hasRemainingGroup: Bool, convertedGitSourceId: String?)
        case failed(code: String?, message: String)
    }

    @discardableResult
    func resolveLocalScanGroup(
        _ request: ResolveLocalScanGroupRequest,
        silentToast: Bool = false
    ) async -> ResolveLocalScanGroupOutcome {
        do {
            let beforeSourceIds = Set(sourceIds)
            let response = try await sourceMutationCommanding.resolveLocalScanGroup(request)
            guard response.ok else {
                let firstError = response.errors.first
                if !silentToast {
                    showBridgeCommandFailure(response)
                }
                return .failed(
                    code: firstError?.code,
                    message: firstError?.message ?? "Unknown error"
                )
            }
            let data = response.data?.value as? [String: Any] ?? [:]
            let remainingPayload = data["remainingGroup"] as? [String: Any]
            let scanRevision = (data["scanRevision"] as? String)?.nonEmpty
            let postScanVerified = (data["postScanVerified"] as? Bool) ?? (scanRevision != nil)
            let resolvedIds = data["resolvedOccurrenceIds"] as? [String] ?? []
            let convertedGitSourceId = (data["convertedGitSourceId"] as? String)?.nonEmpty

            var hasRemainingGroup = remainingPayload != nil
            if postScanVerified && scanRevision != nil {
                importLogic.applyLocalScanGroupResolution(
                    groupId: request.groupId,
                    remainingGroupPayload: remainingPayload,
                    scanRevision: scanRevision
                )
            }

            if request.action != "ignore" {
                await synchronizeAfterMutation(response, inspectSourceId: nil)
                applyWarningsFromApplyResponse(response.warnings)
                externalStateWatcher?.recordCurrentFingerprint()
                let newlyImportedSourceIds = sourceIds.filter { !beforeSourceIds.contains($0) }
                if !newlyImportedSourceIds.isEmpty {
                    onSourcesImported?(newlyImportedSourceIds)
                }
            }
            if !postScanVerified || scanRevision == nil {
                await loadLocalImportGroups(path: nil, force: true, silent: true)
                if case .failed(let message) = importLogic.localImportScanPhase {
                    return .failed(
                        code: "POST_COMMIT_RESCAN_FAILED",
                        message: message.resolve(locale: .current)
                    )
                }
                hasRemainingGroup = importLogic.localImportGroups.contains { $0.id == request.groupId }
            }

            if !silentToast {
                let toastKey: String = {
                    switch request.action {
                    case "cleanup": return "toast.import.cleanup_success"
                    case "ignore": return "home.external_takeover.ignore_success"
                    default: return "toast.import.success"
                    }
                }()
                if request.action == "ignore" {
                    showToast(style: .neutral, text: localizedText(toastKey, request.displayName ?? request.groupId))
                } else {
                    showToast(style: .success, text: localizedText(toastKey))
                }
            }

            return .succeeded(
                resolvedCount: resolvedIds.count,
                hasRemainingGroup: hasRemainingGroup,
                convertedGitSourceId: convertedGitSourceId
            )
        } catch {
            let message = firstErrorLine(from: error)
            if !silentToast {
                showOperationFailureToast(
                    fallbackKey: "toast.import.failed",
                    fallbackArgument: message,
                    error: error
                )
            }
            return .failed(code: nil, message: message)
        }
    }

    func ignoreExternalCandidate(_ candidate: SourceManagement.ExternalSkillCandidate) {
        sourceManagement.ignoreExternalCandidate(candidate)
        showToast(style: .neutral, text: localizedText("home.external_takeover.ignore_success", candidate.title))
    }

    func migrateExternalCandidate(_ candidate: SourceManagement.ExternalSkillCandidate) async {
        do {
            try await sourceManagement.migrateExternalCandidate(candidate)
            _ = try? await sourceManagement.refreshList()
            notifyLocalAuthorityChangedIfSyncEnabled()
            showToast(style: .success, text: localizedText("home.external_takeover.take_over_success", candidate.title))
        } catch {
            showOperationFailureToast(
                fallbackKey: "home.external_takeover.take_over_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
        }
    }

    private let groupOperations = GroupOperationCoordinator()
    @ObservationIgnored private let externalStateWatcher: AuthorityStateWatcher?
    @ObservationIgnored private var isSyncingExternalState = false
    @ObservationIgnored private var skillUpdateAutomationTask: Task<Void, Never>?
    var onProtectedOperationStateChanged: (() -> Void)?
    /// Published mirrors of the coordinator (single writer: GroupOperationCoordinator).
    private(set) var updateOperationPhases: [String: GroupOperationQueue.Phase] = [:]
    private(set) var importOperationPhases: [String: GroupOperationQueue.Phase] = [:]

    var isUpdatingAnyGroup: Bool {
        !updatingSourceIds.isEmpty || !groupOperations.updatingSourceIds.isEmpty
    }

    var hasActiveProtectedOperation: Bool {
        groupOperations.activeProtectedOperation != nil || groupConfiguration.hasRunningSave
    }

    func shutdownProtectedOperationsForTermination() {
        groupConfiguration.discardQueuedEditsForTermination()
        groupOperations.shutdownForTermination()
    }

    func resumeProtectedOperationsAfterRecovery() {
        groupOperations.resumeAfterRecovery()
    }

    var loadState: LoadState { stateManager.loadState }
    var selectedSection: Section { stateManager.selectedSection }
    var sourceIds: [String] {
        get { stateManager.sourceIds }
        set { stateManager.sourceIds = newValue }
    }
    var selectedSourceId: String? {
        get { stateManager.selectedSourceId }
        set { stateManager.selectedSourceId = newValue }
    }
    var searchQuery: String {
        get { stateManager.searchQuery }
        set { stateManager.searchQuery = newValue }
    }
    var importSubmittedQuery: String {
        get { importLogic.importSubmittedQuery }
        set { importLogic.importSubmittedQuery = newValue }
    }

    var importScope: ProjectScopeSelection { currentProjectScope() }
    var importSearchPhase: ImportLoadPhase {
        get { importLogic.importSearchPhase }
        set { importLogic.importSearchPhase = newValue }
    }
    var importPageMode: ImportPageMode {
        get { importLogic.importPageMode }
        set { importLogic.importPageMode = newValue }
    }
    var recommendedImportGroups: [ImportGroupItem] {
        get { importLogic.recommendedImportGroups }
        set { importLogic.recommendedImportGroups = newValue }
    }
    var localImportGroups: [ImportGroupItem] {
        get { importLogic.localImportGroups }
        set { importLogic.localImportGroups = newValue }
    }
    var localImportScanPhase: ImportLoadPhase { importLogic.localImportScanPhase }
    var latestLocalScanRevision: String? { importLogic.latestLocalScanRevision }
    var localFolderPreviewItem: ImportGroupItem? { importLogic.localFolderPreviewItem }
    var localFolderPreviewPhase: ImportLoadPhase { importLogic.localFolderPreviewPhase }
    var searchImportGroups: [ImportGroupItem] {
        get { importLogic.searchImportGroups }
        set { importLogic.searchImportGroups = newValue }
    }
    var importingImportGroupId: String? {
        get { groupOperations.importingImportGroupId }
        set { groupOperations.testing_seedImportRunning(newValue) }
    }
    var healthStatus: HealthStatus { stateManager.healthStatus }
    var latestWarnings: [BridgeIssue] {
        get { stateManager.latestWarnings }
        set { stateManager.setLatestWarnings(newValue) }
    }
    var latestWarningPresentations: [DesktopWarningPresentation] { stateManager.latestWarningPresentations }
    var inspectorVisible: Bool { stateManager.inspectorVisible }
    var compactSidebarVisible: Bool { stateManager.compactSidebarVisible }
    var isRefreshing: Bool { stateManager.isRefreshing }
    var updatingSourceIds: Set<String> { stateManager.updatingSourceIds }
    var toast: ToastState? {
        get { stateManager.toast }
        set { stateManager.toast = newValue }
    }
    var pendingDetailRename: PendingDetailRename? {
        get { stateManager.pendingDetailRename }
        set { stateManager.pendingDetailRename = newValue }
    }
    var doctorIssues: [DoctorIssueRow] { stateManager.doctorIssues }
    var lastDoctorError: String? { stateManager.lastDoctorError }
    var deploymentFilterTarget: String { stateManager.deploymentFilterTarget }
    var deploymentFilterKind: String { stateManager.deploymentFilterKind }
    var pinnedSourceIds: [String] { stateManager.pinnedSourceIds }
    var localGitAssociationGroups: [LocalGitAssociationGroup] = []
    var convertingLocalGitAssociationId: String?
    var isLocalGitAssociationBannerDismissed = false
    @ObservationIgnored var detailWarmupDelay: Duration {
        get { detailLogic.detailWarmupDelay }
        set { detailLogic.detailWarmupDelay = newValue }
    }
    @ObservationIgnored var recentlyUpdatedIndicatorDuration: Duration {
        get { sourceManagement.recentlyUpdatedIndicatorDuration }
        set { sourceManagement.recentlyUpdatedIndicatorDuration = newValue }
    }

    init(
        bridgeClient: BridgeClient,
        queryFacade: (any DesktopQueryTransporting)? = nil,
        commandFacade: (any DesktopCommandTransporting)? = nil,
        mutationCoordinator: DesktopMutationCoordinator? = nil,
        settingsStore: DesktopSettingsStore = DesktopSettingsStore(),
        recommendationsProvider: @escaping () -> [ImportRecommendationEntry] = { ImportRecommendationLoader.load() },
        externalStateWatcher: AuthorityStateWatcher? = nil,
        syncCoordinator: ICloudSyncCoordinator? = nil
    ) {
        let resolvedQueryFacade = queryFacade ?? bridgeClient
        let resolvedCommandFacade = commandFacade ?? bridgeClient
        let resolvedProjectCommanding: any DesktopProjectCommanding = resolvedCommandFacade
        let resolvedMutationCoordinator = mutationCoordinator ?? DesktopMutationCoordinator(commandFacade: resolvedCommandFacade)

        self.externalStateWatcher = externalStateWatcher
        self.syncCoordinator = syncCoordinator

        self.stateManager = AppStateManager()
        self.bridgeClient = bridgeClient
        self.sourceMutationCommanding = resolvedCommandFacade
        self.skillDocumentCommanding = resolvedCommandFacade
        self.projectCommanding = resolvedProjectCommanding
        self.detailEnrichmentQuery = resolvedQueryFacade
        self.usageQuery = resolvedQueryFacade
        self.virtualGroupQuery = resolvedQueryFacade
        self.virtualGroupCommanding = resolvedCommandFacade
        self.settingsStore = settingsStore
        let workspaceMemoryStore = DesktopWorkspaceMemoryStore.makeShared()
        self.workspaceMemoryStore = workspaceMemoryStore
        self.privateNotesByKey = workspaceMemoryStore.privateNotes
        self.groupConfiguration = GroupConfiguration(commandFacade: resolvedMutationCoordinator)
        self.sourceManagement = SourceManagement(
            bridgeClient: bridgeClient,
            queryFacade: resolvedQueryFacade,
            mutationCoordinator: resolvedMutationCoordinator,
            delegate: nil
        )
        self.importLogic = ImportLogic(
            queryFacade: resolvedQueryFacade,
            commandFacade: resolvedCommandFacade,
            recommendationsProvider: recommendationsProvider,
            delegate: nil
        )
        self.collectionLogic = CollectionLogic(commandFacade: resolvedCommandFacade)

        groupConfiguration.availableTargetsProvider = { [weak self] in
            self?.selectableTargetIdsForConfiguration()
        }
        groupConfiguration.onWarnings = { [weak self] warnings in
            self?.applyWarningsFromApplyResponse(warnings)
        }
        groupConfiguration.onResponse = { [weak self] response in
            self?.onProtectedOperationStateChanged?()
            guard let data = response.data?.value as? [String: Any] else { return }
            self?.sourceManagement.applyUpdatedSummaryPayload(data["summary"])
            self?.applyProjectScopeState(data)
        }
        groupConfiguration.onFailure = { [weak self] error in
            self?.onProtectedOperationStateChanged?()
            guard let self else { return }
            if case BridgeClientError.commandFailed(_, let response) = error,
               let response {
                self.showBridgeCommandFailure(response)
            } else {
                self.showOperationFailureToast(
                    fallbackKey: "toast.save.failed",
                    fallbackArgument: self.firstErrorLine(from: error),
                    error: error
                )
            }
        }
        groupConfiguration.onSaved = { [weak self] _, _, _ in
            self?.onProtectedOperationStateChanged?()
            self?.notifyLocalAuthorityChangedIfSyncEnabled()
            self?.showToast(style: .neutral, text: .plain("Configuration saved"))
        }
        groupConfiguration.onStateChanged = { [weak self] in
            self?.onProtectedOperationStateChanged?()
        }
        sourceManagement.setDelegate(self)
        importLogic.setDelegate(self)

        collectionLogic.onRefreshList = { [weak self] in await self?.refreshList() }
        collectionLogic.onShowToast = { [weak self] style, message in self?.stateManager.showToast(style: style, message: message) }
        collectionLogic.onShowBridgeCommandFailure = { [weak self] response in self?.showBridgeCommandFailure(response) }
        collectionLogic.groupCardsProvider = { [weak self] in self?.groupCards ?? [] }

        groupOperations.bind(
            GroupOperationCoordinator.Hosts(
                isSourcePresent: { [weak self] sourceId in
                    guard let self else { return false }
                    return self.sourceIds.contains(sourceId) || self.sourceManagement.summary(for: sourceId) != nil
                },
                isImportInstalledLocally: { [weak self] groupId in
                    self?.importLogic.isImportGroupInstalledLocally(groupId) == true
                },
                prepareImport: { [weak self] groupId, request in
                    await self?.importLogic.prepareImportGroupIfNeeded(
                        groupId: groupId,
                        locator: request.locator,
                        localMode: request.localMode
                    )
                },
                performUpdate: { [weak self] sourceId in
                    await self?.performQueuedUpdate(sourceId: sourceId)
                },
                performBulkUpdate: { [weak self] sourceIds in
                    await self?.performQueuedBulkUpdate(sourceIds: sourceIds)
                },
                performImport: { [weak self] groupId, request in
                    guard let self else { return }
                    let beforeSourceIds = Set(self.sourceIds)
                    await self.importLogic.importImportGroup(
                        groupId: groupId,
                        locator: request.locator,
                        selectedSkills: request.selectedSkills,
                        skillSelectionMode: request.skillSelectionMode,
                        enabledTargets: request.enabledTargets,
                        acknowledgeSecurityWarnings: request.acknowledgeSecurityWarnings,
                        localMode: request.localMode
                    )
                    let newlyImportedSourceIds = self.sourceIds.filter { !beforeSourceIds.contains($0) }
                    if !newlyImportedSourceIds.isEmpty {
                        self.onSourcesImported?(newlyImportedSourceIds)
                    }
                },
                onAlreadyQueued: { [weak self] in
                    self?.showOperationAlreadyQueuedToast()
                },
                onSkippedMissing: { [weak self] in
                    self?.showToast(style: .neutral, text: self?.localizedText("toast.operation.skipped.missing_group") ?? .plain(""))
                },
                onImportAlreadyExists: { [weak self] in
                    self?.showImportAlreadyExistsToast()
                },
                onPhasesChange: { [weak self] updatePhases, importPhases in
                    guard let self else { return }
                    self.updateOperationPhases = updatePhases
                    self.importOperationPhases = importPhases
                    self.stateManager.setUpdatingSourceIds(Set(updatePhases.keys))
                    self.onProtectedOperationStateChanged?()
                }
            )
        )
    }

    func showToast(style: ToastStyle, text: PresentationText) {
        stateManager.showToast(style: style, text: text)
    }

    func showImportInProgressToast() {
        showToast(style: .neutral, text: localizedText("toast.import.in_progress"))
    }

    func showOperationAlreadyQueuedToast() {
        showToast(style: .neutral, text: localizedText("toast.operation.already_queued"))
    }

    func showImportAlreadyExistsToast() {
        showToast(style: .neutral, text: localizedText("toast.import.exists"))
    }

    func showImportLocalVariantRequiredToast() {
        showToast(style: .neutral, text: localizedText("toast.import.choose_local_variant"))
    }

    func showImportPreparationInProgressToast() {
        showToast(style: .neutral, text: localizedText("toast.import.preparing"))
    }

    func showImportSecurityScanFailedToast() {
        showToast(style: .error, text: localizedText("security.scan.unavailable"))
    }

    func showImportLocalSourceTargetLockedToast(targetId: String) {
        showToast(style: .neutral, text: localizedText("toast.import.local_source_target_locked", importTargetLabel(for: targetId)))
    }

    func presentToast(style: ToastStyle = .neutral, message: String) {
        stateManager.presentToast(style: style, message: message)
    }

    func dismissToast(id: ToastState.ID? = nil) {
        stateManager.dismissToast(id: id)
    }

    func updatePinnedSourceIds(_ ids: [String]) {
        stateManager.setPinnedSourceIds(ids)
    }

    func updateSourceIds(_ ids: [String]) {
        let allowedSourceIds = Set(ids)
        let ownedDetailSourceIds = Set(detailProjectionBySource.keys.map(\.sourceId))
            .union(detailEnrichmentPayloadBySourceId.keys)
            .union(detailEnrichmentTasksBySourceId.keys)
            .union(pendingEnrichmentPayloadsBySourceId.keys)
            .union(refreshedDetailEnrichmentSourceIds)
        let removedSourceIds = ownedDetailSourceIds.subtracting(allowedSourceIds)
        for sourceId in removedSourceIds {
            removeDetailState(for: sourceId)
        }
        stateManager.sourceIds = ids
        importLogic.updateAllSummaries(sourceManagement.summaries())
    }

    private func removeDetailState(for sourceId: String) {
        detailProjectionBySource = detailProjectionBySource.filter { $0.key.sourceId != sourceId }
        sourceManagement.invalidateInspectState(for: sourceId)
        invalidateDetailEnrichmentRequest(sourceId: sourceId)
        detailEnrichmentPayloadBySourceId.removeValue(forKey: sourceId)
        pendingEnrichmentPayloadsBySourceId.removeValue(forKey: sourceId)
        dirtyEnrichmentSourceIds.remove(sourceId)
        parsedSourceSnapshotBySourceId.removeValue(forKey: sourceId)
        detailEnrichmentTokensBySourceId.removeValue(forKey: sourceId)
        refreshedDetailEnrichmentSourceIds.remove(sourceId)
        detailLogic.invalidatePreparedDetailContent(for: sourceId)
    }

    func selectSource(_ sourceId: String) {
        flushPendingEnrichmentPayloadsIfNeeded()
        stateManager.selectSource(sourceId)
    }

    var availableGroups: [String] {
        sourceIds
    }

    var selectedGroupId: String? {
        selectedSourceId
    }

    var selectedGroupSourceIds: [String] {
        guard let groupId = selectedGroupId,
              let summary = sourceManagement.summary(for: groupId) else {
            return []
        }
        if summary.sourceKind == "clawhub" {
            return sourceManagement.summaries()
                .filter { $0.sourceKind == "clawhub" }
                .map(\.sourceId)
        }
        let leafSourceIds = summary.leafs.compactMap { $0.sourceId }
        return leafSourceIds.isEmpty ? [groupId] : Array(Set(leafSourceIds)).sorted()
    }

    func collectionMemberSourceIds(for sourceId: String) -> [String] {
        guard let summary = sourceManagement.summary(for: sourceId),
              Self.isCollectionSourceKind(summary.sourceKind) || Self.isVirtualGroupSourceKind(summary.sourceKind) else {
            return []
        }
        var memberSourceIds: [String] = []
        var seen = Set<String>()
        if let virtualSources = summary.virtualGroupMeta?.sources {
            for source in virtualSources {
                let trimmed = source.sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                    memberSourceIds.append(trimmed)
                }
            }
        }
        for leafSourceId in summary.leafs.compactMap(\.sourceId) {
            let trimmed = leafSourceId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else {
                continue
            }
            memberSourceIds.append(trimmed)
        }
        return memberSourceIds
    }

    var virtualGroupSummaries: [SourceManagement.WorkflowSummary] {
        sourceManagement.summaries().filter(\.isVirtualGroup)
    }

    var currentRoute: DesktopRoute {
        routeState?.view.currentRoute ?? .home
    }

    var recentlyUpdatedSourceIds: Set<String> {
        sourceManagement.recentlyUpdatedSourceIds(scope: currentProjectScope())
    }

    var selectedHomeAgentFilterId: String? {
        get { routeState?.view.selectedHomeAgentFilterId }
        set { routeState?.view.selectedHomeAgentFilterId = newValue }
    }

    var selectedHomeStatusFilterId: String {
        get { routeState?.view.selectedHomeStatusFilterId ?? "all" }
        set { routeState?.view.selectedHomeStatusFilterId = newValue }
    }

    var selectedHomeSourceTypeFilterId: String {
        get { routeState?.view.selectedHomeSourceTypeFilterId ?? "all" }
        set { routeState?.view.selectedHomeSourceTypeFilterId = newValue }
    }

    var isUpdatingCurrentGroup: Bool {
        guard let selectedSourceId else { return false }
        return isUpdatingSource(selectedSourceId)
    }

    var visibleTargets: [TargetOption] {
        let targetIds = visibleTargetIds()
        return targetIds.map { target in
            TargetOption(id: target, label: AgentDisplayCatalog.label(for: target, customAgents: routeState?.settings.customAgents ?? []))
        }
    }

    var importPageTargetIds: [String] {
        visibleTargetIds()
    }

    var importMutationRevision: UInt64 {
        importLogic.mutationRevision
    }

    func importTargetLabel(for targetId: String) -> String {
        AgentDisplayCatalog.label(for: targetId, customAgents: routeState?.settings.customAgents ?? [])
    }

    var homeAgentFilterOptions: [HomeAgentFilterOption] {
        homeAgentFilterOptions(from: groupCards)
    }

    func homeAgentFilterOptions(from cards: [GroupCardModel]) -> [HomeAgentFilterOption] {
        let visibleIds = visibleTargetIds()
        let customAgents = routeState?.settings.customAgents ?? []
        let isCachedSource = cards.count == cachedGroupCards.count
            && cards.first?.id == cachedGroupCards.first?.id
            && cards.last?.id == cachedGroupCards.last?.id
            && groupCardsCacheKey != nil
        if isCachedSource {
            let key = SidebarOptionsCacheKey(
                cardsRevision: groupCardsCacheRevision,
                visibleTargetIds: visibleIds,
                customAgents: customAgents
            )
            if cachedHomeAgentFilterKey == key {
                return cachedHomeAgentFilterOptions
            }
            let computed = computeHomeAgentFilterOptions(from: cards, visibleIds: visibleIds, customAgents: customAgents)
            cachedHomeAgentFilterKey = key
            cachedHomeAgentFilterOptions = computed
            return computed
        }
        return computeHomeAgentFilterOptions(from: cards, visibleIds: visibleIds, customAgents: customAgents)
    }

    private func computeHomeAgentFilterOptions(
        from cards: [GroupCardModel],
        visibleIds: [String],
        customAgents: [CustomAgentDefinition]
    ) -> [HomeAgentFilterOption] {
        var enabledGroupCountsByTargetId: [String: Int] = [:]
        enabledGroupCountsByTargetId.reserveCapacity(visibleIds.count)
        for card in cards {
            for target in card.targets where target.isEnabled {
                enabledGroupCountsByTargetId[target.id, default: 0] += 1
            }
        }
        return visibleIds.map { targetId in
            HomeAgentFilterOption(
                id: targetId,
                label: AgentDisplayCatalog.label(for: targetId, customAgents: customAgents),
                enabledGroupCount: enabledGroupCountsByTargetId[targetId] ?? 0
            )
        }
    }

    var homeStatusFilterOptions: [HomeSidebarFilterOption] {
        homeStatusFilterOptions(from: groupCards)
    }

    func homeStatusFilterOptions(from cards: [GroupCardModel]) -> [HomeSidebarFilterOption] {
        let isCachedSource = cards.count == cachedGroupCards.count
            && cards.first?.id == cachedGroupCards.first?.id
            && cards.last?.id == cachedGroupCards.last?.id
            && groupCardsCacheKey != nil
        if isCachedSource, cachedHomeStatusFilterRevision == groupCardsCacheRevision {
            return cachedHomeStatusFilterOptions
        }
        var pinnedCount = 0
        for card in cards where card.isPinned { pinnedCount += 1 }
        let options = [
            HomeSidebarFilterOption(id: "all", count: cards.count),
            HomeSidebarFilterOption(id: "pinned", count: pinnedCount),
        ]
        if isCachedSource {
            cachedHomeStatusFilterRevision = groupCardsCacheRevision
            cachedHomeStatusFilterOptions = options
        }
        return options
    }

    var homeSourceTypeFilterOptions: [HomeSidebarFilterOption] {
        homeSourceTypeFilterOptions(from: groupCards)
    }

    func homeSourceTypeFilterOptions(from cards: [GroupCardModel]) -> [HomeSidebarFilterOption] {
        let isCachedSource = cards.count == cachedGroupCards.count
            && cards.first?.id == cachedGroupCards.first?.id
            && cards.last?.id == cachedGroupCards.last?.id
            && groupCardsCacheKey != nil
        if isCachedSource, cachedHomeSourceTypeFilterRevision == groupCardsCacheRevision {
            return cachedHomeSourceTypeFilterOptions
        }
        var localCount = 0
        var remoteCount = 0
        var collectionCount = 0
        for card in cards {
            switch Self.homeSourceType(for: card) {
            case "local": localCount += 1
            case "collection": collectionCount += 1
            default: remoteCount += 1
            }
        }
        let options = [
            HomeSidebarFilterOption(id: "all", count: cards.count),
            HomeSidebarFilterOption(id: "local", count: localCount),
            HomeSidebarFilterOption(id: "remote", count: remoteCount),
            HomeSidebarFilterOption(id: "collection", count: collectionCount),
        ]
        if isCachedSource {
            cachedHomeSourceTypeFilterRevision = groupCardsCacheRevision
            cachedHomeSourceTypeFilterOptions = options
        }
        return options
    }

    var effectiveSelectedHomeAgentFilterId: String? {
        guard let selectedHomeAgentFilterId else { return nil }
        return visibleTargetIds().contains(selectedHomeAgentFilterId) ? selectedHomeAgentFilterId : nil
    }

    var detectedTargetIdsForSettings: [String] {
        AgentDisplayCatalog.orderedTargetIds(in: detectedTargets, customAgents: routeState?.settings.customAgents ?? [])
    }

    var sourceRows: [SourceRow] {
        sourceRows(matching: searchQuery)
    }

    func sourceRows(matching rawQuery: String) -> [SourceRow] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let summaries = query.isEmpty
            ? sourceManagement.summaries()
            : sourceManagement.summaries().filter { summary in
                summary.sourceId.lowercased().contains(query)
                    || summary.sourceDisplayName.lowercased().contains(query)
                    || summary.sourceLocator.lowercased().contains(query)
                    || summary.sourceKind.lowercased().contains(query)
                    || summary.health.lowercased().contains(query)
                    || privateNote(forSourceId: summary.sourceId)?.localizedCaseInsensitiveContains(query) == true
                    || summary.leafs.contains(where: { leaf in
                        leaf.name.lowercased().contains(query)
                            || leaf.linkName.lowercased().contains(query)
                            || privateNote(forSkillId: leaf.id, sourceId: summary.sourceId)?.localizedCaseInsensitiveContains(query) == true
                    })
            }
        let rows = summaries.map { summary in
            SourceRow(
                id: summary.sourceId,
                displayName: summary.sourceDisplayName,
                locator: summary.sourceLocator,
                kind: summary.sourceKind,
                status: summary.health,
                lastUpdate: summary.updatedAt,
                warningCount: summary.warningCount,
                errorCount: summary.errorCount
            )
        }
        return sortedSourceRows(rows)
    }

    @ObservationIgnored var onPrivateNotesReloaded: (() -> Void)?
    @ObservationIgnored var onExternalStateRefreshed: (() async -> Void)?

    func reloadPrivateNotes() {
        privateNotesByKey = workspaceMemoryStore.privateNotes
        onPrivateNotesReloaded?()
    }

    func privateNote(forSourceId sourceId: String) -> String? {
        privateNotesByKey["source:\(sourceId)"]?.text
    }

    func privateNote(forSkillId leafId: String, sourceId: String) -> String? {
        privateNotesByKey["skill:\(sourceId)\u{0}\(leafId)"]?.text
    }

    @discardableResult
    func savePrivateNote(_ text: String, forSourceId sourceId: String) -> Bool {
        let key = "source:\(sourceId)"
        let saved = workspaceMemoryStore.savePrivateNote(text, for: key)
        if saved { privateNotesByKey = workspaceMemoryStore.privateNotes }
        return saved
    }

    @discardableResult
    func savePrivateNote(_ text: String, forSkillId leafId: String, sourceId: String) -> Bool {
        let key = "skill:\(sourceId)\u{0}\(leafId)"
        let saved = workspaceMemoryStore.savePrivateNote(text, for: key)
        if saved { privateNotesByKey = workspaceMemoryStore.privateNotes }
        return saved
    }

    var groupCards: [GroupCardModel] {
        groupCards(matching: searchQuery)
    }

    var collectionSourceOptions: [CollectionSourceOption] {
        groupCards.map { collectionLogic.collectionSourceOption(for: $0) }
    }

    func collectionSkillOptions(for sourceId: String) -> [CollectionSkillOption] {
        collectionLogic.collectionSkillOptions(for: sourceId)
    }

    func collectionEditorOptions() -> CollectionEditorOptions {
        collectionLogic.collectionEditorOptions()
    }

    func validateCollectionCreate(displayName: String, selectedSkills: [CollectionSkillRef]) -> CollectionValidationResult {
        collectionLogic.validateCollectionCreate(displayName: displayName, selectedSkills: selectedSkills)
    }

    func validateCollectionMerge(displayName: String, sourceIds: [String]) -> CollectionValidationResult {
        collectionLogic.validateCollectionMerge(displayName: displayName, sourceIds: sourceIds)
    }

    func setSelectedHomeAgentFilter(_ targetId: String?) {
        selectedHomeAgentFilterId = targetId
    }

    func setSelectedHomeStatusFilter(_ filterId: String) {
        selectedHomeStatusFilterId = ["all", "pinned"].contains(filterId) ? filterId : "all"
    }

    func setSelectedHomeSourceTypeFilter(_ filterId: String) {
        selectedHomeSourceTypeFilterId = ["all", "local", "remote", "collection"].contains(filterId) ? filterId : "all"
    }

    func reconcileHomeAgentFilter() {
        guard selectedHomeAgentFilterId != nil else { return }
        if effectiveSelectedHomeAgentFilterId == nil {
            self.selectedHomeAgentFilterId = nil
        }
    }

    func filteredHomeGroupCards(locale: Locale) -> [GroupCardModel] {
        _ = locale
        return groupCards.filter { matchesHomeSidebarFilters($0) }
    }

    func matchesHomeSidebarFilters(_ card: GroupCardModel) -> Bool {
        if selectedHomeStatusFilterId == "pinned", !card.isPinned { return false }
        if selectedHomeSourceTypeFilterId == "local", !Self.isLocalHomeSource(card) { return false }
        if selectedHomeSourceTypeFilterId == "remote", !Self.isRemoteHomeSource(card) { return false }
        if selectedHomeSourceTypeFilterId == "collection", !Self.isCollectionHomeSource(card) { return false }
        guard let selectedHomeAgentFilterId = effectiveSelectedHomeAgentFilterId else { return true }
        return card.targets.contains { $0.id == selectedHomeAgentFilterId && $0.isEnabled }
    }

    static func isLocalHomeSource(_ card: GroupCardModel) -> Bool { homeSourceType(for: card) == "local" }
    static func isRemoteHomeSource(_ card: GroupCardModel) -> Bool { homeSourceType(for: card) == "remote" }
    static func isCollectionHomeSource(_ card: GroupCardModel) -> Bool { homeSourceType(for: card) == "collection" }

    static func isCollectionSourceKind(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "collection"
    }

    static func isVirtualGroupSourceKind(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "virtual-group"
    }

    private static func homeSourceType(for card: GroupCardModel) -> String {
        let kind = card.sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let locator = card.sourceLocator.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if kind == "collection" || kind == "virtual-group" { return "collection" }
        if kind == "local" { return "local" }
        if ["git", "clawhub"].contains(kind) { return "remote" }
        if locator.hasPrefix("~/") || locator.hasPrefix("/") || locator.hasPrefix("file://") { return "local" }
        if locator.hasPrefix("http://") || locator.hasPrefix("https://") || locator.hasPrefix("git@") || locator.contains("github.com") || locator.contains("gitlab.com") { return "remote" }
        return "remote"
    }

    func groupCards(matching rawQuery: String) -> [GroupCardModel] {
        let scope = currentProjectScope()
        let customAgents = routeState?.settings.customAgents ?? []
        let resolvedVisibleTargetIds = visibleTargetIds()
        let currentPinned = pinnedSourceIds
        let sourceRev = sourceManagement.mutationRevision
        let configRev = groupConfiguration.mutationRevision
        let enrichRev = detailEnrichmentRevision
        let notesRev = privateNotesRevision

        let cacheKey = GroupCardsCacheKey(
            query: rawQuery,
            scope: scope,
            localeIdentifier: Self.presentationLocale.identifier,
            sourceRevision: sourceRev,
            configRevision: configRev,
            enrichmentRevision: enrichRev,
            privateNotesRevision: notesRev,
            pinnedSourceIds: currentPinned,
            visibleTargetIds: resolvedVisibleTargetIds,
            customAgents: customAgents
        )
        if groupCardsCacheKey == cacheKey {
            return cachedGroupCards
        }

        // Fast path: when ONLY detail enrichment changed, patch only the sources whose
        // enrichment actually arrived instead of rebuilding and re-sorting all cards & skills.
        if let previousKey = groupCardsCacheKey,
           !cachedGroupCards.isEmpty,
           !dirtyEnrichmentSourceIds.isEmpty,
           previousKey.query == cacheKey.query,
           previousKey.scope == cacheKey.scope,
           previousKey.localeIdentifier == cacheKey.localeIdentifier,
           previousKey.sourceRevision == cacheKey.sourceRevision,
           previousKey.configRevision == cacheKey.configRevision,
           previousKey.privateNotesRevision == cacheKey.privateNotesRevision,
           previousKey.pinnedSourceIds == cacheKey.pinnedSourceIds,
           previousKey.visibleTargetIds == cacheKey.visibleTargetIds,
           previousKey.customAgents == cacheKey.customAgents {
            let dirtyIds = dirtyEnrichmentSourceIds
            dirtyEnrichmentSourceIds.removeAll(keepingCapacity: true)
            var patchedCards = cachedGroupCards
            var anyVisualChange = false
            for index in patchedCards.indices {
                let existing = patchedCards[index]
                guard dirtyIds.contains(existing.id),
                      let summary = sourceManagement.summary(for: existing.id) else {
                    continue
                }
                let row = SourceRow(
                    id: existing.id,
                    displayName: existing.title,
                    locator: existing.sourceLocator,
                    kind: existing.sourceKind,
                    status: existing.health,
                    lastUpdate: summary.updatedAt,
                    warningCount: existing.warningCount,
                    errorCount: existing.errorCount
                )
                let normalizedKind = existing.sourceKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let isVirtualGroup = normalizedKind == "virtual-group"
                let metadata = groupCardMetadata(sourceId: existing.id, summary: summary, row: row)
                let payload = detailEnrichmentPayloadBySourceId[existing.id] ?? [:]
                let cachedGroupPath = (payload["groupPath"] as? String)?.nonEmpty
                let summaryPayload = payload["summary"] as? [String: Any] ?? [:]
                let lockPayload = summaryPayload["lock"] as? [String: Any] ?? [:]
                let leafPayloads = payload["leafs"] as? [[String: Any]] ?? []
                let nextGroupPath = isVirtualGroup
                    ? nil
                    : (cachedGroupPath ?? preferredGroupPath(lockPayload: lockPayload, leafPayloads: leafPayloads))
                let nextStats = isVirtualGroup
                    ? GroupCardStats(downloadCount: nil, starCount: nil, githubURL: nil, localPath: nil)
                    : metadata.stats
                if existing.byline != metadata.byline
                    || existing.groupPath != nextGroupPath
                    || existing.stats != nextStats
                    || existing.resolvedAuthor != metadata.resolvedAuthor {
                    patchedCards[index] = GroupCardModel(
                        id: existing.id,
                        title: existing.title,
                        showsRecentlyUpdatedIndicator: existing.showsRecentlyUpdatedIndicator,
                        originalDisplayName: existing.originalDisplayName,
                        byline: metadata.byline,
                        headerMetaLine: existing.headerMetaLine,
                        groupPath: nextGroupPath,
                        sourceKind: existing.sourceKind,
                        sourceLocator: existing.sourceLocator,
                        isPinned: existing.isPinned,
                        health: existing.health,
                        warningCount: existing.warningCount,
                        errorCount: existing.errorCount,
                        updateStatus: existing.updateStatus,
                        skillSelection: existing.skillSelection,
                        targetSelection: existing.targetSelection,
                        stats: nextStats,
                        skillsLoading: existing.skillsLoading,
                        targetsLoading: existing.targetsLoading,
                        skills: existing.skills,
                        targets: existing.targets,
                        saveState: existing.saveState,
                        privateNote: existing.privateNote,
                        resolvedAuthor: metadata.resolvedAuthor,
                        memberSourceIds: existing.memberSourceIds,
                        localMode: existing.localMode,
                        availability: existing.availability,
                        duplicateLeafs: existing.duplicateLeafs,
                        virtualGroupMeta: existing.virtualGroupMeta,
                        movedOutLeafCount: existing.movedOutLeafCount,
                        movedOutGroups: existing.movedOutGroups,
                        legacyFrozenCollection: existing.legacyFrozenCollection,
                        isExternalOwnership: existing.isExternalOwnership
                    )
                    anyVisualChange = true
                }
            }
            groupCardsCacheKey = cacheKey
            if anyVisualChange {
                cachedGroupCards = patchedCards
                groupCardsCacheRevision &+= 1
            }
            return cachedGroupCards
        }
        dirtyEnrichmentSourceIds.removeAll(keepingCapacity: true)

        let normalizedQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryKey = normalizedQuery.isEmpty
            ? ""
            : normalizedQuery.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let rows = sourceRows(matching: rawQuery)
        guard !rows.isEmpty else {
            groupCardsCacheKey = cacheKey
            cachedGroupCards = []
            groupCardsCacheRevision &+= 1
            return []
        }

        let visibleTargetTemplates: [(id: String, label: String, shortLabel: String)] = resolvedVisibleTargetIds.map { targetId in
            (
                id: targetId,
                label: AgentDisplayCatalog.label(for: targetId, customAgents: customAgents),
                shortLabel: AgentDisplayCatalog.shortLabel(for: targetId, customAgents: customAgents)
            )
        }
        let pinnedSet = Set(currentPinned)
        let recentlyUpdatedSet = sourceManagement.recentlyUpdatedSourceIds(scope: scope)
        let needsSourceTitles = rows.contains {
            let normalized = $0.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "collection" || normalized == "virtual-group"
        }
        let sourceTitlesById: [String: String] = needsSourceTitles
            ? Dictionary(uniqueKeysWithValues: sourceManagement.summaries().map { ($0.sourceId, $0.sourceDisplayName) })
            : [:]

        let builtCards = rows.compactMap { row -> GroupCardModel? in
            guard let summary = sourceManagement.summary(for: row.id),
                  let configState = groupConfiguration.state(for: row.id, scope: scope) else {
                return nil
            }
            let draft = configState.configuration
            let enabledLeafIds = Set(draft.selectedLeafIds)
            let isExternal = summary.ownership == "external"
            let normalizedKind = row.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let isVirtualGroup = normalizedKind == "virtual-group"
            let metadata = groupCardMetadata(sourceId: row.id, summary: summary, row: row)
            let payload = detailEnrichmentPayloadBySourceId[row.id] ?? [:]
            let cachedGroupPath = (payload["groupPath"] as? String)?.nonEmpty
            let summaryPayload = payload["summary"] as? [String: Any] ?? [:]
            let lockPayload = summaryPayload["lock"] as? [String: Any] ?? [:]
            let leafPayloads = payload["leafs"] as? [[String: Any]] ?? []
            let groupPath = isVirtualGroup
                ? nil
                : (cachedGroupPath ?? preferredGroupPath(lockPayload: lockPayload, leafPayloads: leafPayloads))
            let showsSkillSourceTitles = normalizedKind == "collection" || isVirtualGroup

            let allLeafIds = summary.leafs.map(\.id)
            let skillSelection = getParentSelectionState(
                TreeSelectionState(allLeafIds: allLeafIds, selectedLeafIds: draft.selectedLeafIds)
            )
            let cardTargets: [GroupCardTarget] = isExternal ? [] : visibleTargetTemplates.map { target in
                let resolvedState = resolvedTargetSelectionState(
                    for: target.id,
                    draft: draft,
                    summary: summary,
                    scope: scope,
                    precomputedLeafIds: allLeafIds
                )
                return GroupCardTarget(
                    id: target.id,
                    label: target.label,
                    shortLabel: target.shortLabel,
                    isEnabled: resolvedState != .none,
                    selectionState: resolvedState
                )
            }
            let targetSelection: SelectionState
            if isExternal || cardTargets.isEmpty {
                targetSelection = .empty
            } else {
                let allCount = cardTargets.filter { $0.selectionState == .all }.count
                let partialCount = cardTargets.filter { $0.selectionState == .partial }.count
                if allCount == cardTargets.count {
                    targetSelection = .full
                } else if allCount == 0 && partialCount == 0 {
                    targetSelection = .empty
                } else {
                    targetSelection = .partial
                }
            }

            return GroupCardModel(
                id: row.id,
                title: row.displayName,
                showsRecentlyUpdatedIndicator: recentlyUpdatedSet.contains(row.id),
                originalDisplayName: summary.sourceOriginalDisplayName,
                byline: metadata.byline,
                headerMetaLine: isExternal ? "Externally managed · target projection unavailable" : nil,
                groupPath: groupPath,
                sourceKind: row.kind,
                sourceLocator: row.locator,
                isPinned: pinnedSet.contains(row.id),
                health: row.status,
                warningCount: row.warningCount,
                errorCount: row.errorCount,
                updateStatus: sourceManagement.updateStatus(for: row.id),
                skillSelection: skillSelection,
                targetSelection: targetSelection,
                stats: isVirtualGroup
                    ? GroupCardStats(downloadCount: nil, starCount: nil, githubURL: nil, localPath: nil)
                    : metadata.stats,
                skillsLoading: false,
                targetsLoading: false,
                skills: sortedGroupCardSkills(summary.leafs.map { leaf in
                    let matchesQuery: Bool
                    if queryKey.isEmpty {
                        matchesQuery = false
                    } else {
                        let nameKey = leaf.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                        let linkNameKey = leaf.linkName.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                        matchesQuery = nameKey.contains(queryKey) || linkNameKey.contains(queryKey)
                    }
                    return GroupCardSkill(
                        id: leaf.id,
                        label: leaf.name,
                        description: leaf.description,
                        isEnabled: enabledLeafIds.contains(leaf.id),
                        sourceId: leaf.sourceId ?? summary.sourceId,
                        sourceTitle: showsSkillSourceTitles
                            ? leaf.sourceTitle ?? leaf.sourceId.flatMap { sourceId in
                                sourceId == summary.sourceId ? nil : sourceTitlesById[sourceId]
                            }
                            : nil,
                        highlightQuery: matchesQuery ? normalizedQuery : nil,
                        privateNote: privateNote(forSkillId: leaf.id, sourceId: summary.sourceId)
                    )
                }),
                targets: cardTargets,
                saveState: SaveState(groupConfigurationPhase: configState.phase, detail: configState.detail),
                privateNote: privateNote(forSourceId: row.id),
                resolvedAuthor: metadata.resolvedAuthor,
                localMode: summary.localMode,
                availability: summary.availability,
                duplicateLeafs: summary.duplicateLeafs ?? [],
                virtualGroupMeta: summary.virtualGroupMeta,
                movedOutLeafCount: summary.movedOutLeafCount,
                movedOutGroups: summary.movedOutGroups,
                legacyFrozenCollection: summary.legacyFrozenCollection,
                isExternalOwnership: isExternal
            )
        }
        groupCardsCacheKey = cacheKey
        cachedGroupCards = builtCards
        groupCardsCacheRevision &+= 1
        return builtCards
    }

    func sourceCanonicalRepo(for sourceId: String) -> String? {
        sourceManagement.summary(for: sourceId)?.sourceCanonicalRepo
    }

    func summary(for sourceId: String?) -> SourceManagement.WorkflowSummary? {
        sourceManagement.summary(for: sourceId)
    }

    func draft(for sourceId: String?) -> GroupConfiguration.Configuration? {
        guard let sourceId = sourceId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sourceId.isEmpty,
              let configuration = groupConfiguration.configuration(for: sourceId, scope: currentProjectScope()) else {
            return nil
        }
        return configuration
    }

    private func detailInput(for sourceId: String) -> DetailLogic.DetailInput? {
        if let authorKey = AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) {
            return authorGroupDetailInput(authorGroupId: sourceId, authorKey: authorKey)
        }
        guard let summary = summary(for: sourceId), let draft = draft(for: sourceId) else {
            return nil
        }

        let payload = mergedDetailPayload(for: sourceId)
        let sourcePayload = payload["source"] as? [String: Any] ?? [:]
        let summaryPayload = payload["summary"] as? [String: Any] ?? [:]
        let lockPayload = summaryPayload["lock"] as? [String: Any] ?? [:]
        let leafPayloads = payload["leafs"] as? [[String: Any]] ?? []
        let locator = (sourcePayload["locator"] as? String)?.nonEmpty ?? summary.sourceLocator
        let updatedAt = (lockPayload["updatedAt"] as? String)?.nonEmpty ?? summary.updatedAt

        return DetailLogic.DetailInput(
            summary: summary,
            draft: draft,
            inspectedPayload: payload,
            groupStats: groupCardMetadata(
                sourceId: sourceId,
                summary: summary,
                row: SourceRow(
                    id: summary.sourceId,
                    displayName: summary.sourceDisplayName,
                    locator: summary.sourceLocator,
                    kind: summary.sourceKind,
                    status: summary.health,
                    lastUpdate: summary.updatedAt,
                    warningCount: summary.warningCount,
                    errorCount: summary.errorCount
                )
            ).stats,
            visibleTargetIds: visibleTargetIds(),
            customAgents: routeState?.settings.customAgents ?? [],
            projectPath: currentProjectPath(),
            saveState: saveState(for: sourceId),
            skillSelection: skillSelectionState(sourceId: sourceId),
            targetSelection: targetSelectionState(sourceId: sourceId),
            projectedNamesByLeafId: projectionNameMap(for: sourceId),
            fallbackGroupPath: summary.isVirtualGroup
                ? nil
                : preferredGroupPath(lockPayload: lockPayload, leafPayloads: leafPayloads),
            gitHubRepoContext: summary.isVirtualGroup ? nil : gitHubRepoContext(locator: locator, lockPayload: lockPayload),
            updatedRelative: relativeUpdateLabel(updatedAt)
        )
    }

    func sourceLocator(for sourceId: String) -> String? {
        sourceManagement.summary(for: sourceId)?.sourceLocator
    }

    func prefetchHomeGroupCardMetadataIfNeeded(_ sourceIds: [String]) async {
        guard currentRoute == .home else { return }
        for sourceId in sourceIds {
            guard currentRoute == .home else { return }
            scheduleDetailEnrichmentFetch(sourceId: sourceId)
        }
    }

    func togglePinned(sourceId: String) async {
        let previousPinnedSourceIds = pinnedSourceIds
        stateManager.togglePinnedSourceId(sourceId)
        do {
            let result = try await sourceManagement.togglePinned(sourceId: sourceId)
            stateManager.setPinnedSourceIds(result)
            notifyLocalAuthorityChangedIfSyncEnabled()
        } catch {
            stateManager.setPinnedSourceIds(previousPinnedSourceIds)
            showOperationFailureToast(fallbackKey: "toast.pin.failed", fallbackArgument: firstErrorLine(from: error), error: error)
        }
    }

    func relocateLocalSource(sourceId: String, newPath: String) async -> Bool {
        let normalizedSourceId = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPath = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedSourceId.isEmpty, !normalizedPath.isEmpty else {
            return false
        }
        do {
            let response = try await sourceMutationCommanding.relocateLocalSource(
                sourceId: normalizedSourceId,
                newPath: normalizedPath
            )
            guard response.ok else {
                showBridgeCommandFailure(response)
                return false
            }
            await synchronizeAfterMutation(response, inspectSourceId: normalizedSourceId)
            externalStateWatcher?.recordCurrentFingerprint()
            showToast(style: .success, text: localizedText("toast.relocate.success"))
            return true
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.relocate.failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return false
        }
    }

    func localGitAssociationGroup(for sourceId: String) -> LocalGitAssociationGroup? {
        localGitAssociationGroups.first { group in
            group.members.contains(where: { $0.sourceId == sourceId })
        }
    }

    func refreshLocalGitAssociations() async {
        let hasLocalSources = sourceRows.contains { row in
            row.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "local"
        }
        guard hasLocalSources else {
            localGitAssociationGroups = []
            return
        }
        do {
            let response = try await sourceMutationCommanding.detectLocalGitAssociations(sourceId: nil)
            guard response.ok else { return }
            let parsed = LocalGitAssociationParser.parseGroups(from: response)
            if parsed != localGitAssociationGroups {
                localGitAssociationGroups = parsed
                if !parsed.isEmpty {
                    isLocalGitAssociationBannerDismissed = false
                }
            }
        } catch {
            // Non-blocking background provenance scan; keep current state on transient failure.
        }
    }

    func convertLocalSourcesToGitDirect(
        gitLocator: String,
        localSourceIds: [String],
        existingGitSourceId: String? = nil
    ) async -> Result<LocalGitConversionResult, Error> {
        let syntheticGroup = LocalGitAssociationGroup(
            id: "direct:\(gitLocator)",
            canonicalRepo: gitLocator,
            gitLocator: gitLocator,
            owner: "",
            repo: gitLocator,
            existingGitSourceId: existingGitSourceId,
            existingGitDisplayName: nil,
            signalKind: "direct-import",
            confidence: "high",
            signalDetail: gitLocator,
            members: localSourceIds.map { id in
                LocalGitAssociationMember(
                    sourceId: id,
                    displayName: id,
                    localPath: "",
                    skillNames: [],
                    signalKind: "direct-import",
                    signalDetail: gitLocator,
                    contentHash: nil,
                    localDiffersFromInstalled: false
                )
            }
        )
        return await convertLocalGitAssociationGroup(syntheticGroup)
    }

    func convertLocalGitAssociationGroup(
        _ group: LocalGitAssociationGroup
    ) async -> Result<LocalGitConversionResult, Error> {
        convertingLocalGitAssociationId = group.id
        defer {
            if convertingLocalGitAssociationId == group.id {
                convertingLocalGitAssociationId = nil
            }
        }

        do {
            let response = try await sourceMutationCommanding.convertLocalSourcesToGit(
                gitLocator: group.gitLocator,
                localSourceIds: group.memberSourceIds,
                existingGitSourceId: group.existingGitSourceId
            )
            guard response.ok else {
                let rawMessage = response.errors.first?.message
                if let rawMessage, !rawMessage.isEmpty {
                    showToast(style: .error, text: localizedText("local_git_assoc.toast.failed", rawMessage))
                    return .failure(NSError(domain: "SkillFlow.LocalGitAssociation", code: 1, userInfo: [NSLocalizedDescriptionKey: rawMessage]))
                }
                showToast(style: .error, text: localizedText("local_git_assoc.toast.failed", group.canonicalRepo))
                return .failure(BridgeClientError.invalidResponse)
            }
            guard let result = LocalGitAssociationParser.parseConversionResult(from: response) else {
                showToast(style: .error, text: localizedText("local_git_assoc.toast.failed", group.canonicalRepo))
                return .failure(BridgeClientError.invalidResponse)
            }

            // Refresh full workspace state (manifest/lock/tags/notes) after converting local -> git.
            _ = try? await sourceManagement.refreshList()
            reloadPrivateNotes()
            detectedTargets = sourceManagement.detectedTargetIds()
            externalStateWatcher?.recordCurrentFingerprint()
            notifyLocalAuthorityChangedIfSyncEnabled()
            await refreshLocalGitAssociations()

            let toastKey = result.createdNewGitSource
                ? "local_git_assoc.toast.converted"
                : "local_git_assoc.toast.merged"
            showToast(style: .success, text: localizedText(toastKey, result.canonicalRepo))
            return .success(result)
        } catch {
            let message = firstErrorLine(from: error)
            showToast(style: .error, text: localizedText("local_git_assoc.toast.failed", message))
            return .failure(error)
        }
    }

    func renameSource(sourceId: String, displayName: String) async {
        let normalizedSourceId = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedSourceId.isEmpty else {
            showToast(style: .error, text: localizedText("toast.rename.empty"))
            return
        }

        do {
            let result = try await sourceManagement.renameSource(sourceId: normalizedSourceId, displayName: requestedDisplayName)
            sourceManagement.applyRenamedSource(
                sourceId: result.sourceId,
                displayName: result.displayName,
                originalDisplayName: result.originalDisplayName
            )
            renamedSourceDisplayNameOverridesBySourceId[result.sourceId] = result.displayName
            renamedSourceOriginalDisplayNameOverridesBySourceId[result.sourceId] = result.originalDisplayName
            updateCachedDetailDisplayName(
                sourceId: result.sourceId,
                displayName: result.displayName,
                originalDisplayName: result.originalDisplayName
            )
            scheduleDetailEnrichmentFetch(sourceId: result.sourceId, force: true)
            notifyLocalAuthorityChangedIfSyncEnabled()
            let toastKey = result.isResetToOriginal ? "toast.rename.reset_success" : "toast.rename.success"
            showToast(style: .success, text: localizedText(toastKey, result.displayName))
        } catch {
            showOperationFailureToast(fallbackKey: "toast.rename.failed", fallbackArgument: firstErrorLine(from: error), error: error)
        }
    }

    func createCollection(displayName: String, skills: [CollectionSkillRef], enabledTargets: [String]) async {
        await collectionLogic.createCollection(displayName: displayName, skills: skills, enabledTargets: enabledTargets)
        notifyLocalAuthorityChangedIfSyncEnabled()
    }

    func saveSkillDocument(sourceId: String, leafId: String, relativePath: String, openedContentHash: String, content: String) async throws -> BridgeResponse {
        let response = try await skillDocumentCommanding.saveSkillDocument(
            sourceId: sourceId,
            leafId: leafId,
            relativePath: relativePath,
            openedContentHash: openedContentHash,
            content: content
        )
        guard response.ok else {
            throw BridgeClientError.commandFailed(response.errors.map(\.message).joined(separator: "\n"), response: response)
        }
        await synchronizeAfterMutation(response, inspectSourceId: sourceId)
        return response
    }

    func mergeGroups(displayName: String, sourceIds: [String], enabledTargets: [String]) async {
        await collectionLogic.mergeGroups(displayName: displayName, sourceIds: sourceIds, enabledTargets: enabledTargets)
        notifyLocalAuthorityChangedIfSyncEnabled()
    }

    func restoreCollectionSources(collectionId: String) async {
        _ = await restoreCollectionSources(collectionId: collectionId, force: false)
    }

    func restoreCollectionSources(collectionId: String, force: Bool) async -> CollectionRestoreOutcome {
        let outcome = await collectionLogic.restoreCollectionSources(collectionId: collectionId, force: force)
        if outcome == .restored {
            externalStateWatcher?.recordCurrentFingerprint()
            notifyLocalAuthorityChangedIfSyncEnabled()
            showToast(style: .success, text: localizedText("toast.collection.unpack_success"))
        }
        return outcome
    }

    var deploymentSummary: DeploymentSummary {
        let rows = deploymentRows()
        guard !rows.isEmpty else { return .empty }
        var create = 0, update = 0, remove = 0, blocked = 0, noop = 0
        for row in rows {
            switch row.kind {
            case "create": create += 1
            case "remove": remove += 1
            case "blocked": blocked += 1
            case "noop": noop += 1
            default: update += 1
            }
        }
        return DeploymentSummary(create: create, update: update, remove: remove, blocked: blocked, noop: noop)
    }

    var deploymentTargets: [String] {
        let targets = Set(deploymentRows().map(\.target))
        return ["All"] + targets.sorted()
    }

    var deploymentKinds: [String] { ["All", "create", "update", "remove", "blocked", "noop"] }

    var filteredDeploymentRows: [DeploymentRow] {
        deploymentRows().filter { row in
            (deploymentFilterTarget == "All" || row.target == deploymentFilterTarget) &&
            (deploymentFilterKind == "All" || row.kind == deploymentFilterKind)
        }
    }

    private func deploymentRows() -> [DeploymentRow] {
        var rows: [DeploymentRow] = []
        for summary in sourceManagement.summaries() {
            guard let configuration = groupConfiguration.configuration(for: summary.sourceId, scope: currentProjectScope()) else {
                continue
            }

            if configuration.enabledTargets.isEmpty {
                rows.append(DeploymentRow(
                    id: "noop-\(summary.sourceId)",
                    kind: "noop",
                    skill: "-",
                    target: "-",
                    path: "-",
                    result: "No enabled targets"
                ))
                continue
            }

            for target in configuration.enabledTargets {
                if configuration.selectedLeafIds.isEmpty {
                    rows.append(DeploymentRow(
                        id: "blocked-\(summary.sourceId)-\(target)",
                        kind: "blocked",
                        skill: "-",
                        target: AgentDisplayCatalog.label(for: target, customAgents: routeState?.settings.customAgents ?? []),
                        path: "-",
                        result: "No selected skills"
                    ))
                    continue
                }

                for leafId in configuration.selectedLeafIds {
                    rows.append(DeploymentRow(
                        id: "\(summary.sourceId)-\(target)-\(leafId)",
                        kind: "update",
                        skill: leafId,
                        target: AgentDisplayCatalog.label(for: target, customAgents: routeState?.settings.customAgents ?? []),
                        path: "~/.skillflow/<target>/\(leafId)",
                        result: summary.health
                    ))
                }
            }
        }
        return rows
    }

    var overviewState: PageViewState {
        switch loadState {
        case .loading: return .loading
        case .failed(let message): return .error(message)
        case .idle: return .loading
        case .ready:
            if sourceRows.isEmpty { return .empty }
            if !latestWarnings.isEmpty { return .partial }
            return .success
        }
    }

    var sourcesState: PageViewState {
        switch loadState {
        case .loading: return .loading
        case .failed(let message): return .error(message)
        case .idle: return .loading
        case .ready:
            if sourceRows.isEmpty { return .empty }
            if sourceRows.contains(where: { $0.warningCount > 0 || $0.errorCount > 0 }) { return .partial }
            return .success
        }
    }

    var deploymentsState: PageViewState {
        switch loadState {
        case .loading: return .loading
        case .failed(let message): return .error(message)
        case .idle: return .loading
        case .ready:
            if filteredDeploymentRows.isEmpty { return .empty }
            if filteredDeploymentRows.contains(where: { $0.kind == "blocked" }) { return .partial }
            return .success
        }
    }

    var doctorState: PageViewState {
        if let lastDoctorError { return .error(lastDoctorError) }
        if doctorIssues.isEmpty { return .empty }
        if doctorIssues.contains(where: { $0.severity == "error" || $0.severity == "warning" }) { return .partial }
        return .success
    }

    var groupedDoctorIssues: [(String, [DoctorIssueRow])] {
        let groups = Dictionary(grouping: doctorIssues, by: \.severity)
        return ["error", "warning", "info"].compactMap { severity in
            guard let issues = groups[severity], !issues.isEmpty else { return nil }
            return (severity, issues)
        }
    }

    var currentSaveState: SaveState {
        guard let groupId = selectedGroupId else { return SaveState(phase: .idle, detail: nil) }
        return saveState(for: groupId)
    }

    func saveState(for sourceId: String) -> SaveState {
        guard let state = groupConfiguration.state(for: sourceId, scope: currentProjectScope()) else {
            return SaveState(phase: .idle, detail: nil)
        }
        return SaveState(groupConfigurationPhase: state.phase, detail: state.detail)
    }

    func authorGroupMemberSourceIds(for authorGroupId: String) -> [String] {
        guard let authorKey = AuthorGroupingResolver.authorKey(fromAuthorGroupId: authorGroupId) else {
            return []
        }
        return sourceRows(matching: "").compactMap { row in
            guard let summary = sourceManagement.summary(for: row.id),
                  !summary.isVirtualGroup,
                  !summary.legacyFrozenCollection,
                  row.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "collection" else {
                return nil
            }
            let metadata = groupCardMetadata(sourceId: row.id, summary: summary, row: row)
            guard let resolved = metadata.resolvedAuthor,
                  let handle = AuthorGroupingResolver.normalizedAuthorHandle(resolved),
                  AuthorGroupingResolver.normalizedAuthorKey(handle) == authorKey else {
                return nil
            }
            return row.id
        }
    }

    private func authorGroupDetailInput(authorGroupId: String, authorKey: String) -> DetailLogic.DetailInput? {
        let memberIds = authorGroupMemberSourceIds(for: authorGroupId)
        guard !memberIds.isEmpty else { return nil }

        let scope = currentProjectScope()
        let visibleIds = visibleTargetIds()
        var displayHandle = authorKey.hasPrefix("@") ? authorKey : "@\(authorKey)"
        var combinedLeafs: [SourceManagement.LeafSummary] = []
        var combinedSelectedLeafIds: [String] = []
        var combinedLeafPayloads: [[String: Any]] = []
        var combinedSources: [VirtualGroupSourceSummary] = []
        var combinedProjectedNames: [String: String] = [:]
        var combinedTargetsByLeafId: [String: [String]] = [:]
        var controllableMemberDrafts: [(summary: SourceManagement.WorkflowSummary, draft: GroupConfiguration.Configuration)] = []
        var downloadCounts: [Int] = []
        var starCounts: [Int] = []
        var allGitHub = true
        var latestUpdatedAt = ""
        var worstHealth = "HEALTHY"
        var totalWarnings = 0
        var totalErrors = 0
        var combinedSaveState = SaveState(phase: .idle, detail: nil)

        let allRows = sourceRows(matching: "")
        for memberId in memberIds {
            guard let summary = sourceManagement.summary(for: memberId),
                  let memberDraft = draft(for: memberId) else {
                continue
            }
            let row = allRows.first(where: { $0.id == memberId }) ?? SourceRow(
                id: summary.sourceId,
                displayName: summary.sourceDisplayName,
                locator: summary.sourceLocator,
                kind: summary.sourceKind,
                status: summary.health,
                lastUpdate: summary.updatedAt,
                warningCount: summary.warningCount,
                errorCount: summary.errorCount
            )
            let metadata = groupCardMetadata(sourceId: memberId, summary: summary, row: row)
            if let resolved = metadata.resolvedAuthor,
               let handle = AuthorGroupingResolver.normalizedAuthorHandle(resolved),
               displayHandle == authorKey || displayHandle == "@\(authorKey)" {
                displayHandle = handle
            }

            let isExternal = summary.ownership == "external"
            if !isExternal {
                controllableMemberDrafts.append((summary, memberDraft))
            }

            let memberPayload = mergedDetailPayload(for: memberId)
            let memberLeafPayloads = memberPayload["leafs"] as? [[String: Any]] ?? []
            var memberLeafPayloadById: [String: [String: Any]] = [:]
            for lp in memberLeafPayloads {
                if let id = lp["id"] as? String {
                    memberLeafPayloadById[id] = lp
                }
            }

            let memberSelected = Set(memberDraft.selectedLeafIds)
            for leaf in summary.leafs {
                combinedLeafs.append(
                    SourceManagement.LeafSummary(
                        id: leaf.id,
                        sourceId: memberId,
                        linkName: leaf.linkName,
                        name: leaf.name,
                        description: leaf.description,
                        sourceTitle: summary.sourceDisplayName,
                        author: leaf.author,
                        metadataWarnings: leaf.metadataWarnings
                    )
                )
                if memberSelected.contains(leaf.id) {
                    combinedSelectedLeafIds.append(leaf.id)
                }
                if !isExternal {
                    let leafTargets = memberDraft.enabledTargetsByLeafId?[leaf.id] ?? memberDraft.enabledTargets
                    combinedTargetsByLeafId[leaf.id] = leafTargets
                }
                if var lp = memberLeafPayloadById[leaf.id] {
                    lp["sourceId"] = memberId
                    lp["sourceTitle"] = summary.sourceDisplayName
                    combinedLeafPayloads.append(lp)
                }
            }

            let summaryPayload = memberPayload["summary"] as? [String: Any] ?? [:]
            let lockPayload = summaryPayload["lock"] as? [String: Any] ?? [:]
            let checkoutPath = (lockPayload["checkoutPath"] as? String)?.nonEmpty
                ?? (memberPayload["groupPath"] as? String)?.nonEmpty
            combinedSources.append(
                VirtualGroupSourceSummary(
                    sourceId: memberId,
                    displayName: summary.sourceDisplayName,
                    locator: summary.sourceLocator,
                    kind: summary.sourceKind,
                    localMode: summary.localMode,
                    availability: summary.availability,
                    totalLeafCount: summary.leafs.count,
                    assignedLeafCount: summary.leafs.count,
                    isHiddenInHome: false,
                    isWholeSource: true,
                    checkoutPath: checkoutPath
                )
            )

            for (leafId, projectedName) in projectionNameMap(for: memberId) {
                combinedProjectedNames[leafId] = projectedName
            }
            if let downloads = metadata.stats.downloadCount { downloadCounts.append(downloads) }
            if let stars = metadata.stats.starCount { starCounts.append(stars) }
            if metadata.stats.githubURL?.lowercased().contains("github.com") != true
                && !summary.sourceLocator.lowercased().contains("github.com") {
                allGitHub = false
            }
            if summary.updatedAt > latestUpdatedAt {
                latestUpdatedAt = summary.updatedAt
            }
            let upperHealth = summary.health.uppercased()
            if upperHealth == "ERROR" {
                worstHealth = "ERROR"
            } else if upperHealth == "WARNING" && worstHealth != "ERROR" {
                worstHealth = "WARNING"
            }
            totalWarnings += summary.warningCount
            totalErrors += summary.errorCount
            let memberSave = saveState(for: memberId)
            if memberSave.phase == .saving {
                combinedSaveState = memberSave
            } else if memberSave.phase == .failed && combinedSaveState.phase != .saving {
                combinedSaveState = memberSave
            } else if memberSave.phase == .saved && combinedSaveState.phase == .idle {
                combinedSaveState = memberSave
            }
        }

        guard !combinedSources.isEmpty else { return nil }

        var targetStates: [String: String] = [:]
        var unionEnabledTargets: [String] = []
        var allTargetCount = 0
        var partialTargetCount = 0
        for targetId in visibleIds {
            let memberStates = controllableMemberDrafts.map { item in
                resolvedTargetSelectionState(for: targetId, draft: item.draft, summary: item.summary, scope: scope)
            }
            let triState: TargetSelectionTriState
            if memberStates.isEmpty || memberStates.allSatisfy({ $0 == .none }) {
                triState = .none
            } else if memberStates.allSatisfy({ $0 == .all }) {
                triState = .all
            } else {
                triState = .partial
            }
            targetStates[targetId] = triState.rawValue
            if triState != .none {
                unionEnabledTargets.append(targetId)
            }
            if triState == .all {
                allTargetCount += 1
            } else if triState == .partial {
                partialTargetCount += 1
            }
        }

        let targetSelection: SelectionState
        if visibleIds.isEmpty || (allTargetCount == 0 && partialTargetCount == 0) {
            targetSelection = .empty
        } else if allTargetCount == visibleIds.count {
            targetSelection = .full
        } else {
            targetSelection = .partial
        }

        let skillSelection: SelectionState
        if combinedLeafs.isEmpty || combinedSelectedLeafIds.isEmpty {
            skillSelection = .empty
        } else if combinedSelectedLeafIds.count == combinedLeafs.count {
            skillSelection = .full
        } else {
            skillSelection = .partial
        }

        let ownerSlug = displayHandle.hasPrefix("@") ? String(displayHandle.dropFirst()) : displayHandle
        let githubURL = allGitHub && !ownerSlug.isEmpty ? "https://github.com/\(ownerSlug)" : nil

        let resolvedCombinedTargetsByLeafId = combinedTargetsByLeafId.isEmpty ? nil : combinedTargetsByLeafId
        let syntheticSummary = SourceManagement.WorkflowSummary(
            sourceId: authorGroupId,
            sourceKind: "author-group",
            ownership: controllableMemberDrafts.isEmpty ? "external" : "managed",
            sourceDisplayName: displayHandle,
            sourceOriginalDisplayName: displayHandle,
            sourceLocator: "author://\(ownerSlug)",
            sourceCanonicalRepo: nil,
            selectionMode: nil,
            leafs: combinedLeafs,
            selectedLeafIds: combinedSelectedLeafIds,
            enabledTargets: unionEnabledTargets,
            targetLeafIdsByTarget: [:],
            targetSelectionStateByTarget: targetStates,
            enabledTargetsByLeafId: resolvedCombinedTargetsByLeafId,
            virtualGroupMeta: VirtualGroupMeta(
                memberSourceCount: combinedSources.count,
                sources: combinedSources,
                missingLeafRefs: []
            ),
            movedOutLeafCount: 0,
            movedOutGroups: [],
            legacyFrozenCollection: false,
            health: worstHealth,
            warningCount: totalWarnings,
            errorCount: totalErrors,
            updatedAt: latestUpdatedAt
        )

        let syntheticDraft = GroupConfiguration.Configuration(
            selectedLeafIds: combinedSelectedLeafIds,
            enabledTargets: unionEnabledTargets,
            enabledTargetsByLeafId: resolvedCombinedTargetsByLeafId
        )

        let syntheticPayload: [String: Any] = [
            "source": [
                "id": authorGroupId,
                "kind": "author-group",
                "displayName": displayHandle,
                "originalDisplayName": displayHandle,
                "locator": "author://\(ownerSlug)",
            ],
            "leafs": combinedLeafPayloads,
        ]

        return DetailLogic.DetailInput(
            summary: syntheticSummary,
            draft: syntheticDraft,
            inspectedPayload: syntheticPayload,
            groupStats: GroupCardStats(
                downloadCount: downloadCounts.isEmpty ? nil : downloadCounts.reduce(0, +),
                starCount: starCounts.isEmpty ? nil : starCounts.reduce(0, +),
                githubURL: githubURL,
                localPath: nil
            ),
            visibleTargetIds: visibleIds,
            customAgents: routeState?.settings.customAgents ?? [],
            projectPath: currentProjectPath(),
            saveState: combinedSaveState,
            skillSelection: skillSelection,
            targetSelection: targetSelection,
            projectedNamesByLeafId: combinedProjectedNames,
            fallbackGroupPath: nil,
            gitHubRepoContext: nil,
            updatedRelative: relativeUpdateLabel(latestUpdatedAt)
        )
    }

    func togglePinned(sourceIds: [String]) async {
        let uniqueIds = Array(NSOrderedSet(array: sourceIds).compactMap { $0 as? String })
        guard !uniqueIds.isEmpty else { return }
        let pinnedSet = Set(pinnedSourceIds)
        let shouldUnpin = uniqueIds.contains { pinnedSet.contains($0) }
        for sourceId in uniqueIds {
            if shouldUnpin {
                if pinnedSet.contains(sourceId) {
                    await togglePinned(sourceId: sourceId)
                }
            } else if !pinnedSet.contains(sourceId) {
                await togglePinned(sourceId: sourceId)
            }
        }
    }

    func setAllSkillsEnabled(_ enabled: Bool, sourceIds: [String]) async {
        guard isCurrentProjectScopeAvailable else { return }
        let scope = currentProjectScope()
        let uniqueIds = Array(NSOrderedSet(array: sourceIds).compactMap { $0 as? String })
        var mutatedIds: [String] = []
        for sourceId in uniqueIds {
            guard let summary = sourceManagement.summary(for: sourceId),
                  summary.ownership != "external",
                  var memberDraft = draft(for: sourceId) else {
                continue
            }
            let nextLeafIds = enabled ? summary.leafs.map(\.id).sorted() : []
            guard Set(memberDraft.selectedLeafIds) != Set(nextLeafIds) else { continue }
            memberDraft.selectedLeafIds = nextLeafIds
            submitGroupConfiguration(sourceId: sourceId, scope: scope, configuration: memberDraft)
            mutatedIds.append(sourceId)
        }
        for sourceId in mutatedIds {
            await groupConfiguration.waitForSettled(sourceId: sourceId, scope: scope)
        }
        if let lastId = mutatedIds.last {
            presentGroupConfigurationOutcome(sourceId: lastId, scope: scope)
        }
    }

    func setTargetEnabled(_ target: String, enabled: Bool, sourceIds: [String]) async {
        guard isCurrentProjectScopeAvailable else { return }
        let uniqueIds = Array(NSOrderedSet(array: sourceIds).compactMap { $0 as? String })
        for sourceId in uniqueIds {
            guard let summary = sourceManagement.summary(for: sourceId),
                  summary.ownership != "external" else {
                continue
            }
            await setTargetEnabled(target, enabled: enabled, sourceId: sourceId, expectedCurrentEnabled: nil)
        }
    }

    func tagBatchActionableSourceIds(
        from visibleCards: [GroupCardModel],
        taggedSourceIdSet: Set<String>
    ) -> [String] {
        HomeTagAgentBatchResolver.actionableSourceIds(
            from: visibleCards,
            taggedSourceIdSet: taggedSourceIdSet,
            isActionableSource: { sourceId in
                guard let summary = sourceManagement.summary(for: sourceId) else { return false }
                return summary.ownership != "external"
            }
        )
    }

    func tagBatchTargetToggleItems(for sourceIds: [String]) -> [HomeTagAgentToggleItem] {
        let scope = currentProjectScope()
        return HomeTagAgentBatchResolver.toggleItems(
            targetIds: visibleTargetIds(),
            sourceIds: sourceIds,
            labelForTarget: { importTargetLabel(for: $0) },
            triStateForSourceTarget: { sourceId, targetId in
                guard let sourceDraft = draft(for: sourceId) else { return .none }
                let summary = sourceManagement.summary(for: sourceId)
                return resolvedTargetSelectionState(
                    for: targetId,
                    draft: sourceDraft,
                    summary: summary,
                    scope: scope
                )
            }
        )
    }

    func setAllTargetsEnabled(_ enabled: Bool, sourceIds: [String]) async {
        guard isCurrentProjectScopeAvailable else { return }
        let scope = currentProjectScope()
        let targetIds = visibleTargetIds()
        guard !targetIds.isEmpty else { return }
        let visibleSet = Set(targetIds)
        let uniqueIds = Array(NSOrderedSet(array: sourceIds).compactMap { $0 as? String })
        var mutatedIds: [String] = []
        for sourceId in uniqueIds {
            guard let summary = sourceManagement.summary(for: sourceId),
                  summary.ownership != "external",
                  var memberDraft = draft(for: sourceId) else {
                continue
            }
            let hiddenTargets = memberDraft.enabledTargets.filter { !visibleSet.contains($0) }
            let nextVisibleTargets = enabled ? targetIds : []
            memberDraft.enabledTargets = normalizedTargets(hiddenTargets + nextVisibleTargets)
            if scope == .global {
                for targetId in targetIds {
                    sourceManagement.setTargetSelectionState(
                        sourceId: sourceId,
                        targetId: targetId,
                        state: enabled ? TargetSelectionTriState.all.rawValue : TargetSelectionTriState.none.rawValue
                    )
                }
            }
            groupConfiguration.edit(
                sourceId: sourceId,
                scope: scope,
                intent: .replace(.init(
                    selectedLeafIds: memberDraft.selectedLeafIds,
                    enabledTargets: memberDraft.enabledTargets,
                    enabledTargetsByLeafId: nil
                )),
                forceCommit: true
            )
            mutatedIds.append(sourceId)
        }
        for sourceId in mutatedIds {
            await groupConfiguration.waitForSettled(sourceId: sourceId, scope: scope)
        }
        if let lastId = mutatedIds.last {
            presentGroupConfigurationOutcome(sourceId: lastId, scope: scope)
        }
    }

    func updateSources(_ sourceIds: [String]) async {
        let uniqueIds = Array(NSOrderedSet(array: sourceIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }).compactMap { $0 as? String })
        guard !uniqueIds.isEmpty else {
            showToast(style: .neutral, text: localizedText("toast.update.none"))
            return
        }
        if uniqueIds.count == 1 {
            await updateSource(uniqueIds[0])
            return
        }
        await groupOperations.enqueueBulkUpdate(sourceIds: uniqueIds)
        externalStateWatcher?.recordCurrentFingerprint()
    }

    func retryConfiguration(sourceId: String) {
        guard isCurrentProjectScopeAvailable else { return }
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) != nil {
            for memberId in authorGroupMemberSourceIds(for: sourceId) {
                groupConfiguration.retry(sourceId: memberId, scope: currentProjectScope())
            }
            return
        }
        groupConfiguration.retry(sourceId: sourceId, scope: currentProjectScope())
    }

    func retryConfiguration(for card: ImportViewModel.Card) {
        guard let summary = installedSummary(for: card) else {
            return
        }
        retryConfiguration(sourceId: summary.sourceId)
    }

    func isSaving(sourceId: String? = nil) -> Bool {
        guard let sourceId else { return false }
        guard let phase = groupConfiguration.state(for: sourceId, scope: currentProjectScope())?.phase else {
            return false
        }
        return phase == .saving || phase == .pending
    }

    func importConfigurationDraft(for card: ImportViewModel.Card) -> ImportDraftState? {
        guard let summary = installedSummary(for: card),
              let currentDraft = draft(for: summary.sourceId) else {
            return nil
        }

        return ImportDraftState(
            selectedSkills: card.skills.filter { skill in
                guard let leafId = importLeafId(for: skill, summary: summary) else {
                    return false
                }
                return currentDraft.selectedLeafIds.contains(leafId)
            }.map(\.selection),
            enabledTargetIds: currentDraft.enabledTargets
        )
    }

    func configurationSaveState(for card: ImportViewModel.Card) -> SaveState {
        guard let summary = installedSummary(for: card) else {
            return SaveState(phase: .idle, detail: nil)
        }
        return saveState(for: summary.sourceId)
    }

    func saveImportConfiguration(for card: ImportViewModel.Card, draft: ImportDraftState) {
        guard isCurrentProjectScopeAvailable else { return }
        let scope = currentProjectScope()
        guard let summary = installedSummary(for: card),
              let currentConfiguration = groupConfiguration.configuration(
                  for: summary.sourceId,
                  scope: scope
              ) else {
            return
        }

        let availableTargets = selectableTargetIdsForConfiguration().union(summary.enabledTargets)
        for targetId in Set(draft.enabledTargetIds).subtracting(currentConfiguration.enabledTargets)
            where !availableTargets.contains(targetId) {
            groupConfiguration.edit(
                sourceId: summary.sourceId,
                scope: scope,
                intent: .setTarget(identifier: targetId, enabled: true)
            )
            return
        }

        var nextSelectedLeafIds = Set(currentConfiguration.selectedLeafIds)
        if !card.skills.isEmpty {
            let selectedSkillIds = Set(ImportSkillSelectionResolver.selectedSkillIds(for: card.skills, draft: draft))
            for skill in card.skills {
                guard let resolvedLeafId = importLeafId(for: skill, summary: summary) else {
                    continue
                }
                if selectedSkillIds.contains(skill.id) {
                    nextSelectedLeafIds.insert(resolvedLeafId)
                } else {
                    nextSelectedLeafIds.remove(resolvedLeafId)
                }
            }
        }

        groupConfiguration.edit(
            sourceId: summary.sourceId,
            scope: scope,
            intent: .replace(.init(
                selectedLeafIds: Array(nextSelectedLeafIds),
                enabledTargets: draft.enabledTargetIds
            ))
        )
    }

    func skillSelectionState(sourceId: String? = nil) -> SelectionState {
        guard let summary = sourceManagement.summary(for: sourceId), let draft = draft(for: sourceId) else {
            return .empty
        }
        let treeState = TreeSelectionState(allLeafIds: summary.leafs.map(\.id), selectedLeafIds: draft.selectedLeafIds)
        return getParentSelectionState(treeState)
    }

    private func resolvedTargetSelectionState(
        for targetId: String,
        draft: GroupConfiguration.Configuration,
        summary: SourceManagement.WorkflowSummary?,
        scope: ProjectScopeSelection,
        precomputedLeafIds: [String]? = nil
    ) -> TargetSelectionTriState {
        if draft.enabledTargetsByLeafId != nil || scope != .global {
            let leafIds = precomputedLeafIds ?? summary?.leafs.map(\.id) ?? []
            return draft.targetSelectionState(for: targetId, leafIds: leafIds)
        }
        guard draft.enabledTargets.contains(targetId) else {
            return .none
        }
        if summary?.targetSelectionStateByTarget[targetId] == TargetSelectionTriState.partial.rawValue {
            return .partial
        }
        return .all
    }

    func targetSelectionState(sourceId: String? = nil) -> SelectionState {
        if sourceManagement.summary(for: sourceId)?.ownership == "external" { return .empty }
        guard let sourceId = resolveSourceId(sourceId),
              let draft = draft(for: sourceId) else { return .empty }
        let targetIds = visibleTargetIds()
        guard !targetIds.isEmpty else { return .empty }
        let summary = sourceManagement.summary(for: sourceId)
        let scope = currentProjectScope()
        var allCount = 0
        var partialCount = 0
        for targetId in targetIds {
            switch resolvedTargetSelectionState(for: targetId, draft: draft, summary: summary, scope: scope) {
            case .all:
                allCount += 1
            case .partial:
                partialCount += 1
            case .none:
                break
            }
        }
        if allCount == targetIds.count { return .full }
        if allCount == 0 && partialCount == 0 { return .empty }
        return .partial
    }

    func isSkillEnabled(_ leafId: String, sourceId: String? = nil) -> Bool {
        draft(for: sourceId)?.selectedLeafIds.contains(leafId) == true
    }

    func toggleAllSkills(sourceId: String? = nil) async {
        guard isCurrentProjectScopeAvailable else { return }
        let scope = currentProjectScope()
        guard let sourceId = resolveSourceId(sourceId) else { return }
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) != nil {
            let memberIds = authorGroupMemberSourceIds(for: sourceId)
            let allSelected = memberIds.allSatisfy { memberId in
                guard let summary = sourceManagement.summary(for: memberId),
                      let memberDraft = draft(for: memberId) else { return true }
                return summary.leafs.allSatisfy { memberDraft.selectedLeafIds.contains($0.id) }
            }
            await setAllSkillsEnabled(!allSelected, sourceIds: memberIds)
            return
        }
        guard let summary = sourceManagement.summary(for: sourceId), var draft = draft(for: sourceId) else { return }

        let treeState = TreeSelectionState(allLeafIds: summary.leafs.map(\.id), selectedLeafIds: draft.selectedLeafIds)
        let nextState = toggleParent(treeState)
        draft.selectedLeafIds = nextState.selectedLeafIds
        submitGroupConfiguration(sourceId: sourceId, scope: scope, configuration: draft)
        await groupConfiguration.waitForSettled(sourceId: sourceId, scope: scope)
        presentGroupConfigurationOutcome(sourceId: sourceId, scope: scope)
    }

    func setSkillEnabled(_ leafId: String, enabled: Bool, sourceId: String? = nil) async {
        guard isCurrentProjectScopeAvailable else { return }
        let scope = currentProjectScope()
        guard let resolvedId = resolveSourceId(sourceId) else { return }
        let targetSourceId: String
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: resolvedId) != nil {
            let memberIds = authorGroupMemberSourceIds(for: resolvedId)
            guard let ownerId = memberIds.first(where: { memberId in
                sourceManagement.summary(for: memberId)?.leafs.contains(where: { $0.id == leafId }) == true
            }) else { return }
            targetSourceId = ownerId
        } else {
            targetSourceId = resolvedId
        }
        guard let summary = sourceManagement.summary(for: targetSourceId), let draft = draft(for: targetSourceId) else { return }
        guard summary.leafs.contains(where: { $0.id == leafId }) else { return }

        let selectedLeafIds = Set(draft.selectedLeafIds)
        guard selectedLeafIds.contains(leafId) != enabled else { return }

        groupConfiguration.edit(
            sourceId: targetSourceId,
            scope: scope,
            intent: .setSkill(identifier: leafId, enabled: enabled)
        )
        await groupConfiguration.waitForSettled(sourceId: targetSourceId, scope: scope)
        presentGroupConfigurationOutcome(sourceId: targetSourceId, scope: scope)
    }

    func setSkillsEnabled(_ leafIds: [String], enabled: Bool, sourceId: String? = nil) async {
        guard isCurrentProjectScopeAvailable else { return }
        let scope = currentProjectScope()
        guard let resolvedId = resolveSourceId(sourceId) else { return }
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: resolvedId) != nil {
            let memberIds = authorGroupMemberSourceIds(for: resolvedId)
            for memberId in memberIds {
                await setSkillsEnabled(leafIds, enabled: enabled, sourceId: memberId)
            }
            return
        }
        guard let summary = sourceManagement.summary(for: resolvedId),
              var draft = draft(for: resolvedId) else { return }
        let validLeafIds = Set(summary.leafs.map(\.id))
        let targetLeafIds = Set(leafIds).intersection(validLeafIds)
        guard !targetLeafIds.isEmpty else { return }

        var selected = Set(draft.selectedLeafIds)
        let original = selected
        if enabled {
            selected.formUnion(targetLeafIds)
        } else {
            selected.subtract(targetLeafIds)
        }
        guard selected != original else { return }

        draft.selectedLeafIds = Array(selected).sorted()
        submitGroupConfiguration(sourceId: resolvedId, scope: scope, configuration: draft)
        await groupConfiguration.waitForSettled(sourceId: resolvedId, scope: scope)
        presentGroupConfigurationOutcome(sourceId: resolvedId, scope: scope)
    }

    func toggleAllTargets(sourceId: String? = nil) async {
        guard isCurrentProjectScopeAvailable else { return }
        let scope = currentProjectScope()
        guard let sourceId = resolveSourceId(sourceId) else { return }
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) != nil {
            let memberIds = authorGroupMemberSourceIds(for: sourceId)
            let targetIds = visibleTargetIds()
            let allFull = !targetIds.isEmpty && memberIds.allSatisfy { memberId in
                guard let summary = sourceManagement.summary(for: memberId),
                      summary.ownership != "external",
                      let memberDraft = draft(for: memberId) else { return true }
                return targetIds.allSatisfy {
                    resolvedTargetSelectionState(for: $0, draft: memberDraft, summary: summary, scope: scope) == .all
                }
            }
            await setAllTargetsEnabled(!allFull, sourceIds: memberIds)
            return
        }
        guard var draft = draft(for: sourceId) else { return }

        let targetIds = visibleTargetIds()
        guard !targetIds.isEmpty else { return }
        let summary = sourceManagement.summary(for: sourceId)
        let currentSelection = targetSelectionState(sourceId: sourceId)
        let turnOn = currentSelection != .full
        let hasPartial = targetIds.contains {
            resolvedTargetSelectionState(for: $0, draft: draft, summary: summary, scope: scope) == .partial
        }
        let visibleSet = Set(targetIds)
        var nextOverrides: [String: [String]]? = nil
        if let existingOverrides = draft.enabledTargetsByLeafId,
           !existingOverrides.isEmpty,
           let leafs = summary?.leafs,
           !leafs.isEmpty {
            var perLeaf: [String: [String]] = [:]
            var unionTargets = Set<String>()
            for leaf in leafs {
                var leafTargets = Set(existingOverrides[leaf.id] ?? draft.enabledTargets)
                if turnOn {
                    leafTargets.formUnion(visibleSet)
                } else {
                    leafTargets.subtract(visibleSet)
                }
                let sorted = Array(leafTargets).sorted()
                perLeaf[leaf.id] = sorted
                unionTargets.formUnion(sorted)
            }
            let sortedUnion = normalizedTargets(Array(unionTargets))
            let compacted = perLeaf.filter { $0.value != sortedUnion }
            draft.enabledTargets = sortedUnion
            nextOverrides = compacted.isEmpty ? nil : compacted
        } else {
            let hiddenTargets = draft.enabledTargets.filter { !visibleSet.contains($0) }
            let nextVisibleTargets = turnOn ? targetIds : []
            draft.enabledTargets = normalizedTargets(hiddenTargets + nextVisibleTargets)
        }
        if scope == .global {
            for targetId in targetIds {
                sourceManagement.setTargetSelectionState(
                    sourceId: sourceId,
                    targetId: targetId,
                    state: turnOn ? TargetSelectionTriState.all.rawValue : TargetSelectionTriState.none.rawValue
                )
            }
        }
        groupConfiguration.edit(
            sourceId: sourceId,
            scope: scope,
            intent: .replace(.init(
                selectedLeafIds: draft.selectedLeafIds,
                enabledTargets: draft.enabledTargets,
                enabledTargetsByLeafId: nextOverrides
            )),
            forceCommit: turnOn && hasPartial
        )
        await groupConfiguration.waitForSettled(sourceId: sourceId, scope: scope)
        presentGroupConfigurationOutcome(sourceId: sourceId, scope: scope)
    }

    func isTargetEnabled(_ target: String) -> Bool {
        guard let groupId = selectedGroupId, let draft = draft(for: groupId) else { return false }
        return draft.enabledTargets.contains(target)
    }

    func setTargetEnabled(_ target: String, enabled: Bool, sourceId: String? = nil, expectedCurrentEnabled: Bool? = nil) async {
        guard isCurrentProjectScopeAvailable else { return }
        let scope = currentProjectScope()
        guard let groupId = resolveSourceId(sourceId) else { return }
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: groupId) != nil {
            await setTargetEnabled(target, enabled: enabled, sourceIds: authorGroupMemberSourceIds(for: groupId))
            return
        }
        guard let draft = draft(for: groupId) else { return }

        let summary = sourceManagement.summary(for: groupId)
        let currentTriState = resolvedTargetSelectionState(for: target, draft: draft, summary: summary, scope: scope)
        let isPartial = currentTriState == .partial

        if isPartial {
            if scope == .global {
                sourceManagement.setTargetSelectionState(
                    sourceId: groupId,
                    targetId: target,
                    state: enabled ? TargetSelectionTriState.all.rawValue : TargetSelectionTriState.none.rawValue
                )
            }
            groupConfiguration.edit(
                sourceId: groupId,
                scope: scope,
                intent: .setTarget(identifier: target, enabled: enabled),
                forceCommit: true
            )
            await groupConfiguration.waitForSettled(sourceId: groupId, scope: scope)
            presentGroupConfigurationOutcome(sourceId: groupId, scope: scope)
            return
        }

        let currentlyEnabled = currentTriState != .none
        if let expectedCurrentEnabled, currentlyEnabled != expectedCurrentEnabled { return }
        guard currentlyEnabled != enabled else { return }

        if scope == .global {
            sourceManagement.setTargetSelectionState(
                sourceId: groupId,
                targetId: target,
                state: enabled ? TargetSelectionTriState.all.rawValue : TargetSelectionTriState.none.rawValue
            )
        }
        groupConfiguration.edit(
            sourceId: groupId,
            scope: scope,
            intent: .setTarget(identifier: target, enabled: enabled)
        )
        await groupConfiguration.waitForSettled(sourceId: groupId, scope: scope)
        presentGroupConfigurationOutcome(sourceId: groupId, scope: scope)
    }

    private func submitGroupConfiguration(
        sourceId: String,
        scope: ProjectScopeSelection,
        configuration: GroupConfiguration.Configuration
    ) {
        guard isCurrentProjectScopeAvailable else { return }
        groupConfiguration.edit(
            sourceId: sourceId,
            scope: scope,
            intent: .replace(.init(
                selectedLeafIds: configuration.selectedLeafIds,
                enabledTargets: configuration.enabledTargets,
                enabledTargetsByLeafId: configuration.enabledTargetsByLeafId
            ))
        )
    }

    var isCurrentProjectScopeAvailable: Bool {
        guard case .project(let projectId) = currentProjectScope() else {
            return true
        }
        return recentProjectScopes.first(where: { $0.projectId == projectId })?.isAvailable ?? true
    }

    private func presentGroupConfigurationOutcome(sourceId: String, scope: ProjectScopeSelection) {
        guard let state = groupConfiguration.state(for: sourceId, scope: scope) else { return }
        if let response = state.failureResponse {
            showBridgeCommandFailure(response)
        }
    }

    @discardableResult
    func bootstrap() async -> Bool {
        stateManager.setLoadState(.loading)
        do {
            let warnings = try await sourceManagement.bootstrap()
            detectedTargets = sourceManagement.detectedTargetIds()
            stateManager.setLatestWarnings(warnings)
            stateManager.setLoadState(.ready)
            stateManager.setHealthStatus(warnings.isEmpty ? .healthy : .warnings)
            await migrateLegacyPinnedSourceIdsIfNeeded()
            Task { [weak self] in await self?.importLogic.loadImportPageIfNeeded() }
            Task { [weak self] in await self?.refreshLocalGitAssociations() }
            Task { [weak self] in
                guard let self else { return }
                _ = try? await self.usageQuery.refreshUsage(trigger: "bootstrap")
            }
            startSkillUpdateAutomationIfNeeded()
            startExternalStateWatcherIfNeeded()
            Task { [weak self] in await self?.onBootstrapPortableSync?() }
            return true
        } catch {
            do {
                let response = try await sourceManagement.refreshList()
                detectedTargets = sourceManagement.detectedTargetIds()
                stateManager.setLatestWarnings([
                    BridgeIssue(
                        code: "BOOTSTRAP_FALLBACK",
                        message: "Workspace bootstrap failed; loaded the saved skill list. (\(firstErrorLine(from: error)))"
                    )
                ] + response.warnings)
                stateManager.setLoadState(.ready)
                stateManager.setHealthStatus(.warnings)
                startExternalStateWatcherIfNeeded()
                Task { [weak self] in await self?.onBootstrapPortableSync?() }
            } catch {
                stateManager.setLoadState(.failed(error.localizedDescription))
                stateManager.setHealthStatus(.error)
            }
            return false
        }
    }

    private func startSkillUpdateAutomationIfNeeded() {
        skillUpdateAutomationTask?.cancel()
        let settings = settingsStore.load()
        guard settings.skillUpdateEnabled else { return }
        let interval = max(15, settings.skillUpdateIntervalMinutes) * 60
        let mode = settings.skillUpdateMode
        skillUpdateAutomationTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .seconds(120))
            } catch {
                return
            }
            while !Task.isCancelled {
                do {
                    let response = try await self.bridgeClient.checkUpdates(sourceIds: nil, projectIds: nil, forceScan: false)
                    if mode == "safe-auto-update", let data = response.data?.value as? [String: Any], let items = data["items"] as? [[String: Any]] {
                        let safeSourceIds = items.compactMap { item -> String? in
                            guard item["status"] as? String == "update-available",
                                  (item["localChanges"] as? [[String: Any]])?.isEmpty != false,
                                  (item["removed"] as? [[String: Any]])?.isEmpty != false else { return nil }
                            return item["sourceId"] as? String
                        }
                        if !safeSourceIds.isEmpty {
                            await self.groupOperations.enqueueBulkUpdate(sourceIds: safeSourceIds)
                        }
                    }
                } catch {
                    // Automatic work remains best-effort. The next interval retries.
                }
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    return
                }
            }
        }
    }

    func refreshList() async {
        await refreshList(showProjectScopeToast: false)
    }

    func refreshProjectScopes() async {
        await refreshList(showProjectScopeToast: true)
    }

    func refreshProjectScopeStatus(projectId: String) async {
        do {
            let response = try await projectCommanding.projectScopeStatus(projectId: projectId)
            guard response.ok,
                  let data = response.data?.value as? [String: Any],
                  let status = data["scopeStatus"] as? [String: Any],
                  let git = status["git"] as? [String: Any],
                  let exclude = status["exclude"] as? [String: Any],
                  let overrides = status["overrides"] as? [String: Any] else {
                return
            }
            let worktrees = git["worktrees"] as? [[String: Any]] ?? []
            let issues = status["issues"] as? [[String: Any]] ?? []
            projectScopeStatusByProjectId[projectId] = ProjectScopeStatusSummary(
                gitStatus: git["status"] as? String ?? "unavailable",
                gitKind: git["kind"] as? String ?? "none",
                worktreeCount: worktrees.count,
                excludeStatus: exclude["status"] as? String ?? "not-applicable",
                overrideSupported: overrides["supported"] as? Bool ?? false,
                issueCount: issues.count
            )
        } catch {
            projectScopeStatusByProjectId[projectId] = ProjectScopeStatusSummary(
                gitStatus: "unavailable",
                gitKind: "none",
                worktreeCount: 0,
                excludeStatus: "unavailable",
                overrideSupported: false,
                issueCount: 1
            )
        }
    }

    func syncProjectScope(projectId: String) async {
        guard syncingProjectScopeId == nil else { return }
        syncingProjectScopeId = projectId
        defer { syncingProjectScopeId = nil }
        do {
            let response = try await projectCommanding.syncProjectScope(
                projectId: projectId,
                mode: "apply",
                includeWorktrees: false
            )
            if response.ok {
                await refreshProjectScopeStatus(projectId: projectId)
                showToast(style: .success, text: localizedText("project_scope.status.sync_success"))
            } else {
                showBridgeCommandFailure(response)
            }
        } catch {
            showOperationFailureToast(
                fallbackKey: "project_scope.status.sync_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
        }
    }

    func agentEffectiveCacheKey(agentId: String, scope: ProjectScopeSelection) -> String {
        switch scope {
        case .global:
            return "global::\(agentId)"
        case .project(let projectId):
            return "project:\(projectId)::\(agentId)"
        }
    }

    func agentEffectiveSummary(for agentId: String) -> AgentEffectiveSummary? {
        agentEffectiveSummaryByKey[agentEffectiveCacheKey(agentId: agentId, scope: currentProjectScope())]
    }

    func loadAgentEffectiveSummary(agentId: String) async {
        let scope = currentProjectScope()
        let key = agentEffectiveCacheKey(agentId: agentId, scope: scope)
        agentEffectiveLoadTokenSeed &+= 1
        let token = agentEffectiveLoadTokenSeed
        agentEffectiveLoadTokensByKey[key] = token
        loadingAgentEffectiveKey = key
        defer {
            if loadingAgentEffectiveKey == key && agentEffectiveLoadTokensByKey[key] == token {
                loadingAgentEffectiveKey = nil
            }
        }
        do {
            let response = try await bridgeClient.getAgentEffectiveView(
                agentId: agentId,
                scope: scope,
                sourceIds: nil
            )
            guard agentEffectiveLoadTokensByKey[key] == token else {
                return
            }
            guard response.ok, let data = response.data?.value as? [String: Any] else {
                return
            }
            let groupIds = data["enabledGroupIds"] as? [String] ?? []
            let rawSkills = data["skills"] as? [[String: Any]] ?? []
            let skills: [AgentEffectiveSkillItem] = rawSkills.enumerated().map { idx, item in
                let sourceId = item["sourceId"] as? String ?? ""
                let leafId = item["leafId"] as? String ?? "\(idx)"
                return AgentEffectiveSkillItem(
                    id: "\(sourceId):\(leafId)",
                    groupTitle: item["groupTitle"] as? String ?? sourceId,
                    skillTitle: item["skillTitle"] as? String ?? leafId,
                    estimatedTokens: item["estimatedTokens"] as? Int
                )
            }
            let estimatedTokenCount = data["estimatedTokenCount"] as? Int
            let incompleteTokenEstimate = data["incompleteTokenEstimate"] as? Bool ?? false
            agentEffectiveSummaryByKey[key] = AgentEffectiveSummary(
                agentId: agentId,
                groupCount: groupIds.count,
                skillCount: skills.count,
                estimatedTokenCount: estimatedTokenCount,
                incompleteTokenEstimate: incompleteTokenEstimate,
                skills: skills
            )
        } catch {
            // Keep prior cached summary if any.
        }
    }

    func upsertProject(projectId: String? = nil, projectPath: String, title: String) async -> Bool {
        let trimmedPath = projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return false }
        do {
            let response = try await projectCommanding.upsertProject(
                projectId: projectId,
                projectPath: trimmedPath,
                title: trimmedTitle.isEmpty ? nil : trimmedTitle
            )
            guard response.ok else {
                showBridgeCommandFailure(response)
                return false
            }
            await synchronizeAfterMutation(response)
            showToast(
                style: .success,
                text: localizedText(
                    projectId == nil ? "project_scope.editor.add_success" : "project_scope.editor.edit_success",
                    trimmedTitle.isEmpty ? URL(fileURLWithPath: trimmedPath).lastPathComponent : trimmedTitle
                )
            )
            return true
        } catch {
            showOperationFailureToast(
                fallbackKey: "project_scope.editor.save_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return false
        }
    }

    func copyAgentConfiguration(
        fromAgentId: String,
        toAgentIds: [String],
        conflictPolicy: String
    ) async -> Bool {
        let validTargets = Array(NSOrderedSet(array: toAgentIds.filter { $0 != fromAgentId })) as? [String] ?? []
        guard !isCopyingAgentConfiguration, !validTargets.isEmpty else { return false }
        isCopyingAgentConfiguration = true
        defer { isCopyingAgentConfiguration = false }
        do {
            let scope = currentProjectScope()
            for toAgentId in validTargets {
                let response = try await bridgeClient.copyAgentConfiguration(
                    fromAgentId: fromAgentId,
                    toAgentId: toAgentId,
                    scope: scope,
                    sourceIds: nil,
                    conflictPolicy: conflictPolicy
                )
                guard response.ok else {
                    showBridgeCommandFailure(response)
                    return false
                }
            }
            groupConfiguration.reconcileSavedEntries(for: scope)
            await synchronizeState(refreshDoctor: false)
            notifyLocalAuthorityChangedIfSyncEnabled()
            await loadAgentEffectiveSummary(agentId: fromAgentId)
            for toAgentId in validTargets {
                await loadAgentEffectiveSummary(agentId: toAgentId)
            }
            let targetSummary = validTargets.map { importTargetLabel(for: $0) }.joined(separator: "、")
            showToast(
                style: .success,
                text: localizedText(
                    "home.agent_bar.copy_success",
                    importTargetLabel(for: fromAgentId),
                    targetSummary
                )
            )
            return true
        } catch {
            showOperationFailureToast(
                fallbackKey: "home.agent_bar.copy_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return false
        }
    }

    func agentCopyPreview(
        fromAgentId: String,
        toAgentIds: [String],
        replaceTarget: Bool
    ) -> AgentCopyPreview {
        let validTargets = toAgentIds.filter { $0 != fromAgentId }
        guard !validTargets.isEmpty else {
            return AgentCopyPreview(sourceGroupCount: 0, addedGroupCount: 0, keptGroupCount: 0, disabledGroupCount: 0)
        }
        let allScopeCards = groupCards(matching: "")
        let sourceEnabledIds = Set(
            allScopeCards
                .filter { card in
                    card.targets.first(where: { $0.id == fromAgentId })?.isEnabled == true
                }
                .map(\.id)
        )
        var totalAdded = 0
        var totalKept = 0
        var totalDisabled = 0
        for toAgentId in validTargets {
            let targetEnabledIds = Set(
                allScopeCards
                    .filter { card in
                        card.targets.first(where: { $0.id == toAgentId })?.isEnabled == true
                    }
                    .map(\.id)
            )
            totalAdded += sourceEnabledIds.subtracting(targetEnabledIds).count
            totalKept += replaceTarget
                ? sourceEnabledIds.intersection(targetEnabledIds).count
                : targetEnabledIds.count
            totalDisabled += replaceTarget ? targetEnabledIds.subtracting(sourceEnabledIds).count : 0
        }
        return AgentCopyPreview(
            sourceGroupCount: sourceEnabledIds.count,
            addedGroupCount: totalAdded,
            keptGroupCount: totalKept,
            disabledGroupCount: totalDisabled
        )
    }

    func loadRouterSummary() async {
        guard !isLoadingRouterSummary else { return }
        isLoadingRouterSummary = true
        defer { isLoadingRouterSummary = false }
        do {
            let response = try await bridgeClient.inspectRouter()
            guard response.ok,
                  let data = response.data?.value as? [String: Any],
                  let summaries = data["summaries"] as? [[String: Any]] else {
                return
            }
            var parsed: [String: RouterTargetSummary] = [:]
            for item in summaries {
                guard let target = item["target"] as? String else { continue }
                parsed[target] = RouterTargetSummary(
                    target: target,
                    mode: item["mode"] as? String ?? "direct",
                    routedCount: item["routedCount"] as? Int ?? 0,
                    directCount: item["directCount"] as? Int ?? 0,
                    usedTokens: item["usedTokens"] as? Int ?? 0,
                    directEstimatedTokens: item["directEstimatedTokens"] as? Int ?? 0,
                    budget: item["budget"] as? Int ?? 1024
                )
            }
            routerSummariesByTarget = parsed
        } catch {
            // Leave prior cached summary intact.
        }
    }

    private func refreshList(showProjectScopeToast: Bool) async {
        stateManager.startRefreshing()
        if showProjectScopeToast {
            showToast(style: .loading, text: localizedText("toast.project_scope.refresh.loading"))
        }
        defer { stateManager.stopRefreshing() }

        do {
            let previousScope = currentProjectScope()
            let sourceToReinspect = selectedSourceId
            groupConfiguration.reconcileSavedEntries(for: previousScope)
            let response = try await sourceManagement.refreshList()
            reloadPrivateNotes()
            detectedTargets = sourceManagement.detectedTargetIds()
            Task { [weak self] in await self?.refreshLocalGitAssociations() }
            if currentProjectScope() != previousScope, let sourceToReinspect {
                await selectSource(sourceToReinspect)
            }
            stateManager.setLatestWarnings(response.warnings)
            stateManager.setHealthStatus(response.warnings.isEmpty ? .healthy : .warnings)
            externalStateWatcher?.recordCurrentFingerprint()
            if showProjectScopeToast {
                showToast(
                    style: .success,
                    text: localizedText(
                        "toast.project_scope.refresh.success",
                        String(recentProjectScopes.count)
                    )
                )
            }
        } catch {
            if showProjectScopeToast {
                showOperationFailureToast(fallbackKey: "toast.project_scope.refresh.failed", fallbackArgument: error.localizedDescription, error: error)
            }
            stateManager.setLoadState(.failed(error.localizedDescription))
        }
    }

    func selectSource(_ sourceId: String) async {
        flushPendingEnrichmentPayloadsIfNeeded()
        stateManager.selectSource(sourceId)
        let scope = currentProjectScope()
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) != nil {
            let memberIds = authorGroupMemberSourceIds(for: sourceId)
            for memberId in memberIds {
                guard !hasFreshDetailProjection(for: memberId) else { continue }
                do {
                    let outcome = try await sourceManagement.inspectSource(memberId, scope: scope, intent: .navigation)
                    guard case .current(let response) = outcome,
                          let payload = validInspectPayload(from: response, sourceId: memberId),
                          let key = scopedSourceKey(sourceId: memberId, scope: scope) else {
                        continue
                    }
                    detailProjectionBySource[key] = DetailProjection(payload: payload, freshness: .fresh)
                } catch {
                    // Continue inspecting remaining member sources.
                }
            }
            if scope == currentProjectScope() {
                detailProjectionRevision &+= 1
                detailLogic.invalidatePreparedDetailContent(for: sourceId)
                scheduleActiveDetailWarmupIfNeeded(sourceId: sourceId)
            }
            return
        }
        do {
            let outcome = try await sourceManagement.inspectSource(sourceId, scope: scope, intent: .navigation)
            guard case .current(let response) = outcome else { return }
            if let payload = validInspectPayload(from: response, sourceId: sourceId),
               let key = scopedSourceKey(sourceId: sourceId, scope: scope) {
                detailProjectionBySource[key] = DetailProjection(payload: payload, freshness: .fresh)
                if scope == currentProjectScope() {
                    detailLogic.invalidatePreparedDetailContent(for: sourceId)
                    let isAwaitingEnrichment = scheduleDetailEnrichmentFetch(sourceId: sourceId)
                    if !isAwaitingEnrichment {
                        scheduleActiveDetailWarmupIfNeeded(sourceId: sourceId)
                    }
                    stateManager.setLatestWarnings(response.warnings)
                }
            } else {
                throw DetailProjectionError.invalidInspectPayload(sourceId)
            }
        } catch {
            showOperationFailureToast(fallbackKey: "toast.details.load_failed", fallbackArgument: sourceId, error: error)
        }
    }

    func runDoctor() async {
        do {
            let (issues, warnings) = try await sourceManagement.runDoctor()
            stateManager.setDoctorIssues(issues)
            stateManager.setLastDoctorError(nil)
            stateManager.setLatestWarnings(warnings)
            stateManager.setHealthStatus(warnings.isEmpty ? .healthy : .warnings)
        } catch {
            stateManager.setHealthStatus(.error)
            stateManager.setLastDoctorError(error.localizedDescription)
        }
    }

    private func startExternalStateWatcherIfNeeded() {
        externalStateWatcher?.start { [weak self] in
            await self?.refreshFromExternalStateChangeIfNeeded()
        }
    }

    func refreshFromExternalStateChangeIfNeeded() async {
        guard loadState == .ready,
              !hasActiveProtectedOperation,
              !isRefreshing,
              !isSyncingExternalState,
              let watcher = externalStateWatcher,
              watcher.pollAndReattachIfNeeded() else {
            return
        }
        isSyncingExternalState = true
        defer { isSyncingExternalState = false }

        do {
            let previousScope = currentProjectScope()
            let activeDetailSourceId: String? = {
                guard case .detail(let sourceId) = currentRoute else { return nil }
                return sourceId
            }()
            groupConfiguration.reconcileSavedEntries(for: previousScope)
            let response = try await sourceManagement.refreshList()
            reloadPrivateNotes()
            detectedTargets = sourceManagement.detectedTargetIds()
            Task { [weak self] in await self?.refreshLocalGitAssociations() }
            stateManager.setLatestWarnings(response.warnings)
            stateManager.setHealthStatus(response.warnings.isEmpty ? .healthy : .warnings)
            watcher.recordCurrentFingerprint()
            await onExternalStateRefreshed?()
            if let activeDetailSourceId,
               sourceIds.contains(activeDetailSourceId)
               || (AuthorGroupingResolver.authorKey(fromAuthorGroupId: activeDetailSourceId) != nil
                   && !authorGroupMemberSourceIds(for: activeDetailSourceId).isEmpty) {
                await selectSource(activeDetailSourceId)
            }
        } catch {
            // Keep existing workspace visible on transient external refresh errors.
        }
    }

    func updateAllGroupsFromHome() async {
        await refreshFromExternalStateChangeIfNeeded()
        let sourceIds = self.sourceIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !sourceIds.isEmpty else {
            showToast(style: .neutral, text: localizedText("toast.update.none"))
            return
        }
        await groupOperations.enqueueBulkUpdate(sourceIds: sourceIds)
        externalStateWatcher?.recordCurrentFingerprint()
    }

    func updateCurrentGroup() async {
        await updateSource(selectedSourceId ?? "")
    }

    func isUpdatingSource(_ sourceId: String) -> Bool {
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) != nil {
            return authorGroupMemberSourceIds(for: sourceId).contains { groupOperations.isUpdatingSource($0) }
        }
        return groupOperations.isUpdatingSource(sourceId)
    }

    func isQueuedUpdateSource(_ sourceId: String) -> Bool {
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) != nil {
            return authorGroupMemberSourceIds(for: sourceId).contains { groupOperations.isQueuedUpdateSource($0) }
        }
        return groupOperations.isQueuedUpdateSource(sourceId)
    }

    func updateSource(_ sourceId: String) async {
        let normalized = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            showToast(style: .error, text: localizedText("toast.update.no_group_selected"))
            return
        }
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: normalized) != nil {
            await updateSources(authorGroupMemberSourceIds(for: normalized))
            return
        }
        await groupOperations.enqueueUpdate(sourceId: normalized)
        externalStateWatcher?.recordCurrentFingerprint()
    }

    private func performQueuedUpdate(sourceId: String) async {
        let operationScope = currentProjectScope()
        do {
            let response = try await sourceManagement.updateSelectedSource(sourceId)
            if let response {
                await synchronizeAfterUpdateMutation(response)
            } else {
                await synchronizeAfterNoOpUpdate()
            }
            registerRecentlyUpdatedSources(from: response?.data?.value)
            let refreshOutcome = await refreshActiveDetailAfterCommittedUpdate(
                affectedSourceIds: [sourceId],
                operationScope: operationScope
            )
            if refreshOutcome == .refreshFailed {
                showToast(style: .neutral, text: localizedText("toast.update.detail_refresh_failed"))
            } else {
                showToast(style: .success, text: .plain(updateSummaryMessage(from: response?.data?.value, fallbackCount: 1)))
            }
        } catch {
            showOperationFailureToast(fallbackKey: "toast.update.failed", fallbackArgument: error.localizedDescription, error: error)
        }
    }

    private enum PostCommitDetailRefreshOutcome: Equatable {
        case notApplicable
        case refreshed
        case refreshFailed
    }

    private func refreshActiveDetailAfterCommittedUpdate(
        affectedSourceIds: Set<String>,
        operationScope: ProjectScopeSelection
    ) async -> PostCommitDetailRefreshOutcome {
        let activeDetailSourceId: String? = {
            guard currentProjectScope() == operationScope,
                  case .detail(let sourceId) = currentRoute,
                  affectedSourceIds.contains(sourceId) else {
                return nil
            }
            return sourceId
        }()

        for sourceId in affectedSourceIds {
            for key in detailProjectionBySource.keys where key.sourceId == sourceId {
                let isActiveTarget = key.scope == operationScope && activeDetailSourceId == sourceId
                if !isActiveTarget {
                    detailProjectionBySource[key]?.freshness = .refreshRequired
                }
            }
            if activeDetailSourceId != sourceId {
                detailLogic.invalidatePreparedDetailContent(for: sourceId)
            }
        }

        guard let sourceId = activeDetailSourceId,
              let key = scopedSourceKey(sourceId: sourceId, scope: operationScope) else {
            return .notApplicable
        }

        let retainedPayload = detailProjectionBySource[key]?.payload
        detailProjectionBySource[key] = DetailProjection(
            payload: retainedPayload,
            freshness: .refreshRequired
        )

        do {
            let outcome = try await sourceManagement.inspectSource(sourceId, scope: operationScope, intent: .postCommit)
            guard case .current(let response) = outcome else {
                return .notApplicable
            }
            guard currentProjectScope() == operationScope,
                  case .detail(let activeSourceId) = currentRoute,
                  activeSourceId == sourceId else {
                return .notApplicable
            }
            guard let payload = validInspectPayload(from: response, sourceId: sourceId) else {
                throw DetailProjectionError.invalidInspectPayload(sourceId)
            }

            detailProjectionBySource[key] = DetailProjection(payload: payload, freshness: .fresh)
            detailLogic.invalidatePreparedDetailContent(for: sourceId)
            scheduleActiveDetailWarmupIfNeeded(sourceId: sourceId)
            stateManager.setLatestWarnings(response.warnings)
            return .refreshed
        } catch {
            guard currentProjectScope() == operationScope,
                  case .detail(let activeSourceId) = currentRoute,
                  activeSourceId == sourceId else {
                return .notApplicable
            }
            return .refreshFailed
        }
    }

    private func performQueuedBulkUpdate(sourceIds: [String]) async {
        let operationScope = currentProjectScope()
        guard let operationId = groupOperations.bulkUpdateId else { return }
        do {
            let response = try await sourceManagement.updateSourcesReturningResponse(sourceIds) { [weak self] event in
                self?.groupOperations.receiveUpdateProgress(event, operationId: operationId)
            }
            await synchronizeAfterUpdateMutation(response)
            registerRecentlyUpdatedSources(from: response.data?.value)
            let committedSourceIds = committedSourceIds(from: response.data?.value)
            let refreshOutcome = await refreshActiveDetailAfterCommittedUpdate(
                affectedSourceIds: committedSourceIds,
                operationScope: operationScope
            )
            if refreshOutcome == .refreshFailed {
                let mutationOutcome = Self.parseBulkUpdateOutcome(
                    requestedCount: sourceIds.count,
                    payload: response.data?.value,
                    warnings: response.warnings
                )
                if mutationOutcome.failedCount > 0 {
                    showToast(
                        style: .neutral,
                        text: localizedText(
                            "toast.update.partial_detail_refresh_failed",
                            String(mutationOutcome.successCount),
                            String(mutationOutcome.failedCount),
                            mutationOutcome.firstFailureMessage ?? localized("toast.update.failed", "update failed")
                        )
                    )
                } else {
                    showToast(style: .neutral, text: localizedText("toast.update.detail_refresh_failed"))
                }
            } else {
                presentBulkUpdateOutcome(requestedCount: sourceIds.count, payload: response.data?.value, warnings: response.warnings)
            }
        } catch {
            showOperationFailureToast(fallbackKey: "toast.update.failed", fallbackArgument: error.localizedDescription, error: error)
        }
    }

    private func committedSourceIds(from payload: Any?) -> Set<String> {
        guard let data = payload as? [String: Any],
              let updated = data["updated"] as? [[String: Any]] else {
            return []
        }
        return Set(updated.compactMap { ($0["sourceId"] as? String)?.nonEmpty })
    }

    var importDisplayGroups: [ImportGroupItem] {
        importLogic.importDisplayGroups
    }

    func isImportingImportGroup(_ groupId: String) -> Bool {
        groupOperations.isImportingImportGroup(groupId)
    }

    func isQueuedImportGroup(_ groupId: String) -> Bool {
        groupOperations.isQueuedImportGroup(groupId)
    }

    func importOperationPhase(for groupId: String) -> GroupOperationQueue.Phase? {
        groupOperations.importOperationPhase(for: groupId)
    }

    func loadImportPageIfNeeded() async {
        await importLogic.loadImportPageIfNeeded()
    }

    func loadRecommendedImportGroups() async {
        await importLogic.loadRecommendedImportGroups()
    }

    func loadLocalImportGroups(path: String?, force: Bool = false, silent: Bool = false) async {
        await importLogic.loadLocalImportGroups(path: path, force: force, silent: silent)
    }

    func previewLocalFolder(path: String, localMode: LocalImportMode) async {
        await importLogic.previewLocalFolder(path: path, localMode: localMode)
    }

    func updateLocalFolderMode(_ localMode: LocalImportMode) {
        importLogic.updateLocalFolderMode(localMode)
    }

    func rescanLocalDiscovery() async {
        if let response = try? await bridgeClient.scanExternalCandidates(refresh: true), response.ok {
            sourceManagement.applyScannedExternalCandidates(response.data?.value)
        }
        _ = try? await sourceManagement.refreshList()
        await importLogic.loadLocalImportGroups(path: nil, force: true)
    }

    func submitImportSearch(_ query: String) async {
        await importLogic.submitImportSearch(query)
    }

    func previewImportGroupIfNeeded(_ groupId: String) async {
        await importLogic.previewImportGroupIfNeeded(groupId)
    }

    func prefetchImportGroupDetailsIfNeeded(_ groupIds: [String]) {
        importLogic.prefetchImportGroupDetailsIfNeeded(groupIds)
    }

    func inspectSkillSecurity(sourceId: String, leafId: String, refresh: Bool = false) async -> SecurityScanViewState {
        do {
            let response = try await detailEnrichmentQuery.inspectSkillSecurity(
                sourceId: sourceId,
                leafId: leafId,
                refresh: refresh
            )
            guard response.ok else {
                return .failed(response.errors.first?.message ?? "Security scan unavailable")
            }
            let payload = response.data?.value as? [String: Any]
            guard let report = BridgePayloadDecoder.securityScanReport(from: payload) else {
                return .failed("Security scan returned an invalid report")
            }
            return .loaded(report)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func importImportGroup(
        groupId: String,
        locator: String,
        selectedSkills: [ImportSkillSelection],
        skillSelectionMode: ImportSkillSelectionMode = .selected,
        enabledTargets: [String],
        acknowledgeSecurityWarnings: Bool = false,
        localMode: String? = nil
    ) async {
        await groupOperations.enqueueImport(
            groupId: groupId,
            locator: locator,
            selectedSkills: selectedSkills,
            skillSelectionMode: skillSelectionMode,
            enabledTargets: enabledTargets,
            acknowledgeSecurityWarnings: acknowledgeSecurityWarnings,
            localMode: localMode
        )
    }

    private func presentBulkUpdateOutcome(requestedCount: Int, payload: Any?, warnings: [BridgeIssue]) {
        let outcome = Self.parseBulkUpdateOutcome(requestedCount: requestedCount, payload: payload, warnings: warnings)

        if outcome.failedCount == 0 {
            showToast(style: .success, text: .plain(updateSummaryMessage(from: payload, fallbackCount: outcome.successCount)))
            return
        }
        if outcome.successCount == 0 {
            showToast(
                style: .error,
                text: localizedText("toast.update.failed", outcome.firstFailureMessage ?? "update failed")
            )
            return
        }
        showToast(
            style: .neutral,
            text: localizedText(
                "toast.update.partial",
                String(outcome.successCount),
                String(outcome.failedCount)
            )
        )
    }

    private struct BulkUpdateOutcome {
        let successCount: Int
        let failedCount: Int
        let firstFailureMessage: String?
    }

    private static func parseBulkUpdateOutcome(
        requestedCount: Int,
        payload: Any?,
        warnings: [BridgeIssue]
    ) -> BulkUpdateOutcome {
        let data = payload as? [String: Any]
        let updatedCount = (data?["updated"] as? [[String: Any]])?.count
        let failedItems = data?["failed"] as? [[String: Any]] ?? []
        let failedFromPayload = failedItems.compactMap { item -> String? in
            (item["message"] as? String)?.nonEmpty ?? (item["code"] as? String)
        }
        let failedFromWarnings = warnings
            .filter { $0.code == "SOURCE_UPDATE_FAILED" }
            .map(\.message)

        let failedMessages = failedFromPayload.isEmpty ? failedFromWarnings : failedFromPayload
        let failedCount = max(failedItems.count, failedFromWarnings.count)
        let successCount = updatedCount ?? max(0, requestedCount - failedCount)
        return BulkUpdateOutcome(
            successCount: successCount,
            failedCount: failedCount,
            firstFailureMessage: failedMessages.first
        )
    }

    func deleteSource(sourceId: String, disposition: SourceRemovalDisposition? = nil) async {
        do {
            let response = try await sourceManagement.deleteSource(sourceId: sourceId, disposition: disposition)
            removeDetailState(for: sourceId)
            if selectedSourceId == sourceId { stateManager.selectSource(nil) }
            await synchronizeState(refreshDoctor: true)
            notifyLocalAuthorityChangedIfSyncEnabled()
            if let first = sourceIds.first {
                await selectSource(first)
            } else {
                requestPage(.home)
            }
            showToast(style: .success, text: uninstallSuccessToastText(sourceId: sourceId, response: response))
        } catch {
            showOperationFailureToast(fallbackKey: "toast.uninstall.failed", fallbackArgument: error.localizedDescription, error: error)
        }
    }

    private func uninstallSuccessToastText(sourceId: String, response: BridgeResponse) -> PresentationText {
        let data = response.data?.value as? [String: Any]
        if let restoredPaths = data?["restoredPaths"] as? [[String: Any]], !restoredPaths.isEmpty {
            return localizedText("toast.uninstall.success.restored", sourceId)
        }
        if let preservedBackups = data?["preservedBackups"] as? [[String: Any]], !preservedBackups.isEmpty {
            if preservedBackups.contains(where: { ($0["trashedPath"] as? String)?.isEmpty == false }) {
                return localizedText("toast.uninstall.success.trashed", sourceId)
            }
            return localizedText("toast.uninstall.success.backed_up", sourceId)
        }
        return localizedText("toast.uninstall.success", sourceId)
    }

    func requestPage(_ page: Page) {
        routeState?.view.currentRoute = Self.route(for: page)
    }

    static func route(for page: Page) -> DesktopRoute {
        switch page {
        case .home: return .home
        case .importPage: return .importPage
        case .virtualGroupOrganizer(let selectedGroupId):
            return .virtualGroupOrganizer(selectedGroupId: selectedGroupId)
        case .usage: return .usage
        case .settings: return .settings
        case .detail(let sourceId): return .detail(sourceId: sourceId)
        }
    }

    // MARK: - Virtual Skill Groups & Legacy Collection Upgrade

    @discardableResult
    func loadVirtualGroupCatalog() async -> VirtualGroupCatalogPayload? {
        isLoadingVirtualGroupCatalog = true
        defer { isLoadingVirtualGroupCatalog = false }
        do {
            let response = try await virtualGroupQuery.virtualGroupCatalog()
            guard response.ok,
                  let catalog = BridgePayloadDecoder.virtualGroupCatalog(from: response.data?.value) else {
                showBridgeCommandFailure(response)
                return nil
            }
            virtualGroupCatalog = catalog
            return catalog
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.virtual_group.load_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return nil
        }
    }

    func upsertVirtualGroup(_ input: VirtualGroupUpsertInput, silentToast: Bool = false) async -> VirtualGroupRecordPayload? {
        guard !isSavingVirtualGroup else { return nil }
        isSavingVirtualGroup = true
        defer { isSavingVirtualGroup = false }
        do {
            let response = try await virtualGroupCommanding.upsertVirtualGroup(input)
            guard response.ok else {
                showBridgeCommandFailure(response)
                return nil
            }
            let rawGroup = (response.data?.value as? [String: Any])?["group"] as? [String: Any]
            let group = rawGroup.flatMap { dict -> VirtualGroupRecordPayload? in
                guard let id = dict["id"] as? String, let displayName = dict["displayName"] as? String else { return nil }
                return VirtualGroupRecordPayload(
                    id: id,
                    displayName: displayName,
                    createdAt: dict["createdAt"] as? String ?? "",
                    updatedAt: dict["updatedAt"] as? String ?? ""
                )
            }
            await refreshList()
            _ = await loadVirtualGroupCatalog()
            externalStateWatcher?.recordCurrentFingerprint()
            notifyLocalAuthorityChangedIfSyncEnabled()
            if !silentToast {
                showToast(
                    style: .success,
                    text: localizedText(
                        input.groupId == nil ? "toast.virtual_group.created" : "toast.virtual_group.saved",
                        group?.displayName ?? input.displayName ?? ""
                    )
                )
            }
            return group
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.virtual_group.save_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return nil
        }
    }

    func assignSourceToVirtualGroup(
        groupId: String,
        sourceId: String,
        includeExceptions: Bool = false
    ) async -> Bool {
        guard !isSavingVirtualGroup else { return false }
        isSavingVirtualGroup = true
        defer { isSavingVirtualGroup = false }
        do {
            let response = try await virtualGroupCommanding.assignToVirtualGroup(
                groupId: groupId,
                sourceId: sourceId,
                leafId: nil,
                relativePath: nil,
                wholeSourceIds: nil,
                leafRefs: nil,
                explicitOriginLeafRefs: nil,
                includeExceptions: includeExceptions
            )
            guard response.ok else {
                showBridgeCommandFailure(response)
                return false
            }
            await refreshList()
            externalStateWatcher?.recordCurrentFingerprint()
            notifyLocalAuthorityChangedIfSyncEnabled()
            let groupName = virtualGroupSummaries.first(where: { $0.sourceId == groupId })?.sourceDisplayName ?? groupId
            showToast(style: .success, text: localizedText("toast.virtual_group.assigned", groupName))
            return true
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.virtual_group.save_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return false
        }
    }

    func dissolveVirtualGroup(groupId: String, silentToast: Bool = false) async -> Bool {
        guard !isSavingVirtualGroup else { return false }
        isSavingVirtualGroup = true
        defer { isSavingVirtualGroup = false }
        do {
            let response = try await virtualGroupCommanding.dissolveVirtualGroup(groupId: groupId)
            guard response.ok else {
                showBridgeCommandFailure(response)
                return false
            }
            removeDetailState(for: groupId)
            if selectedSourceId == groupId {
                stateManager.selectSource(nil)
            }
            if case .detail(let activeId) = currentRoute, activeId == groupId {
                requestPage(.home)
            }
            await refreshList()
            _ = await loadVirtualGroupCatalog()
            externalStateWatcher?.recordCurrentFingerprint()
            notifyLocalAuthorityChangedIfSyncEnabled()
            if !silentToast {
                showToast(style: .success, text: localizedText("toast.virtual_group.dissolved"))
            }
            return true
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.virtual_group.dissolve_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return false
        }
    }

    func previewLegacyCollectionUpgrade(collectionId: String) async -> LegacyCollectionUpgradePreview? {
        do {
            let response = try await virtualGroupQuery.previewLegacyCollectionUpgrade(collectionId: collectionId)
            guard response.ok,
                  let preview = BridgePayloadDecoder.legacyCollectionUpgradePreview(from: response.data?.value) else {
                showBridgeCommandFailure(response)
                return nil
            }
            return preview
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.virtual_group.upgrade_preview_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return nil
        }
    }

    func upgradeLegacyCollection(collectionId: String) async -> LegacyCollectionUpgradeResult? {
        guard !isSavingVirtualGroup else { return nil }
        isSavingVirtualGroup = true
        defer { isSavingVirtualGroup = false }
        do {
            let response = try await virtualGroupCommanding.upgradeLegacyCollection(collectionId: collectionId)
            guard response.ok,
                  let result = BridgePayloadDecoder.legacyCollectionUpgradeResult(from: response.data?.value) else {
                showBridgeCommandFailure(response)
                return nil
            }
            removeDetailState(for: collectionId)
            await refreshList()
            _ = await loadVirtualGroupCatalog()
            externalStateWatcher?.recordCurrentFingerprint()
            notifyLocalAuthorityChangedIfSyncEnabled()
            showToast(
                style: .success,
                text: localizedText("toast.virtual_group.upgraded", result.group.displayName)
            )
            return result
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.virtual_group.upgrade_failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
            return nil
        }
    }

    func loadUsageSnapshot(
        force: Bool = false,
        rangePreset: String = "30d",
        from: String? = nil,
        to: String? = nil
    ) async {
        guard force || usageSnapshot?.rangePreset.rawValue != rangePreset else { return }
        usageLoadState = .loading
        do {
            let response = try await usageQuery.usageSnapshot(rangePreset: rangePreset, from: from, to: to)
            guard response.ok,
                  let snapshot = BridgePayloadDecoder.usageSnapshot(from: response.data?.value as? [String: Any])
            else {
                usageLoadState = .failed(response.errors.first?.message ?? localized("usage.error.load"))
                return
            }
            usageSnapshot = snapshot
            usageLoadState = .ready
        } catch {
            usageLoadState = .failed(error.localizedDescription)
        }
    }

    func loadUsageActivitySnapshot(force: Bool = false) async {
        guard force || usageActivitySnapshot == nil else { return }
        do {
            let response = try await usageQuery.usageSnapshot(rangePreset: "available", from: nil, to: nil)
            guard response.ok,
                  let snapshot = BridgePayloadDecoder.usageSnapshot(from: response.data?.value as? [String: Any])
            else { return }
            usageActivitySnapshot = snapshot
        } catch {
            // The trend remains usable when the independent activity history cannot load.
        }
    }

    func refreshUsageAnalytics() async {
        usageLoadState = .loading
        do {
            let response = try await usageQuery.refreshUsage(trigger: "manual")
            guard response.ok else {
                usageLoadState = .failed(response.errors.first?.message ?? localized("usage.error.refresh"))
                return
            }
            await loadUsageSnapshot(force: true, rangePreset: "30d")
            await loadUsageActivitySnapshot(force: true)
        } catch {
            usageLoadState = .failed(error.localizedDescription)
        }
    }

    func detailViewData(for sourceId: String) -> DetailViewData? {
        detailInput(for: sourceId).map {
            detailLogic.detailViewData(
                for: $0,
                schedulesWarmup: detailEnrichmentTasksBySourceId[sourceId] == nil
            )
        }
    }

    func hasPreparedOrScheduledDetailContent(for sourceId: String) -> Bool {
        detailLogic.hasPreparedOrScheduledDetailContent(for: sourceId)
    }

    func detailSnapshot(for sourceId: String) -> DetailViewModel.Snapshot? {
        let scope = currentProjectScope()
        let visibleIds = visibleTargetIds()
        let customAgents = routeState?.settings.customAgents ?? []
        let cacheKey = DetailSnapshotCacheKey(
            sourceId: sourceId,
            scope: scope,
            projectPath: currentProjectPath(),
            localeIdentifier: Self.presentationLocale.identifier,
            sourceRevision: sourceManagement.mutationRevision,
            configRevision: groupConfiguration.mutationRevision,
            enrichmentRevision: detailEnrichmentRevision,
            projectionRevision: detailProjectionRevision,
            preparedRevision: detailLogic.preparedContentRevision,
            awaitingEnrichment: detailEnrichmentTasksBySourceId[sourceId] != nil,
            visibleTargetIds: visibleIds,
            customAgents: customAgents
        )
        if detailSnapshotCacheKey == cacheKey {
            return cachedDetailSnapshot
        }
        guard let detail = detailViewData(for: sourceId) else {
            detailSnapshotCacheKey = cacheKey
            cachedDetailSnapshot = nil
            return nil
        }
        let snapshot = DetailViewModel.Snapshot(detail: detail)
        detailSnapshotCacheKey = cacheKey
        cachedDetailSnapshot = snapshot
        return snapshot
    }

    func groupDocument(for sourceId: String, documentId: String) async -> DocumentTab? {
        guard let input = detailInput(for: sourceId) else { return nil }
        return await detailLogic.groupDocument(for: sourceId, documentId: documentId, input: input)
    }

    func hasFreshDetailProjection(for sourceId: String) -> Bool {
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) != nil {
            let memberIds = authorGroupMemberSourceIds(for: sourceId)
            return !memberIds.isEmpty && memberIds.allSatisfy { hasFreshDetailProjection(for: $0) }
        }
        guard let key = scopedSourceKey(sourceId: sourceId, scope: currentProjectScope()) else {
            return false
        }
        return detailFreshness(for: key) == .fresh
    }

    func isInspectRequestInFlight(for sourceId: String) -> Bool {
        if AuthorGroupingResolver.authorKey(fromAuthorGroupId: sourceId) != nil {
            return authorGroupMemberSourceIds(for: sourceId).contains {
                sourceManagement.isInspectRequestInFlight(for: $0, scope: currentProjectScope())
            }
        }
        return sourceManagement.isInspectRequestInFlight(for: sourceId, scope: currentProjectScope())
    }

    func shouldInspectDetail(for sourceId: String) -> Bool {
        !hasFreshDetailProjection(for: sourceId) && !isInspectRequestInFlight(for: sourceId)
    }

    private func detailFreshness(for key: ScopedSourceKey) -> DetailFreshness {
        detailProjectionBySource[key]?.freshness ?? .absent
    }

    func bindRouteState(_ state: DesktopAppState) {
        routeState = state
        cachedSelectedProjectScope = state.settings.selectedProjectScope
        cachedRecentProjectScopes = state.settings.recentProjectScopes
        projectScopeChangeToken &+= 1
    }

    func enabledGroupCount(forProjectId projectId: String) -> Int {
        groupConfiguration.enabledGroupCount(for: .project(projectId), sourceIds: sourceIds)
    }

    func selectProjectScope(_ scope: ProjectScopeSelection) async {
        let normalizedScope: ProjectScopeSelection
        switch scope {
        case .global:
            normalizedScope = .global
        case .project(let projectId):
            normalizedScope = recentProjectScopes.contains(where: { $0.projectId == projectId }) ? .project(projectId) : .global
        }

        guard selectedProjectScope != normalizedScope else {
            return
        }

        let didInitializeProjectDrafts = groupConfiguration.ensureProjectScopeInitializedIfNeeded(for: normalizedScope)
        routeState?.view.selectedHomeSourceIds.removeAll()
        routeState?.view.isHomeBulkSelectionMode = false
        cachedSelectedProjectScope = normalizedScope
        routeState?.settings.selectedProjectScope = normalizedScope
        persistProjectScopeSettingsIfNeeded()
        projectScopeChangeToken &+= 1
        if let sourceId = selectedSourceId {
            await selectSource(sourceId)
        }

        pendingProjectScopeSyncCount += 1
        Task { [weak self] in
            guard let self else { return }
            defer { self.pendingProjectScopeSyncCount = max(0, self.pendingProjectScopeSyncCount - 1) }
            do {
                let response = try await self.projectCommanding.selectProjectScope(normalizedScope)
                if !response.ok {
                    self.showBridgeCommandFailure(response)
                }
            } catch {
                self.showOperationFailureToast(
                    fallbackKey: "toast.project_scope.refresh.failed",
                    fallbackArgument: self.firstErrorLine(from: error),
                    error: error
                )
            }
        }

        showToast(
            style: .success,
            text: localizedText(
                didInitializeProjectDrafts
                    ? "toast.project_scope.initialized"
                    : "toast.project_scope.switched",
                projectScopeTitle(for: normalizedScope)
            )
        )
    }

    func forgetProject(_ projectId: String) async {
        do {
            let response = try await projectCommanding.forgetProject(projectId: projectId)
            guard response.ok else {
                showBridgeCommandFailure(response)
                return
            }
            groupConfiguration.forgetProject(projectId)
            if let data = response.data?.value as? [String: Any] {
                applyProjectScopeState(data)
                if let cleanup = data["projectCleanup"] as? [String: Any],
                   let status = cleanup["status"] as? String,
                   status != "complete" {
                    let message = (cleanup["message"] as? String)?.nonEmpty
                        ?? localizedText("toast.project_scope.forget.cleanup_failed").resolve(locale: Self.presentationLocale)
                    showToast(style: .error, text: .plain(message))
                }
            }
            await refreshList(showProjectScopeToast: false)
        } catch {
            showOperationFailureToast(
                fallbackKey: "toast.project_scope.refresh.failed",
                fallbackArgument: firstErrorLine(from: error),
                error: error
            )
        }
    }

    var selectedProjectScope: ProjectScopeSelection {
        _ = projectScopeChangeToken
        return routeState?.settings.selectedProjectScope ?? cachedSelectedProjectScope
    }

    var recentProjectScopes: [RecentProjectScopeItem] {
        _ = projectScopeChangeToken
        return routeState?.settings.recentProjectScopes ?? cachedRecentProjectScopes
    }

    func projectionNameMap(for sourceId: String? = nil) -> [String: String] {
        guard let sourceId = resolveSourceId(sourceId) else {
            return [:]
        }
        return buildProjectionNameMap(
            summaries: projectionSummaries(),
            drafts: projectionDrafts(),
            sourceId: sourceId
        )
    }

    @ObservationIgnored private static let iso8601DateFormatter = ISO8601DateFormatter()
    @ObservationIgnored private static var relativeDateFormattersByLocaleId: [String: RelativeDateTimeFormatter] = [:]

    func relativeUpdateLabel(_ updatedAt: String) -> String {
        guard let date = Self.iso8601DateFormatter.date(from: updatedAt) else {
            return localized("detail.updated.unavailable")
        }

        let locale = Self.presentationLocale
        let formatter: RelativeDateTimeFormatter
        if let cached = Self.relativeDateFormattersByLocaleId[locale.identifier] {
            formatter = cached
        } else {
            let created = RelativeDateTimeFormatter()
            created.locale = locale
            created.unitsStyle = .full
            Self.relativeDateFormattersByLocaleId[locale.identifier] = created
            formatter = created
        }

        let referenceDate = Self.currentDateProvider()
        let effectiveDate = date > referenceDate ? referenceDate : date
        let relativeValue = formatter.localizedString(for: effectiveDate, relativeTo: referenceDate)
        return localized("detail.updated.relative", relativeValue)
    }

    func gitHubRepoContext(locator: String, lockPayload: [String: Any]) -> DetailLogic.GitHubRepoContext? {
        let candidates = [
            lockPayload["githubRepo"] as? String,
            lockPayload["canonicalRepo"] as? String,
            locator
        ]
        guard let normalized = candidates.compactMap({ ImportRepositoryIdentity.normalizedGitHubRepo($0) }).first else {
            return nil
        }
        let parts = normalized.split(separator: "/")
        guard parts.count >= 2 else { return nil }
        let owner = String(parts[0])
        let repo = String(parts[1])
        let revision = (lockPayload["commitSha"] as? String)?.nonEmpty ?? "HEAD"
        return DetailLogic.GitHubRepoContext(owner: owner, repo: repo, revision: revision)
    }

    func currentProjectPath() -> String? {
        guard case .project(let projectId) = currentProjectScope() else {
            return nil
        }

        return recentProjectScopes.first(where: { $0.projectId == projectId })?.projectPath
    }

    func enrichmentPayloadWithDisplayName(
        _ payload: [String: Any],
        displayName: String,
        originalDisplayName: String
    ) -> [String: Any] {
        var merged = payload
        if var source = merged["source"] as? [String: Any] {
            source["displayName"] = displayName
            source["originalDisplayName"] = originalDisplayName
            merged["source"] = source
        } else {
            merged["source"] = [
                "displayName": displayName,
                "originalDisplayName": originalDisplayName
            ]
        }
        return merged
    }

    private func updateCachedDetailDisplayName(sourceId: String, displayName: String, originalDisplayName: String) {
        for key in detailProjectionBySource.keys where key.sourceId == sourceId {
            if let payload = detailProjectionBySource[key]?.payload {
                detailProjectionBySource[key]?.payload = enrichmentPayloadWithDisplayName(
                    payload,
                    displayName: displayName,
                    originalDisplayName: originalDisplayName
                )
            }
        }
    }

    // MARK: - Private Helper Methods

    private func installedSummary(for card: ImportViewModel.Card) -> SourceManagement.WorkflowSummary? {
        let canonicalRepo = ImportRepositoryIdentity.normalizedGitHubRepo(card.canonicalRepo)
            ?? ImportRepositoryIdentity.normalizedGitHubRepo(card.locator)
        return sourceManagement.summaries().first { summary in
            if let canonicalRepo,
               ImportRepositoryIdentity.normalizedGitHubRepo(summary.sourceCanonicalRepo)
                    == canonicalRepo {
                return true
            }
            return ImportLocatorParser.normalize(summary.sourceLocator).lowercased()
                == ImportLocatorParser.normalize(card.locator).lowercased()
        }
    }

    private func importLeafId(
        for skill: ImportViewModel.Skill,
        summary: SourceManagement.WorkflowSummary
    ) -> String? {
        let selectorPath: String
        switch skill.selection.selector {
        case .repoPath(let path):
            selectorPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).replacingOccurrences(of: "./", with: "")
        }

        return summary.leafs.first { leaf in
            leaf.id == skill.id
                || leaf.id == skill.selection.uiId
                || leaf.id == "\(summary.sourceId):\(selectorPath)"
                || leaf.id.hasSuffix(":\(selectorPath)")
                || leaf.linkName == selectorPath
        }?.id
    }

    private func resolveSourceId(_ sourceId: String?) -> String? {
        (sourceId ?? selectedSourceId)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func currentProjectScope() -> ProjectScopeSelection { selectedProjectScope }

    private func scopedSourceKey(sourceId: String, scope: ProjectScopeSelection? = nil) -> ScopedSourceKey? {
        let trimmed = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return ScopedSourceKey(scope: scope ?? currentProjectScope(), sourceId: trimmed)
    }

    func visibleTargetIds() -> [String] {
        let rawPrefs = routeState?.settings.agentDisplayPreferences ?? []
        let customAgents = routeState?.settings.customAgents ?? []
        let detected = detectedTargets
        let cacheKey = VisibleTargetsCacheKey(
            preferences: rawPrefs,
            customAgents: customAgents,
            detectedTargets: detected
        )
        if visibleTargetsCacheKey == cacheKey {
            return cachedVisibleTargetIds
        }
        let preferences = AgentDisplayCatalog.normalize(rawPrefs, customAgents: customAgents)
        let visibleIds = preferences.filter(\.isVisible).map(\.targetId)
        let result: [String]
        if detected.isEmpty {
            result = visibleIds
        } else {
            let customTargetIds = Set(customAgents.map(\.id))
            result = visibleIds.filter { detected.contains($0) || customTargetIds.contains($0) }
        }
        visibleTargetsCacheKey = cacheKey
        cachedVisibleTargetIds = result
        return result
    }

    private func visibleEnabledTargets(for sourceId: String, within targetIds: [String]) -> [String] {
        guard let draft = draft(for: sourceId) else { return [] }
        let enabledTargets = Set(draft.enabledTargets)
        return targetIds.filter { enabledTargets.contains($0) }
    }

    private func normalizedTargets(_ values: [String]) -> [String] {
        AgentDisplayCatalog.orderedTargetIds(in: values, customAgents: routeState?.settings.customAgents ?? [])
    }

    func applyWarningsFromApplyResponse(_ warnings: [BridgeIssue]) {
        stateManager.setLatestWarnings(warnings)
        stateManager.setHealthStatus(warnings.isEmpty ? .healthy : .warnings)
    }

    func applyAgentDisplayOrder(_ ids: [String]) {
        guard let routeState else { return }
        let customAgents = routeState.settings.customAgents
        let current = AgentDisplayCatalog.normalize(
            routeState.settings.agentDisplayPreferences,
            customAgents: customAgents
        )
        let currentById = Dictionary(uniqueKeysWithValues: current.map { ($0.targetId, $0) })
        let knownIds = Set(AgentDisplayCatalog.defaultTargetOrder + customAgents.map(\.id))
        var seenIds = Set<String>()
        let requestedIds = ids.filter { knownIds.contains($0) && seenIds.insert($0).inserted }
        let requestedSet = Set(requestedIds)
        let remainingIds = current.map(\.targetId).filter { !requestedSet.contains($0) }
        let orderedIds = requestedIds + remainingIds

        routeState.settings.agentDisplayPreferences = orderedIds.enumerated().map { index, targetId in
            AgentDisplayPreference(
                targetId: targetId,
                isVisible: currentById[targetId]?.isVisible ?? true,
                sortOrder: index
            )
        }
    }

    private func selectableTargetIdsForConfiguration() -> Set<String> {
        let customTargetIds = Set((routeState?.settings.customAgents ?? []).map(\.id))
        if detectedTargets.isEmpty {
            return Set(AgentDisplayCatalog.defaultTargetOrder).union(customTargetIds)
        }
        return detectedTargets.union(customTargetIds)
    }

    func applyGroupConfigurationSummaries(_ summaries: [SourceManagement.WorkflowSummary]) {
        detectedTargets = sourceManagement.detectedTargetIds()
        groupConfiguration.applySnapshots(summaries.map(GroupConfiguration.SourceSnapshot.init(summary:)))
    }

    func applyGroupConfigurationState(
        global: [String: GroupConfiguration.Configuration],
        projects: [String: [String: GroupConfiguration.Configuration]]
    ) {
        groupConfiguration.applyPersistedConfigurations(global: global, projects: projects)
    }

    func applyProjectScopeState(_ data: [String: Any]) {
        let localSelection = selectedProjectScope
        let keepLocalScopeSelection = pendingProjectScopeSyncCount > 0
        if data.keys.contains("recentProjects") {
            let recentProjects = parseRecentProjectScopes(data["recentProjects"])
            cachedRecentProjectScopes = recentProjects
            routeState?.settings.recentProjectScopes = cachedRecentProjectScopes

            if case .project(let projectId) = localSelection,
               recentProjects.contains(where: { $0.projectId == projectId }) {
                cachedSelectedProjectScope = localSelection
                routeState?.settings.selectedProjectScope = localSelection
            } else if case .project = localSelection {
                if data.keys.contains("selectedProjectScope"),
                   let scope = parseProjectScopeSelection(data["selectedProjectScope"]) {
                    cachedSelectedProjectScope = scope
                    routeState?.settings.selectedProjectScope = scope
                } else {
                    cachedSelectedProjectScope = .global
                    routeState?.settings.selectedProjectScope = .global
                }
            } else if !keepLocalScopeSelection,
                      data.keys.contains("selectedProjectScope"),
                      let scope = parseProjectScopeSelection(data["selectedProjectScope"]) {
                cachedSelectedProjectScope = scope
                routeState?.settings.selectedProjectScope = scope
            }
        } else if !keepLocalScopeSelection,
                  data.keys.contains("selectedProjectScope"),
                  let scope = parseProjectScopeSelection(data["selectedProjectScope"]) {
            cachedSelectedProjectScope = scope
            routeState?.settings.selectedProjectScope = scope
        }

        persistProjectScopeSettingsIfNeeded()
        projectScopeChangeToken &+= 1
    }

    func applyCachedGroupCardEnrichment(_ data: [String: Any]) {
        guard let entries = data["groupCardEnrichmentBySourceId"] as? [String: Any] else {
            return
        }

        var nextPayloads = detailEnrichmentPayloadBySourceId
        var changedSourceIds: [String] = []
        for (sourceId, rawValue) in entries {
            guard let payload = rawValue as? [String: Any] else {
                continue
            }
            let incomingCachedPayload = cachedGroupCardEnrichmentPayload(payload)
            let existingPayload = nextPayloads[sourceId] ?? [:]
            var mergedPayload = refreshedDetailEnrichmentSourceIds.contains(sourceId)
                ? DetailPayloadOverlay.merge(incomingCachedPayload, with: existingPayload)
                : DetailPayloadOverlay.merge(existingPayload, with: incomingCachedPayload)
            let previousGroupPath = (existingPayload["groupPath"] as? String)?.nonEmpty
            if let incomingGroupPath = (incomingCachedPayload["groupPath"] as? String)?.nonEmpty {
                mergedPayload["groupPath"] = incomingGroupPath
                if previousGroupPath != incomingGroupPath {
                    detailProjectionBySource = detailProjectionBySource.filter { $0.key.sourceId != sourceId }
                    sourceManagement.invalidateInspectState(for: sourceId)
                    detailLogic.invalidatePreparedDetailContent(for: sourceId)
                }
            }
            if !mergedPayload.isEmpty,
               !Self.enrichmentPayloadsEqual(existingPayload, mergedPayload) {
                nextPayloads[sourceId] = mergedPayload
                updateParsedSourceSnapshotCache(for: sourceId, payload: mergedPayload)
                changedSourceIds.append(sourceId)
            }
        }
        if !changedSourceIds.isEmpty {
            dirtyEnrichmentSourceIds.formUnion(changedSourceIds)
            detailEnrichmentPayloadBySourceId = nextPayloads
        }
    }

    func customAgentsForSourceManagement() -> [CustomAgentDefinition] {
        routeState?.settings.customAgents ?? []
    }

    func currentProjectScopeForSourceManagement() -> ProjectScopeSelection {
        currentProjectScope()
    }

    private func parseProjectScopeSelection(_ value: Any?) -> ProjectScopeSelection? {
        guard let payload = value as? [String: Any] else {
            return nil
        }
        let kind = payload["kind"] as? String ?? "global"
        if kind == "project",
           let projectId = (payload["projectId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !projectId.isEmpty {
            return .project(projectId)
        }
        return .global
    }

    private func parseRecentProjectScopes(_ value: Any?) -> [RecentProjectScopeItem] {
        guard let payload = value as? [[String: Any]] else {
            return []
        }

        return payload.compactMap { item in
            guard let projectId = (item["projectId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !projectId.isEmpty,
                  let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let lastActivityAt = item["lastActivityAt"] as? String
            else {
                return nil
            }

            return RecentProjectScopeItem(
                projectId: projectId,
                title: title,
                lastActivityAt: lastActivityAt,
                projectPath: (item["projectPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
                tools: uniqueSorted(item["tools"] as? [String] ?? []),
                pathStatus: (item["pathStatus"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            )
        }
    }

    private func projectScopeTitle(for scope: ProjectScopeSelection) -> String {
        switch scope {
        case .global:
            return localized("project_scope.global")
        case .project(let projectId):
            return recentProjectScopes.first(where: { $0.projectId == projectId })?.title ?? projectId
        }
    }

    private func persistProjectScopeSettingsIfNeeded() {
        settingsStore.saveProjectScopeState(
            selectedProjectScope: cachedSelectedProjectScope,
            recentProjectScopes: cachedRecentProjectScopes
        )
    }

    private func projectionSummaries() -> [ProjectionSourceSummary] {
        sourceManagement.summaries().map { summary in
            ProjectionSourceSummary(
                sourceId: summary.sourceId,
                displayName: summary.sourceDisplayName,
                locator: summary.sourceLocator,
                leafs: summary.leafs.map {
                    ProjectionLeafSummary(
                        id: $0.id,
                        linkName: $0.linkName,
                        name: $0.name,
                        description: $0.description
                    )
                }
            )
        }
    }

    private func projectionDrafts() -> [String: ProjectionDraftState] {
        Dictionary(uniqueKeysWithValues: sourceManagement.summaries().compactMap { summary in
            guard let draft = draft(for: summary.sourceId) else {
                return nil
            }
            return (
                summary.sourceId,
                ProjectionDraftState(
                    enabledTargets: draft.enabledTargets,
                    selectedLeafIds: draft.selectedLeafIds
                )
            )
        })
    }

    private func uniqueSorted(_ values: [String]) -> [String] { Array(Set(values)).sorted() }

    private func sortedSourceRows(_ rows: [SourceRow]) -> [SourceRow] {
        var pinRanks: [String: Int] = [:]
        pinRanks.reserveCapacity(pinnedSourceIds.count)
        for (index, id) in pinnedSourceIds.enumerated() where pinRanks[id] == nil {
            pinRanks[id] = index
        }
        return rows.sorted { lhs, rhs in
            let leftRank = pinRanks[lhs.id] ?? Int.max
            let rightRank = pinRanks[rhs.id] ?? Int.max
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private func sortedGroupCardSkills(_ skills: [GroupCardSkill]) -> [GroupCardSkill] {
        skills.sorted { lhs, rhs in
            if (lhs.highlightQuery != nil) != (rhs.highlightQuery != nil) {
                return lhs.highlightQuery != nil
            }
            if lhs.isEnabled != rhs.isEnabled {
                return lhs.isEnabled && !rhs.isEnabled
            }
            let titleComparison = lhs.label.localizedCaseInsensitiveCompare(rhs.label)
            if titleComparison != .orderedSame {
                return titleComparison == .orderedAscending
            }
            return lhs.id.localizedCaseInsensitiveCompare(rhs.id) == .orderedAscending
        }
    }

    func synchronizeState(refreshDoctor: Bool, inspectSourceId: String? = nil) async {
        await refreshList()
        if refreshDoctor { await runDoctor() }
        if let inspectSourceId = inspectSourceId?.trimmingCharacters(in: .whitespacesAndNewlines), !inspectSourceId.isEmpty, sourceIds.contains(inspectSourceId) {
            await selectSource(inspectSourceId)
        }
    }

    func synchronizeAfterMutation(_ response: BridgeResponse, inspectSourceId: String? = nil) async {
        guard sourceManagement.applyMutationWorkspace(response.data?.value) else {
            await synchronizeState(refreshDoctor: true, inspectSourceId: inspectSourceId)
            notifyLocalAuthorityChangedIfSyncEnabled()
            return
        }
        detectedTargets = sourceManagement.detectedTargetIds()
        stateManager.setLatestWarnings(response.warnings)
        stateManager.setHealthStatus(response.warnings.isEmpty ? .healthy : .warnings)
        notifyLocalAuthorityChangedIfSyncEnabled()
        if let inspectSourceId = inspectSourceId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !inspectSourceId.isEmpty,
           sourceIds.contains(inspectSourceId) {
            await selectSource(inspectSourceId)
        }
    }

    private func synchronizeAfterUpdateMutation(_ response: BridgeResponse) async {
        guard sourceManagement.applyUpdateWorkspace(response.data?.value) else {
            await synchronizeAfterNoOpUpdate()
            notifyLocalAuthorityChangedIfSyncEnabled()
            return
        }
        detectedTargets = sourceManagement.detectedTargetIds()
        stateManager.setLatestWarnings(response.warnings)
        stateManager.setHealthStatus(response.warnings.isEmpty ? .healthy : .warnings)
        notifyLocalAuthorityChangedIfSyncEnabled()
    }

    private func notifyLocalAuthorityChangedIfSyncEnabled() {
        guard let syncCoordinator, syncCoordinator.isEnabled else { return }
        syncCoordinator.notifyLocalAuthorityChanged()
    }

    private func synchronizeAfterNoOpUpdate() async {
        do {
            let response = try await sourceManagement.refreshListAfterUpdate()
            detectedTargets = sourceManagement.detectedTargetIds()
            stateManager.setLatestWarnings(response.warnings)
            stateManager.setHealthStatus(response.warnings.isEmpty ? .healthy : .warnings)
        } catch {
            stateManager.setHealthStatus(.error)
        }
        await runDoctor()
    }

    func localizedText(_ key: String, _ arguments: [String]) -> PresentationText {
        if arguments.isEmpty {
            return .localized(key)
        }
        return .localized(key, arguments)
    }

    @discardableResult
    private func scheduleDetailEnrichmentFetch(sourceId: String, force: Bool = false) -> Bool {
        let projectionKey = scopedSourceKey(sourceId: sourceId, scope: currentProjectScope()).flatMap { key in
            detailProjectionBySource[key] == nil ? nil : key
        }
        if !force {
            if refreshedDetailEnrichmentSourceIds.contains(sourceId) {
                return false
            }
            if detailEnrichmentTasksBySourceId[sourceId] != nil {
                return true
            }
        } else {
            detailEnrichmentTasksBySourceId[sourceId]?.cancel()
            detailEnrichmentTasksBySourceId.removeValue(forKey: sourceId)
        }

        detailEnrichmentTokenSeed &+= 1
        let token = detailEnrichmentTokenSeed
        detailEnrichmentTokensBySourceId[sourceId] = token

        let useLimiter = !force && projectionKey == nil
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if useLimiter {
                await self.enrichmentPrefetchLimiter.acquire()
            }
            defer {
                if useLimiter {
                    let limiter = self.enrichmentPrefetchLimiter
                    Task { await limiter.release() }
                }
                if self.detailEnrichmentTokensBySourceId[sourceId] == token {
                    self.detailEnrichmentTasksBySourceId.removeValue(forKey: sourceId)
                    self.detailEnrichmentTokensBySourceId.removeValue(forKey: sourceId)
                    if self.detailSnapshotCacheKey?.sourceId == sourceId {
                        self.detailSnapshotCacheKey = nil
                    }
                }
            }
            guard !Task.isCancelled,
                  self.detailEnrichmentTokensBySourceId[sourceId] == token,
                  self.isEnrichmentIdentityCurrent(sourceId: sourceId, projectionKey: projectionKey) else {
                return
            }
            do {
                let response = try await self.detailEnrichmentQuery.inspectEnrichment(sourceId: sourceId)
                guard !Task.isCancelled,
                      self.detailEnrichmentTokensBySourceId[sourceId] == token,
                      self.isEnrichmentIdentityCurrent(sourceId: sourceId, projectionKey: projectionKey) else {
                    return
                }
                if let payload = response.data?.value as? [String: Any] {
                    let normalizedPayload = self.metadataOnlyEnrichmentPayload(payload)
                    let baseExisting = self.detailEnrichmentPayloadBySourceId[sourceId] ?? [:]
                    let queuedDelta = self.pendingEnrichmentPayloadsBySourceId[sourceId] ?? [:]
                    let effectiveExisting = queuedDelta.isEmpty
                        ? baseExisting
                        : DetailPayloadOverlay.merge(baseExisting, with: queuedDelta)
                    if !normalizedPayload.isEmpty {
                        let mergedPreview = DetailPayloadOverlay.merge(
                            effectiveExisting,
                            with: normalizedPayload
                        )
                        if !Self.enrichmentPayloadsEqual(effectiveExisting, mergedPreview) {
                            if useLimiter && self.currentRoute == .home {
                                let mergedDelta = DetailPayloadOverlay.merge(queuedDelta, with: normalizedPayload)
                                self.enqueueCoalescedEnrichmentDelta(mergedDelta, for: sourceId)
                            } else {
                                self.pendingEnrichmentPayloadsBySourceId.removeValue(forKey: sourceId)
                                self.dirtyEnrichmentSourceIds.insert(sourceId)
                                self.detailEnrichmentPayloadBySourceId[sourceId] = mergedPreview
                                self.updateParsedSourceSnapshotCache(for: sourceId, payload: mergedPreview)
                            }
                        }
                    }
                }
                self.refreshedDetailEnrichmentSourceIds.insert(sourceId)
                if !response.warnings.isEmpty || !self.stateManager.latestWarnings.isEmpty {
                    self.stateManager.setLatestWarnings(response.warnings)
                }
                self.scheduleActiveDetailWarmupIfNeeded(sourceId: sourceId)
            } catch {
                guard !Task.isCancelled,
                      self.detailEnrichmentTokensBySourceId[sourceId] == token,
                      self.isEnrichmentIdentityCurrent(sourceId: sourceId, projectionKey: projectionKey) else {
                    return
                }
                self.scheduleActiveDetailWarmupIfNeeded(sourceId: sourceId)
            }
        }
        detailEnrichmentTasksBySourceId[sourceId] = task
        return true
    }

    private func enqueueCoalescedEnrichmentDelta(_ delta: [String: Any], for sourceId: String) {
        pendingEnrichmentPayloadsBySourceId[sourceId] = delta
        guard pendingEnrichmentFlushTask == nil else { return }
        pendingEnrichmentFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !Task.isCancelled else { return }
            self.pendingEnrichmentFlushTask = nil
            self.flushPendingEnrichmentPayloadsIfNeeded()
        }
    }

    func flushPendingEnrichmentPayloadsIfNeeded() {
        pendingEnrichmentFlushTask?.cancel()
        pendingEnrichmentFlushTask = nil
        guard !pendingEnrichmentPayloadsBySourceId.isEmpty else { return }
        let batch = pendingEnrichmentPayloadsBySourceId
        pendingEnrichmentPayloadsBySourceId.removeAll(keepingCapacity: true)
        let activeSourceIds = Set(sourceIds)
        var nextPayloads = detailEnrichmentPayloadBySourceId
        var didChange = false
        for (sourceId, delta) in batch {
            guard activeSourceIds.contains(sourceId) else { continue }
            let latestExisting = nextPayloads[sourceId] ?? [:]
            let mergedPayload = DetailPayloadOverlay.merge(latestExisting, with: delta)
            guard !Self.enrichmentPayloadsEqual(latestExisting, mergedPayload) else { continue }
            nextPayloads[sourceId] = mergedPayload
            updateParsedSourceSnapshotCache(for: sourceId, payload: mergedPayload)
            dirtyEnrichmentSourceIds.insert(sourceId)
            didChange = true
        }
        if didChange {
            detailEnrichmentPayloadBySourceId = nextPayloads
        }
    }

    private static func enrichmentPayloadsEqual(_ lhs: [String: Any], _ rhs: [String: Any]) -> Bool {
        if lhs.isEmpty && rhs.isEmpty {
            return true
        }
        guard lhs.count == rhs.count else {
            return false
        }
        return (lhs as NSDictionary).isEqual(to: rhs)
    }

    private func invalidateDetailEnrichmentRequest(sourceId: String) {
        detailEnrichmentTasksBySourceId[sourceId]?.cancel()
        detailEnrichmentTasksBySourceId.removeValue(forKey: sourceId)
        pendingEnrichmentPayloadsBySourceId.removeValue(forKey: sourceId)
        dirtyEnrichmentSourceIds.remove(sourceId)
        detailEnrichmentTokenSeed &+= 1
        detailEnrichmentTokensBySourceId[sourceId] = detailEnrichmentTokenSeed
    }

    private func metadataOnlyEnrichmentPayload(_ payload: [String: Any]) -> [String: Any] {
        let allowedKeys = ["sourceMetadata", "sourceSnapshot"]
        return allowedKeys.reduce(into: [:]) { result, key in
            if let value = payload[key] {
                result[key] = value
            }
        }
    }

    private func cachedGroupCardEnrichmentPayload(_ payload: [String: Any]) -> [String: Any] {
        var normalized = metadataOnlyEnrichmentPayload(payload)
        if let groupPath = (payload["groupPath"] as? String)?.nonEmpty {
            normalized["groupPath"] = groupPath
        }
        return normalized
    }

    private func isEnrichmentIdentityCurrent(
        sourceId: String,
        projectionKey: ScopedSourceKey?
    ) -> Bool {
        guard sourceIds.contains(sourceId) else { return false }
        guard let projectionKey else { return true }
        guard currentProjectScope() == projectionKey.scope,
              let projectionPayload = detailProjectionBySource[projectionKey]?.payload else {
            return false
        }
        return inspectPayloadSourceId(projectionPayload) == sourceId
    }

    private func scheduleActiveDetailWarmupIfNeeded(sourceId: String) {
        guard isActiveDetailSource(sourceId), let input = detailInput(for: sourceId) else {
            return
        }
        detailLogic.scheduleDetailContentWarmupIfNeeded(input: input)
    }

    private func isActiveDetailSource(_ sourceId: String) -> Bool {
        guard case .detail(let activeSourceId) = currentRoute else {
            return false
        }
        return activeSourceId == sourceId
    }

    func preferredGroupPath(lockPayload: [String: Any], leafPayloads: [[String: Any]]) -> String? {
        if let checkoutPath = (lockPayload["checkoutPath"] as? String)?.nonEmpty { return checkoutPath }
        let folderPaths = leafPayloads.compactMap {
            (($0["absolutePath"] as? String)?.nonEmpty) ?? (($0["skillFilePath"] as? String).flatMap { ($0 as NSString).deletingLastPathComponent.nonEmpty })
        }
        return commonDirectoryPath(paths: folderPaths)
    }

    private func commonDirectoryPath(paths: [String]) -> String? {
        guard var components = paths.first?.split(separator: "/").map(String.init), !components.isEmpty else { return nil }
        for path in paths.dropFirst() {
            let current = path.split(separator: "/").map(String.init)
            var index = 0
            while index < min(components.count, current.count), components[index] == current[index] { index += 1 }
            components = Array(components.prefix(index))
            if components.isEmpty { return "/" }
        }
        return "/" + components.joined(separator: "/")
    }

    func authorName(locator: String, kind: String) -> String {
        let normalizedKind = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedKind == "local" { return localized("source.author.local") }
        if normalizedKind == "collection" { return localized("source.author.collection") }
        if let handle = Self.authorHandle(from: locator) { return handle }
        return normalizedKind
    }

    nonisolated private static func authorHandle(from locator: String) -> String? {
        AuthorGroupingResolver.gitOwnerHandle(from: locator, sourceKind: "git")
    }

    private func updateParsedSourceSnapshotCache(for sourceId: String, payload: [String: Any]) {
        if let snapshot = BridgePayloadDecoder.sourceSnapshot(from: payload["sourceSnapshot"] as? [String: Any]) {
            parsedSourceSnapshotBySourceId[sourceId] = snapshot
        } else {
            parsedSourceSnapshotBySourceId.removeValue(forKey: sourceId)
        }
    }

    func groupCardMetadata(sourceId: String, summary: SourceManagement.WorkflowSummary, row: SourceRow) -> (byline: String?, stats: GroupCardStats, resolvedAuthor: String?) {
        if summary.isVirtualGroup {
            let sourceCount = summary.virtualGroupMeta?.memberSourceCount ?? summary.virtualGroupMeta?.sources.count ?? 0
            let byline = L10n.string(
                "virtual_group.card.subtitle",
                locale: Self.presentationLocale,
                arguments: [sourceCount]
            )
            return (byline, GroupCardStats(downloadCount: nil, starCount: nil, githubURL: nil, localPath: nil), nil)
        }
        let payload = detailEnrichmentPayloadBySourceId[sourceId] ?? [:]
        let sourceSnapshot = parsedSourceSnapshotBySourceId[sourceId]
            ?? BridgePayloadDecoder.sourceSnapshot(from: payload["sourceSnapshot"] as? [String: Any])
        let sourceMetadata = (payload["sourceMetadata"] as? [String: Any])?["data"] as? [String: Any]
        let cachedGroupPath = (payload["groupPath"] as? String)?.nonEmpty
        let summaryPayload = payload["summary"] as? [String: Any] ?? [:]
        let lockPayload = summaryPayload["lock"] as? [String: Any] ?? [:]
        let leafPayloads = payload["leafs"] as? [[String: Any]] ?? []

        let byline = sourceSnapshot.map { "by @\($0.owner.slug)" }
            ?? ((sourceMetadata?["ownerHandle"] as? String)?.nonEmpty.map { "by \($0)" })
            ?? "by \(authorName(locator: row.locator, kind: row.kind))"

        let resolvedAuthor = AuthorGroupingResolver.resolveAuthor(
            sourceKind: row.kind,
            sourceLocator: row.locator,
            canonicalRepo: summary.sourceCanonicalRepo,
            snapshotOwnerSlug: sourceSnapshot?.owner.slug,
            metadataOwnerHandle: sourceMetadata?["ownerHandle"] as? String,
            leafAuthors: summary.leafs.map(\.author)
        )

        let stats = GroupCardStats(
            downloadCount: sourceSnapshot?.totalInstalls
                ?? sourceMetadata?["totalInstalls"] as? Int
                ?? sourceMetadata?["downloadCount"] as? Int,
            starCount: sourceSnapshot?.repoStars ?? sourceMetadata?["starCount"] as? Int,
            githubURL: sourceSnapshot?.repoURL ?? (sourceMetadata?["repoUrl"] as? String)?.nonEmpty,
            localPath: cachedGroupPath ?? preferredGroupPath(lockPayload: lockPayload, leafPayloads: leafPayloads)
        )

        return (byline, stats, resolvedAuthor)
    }

    private func mergedDetailPayload(for sourceId: String) -> [String: Any] {
        let payload = detailProjectionBySource[
            ScopedSourceKey(scope: currentProjectScope(), sourceId: sourceId)
        ]?.payload ?? [:]
        let enrichmentPayload = metadataOnlyEnrichmentPayload(detailEnrichmentPayloadBySourceId[sourceId] ?? [:])
        return DetailPayloadOverlay.merge(payload, with: enrichmentPayload)
    }

    private func validInspectPayload(from response: BridgeResponse, sourceId: String) -> [String: Any]? {
        guard let payload = response.data?.value as? [String: Any],
              let source = payload["source"] as? [String: Any],
              inspectPayloadSourceId(payload) == sourceId,
              payload["summary"] is [String: Any],
              payload["binding"] is [String: Any],
              payload["leafs"] is [[String: Any]],
              source["displayName"] is String,
              source["kind"] is String,
              source["locator"] is String else {
            return nil
        }
        return payload
    }

    private func inspectPayloadSourceId(_ payload: [String: Any]) -> String? {
        let source = payload["source"] as? [String: Any]
        return (source?["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
    }

    private func updateSummaryMessage(from value: Any?, fallbackCount: Int) -> String {
        if let payload = value as? [String: Any],
           let items = payload["updated"] as? [[String: Any]],
           let repaired = items.first(where: { $0["repaired"] as? Bool == true }) {
            let reason = (repaired["repairReason"] as? String) ?? "local drift"
            return "Recovered local checkout (\(reason))"
        }
        return fallbackCount == 1
            ? localized("toast.update.summary.single")
            : localized("toast.update.summary.multiple", String(fallbackCount))
    }

    private func registerRecentlyUpdatedSources(from value: Any?) {
        guard
            let payload = value as? [String: Any],
            let items = payload["updated"] as? [[String: Any]]
        else {
            return
        }

        for item in items {
            let changed = item["changed"] as? Bool == true
                || item["repaired"] as? Bool == true
                || ((item["addedLeafIds"] as? [String])?.isEmpty == false)
                || ((item["removedLeafIds"] as? [String])?.isEmpty == false)
                || ((item["invalidatedLeafIds"] as? [String])?.isEmpty == false)
            guard changed,
                  let sourceId = (item["sourceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !sourceId.isEmpty else {
                continue
            }
            sourceManagement.addRecentlyUpdatedSource(sourceId: sourceId, scope: currentProjectScope())
        }
    }

    private func migrateLegacyPinnedSourceIdsIfNeeded() async {
        guard !UserDefaults.standard.bool(forKey: pinnedSourceIdsMigrationKey) else {
            return
        }

        let legacyPinnedSourceIds = normalizedPinnedSourceIds(
            UserDefaults.standard.stringArray(forKey: legacyPinnedSourceIdsKey) ?? []
        )
        guard pinnedSourceIds.isEmpty, !legacyPinnedSourceIds.isEmpty else {
            completePinnedSourceIdsMigration()
            return
        }

        let eligiblePinnedSourceIds = legacyPinnedSourceIds.filter { sourceIds.contains($0) }
        guard !eligiblePinnedSourceIds.isEmpty else {
            completePinnedSourceIdsMigration()
            return
        }

        let previousPinnedSourceIds = pinnedSourceIds
        var migratedSourceIds: [String] = []
        do {
            for sourceId in eligiblePinnedSourceIds {
                let result = try await sourceManagement.togglePinned(sourceId: sourceId)
                stateManager.setPinnedSourceIds(result)
                migratedSourceIds.append(sourceId)
            }
            completePinnedSourceIdsMigration()
        } catch {
            for migratedSourceId in migratedSourceIds.reversed() {
                _ = try? await sourceManagement.togglePinned(sourceId: migratedSourceId)
            }
            stateManager.setPinnedSourceIds(previousPinnedSourceIds)
            showOperationFailureToast(fallbackKey: "toast.pinned_migration.failed", fallbackArgument: firstErrorLine(from: error), error: error)
        }
    }

    private func completePinnedSourceIdsMigration() {
        UserDefaults.standard.set(true, forKey: pinnedSourceIdsMigrationKey)
        UserDefaults.standard.removeObject(forKey: legacyPinnedSourceIdsKey)
    }

    private func normalizedPinnedSourceIds(_ sourceIds: [String]) -> [String] {
        var seen = Set<String>()
        var normalized: [String] = []
        for sourceId in sourceIds {
            let trimmed = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
            seen.insert(trimmed)
            normalized.append(trimmed)
        }
        return normalized
    }

    private func localizedText(_ key: String, _ arguments: String...) -> PresentationText {
        .localized(key, arguments)
    }

    private func localized(_ key: String, _ arguments: String...) -> String {
        PresentationText.localized(key, arguments).resolve(locale: Self.presentationLocale)
    }

    private func firstErrorLine(from error: Error) -> String {
        error.localizedDescription.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.first(where: { !$0.isEmpty }) ?? error.localizedDescription
    }

    private func showBridgeCommandFailure(_ response: BridgeResponse) {
        let first = response.errors.first
        let text = DesktopIssuePresentationCatalog.toastText(
            forInternalCode: first?.code,
            locale: Self.presentationLocale
        )
        showToast(style: .error, text: text)
    }

    private func showOperationFailureToast(fallbackKey: String, fallbackArgument: String, error: Error) {
        let text = structuredBridgeFailureToastText(from: error) ?? localizedText(fallbackKey, fallbackArgument)
        showToast(style: .error, text: text)
    }

    private func structuredBridgeFailureToastText(from error: Error) -> PresentationText? {
        guard case BridgeClientError.commandFailed(_, let response) = error,
              let response else {
            return nil
        }
        return DesktopIssuePresentationCatalog.toastText(
            forInternalCode: response.errors.first?.code,
            locale: Self.presentationLocale
        )
    }

}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
