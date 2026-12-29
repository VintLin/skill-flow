import Foundation

struct DesktopRuntimeDependencies {
    struct AbsorbLocalScanSkillRequest: Equatable, Sendable {
        let candidateId: String
        let expectedContentHash: String
        let targetIds: [String]
        let commitStrategy: String?
        let autoTag: String?
        let matchedSourceId: String?
        let matchKind: String?
        let sourcePath: String?
    }

    let bootstrap: @MainActor () async throws -> [String]
    let relocateLocalSource: @MainActor (String, String) async throws -> BridgeResponse
    let absorbLocalScanSkill: @MainActor (AbsorbLocalScanSkillRequest) async throws -> BridgeResponse
    let resolveLocalScanGroup: @MainActor (ResolveLocalScanGroupRequest) async throws -> BridgeResponse
    let virtualGroupCatalog: @MainActor () async throws -> BridgeResponse
    let upsertVirtualGroup: @MainActor (VirtualGroupUpsertInput) async throws -> BridgeResponse
    let assignToVirtualGroup: @MainActor (String, String?, String?, String?, [String]?, [VirtualGroupLeafRefPayload]?, [VirtualGroupLeafRefPayload]?, Bool?) async throws -> BridgeResponse
    let dissolveVirtualGroup: @MainActor (String) async throws -> BridgeResponse
    let previewLegacyCollectionUpgrade: @MainActor (String) async throws -> BridgeResponse
    let upgradeLegacyCollection: @MainActor (String) async throws -> BridgeResponse

    init(
        bootstrap: @escaping @MainActor () async throws -> [String],
        relocateLocalSource: @escaping @MainActor (String, String) async throws -> BridgeResponse = { _, _ in
            throw BridgeClientError.invalidResponse
        },
        absorbLocalScanSkill: @escaping @MainActor (AbsorbLocalScanSkillRequest) async throws -> BridgeResponse = { _ in
            throw BridgeClientError.invalidResponse
        },
        resolveLocalScanGroup: @escaping @MainActor (ResolveLocalScanGroupRequest) async throws -> BridgeResponse = { _ in
            throw BridgeClientError.invalidResponse
        },
        virtualGroupCatalog: @escaping @MainActor () async throws -> BridgeResponse = {
            throw BridgeClientError.invalidResponse
        },
        upsertVirtualGroup: @escaping @MainActor (VirtualGroupUpsertInput) async throws -> BridgeResponse = { _ in
            throw BridgeClientError.invalidResponse
        },
        assignToVirtualGroup: @escaping @MainActor (String, String?, String?, String?, [String]?, [VirtualGroupLeafRefPayload]?, [VirtualGroupLeafRefPayload]?, Bool?) async throws -> BridgeResponse = { _, _, _, _, _, _, _, _ in
            throw BridgeClientError.invalidResponse
        },
        dissolveVirtualGroup: @escaping @MainActor (String) async throws -> BridgeResponse = { _ in
            throw BridgeClientError.invalidResponse
        },
        previewLegacyCollectionUpgrade: @escaping @MainActor (String) async throws -> BridgeResponse = { _ in
            throw BridgeClientError.invalidResponse
        },
        upgradeLegacyCollection: @escaping @MainActor (String) async throws -> BridgeResponse = { _ in
            throw BridgeClientError.invalidResponse
        }
    ) {
        self.bootstrap = bootstrap
        self.relocateLocalSource = relocateLocalSource
        self.absorbLocalScanSkill = absorbLocalScanSkill
        self.resolveLocalScanGroup = resolveLocalScanGroup
        self.virtualGroupCatalog = virtualGroupCatalog
        self.upsertVirtualGroup = upsertVirtualGroup
        self.assignToVirtualGroup = assignToVirtualGroup
        self.dissolveVirtualGroup = dissolveVirtualGroup
        self.previewLegacyCollectionUpgrade = previewLegacyCollectionUpgrade
        self.upgradeLegacyCollection = upgradeLegacyCollection
    }
}

extension DesktopRuntimeDependencies {
    static func live(
        query: any DesktopQueryTransporting = BridgeClient(),
        command: any DesktopCommandTransporting = BridgeClient()
    ) -> Self {
        Self(
            bootstrap: {
                let response = try await query.bootstrap()
                return bootstrapSourceIds(from: response)
            },
            relocateLocalSource: { sourceId, newPath in
                try await command.relocateLocalSource(sourceId: sourceId, newPath: newPath)
            },
            absorbLocalScanSkill: { request in
                try await command.absorbLocalScanSkill(
                    candidateId: request.candidateId,
                    expectedContentHash: request.expectedContentHash,
                    targetIds: request.targetIds,
                    commitStrategy: request.commitStrategy,
                    autoTag: request.autoTag,
                    matchedSourceId: request.matchedSourceId,
                    matchKind: request.matchKind,
                    sourcePath: request.sourcePath
                )
            },
            resolveLocalScanGroup: { request in
                try await command.resolveLocalScanGroup(request)
            },
            virtualGroupCatalog: {
                try await query.virtualGroupCatalog()
            },
            upsertVirtualGroup: { input in
                try await command.upsertVirtualGroup(input)
            },
            assignToVirtualGroup: { groupId, sourceId, leafId, relativePath, wholeSourceIds, leafRefs, explicitOriginLeafRefs, includeExceptions in
                try await command.assignToVirtualGroup(
                    groupId: groupId,
                    sourceId: sourceId,
                    leafId: leafId,
                    relativePath: relativePath,
                    wholeSourceIds: wholeSourceIds,
                    leafRefs: leafRefs,
                    explicitOriginLeafRefs: explicitOriginLeafRefs,
                    includeExceptions: includeExceptions
                )
            },
            dissolveVirtualGroup: { groupId in
                try await command.dissolveVirtualGroup(groupId: groupId)
            },
            previewLegacyCollectionUpgrade: { collectionId in
                try await query.previewLegacyCollectionUpgrade(collectionId: collectionId)
            },
            upgradeLegacyCollection: { collectionId in
                try await command.upgradeLegacyCollection(collectionId: collectionId)
            }
        )
    }

    static func preview() -> Self {
        Self(
            bootstrap: { [] }
        )
    }

    static func testing(
        bootstrap: @escaping @MainActor () async throws -> [String]
    ) -> Self {
        Self(bootstrap: bootstrap)
    }

    private static func bootstrapSourceIds(from response: BridgeResponse) -> [String] {
        guard let payload = response.data?.value as? [String: Any] else {
            return []
        }

        if let summaries = payload["summaries"] as? [[String: Any]] {
            return summaries.compactMap { $0["sourceId"] as? String }
        }

        if let sourceIds = payload["sourceIds"] as? [String] {
            return sourceIds
        }

        return []
    }
}
