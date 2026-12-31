import Foundation

enum BridgeCommand: String, Codable, Sendable, CaseIterable {
    case bootstrap
    case scanExternalCandidates = "scan-external-candidates"
    case list
    case inspectStateMigration = "inspect-state-migration"
    case migrateState = "migrate-state"
    case inspect
    case inspectRouter = "inspect-router"
    case inspectSkillSecurity = "inspect-skill-security"
    case inspectEnrichment = "inspect-enrichment"
    case searchImportGroups = "search-import-groups"
    case scanLocalImportGroups = "scan-local-import-groups"
    case prepareImportSource = "prepare-import-source"
    case previewImportSource = "preview-import-source"
    case commitImportSource = "commit-import-source"
    case importSource = "import-source"
    case togglePin = "toggle-pin"
    case renameSource = "rename-source"
    case createCollection = "create-collection"
    case mergeGroups = "merge-groups"
    case restoreCollectionSources = "restore-collection-sources"
    case virtualGroupCatalog = "virtual-group-catalog"
    case upsertVirtualGroup = "upsert-virtual-group"
    case assignToVirtualGroup = "assign-to-virtual-group"
    case dissolveVirtualGroup = "dissolve-virtual-group"
    case previewLegacyCollectionUpgrade = "preview-legacy-collection-upgrade"
    case upgradeLegacyCollection = "upgrade-legacy-collection"
    case doctor
    case previewCache = "preview-cache"
    case clearCache = "clear-cache"
    case adoptExternalSource = "adopt-external-source"
    case migrateExternalSkill = "migrate-external-skill"
    case absorbLocalScanSkill = "absorb-local-scan-skill"
    case resolveLocalScanGroup = "resolve-local-scan-group"
    case configureExternalSource = "configure-external-source"
    case externalStatus = "external-status"
    case externalUpdate = "external-update"
    case refreshUsage = "refresh-usage"
    case usageSnapshot = "usage-snapshot"
    case add
    case apply
    case checkUpdates = "check-updates"
    case update
    case uninstall
    case upsertProject = "upsert-project"
    case forgetProject = "forget-project"
    case selectProjectScope = "select-project-scope"
    case projectScopeStatus = "project-scope-status"
    case syncProjectScope = "sync-project-scope"
    case setProjectSkillOverride = "set-project-skill-override"
    case saveSkillDocument = "save-skill-document"
    case saveSettings = "save-settings"
    case agentEffectiveView = "agent-effective-view"
    case copyAgentConfiguration = "copy-agent-configuration"
    case bulkSourceOperation = "bulk-source-operation"
    case relocateLocalSource = "relocate-local-source"
    case portableSyncStatus = "portable-sync-status"
    case setPortableSyncEnabled = "set-portable-sync-enabled"
    case exportPortableSyncBundle = "export-portable-sync-bundle"
    case reconcilePortableSyncBundle = "reconcile-portable-sync-bundle"
    case confirmPortableSyncCommit = "confirm-portable-sync-commit"
    case aiGetSnapshot = "ai-get-snapshot"
    case aiUpsertProvider = "ai-upsert-provider"
    case aiDeleteProvider = "ai-delete-provider"
    case aiSetProviderRegion = "ai-set-provider-region"
    case aiToggleProvider = "ai-toggle-provider"
    case aiSetApiKey = "ai-set-api-key"
    case aiClearApiKey = "ai-clear-api-key"
    case aiRevealApiKey = "ai-reveal-api-key"
    case aiFetchProviderModels = "ai-fetch-provider-models"
    case aiToggleProviderModel = "ai-toggle-provider-model"
    case aiAddCustomModels = "ai-add-custom-models"
    case aiSelectAllModels = "ai-select-all-models"
    case aiClearAllModels = "ai-clear-all-models"
    case aiUpdateSettings = "ai-update-settings"
    case aiTestProviderConnection = "ai-test-provider-connection"
    case aiTestProviderModel = "ai-test-provider-model"
    case aiDraftSkillNote = "ai-draft-skill-note"
    case aiDraftGroupNote = "ai-draft-group-note"
    case aiFillMissingGroupNotes = "ai-fill-missing-group-notes"
    case aiTranslateDocument = "ai-translate-document"
    case aiSuggestGroupTags = "ai-suggest-group-tags"
    case detectLocalGitAssociations = "detect-local-git-associations"
    case convertLocalSourcesToGit = "convert-local-sources-to-git"
}

enum BridgeHelperTerminationRole: Sendable, Equatable {
    case durableMutation
    case preparation
    case disposableQuery
    case unrelated

    var isCancellableOnQuit: Bool {
        self != .unrelated
    }

    var isAllowedDuringRecoveryRequired: Bool {
        self == .disposableQuery || self == .unrelated
    }
}

extension BridgeCommand {
    var helperTerminationRole: BridgeHelperTerminationRole {
        switch self {
        case .clearCache, .upsertVirtualGroup, .assignToVirtualGroup, .dissolveVirtualGroup, .upgradeLegacyCollection,
             .commitImportSource,
             .importSource,
             .migrateExternalSkill,
             .absorbLocalScanSkill,
             .resolveLocalScanGroup,
             .confirmPortableSyncCommit,
             .update,
             .syncProjectScope,
             .setProjectSkillOverride,
             .copyAgentConfiguration,
             .relocateLocalSource,
             .reconcilePortableSyncBundle,
             .setPortableSyncEnabled,
             .bulkSourceOperation,
             .aiUpsertProvider,
             .aiDeleteProvider,
             .aiSetProviderRegion,
             .aiToggleProvider,
             .aiSetApiKey,
             .aiClearApiKey,
             .aiToggleProviderModel,
             .aiAddCustomModels,
             .aiSelectAllModels,
             .aiClearAllModels,
             .aiUpdateSettings,
             .convertLocalSourcesToGit:
            return .durableMutation
        case .saveSkillDocument:
            return .durableMutation
        case .prepareImportSource:
            return .preparation
        case .previewCache, .virtualGroupCatalog, .previewLegacyCollectionUpgrade,
             .searchImportGroups,
             .scanLocalImportGroups,
             .inspectSkillSecurity,
             .previewImportSource,
             .checkUpdates,
             .aiGetSnapshot,
             .aiRevealApiKey,
             .aiFetchProviderModels,
             .aiTestProviderConnection,
             .aiTestProviderModel,
             .aiDraftSkillNote,
             .aiDraftGroupNote,
             .aiFillMissingGroupNotes,
             .aiTranslateDocument,
             .aiSuggestGroupTags,
             .detectLocalGitAssociations:
            return .disposableQuery
        case .scanExternalCandidates:
            return .disposableQuery
        case .projectScopeStatus:
            return .disposableQuery
        default:
            return .unrelated
        }
    }

    /// Longer bridge helper budget for network-heavy work (import, update, add).
    /// Ordinary UI mutations keep the shorter default command timeout.
    var usesExtendedNetworkTimeout: Bool {
        switch self {
        case .searchImportGroups,
             .scanLocalImportGroups,
             .prepareImportSource,
             .previewImportSource,
             .commitImportSource,
             .importSource,
             .absorbLocalScanSkill,
             .resolveLocalScanGroup,
             .externalUpdate,
             .add,
             .checkUpdates,
             .update,
             .relocateLocalSource,
             .reconcilePortableSyncBundle,
             .aiFetchProviderModels,
             .aiTestProviderConnection,
             .aiTestProviderModel,
             .aiDraftSkillNote,
             .aiDraftGroupNote,
             .aiFillMissingGroupNotes,
             .aiTranslateDocument,
             .aiSuggestGroupTags,
             .convertLocalSourcesToGit:
            return true
        case .portableSyncStatus,
             .confirmPortableSyncCommit,
             .setPortableSyncEnabled,
             .exportPortableSyncBundle,
             .bootstrap,
             .scanExternalCandidates,
             .list,
             .inspectStateMigration,
             .migrateState,
             .inspect,
             .inspectRouter,
             .inspectSkillSecurity,
             .inspectEnrichment,
             .createCollection,
             .mergeGroups,
             .restoreCollectionSources,
             .virtualGroupCatalog,
             .upsertVirtualGroup,
             .assignToVirtualGroup,
             .dissolveVirtualGroup,
             .previewLegacyCollectionUpgrade,
             .upgradeLegacyCollection,
             .renameSource,
             .togglePin,
             .doctor,
             .previewCache,
             .clearCache,
             .adoptExternalSource,
             .migrateExternalSkill,
             .configureExternalSource,
             .externalStatus,
             .refreshUsage,
             .usageSnapshot,
             .apply,
             .uninstall,
             .upsertProject,
             .forgetProject,
             .selectProjectScope,
             .projectScopeStatus,
             .syncProjectScope,
             .setProjectSkillOverride,
             .saveSkillDocument,
             .saveSettings,
             .agentEffectiveView,
             .detectLocalGitAssociations,
             .copyAgentConfiguration,
             .bulkSourceOperation,
             .aiGetSnapshot,
             .aiUpsertProvider,
             .aiDeleteProvider,
             .aiSetProviderRegion,
             .aiToggleProvider,
             .aiSetApiKey,
             .aiClearApiKey,
             .aiRevealApiKey,
             .aiToggleProviderModel,
             .aiAddCustomModels,
             .aiSelectAllModels,
             .aiClearAllModels,
             .aiUpdateSettings:
            return false
        }
    }
}

struct BridgeRequest: Codable, Sendable {
    let protocolVersion: String
    let requestId: String
    let command: BridgeCommand
    let payload: [String: AnyCodable]?

    init(command: BridgeCommand, requestId: String = UUID().uuidString, payload: [String: AnyCodable]? = nil) {
        self.protocolVersion = "1.0"
        self.requestId = requestId
        self.command = command
        self.payload = payload
    }
}

struct BridgeUpdateProgress: Decodable, Sendable {
    enum Phase: String, Decodable, Sendable {
        case checking, queued, updating, completed, unchanged, failed

        var isTerminal: Bool {
            switch self {
            case .completed, .unchanged, .failed: true
            case .checking, .queued, .updating: false
            }
        }
    }

    let protocolVersion: String
    let requestId: String
    let command: BridgeCommand
    let sourceId: String
    let phase: Phase
}

struct BridgeUpdateCheckProgress: Decodable, Sendable {
    enum Phase: String, Decodable, Sendable {
        case checking, preparing, completed, unchanged, failed
    }

    let protocolVersion: String
    let requestId: String
    let command: BridgeCommand
    let sourceId: String
    let phase: Phase
}

typealias UpdateProgressHandler = @MainActor @Sendable (BridgeUpdateProgress) -> Void

struct BridgeIssue: Codable, Identifiable, Sendable {
    var id: String { "\(code):\(message)" }
    let code: String
    let message: String
}

struct BridgeResponse: Codable, Sendable {
    let protocolVersion: String
    let requestId: String?
    let command: BridgeCommand
    let ok: Bool
    let data: AnyCodable?
    let warnings: [BridgeIssue]
    let errors: [BridgeIssue]

    /// Fast zero-exception JSON decoding using JSONSerialization instead of AnyCodable's
    /// trial-and-error DecodingError path (10x–50x faster on large bootstrap/usage payloads).
    static func decodeFast(from data: Data) throws -> BridgeResponse {
        let raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        guard let dict = raw as? [String: Any],
              let protocolVersion = dict["protocolVersion"] as? String,
              let commandRaw = dict["command"] as? String,
              let command = BridgeCommand(rawValue: commandRaw),
              let okNumber = dict["ok"] as? NSNumber,
              CFGetTypeID(okNumber) == CFBooleanGetTypeID() else {
            return try JSONDecoder().decode(BridgeResponse.self, from: data)
        }
        let requestId = dict["requestId"] as? String
        let warnings = parseIssues(dict["warnings"])
        let errors = parseIssues(dict["errors"])
        let payloadData: AnyCodable?
        if let rawData = dict["data"], !(rawData is NSNull) {
            payloadData = AnyCodable(normalizeJSONValue(rawData))
        } else {
            payloadData = nil
        }
        return BridgeResponse(
            protocolVersion: protocolVersion,
            requestId: requestId,
            command: command,
            ok: okNumber.boolValue,
            data: payloadData,
            warnings: warnings,
            errors: errors
        )
    }

    private static func parseIssues(_ raw: Any?) -> [BridgeIssue] {
        guard let array = raw as? [[String: Any]] else { return [] }
        return array.compactMap { entry in
            guard let code = entry["code"] as? String,
                  let message = entry["message"] as? String else { return nil }
            return BridgeIssue(code: code, message: message)
        }
    }

    private static func normalizeJSONValue(_ raw: Any) -> Any {
        if let string = raw as? String {
            return string
        }
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue
            }
            let doubleVal = number.doubleValue
            if doubleVal.isFinite, floor(doubleVal) == doubleVal,
               doubleVal >= Double(Int.min), doubleVal <= Double(Int.max) {
                return number.intValue
            }
            return doubleVal
        }
        if let dict = raw as? [String: Any] {
            var out: [String: Any] = [:]
            out.reserveCapacity(dict.count)
            for (k, v) in dict {
                out[k] = normalizeJSONValue(v)
            }
            return out
        }
        if let array = raw as? [Any] {
            return array.map(normalizeJSONValue)
        }
        return raw
    }
}

enum ProjectScopeSelection: Hashable, Codable, Sendable {
    case global
    case project(String)

    enum CodingKeys: String, CodingKey {
        case kind
        case projectId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)

        switch kind {
        case "project":
            self = .project(try container.decode(String.self, forKey: .projectId))
        default:
            self = .global
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .global:
            try container.encode("global", forKey: .kind)
        case .project(let projectId):
            try container.encode("project", forKey: .kind)
            try container.encode(projectId, forKey: .projectId)
        }
    }

    var bridgePayload: [String: Any] {
        switch self {
        case .global:
            return ["kind": "global"]
        case .project(let projectId):
            return ["kind": "project", "projectId": projectId]
        }
    }
}

struct CollectionSkillRef: Hashable, Sendable {
    let sourceId: String
    let leafId: String
}

struct AnyCodable: Codable, @unchecked Sendable {
    let value: Any

    init(_ value: Any) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intValue = try? container.decode(Int.self) {
            value = intValue
        } else if let doubleValue = try? container.decode(Double.self) {
            value = doubleValue
        } else if let boolValue = try? container.decode(Bool.self) {
            value = boolValue
        } else if let stringValue = try? container.decode(String.self) {
            value = stringValue
        } else if let arrayValue = try? container.decode([AnyCodable].self) {
            value = arrayValue.map(\.value)
        } else if let dictValue = try? container.decode([String: AnyCodable].self) {
            value = dictValue.mapValues(\.value)
        } else if container.decodeNil() {
            value = NSNull()
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON type")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case let intValue as Int:
            try container.encode(intValue)
        case let doubleValue as Double:
            try container.encode(doubleValue)
        case let boolValue as Bool:
            try container.encode(boolValue)
        case let stringValue as String:
            try container.encode(stringValue)
        case let arrayValue as [Any]:
            try container.encode(arrayValue.map(AnyCodable.init))
        case let dictValue as [String: Any]:
            try container.encode(dictValue.mapValues(AnyCodable.init))
        default:
            try container.encodeNil()
        }
    }
}

struct DuplicateLeafPayload: Decodable, Equatable, Sendable {
    let path: String
    let keptPath: String
}

struct SourceSummaryPayload: Decodable, Equatable, Sendable {
    let localMode: String?
    let availability: String?
    let duplicateLeafs: [DuplicateLeafPayload]?
}

struct LocalScanProvenancePayload: Decodable, Equatable, Sendable {
    let tier: String
    let matchedSourceId: String?
    let matchKind: String?
    let label: String?
    let upstreamLocator: String?
    let installerKind: String?
    let staleMetadata: Bool?
    let repoRoot: String?
    let remoteUrl: String?
}

struct RelocateLocalSourcePayload: Decodable, Sendable {
    let sourceId: String
    let locator: String
    let localPath: String
    let availability: String
    let leafIds: [String]
    let preservedSelectedLeafIds: [String]
    let droppedSelectedLeafIds: [String]
    let workspace: AnyCodable?
}

struct PortableSyncStatusPayload: Decodable, Sendable {
    let enabled: Bool
    let deviceId: String
    let lastSyncedRevision: Int
    let lastSyncedAt: String?
    let lastSyncedContentDigest: String?
}

struct PortableSyncExportPayload: Decodable, Sendable {
    let contentDigest: String
    let revision: Int
    let files: [String: String]
}

struct PortableSyncReconcilePayload: Decodable, Sendable {
    let changed: Bool
    let mergedContentDigest: String
    let revision: Int
    let mergedFiles: [String: String]
    let deletedRelativePaths: [String]
    let summary: String
    let warnings: [BridgeIssue]?
    let workspace: AnyCodable?
}

// MARK: - Virtual Skill Groups & Legacy Collection Upgrade

enum TargetSelectionTriState: String, Codable, Equatable, Hashable, Sendable {
    case all
    case partial
    case none

    var isEnabled: Bool {
        self != .none
    }

    var isPartial: Bool {
        self == .partial
    }

    static func from(rawValue: String?, fallbackEnabled: Bool) -> TargetSelectionTriState {
        if let rawValue, let parsed = TargetSelectionTriState(rawValue: rawValue) {
            return parsed
        }
        return fallbackEnabled ? .all : .none
    }
}

struct VirtualGroupRecordPayload: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let createdAt: String
    let updatedAt: String
}

struct VirtualGroupLeafRefPayload: Codable, Equatable, Hashable, Sendable {
    let sourceId: String
    let leafId: String?
    let relativePath: String?

    init(sourceId: String, leafId: String? = nil, relativePath: String? = nil) {
        self.sourceId = sourceId
        self.leafId = leafId
        self.relativePath = relativePath
    }

    var bridgePayload: [String: Any] {
        var dict: [String: Any] = ["sourceId": sourceId]
        if let leafId, !leafId.isEmpty { dict["leafId"] = leafId }
        if let relativePath, !relativePath.isEmpty { dict["relativePath"] = relativePath }
        return dict
    }
}

struct VirtualGroupSourceSummary: Codable, Equatable, Identifiable, Sendable {
    var id: String { sourceId }
    let sourceId: String
    let displayName: String
    let locator: String
    let kind: String
    let localMode: String?
    let availability: String?
    let totalLeafCount: Int
    let assignedLeafCount: Int
    let isHiddenInHome: Bool
    let isWholeSource: Bool
    let checkoutPath: String?

    var isLiveLocalSource: Bool {
        localMode?.lowercased() == "live"
    }

    var isMissingAvailability: Bool {
        availability?.lowercased() == "missing"
    }
}

struct VirtualGroupMeta: Equatable, Sendable {
    let memberSourceCount: Int
    let sources: [VirtualGroupSourceSummary]
    let missingLeafRefs: [VirtualGroupLeafRefPayload]
}

struct MovedOutGroupSummary: Codable, Equatable, Identifiable, Sendable {
    var id: String { groupId }
    let groupId: String
    let displayName: String
    let count: Int
}

struct VirtualGroupOwnershipRulePayload: Equatable, Sendable {
    let defaultGroupId: String?
    /// Maps normalized relativePath -> groupId (nil means explicitly kept at origin source).
    let leafOwners: [String: String?]
}

struct VirtualGroupCatalogLeaf: Equatable, Identifiable, Sendable {
    let id: String
    let sourceId: String
    let linkName: String
    let name: String
    let title: String?
    let description: String
    let relativePath: String
    let ownerGroupId: String?

    var displayTitle: String {
        let preferred = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let preferred, !preferred.isEmpty { return preferred }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { return trimmedName }
        return linkName
    }
}

struct VirtualGroupCatalogSource: Equatable, Identifiable, Sendable {
    var id: String { sourceId }
    let sourceId: String
    let displayName: String
    let kind: String
    let locator: String
    let localMode: String?
    let availability: String?
    let checkoutPath: String?
    let isHiddenInHome: Bool
    let totalLeafCount: Int
    let assignedLeafCount: Int
    let eligible: Bool
    let leafs: [VirtualGroupCatalogLeaf]
    let rule: VirtualGroupOwnershipRulePayload?

    var isLiveLocalSource: Bool {
        localMode?.lowercased() == "live"
    }

    var isMissingAvailability: Bool {
        availability?.lowercased() == "missing"
    }
}

struct LegacyCollectionCatalogItem: Equatable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let hiddenSourceIds: [String]
    let memberCount: Int
}

struct VirtualGroupCatalogPayload: Equatable, Sendable {
    let virtualGroups: [VirtualGroupRecordPayload]
    let sources: [VirtualGroupCatalogSource]
    let legacyCollections: [LegacyCollectionCatalogItem]

    static let empty = VirtualGroupCatalogPayload(
        virtualGroups: [],
        sources: [],
        legacyCollections: []
    )
}

struct VirtualGroupUpsertInput: Equatable, Sendable {
    let groupId: String?
    let displayName: String?
    let wholeSourceIds: [String]?
    let leafRefs: [VirtualGroupLeafRefPayload]?
    let explicitOriginLeafRefs: [VirtualGroupLeafRefPayload]?
    let includeExceptions: Bool?

    init(
        groupId: String? = nil,
        displayName: String? = nil,
        wholeSourceIds: [String]? = nil,
        leafRefs: [VirtualGroupLeafRefPayload]? = nil,
        explicitOriginLeafRefs: [VirtualGroupLeafRefPayload]? = nil,
        includeExceptions: Bool? = nil
    ) {
        self.groupId = groupId
        self.displayName = displayName
        self.wholeSourceIds = wholeSourceIds
        self.leafRefs = leafRefs
        self.explicitOriginLeafRefs = explicitOriginLeafRefs
        self.includeExceptions = includeExceptions
    }

    var bridgePayload: [String: AnyCodable] {
        var payload: [String: AnyCodable] = [:]
        if let groupId, !groupId.isEmpty { payload["groupId"] = AnyCodable(groupId) }
        if let displayName, !displayName.isEmpty { payload["displayName"] = AnyCodable(displayName) }
        if let wholeSourceIds { payload["wholeSourceIds"] = AnyCodable(wholeSourceIds) }
        if let leafRefs { payload["leafRefs"] = AnyCodable(leafRefs.map(\.bridgePayload)) }
        if let explicitOriginLeafRefs {
            payload["explicitOriginLeafRefs"] = AnyCodable(explicitOriginLeafRefs.map(\.bridgePayload))
        }
        if let includeExceptions { payload["includeExceptions"] = AnyCodable(includeExceptions) }
        return payload
    }
}

struct LegacyCollectionUpgradeMember: Codable, Equatable, Identifiable, Sendable {
    var id: String { "\(snapshotLeafId):\(sourceId):\(relativePath)" }
    let snapshotLeafId: String
    let sourceId: String
    let relativePath: String
    /// "live-reference" | "local-copy"
    let action: String
    let leafId: String?

    var isLiveReference: Bool {
        action == "live-reference"
    }
}

struct LegacyCollectionUpgradePreview: Codable, Equatable, Sendable {
    let collectionId: String
    let displayName: String
    /// "merge" | "create"
    let collectionKind: String
    let members: [LegacyCollectionUpgradeMember]
    let liveReferenceCount: Int
    let localCopyCount: Int
}

struct LegacyCollectionUpgradeResult: Codable, Equatable, Sendable {
    let group: VirtualGroupRecordPayload
    let recoveredSourceIds: [String]
}
