import Foundation

protocol DesktopSettingsCommanding: Sendable {
    func saveSettings(customTargets: [[String: String]], agentDisplayOrder: [String]) async throws -> BridgeResponse
    func saveSettings(customTargets: [[String: String]], agentDisplayOrder: [String], skillRouter: [String: AnyCodable]?) async throws -> BridgeResponse
    func saveSettings(customTargets: [[String: String]], agentDisplayOrder: [String], skillRouter: [String: AnyCodable]?, targetStrategyOverrides: [String: [String: AnyCodable]]?) async throws -> BridgeResponse
    func saveSkillUpdateAutomation(enabled: Bool, mode: String, intervalMinutes: Int, updateRemovedSkills: Bool, updateChangedHere: Bool) async throws -> BridgeResponse
    func portableSyncStatus() async throws -> BridgeResponse
    func setPortableSyncEnabled(_ enabled: Bool) async throws -> BridgeResponse
}

protocol DesktopSourceMutationCommanding: DesktopSourceApplying {
    func adoptExternalSource(paths: [String], displayName: String?) async throws -> BridgeResponse
    func scanExternalCandidates(refresh: Bool) async throws -> BridgeResponse
    func migrateExternalSkill(candidateId: String, targetIds: [String], strategyByTarget: [String: String], expectedContentHash: String) async throws -> BridgeResponse
    func absorbLocalScanSkill(
        candidateId: String,
        expectedContentHash: String,
        targetIds: [String],
        commitStrategy: String?,
        autoTag: String?,
        matchedSourceId: String?,
        matchKind: String?,
        sourcePath: String?
    ) async throws -> BridgeResponse
    func resolveLocalScanGroup(_ request: ResolveLocalScanGroupRequest) async throws -> BridgeResponse
    func togglePinnedSource(sourceId: String) async throws -> BridgeResponse
    func checkUpdates(sourceIds: [String]?, projectIds: [String]?, forceScan: Bool) async throws -> BridgeResponse
    func updateSources(_ sourceIds: [String]?, onProgress: UpdateProgressHandler?) async throws -> BridgeResponse
    func renameSource(sourceId: String, displayName: String) async throws -> BridgeResponse
    func relocateLocalSource(sourceId: String, newPath: String) async throws -> BridgeResponse
    func detectLocalGitAssociations(sourceId: String?) async throws -> BridgeResponse
    func convertLocalSourcesToGit(gitLocator: String, localSourceIds: [String], existingGitSourceId: String?) async throws -> BridgeResponse
    func getAgentEffectiveView(agentId: String, scope: ProjectScopeSelection, sourceIds: [String]?) async throws -> BridgeResponse
    func copyAgentConfiguration(fromAgentId: String, toAgentId: String, scope: ProjectScopeSelection, sourceIds: [String]?, conflictPolicy: String) async throws -> BridgeResponse
    func bulkSourceOperation(operation: String, sourceIds: [String], targetIds: [String]?, tagIds: [String]?, scope: ProjectScopeSelection?) async throws -> BridgeResponse
}

protocol DesktopSourceApplying: Sendable {
    func apply(sourceId: String, scope: ProjectScopeSelection, selectedLeafIds: [String], enabledTargets: [String], expectedUpdatedAt: String?) async throws -> BridgeResponse
    func apply(sourceId: String, scope: ProjectScopeSelection, selectedLeafIds: [String], enabledTargets: [String], enabledTargetsByLeafId: [String: [String]]?, expectedUpdatedAt: String?) async throws -> BridgeResponse
    func apply(sourceId: String, scope: ProjectScopeSelection, selectedLeafIds: [String], enabledTargets: [String], directLeafIdsByTarget: [String: [String]]?, expectedUpdatedAt: String?) async throws -> BridgeResponse
}

protocol DesktopSkillDocumentCommanding: Sendable {
    func saveSkillDocument(sourceId: String, leafId: String, relativePath: String, openedContentHash: String, content: String) async throws -> BridgeResponse
}

protocol DesktopProjectCommanding: Sendable {
    func upsertProject(projectId: String?, projectPath: String, title: String?) async throws -> BridgeResponse
    func forgetProject(projectId: String) async throws -> BridgeResponse
    func selectProjectScope(_ scope: ProjectScopeSelection) async throws -> BridgeResponse
    func projectScopeStatus(projectId: String) async throws -> BridgeResponse
    func syncProjectScope(projectId: String, mode: String, includeWorktrees: Bool) async throws -> BridgeResponse
    func setProjectSkillOverride(projectId: String, entries: [[String: String]], expectedPolicyUpdatedAt: String?) async throws -> BridgeResponse
}

protocol DesktopImportCommanding: Sendable {
    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String]) async throws -> BridgeResponse
    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode) async throws -> BridgeResponse
    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection) async throws -> BridgeResponse
    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection, acknowledgeSecurityWarnings: Bool) async throws -> BridgeResponse
    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection, acknowledgeSecurityWarnings: Bool, localMode: String?) async throws -> BridgeResponse
    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String]) async throws -> BridgeResponse
    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode) async throws -> BridgeResponse
    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection) async throws -> BridgeResponse
    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection, acknowledgeSecurityWarnings: Bool) async throws -> BridgeResponse
    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection, acknowledgeSecurityWarnings: Bool, localMode: String?) async throws -> BridgeResponse
}

protocol DesktopCollectionCommanding: Sendable {
    func createCollection(displayName: String, skills: [CollectionSkillRef], enabledTargets: [String]) async throws -> BridgeResponse
    func mergeGroups(displayName: String, sourceIds: [String], enabledTargets: [String]) async throws -> BridgeResponse
    func restoreCollectionSources(collectionId: String) async throws -> BridgeResponse
    func restoreCollectionSources(collectionId: String, force: Bool) async throws -> BridgeResponse
}

protocol DesktopVirtualGroupCommanding: Sendable {
    func upsertVirtualGroup(_ input: VirtualGroupUpsertInput) async throws -> BridgeResponse
    func assignToVirtualGroup(
        groupId: String,
        sourceId: String?,
        leafId: String?,
        relativePath: String?,
        wholeSourceIds: [String]?,
        leafRefs: [VirtualGroupLeafRefPayload]?,
        explicitOriginLeafRefs: [VirtualGroupLeafRefPayload]?,
        includeExceptions: Bool?
    ) async throws -> BridgeResponse
    func dissolveVirtualGroup(groupId: String) async throws -> BridgeResponse
    func upgradeLegacyCollection(collectionId: String) async throws -> BridgeResponse
}

/// Composition-root transport. Feature modules depend only on their own
/// command interface above.
protocol DesktopCommandTransporting: DesktopSettingsCommanding, DesktopSourceMutationCommanding, DesktopSourceApplying, DesktopSkillDocumentCommanding, DesktopProjectCommanding, DesktopImportCommanding, DesktopCollectionCommanding, DesktopVirtualGroupCommanding {}

extension DesktopSettingsCommanding {
    func saveSettings(customTargets: [[String: String]], agentDisplayOrder: [String]) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func saveSettings(customTargets: [[String: String]], agentDisplayOrder: [String], skillRouter: [String: AnyCodable]?) async throws -> BridgeResponse {
        try await saveSettings(customTargets: customTargets, agentDisplayOrder: agentDisplayOrder)
    }
    func saveSettings(customTargets: [[String: String]], agentDisplayOrder: [String], skillRouter: [String: AnyCodable]?, targetStrategyOverrides: [String: [String: AnyCodable]]?) async throws -> BridgeResponse {
        try await saveSettings(customTargets: customTargets, agentDisplayOrder: agentDisplayOrder, skillRouter: skillRouter)
    }
    func saveSkillUpdateAutomation(enabled: Bool, mode: String, intervalMinutes: Int, updateRemovedSkills: Bool, updateChangedHere: Bool) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func portableSyncStatus() async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func setPortableSyncEnabled(_ enabled: Bool) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
}

extension DesktopSourceMutationCommanding {
    func adoptExternalSource(paths: [String], displayName: String?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func scanExternalCandidates(refresh: Bool) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func migrateExternalSkill(candidateId: String, targetIds: [String], strategyByTarget: [String: String], expectedContentHash: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func absorbLocalScanSkill(
        candidateId: String,
        expectedContentHash: String,
        targetIds: [String],
        commitStrategy: String?,
        autoTag: String?,
        matchedSourceId: String?,
        matchKind: String?,
        sourcePath: String?
    ) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func resolveLocalScanGroup(_ request: ResolveLocalScanGroupRequest) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func togglePinnedSource(sourceId: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func checkUpdates(sourceIds: [String]?, projectIds: [String]?, forceScan: Bool) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func updateSources(_ sourceIds: [String]?, onProgress: UpdateProgressHandler?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func renameSource(sourceId: String, displayName: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func relocateLocalSource(sourceId: String, newPath: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func detectLocalGitAssociations(sourceId: String?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func convertLocalSourcesToGit(gitLocator: String, localSourceIds: [String], existingGitSourceId: String?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func getAgentEffectiveView(agentId: String, scope: ProjectScopeSelection, sourceIds: [String]?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func copyAgentConfiguration(fromAgentId: String, toAgentId: String, scope: ProjectScopeSelection, sourceIds: [String]?, conflictPolicy: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func bulkSourceOperation(operation: String, sourceIds: [String], targetIds: [String]?, tagIds: [String]?, scope: ProjectScopeSelection?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
}

extension DesktopSourceApplying {
    func apply(sourceId: String, scope: ProjectScopeSelection, selectedLeafIds: [String], enabledTargets: [String], expectedUpdatedAt: String?) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func apply(sourceId: String, scope: ProjectScopeSelection, selectedLeafIds: [String], enabledTargets: [String], enabledTargetsByLeafId: [String: [String]]?, expectedUpdatedAt: String?) async throws -> BridgeResponse {
        try await apply(sourceId: sourceId, scope: scope, selectedLeafIds: selectedLeafIds, enabledTargets: enabledTargets, expectedUpdatedAt: expectedUpdatedAt)
    }
    func apply(sourceId: String, scope: ProjectScopeSelection, selectedLeafIds: [String], enabledTargets: [String], directLeafIdsByTarget: [String: [String]]?, expectedUpdatedAt: String?) async throws -> BridgeResponse {
        try await apply(sourceId: sourceId, scope: scope, selectedLeafIds: selectedLeafIds, enabledTargets: enabledTargets, expectedUpdatedAt: expectedUpdatedAt)
    }
}

extension DesktopSkillDocumentCommanding {
    func saveSkillDocument(sourceId: String, leafId: String, relativePath: String, openedContentHash: String, content: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
}

extension DesktopProjectCommanding {
    func upsertProject(projectId: String?, projectPath: String, title: String?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func forgetProject(projectId: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func selectProjectScope(_ scope: ProjectScopeSelection) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func projectScopeStatus(projectId: String) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func syncProjectScope(projectId: String, mode: String, includeWorktrees: Bool) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
    func setProjectSkillOverride(projectId: String, entries: [[String: String]], expectedPolicyUpdatedAt: String?) async throws -> BridgeResponse { throw BridgeClientError.invalidResponse }
}

extension DesktopImportCommanding {
    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String]) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }

    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode) async throws -> BridgeResponse {
        try await importSource(locator: locator, selectedSkills: selectedSkills, enabledTargets: enabledTargets)
    }

    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection) async throws -> BridgeResponse {
        try await importSource(locator: locator, selectedSkills: selectedSkills, enabledTargets: enabledTargets, skillSelectionMode: skillSelectionMode)
    }

    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection, acknowledgeSecurityWarnings: Bool) async throws -> BridgeResponse {
        try await importSource(locator: locator, selectedSkills: selectedSkills, enabledTargets: enabledTargets, skillSelectionMode: skillSelectionMode, scope: scope)
    }

    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection, acknowledgeSecurityWarnings: Bool, localMode: String?) async throws -> BridgeResponse {
        try await importSource(locator: locator, selectedSkills: selectedSkills, enabledTargets: enabledTargets, skillSelectionMode: skillSelectionMode, scope: scope, acknowledgeSecurityWarnings: acknowledgeSecurityWarnings)
    }

    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String]) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }

    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode) async throws -> BridgeResponse {
        try await commitImportSource(preparationId: preparationId, selectedSkills: selectedSkills, enabledTargets: enabledTargets)
    }

    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection) async throws -> BridgeResponse {
        try await commitImportSource(preparationId: preparationId, selectedSkills: selectedSkills, enabledTargets: enabledTargets, skillSelectionMode: skillSelectionMode)
    }

    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection, acknowledgeSecurityWarnings: Bool) async throws -> BridgeResponse {
        try await commitImportSource(preparationId: preparationId, selectedSkills: selectedSkills, enabledTargets: enabledTargets, skillSelectionMode: skillSelectionMode, scope: scope)
    }

    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String], skillSelectionMode: ImportSkillSelectionMode, scope: ProjectScopeSelection, acknowledgeSecurityWarnings: Bool, localMode: String?) async throws -> BridgeResponse {
        try await commitImportSource(preparationId: preparationId, selectedSkills: selectedSkills, enabledTargets: enabledTargets, skillSelectionMode: skillSelectionMode, scope: scope, acknowledgeSecurityWarnings: acknowledgeSecurityWarnings)
    }
}

extension DesktopCollectionCommanding {
    func createCollection(displayName: String, skills: [CollectionSkillRef], enabledTargets: [String]) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func mergeGroups(displayName: String, sourceIds: [String], enabledTargets: [String]) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func restoreCollectionSources(collectionId: String) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func restoreCollectionSources(collectionId: String, force: Bool) async throws -> BridgeResponse {
        try await restoreCollectionSources(collectionId: collectionId)
    }
}

extension DesktopVirtualGroupCommanding {
    func upsertVirtualGroup(_ input: VirtualGroupUpsertInput) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func assignToVirtualGroup(
        groupId: String,
        sourceId: String?,
        leafId: String?,
        relativePath: String?,
        wholeSourceIds: [String]?,
        leafRefs: [VirtualGroupLeafRefPayload]?,
        explicitOriginLeafRefs: [VirtualGroupLeafRefPayload]?,
        includeExceptions: Bool?
    ) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func dissolveVirtualGroup(groupId: String) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
    func upgradeLegacyCollection(collectionId: String) async throws -> BridgeResponse {
        throw BridgeClientError.invalidResponse
    }
}
