import Foundation
import Observation

@MainActor
@Observable
final class ImportLogic {
    @ObservationIgnored private var importSearchTasksByQuery: [String: Task<BridgeResponse, Error>] = [:]
    private var importSearchTokensByQuery: [String: UInt64] = [:]
    private var importSearchTokenSeed: UInt64 = 0
    @ObservationIgnored private var importPreviewTasksByGroupId: [String: Task<BridgeResponse, Error>] = [:]
    @ObservationIgnored private var importPreviewPrefetchTasksByGroupId: [String: Task<Void, Never>] = [:]
    private var importPreviewTokensByGroupId: [String: UInt64] = [:]
    private var importPreviewTokenSeed: UInt64 = 0
    private var importPreparationTokensByGroupId: [String: UInt64] = [:]
    private var importPreparationTokenSeed: UInt64 = 0
    private var localScanRequestGeneration: UInt64 = 0
    private(set) var latestLocalScanRevision: String?

    private(set) var mutationRevision: UInt64 = 0
    var importSubmittedQuery: String = "" {
        didSet { if importSubmittedQuery != oldValue { mutationRevision &+= 1 } }
    }
    var importSearchPhase: ImportLoadPhase = .idle {
        didSet { if importSearchPhase != oldValue { mutationRevision &+= 1 } }
    }
    var importPageMode: ImportPageMode = .recommended {
        didSet { if importPageMode != oldValue { mutationRevision &+= 1 } }
    }
    var recommendedImportGroups: [ImportGroupItem] = [] {
        didSet { mutationRevision &+= 1 }
    }
    var localImportGroups: [ImportGroupItem] = [] {
        didSet { mutationRevision &+= 1 }
    }
    var localImportScanPhase: ImportLoadPhase = .idle {
        didSet { if localImportScanPhase != oldValue { mutationRevision &+= 1 } }
    }
    var localFolderPreviewItem: ImportGroupItem?
    var localFolderPreviewPhase: ImportLoadPhase = .idle
    var searchImportGroups: [ImportGroupItem] = [] {
        didSet { mutationRevision &+= 1 }
    }
    private let queryFacade: any DesktopImportQuerying
    private let commandFacade: any DesktopImportCommanding
    private let recommendationsProvider: () -> [ImportRecommendationEntry]

    private var allSummaries: [SourceManagement.WorkflowSummary] = []

    private weak var delegate: ImportLogicDelegate?

    init(
        queryFacade: any DesktopImportQuerying,
        commandFacade: any DesktopImportCommanding,
        recommendationsProvider: @escaping () -> [ImportRecommendationEntry],
        delegate: ImportLogicDelegate? = nil
    ) {
        self.queryFacade = queryFacade
        self.commandFacade = commandFacade
        self.recommendationsProvider = recommendationsProvider
        self.delegate = delegate
    }

    func setDelegate(_ delegate: ImportLogicDelegate?) {
        self.delegate = delegate
    }

    func updateAllSummaries(_ summaries: [SourceManagement.WorkflowSummary]) {
        allSummaries = summaries
        refreshImportGroupInstalledState()
    }

    var importDisplayGroups: [ImportGroupItem] {
        if !importSubmittedQuery.isEmpty {
            return searchImportGroups
        }

        switch importPageMode {
        case .recommended:
            return recommendedImportGroups
        case .localScan:
            return localImportGroups
        }
    }

    func isImportGroupInstalledLocally(_ groupId: String) -> Bool {
        importGroupItem(id: groupId)?.isInstalledLocally == true
    }

    func loadImportPageIfNeeded() async {
        seedRecommendedImportGroupsIfNeeded()
        await loadLocalImportGroups(path: nil)
    }

    func loadRecommendedImportGroups() async {
        seedRecommendedImportGroupsIfNeeded()
    }

    func loadLocalImportGroups(path: String?, force: Bool = false, silent: Bool = false) async {
        if path == nil, !force {
            switch localImportScanPhase {
            case .loading, .ready:
                return
            case .idle, .failed:
                break
            }
        }

        if !silent {
            localImportScanPhase = .loading
        }
        localScanRequestGeneration &+= 1
        let requestGeneration = localScanRequestGeneration
        do {
            let response = try await queryFacade.scanLocalImportGroups(path: path, includeSecurityScan: true)
            guard requestGeneration == localScanRequestGeneration else {
                return
            }
            let payload = response.data?.value as? [String: Any] ?? [:]
            if let revision = (payload["scanRevision"] as? String)?.nonEmpty {
                latestLocalScanRevision = revision
            }
            let groups = parseLocalScanGroupsPayload(payload: payload)

            if path == nil {
                localImportGroups = groups
            } else {
                var merged = localImportGroups
                for group in groups {
                    if let index = merged.firstIndex(where: { $0.id == group.id }) {
                        let incomingPaths = localImportPaths(for: group)
                        let existingPaths = localImportPaths(for: merged[index])
                        if !incomingPaths.isDisjoint(with: existingPaths) {
                            delegate?.showToast(style: .neutral, text: localizedText("toast.import.local_already_scanned"))
                            continue
                        }
                        merged[index] = group
                    } else {
                        merged.append(group)
                    }
                }
                localImportGroups = merged
            }

            localImportScanPhase = .ready
        } catch {
            guard requestGeneration == localScanRequestGeneration else {
                return
            }
            let toastText = importFailurePresentationText(
                fallback: localizedText("toast.import.failed", error.localizedDescription),
                error: error
            )
            localImportScanPhase = .failed(toastText)
            delegate?.showToast(style: .error, text: toastText)
        }
    }

    func applyLocalScanGroupResolution(
        groupId: String,
        remainingGroupPayload: [String: Any]?,
        scanRevision: String?
    ) {
        // Invalidate any in-flight older scan responses so they cannot resurrect resolved items.
        localScanRequestGeneration &+= 1
        if let revision = scanRevision?.nonEmpty {
            latestLocalScanRevision = revision
        }
        if let remainingPayload = remainingGroupPayload,
           let parsed = parseSingleLocalScanGroupPayload(remainingPayload, fallbackScanRevision: scanRevision) {
            if let index = localImportGroups.firstIndex(where: { $0.id == groupId }) {
                localImportGroups[index] = parsed
            } else {
                localImportGroups.append(parsed)
            }
        } else {
            localImportGroups.removeAll { $0.id == groupId }
        }
        // Propagate the updated global scanRevision to all remaining local cards so subsequent batch cards stay fresh.
        if let revision = scanRevision?.nonEmpty {
            localImportGroups = localImportGroups.map { item in
                guard var localInfo = item.localImport else { return item }
                localInfo.scanRevision = revision
                return ImportGroupItem(
                    id: item.id,
                    title: item.title,
                    locator: item.locator,
                    canonicalRepo: item.canonicalRepo,
                    preparationId: item.preparationId,
                    preparationStatus: item.preparationStatus,
                    securityScan: item.securityScan,
                    preparedAt: item.preparedAt,
                    expiresAt: item.expiresAt,
                    isInstalledLocally: item.isInstalledLocally,
                    aliases: item.aliases,
                    summary: item.summary,
                    starCount: item.starCount,
                    totalInstalls: item.totalInstalls,
                    skillCount: item.skillCount,
                    matchedSkillNames: item.matchedSkillNames,
                    matchedSkills: item.matchedSkills,
                    provider: item.provider,
                    localImport: localInfo,
                    snapshot: item.snapshot,
                    enrichPhase: item.enrichPhase,
                    previewPhase: item.previewPhase,
                    skills: item.skills,
                    targets: item.targets,
                    sourceMetadata: item.sourceMetadata
                )
            }
        }
    }

    private func localImportPaths(for group: ImportGroupItem) -> Set<String> {
        let paths = group.localImport?.detectedSkills.map(\.localPath) ?? []
        if paths.isEmpty {
            return [group.locator]
        }
        return Set(paths)
    }

    func submitImportSearch(_ query: String) async {
        let submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        importSubmittedQuery = submitted

        if submitted.isEmpty {
            searchImportGroups = []
            await loadRecommendedImportGroups()
            return
        }

        importSearchPhase = .loading
        do {
            let response = try await fetchImportSearchResponse(query: submitted)
            let payload = response.data?.value as? [String: Any] ?? [:]
            searchImportGroups = parseImportGroupsPayload(payload: payload)
            importSearchPhase = .ready
        } catch {
            importSearchPhase = .failed(localizedText("import.error.search_groups"))
            delegate?.showToast(
                style: .error,
                text: importFailurePresentationText(
                    fallback: localizedText("toast.import.failed", error.localizedDescription),
                    error: error
                )
            )
        }
    }

    func previewLocalFolder(path: String, localMode: LocalImportMode) async {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let groupId = "local-folder:\(trimmed)"
        let title = URL(fileURLWithPath: trimmed).lastPathComponent.nonEmpty ?? trimmed
        localFolderPreviewPhase = .loading
        localFolderPreviewItem = ImportGroupItem(
            id: groupId,
            title: title,
            locator: trimmed,
            canonicalRepo: trimmed,
            isInstalledLocally: installedImportKeys().contains(Self.normalizedImportRecommendationKey(trimmed)),
            aliases: [trimmed],
            summary: "",
            starCount: nil,
            totalInstalls: nil,
            skillCount: nil,
            matchedSkillNames: [],
            matchedSkills: [],
            provider: "local-folder",
            localImport: nil,
            snapshot: nil,
            enrichPhase: .ready,
            previewPhase: .loading,
            skills: [],
            targets: [],
            sourceMetadata: SourceSummaryPayload(localMode: localMode.rawValue, availability: "available", duplicateLeafs: nil)
        )

        do {
            let response = try await queryFacade.previewImportSource(
                locator: trimmed,
                includeSecurityScan: true,
                localMode: localMode.rawValue
            )
            let payload = response.data?.value as? [String: Any] ?? [:]
            applyImportPreviewPayload(payload, for: groupId, fallbackLocator: trimmed, fallbackLocalMode: localMode.rawValue)
            if let item = localFolderPreviewItem, case .failed(let reason) = item.previewPhase {
                localFolderPreviewPhase = .failed(reason)
            } else {
                localFolderPreviewPhase = .ready
            }
        } catch {
            let toastText = importFailurePresentationText(
                fallback: localizedText("toast.import.failed", error.localizedDescription),
                error: error
            )
            setPreviewPhase(.failed(toastText), for: groupId)
            localFolderPreviewPhase = .failed(toastText)
            delegate?.showToast(style: .error, text: toastText)
        }
    }

    func updateLocalFolderMode(_ localMode: LocalImportMode) {
        guard let item = localFolderPreviewItem else { return }
        localFolderPreviewItem = ImportGroupItem(
            id: item.id,
            title: item.title,
            locator: item.locator,
            canonicalRepo: item.canonicalRepo,
            preparationId: nil,
            preparationStatus: nil,
            securityScan: item.securityScan,
            preparedAt: nil,
            expiresAt: nil,
            isInstalledLocally: item.isInstalledLocally,
            aliases: item.aliases,
            summary: item.summary,
            starCount: item.starCount,
            totalInstalls: item.totalInstalls,
            skillCount: item.skillCount,
            matchedSkillNames: item.matchedSkillNames,
            matchedSkills: item.matchedSkills,
            provider: item.provider,
            localImport: item.localImport,
            snapshot: item.snapshot,
            enrichPhase: item.enrichPhase,
            previewPhase: item.previewPhase,
            skills: item.skills,
            targets: item.targets,
            sourceMetadata: SourceSummaryPayload(
                localMode: localMode.rawValue,
                availability: item.sourceMetadata?.availability,
                duplicateLeafs: item.sourceMetadata?.duplicateLeafs
            )
        )
    }

    func previewImportGroupIfNeeded(_ groupId: String, localMode: String? = nil) async {
        guard let item = importGroupItem(id: groupId) else { return }
        guard item.previewPhase == .idle else { return }

        setPreviewPhase(.loading, for: groupId)
        do {
            let response = try await fetchImportPreviewResponse(groupId: groupId, locator: item.locator, localMode: localMode ?? item.localMode)
            let payload = response.data?.value as? [String: Any] ?? [:]
            applyImportPreviewPayload(payload, for: groupId, fallbackLocator: item.locator, fallbackLocalMode: localMode ?? item.localMode)
        } catch {
            setPreviewPhase(.failed(.plain(error.localizedDescription)), for: groupId)
        }
    }

    func prefetchImportGroupDetailsIfNeeded(_ groupIds: [String]) {
        guard delegate?.currentRoute == .importPage else {
            return
        }

        for groupId in groupIds {
            guard delegate?.currentRoute == .importPage else {
                return
            }
            guard let item = importGroupItem(id: groupId),
                  item.provider != "local",
                  item.previewPhase == .idle
            else {
                continue
            }
            guard importPreviewPrefetchTasksByGroupId[groupId] == nil else {
                continue
            }

            let task = Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                defer {
                    self.importPreviewPrefetchTasksByGroupId.removeValue(forKey: groupId)
                }
                await self.previewImportGroupIfNeeded(groupId)
            }
            importPreviewPrefetchTasksByGroupId[groupId] = task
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
        var finalSelectedSkills = selectedSkills
        var finalEnabledTargets = enabledTargets

        if finalSelectedSkills.isEmpty,
           let item = importGroupItem(id: groupId),
           item.skills.isEmpty {
            await previewImportGroupIfNeeded(groupId, localMode: localMode)
            if let refreshed = importGroupItem(id: groupId) {
                finalSelectedSkills = refreshed.skills.filter(\.selectedByDefault).map(\.selection)
                finalEnabledTargets = refreshed.targets.filter(\.selectedByDefault).map(\.id)
            }
        }

        do {
            var item = importGroupItem(id: groupId)
            let resolvedLocalMode = localMode ?? item?.localMode
            if item?.locator == locator {
                if item?.preparationStatus == "preparing" {
                    delegate?.showToast(style: .neutral, text: localizedText("import.action.preparing"))
                    return
                }
                if item?.preparationStatus == "failed"
                    || item?.preparationStatus == "stale"
                    || item?.preparationStatus == "timeout" {
                    await prepareImportGroup(groupId: groupId, locator: locator, localMode: resolvedLocalMode)
                    item = importGroupItem(id: groupId)
                    if item?.preparationStatus != "ready" {
                        delegate?.showToast(style: .error, text: importFailureToastText(reasonCode: "IMPORT_PREPARE_FAILED"))
                        return
                    }
                }
            }
            let response: BridgeResponse
            if let preparationId = item?.preparationId,
               item?.preparationStatus == "ready",
               item?.locator == locator {
                response = try await commandFacade.commitImportSource(
                    preparationId: preparationId,
                    selectedSkills: finalSelectedSkills,
                    enabledTargets: finalEnabledTargets,
                    skillSelectionMode: skillSelectionMode,
                    scope: delegate?.importScope ?? .global,
                    acknowledgeSecurityWarnings: acknowledgeSecurityWarnings,
                    localMode: resolvedLocalMode
                )
            } else {
                response = try await commandFacade.importSource(
                    locator: locator,
                    selectedSkills: finalSelectedSkills,
                    enabledTargets: finalEnabledTargets,
                    skillSelectionMode: skillSelectionMode,
                    scope: delegate?.importScope ?? .global,
                    acknowledgeSecurityWarnings: acknowledgeSecurityWarnings,
                    localMode: resolvedLocalMode
                )
            }
            guard var payload = response.data?.value as? [String: Any],
                  var status = payload["status"] as? String
            else {
                setImportFailure(groupId: groupId, status: "failed")
                delegate?.showToast(style: .error, text: importFailureToastText(reasonCode: "IMPORT_APPLY_FAILED"))
                return
            }

            if status != "ready" {
                var reasonCode = payload["reasonCode"] as? String ?? "unknown"
                if reasonCode == "IMPORT_PREPARATION_STALE" || reasonCode == "IMPORT_PREPARATION_MISSING" {
                    await prepareImportGroup(groupId: groupId, locator: locator, localMode: resolvedLocalMode)
                    if let refreshed = importGroupItem(id: groupId),
                       let preparationId = refreshed.preparationId,
                       refreshed.preparationStatus == "ready",
                       refreshed.locator == locator {
                        let retryResponse = try await commandFacade.commitImportSource(
                            preparationId: preparationId,
                            selectedSkills: finalSelectedSkills,
                            enabledTargets: finalEnabledTargets,
                            skillSelectionMode: skillSelectionMode,
                            scope: delegate?.importScope ?? .global,
                            acknowledgeSecurityWarnings: acknowledgeSecurityWarnings,
                            localMode: resolvedLocalMode
                        )
                        guard let retryPayload = retryResponse.data?.value as? [String: Any],
                              let retryStatus = retryPayload["status"] as? String
                        else {
                            setImportFailure(groupId: groupId, status: "failed")
                            delegate?.showToast(style: .error, text: importFailureToastText(reasonCode: "IMPORT_APPLY_FAILED"))
                            return
                        }
                        payload = retryPayload
                        status = retryStatus
                        reasonCode = retryPayload["reasonCode"] as? String ?? "unknown"
                    }
                }
                if status != "ready" {
                    setImportFailure(groupId: groupId, status: "failed")
                    let diagnostics = parseBridgeDiagnostics(payload["diagnostics"])
                    delegate?.showToast(
                        style: .error,
                        text: importFailureToastText(reasonCode: reasonCode, diagnostics: diagnostics)
                    )
                    return
                }
            }

            mutateImportGroup(groupId) { item in
                ImportGroupItem(
                    id: item.id,
                    title: item.title,
                    locator: item.locator,
                    canonicalRepo: item.canonicalRepo,
                    preparationId: item.preparationId,
                    preparationStatus: item.preparationStatus,
                    securityScan: item.securityScan,
                    preparedAt: item.preparedAt,
                    expiresAt: item.expiresAt,
                    isInstalledLocally: true,
                    aliases: item.aliases,
                    summary: item.summary,
                    starCount: item.starCount,
                    totalInstalls: item.totalInstalls,
                    skillCount: item.skillCount,
                    matchedSkillNames: item.matchedSkillNames,
                    matchedSkills: item.matchedSkills,
                    provider: item.provider,
                    localImport: item.localImport,
                    snapshot: item.snapshot,
                    enrichPhase: item.enrichPhase,
                    previewPhase: item.previewPhase,
                    skills: item.skills,
                    targets: item.targets,
                    sourceMetadata: item.sourceMetadata
                )
            }
            await delegate?.synchronizeAfterMutation(response, inspectSourceId: nil)
            delegate?.applyWarningsFromApplyResponse(response.warnings)
            if let warningToastText = importWarningToastText(warnings: response.warnings) {
                delegate?.showToast(style: .neutral, text: warningToastText)
            } else {
                delegate?.showToast(style: .success, text: localizedText("toast.import.success"))
            }
        } catch {
            let failureStatus: String
            if case .timeout = error as? BridgeClientError {
                failureStatus = "timeout"
            } else {
                failureStatus = "failed"
            }
            setImportFailure(groupId: groupId, status: failureStatus)
            if case .commandFailed(_, let response) = error as? BridgeClientError,
               let response {
                let issue = response.errors.first
                let diagnostics = parseBridgeDiagnostics(response.data?.value)
                delegate?.showToast(
                    style: .error,
                    text: importFailureToastText(reasonCode: issue?.code, diagnostics: diagnostics)
                )
                return
            }
            delegate?.showToast(style: .error, text: localizedText("toast.import.failed", error.localizedDescription))
        }
    }

    func prepareImportGroupIfNeeded(groupId: String, locator: String, localMode: String? = nil) async {
        guard let item = importGroupItem(id: groupId), item.locator == locator else { return }
        guard item.preparationStatus != "ready", item.preparationStatus != "preparing" else { return }
        await prepareImportGroup(groupId: groupId, locator: locator, localMode: localMode ?? item.localMode)
    }

    private func prepareImportGroup(groupId: String, locator: String, token: UInt64? = nil, localMode: String? = nil) async {
        if token == nil {
            importPreparationTokenSeed &+= 1
            importPreparationTokensByGroupId[groupId] = importPreparationTokenSeed
            setImportPreparation(
                groupId: groupId,
                preparationId: importGroupItem(id: groupId)?.preparationId,
                preparationStatus: "preparing",
                preparedAt: importGroupItem(id: groupId)?.preparedAt,
                expiresAt: importGroupItem(id: groupId)?.expiresAt
            )
        }
        let activeToken = token ?? importPreparationTokensByGroupId[groupId]

        do {
            let response = try await queryFacade.prepareImportSource(locator: locator, localMode: localMode)
            guard importPreparationTokensByGroupId[groupId] == activeToken,
                  importGroupItem(id: groupId)?.locator == locator
            else {
                return
            }

            let payload = response.data?.value as? [String: Any] ?? [:]
            setImportPreparation(
                groupId: groupId,
                preparationId: (payload["preparationId"] as? String)?.nonEmpty,
                preparationStatus: (payload["status"] as? String)?.nonEmpty ?? "failed",
                preparedAt: (payload["preparedAt"] as? String)?.nonEmpty,
                expiresAt: (payload["expiresAt"] as? String)?.nonEmpty,
                securityScan: BridgePayloadDecoder.securityScanSummary(from: payload["securityScan"])
            )
        } catch {
            guard importPreparationTokensByGroupId[groupId] == activeToken else {
                return
            }
            let failureStatus: String
            if case .timeout = error as? BridgeClientError {
                failureStatus = "timeout"
            } else {
                failureStatus = "failed"
            }
            setImportPreparation(
                groupId: groupId,
                preparationId: importGroupItem(id: groupId)?.preparationId,
                preparationStatus: failureStatus,
                preparedAt: importGroupItem(id: groupId)?.preparedAt,
                expiresAt: importGroupItem(id: groupId)?.expiresAt
            )
        }

        if importPreparationTokensByGroupId[groupId] == activeToken {
            importPreparationTokensByGroupId.removeValue(forKey: groupId)
        }
    }

    private func seedRecommendedImportGroupsIfNeeded() {
        guard recommendedImportGroups.isEmpty else {
            if importSubmittedQuery.isEmpty, importSearchPhase == .idle {
                importSearchPhase = .ready
            }
            return
        }

        recommendedImportGroups = makeLocalRecommendedImportGroups(recommendationsProvider())
        if importSubmittedQuery.isEmpty {
            importSearchPhase = .ready
        }
    }

    private func makeLocalRecommendedImportGroups(_ recommendations: [ImportRecommendationEntry]) -> [ImportGroupItem] {
        let installedLocators = installedImportKeys()

        return recommendations
            .sorted(by: { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                return lhs.canonicalRepo < rhs.canonicalRepo
            })
            .map { recommendation in
                let normalizedRepo = Self.normalizedImportRecommendationKey(recommendation.canonicalRepo)
                let isInstalledLocally = installedLocators.contains(normalizedRepo)

                return ImportGroupItem(
                    id: normalizedRepo.replacingOccurrences(of: "/", with: "-"),
                    title: Self.localRecommendationTitle(for: recommendation.canonicalRepo),
                    locator: recommendation.locator,
                    canonicalRepo: recommendation.canonicalRepo,
                    preparationId: nil,
                    preparationStatus: nil,
                    preparedAt: nil,
                    expiresAt: nil,
                    isInstalledLocally: isInstalledLocally,
                    aliases: uniqueSorted([recommendation.canonicalRepo, recommendation.locator]),
                    summary: "",
                    starCount: nil,
                    totalInstalls: nil,
                    skillCount: nil,
                    matchedSkillNames: [],
                    matchedSkills: [],
                    provider: "skills",
                    localImport: nil,
                    snapshot: nil,
                    enrichPhase: .idle,
                    previewPhase: .idle,
                    skills: [],
                    targets: []
                )
            }
    }

    private static let recommendationKeyRegexes: [NSRegularExpression] = [
        #"^https?://github\.com/([^/\s]+)/([^/\s]+?)(?:\.git)?$"#,
        #"^git@github\.com:([^/\s]+)/([^/\s]+?)(?:\.git)$"#,
        #"^([^/\s]+)/([^/\s]+?)(?:\.git)?$"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private static func normalizedImportRecommendationKey(_ value: String) -> String {
        if let normalizedRepo = ImportRepositoryIdentity.normalizedGitHubRepo(value) {
            return normalizedRepo
        }

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ""
        }

        let lowered = trimmed
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let range = NSRange(lowered.startIndex..<lowered.endIndex, in: lowered)

        for regex in recommendationKeyRegexes {
            guard let match = regex.firstMatch(in: lowered, options: [], range: range),
                  let ownerRange = Range(match.range(at: 1), in: lowered),
                  let repoRange = Range(match.range(at: 2), in: lowered) else {
                continue
            }

            return ImportRepositoryIdentity.importRecommendationAlias("\(lowered[ownerRange])/\(lowered[repoRange])")
        }

        return ImportRepositoryIdentity.importRecommendationAlias(lowered.replacingOccurrences(of: ".git", with: ""))
    }

    private static func localRecommendationTitle(for canonicalRepo: String) -> String {
        let repoName = canonicalRepo
            .split(separator: "/")
            .last
            .map(String.init) ?? canonicalRepo

        return repoName
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
            .map { token in
                guard let first = token.first else { return "" }
                return String(first).uppercased() + token.dropFirst()
            }
            .joined(separator: " ")
    }

    private func parseImportLoadPhase(_ payload: [String: Any]?) -> ImportLoadPhase {
        guard let payload, let status = payload["status"] as? String else {
            return .idle
        }

        switch status {
        case "loading":
            return .loading
        case "ready":
            return .ready
        case "failed":
            return .failed(importReasonText(reasonCode: payload["reasonCode"] as? String))
        default:
            return .idle
        }
    }

    private func refreshImportGroupInstalledState() {
        if !recommendedImportGroups.isEmpty {
            recommendedImportGroups = recommendedImportGroups.map(withCurrentInstalledState)
        }
        localImportGroups = localImportGroups.map(withCurrentInstalledState)
        if let localFolderPreviewItem {
            self.localFolderPreviewItem = withCurrentInstalledState(localFolderPreviewItem)
        }
        searchImportGroups = searchImportGroups.map(withCurrentInstalledState)
    }

    private func withCurrentInstalledState(_ item: ImportGroupItem) -> ImportGroupItem {
        let isInstalledLocally: Bool
        if item.provider == "local" {
            // Unmanaged local agent groups may overlap an already-installed source;
            // their installed state comes solely from scan status or explicit resolution.
            isInstalledLocally = item.isInstalledLocally
        } else {
            let keys = [item.canonicalRepo, item.locator] + item.aliases
            isInstalledLocally = keys
                .map(Self.normalizedImportRecommendationKey)
                .contains { installedImportKeys().contains($0) }
        }
        return ImportGroupItem(
            id: item.id,
            title: item.title,
            locator: item.locator,
            canonicalRepo: item.canonicalRepo,
            preparationId: item.preparationId,
            preparationStatus: item.preparationStatus,
            securityScan: item.securityScan,
            preparedAt: item.preparedAt,
            expiresAt: item.expiresAt,
            isInstalledLocally: isInstalledLocally,
            aliases: item.aliases,
            summary: item.summary,
            starCount: item.starCount,
            totalInstalls: item.totalInstalls,
            skillCount: item.skillCount,
            matchedSkillNames: item.matchedSkillNames,
            matchedSkills: item.matchedSkills,
            provider: item.provider,
            localImport: item.localImport,
            snapshot: item.snapshot,
            enrichPhase: item.enrichPhase,
            previewPhase: item.previewPhase,
            skills: item.skills,
            targets: item.targets,
            sourceMetadata: item.sourceMetadata
        )
    }

    private func installedImportKeys() -> Set<String> {
        Set(
            allSummaries.flatMap { summary in
                [summary.sourceCanonicalRepo, summary.sourceLocator]
                    .compactMap { $0 }
                    .map(Self.normalizedImportRecommendationKey)
            }
        )
    }

    private func parseMatchedSkills(_ payload: [[String: Any]]?) -> [ImportMatchedSkill] {
        (payload ?? []).compactMap { skill in
            guard let skillId = (skill["skillId"] as? String)?.nonEmpty,
                  let title = (skill["title"] as? String)?.nonEmpty else {
                return nil
            }

            return ImportMatchedSkill(
                skillId: skillId,
                title: title,
                installs: skill["installs"] as? Int
            )
        }
    }

    private func parseImportGroupsPayload(payload: [String: Any]) -> [ImportGroupItem] {
        let groups = payload["groups"] as? [[String: Any]] ?? []
        return groups.compactMap { group in
            guard let id = (group["id"] as? String)?.nonEmpty,
                  let title = (group["title"] as? String)?.nonEmpty,
                  let locator = (group["locator"] as? String)?.nonEmpty,
                  let canonicalRepo = (group["canonicalRepo"] as? String)?.nonEmpty
            else {
                return nil
            }

            let aliases = uniqueSorted(group["aliases"] as? [String] ?? [])
            let matchedSkillNames = uniqueSorted(group["matchedSkillNames"] as? [String] ?? [])
            let matchedSkills = parseMatchedSkills(group["matchedSkills"] as? [[String: Any]])
            let snapshot = BridgePayloadDecoder.sourceSnapshot(from: group["snapshot"] as? [String: Any])
            let provider = group["provider"] as? String ?? "skills"
            let summary = (group["summary"] as? String)?.nonEmpty
                ?? snapshot?.description.nonEmpty
                ?? ""
            let skills = snapshot?.skills.map { skill in
                ImportGroupSkill(
                    id: skill.skillId,
                    title: skill.title,
                    summary: skill.summary,
                    selectedByDefault: true,
                    selectorAliases: [skill.skillId]
                )
            } ?? []

            return ImportGroupItem(
                id: id,
                title: title,
                locator: locator,
                canonicalRepo: canonicalRepo,
                preparationId: (group["preparationId"] as? String)?.nonEmpty,
                preparationStatus: (group["preparationStatus"] as? String)?.nonEmpty,
                preparedAt: (group["preparedAt"] as? String)?.nonEmpty,
                expiresAt: (group["expiresAt"] as? String)?.nonEmpty,
                isInstalledLocally: group["installed"] as? Bool ?? false,
                aliases: aliases,
                summary: summary,
                starCount: group["starCount"] as? Int ?? snapshot?.repoStars,
                totalInstalls: group["totalInstalls"] as? Int ?? snapshot?.totalInstalls,
                skillCount: group["skillCount"] as? Int ?? snapshot?.skillCount,
                matchedSkillNames: matchedSkillNames,
                matchedSkills: matchedSkills,
                provider: provider,
                localImport: nil,
                snapshot: snapshot,
                enrichPhase: parseImportLoadPhase(group["enrichState"] as? [String: Any]),
                previewPhase: .idle,
                skills: skills,
                targets: []
            )
        }
    }

    func markLocalImportGroupInstalled(_ groupId: String) {
        mutateImportGroup(groupId) { item in
            ImportGroupItem(
                id: item.id,
                title: item.title,
                locator: item.locator,
                canonicalRepo: item.canonicalRepo,
                preparationId: item.preparationId,
                preparationStatus: item.preparationStatus,
                securityScan: item.securityScan,
                preparedAt: item.preparedAt,
                expiresAt: item.expiresAt,
                isInstalledLocally: true,
                aliases: item.aliases,
                summary: item.summary,
                starCount: item.starCount,
                totalInstalls: item.totalInstalls,
                skillCount: item.skillCount,
                matchedSkillNames: item.matchedSkillNames,
                matchedSkills: item.matchedSkills,
                provider: item.provider,
                localImport: item.localImport,
                snapshot: item.snapshot,
                enrichPhase: item.enrichPhase,
                previewPhase: item.previewPhase,
                skills: item.skills,
                targets: item.targets,
                sourceMetadata: item.sourceMetadata
            )
        }
    }

    static func aggregateSecurityScans(_ scans: [SecurityScanSummaryViewData]) -> SecurityScanSummaryViewData? {
        guard !scans.isEmpty else { return nil }
        if scans.count == 1 {
            return scans[0]
        }

        let totalWarnings = scans.reduce(0) { $0 + $1.warningCount }
        let totalNotes = scans.reduce(0) { $0 + $1.noteCount }
        let hasFailed = scans.contains { $0.status == "failed" }
        let hasPartial = scans.contains { $0.status == "partial" || $0.coverage == "partial" }
        let hasWarnings = scans.contains { $0.status == "warnings" } || totalWarnings > 0

        let status: String
        if hasFailed {
            status = "failed"
        } else if hasWarnings {
            status = "warnings"
        } else if hasPartial {
            status = "partial"
        } else {
            status = "clean"
        }

        let coverage = hasPartial ? "partial" : (scans.first?.coverage ?? "full")
        let rootContentHash = scans.first(where: { !$0.rootContentHash.isEmpty })?.rootContentHash ?? ""
        let scannerRevision = scans.first(where: { !$0.scannerRevision.isEmpty })?.scannerRevision ?? ""

        var seenFindingIds = Set<String>()
        var mergedFindings: [SecurityFindingViewData] = []
        for scan in scans {
            for finding in scan.findings where seenFindingIds.insert(finding.id).inserted {
                mergedFindings.append(finding)
            }
        }

        return SecurityScanSummaryViewData(
            status: status,
            coverage: coverage,
            warningCount: totalWarnings,
            noteCount: totalNotes,
            rootContentHash: rootContentHash,
            scannerRevision: scannerRevision,
            findings: mergedFindings
        )
    }

    private func parseLocalScanGroupsPayload(payload: [String: Any]) -> [ImportGroupItem] {
        let scanRevision = (payload["scanRevision"] as? String)?.nonEmpty
        let groups = payload["localScanGroups"] as? [[String: Any]] ?? []
        return groups.compactMap { parseSingleLocalScanGroupPayload($0, fallbackScanRevision: scanRevision) }
    }

    private func parseSingleLocalScanGroupPayload(
        _ group: [String: Any],
        fallbackScanRevision: String?
    ) -> ImportGroupItem? {
        guard let id = (group["id"] as? String)?.nonEmpty,
              let title = (group["title"] as? String)?.nonEmpty,
              let status = (group["status"] as? String)?.nonEmpty
        else {
            return nil
        }

        let canonicalRepo = id
        let sourcePaths = group["sourcePaths"] as? [[String: Any]] ?? []
        let skillsPayload = group["skills"] as? [[String: Any]] ?? []
        let provenance = BridgePayloadDecoder.localScanProvenance(from: group["provenance"])
        let choicesPayload = group["importChoices"] as? [[String: Any]] ?? []
        let choices = parseLocalScanImportChoices(
            choicesPayload,
            skills: skillsPayload,
            provenance: provenance
        )
        let selectionRequired = skillsPayload.contains { $0["selectionRequired"] as? Bool ?? false }
        let selectedChoiceId = status == "version-conflict"
            ? nil
            : (choices.count == 1 && !selectionRequired ? choices[0].id : nil)
        let groupSkills = parseLocalScanGroupSkills(skillsPayload, groupStatus: status)
        let matchedSkills = groupSkills.map { skill in
            ImportMatchedSkill(skillId: skill.id, title: skill.title, installs: nil)
        }
        let allSourcePathsAlreadyManaged = !sourcePaths.isEmpty
            && sourcePaths.allSatisfy { $0["alreadyManaged"] as? Bool ?? false }
        let isInstalledLocally = status == "version-conflict"
            ? false
            : (status == "already-managed" || allSourcePathsAlreadyManaged)
        let aggregatedSecurityScan = aggregateLocalScanSecurity(
            skills: skillsPayload,
            groupFallback: group["securityScan"]
        )
        let groupTargets: [ImportGroupTarget] = {
            var seen = Set<String>()
            var resolved: [ImportGroupTarget] = []
            for choice in choicesPayload {
                for targetId in choice["enabledTargets"] as? [String] ?? [] where !targetId.isEmpty {
                    if seen.insert(targetId).inserted {
                        resolved.append(ImportGroupTarget(id: targetId, selectedByDefault: true))
                    }
                }
            }
            return resolved
        }()
        let scanRevision = (group["scanRevision"] as? String)?.nonEmpty ?? fallbackScanRevision
        let securityDigest = (group["securityDigest"] as? String)?.nonEmpty

        return ImportGroupItem(
            id: id,
            title: title,
            locator: choices.first?.locator
                ?? sourcePaths.compactMap { ($0["path"] as? String)?.nonEmpty }.first
                ?? id,
            canonicalRepo: canonicalRepo,
            preparationId: nil,
            preparationStatus: nil,
            securityScan: aggregatedSecurityScan,
            preparedAt: nil,
            expiresAt: nil,
            isInstalledLocally: isInstalledLocally,
            aliases: uniqueSorted([canonicalRepo, id]),
            summary: "",
            starCount: nil,
            totalInstalls: nil,
            skillCount: groupSkills.isEmpty ? nil : groupSkills.count,
            matchedSkillNames: uniqueSorted(groupSkills.map(\.title)),
            matchedSkills: matchedSkills,
            provider: "local",
            localImport: LocalImportInfo(
                validationStatus: status,
                selectedChoiceId: selectedChoiceId,
                choices: choices,
                detectedSkills: parseLocalScanDetectedSkills(
                    groupStatus: status,
                    skills: skillsPayload,
                    sourcePaths: sourcePaths,
                    provenance: provenance
                ),
                provenance: provenance,
                commitStrategy: group["commitStrategy"] as? String,
                autoTag: group["autoTag"] as? String,
                scanRevision: scanRevision,
                securityDigest: securityDigest
            ),
            snapshot: nil,
            enrichPhase: .ready,
            previewPhase: .ready,
            skills: groupSkills,
            targets: groupTargets,
            sourceMetadata: BridgePayloadDecoder.sourceSummary(from: group)
        )
    }

    private func aggregateLocalScanSecurity(
        skills: [[String: Any]],
        groupFallback: Any?
    ) -> SecurityScanSummaryViewData? {
        var variantScans: [SecurityScanSummaryViewData] = []
        for skill in skills {
            let variants = skill["variants"] as? [[String: Any]] ?? []
            let importableVariants = variants.filter { ($0["importable"] as? Bool) ?? true }
            let activeVariants = importableVariants.isEmpty ? variants : importableVariants
            for variant in activeVariants {
                if let scan = BridgePayloadDecoder.securityScanSummary(from: variant["securityScan"]) {
                    variantScans.append(scan)
                }
            }
        }
        if let aggregated = Self.aggregateSecurityScans(variantScans) {
            return aggregated
        }
        return BridgePayloadDecoder.securityScanSummary(from: groupFallback)
    }

    private func parseLocalScanImportChoices(
        _ payload: [[String: Any]],
        skills: [[String: Any]],
        provenance: LocalScanProvenancePayload?
    ) -> [LocalImportChoice] {
        payload.compactMap { choice in
            guard let id = (choice["sourceChoiceId"] as? String)?.nonEmpty,
                  let locator = (choice["sourcePath"] as? String)?.nonEmpty else {
                return nil
            }

            let isMultiSource = (choice["variant"] as? String) == "multi-source" || skills.count > 1
            let matchedSkill = localScanSkillPayload(forChoiceId: id, path: locator, skills: skills)
            let matchedVariant = localScanVariantPayload(forChoiceId: id, path: locator, skill: matchedSkill)
            let scanId = (choice["scanId"] as? String)?.nonEmpty
            let candidateId = (choice["candidateId"] as? String)?.nonEmpty
                ?? (matchedVariant?["candidateId"] as? String)?.nonEmpty
                ?? (scanId?.hasPrefix("candidate:") == true ? scanId : nil)
                ?? (matchedSkill?["candidateIds"] as? [String])?.first?.nonEmpty
            let contentHash = (choice["contentHash"] as? String)?.nonEmpty
                ?? (matchedVariant?["contentHash"] as? String)?.nonEmpty
            let matchedSourceId = (matchedSkill?["matchedSourceId"] as? String)?.nonEmpty
                ?? provenance?.matchedSourceId?.nonEmpty
            let matchKind = (matchedVariant?["matchKind"] as? String)?.nonEmpty
                ?? (matchedSkill?["matchKind"] as? String)?.nonEmpty
                ?? provenance?.matchKind?.nonEmpty
            // Never attribute a single skill's security scan to an entire multi-skill choice.
            let securityScan = BridgePayloadDecoder.securityScanSummary(from: choice["securityScan"])
                ?? (isMultiSource ? nil : BridgePayloadDecoder.securityScanSummary(from: matchedVariant?["securityScan"]))

            return LocalImportChoice(
                id: id,
                label: id,
                locator: locator,
                selectedSkills: parseImportSkillSelections(choice["selectedSkills"] as? [[String: Any]]),
                candidateId: candidateId,
                contentHash: contentHash,
                matchedSourceId: matchedSourceId,
                matchKind: matchKind,
                securityScan: securityScan
            )
        }
    }

    private func parseLocalScanDetectedSkills(
        groupStatus: String,
        skills: [[String: Any]],
        sourcePaths: [[String: Any]],
        provenance: LocalScanProvenancePayload?
    ) -> [LocalImportDetectedSkill] {
        var detectedSkills: [LocalImportDetectedSkill] = []
        var seenVariantKeys = Set<String>()

        // Primary source of truth: skills -> variants -> occurrences.
        for skill in skills {
            for variant in skill["variants"] as? [[String: Any]] ?? [] {
                guard let path = (variant["path"] as? String)?.nonEmpty else {
                    continue
                }
                let variantId = (variant["id"] as? String)?.nonEmpty
                let key = variantId ?? "\(skill["id"] as? String ?? ""):\(path)"
                guard seenVariantKeys.insert(key).inserted else {
                    continue
                }
                let matchingSourcePath = sourcePaths.first { ($0["path"] as? String)?.nonEmpty == path }
                detectedSkills.append(makeLocalScanDetectedSkill(
                    path: path,
                    sourcePath: matchingSourcePath,
                    variant: variant,
                    skill: skill,
                    groupStatus: groupStatus,
                    provenance: provenance
                ))
            }
        }

        // Fallback for legacy payloads without variant arrays.
        if detectedSkills.isEmpty {
            for sourcePath in sourcePaths {
                guard let path = (sourcePath["path"] as? String)?.nonEmpty else {
                    continue
                }
                let skill = localScanSkillPayload(forPath: path, skills: skills)
                let variant = localScanVariantPayload(forPath: path, skill: skill)
                detectedSkills.append(makeLocalScanDetectedSkill(
                    path: path,
                    sourcePath: sourcePath,
                    variant: variant,
                    skill: skill,
                    groupStatus: groupStatus,
                    provenance: provenance
                ))
            }
        }

        return detectedSkills
    }

    private func localScanSkillPayload(
        forChoiceId choiceId: String,
        path: String,
        skills: [[String: Any]]
    ) -> [String: Any]? {
        if let byVariantId = skills.first(where: { skill in
            let variants = skill["variants"] as? [[String: Any]] ?? []
            return variants.contains { ($0["id"] as? String)?.nonEmpty == choiceId }
        }) {
            return byVariantId
        }
        return localScanSkillPayload(forPath: path, skills: skills)
    }

    private func localScanVariantPayload(
        forChoiceId choiceId: String,
        path: String,
        skill: [String: Any]?
    ) -> [String: Any]? {
        let variants = skill?["variants"] as? [[String: Any]] ?? []
        if let byId = variants.first(where: { ($0["id"] as? String)?.nonEmpty == choiceId }) {
            return byId
        }
        return variants.first(where: { ($0["path"] as? String)?.nonEmpty == path })
            ?? (variants.count == 1 ? variants.first : nil)
    }

    private func localScanSkillPayload(forPath path: String, skills: [[String: Any]]) -> [String: Any]? {
        skills.first { skill in
            let variants = skill["variants"] as? [[String: Any]] ?? []
            return variants.contains { ($0["path"] as? String)?.nonEmpty == path }
        } ?? skills.first
    }

    private func localScanVariantPayload(forPath path: String, skill: [String: Any]?) -> [String: Any]? {
        (skill?["variants"] as? [[String: Any]] ?? [])
            .first { ($0["path"] as? String)?.nonEmpty == path }
    }

    private func makeLocalScanDetectedSkill(
        path: String,
        sourcePath: [String: Any]?,
        variant: [String: Any]? = nil,
        skill: [String: Any]?,
        groupStatus: String,
        provenance: LocalScanProvenancePayload?
    ) -> LocalImportDetectedSkill {
        let skillId = (skill?["id"] as? String)?.nonEmpty
            ?? URL(fileURLWithPath: path).lastPathComponent.nonEmpty
            ?? path
        let title = (skill?["title"] as? String)?.nonEmpty ?? skillId
        let status = (skill?["status"] as? String)?.nonEmpty ?? groupStatus
        let variantId = (variant?["id"] as? String)?.nonEmpty
        let parsedOccurrences: [LocalScanOccurrencePayload] = (variant?["occurrences"] as? [[String: Any]] ?? [])
            .compactMap { occ in
                guard let occId = (occ["occurrenceId"] as? String)?.nonEmpty,
                      let entryPath = (occ["entryPath"] as? String)?.nonEmpty,
                      let realPath = (occ["realPath"] as? String)?.nonEmpty,
                      let entryKind = (occ["entryKind"] as? String)?.nonEmpty,
                      let contentHash = (occ["contentHash"] as? String)?.nonEmpty,
                      let rootPath = (occ["rootPath"] as? String)?.nonEmpty,
                      let rootKind = (occ["rootKind"] as? String)?.nonEmpty,
                      let fingerprint = (occ["fingerprint"] as? String)?.nonEmpty else {
                    return nil
                }
                let readerTargets = occ["readerTargetIds"] as? [String] ?? []
                return LocalScanOccurrencePayload(
                    occurrenceId: occId,
                    entryPath: entryPath,
                    realPath: realPath,
                    entryKind: entryKind,
                    linkText: (occ["linkText"] as? String)?.nonEmpty,
                    contentHash: contentHash,
                    rootPath: rootPath,
                    rootKind: rootKind,
                    readerTargetIds: readerTargets,
                    fingerprint: fingerprint
                )
            }
        let discoveredTargets: [String] = {
            if let sourceTargets = sourcePath?["targets"] as? [String], !sourceTargets.isEmpty {
                return sourceTargets
            }
            if !parsedOccurrences.isEmpty {
                var seen = Set<String>()
                var all: [String] = []
                for occ in parsedOccurrences {
                    for target in occ.readerTargetIds where seen.insert(target).inserted {
                        all.append(target)
                    }
                }
                if !all.isEmpty {
                    return all
                }
            }
            if let single = (sourcePath?["target"] as? String)?.nonEmpty
                ?? (variant?["target"] as? String)?.nonEmpty {
                return [single]
            }
            return []
        }()
        let candidateId = (variant?["candidateId"] as? String)?.nonEmpty
            ?? (skill?["candidateIds"] as? [String])?.first?.nonEmpty
        let contentHash = (variant?["contentHash"] as? String)?.nonEmpty
            ?? (sourcePath?["contentHash"] as? String)?.nonEmpty
        let matchedSourceId = (variant?["matchedSourceId"] as? String)?.nonEmpty
            ?? (skill?["matchedSourceId"] as? String)?.nonEmpty
            ?? provenance?.matchedSourceId?.nonEmpty
        let matchedLeafId = (variant?["matchedLeafId"] as? String)?.nonEmpty
            ?? (skill?["matchedLeafId"] as? String)?.nonEmpty
        let matchKind = (variant?["matchKind"] as? String)?.nonEmpty
            ?? (skill?["matchKind"] as? String)?.nonEmpty
            ?? provenance?.matchKind?.nonEmpty
        let securityScan = BridgePayloadDecoder.securityScanSummary(from: variant?["securityScan"])
        let importable = (variant?["importable"] as? Bool) ?? !((sourcePath?["alreadyManaged"] as? Bool) ?? false)
        let selectedByDefault = (variant?["selectedByDefault"] as? Bool) ?? (matchKind != "name-drift" && status != "version-conflict")

        return LocalImportDetectedSkill(
            id: variantId ?? "\(skillId):\(path)",
            title: title,
            localPath: path,
            discoveredTargets: discoveredTargets,
            validationStatus: status,
            skillId: skillId,
            variantId: variantId,
            candidateId: candidateId,
            contentHash: contentHash,
            matchedSourceId: matchedSourceId,
            matchedLeafId: matchedLeafId,
            matchKind: matchKind,
            securityScan: securityScan,
            importable: importable,
            selectedByDefault: selectedByDefault,
            occurrences: parsedOccurrences
        )
    }

    private func parseLocalScanGroupSkills(
        _ payload: [[String: Any]],
        groupStatus: String
    ) -> [ImportGroupSkill] {
        payload.compactMap { skill in
            guard let id = (skill["id"] as? String)?.nonEmpty,
                  let title = (skill["title"] as? String)?.nonEmpty else {
                return nil
            }

            let status = (skill["status"] as? String)?.nonEmpty ?? groupStatus
            let selectionRequired = skill["selectionRequired"] as? Bool ?? false
            return ImportGroupSkill(
                id: id,
                title: title,
                summary: "",
                selectedByDefault: !selectionRequired && status != "already-managed",
                matchedSourceId: skill["matchedSourceId"] as? String,
                matchKind: skill["matchKind"] as? String
            )
        }
    }

    private func applyImportPreviewPayload(
        _ payload: [String: Any],
        for groupId: String,
        fallbackLocator: String,
        fallbackLocalMode: String? = nil
    ) {
        guard let status = payload["status"] as? String else {
            setPreviewPhase(.failed(importFailureToastText(reasonCode: "IMPORT_PREVIEW_INVALID")), for: groupId)
            return
        }

        if status != "ready" {
            setPreviewPhase(.failed(importReasonText(reasonCode: payload["reasonCode"] as? String)), for: groupId)
            return
        }

        let skillsPayload = payload["skills"] as? [[String: Any]] ?? []
        let targetsPayload = payload["targets"] as? [[String: Any]] ?? []
        let selectedSkillUiIds = Set((payload["selectedSkills"] as? [[String: Any]] ?? [])
            .compactMap { ($0["uiId"] as? String)?.nonEmpty })
        let enabledTargets = Set(payload["enabledTargets"] as? [String] ?? [])
        let snapshot = BridgePayloadDecoder.sourceSnapshot(from: payload["snapshot"] as? [String: Any])
        let decodedMetadata = BridgePayloadDecoder.sourceSummary(from: payload)
        let mergedMetadata = SourceSummaryPayload(
            localMode: decodedMetadata.localMode ?? fallbackLocalMode,
            availability: decodedMetadata.availability,
            duplicateLeafs: decodedMetadata.duplicateLeafs
        )
        let securityScan = BridgePayloadDecoder.securityScanSummary(from: payload["securityScan"])

        let skills = skillsPayload.compactMap { skill -> ImportGroupSkill? in
            parseImportPreviewSkill(skill, selectedSkillUiIds: selectedSkillUiIds)
        }

        if skills.count != skillsPayload.count {
            setPreviewPhase(.failed(importFailureToastText(reasonCode: "IMPORT_PREVIEW_INVALID")), for: groupId)
            return
        }

        let targets = targetsPayload.compactMap { target -> ImportGroupTarget? in
            guard let id = (target["id"] as? String)?.nonEmpty else {
                return nil
            }
            return ImportGroupTarget(
                id: id,
                selectedByDefault: enabledTargets.contains(id)
            )
        }

        mutateImportGroup(groupId) { item in
            ImportGroupItem(
                id: item.id,
                title: snapshot?.title ?? (payload["displayName"] as? String)?.nonEmpty ?? item.title,
                locator: (payload["locator"] as? String)?.nonEmpty ?? fallbackLocator,
                canonicalRepo: item.canonicalRepo,
                preparationId: (payload["preparationId"] as? String)?.nonEmpty ?? item.preparationId,
                preparationStatus: (payload["preparationStatus"] as? String)?.nonEmpty ?? item.preparationStatus,
                securityScan: securityScan ?? item.securityScan,
                preparedAt: (payload["preparedAt"] as? String)?.nonEmpty ?? item.preparedAt,
                expiresAt: (payload["expiresAt"] as? String)?.nonEmpty ?? item.expiresAt,
                isInstalledLocally: item.isInstalledLocally,
                aliases: item.aliases,
                summary: item.summary.nonEmpty ?? snapshot?.description ?? "",
                starCount: item.starCount,
                totalInstalls: item.totalInstalls,
                skillCount: skills.isEmpty ? item.skillCount : skills.count,
                matchedSkillNames: item.matchedSkillNames,
                matchedSkills: item.matchedSkills,
                provider: item.provider,
                localImport: item.localImport,
                snapshot: snapshot ?? item.snapshot,
                enrichPhase: snapshot != nil ? .ready : item.enrichPhase,
                previewPhase: .ready,
                skills: skills,
                targets: targets,
                sourceMetadata: mergedMetadata
            )
        }
    }

    private func parseImportPreviewSkill(
        _ payload: [String: Any],
        selectedSkillUiIds: Set<String>
    ) -> ImportGroupSkill? {
        guard let providerSkillId = (payload["providerSkillId"] as? String)?.nonEmpty,
              let title = (payload["title"] as? String)?.nonEmpty,
              let selection = parseImportPreviewSkillSelection(payload),
              let selectorAliases = payload["selectorAliases"] as? [String] else {
            return nil
        }

        return ImportGroupSkill(
            id: providerSkillId,
            title: title,
            summary: (payload["summary"] as? String) ?? "",
            selectedByDefault: selectedSkillUiIds.contains(selection.uiId),
            selection: selection,
            selectorAliases: uniqueSorted(selectorAliases)
        )
    }

    private func parseImportPreviewSkillSelection(_ payload: [String: Any]) -> ImportSkillSelection? {
        guard let uiId = (payload["uiId"] as? String)?.nonEmpty,
              let selector = payload["selector"] as? [String: Any],
              (selector["kind"] as? String) == "repoPath",
              let selectorPath = (selector["path"] as? String)?.nonEmpty else {
            return nil
        }

        return ImportSkillSelection(uiId: uiId, selector: .repoPath(selectorPath))
    }

    private func parseImportSkillSelections(_ payload: [[String: Any]]?) -> [ImportSkillSelection] {
        (payload ?? []).compactMap { item in
            guard let uiId = (item["uiId"] as? String)?.nonEmpty,
                  let selector = item["selector"] as? [String: Any],
                  (selector["kind"] as? String) == "repoPath",
                  let selectorPath = (selector["path"] as? String)?.nonEmpty else {
                return nil
            }
            return ImportSkillSelection(uiId: uiId, selector: .repoPath(selectorPath))
        }
    }

    private func setPreviewPhase(_ phase: ImportLoadPhase, for groupId: String) {
        mutateImportGroup(groupId) { item in
            ImportGroupItem(
                id: item.id,
                title: item.title,
                locator: item.locator,
                canonicalRepo: item.canonicalRepo,
                preparationId: item.preparationId,
                preparationStatus: item.preparationStatus,
                securityScan: item.securityScan,
                preparedAt: item.preparedAt,
                expiresAt: item.expiresAt,
                isInstalledLocally: item.isInstalledLocally,
                aliases: item.aliases,
                summary: item.summary,
                starCount: item.starCount,
                totalInstalls: item.totalInstalls,
                skillCount: item.skillCount,
                matchedSkillNames: item.matchedSkillNames,
                matchedSkills: item.matchedSkills,
                provider: item.provider,
                localImport: item.localImport,
                snapshot: item.snapshot,
                enrichPhase: item.enrichPhase,
                previewPhase: phase,
                skills: item.skills,
                targets: item.targets,
                sourceMetadata: item.sourceMetadata
            )
        }
    }

    private func setImportPreparation(
        groupId: String,
        preparationId: String?,
        preparationStatus: String?,
        preparedAt: String?,
        expiresAt: String?,
        securityScan: SecurityScanSummaryViewData? = nil
    ) {
        mutateImportGroup(groupId) { item in
            ImportGroupItem(
                id: item.id,
                title: item.title,
                locator: item.locator,
                canonicalRepo: item.canonicalRepo,
                preparationId: preparationId,
                preparationStatus: preparationStatus,
                securityScan: securityScan ?? item.securityScan,
                preparedAt: preparedAt,
                expiresAt: expiresAt,
                isInstalledLocally: item.isInstalledLocally,
                aliases: item.aliases,
                summary: item.summary,
                starCount: item.starCount,
                totalInstalls: item.totalInstalls,
                skillCount: item.skillCount,
                matchedSkillNames: item.matchedSkillNames,
                matchedSkills: item.matchedSkills,
                provider: item.provider,
                localImport: item.localImport,
                snapshot: item.snapshot,
                enrichPhase: item.enrichPhase,
                previewPhase: item.previewPhase,
                skills: item.skills,
                targets: item.targets,
                sourceMetadata: item.sourceMetadata
            )
        }
    }

    private func setImportFailure(groupId: String, status: String) {
        let item = importGroupItem(id: groupId)
        setImportPreparation(
            groupId: groupId,
            preparationId: item?.preparationId,
            preparationStatus: status,
            preparedAt: item?.preparedAt,
            expiresAt: item?.expiresAt,
            securityScan: item?.securityScan
        )
    }

    private func importGroupItem(id groupId: String) -> ImportGroupItem? {
        if let localFolderPreviewItem, localFolderPreviewItem.id == groupId {
            return localFolderPreviewItem
        }
        if let group = recommendedImportGroups.first(where: { $0.id == groupId }) {
            return group
        }
        if let group = localImportGroups.first(where: { $0.id == groupId }) {
            return group
        }
        return searchImportGroups.first(where: { $0.id == groupId })
    }

    private func mutateImportGroup(_ groupId: String, transform: (ImportGroupItem) -> ImportGroupItem) {
        if let item = localFolderPreviewItem, item.id == groupId {
            localFolderPreviewItem = transform(item)
        }
        if let index = recommendedImportGroups.firstIndex(where: { $0.id == groupId }) {
            recommendedImportGroups[index] = transform(recommendedImportGroups[index])
        }
        if let index = localImportGroups.firstIndex(where: { $0.id == groupId }) {
            localImportGroups[index] = transform(localImportGroups[index])
        }
        if let index = searchImportGroups.firstIndex(where: { $0.id == groupId }) {
            searchImportGroups[index] = transform(searchImportGroups[index])
        }
    }

    private func importReasonText(reasonCode: String?) -> PresentationText {
        DesktopIssuePresentationCatalog.detailText(
            forInternalCode: reasonCode,
            locale: Self.presentationLocale
        )
    }

    private func importFailureToastText(reasonCode: String?, diagnostics: [BridgeDiagnostic] = []) -> PresentationText {
        DesktopIssuePresentationCatalog.toastText(
            forInternalCode: reasonCode,
            diagnostics: diagnostics,
            context: DesktopIssueContext.from(diagnostics: diagnostics),
            locale: Self.presentationLocale
        )
    }

    private func importFailurePresentationText(
        fallback: PresentationText,
        error: Error
    ) -> PresentationText {
        guard case .commandFailed(_, let response) = error as? BridgeClientError,
              let response else {
            return fallback
        }

        let diagnostics = parseBridgeDiagnostics(response.data?.value)
        let reasonCode = response.errors.first?.code
        return importFailureToastText(reasonCode: reasonCode, diagnostics: diagnostics)
    }

    private func importWarningToastText(warnings: [BridgeIssue]) -> PresentationText? {
        for priority in ["IMPORT_SELECTORS_UNRESOLVED_USED_ALL",
                         "IMPORT_SELECTOR_NOT_FOUND",
                         "IMPORT_SELECTOR_AMBIGUOUS"] {
            if let match = warnings.first(where: { $0.code == priority }) {
                return DesktopIssuePresentationCatalog.successWarningToastText(
                    forInternalCode: match.code,
                    locale: Self.presentationLocale
                )
            }
        }
        return nil
    }

    private func parseBridgeDiagnostics(_ value: Any?) -> [BridgeDiagnostic] {
        let rawPayloads: Any?
        if let object = value as? [String: Any] {
            rawPayloads = object["diagnostics"]
        } else {
            rawPayloads = value
        }
        guard let payloads = rawPayloads as? [[String: Any]] else {
            return []
        }
        return payloads.compactMap(BridgeDiagnostic.init(payload:))
    }

    private func fetchImportSearchResponse(query: String?) async throws -> BridgeResponse {
        let normalizedQuery = query?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? "__recommended__"

        if let existingTask = importSearchTasksByQuery[normalizedQuery] {
            return try await existingTask.value
        }

        importSearchTokenSeed &+= 1
        let token = importSearchTokenSeed
        let task = Task { [queryFacade] in
            try await queryFacade.searchImportGroups(query: query)
        }
        importSearchTasksByQuery[normalizedQuery] = task
        importSearchTokensByQuery[normalizedQuery] = token

        do {
            let response = try await task.value
            if importSearchTokensByQuery[normalizedQuery] == token {
                importSearchTasksByQuery.removeValue(forKey: normalizedQuery)
                importSearchTokensByQuery.removeValue(forKey: normalizedQuery)
            }
            return response
        } catch {
            if importSearchTokensByQuery[normalizedQuery] == token {
                importSearchTasksByQuery.removeValue(forKey: normalizedQuery)
                importSearchTokensByQuery.removeValue(forKey: normalizedQuery)
            }
            throw error
        }
    }

    private func fetchImportPreviewResponse(
        groupId: String,
        locator: String,
        localMode: String? = nil
    ) async throws -> BridgeResponse {
        if let existingTask = importPreviewTasksByGroupId[groupId] {
            return try await existingTask.value
        }

        importPreviewTokenSeed &+= 1
        let token = importPreviewTokenSeed
        let task = Task { [queryFacade] in
            try await queryFacade.previewImportSource(locator: locator, includeSecurityScan: true, localMode: localMode)
        }
        importPreviewTasksByGroupId[groupId] = task
        importPreviewTokensByGroupId[groupId] = token

        do {
            let response = try await task.value
            if importPreviewTokensByGroupId[groupId] == token {
                importPreviewTasksByGroupId.removeValue(forKey: groupId)
                importPreviewTokensByGroupId.removeValue(forKey: groupId)
            }
            return response
        } catch {
            if importPreviewTokensByGroupId[groupId] == token {
                importPreviewTasksByGroupId.removeValue(forKey: groupId)
                importPreviewTokensByGroupId.removeValue(forKey: groupId)
            }
            throw error
        }
    }

    static var presentationLocale: Locale {
        PresentationText.presentationLocale
    }

    private func localizedText(_ key: String, _ arguments: String...) -> PresentationText {
        delegate?.localizedText(key, arguments) ?? .plain(key)
    }

    private func uniqueSorted(_ values: [String]) -> [String] { Array(Set(values)).sorted() }
}

@MainActor
protocol ImportLogicDelegate: AnyObject {
    var currentRoute: DesktopRoute { get }
    var importScope: ProjectScopeSelection { get }
    func showToast(style: ToastStyle, text: PresentationText)
    func synchronizeAfterMutation(_ response: BridgeResponse, inspectSourceId: String?) async
    func applyWarningsFromApplyResponse(_ warnings: [BridgeIssue])
    func localizedText(_ key: String, _ arguments: [String]) -> PresentationText
}
