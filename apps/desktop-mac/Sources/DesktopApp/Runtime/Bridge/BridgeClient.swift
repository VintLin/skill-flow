import Darwin
import Foundation

enum RuntimeDependency: String {
    case node
    case git
    case npx
}

enum BridgeClientError: Error, LocalizedError {
    case helperMissing
    case invalidResponse
    case commandFailed(String, response: BridgeResponse? = nil)
    case timeout(UInt64)
    case emptyResponse
    case missingDependency(RuntimeDependency)

    private var locale: Locale {
        let rawValue = UserDefaults.standard.string(forKey: DesktopLanguage.storageKey)
        if rawValue == nil, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return DesktopLanguage.en.locale
        }
        return DesktopLanguage(storageValue: rawValue ?? DesktopLanguage.system.rawValue).locale
    }

    var errorDescription: String? {
        switch self {
        case .helperMissing:
            return L10n.string("bridge.error.helper_missing", locale: locale)
        case .invalidResponse:
            return L10n.string("bridge.error.invalid_response", locale: locale)
        case .commandFailed(let message, _):
            return message
        case .timeout(let timeoutMs):
            return L10n.string("bridge.error.timeout", locale: locale, arguments: [String(timeoutMs)])
        case .emptyResponse:
            return L10n.string("bridge.error.empty_response", locale: locale)
        case .missingDependency(let dependency):
            return L10n.string(
                "bridge.error.missing_dependency.\(dependency.rawValue)",
                locale: locale,
                arguments: [BridgeClient.desktopPrerequisitesURL.absoluteString]
            )
        }
    }
}

final class BridgeClient: @unchecked Sendable {
    static let desktopPrerequisitesURL = URL(string: "https://github.com/VintLin/skill-flow#desktop-prerequisites")!

    private enum ProcessExitOutcome {
        case exited
        case timedOut
    }

    private final class ProcessExitWaitState: @unchecked Sendable {
        private var continuation: CheckedContinuation<ProcessExitOutcome, Never>?
        private var outcome: ProcessExitOutcome?
        private let lock = NSLock()

        func setContinuation(_ continuation: CheckedContinuation<ProcessExitOutcome, Never>) {
            lock.lock()
            if let outcome {
                lock.unlock()
                continuation.resume(returning: outcome)
                return
            }

            self.continuation = continuation
            lock.unlock()
        }

        @discardableResult
        func resolve(_ outcome: ProcessExitOutcome) -> Bool {
            lock.lock()
            guard self.outcome == nil else {
                lock.unlock()
                return false
            }

            self.outcome = outcome
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()

            continuation?.resume(returning: outcome)
            return true
        }
    }

    private final class ThreadSafeBuffer: @unchecked Sendable {
        private var data = Data()
        private let lock = NSLock()

        func append(_ chunk: Data) {
            lock.lock()
            data.append(chunk)
            lock.unlock()
        }

        func snapshot() -> Data {
            lock.lock()
            defer { lock.unlock() }
            return data
        }
    }

    /// Pipe reads may split UTF-8/JSON at arbitrary bytes. Only complete,
    /// correlated frames are delivered, in pipe order, to one async consumer.
    private final class UpdateProgressReader: @unchecked Sendable {
        private let lock = NSLock()
        private var pending = Data()
        private let requestId: String
        private let continuation: AsyncStream<BridgeUpdateProgress>.Continuation

        init(requestId: String, continuation: AsyncStream<BridgeUpdateProgress>.Continuation) {
            self.requestId = requestId
            self.continuation = continuation
        }

        func append(_ chunk: Data) {
            lock.lock()
            defer { lock.unlock() }
            pending.append(chunk)
            let prefix = Data("SKILL_FLOW_UPDATE_PROGRESS ".utf8)
            while let newline = pending.firstIndex(of: 10) {
                let line = pending[..<newline]
                if line.starts(with: prefix),
                   let event = try? JSONDecoder().decode(BridgeUpdateProgress.self, from: Data(line.dropFirst(prefix.count))),
                   event.protocolVersion == "1.0", event.command == .update,
                   event.requestId == requestId, !event.sourceId.isEmpty {
                    continuation.yield(event)
                }
                pending.removeSubrange(...newline)
            }
            // Keep unrelated diagnostics or malformed unterminated output bounded.
            if pending.count > 65_536 { pending.removeAll() }
        }
    }

    private final class ActiveHelperRegistry: @unchecked Sendable {
        private enum Mode {
            case normal
            case terminating
            case recoveryRequired
        }

        private struct Entry {
            let process: Process
            let command: BridgeCommand
        }

        private var entries: [ObjectIdentifier: Entry] = [:]
        private var mode: Mode = .normal
        private let lock = NSLock()

        func run(_ process: Process, command: BridgeCommand) throws {
            lock.lock()
            defer { lock.unlock() }
            if shouldCancelBeforeLaunchLocked(command) {
                throw BridgeClientError.commandFailed("Operation cancelled because Skill Flow is terminating.")
            }
            try process.run()
            entries[ObjectIdentifier(process)] = Entry(process: process, command: command)
        }

        func clear(ifMatching process: Process) {
            lock.lock()
            entries.removeValue(forKey: ObjectIdentifier(process))
            lock.unlock()
        }

        func requestTerminationCancellation() {
            lock.lock()
            mode = .terminating
            lock.unlock()
        }

        func clearTerminationCancellation() {
            lock.lock()
            mode = .normal
            lock.unlock()
        }

        func markRecoveryRequired() {
            lock.lock()
            mode = .recoveryRequired
            lock.unlock()
        }

        func shouldCancelBeforeLaunch(_ command: BridgeCommand) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return shouldCancelBeforeLaunchLocked(command)
        }

        private func shouldCancelBeforeLaunchLocked(_ command: BridgeCommand) -> Bool {
            switch mode {
            case .normal:
                return false
            case .terminating:
                return command.helperTerminationRole.isCancellableOnQuit
            case .recoveryRequired:
                return !command.helperTerminationRole.isAllowedDuringRecoveryRequired
            }
        }

        func hasCancellableHelpers() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return entries.values.contains { entry in
                entry.process.isRunning && entry.command.helperTerminationRole.isCancellableOnQuit
            }
        }

        func cancellableProcesses() -> [Process] {
            lock.lock()
            defer { lock.unlock() }
            return entries.values.compactMap { entry in
                guard entry.process.isRunning, entry.command.helperTerminationRole.isCancellableOnQuit else {
                    return nil
                }
                return entry.process
            }
        }
    }

    private final class EnvironmentResolutionCache: @unchecked Sendable {
        struct Key: Equatable {
            let helperOverride: String?
            let nodeOverride: String?
            let currentDirectoryPath: String
        }

        struct Resolved {
            let helperURL: URL
            let nodeExecutable: String
            let bundledNodeBinDirectory: String?
            let isNodeAvailable: Bool
        }

        private let lock = NSLock()
        private var cachedKey: Key?
        private var cachedResolved: Resolved?

        func lookup(for key: Key) -> Resolved? {
            lock.lock()
            defer { lock.unlock() }
            guard cachedKey == key else { return nil }
            return cachedResolved
        }

        func store(_ resolved: Resolved, for key: Key) {
            lock.lock()
            cachedKey = key
            cachedResolved = resolved
            lock.unlock()
        }
    }

    private let mutationCoordinator = MutationCoordinator()
    private let environmentCache = EnvironmentResolutionCache()
    private let commandTimeoutMilliseconds: UInt64
    private let importCommandTimeoutMilliseconds: UInt64
    private let updateSourceTimeoutMilliseconds: UInt64
    private let updateCommandMaximumTimeoutMilliseconds: UInt64
    private let commandTimeoutGraceMilliseconds: UInt64
    private let quitCancellationGraceMilliseconds: UInt64
    private let activeHelper = ActiveHelperRegistry()

    init(
        commandTimeoutMilliseconds: UInt64 = 60_000,
        // Network-heavy import/add work often needs more than 3 minutes on unstable links.
        importCommandTimeoutMilliseconds: UInt64 = 300_000,
        // One source receives five minutes; selected updates scale to a 15-minute ceiling.
        updateSourceTimeoutMilliseconds: UInt64 = 300_000,
        updateCommandMaximumTimeoutMilliseconds: UInt64 = 900_000,
        commandTimeoutGraceMilliseconds: UInt64 = 1_000,
        quitCancellationGraceMilliseconds: UInt64 = 5_000
    ) {
        self.commandTimeoutMilliseconds = commandTimeoutMilliseconds
        self.importCommandTimeoutMilliseconds = importCommandTimeoutMilliseconds
        self.updateSourceTimeoutMilliseconds = updateSourceTimeoutMilliseconds
        self.updateCommandMaximumTimeoutMilliseconds = updateCommandMaximumTimeoutMilliseconds
        self.commandTimeoutGraceMilliseconds = commandTimeoutGraceMilliseconds
        self.quitCancellationGraceMilliseconds = quitCancellationGraceMilliseconds
    }

    func previewCache() async throws -> CachePlan {
        let response = try await send(command: .previewCache)
        return try BridgePayloadDecoder.decode(CachePlan.self, from: response)
    }

    func clearCache(digest: String, groups: [CacheGroup]) async throws -> CacheReceipt {
        let response = try await mutationCoordinator.runMutation {
            try await self.send(command: .clearCache, payload: [
                "digest": AnyCodable(digest),
                "groups": AnyCodable(groups.map(\.rawValue)),
            ])
        }
        return try BridgePayloadDecoder.decode(CacheReceipt.self, from: response)
    }

    func portableSyncStatus() async throws -> BridgeResponse {
        try await send(command: .portableSyncStatus)
    }

    func sendAICommand(_ command: BridgeCommand, payload: [String: AnyCodable]? = nil) async throws -> BridgeResponse {
        switch command.helperTerminationRole {
        case .durableMutation:
            return try await mutationCoordinator.runMutation {
                try await self.send(command: command, payload: payload)
            }
        default:
            return try await send(command: command, payload: payload)
        }
    }

    func setPortableSyncEnabled(_ enabled: Bool) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .setPortableSyncEnabled, payload: ["enabled": AnyCodable(enabled)])
        }
    }

    func exportPortableSyncBundle() async throws -> BridgeResponse {
        try await send(command: .exportPortableSyncBundle)
    }

    func confirmPortableSyncCommit(expectedDigest: String, revision: Int) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .confirmPortableSyncCommit, payload: [
                "expectedDigest": AnyCodable(expectedDigest), "revision": AnyCodable(revision)
            ])
        }
    }

    func reconcilePortableSyncBundle(remoteFiles: [String: String], dryRun: Bool = false) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .reconcilePortableSyncBundle, payload: [
                "remoteFiles": AnyCodable(remoteFiles), "dryRun": AnyCodable(dryRun)
            ])
        }
    }

    func relocateLocalSource(sourceId: String, newPath: String) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .relocateLocalSource, payload: [
                "sourceId": AnyCodable(sourceId), "newPath": AnyCodable(newPath)
            ])
        }
    }

    func detectLocalGitAssociations(sourceId: String? = nil) async throws -> BridgeResponse {
        var payload: [String: AnyCodable] = [:]
        if let sourceId, !sourceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["sourceId"] = AnyCodable(sourceId)
        }
        return try await send(command: .detectLocalGitAssociations, payload: payload.isEmpty ? nil : payload)
    }

    func convertLocalSourcesToGit(
        gitLocator: String,
        localSourceIds: [String],
        existingGitSourceId: String? = nil
    ) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = [
                "gitLocator": AnyCodable(gitLocator),
                "localSourceIds": AnyCodable(localSourceIds),
            ]
            if let existingGitSourceId, !existingGitSourceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                payload["existingGitSourceId"] = AnyCodable(existingGitSourceId)
            }
            return try await self.send(command: .convertLocalSourcesToGit, payload: payload)
        }
    }

    func bootstrap() async throws -> BridgeResponse {
        do {
            _ = try await migrateStateToV2()
        } catch let error as BridgeClientError {
            guard try await shouldProceedWithBootstrapAfterMigrationFailure(error) else {
                throw error
            }
        }
        return try await send(command: .bootstrap, payload: ["includeExternalCandidates": AnyCodable(true)])
    }

    private func shouldProceedWithBootstrapAfterMigrationFailure(_ error: BridgeClientError) async throws -> Bool {
        guard case .commandFailed = error,
              let statusResponse = try? await inspectStateMigration(),
              let statusData = statusResponse.data?.value as? [String: Any],
              (statusData["status"] as? String) == "invalid",
              let diagnostics = statusData["diagnostics"] as? [[String: Any]],
              let first = diagnostics.first,
              (first["code"] as? String) == "STATE_FILE_MISSING",
              let missingPath = first["path"] as? String,
              missingPath.hasSuffix("/manifest.json") || missingPath.hasSuffix("\\manifest.json") else {
            return false
        }
        return true
    }

    func scanExternalCandidates(refresh: Bool = true) async throws -> BridgeResponse {
        try await send(command: .scanExternalCandidates, payload: ["refresh": AnyCodable(refresh)])
    }

    func adoptExternalSource(paths: [String], displayName: String? = nil) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = ["paths": AnyCodable(paths)]
            if let displayName { payload["displayName"] = AnyCodable(displayName) }
            return try await self.send(command: .adoptExternalSource, payload: payload)
        }
    }

    func migrateExternalSkill(
        candidateId: String,
        targetIds: [String],
        strategyByTarget: [String: String] = [:],
        expectedContentHash: String
    ) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .migrateExternalSkill, payload: [
                "candidateId": AnyCodable(candidateId),
                "destination": AnyCodable("managed-source"),
                "targetIds": AnyCodable(targetIds),
                "strategyByTarget": AnyCodable(strategyByTarget),
                "expectedContentHash": AnyCodable(expectedContentHash),
            ])
        }
    }

    func absorbLocalScanSkill(
        candidateId: String,
        expectedContentHash: String,
        targetIds: [String],
        commitStrategy: String? = nil,
        autoTag: String? = nil,
        matchedSourceId: String? = nil,
        matchKind: String? = nil,
        sourcePath: String? = nil
    ) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = [
                "candidateId": AnyCodable(candidateId),
                "expectedContentHash": AnyCodable(expectedContentHash),
                "targetIds": AnyCodable(targetIds),
            ]
            if let commitStrategy, !commitStrategy.isEmpty {
                payload["commitStrategy"] = AnyCodable(commitStrategy)
            }
            if let autoTag, !autoTag.isEmpty {
                payload["autoTag"] = AnyCodable(autoTag)
            }
            if let matchedSourceId, !matchedSourceId.isEmpty {
                payload["matchedSourceId"] = AnyCodable(matchedSourceId)
            }
            if let matchKind, !matchKind.isEmpty {
                payload["matchKind"] = AnyCodable(matchKind)
            }
            if let sourcePath, !sourcePath.isEmpty {
                payload["sourcePath"] = AnyCodable(sourcePath)
            }
            return try await self.send(command: .absorbLocalScanSkill, payload: payload)
        }
    }

    func resolveLocalScanGroup(_ request: ResolveLocalScanGroupRequest) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = [
                "operationId": AnyCodable(request.operationId),
                "groupId": AnyCodable(request.groupId),
                "action": AnyCodable(request.action),
                "selections": AnyCodable(request.selections.map { selection -> [String: Any] in
                    var dict: [String: Any] = [
                        "skillId": selection.skillId,
                        "variantId": selection.variantId,
                        "occurrenceIds": selection.occurrenceIds,
                        "expectedContentHash": selection.expectedContentHash,
                        "deployTargetIds": selection.deployTargetIds,
                    ]
                    if let candidateId = selection.candidateId, !candidateId.isEmpty {
                        dict["candidateId"] = candidateId
                    }
                    if let matchedSourceId = selection.matchedSourceId, !matchedSourceId.isEmpty {
                        dict["matchedSourceId"] = matchedSourceId
                    }
                    if let matchedLeafId = selection.matchedLeafId, !matchedLeafId.isEmpty {
                        dict["matchedLeafId"] = matchedLeafId
                    }
                    if let matchKind = selection.matchKind, !matchKind.isEmpty {
                        dict["matchKind"] = matchKind
                    }
                    if let driftDecision = selection.driftDecision, !driftDecision.isEmpty {
                        dict["driftDecision"] = driftDecision
                    }
                    return dict
                }),
            ]
            if let scanRevision = request.scanRevision, !scanRevision.isEmpty {
                payload["scanRevision"] = AnyCodable(scanRevision)
            }
            if let commitStrategy = request.commitStrategy, !commitStrategy.isEmpty {
                payload["commitStrategy"] = AnyCodable(commitStrategy)
            }
            if let displayName = request.displayName, !displayName.isEmpty {
                payload["displayName"] = AnyCodable(displayName)
            }
            if let autoTag = request.autoTag, !autoTag.isEmpty {
                payload["autoTag"] = AnyCodable(autoTag)
            }
            if let gitUpstreamLocator = request.gitUpstreamLocator, !gitUpstreamLocator.isEmpty {
                payload["gitUpstreamLocator"] = AnyCodable(gitUpstreamLocator)
            }
            if let acknowledgedSecurityDigest = request.acknowledgedSecurityDigest, !acknowledgedSecurityDigest.isEmpty {
                payload["acknowledgedSecurityDigest"] = AnyCodable(acknowledgedSecurityDigest)
            }
            if let allowDriftCleanup = request.allowDriftCleanup {
                payload["allowDriftCleanup"] = AnyCodable(allowDriftCleanup)
            }
            return try await self.send(command: .resolveLocalScanGroup, payload: payload)
        }
    }

    func list() async throws -> BridgeResponse {
        try await send(command: .list)
    }

    func inspectStateMigration() async throws -> BridgeResponse {
        try await send(command: .inspectStateMigration)
    }

    func migrateStateToV2() async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(
                command: .migrateState,
                payload: [
                    "to": AnyCodable(2),
                    "backup": AnyCodable(true),
                ]
            )
        }
    }

    func inspect(sourceId: String, scope: ProjectScopeSelection = .global) async throws -> BridgeResponse {
        try await send(
            command: .inspect,
            payload: [
                "sourceId": AnyCodable(sourceId),
                "scope": AnyCodable(scope.bridgePayload),
            ]
        )
    }

    func inspectSkillSecurity(sourceId: String, leafId: String, refresh: Bool = false) async throws -> BridgeResponse {
        try await send(
            command: .inspectSkillSecurity,
            payload: [
                "sourceId": AnyCodable(sourceId),
                "leafId": AnyCodable(leafId),
                "refresh": AnyCodable(refresh),
            ]
        )
    }

    func inspectEnrichment(sourceId: String) async throws -> BridgeResponse {
        try await send(command: .inspectEnrichment, payload: ["sourceId": AnyCodable(sourceId)])
    }

    func refreshUsage(trigger: String = "scheduled") async throws -> BridgeResponse {
        try await send(command: .refreshUsage, payload: ["trigger": AnyCodable(trigger)])
    }

    func usageSnapshot(rangePreset: String, from: String?, to: String?) async throws -> BridgeResponse {
        var range: [String: Any] = ["preset": rangePreset]
        if let from { range["from"] = from }
        if let to { range["to"] = to }
        return try await send(command: .usageSnapshot, payload: ["range": AnyCodable(range)])
    }

    func searchImportGroups(query: String?) async throws -> BridgeResponse {
        let payload: [String: AnyCodable]
        if let query {
            payload = ["query": AnyCodable(query)]
        } else {
            payload = [:]
        }
        return try await send(command: .searchImportGroups, payload: payload)
    }

    func scanLocalImportGroups(path: String?, includeSecurityScan: Bool = false) async throws -> BridgeResponse {
        let payload: [String: AnyCodable]
        if let path {
            var next = ["path": AnyCodable(path)]
            if includeSecurityScan { next["includeSecurityScan"] = AnyCodable(true) }
            payload = next
        } else {
            payload = includeSecurityScan ? ["includeSecurityScan": AnyCodable(true)] : [:]
        }
        return try await send(command: .scanLocalImportGroups, payload: payload)
    }

    func previewImportSource(locator: String, includeSecurityScan: Bool = false) async throws -> BridgeResponse {
        try await previewImportSource(locator: locator, includeSecurityScan: includeSecurityScan, localMode: nil)
    }

    func previewImportSource(locator: String, includeSecurityScan: Bool = false, localMode: String?) async throws -> BridgeResponse {
        var payload: [String: AnyCodable] = ["locator": AnyCodable(locator)]
        if let localMode { payload["localMode"] = AnyCodable(localMode) }
        if includeSecurityScan { payload["includeSecurityScan"] = AnyCodable(true) }
        return try await send(command: .previewImportSource, payload: payload)
    }

    func prepareImportSource(locator: String) async throws -> BridgeResponse {
        try await prepareImportSource(locator: locator, localMode: nil)
    }

    func prepareImportSource(locator: String, localMode: String?) async throws -> BridgeResponse {
        var payload = ["locator": AnyCodable(locator)]
        if let localMode { payload["localMode"] = AnyCodable(localMode) }
        return try await send(command: .prepareImportSource, payload: payload)
    }

    func commitImportSource(
        preparationId: String,
        selectedSkills: [ImportSkillSelection],
        enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode = .selected,
        acknowledgeSecurityWarnings: Bool = false
    ) async throws -> BridgeResponse {
        try await commitImportSource(
            preparationId: preparationId,
            selectedSkills: selectedSkills,
            enabledTargets: enabledTargets,
            skillSelectionMode: skillSelectionMode,
            scope: .global,
            acknowledgeSecurityWarnings: acknowledgeSecurityWarnings
        )
    }

    func commitImportSource(
        preparationId: String,
        selectedSkills: [ImportSkillSelection],
        enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode = .selected,
        scope: ProjectScopeSelection,
        acknowledgeSecurityWarnings: Bool = false
    ) async throws -> BridgeResponse {
        try await commitImportSource(
            preparationId: preparationId, selectedSkills: selectedSkills, enabledTargets: enabledTargets,
            skillSelectionMode: skillSelectionMode, scope: scope,
            acknowledgeSecurityWarnings: acknowledgeSecurityWarnings, localMode: nil
        )
    }

    func commitImportSource(
        preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode = .selected, scope: ProjectScopeSelection = .global,
        acknowledgeSecurityWarnings: Bool = false, localMode: String?
    ) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.sendCommitImportSourceDraft(
                localMode: localMode,
                preparationId: preparationId,
                selectedSkills: selectedSkills,
                enabledTargets: enabledTargets,
                skillSelectionMode: skillSelectionMode,
                scope: scope,
                acknowledgeSecurityWarnings: acknowledgeSecurityWarnings
            )
        }
    }

    func importSource(
        locator: String,
        selectedSkills: [ImportSkillSelection],
        enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode = .selected,
        acknowledgeSecurityWarnings: Bool = false
    ) async throws -> BridgeResponse {
        try await importSource(
            locator: locator,
            selectedSkills: selectedSkills,
            enabledTargets: enabledTargets,
            skillSelectionMode: skillSelectionMode,
            scope: .global,
            acknowledgeSecurityWarnings: acknowledgeSecurityWarnings
        )
    }

    func importSource(
        locator: String,
        selectedSkills: [ImportSkillSelection],
        enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode = .selected,
        scope: ProjectScopeSelection,
        acknowledgeSecurityWarnings: Bool = false
    ) async throws -> BridgeResponse {
        try await importSource(
            locator: locator, selectedSkills: selectedSkills, enabledTargets: enabledTargets,
            skillSelectionMode: skillSelectionMode, scope: scope,
            acknowledgeSecurityWarnings: acknowledgeSecurityWarnings, localMode: nil
        )
    }

    func importSource(
        locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode = .selected, scope: ProjectScopeSelection = .global,
        acknowledgeSecurityWarnings: Bool = false, localMode: String?
    ) async throws -> BridgeResponse {
        let prepared = try await prepareImportSource(locator: locator, localMode: localMode)
        guard
            let payload = prepared.data?.value as? [String: Any],
            payload["status"] as? String == "ready",
            let preparationId = payload["preparationId"] as? String,
            !preparationId.isEmpty
        else {
            throw BridgeClientError.commandFailed("Import preparation did not produce a committable source.")
        }
        return try await commitImportSource(
            preparationId: preparationId,
            selectedSkills: selectedSkills,
            enabledTargets: enabledTargets,
            skillSelectionMode: skillSelectionMode,
            scope: scope,
            acknowledgeSecurityWarnings: acknowledgeSecurityWarnings, localMode: localMode
        )
    }

    private func sendCommitImportSourceDraft(
        localMode: String?,
        preparationId: String,
        selectedSkills: [ImportSkillSelection],
        enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode,
        scope: ProjectScopeSelection,
        acknowledgeSecurityWarnings: Bool
    ) async throws -> BridgeResponse {
        var payload: [String: AnyCodable] = [
            "preparationId": AnyCodable(preparationId),
            "draft": AnyCodable([
                "skillSelectionMode": skillSelectionMode.rawValue,
                "selectedSkills": selectedSkills.map(\.bridgePayload),
                "enabledTargets": enabledTargets,
            ]),
            "scope": AnyCodable(scope.bridgePayload),
        ]
        if let localMode { payload["localMode"] = AnyCodable(localMode) }
        if acknowledgeSecurityWarnings {
            payload["acknowledgeSecurityWarnings"] = AnyCodable(true)
        }
        return try await send(
            command: .commitImportSource,
            payload: payload
        )
    }

    func createCollection(displayName: String, skills: [CollectionSkillRef], enabledTargets: [String]) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            let skillPayloads: [[String: Any]] = skills.map { skill in
                [
                    "sourceId": skill.sourceId,
                    "leafId": skill.leafId,
                ]
            }
            return try await self.send(
                command: .createCollection,
                payload: [
                    "displayName": AnyCodable(displayName),
                    "skills": AnyCodable(skillPayloads),
                    "enabledTargets": AnyCodable(enabledTargets),
                ]
            )
        }
    }

    func mergeGroups(displayName: String, sourceIds: [String], enabledTargets: [String]) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(
                command: .mergeGroups,
                payload: [
                    "displayName": AnyCodable(displayName),
                    "sourceIds": AnyCodable(sourceIds),
                    "enabledTargets": AnyCodable(enabledTargets),
                ]
            )
        }
    }

    func restoreCollectionSources(collectionId: String) async throws -> BridgeResponse {
        try await restoreCollectionSources(collectionId: collectionId, force: false)
    }

    func restoreCollectionSources(collectionId: String, force: Bool) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload = ["collectionId": AnyCodable(collectionId)]
            if force { payload["force"] = AnyCodable(true) }
            return try await self.send(command: .restoreCollectionSources, payload: payload)
        }
    }

    func virtualGroupCatalog() async throws -> BridgeResponse {
        try await send(command: .virtualGroupCatalog)
    }

    func upsertVirtualGroup(_ input: VirtualGroupUpsertInput) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .upsertVirtualGroup, payload: input.bridgePayload)
        }
    }

    func assignToVirtualGroup(
        groupId: String,
        sourceId: String? = nil,
        leafId: String? = nil,
        relativePath: String? = nil,
        wholeSourceIds: [String]? = nil,
        leafRefs: [VirtualGroupLeafRefPayload]? = nil,
        explicitOriginLeafRefs: [VirtualGroupLeafRefPayload]? = nil,
        includeExceptions: Bool? = nil
    ) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = ["groupId": AnyCodable(groupId)]
            if let sourceId, !sourceId.isEmpty { payload["sourceId"] = AnyCodable(sourceId) }
            if let leafId, !leafId.isEmpty { payload["leafId"] = AnyCodable(leafId) }
            if let relativePath, !relativePath.isEmpty { payload["relativePath"] = AnyCodable(relativePath) }
            if let wholeSourceIds { payload["wholeSourceIds"] = AnyCodable(wholeSourceIds) }
            if let leafRefs { payload["leafRefs"] = AnyCodable(leafRefs.map(\.bridgePayload)) }
            if let explicitOriginLeafRefs {
                payload["explicitOriginLeafRefs"] = AnyCodable(explicitOriginLeafRefs.map(\.bridgePayload))
            }
            if let includeExceptions { payload["includeExceptions"] = AnyCodable(includeExceptions) }
            return try await self.send(command: .assignToVirtualGroup, payload: payload)
        }
    }

    func dissolveVirtualGroup(groupId: String) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .dissolveVirtualGroup, payload: ["groupId": AnyCodable(groupId)])
        }
    }

    func previewLegacyCollectionUpgrade(collectionId: String) async throws -> BridgeResponse {
        try await send(command: .previewLegacyCollectionUpgrade, payload: ["collectionId": AnyCodable(collectionId)])
    }

    func upgradeLegacyCollection(collectionId: String) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .upgradeLegacyCollection, payload: ["collectionId": AnyCodable(collectionId)])
        }
    }

    func renameSource(sourceId: String, displayName: String) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(
                command: .renameSource,
                payload: [
                    "sourceId": AnyCodable(sourceId),
                    "displayName": AnyCodable(displayName),
                ]
            )
        }
    }

    func getAgentEffectiveView(agentId: String, scope: ProjectScopeSelection, sourceIds: [String]? = nil) async throws -> BridgeResponse {
        var payload: [String: AnyCodable] = [
            "agentId": AnyCodable(agentId),
            "scope": AnyCodable(scope.bridgePayload),
        ]
        if let sourceIds { payload["sourceIds"] = AnyCodable(sourceIds) }
        return try await send(command: .agentEffectiveView, payload: payload)
    }

    func copyAgentConfiguration(
        fromAgentId: String,
        toAgentId: String,
        scope: ProjectScopeSelection,
        sourceIds: [String]? = nil,
        conflictPolicy: String = "only-fill-empty"
    ) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = [
                "fromAgentId": AnyCodable(fromAgentId),
                "toAgentId": AnyCodable(toAgentId),
                "scope": AnyCodable(scope.bridgePayload),
                "conflictPolicy": AnyCodable(conflictPolicy),
            ]
            if let sourceIds { payload["sourceIds"] = AnyCodable(sourceIds) }
            return try await self.send(command: .copyAgentConfiguration, payload: payload)
        }
    }

    func bulkSourceOperation(
        operation: String,
        sourceIds: [String],
        targetIds: [String]? = nil,
        tagIds: [String]? = nil,
        scope: ProjectScopeSelection? = nil
    ) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = [
                "operation": AnyCodable(operation),
                "sourceIds": AnyCodable(sourceIds),
            ]
            if let targetIds { payload["targetIds"] = AnyCodable(targetIds) }
            if let tagIds { payload["tagIds"] = AnyCodable(tagIds) }
            if let scope { payload["scope"] = AnyCodable(scope.bridgePayload) }
            return try await self.send(command: .bulkSourceOperation, payload: payload)
        }
    }

    func saveSettings(customTargets: [[String: String]], agentDisplayOrder: [String]) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(
                command: .saveSettings,
                payload: [
                    "customTargets": AnyCodable(customTargets),
                    "agentDisplayOrder": AnyCodable(agentDisplayOrder),
                ]
            )
        }
    }

    func saveSettings(customTargets: [[String: String]], agentDisplayOrder: [String], skillRouter: [String: AnyCodable]?) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = [
                "customTargets": AnyCodable(customTargets),
                "agentDisplayOrder": AnyCodable(agentDisplayOrder),
            ]
            if let skillRouter { payload["skillRouter"] = AnyCodable(skillRouter) }
            return try await self.send(command: .saveSettings, payload: payload)
        }
    }

    func saveSettings(customTargets: [[String: String]], agentDisplayOrder: [String], skillRouter: [String: AnyCodable]?, targetStrategyOverrides: [String: [String: AnyCodable]]?) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = [
                "customTargets": AnyCodable(customTargets),
                "agentDisplayOrder": AnyCodable(agentDisplayOrder),
            ]
            if let skillRouter { payload["skillRouter"] = AnyCodable(skillRouter) }
            if let targetStrategyOverrides { payload["targetStrategyOverrides"] = AnyCodable(targetStrategyOverrides) }
            return try await self.send(command: .saveSettings, payload: payload)
        }
    }

    func saveSkillDocument(
        sourceId: String,
        leafId: String,
        relativePath: String,
        openedContentHash: String,
        content: String
    ) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .saveSkillDocument, payload: [
                "sourceId": AnyCodable(sourceId),
                "leafId": AnyCodable(leafId),
                "relativePath": AnyCodable(relativePath),
                "openedContentHash": AnyCodable(openedContentHash),
                "content": AnyCodable(content),
            ])
        }
    }

    func saveSkillUpdateAutomation(enabled: Bool, mode: String, intervalMinutes: Int, updateRemovedSkills: Bool, updateChangedHere: Bool) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(
                command: .saveSettings,
                payload: [
                    "skillUpdateAutomation": AnyCodable([
                        "enabled": enabled,
                        "mode": mode,
                        "intervalMinutes": intervalMinutes,
                        "updateRemovedSkills": updateRemovedSkills,
                        "updateChangedHere": updateChangedHere,
                    ])
                ]
            )
        }
    }

    func togglePinnedSource(sourceId: String) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .togglePin, payload: ["sourceId": AnyCodable(sourceId)])
        }
    }

    func doctor() async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            return try await self.send(command: .doctor)
        }
    }

    func updateAll() async throws -> BridgeResponse {
        try await updateSources(nil)
    }

    func checkUpdates(sourceIds: [String]?, projectIds: [String]? = nil, forceScan: Bool = false) async throws -> BridgeResponse {
        var payload: [String: AnyCodable] = ["forceScan": AnyCodable(forceScan)]
        if let sourceIds { payload["sourceIds"] = AnyCodable(sourceIds) }
        if let projectIds { payload["projectIds"] = AnyCodable(projectIds) }
        return try await send(command: .checkUpdates, payload: payload)
    }

    func updateSources(_ sourceIds: [String]?, onProgress: UpdateProgressHandler? = nil) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable]
            if let sourceIds {
                payload = ["sourceIds": AnyCodable(sourceIds)]
            } else {
                payload = ["sourceIds": AnyCodable([String]())]
            }
            if onProgress != nil { payload["reportProgress"] = AnyCodable(true) }
            return try await self.send(command: .update, payload: payload, onProgress: onProgress)
        }
    }

    func uninstall(sourceIds: [String], disposition: SourceRemovalDisposition? = nil) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = ["sourceIds": AnyCodable(sourceIds)]
            if let disposition {
                payload["disposition"] = AnyCodable(disposition.rawValue)
            }
            return try await self.send(command: .uninstall, payload: payload)
        }
    }

    func upsertProject(projectId: String? = nil, projectPath: String, title: String? = nil) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = [
                "projectPath": AnyCodable(projectPath),
            ]
            if let projectId, !projectId.isEmpty {
                payload["projectId"] = AnyCodable(projectId)
            }
            if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                payload["title"] = AnyCodable(title.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return try await self.send(command: .upsertProject, payload: payload)
        }
    }

    func forgetProject(projectId: String) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(
                command: .forgetProject,
                payload: ["projectId": AnyCodable(projectId)]
            )
        }
    }

    func selectProjectScope(_ scope: ProjectScopeSelection) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(
                command: .selectProjectScope,
                payload: ["scope": AnyCodable(scope.bridgePayload)]
            )
        }
    }

    func projectScopeStatus(projectId: String) async throws -> BridgeResponse {
        try await self.send(command: .projectScopeStatus, payload: ["projectId": AnyCodable(projectId)])
    }

    func inspectRouter(target: String? = nil) async throws -> BridgeResponse {
        var payload: [String: AnyCodable] = [:]
        if let target {
            payload["target"] = AnyCodable(target)
        }
        return try await self.send(command: .inspectRouter, payload: payload.isEmpty ? nil : payload)
    }

    func syncProjectScope(projectId: String, mode: String = "apply", includeWorktrees: Bool = false) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            try await self.send(command: .syncProjectScope, payload: [
                "projectId": AnyCodable(projectId),
                "mode": AnyCodable(mode),
                "includeWorktrees": AnyCodable(includeWorktrees),
            ])
        }
    }

    func setProjectSkillOverride(projectId: String, entries: [[String: String]], expectedPolicyUpdatedAt: String? = nil) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var payload: [String: AnyCodable] = [
                "projectId": AnyCodable(projectId),
                "target": AnyCodable("claude-code"),
                "entries": AnyCodable(entries),
            ]
            if let expectedPolicyUpdatedAt { payload["expectedPolicyUpdatedAt"] = AnyCodable(expectedPolicyUpdatedAt) }
            return try await self.send(command: .setProjectSkillOverride, payload: payload)
        }
    }

    func apply(sourceId: String, scope: ProjectScopeSelection = .global, selectedLeafIds: [String], enabledTargets: [String], expectedUpdatedAt: String? = nil) async throws -> BridgeResponse {
        try await apply(
            sourceId: sourceId,
            scope: scope,
            selectedLeafIds: selectedLeafIds,
            enabledTargets: enabledTargets,
            enabledTargetsByLeafId: nil,
            expectedUpdatedAt: expectedUpdatedAt
        )
    }

    func apply(sourceId: String, scope: ProjectScopeSelection = .global, selectedLeafIds: [String], enabledTargets: [String], enabledTargetsByLeafId: [String: [String]]?, expectedUpdatedAt: String? = nil) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var draftPayload: [String: Any] = [
                "selectedLeafIds": selectedLeafIds,
                "enabledTargets": enabledTargets,
            ]
            if let enabledTargetsByLeafId {
                draftPayload["enabledTargetsByLeafId"] = enabledTargetsByLeafId
            }
            if let expectedUpdatedAt {
                draftPayload["expectedUpdatedAt"] = expectedUpdatedAt
            }
            return try await self.send(
                command: .apply,
                payload: [
                    "sourceId": AnyCodable(sourceId),
                    "scope": AnyCodable(scope.bridgePayload),
                    "draft": AnyCodable(draftPayload),
                    "syncProjectScope": AnyCodable(scope != .global),
                ]
            )
        }
    }

    func apply(sourceId: String, scope: ProjectScopeSelection = .global, selectedLeafIds: [String], enabledTargets: [String], directLeafIdsByTarget: [String: [String]]?, expectedUpdatedAt: String? = nil) async throws -> BridgeResponse {
        try await mutationCoordinator.runMutation {
            var draftPayload: [String: Any] = [
                "selectedLeafIds": selectedLeafIds,
                "enabledTargets": enabledTargets,
            ]
            if let directLeafIdsByTarget { draftPayload["directLeafIdsByTarget"] = directLeafIdsByTarget }
            if let expectedUpdatedAt { draftPayload["expectedUpdatedAt"] = expectedUpdatedAt }
            return try await self.send(
                command: .apply,
                payload: [
                    "sourceId": AnyCodable(sourceId),
                    "scope": AnyCodable(scope.bridgePayload),
                    "draft": AnyCodable(draftPayload),
                    "syncProjectScope": AnyCodable(scope != .global),
                ]
            )
        }
    }

    private func send(
        command: BridgeCommand, payload: [String: AnyCodable]? = nil,
        onProgress: UpdateProgressHandler? = nil
    ) async throws -> BridgeResponse {
        if activeHelper.shouldCancelBeforeLaunch(command) {
            throw BridgeClientError.commandFailed("Protected operation cancelled because Skill Flow is terminating.")
        }
        let env = ProcessInfo.processInfo.environment
        let cacheKey = EnvironmentResolutionCache.Key(
            helperOverride: env["SKILL_FLOW_DESKTOP_HELPER_OVERRIDE"],
            nodeOverride: env["SKILL_FLOW_DESKTOP_NODE_OVERRIDE"],
            currentDirectoryPath: FileManager.default.currentDirectoryPath
        )
        let helperURL: URL
        let nodeExecutable: String
        let bundledNodeBinDirectory: String?
        if let cached = environmentCache.lookup(for: cacheKey),
           cached.isNodeAvailable,
           FileManager.default.fileExists(atPath: cached.helperURL.path) {
            helperURL = cached.helperURL
            nodeExecutable = cached.nodeExecutable
            bundledNodeBinDirectory = cached.bundledNodeBinDirectory
            try validateLocatorDependencies(payload: payload, bundledNodeBinDirectory: bundledNodeBinDirectory)
        } else {
            helperURL = try resolveHelperURL()
            nodeExecutable = Self.resolveNodeExecutable()
            bundledNodeBinDirectory = Self.resolveBundledNodeBinDirectory()
            try validateEnvironment(
                command: command,
                payload: payload,
                nodeExecutable: nodeExecutable,
                bundledNodeBinDirectory: bundledNodeBinDirectory
            )
            environmentCache.store(
                EnvironmentResolutionCache.Resolved(
                    helperURL: helperURL,
                    nodeExecutable: nodeExecutable,
                    bundledNodeBinDirectory: bundledNodeBinDirectory,
                    isNodeAvailable: true
                ),
                for: cacheKey
            )
        }
        let request = BridgeRequest(command: command, payload: payload)
        let requestData = try JSONEncoder().encode(request)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        let helperArguments = nodeExecutable == "node"
            ? ["/usr/bin/env", "node", helperURL.path, "bridge", "--json"]
            : [nodeExecutable, helperURL.path, "bridge", "--json"]
        process.arguments = ["-c", Self.processGroupLauncherScript, "skill-flow-helper"] + helperArguments
        var environment = Self.bridgeEnvironment(bundledNodeBinDirectory: bundledNodeBinDirectory)
        environment["SKILL_FLOW_HELPER_TIMEOUT_GRACE_SECONDS"] = String(
            Double(commandTimeoutGraceMilliseconds) / 1_000
        )
        process.environment = environment

        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        let outputBuffer = ThreadSafeBuffer()
        let errorBuffer = ThreadSafeBuffer()
        let (progressStream, progressContinuation) = AsyncStream<BridgeUpdateProgress>.makeStream()
        let progressReader = onProgress.map { _ in
            UpdateProgressReader(requestId: request.requestId, continuation: progressContinuation)
        }
        let progressConsumer = Task {
            for await event in progressStream { await onProgress?(event) }
        }
        defer { progressContinuation.finish() }
        let exitWaitState = ProcessExitWaitState()
        process.terminationHandler = { _ in
            exitWaitState.resolve(.exited)
        }

        outputPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            outputBuffer.append(chunk)
        }
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            errorBuffer.append(chunk)
            progressReader?.append(chunk)
        }

        try activeHelper.run(process, command: command)
        defer { activeHelper.clear(ifMatching: process) }
        try? inputPipe.fileHandleForWriting.write(contentsOf: requestData)
        try? inputPipe.fileHandleForWriting.close()

        let activeTimeoutMilliseconds = timeoutMilliseconds(for: command, payload: payload)
        let didExit = await waitForProcessExit(
            process,
            state: exitWaitState,
            timeoutMilliseconds: activeTimeoutMilliseconds
        )

        if !didExit {
            outputPipe.fileHandleForReading.readabilityHandler = nil
            errorPipe.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            if process.isRunning {
                await terminateTimedOutProcess(process)
            }
            progressContinuation.finish()
            await progressConsumer.value
            throw BridgeClientError.timeout(activeTimeoutMilliseconds)
        }

        outputPipe.fileHandleForReading.readabilityHandler = nil
        errorPipe.fileHandleForReading.readabilityHandler = nil

        // Drain any remaining buffered bytes after process exit.
        let outputTail = outputPipe.fileHandleForReading.readDataToEndOfFile()
        if !outputTail.isEmpty {
            outputBuffer.append(outputTail)
        }
        let errorTail = errorPipe.fileHandleForReading.readDataToEndOfFile()
        if !errorTail.isEmpty {
            errorBuffer.append(errorTail)
            progressReader?.append(errorTail)
        }

        progressContinuation.finish()
        await progressConsumer.value

        let outputData = outputBuffer.snapshot()
        let errorData = errorBuffer.snapshot()

        guard !outputData.isEmpty else {
            if !errorData.isEmpty {
                let stderrMessage = String(decoding: errorData, as: UTF8.self)
                    .split(separator: "\n", omittingEmptySubsequences: false)
                    .filter { onProgress == nil || !$0.hasPrefix("SKILL_FLOW_UPDATE_PROGRESS ") }
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !stderrMessage.isEmpty {
                    if let dependencyError = Self.dependencyError(for: stderrMessage) {
                        throw dependencyError
                    }
                    throw BridgeClientError.commandFailed(stderrMessage)
                }
            }
            throw BridgeClientError.emptyResponse
        }

        let response = try BridgeResponse.decodeFast(from: outputData)
        if response.ok {
            return response
        }

        let message: String
        if !response.errors.isEmpty {
            message = response.errors.map(\.message).joined(separator: "\n")
        } else if !errorData.isEmpty {
            message = String(decoding: errorData, as: UTF8.self)
        } else {
            let rawValue = UserDefaults.standard.string(forKey: DesktopLanguage.storageKey) ?? DesktopLanguage.system.rawValue
            let locale = DesktopLanguage(storageValue: rawValue).locale
            message = L10n.string("bridge.error.command_failed_default", locale: locale)
        }
        if let dependencyError = Self.dependencyError(for: message) {
            throw dependencyError
        }
        throw BridgeClientError.commandFailed(message, response: response)
    }

    private func timeoutMilliseconds(
        for command: BridgeCommand,
        payload: [String: AnyCodable]?
    ) -> UInt64 {
        if command == .update {
            guard
                let sourceIds = payload?["sourceIds"]?.value as? [String],
                !sourceIds.isEmpty
            else {
                return updateCommandMaximumTimeoutMilliseconds
            }
            let sourceCount = UInt64(Set(sourceIds).count)
            let (scaledTimeout, overflow) = updateSourceTimeoutMilliseconds
                .multipliedReportingOverflow(by: sourceCount)
            return min(
                overflow ? updateCommandMaximumTimeoutMilliseconds : scaledTimeout,
                updateCommandMaximumTimeoutMilliseconds
            )
        }
        return command.usesExtendedNetworkTimeout
            ? importCommandTimeoutMilliseconds
            : commandTimeoutMilliseconds
    }

    private func waitForProcessExit(
        _ process: Process,
        state: ProcessExitWaitState,
        timeoutMilliseconds: UInt64
    ) async -> Bool {
        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: Self.nanoseconds(fromMilliseconds: timeoutMilliseconds))
            state.resolve(.timedOut)
        }

        let outcome = await withCheckedContinuation { continuation in
            state.setContinuation(continuation)
        }
        timeoutTask.cancel()
        process.terminationHandler = nil

        return outcome == .exited
    }

    private func terminateTimedOutProcess(_ process: Process) async {
        guard process.isRunning else { return }
        process.terminate()
        if await waitUntilStopped(process, timeoutMilliseconds: commandTimeoutGraceMilliseconds) { return }
        guard process.isRunning else { return }
        kill(process.processIdentifier, SIGUSR2)
        _ = await waitUntilStopped(process, timeoutMilliseconds: commandTimeoutGraceMilliseconds)
    }

    /// Cancels the helper serving the currently running protected desktop
    /// operation. The shell wrapper owns a dedicated helper process group: TERM
    /// is forwarded cooperatively, then USR1 makes the wrapper SIGKILL that
    /// entire group after the quit grace period.
    func cancelActiveHelperForTermination() async -> Bool {
        activeHelper.requestTerminationCancellation()
        return await terminateProcessGroups(
            activeHelper.cancellableProcesses(),
            graceMilliseconds: quitCancellationGraceMilliseconds
        )
    }

    var hasActiveCancellableHelper: Bool {
        activeHelper.hasCancellableHelpers()
    }

    func enterRecoveryRequiredState() {
        activeHelper.markRecoveryRequired()
    }

    func resumeProtectedOperationsAfterRecovery() {
        activeHelper.clearTerminationCancellation()
    }

    private func terminateProcessGroups(_ processes: [Process], graceMilliseconds: UInt64) async -> Bool {
        let running = processes.filter(\.isRunning)
        guard !running.isEmpty else { return true }
        for process in running {
            kill(process.processIdentifier, SIGINT)
        }
        if await waitUntilAllStopped(running, timeoutMilliseconds: graceMilliseconds) { return true }
        for process in running where process.isRunning {
            kill(process.processIdentifier, SIGUSR1)
        }
        return await waitUntilAllStopped(running, timeoutMilliseconds: commandTimeoutGraceMilliseconds)
    }

    private func waitUntilStopped(_ process: Process, timeoutMilliseconds: UInt64) async -> Bool {
        await waitUntilAllStopped([process], timeoutMilliseconds: timeoutMilliseconds)
    }

    private func waitUntilAllStopped(_ processes: [Process], timeoutMilliseconds: UInt64) async -> Bool {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutMilliseconds) / 1_000)
        while processes.contains(where: \.isRunning), Date() < deadline {
            try? await Task.sleep(nanoseconds: min(Self.nanoseconds(fromMilliseconds: 10), Self.nanoseconds(fromMilliseconds: timeoutMilliseconds)))
        }
        return !processes.contains(where: \.isRunning)
    }

    private static let processGroupLauncherScript = #"""
    set -m
    "$@" <&0 &
    child=$!
    terminate_child_after_timeout_grace() {
      kill -TERM "$child" 2>/dev/null
      (
        sleep "${SKILL_FLOW_HELPER_TIMEOUT_GRACE_SECONDS:-1}"
        kill -KILL "$child" 2>/dev/null
      ) &
    }
    trap 'terminate_child_after_timeout_grace' TERM
    wait_for_group() {
      while kill -0 -$child 2>/dev/null; do
        sleep 0.05
      done
    }
    trap 'kill -TERM -$child 2>/dev/null; wait "$child"; wait_for_group' INT
    trap 'kill -KILL "$child" 2>/dev/null; exit 137' USR2
    trap 'kill -KILL -$child 2>/dev/null; exit 137' USR1
    wait "$child"
    status=$?
    trap - TERM USR1
    exit "$status"
    """#

    private static func nanoseconds(fromMilliseconds milliseconds: UInt64) -> UInt64 {
        let (nanoseconds, overflow) = milliseconds.multipliedReportingOverflow(by: 1_000_000)
        return overflow ? UInt64.max : nanoseconds
    }

    private func resolveHelperURL() throws -> URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["SKILL_FLOW_DESKTOP_HELPER_OVERRIDE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        #endif

        if let bundledHelperURL = existingURL(at: Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/helper/dist/desktop-bridge.js")) {
            return bundledHelperURL
        }

        if let resourcePath = Bundle.main.path(forResource: "desktop-bridge", ofType: "js", inDirectory: "helper/dist"),
           let bundledHelperURL = existingURL(at: URL(fileURLWithPath: resourcePath)) {
            return bundledHelperURL
        }

        if let bundledHelperURL = existingURL(at: Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/helper/dist/cli.js")) {
            return bundledHelperURL
        }

        if let resourcePath = Bundle.main.path(forResource: "cli", ofType: "js", inDirectory: "helper/dist"),
           let bundledHelperURL = existingURL(at: URL(fileURLWithPath: resourcePath)) {
            return bundledHelperURL
        }

        let fallbackCandidates = [
            Bundle.main.bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appending(path: "apps/cli/dist/desktop-bridge.js"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appending(path: "apps/cli/dist/desktop-bridge.js"),
            Bundle.main.bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appending(path: "apps/cli/dist/cli.js"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appending(path: "apps/cli/dist/cli.js"),
        ]

        for candidate in fallbackCandidates {
            if let existing = existingURL(at: candidate) {
                return existing
            }
        }

        throw BridgeClientError.helperMissing
    }

    private func existingURL(at url: URL) -> URL? {
        FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func resolveNodeExecutable(
        bundleURL: URL = Bundle.main.bundleURL,
        architecture: String = BridgeClient.currentNodeArchitecture,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String {
        #if DEBUG
        if let override = environment["SKILL_FLOW_DESKTOP_NODE_OVERRIDE"],
           !override.isEmpty {
            return override
        }
        #endif

        let bundledNodePath = bundleURL
            .appendingPathComponent("Contents/Resources/node/\(architecture)/bin/node")
            .path
        if isExecutable(bundledNodePath) {
            return bundledNodePath
        }

        let commonNodePaths = [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "/usr/bin/node",
        ]

        for path in commonNodePaths where isExecutable(path) {
            return path
        }

        return "node"
    }

    static func resolveBundledNodeBinDirectory(
        bundleURL: URL = Bundle.main.bundleURL,
        architecture: String = BridgeClient.currentNodeArchitecture,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        #if DEBUG
        if let override = environment["SKILL_FLOW_DESKTOP_NODE_OVERRIDE"],
           !override.isEmpty {
            return nil
        }
        #endif

        let bundledNodeBinDirectory = bundleURL
            .appendingPathComponent("Contents/Resources/node/\(architecture)/bin")
            .path
        let bundledNodePath = "\(bundledNodeBinDirectory)/node"

        guard isExecutable(bundledNodePath) else {
            return nil
        }

        return bundledNodeBinDirectory
    }

    static func bridgeEnvironment(
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        bundledNodeBinDirectory: String? = BridgeClient.resolveBundledNodeBinDirectory(),
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> [String: String] {
        var environment = baseEnvironment
        environment.removeValue(forKey: "SKILL_FLOW_BUNDLED_NPX")
        environment["SKILL_FLOW_CALLER"] = "desktop-bridge"

        guard let bundledNodeBinDirectory else {
            return environment
        }

        if let path = environment["PATH"], !path.isEmpty {
            environment["PATH"] = "\(bundledNodeBinDirectory):\(path)"
        } else {
            environment["PATH"] = bundledNodeBinDirectory
        }

        let bundledNpx = "\(bundledNodeBinDirectory)/npx"
        if isExecutable(bundledNpx) {
            environment["SKILL_FLOW_BUNDLED_NPX"] = bundledNpx
        }

        return environment
    }

    private static var currentNodeArchitecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }

    private func validateEnvironment(
        command: BridgeCommand,
        payload: [String: AnyCodable]?,
        nodeExecutable: String,
        bundledNodeBinDirectory: String?
    ) throws {
        guard isNodeAvailable(nodeExecutable) else {
            throw BridgeClientError.missingDependency(.node)
        }

        try validateLocatorDependencies(payload: payload, bundledNodeBinDirectory: bundledNodeBinDirectory)
    }

    private func validateLocatorDependencies(
        payload: [String: AnyCodable]?,
        bundledNodeBinDirectory: String?
    ) throws {
        guard let locator = locator(from: payload) else {
            return
        }

        if locator.hasPrefix("clawhub:"), bundledNpxPath(in: bundledNodeBinDirectory) == nil, !isCommandAvailable("npx") {
            throw BridgeClientError.missingDependency(.npx)
        }

        if requiresGit(locator: locator), !isCommandAvailable("git") {
            throw BridgeClientError.missingDependency(.git)
        }
    }

    private func locator(from payload: [String: AnyCodable]?) -> String? {
        payload?["locator"]?.value as? String
    }

    private func requiresGit(locator: String) -> Bool {
        let trimmed = locator.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("clawhub:") {
            return false
        }

        let lowercased = trimmed.lowercased()
        if lowercased.contains("github.com") || isGitHubShorthand(trimmed) {
            return false
        }

        return
            lowercased.hasPrefix("git@") ||
            lowercased.hasPrefix("http://") ||
            lowercased.hasPrefix("https://")
    }

    private func isGitHubShorthand(_ locator: String) -> Bool {
        let parts = locator.split(separator: "/")
        return parts.count == 2 && !locator.contains("://") && !locator.contains(":")
    }

    private func isNodeAvailable(_ nodeExecutable: String) -> Bool {
        if nodeExecutable == "node" {
            return isCommandAvailable("node")
        }
        return FileManager.default.isExecutableFile(atPath: nodeExecutable)
    }

    private func bundledNpxPath(in bundledNodeBinDirectory: String?) -> String? {
        guard let bundledNodeBinDirectory else {
            return nil
        }

        let bundledNpx = "\(bundledNodeBinDirectory)/npx"
        guard FileManager.default.isExecutableFile(atPath: bundledNpx) else {
            return nil
        }

        return bundledNpx
    }

    private func isCommandAvailable(_ command: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command, "--version"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    static func dependencyError(for message: String) -> BridgeClientError? {
        let lowercased = message.lowercased()

        if lowercased.contains("spawn npx enoent") || lowercased.contains("npx: command not found") {
            return .missingDependency(.npx)
        }

        if lowercased.contains("spawn git enoent") || lowercased.contains("git: command not found") {
            return .missingDependency(.git)
        }

        if lowercased.contains("spawn node enoent") || lowercased.contains("node: command not found") {
            return .missingDependency(.node)
        }

        return nil
    }
}

extension BridgeClient: DesktopQueryTransporting, DesktopCommandTransporting, DesktopCacheManaging {}
