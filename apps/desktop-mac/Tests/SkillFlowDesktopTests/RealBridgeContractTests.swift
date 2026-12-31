import Foundation
import XCTest

@testable import SkillFlowDesktop

final class RealBridgeContractTests: XCTestCase {
    private var tempRootURL: URL!
    private var savedEnvironment: [String: String?] = [:]
    private var userDefaultsSuiteName: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let helperURL = try Self.locateBuiltDesktopBridgeURL()

        tempRootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-real-bridge-contract-\(UUID().uuidString)", isDirectory: true)
        let tempHomeURL = tempRootURL.appendingPathComponent("home", isDirectory: true)
        let tempStateRootURL = tempHomeURL.appendingPathComponent(".skillflow", isDirectory: true)
        try FileManager.default.createDirectory(at: tempStateRootURL, withIntermediateDirectories: true)

        for relativeTargetDir in [".claude/skills", ".codex/skills", ".cursor/skills"] {
            try FileManager.default.createDirectory(
                at: tempHomeURL.appendingPathComponent(relativeTargetDir, isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        let keys = [
            "HOME",
            "SKILL_FLOW_HOME",
            "SKILL_FLOW_STATE_ROOT",
            "SKILL_FLOW_DESKTOP_HELPER_OVERRIDE",
        ]
        for key in keys {
            if let existing = ProcessInfo.processInfo.environment[key] {
                savedEnvironment[key] = existing
            } else {
                savedEnvironment[key] = .some(nil)
            }
        }

        setenv("HOME", tempHomeURL.path, 1)
        setenv("SKILL_FLOW_HOME", tempHomeURL.path, 1)
        setenv("SKILL_FLOW_STATE_ROOT", tempStateRootURL.path, 1)
        setenv("SKILL_FLOW_DESKTOP_HELPER_OVERRIDE", helperURL.path, 1)

        userDefaultsSuiteName = "skillflow-real-bridge-contract-\(UUID().uuidString)"
        UserDefaults.standard.set(DesktopLanguage.en.rawValue, forKey: DesktopLanguage.storageKey)
    }

    override func tearDownWithError() throws {
        for (key, value) in savedEnvironment {
            if let value {
                setenv(key, value, 1)
            } else {
                unsetenv(key)
            }
        }
        savedEnvironment.removeAll()

        if let userDefaultsSuiteName {
            UserDefaults(suiteName: userDefaultsSuiteName)?.removePersistentDomain(forName: userDefaultsSuiteName)
            self.userDefaultsSuiteName = nil
        }

        if let tempRootURL {
            try? FileManager.default.removeItem(at: tempRootURL)
            self.tempRootURL = nil
        }
        try super.tearDownWithError()
    }

    @MainActor
    func testLivePreviewImportAndRelocateThroughHelper() async throws {
        let client = BridgeClient()
        let source = try createLocalSkillGroupFixture()
        let preview = try await client.previewImportSource(locator: source.path, localMode: "live")
        let metadata = try BridgePayloadDecoder.decode(SourceSummaryPayload.self, from: preview)
        XCTAssertEqual(metadata.localMode, "live")
        XCTAssertEqual(metadata.availability, "available")
        let imported = try await client.importSource(
            locator: source.path, selectedSkills: [], enabledTargets: [],
            skillSelectionMode: .all, localMode: "live"
        )
        let sourceId = try XCTUnwrap((imported.data?.value as? [String: Any])?["sourceId"] as? String)
        let moved = tempRootURL.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: source, to: moved)
        let response = try await client.relocateLocalSource(sourceId: sourceId, newPath: moved.path)
        let result = try BridgePayloadDecoder.decode(RelocateLocalSourcePayload.self, from: response)
        XCTAssertEqual(result.availability, "available")
        XCTAssertEqual(result.leafIds.count, 2)
        XCTAssertNotNil(result.workspace)
    }

    @MainActor
    func testCacheReviewClearsOnlyConfirmedMetadataAndReloadsThroughHelper() async throws {
        let root = tempRootURL.appendingPathComponent("home/.skillflow")
        let catalog = root.appendingPathComponent("catalog")
        let objects = catalog.appendingPathComponent("update-checks/git-objects")
        let legacy = root.appendingPathComponent("source/git/.check-1234567-12345678-1234-4123-8123-123456789abc")
        for directory in [legacy, objects] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: directory.appendingPathComponent("file"))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: directory.path)
        }
        let metadata = catalog.appendingPathComponent("source-metadata.json")
        try Data("{}".utf8).write(to: metadata)

        let cache = SettingsViewModel(state: DesktopAppState(), cacheClient: BridgeClient()).cacheMaintenance
        await cache.load(selectEligible: true)
        XCTAssertEqual(cache.groupsToClear, [.metadata])
        XCTAssertTrue(FileManager.default.fileExists(atPath: metadata.path))
        cache.selectedLegacyPaths = [legacy.path, objects.path]
        XCTAssertEqual(cache.legacyURLs.map(\.path), [legacy.path])

        try Data("{ }".utf8).write(to: metadata)
        await cache.clearSelected()
        guard case .failed(.changed) = cache.phase else { return XCTFail("Expected a stale plan rejection") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: metadata.path))
        await cache.load()
        cache.selectedGroups = [.metadata]
        await cache.clearSelected()

        XCTAssertEqual(cache.receipt?.removed, 1)
        XCTAssertEqual(cache.receipt?.removedBytes, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: metadata.path))
        guard case .preview(let refreshed) = cache.phase else { return XCTFail("Expected a fresh preview") }
        XCTAssertEqual(refreshed.eligibleBytes, 0)
        XCTAssertEqual(refreshed.legacy.map(\.path), [legacy.path])
        XCTAssertTrue(refreshed.entries.contains { $0.disposition == .protected && $0.path == objects.path })
        for directory in [legacy, objects] {
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("file")), Data("keep".utf8))
        }
    }

    @MainActor
    func testRealPortableSyncBridgeRoundTrip() async throws {
        let client = BridgeClient()
        let gateway = BridgePortableSyncGateway(client: client)
        let enabled = try await client.setPortableSyncEnabled(true)
        XCTAssertTrue(try BridgePayloadDecoder.decode(PortableSyncStatusPayload.self, from: enabled).enabled)
        let exported = try await gateway.exportPortableState()
        XCTAssertNotNil(exported.files["manifest-meta.json"])
        let outcome = try await gateway.reconcileRemoteBundle(files: exported.files)
        XCTAssertEqual(outcome.mergedContentDigest, exported.contentDigest)
        let pending = try await client.portableSyncStatus()
        XCTAssertNil(try BridgePayloadDecoder.decode(PortableSyncStatusPayload.self, from: pending).lastSyncedContentDigest)
        try await gateway.confirmSyncCommit(expectedDigest: outcome.mergedContentDigest, revision: outcome.revision)
        let status = try await client.portableSyncStatus()
        XCTAssertEqual(try BridgePayloadDecoder.decode(PortableSyncStatusPayload.self, from: status).lastSyncedContentDigest, exported.contentDigest)
    }

    @MainActor
    func testRealBridgeBootstrapListApplyInspectAndEnrichmentContracts() async throws {
        let localSourceDir = try createLocalSkillGroupFixture()
        let bridgeClient = BridgeClient()

        // 1. Seed a real managed local source through the actual desktop-bridge.js process.
        let importResponse = try await bridgeClient.importSource(
            locator: localSourceDir.path,
            selectedSkills: [],
            enabledTargets: ["claude-code"],
            skillSelectionMode: .all
        )
        XCTAssertTrue(importResponse.ok)
        let importData = try XCTUnwrap(importResponse.data?.value as? [String: Any])
        XCTAssertEqual(importData["status"] as? String, "ready")
        let sourceId = try XCTUnwrap(importData["sourceId"] as? String)
        XCTAssertFalse(sourceId.isEmpty)

        // 2. Verify real `list` and `bootstrap` emit enabled-only `bindings.targets`
        //    (disabled targets like `codex` and `cursor` are omitted from `bindings.targets`).
        let listResponse = try await bridgeClient.list()
        XCTAssertTrue(listResponse.ok)
        let listData = try XCTUnwrap(listResponse.data?.value as? [String: Any])
        let availableTargets = Set(listData["availableTargets"] as? [String] ?? [])
        XCTAssertTrue(availableTargets.isSuperset(of: ["claude-code", "codex", "cursor"]))

        let listSummaries = try XCTUnwrap(listData["summaries"] as? [[String: Any]])
        let seededSummary = try XCTUnwrap(listSummaries.first {
            (($0["source"] as? [String: Any])?["id"] as? String) == sourceId
        })
        let summaryBindings = try XCTUnwrap(seededSummary["bindings"] as? [String: Any])
        let summaryTargets = try XCTUnwrap(summaryBindings["targets"] as? [String: Any])
        XCTAssertEqual(Set(summaryTargets.keys), ["claude-code"])
        XCTAssertNil(summaryTargets["codex"])
        XCTAssertNil(summaryTargets["cursor"])

        // 3. Bootstrap MainViewModel against the real bridge and verify single-agent
        //    enable/disable and select-all/deselect-all work end-to-end.
        let defaults = try XCTUnwrap(UserDefaults(suiteName: userDefaultsSuiteName))
        let workspaceMemory = DesktopWorkspaceMemoryStore(userDefaults: defaults, legacyDomainNames: [])
        let settingsStore = DesktopSettingsStore(userDefaults: defaults, workspaceMemory: workspaceMemory)
        let appState = DesktopAppState()
        appState.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map { pref in
            AgentDisplayPreference(
                targetId: pref.targetId,
                isVisible: ["claude-code", "codex", "cursor"].contains(pref.targetId),
                sortOrder: pref.sortOrder
            )
        }

        let model = MainViewModel(bridgeClient: bridgeClient, settingsStore: settingsStore)
        model.bindRouteState(appState)
        await model.bootstrap()
        await waitUntilImportScanSettles(model)

        guard case .ready = model.loadState else {
            return XCTFail("Expected MainViewModel loadState to be .ready after real bootstrap, got \(model.loadState)")
        }
        XCTAssertTrue(model.sourceIds.contains(sourceId))
        XCTAssertEqual(Set(model.visibleTargets.map(\.id)), ["claude-code", "codex", "cursor"])
        XCTAssertEqual(model.draft(for: sourceId)?.enabledTargets, ["claude-code"])
        XCTAssertEqual(model.skillSelectionState(sourceId: sourceId), .full)

        // Single-agent enable (`codex`) against real `bindings.targets` (enabled-only)
        await model.setTargetEnabled("codex", enabled: true, sourceId: sourceId, expectedCurrentEnabled: false)
        XCTAssertEqual(model.saveState(for: sourceId).phase, .saved)
        XCTAssertEqual(Set(model.draft(for: sourceId)?.enabledTargets ?? []), ["claude-code", "codex"])

        // Single-agent disable (`codex`)
        await model.setTargetEnabled("codex", enabled: false, sourceId: sourceId, expectedCurrentEnabled: true)
        XCTAssertEqual(model.saveState(for: sourceId).phase, .saved)
        XCTAssertEqual(model.draft(for: sourceId)?.enabledTargets, ["claude-code"])

        // Select-all targets
        await model.toggleAllTargets(sourceId: sourceId)
        XCTAssertEqual(model.saveState(for: sourceId).phase, .saved)
        XCTAssertEqual(model.targetSelectionState(sourceId: sourceId), .full)
        XCTAssertEqual(Set(model.draft(for: sourceId)?.enabledTargets ?? []), ["claude-code", "codex", "cursor"])

        // Deselect-all targets
        await model.toggleAllTargets(sourceId: sourceId)
        XCTAssertEqual(model.saveState(for: sourceId).phase, .saved)
        XCTAssertEqual(model.targetSelectionState(sourceId: sourceId), .empty)
        XCTAssertEqual(model.draft(for: sourceId)?.enabledTargets, [])

        // Deselect-all / select-all skills
        await model.toggleAllSkills(sourceId: sourceId)
        XCTAssertEqual(model.saveState(for: sourceId).phase, .saved)
        XCTAssertEqual(model.skillSelectionState(sourceId: sourceId), .empty)

        await model.toggleAllSkills(sourceId: sourceId)
        XCTAssertEqual(model.saveState(for: sourceId).phase, .saved)
        XCTAssertEqual(model.skillSelectionState(sourceId: sourceId), .full)

        // 4. Verify real `apply` response shape (`draft` + nested `summary`) directly
        //    and through GroupConfiguration.
        let leafIds = try XCTUnwrap(model.summary(for: sourceId)?.leafs.map(\.id))
        XCTAssertEqual(leafIds.count, 2)
        let directApply = try await bridgeClient.apply(
            sourceId: sourceId,
            scope: .global,
            selectedLeafIds: leafIds,
            enabledTargets: ["claude-code", "cursor"]
        )
        XCTAssertTrue(directApply.ok)
        let applyData = try XCTUnwrap(directApply.data?.value as? [String: Any])
        let applyDraft = try XCTUnwrap(applyData["draft"] as? [String: Any])
        XCTAssertEqual(Set(applyDraft["enabledTargets"] as? [String] ?? []), ["claude-code", "cursor"])
        XCTAssertEqual(Set(applyDraft["selectedLeafIds"] as? [String] ?? []), Set(leafIds))

        let applySummary = try XCTUnwrap(applyData["summary"] as? [String: Any])
        XCTAssertNil(applySummary["selectedLeafIds"], "Real backend summary is nested WorkflowSummary without top-level selectedLeafIds")
        XCTAssertNil(applySummary["enabledTargets"], "Real backend summary is nested WorkflowSummary without top-level enabledTargets")
        XCTAssertNotNil(applySummary["bindings"] as? [String: Any])

        // Verify GroupConfiguration consumes real `apply` response shape cleanly.
        let configModule = GroupConfiguration(commandFacade: bridgeClient)
        let summaryForSnapshot = try XCTUnwrap(model.summary(for: sourceId))
        configModule.applySnapshots([GroupConfiguration.SourceSnapshot(summary: summaryForSnapshot)], availableTargets: availableTargets)
        configModule.edit(sourceId: sourceId, scope: .global, intent: .setTarget(identifier: "codex", enabled: true))
        await configModule.waitForSettled(sourceId: sourceId, scope: .global)
        XCTAssertEqual(configModule.state(for: sourceId, scope: .global)?.phase, .saved)
        XCTAssertTrue(configModule.configuration(for: sourceId, scope: .global)?.enabledTargets.contains("codex") == true)

        // Refresh list after direct BridgeClient mutations and verify state stays consistent.
        await model.refreshList()
        XCTAssertTrue(model.draft(for: sourceId)?.enabledTargets.contains("codex") == true)

        // 5. Verify real `inspect` and `inspect-enrichment` payloads decode cleanly
        //    through MainViewModel and DetailLogic.
        await model.selectSource(sourceId)
        XCTAssertTrue(model.hasFreshDetailProjection(for: sourceId))

        let enrichmentResponse = try await bridgeClient.inspectEnrichment(sourceId: sourceId)
        XCTAssertTrue(enrichmentResponse.ok)
        let enrichmentData = try XCTUnwrap(enrichmentResponse.data?.value as? [String: Any])
        let sourceMetadata = try XCTUnwrap(enrichmentData["sourceMetadata"] as? [String: Any])
        XCTAssertEqual(sourceMetadata["status"] as? String, "unsupported")

        let detail = try XCTUnwrap(model.detailViewData(for: sourceId))
        XCTAssertEqual(detail.sourceId, sourceId)
        XCTAssertEqual(Set(detail.skills.map(\.title)), ["alpha-skill", "beta-skill"])
        XCTAssertEqual(Set(detail.targets.map(\.id)), ["claude-code", "codex", "cursor"])
        XCTAssertNotNil(detail.groupPath)
    }

    @MainActor
    func testRealBridgeScanExternalCandidatesAndOwnershipPreservation() async throws {
        let externalSkillDir = tempRootURL
            .appendingPathComponent("home/.codex/skills/external-unmanaged", isDirectory: true)
        try FileManager.default.createDirectory(at: externalSkillDir, withIntermediateDirectories: true)
        try """
        ---
        name: external-unmanaged
        description: Unmanaged external skill fixture.
        ---

        # external-unmanaged
        """.write(
            to: externalSkillDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )

        let defaults = try XCTUnwrap(UserDefaults(suiteName: userDefaultsSuiteName))
        let workspaceMemory = DesktopWorkspaceMemoryStore(userDefaults: defaults, legacyDomainNames: [])
        let settingsStore = DesktopSettingsStore(userDefaults: defaults, workspaceMemory: workspaceMemory)
        let appState = DesktopAppState()
        let bridgeClient = BridgeClient()
        let model = MainViewModel(bridgeClient: bridgeClient, settingsStore: settingsStore)
        model.bindRouteState(appState)

        await model.bootstrap()
        await waitUntilImportScanSettles(model)

        XCTAssertTrue(model.externalSkillCandidates.contains(where: { $0.displayName == "external-unmanaged" }))

        // Calling refreshList() / rescanLocalDiscovery() must preserve scanned externalCandidates
        // even though `list` does not emit `externalCandidates`.
        await model.rescanLocalDiscovery()
        XCTAssertTrue(model.externalSkillCandidates.contains(where: { $0.displayName == "external-unmanaged" }))

        // Adopting the external skill marks its WorkflowSummary ownership as "external",
        // which GroupConfiguration must surface as .readOnly after refreshList().
        let adoptResponse = try await bridgeClient.adoptExternalSource(paths: [externalSkillDir.path], displayName: nil)
        XCTAssertTrue(adoptResponse.ok)

        await model.refreshList()
        let adoptData = try XCTUnwrap(adoptResponse.data?.value as? [String: Any])
        let adoptManifest = try XCTUnwrap(adoptData["manifest"] as? [String: Any])
        let adoptedSourceId = try XCTUnwrap(adoptManifest["id"] as? String)
        let adoptedSummary = try XCTUnwrap(model.summary(for: adoptedSourceId))
        XCTAssertEqual(adoptedSummary.ownership, "external")
        await model.setTargetEnabled("claude-code", enabled: true, sourceId: adoptedSummary.sourceId)
        XCTAssertEqual(model.saveState(for: adoptedSummary.sourceId).phase, .readOnly)
    }

    @MainActor
    private func waitUntilImportScanSettles(_ model: MainViewModel) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if model.localImportScanPhase != .loading && model.localImportScanPhase != .idle {
                return
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    private func createLocalSkillGroupFixture() throws -> URL {
        let groupDir = tempRootURL.appendingPathComponent("local-skills", isDirectory: true)
        let skills: [(dir: String, description: String)] = [
            ("alpha-skill", "Alpha skill for contract verification."),
            ("beta-skill", "Beta skill for contract verification."),
        ]
        for skill in skills {
            let skillDir = groupDir.appendingPathComponent(skill.dir, isDirectory: true)
            try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
            let skillMarkdown = """
            ---
            name: \(skill.dir)
            description: \(skill.description)
            ---

            # \(skill.dir)

            \(skill.description)
            """
            try skillMarkdown.write(
                to: skillDir.appendingPathComponent("SKILL.md"),
                atomically: true,
                encoding: .utf8
            )
        }
        return groupDir
    }

    private static func locateBuiltDesktopBridgeURL() throws -> URL {
        let fileManager = FileManager.default
        let searchRoots = [
            URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true),
            URL(fileURLWithPath: #filePath).deletingLastPathComponent(),
        ]
        for root in searchRoots {
            var directory = root
            for _ in 0..<12 {
                let candidate = directory.appendingPathComponent("apps/cli/dist/desktop-bridge.js")
                if fileManager.fileExists(atPath: candidate.path) {
                    return candidate
                }
                let parent = directory.deletingLastPathComponent()
                if parent.path == directory.path {
                    break
                }
                directory = parent
            }
        }
        throw XCTSkip("apps/cli/dist/desktop-bridge.js is not built. Run 'npm run build' before running RealBridgeContractTests.")
    }
}
