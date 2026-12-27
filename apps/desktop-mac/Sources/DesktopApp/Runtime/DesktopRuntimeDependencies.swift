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

    init(
        bootstrap: @escaping @MainActor () async throws -> [String],
        relocateLocalSource: @escaping @MainActor (String, String) async throws -> BridgeResponse = { _, _ in
            throw BridgeClientError.invalidResponse
        },
        absorbLocalScanSkill: @escaping @MainActor (AbsorbLocalScanSkillRequest) async throws -> BridgeResponse = { _ in
            throw BridgeClientError.invalidResponse
        }
    ) {
        self.bootstrap = bootstrap
        self.relocateLocalSource = relocateLocalSource
        self.absorbLocalScanSkill = absorbLocalScanSkill
    }
}

extension DesktopRuntimeDependencies {
    static func live(
        query: any DesktopSourceQuerying = BridgeClient(),
        command: any DesktopSourceMutationCommanding = BridgeClient()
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
