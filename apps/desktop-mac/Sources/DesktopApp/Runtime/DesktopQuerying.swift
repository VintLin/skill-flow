import Foundation

protocol DesktopSourceQuerying: Sendable {
    func bootstrap() async throws -> BridgeResponse
    func list() async throws -> BridgeResponse
    func inspect(sourceId: String, scope: ProjectScopeSelection) async throws -> BridgeResponse
}

protocol DesktopImportQuerying: Sendable {
    func searchImportGroups(query: String?) async throws -> BridgeResponse
    func scanLocalImportGroups(path: String?) async throws -> BridgeResponse
    func scanLocalImportGroups(path: String?, includeSecurityScan: Bool) async throws -> BridgeResponse
    func prepareImportSource(locator: String) async throws -> BridgeResponse
    func prepareImportSource(locator: String, localMode: String?) async throws -> BridgeResponse
    func previewImportSource(locator: String) async throws -> BridgeResponse
    func previewImportSource(locator: String, includeSecurityScan: Bool) async throws -> BridgeResponse
    func previewImportSource(locator: String, includeSecurityScan: Bool, localMode: String?) async throws -> BridgeResponse
}

protocol DesktopDetailEnrichmentQuerying: Sendable {
    func inspectEnrichment(sourceId: String) async throws -> BridgeResponse
    func inspectSkillSecurity(sourceId: String, leafId: String, refresh: Bool) async throws -> BridgeResponse
}

protocol DesktopUsageQuerying: Sendable {
    func refreshUsage(trigger: String) async throws -> BridgeResponse
    func usageSnapshot(rangePreset: String, from: String?, to: String?) async throws -> BridgeResponse
}

protocol DesktopVirtualGroupQuerying: Sendable {
    func virtualGroupCatalog() async throws -> BridgeResponse
    func previewLegacyCollectionUpgrade(collectionId: String) async throws -> BridgeResponse
}

/// Composition-root transport. Feature modules depend only on one of the
/// narrow query interfaces above.
protocol DesktopQueryTransporting: DesktopSourceQuerying, DesktopImportQuerying, DesktopDetailEnrichmentQuerying, DesktopUsageQuerying, DesktopVirtualGroupQuerying {}

extension DesktopSourceQuerying {
    func bootstrap() async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func list() async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func inspect(sourceId: String, scope: ProjectScopeSelection) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
}

extension DesktopImportQuerying {
    func searchImportGroups(query: String?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func scanLocalImportGroups(path: String?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func scanLocalImportGroups(path: String?, includeSecurityScan: Bool) async throws -> BridgeResponse {
        try await scanLocalImportGroups(path: path)
    }
    func prepareImportSource(locator: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func prepareImportSource(locator: String, localMode: String?) async throws -> BridgeResponse {
        try await prepareImportSource(locator: locator)
    }
    func previewImportSource(locator: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func previewImportSource(locator: String, includeSecurityScan: Bool) async throws -> BridgeResponse {
        try await previewImportSource(locator: locator)
    }
    func previewImportSource(locator: String, includeSecurityScan: Bool, localMode: String?) async throws -> BridgeResponse {
        try await previewImportSource(locator: locator, includeSecurityScan: includeSecurityScan)
    }
}

extension DesktopDetailEnrichmentQuerying {
    func inspectEnrichment(sourceId: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func inspectSkillSecurity(sourceId: String, leafId: String, refresh: Bool) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
}

extension DesktopUsageQuerying {
    func refreshUsage(trigger: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func usageSnapshot(rangePreset: String, from: String?, to: String?) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
}

extension DesktopVirtualGroupQuerying {
    func virtualGroupCatalog() async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func previewLegacyCollectionUpgrade(collectionId: String) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
}
