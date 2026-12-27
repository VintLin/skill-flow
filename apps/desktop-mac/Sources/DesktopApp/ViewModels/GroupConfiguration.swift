import Foundation
import Observation

@MainActor
@Observable
final class GroupConfiguration {
    enum Phase: Equatable {
        case idle
        case saving
        case pending
        case saved
        case failed
        case conflicted
        case readOnly
    }

    struct Configuration: Equatable {
        var selectedLeafIds: [String]
        var enabledTargets: [String]
        var enabledTargetsByLeafId: [String: [String]]?
        var expectedUpdatedAt: String?

        init(
            selectedLeafIds: [String],
            enabledTargets: [String],
            enabledTargetsByLeafId: [String: [String]]? = nil,
            expectedUpdatedAt: String? = nil
        ) {
            self.selectedLeafIds = selectedLeafIds
            self.enabledTargets = enabledTargets
            self.enabledTargetsByLeafId = enabledTargetsByLeafId
            self.expectedUpdatedAt = expectedUpdatedAt
        }

        func effectiveTargets(for leafId: String) -> [String] {
            enabledTargetsByLeafId?[leafId] ?? enabledTargets
        }

        func targetSelectionState(for targetId: String, leafIds: [String]) -> TargetSelectionTriState {
            guard !leafIds.isEmpty else {
                return enabledTargets.contains(targetId) ? .all : .none
            }
            guard let overrides = enabledTargetsByLeafId, !overrides.isEmpty else {
                return enabledTargets.contains(targetId) ? .all : .none
            }
            var enabledCount = 0
            for leafId in leafIds {
                let targets = overrides[leafId] ?? enabledTargets
                if targets.contains(targetId) {
                    enabledCount += 1
                }
            }
            if enabledCount == 0 { return .none }
            if enabledCount == leafIds.count { return .all }
            return .partial
        }
    }

    struct Leaf: Equatable {
        let id: String
        let linkName: String

        init(id: String, linkName: String) {
            self.id = id
            self.linkName = linkName
        }
    }

    struct SourceSnapshot: Equatable {
        let sourceId: String
        let ownership: String
        let selectionMode: String?
        let leafs: [Leaf]
        let selectedLeafIds: [String]
        let enabledTargets: [String]
        let targetLeafIdsByTarget: [String: [String]]
        let enabledTargetsByLeafId: [String: [String]]?

        init(
            sourceId: String,
            ownership: String,
            selectionMode: String? = nil,
            leafs: [Leaf],
            selectedLeafIds: [String],
            enabledTargets: [String],
            targetLeafIdsByTarget: [String: [String]],
            enabledTargetsByLeafId: [String: [String]]? = nil
        ) {
            self.sourceId = sourceId
            self.ownership = ownership
            self.selectionMode = selectionMode
            self.leafs = leafs
            self.selectedLeafIds = selectedLeafIds
            self.enabledTargets = enabledTargets
            self.targetLeafIdsByTarget = targetLeafIdsByTarget
            self.enabledTargetsByLeafId = enabledTargetsByLeafId
        }
    }

    struct State {
        let configuration: Configuration
        let phase: Phase
        let detail: String?
        let failureResponse: BridgeResponse?
    }

    enum EditIntent: Equatable {
        case setSkill(identifier: String, enabled: Bool)
        case setTarget(identifier: String, enabled: Bool)
        case replace(Configuration)
    }

    private struct Key: Hashable {
        let sourceId: String
        let scope: ProjectScopeSelection
    }

    @Observable
    fileprivate final class Entry {
        @ObservationIgnored var onMutate: (() -> Void)?
        var snapshot: SourceSnapshot
        var saved: Configuration
        var desired: Configuration {
            didSet { if desired != oldValue { onMutate?() } }
        }
        var phase: Phase {
            didSet { if phase != oldValue { onMutate?() } }
        }
        var detail: String? {
            didSet { if detail != oldValue { onMutate?() } }
        }
        var failureResponse: BridgeResponse?
        var inFlightConfiguration: Configuration?
        var task: Task<Void, Never>?

        init(snapshot: SourceSnapshot, configuration: Configuration, phase: Phase, onMutate: (() -> Void)? = nil) {
            self.onMutate = onMutate
            self.snapshot = snapshot
            self.saved = configuration
            self.desired = configuration
            self.phase = phase
            self.failureResponse = nil
            self.inFlightConfiguration = nil
        }
    }

    private struct EnabledCountCacheKey: Hashable {
        let mutationRevision: UInt64
        let scope: ProjectScopeSelection
        let sourceIds: [String]
    }

    private let commandFacade: any DesktopSourceApplying
    private(set) var mutationRevision: UInt64 = 0
    private var snapshotsBySourceId: [String: SourceSnapshot] = [:] {
        didSet { mutationRevision &+= 1 }
    }
    private var entries: [Key: Entry] = [:] {
        didSet { mutationRevision &+= 1 }
    }
    private var persistedConfigurations: [Key: Configuration] = [:] {
        didSet { mutationRevision &+= 1 }
    }
    private var availableTargets: Set<String>?
    @ObservationIgnored private var enabledGroupCountCache: [EnabledCountCacheKey: Int] = [:]

    private func makeEntry(snapshot: SourceSnapshot, configuration: Configuration, phase: Phase) -> Entry {
        Entry(snapshot: snapshot, configuration: configuration, phase: phase) { [weak self] in
            self?.mutationRevision &+= 1
        }
    }

    var availableTargetsProvider: (() -> Set<String>?)?
    var onWarnings: (([BridgeIssue]) -> Void)?
    var onResponse: ((BridgeResponse) -> Void)?
    var onFailure: ((Error) -> Void)?
    var onSaved: ((String, ProjectScopeSelection, Configuration) -> Void)?
    var onStateChanged: (() -> Void)?

    init(commandFacade: any DesktopSourceApplying) {
        self.commandFacade = commandFacade
    }

    func applySnapshots(_ snapshots: [SourceSnapshot], availableTargets: Set<String>? = nil) {
        if let availableTargets {
            self.availableTargets = availableTargets
        }
        let nextSnapshots = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.sourceId, $0) })
        snapshotsBySourceId = nextSnapshots
        for (key, entry) in entries where nextSnapshots[key.sourceId] == nil {
            entry.task?.cancel()
        }
        entries = entries.filter { nextSnapshots[$0.key.sourceId] != nil }

        for snapshot in snapshots {
            for key in entries.keys where key.sourceId == snapshot.sourceId {
                guard let entry = entries[key] else { continue }
                entry.snapshot = snapshot
                let hasUncommittedEdits = entry.task != nil
                    || entry.phase == .pending
                    || entry.phase == .failed
                    || entry.phase == .conflicted
                    || entry.desired != entry.saved
                if hasUncommittedEdits {
                    if hasStaleSkillSelection(entry) {
                        entry.phase = .conflicted
                        entry.detail = "The requested Skill or Agent is no longer available."
                    }
                    continue
                }
                if entry.phase == .saved && !hasStaleSkillSelection(entry) {
                    continue
                }
                let configuration = key.scope == .global
                    ? baseline(for: snapshot)
                    : (persistedConfigurations[key] ?? emptyProjectConfiguration())
                if key.scope == .global {
                    persistedConfigurations.removeValue(forKey: key)
                }
                entry.saved = configuration
                entry.desired = configuration
                entry.phase = phase(for: snapshot)
                entry.detail = nil
                entry.failureResponse = nil
            }

            let globalKey = Key(sourceId: snapshot.sourceId, scope: .global)
            if entries[globalKey] == nil {
                let configuration = baseline(for: snapshot)
                entries[globalKey] = makeEntry(
                    snapshot: snapshot,
                    configuration: configuration,
                    phase: phase(for: snapshot)
                )
            }
        }
    }

    func applyPersistedConfigurations(
        global: [String: Configuration],
        projects: [String: [String: Configuration]]
    ) {
        for (sourceId, configuration) in global {
            persistedConfigurations[Key(sourceId: sourceId, scope: .global)] = normalize(configuration)
        }
        for (projectId, sourceConfigurations) in projects {
            for (sourceId, configuration) in sourceConfigurations {
                persistedConfigurations[Key(sourceId: sourceId, scope: .project(projectId))] = normalize(configuration)
            }
        }

        for (key, configuration) in persistedConfigurations {
            guard let snapshot = snapshotsBySourceId[key.sourceId],
                  let entry = entries[key],
                  entry.task == nil,
                  entry.phase != .pending,
                  entry.phase != .failed,
                  entry.phase != .conflicted,
                  entry.phase != .saved else {
                continue
            }
            entry.snapshot = snapshot
            entry.saved = configuration
            entry.desired = configuration
            if hasStaleSkillSelection(entry) {
                entry.phase = .conflicted
                entry.detail = "The requested Skill or Agent is no longer available."
                continue
            }
            entry.phase = phase(for: snapshot)
            entry.detail = nil
            entry.failureResponse = nil
        }
    }

    @discardableResult
    func ensureProjectScopeInitializedIfNeeded(for scope: ProjectScopeSelection) -> Bool {
        guard case .project = scope else { return false }

        var didInitialize = false
        for snapshot in snapshotsBySourceId.values {
            let key = Key(sourceId: snapshot.sourceId, scope: scope)
            guard entries[key] == nil else { continue }
            let configuration = persistedConfigurations[key] ?? emptyProjectConfiguration()
            entries[key] = makeEntry(snapshot: snapshot, configuration: configuration, phase: phase(for: snapshot))
            if persistedConfigurations[key] == nil {
                didInitialize = true
            }
        }
        return didInitialize
    }

    func configuration(for sourceId: String, scope: ProjectScopeSelection) -> Configuration? {
        guard let entry = entry(for: sourceId, scope: scope) else { return nil }
        return entry.desired
    }

    func enabledGroupCount(for scope: ProjectScopeSelection, sourceIds: [String]) -> Int {
        let rev = mutationRevision
        let cacheKey = EnabledCountCacheKey(mutationRevision: rev, scope: scope, sourceIds: sourceIds)
        if let cached = enabledGroupCountCache[cacheKey] {
            return cached
        }
        var count = 0
        for sourceId in sourceIds {
            let key = Key(sourceId: sourceId, scope: scope)
            let configuration: Configuration?
            if let entry = entries[key] {
                configuration = entry.desired
            } else if let persisted = persistedConfigurations[key] {
                configuration = persisted
            } else if scope == .global, let snapshot = snapshotsBySourceId[sourceId] {
                configuration = baseline(for: snapshot)
            } else {
                configuration = nil
            }
            if let configuration,
               !configuration.enabledTargets.isEmpty,
               !configuration.selectedLeafIds.isEmpty {
                count += 1
            }
        }
        if enabledGroupCountCache.count >= 64 {
            enabledGroupCountCache.removeAll(keepingCapacity: true)
        }
        enabledGroupCountCache[cacheKey] = count
        return count
    }

    func state(for sourceId: String, scope: ProjectScopeSelection) -> State? {
        guard let entry = entry(for: sourceId, scope: scope) else { return nil }
        return State(
            configuration: entry.desired,
            phase: entry.phase,
            detail: entry.detail,
            failureResponse: entry.failureResponse
        )
    }

    func edit(
        sourceId: String,
        scope: ProjectScopeSelection,
        intent: EditIntent,
        forceCommit: Bool = false
    ) {
        guard let entry = entry(for: sourceId, scope: scope) else { return }
        guard entry.snapshot.ownership != "external" else {
            entry.phase = .readOnly
            return
        }

        guard let nextConfiguration = resolve(intent, against: entry) else {
            entry.phase = .conflicted
            entry.detail = "The requested Skill or Agent is no longer available."
            return
        }

        let normalized = normalize(nextConfiguration)
        guard forceCommit || normalized != entry.desired else { return }
        entry.desired = normalized
        entry.detail = nil
        entry.failureResponse = nil

        if entry.task != nil {
            entry.phase = .pending
            return
        }

        startSave(for: Key(sourceId: sourceId, scope: scope), entry: entry)
    }

    func retry(sourceId: String, scope: ProjectScopeSelection) {
        guard let entry = entry(for: sourceId, scope: scope), entry.task == nil else { return }
        guard entry.phase == .failed || entry.phase == .conflicted else { return }
        guard !hasStaleSkillSelection(entry) else {
            entry.phase = .conflicted
            entry.detail = "The requested Skill or Agent is no longer available."
            return
        }
        entry.failureResponse = nil
        startSave(for: Key(sourceId: sourceId, scope: scope), entry: entry)
    }

    func reconcileSavedEntries(for scope: ProjectScopeSelection) {
        for (key, entry) in entries where key.scope == scope && entry.task == nil && entry.phase == .saved {
            entry.phase = phase(for: entry.snapshot)
        }
    }

    func waitForSettled(sourceId: String, scope: ProjectScopeSelection) async {
        while let task = entry(for: sourceId, scope: scope)?.task {
            await task.value
        }
    }

    func removeSource(_ sourceId: String) {
        snapshotsBySourceId.removeValue(forKey: sourceId)
        for (key, entry) in entries where key.sourceId == sourceId {
            entry.task?.cancel()
        }
        entries = entries.filter { $0.key.sourceId != sourceId }
        persistedConfigurations = persistedConfigurations.filter { $0.key.sourceId != sourceId }
    }

    func forgetProject(_ projectId: String) {
        entries = entries.filter { key, entry in
            if key.scope == .project(projectId) {
                entry.task?.cancel()
                return false
            }
            return true
        }
        persistedConfigurations = persistedConfigurations.filter { key, _ in
            key.scope != .project(projectId)
        }
    }

    var hasRunningSave: Bool {
        entries.values.contains { $0.task != nil }
    }

    func discardQueuedEditsForTermination() {
        for entry in entries.values {
            guard let inFlightConfiguration = entry.inFlightConfiguration else { continue }
            entry.desired = inFlightConfiguration
            entry.phase = .saving
            entry.detail = nil
            entry.failureResponse = nil
        }
    }

    private func entry(for sourceId: String, scope: ProjectScopeSelection) -> Entry? {
        let key = Key(sourceId: sourceId, scope: scope)
        if let entry = entries[key] { return entry }
        guard let snapshot = snapshotsBySourceId[sourceId] else { return nil }
        let configuration = key.scope == .global
            ? (persistedConfigurations[key] ?? baseline(for: snapshot))
            : (persistedConfigurations[key] ?? emptyProjectConfiguration())
        let entry = makeEntry(snapshot: snapshot, configuration: configuration, phase: phase(for: snapshot))
        entries[key] = entry
        return entry
    }

    private func startSave(for key: Key, entry: Entry) {
        entry.phase = .saving
        let submitted = entry.desired
        entry.inFlightConfiguration = submitted
        entry.task = Task { @MainActor [weak self, weak entry] in
            guard let self, let entry else { return }
            do {
                let response = try await self.commandFacade.apply(
                    sourceId: key.sourceId,
                    scope: key.scope,
                    selectedLeafIds: submitted.selectedLeafIds,
                    enabledTargets: submitted.enabledTargets,
                    enabledTargetsByLeafId: submitted.enabledTargetsByLeafId,
                    expectedUpdatedAt: submitted.expectedUpdatedAt
                )
                self.finishSave(for: key, entry: entry, submitted: submitted, response: response)
            } catch {
                self.finishFailure(for: key, entry: entry, error: error)
            }
        }
        onStateChanged?()
    }

    private func finishSave(
        for key: Key,
        entry: Entry,
        submitted: Configuration,
        response: BridgeResponse
    ) {
        guard entries[key] === entry else { return }
        entry.task = nil
        onStateChanged?()
        let acknowledged = configuration(from: response, fallback: submitted)
        entry.saved = acknowledged
        entry.inFlightConfiguration = nil
        entry.failureResponse = nil
        persistedConfigurations[key] = acknowledged
        let hasPendingUserChanges =
            entry.desired.selectedLeafIds != submitted.selectedLeafIds
            || entry.desired.enabledTargets != submitted.enabledTargets
            || entry.desired.enabledTargetsByLeafId != submitted.enabledTargetsByLeafId
        entry.desired.expectedUpdatedAt = acknowledged.expectedUpdatedAt
        onResponse?(response)
        onWarnings?(response.warnings)

        if entry.phase == .conflicted && (!hasPendingUserChanges || hasStaleSkillSelection(entry)) {
            return
        }

        if hasPendingUserChanges {
            entry.phase = .pending
            startSave(for: key, entry: entry)
            return
        }

        entry.phase = response.warnings.isEmpty ? .saved : .conflicted
        entry.detail = response.warnings.first?.message
        if response.warnings.isEmpty {
            onSaved?(key.sourceId, key.scope, acknowledged)
        }
    }

    private func finishFailure(for key: Key, entry: Entry, error: Error) {
        guard entries[key] === entry else { return }
        entry.task = nil
        onStateChanged?()
        entry.phase = .failed
        entry.inFlightConfiguration = nil
        entry.detail = error.localizedDescription.split(separator: "\n").first.map(String.init) ?? error.localizedDescription
        entry.failureResponse = nil

        if let bridgeError = error as? BridgeClientError,
           case .commandFailed(_, let response) = bridgeError,
           let response {
            entry.failureResponse = response
            onResponse?(response)
            onWarnings?(response.warnings)
        }
        onFailure?(error)
    }

    private func resolve(_ intent: EditIntent, against entry: Entry) -> Configuration? {
        switch intent {
        case .replace(let configuration):
            return Configuration(
                selectedLeafIds: configuration.selectedLeafIds,
                enabledTargets: configuration.enabledTargets,
                enabledTargetsByLeafId: configuration.enabledTargetsByLeafId,
                expectedUpdatedAt: configuration.expectedUpdatedAt ?? entry.desired.expectedUpdatedAt
            )
        case .setSkill(let identifier, let enabled):
            guard let leafId = resolveLeafId(identifier, in: entry.snapshot) else { return nil }
            var selected = Set(entry.desired.selectedLeafIds)
            if enabled {
                selected.insert(leafId)
            } else {
                selected.remove(leafId)
            }
            return Configuration(
                selectedLeafIds: Array(selected),
                enabledTargets: entry.desired.enabledTargets,
                enabledTargetsByLeafId: entry.desired.enabledTargetsByLeafId,
                expectedUpdatedAt: entry.desired.expectedUpdatedAt
            )
        case .setTarget(let identifier, let enabled):
            if enabled {
                if let availableTargetIds = resolvedAvailableTargetIds(for: entry),
                   !availableTargetIds.contains(identifier) {
                    return nil
                }
            } else if !entry.desired.enabledTargets.contains(identifier),
                      let availableTargetIds = resolvedAvailableTargetIds(for: entry),
                      !availableTargetIds.contains(identifier) {
                return nil
            }
            if let existingOverrides = entry.desired.enabledTargetsByLeafId,
               !existingOverrides.isEmpty,
               !entry.snapshot.leafs.isEmpty {
                var perLeaf: [String: [String]] = [:]
                var unionTargets = Set<String>()
                for leaf in entry.snapshot.leafs {
                    var leafTargets = Set(existingOverrides[leaf.id] ?? entry.desired.enabledTargets)
                    if enabled {
                        leafTargets.insert(identifier)
                    } else {
                        leafTargets.remove(identifier)
                    }
                    let sortedLeafTargets = Array(leafTargets).sorted()
                    perLeaf[leaf.id] = sortedLeafTargets
                    unionTargets.formUnion(sortedLeafTargets)
                }
                let sortedUnion = Array(unionTargets).sorted()
                let compacted = perLeaf.filter { $0.value != sortedUnion }
                return Configuration(
                    selectedLeafIds: entry.desired.selectedLeafIds,
                    enabledTargets: sortedUnion,
                    enabledTargetsByLeafId: compacted.isEmpty ? nil : compacted,
                    expectedUpdatedAt: entry.desired.expectedUpdatedAt
                )
            }
            var targets = Set(entry.desired.enabledTargets)
            if enabled {
                targets.insert(identifier)
            } else {
                targets.remove(identifier)
            }
            return Configuration(
                selectedLeafIds: entry.desired.selectedLeafIds,
                enabledTargets: Array(targets),
                enabledTargetsByLeafId: nil,
                expectedUpdatedAt: entry.desired.expectedUpdatedAt
            )
        }
    }

    private func resolvedAvailableTargetIds(for entry: Entry) -> Set<String>? {
        if let provided = availableTargetsProvider?() {
            return provided.union(entry.snapshot.enabledTargets)
        }
        if let availableTargets {
            return availableTargets.union(entry.snapshot.enabledTargets)
        }
        if entry.snapshot.targetLeafIdsByTarget.isEmpty {
            return nil
        }
        return Set(entry.snapshot.targetLeafIdsByTarget.keys).union(entry.snapshot.enabledTargets)
    }

    private func resolveLeafId(_ identifier: String, in snapshot: SourceSnapshot) -> String? {
        snapshot.leafs.first { leaf in
            leaf.id == identifier || leaf.linkName == identifier || leaf.id.hasSuffix(":\(identifier)")
        }?.id
    }

    private func hasStaleSkillSelection(_ entry: Entry) -> Bool {
        let availableLeafIds = Set(entry.snapshot.leafs.map(\.id))
        if entry.desired.selectedLeafIds.contains(where: { !availableLeafIds.contains($0) }) {
            return true
        }
        guard let availableTargetIds = resolvedAvailableTargetIds(for: entry) else {
            return false
        }
        return entry.desired.enabledTargets.contains { !availableTargetIds.contains($0) }
    }

    private func baseline(for snapshot: SourceSnapshot) -> Configuration {
        let selectedLeafIds: [String]
        if snapshot.selectionMode == "all" {
            selectedLeafIds = snapshot.leafs.map(\.id)
        } else if !snapshot.selectedLeafIds.isEmpty {
            selectedLeafIds = snapshot.selectedLeafIds
        } else {
            selectedLeafIds = snapshot.enabledTargets.flatMap { snapshot.targetLeafIdsByTarget[$0] ?? [] }
        }

        return normalize(Configuration(
            selectedLeafIds: selectedLeafIds,
            enabledTargets: snapshot.enabledTargets,
            enabledTargetsByLeafId: snapshot.enabledTargetsByLeafId
        ))
    }

    private func emptyProjectConfiguration() -> Configuration {
        Configuration(selectedLeafIds: [], enabledTargets: [])
    }

    private func phase(for snapshot: SourceSnapshot) -> Phase {
        snapshot.ownership == "external" ? .readOnly : .idle
    }

    private func configuration(from response: BridgeResponse, fallback: Configuration) -> Configuration {
        guard let data = response.data?.value as? [String: Any] else { return fallback }
        let summary = data["summary"] as? [String: Any] ?? data
        let responseDraft = data["draft"] as? [String: Any]
        let responseOverrides: [String: [String]]? = {
            if let map = responseDraft?["enabledTargetsByLeafId"] as? [String: [String]] {
                return map
            }
            if let map = summary["enabledTargetsByLeafId"] as? [String: [String]] {
                return map
            }
            if let bindings = summary["bindings"] as? [String: Any],
               let map = bindings["enabledTargetsByLeafId"] as? [String: [String]] {
                return map
            }
            return fallback.enabledTargetsByLeafId
        }()
        return normalize(Configuration(
            selectedLeafIds: summary["selectedLeafIds"] as? [String]
                ?? responseDraft?["selectedLeafIds"] as? [String]
                ?? fallback.selectedLeafIds,
            enabledTargets: summary["enabledTargets"] as? [String]
                ?? responseDraft?["enabledTargets"] as? [String]
                ?? fallback.enabledTargets,
            enabledTargetsByLeafId: responseOverrides,
            expectedUpdatedAt: summary["expectedUpdatedAt"] as? String
                ?? responseDraft?["expectedUpdatedAt"] as? String
                ?? fallback.expectedUpdatedAt
        ))
    }

    private func normalize(_ configuration: Configuration) -> Configuration {
        let normalizedTargets = Array(Set(configuration.enabledTargets)).sorted()
        let normalizedOverrides: [String: [String]]? = configuration.enabledTargetsByLeafId.flatMap { raw in
            let cleaned = raw.mapValues { Array(Set($0)).sorted() }
            return cleaned.isEmpty ? nil : cleaned
        }
        return Configuration(
            selectedLeafIds: Array(Set(configuration.selectedLeafIds)).sorted(),
            enabledTargets: normalizedTargets,
            enabledTargetsByLeafId: normalizedOverrides,
            expectedUpdatedAt: configuration.expectedUpdatedAt
        )
    }
}

extension GroupConfiguration.SourceSnapshot {
    init(summary: SourceManagement.WorkflowSummary) {
        self.init(
            sourceId: summary.sourceId,
            ownership: summary.ownership,
            selectionMode: summary.selectionMode?.rawValue,
            leafs: summary.leafs.map { .init(id: $0.id, linkName: $0.linkName) },
            selectedLeafIds: summary.selectedLeafIds,
            enabledTargets: summary.enabledTargets,
            targetLeafIdsByTarget: summary.targetLeafIdsByTarget,
            enabledTargetsByLeafId: summary.enabledTargetsByLeafId
        )
    }
}
