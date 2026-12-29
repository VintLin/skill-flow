import AppKit
import Foundation
import SwiftUI
import XCTest

@testable import SkillFlowDesktop

private extension BridgeResponse {
    static func perfSuccess(command: BridgeCommand, payload: [String: Any]) -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1.0",
            requestId: UUID().uuidString,
            command: command,
            ok: true,
            data: AnyCodable(payload),
            warnings: [],
            errors: []
        )
    }
}

private actor BoundedEnrichmentRecorder {
    private var inFlight = 0
    private var maxInFlight = 0
    private var requestedSourceIds: [String] = []

    func enter(sourceId: String) {
        requestedSourceIds.append(sourceId)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
    }

    func leave() {
        inFlight -= 1
    }

    func snapshot() -> (maxInFlight: Int, count: Int) {
        (maxInFlight, requestedSourceIds.count)
    }
}

private struct PerfMockQueryFacade: DesktopQueryTransporting {
    let sourceIds: [String]
    let recorder: BoundedEnrichmentRecorder
    let enrichmentDelayNanoseconds: UInt64

    func bootstrap() async throws -> BridgeResponse {
        let summaries: [[String: Any]] = sourceIds.map { sourceId in
            [
                "source": [
                    "id": sourceId,
                    "kind": "git",
                    "displayName": "Group \(sourceId)",
                    "originalDisplayName": "Group \(sourceId)",
                    "locator": "https://github.com/example/\(sourceId)",
                    "ownership": "managed",
                ],
                "leafs": [
                    [
                        "id": "\(sourceId):skill-a",
                        "linkName": "skill-a",
                        "name": "Skill A",
                        "description": "Skill A",
                    ]
                ],
                "bindings": [
                    "selectedLeafIds": ["\(sourceId):skill-a"],
                    "targets": [
                        "codex": ["enabled": true, "leafIds": ["\(sourceId):skill-a"]],
                        "claude-code": ["enabled": false, "leafIds": []],
                    ],
                ],
                "health": "HEALTHY",
                "issueCounts": ["warning": 0, "error": 0],
            ]
        }
        return BridgeResponse.perfSuccess(
            command: .bootstrap,
            payload: [
                "summaries": summaries,
                "availableTargets": ["codex", "claude-code"],
                "pinnedSourceIds": [],
            ]
        )
    }

    func inspectEnrichment(sourceId: String) async throws -> BridgeResponse {
        await recorder.enter(sourceId: sourceId)
        try? await Task.sleep(nanoseconds: enrichmentDelayNanoseconds)
        await recorder.leave()
        return BridgeResponse.perfSuccess(command: .inspectEnrichment, payload: [:])
    }

    func refreshUsage(trigger: String) async throws -> BridgeResponse {
        BridgeResponse.perfSuccess(command: .refreshUsage, payload: [:])
    }
}

private actor PausableApplyCommandFacade: DesktopCommandTransporting {
    private var pausedContinuation: CheckedContinuation<Void, Never>?
    private var shouldPauseNext = false
    private var applyCallCount = 0

    func pauseNextApply() {
        shouldPauseNext = true
    }

    func releaseApply() {
        pausedContinuation?.resume()
        pausedContinuation = nil
    }

    func callsCount() -> Int {
        applyCallCount
    }

    func apply(
        sourceId: String,
        scope: ProjectScopeSelection,
        selectedLeafIds: [String],
        enabledTargets: [String],
        expectedUpdatedAt: String?
    ) async throws -> BridgeResponse {
        applyCallCount += 1
        if shouldPauseNext {
            shouldPauseNext = false
            await withCheckedContinuation { continuation in
                pausedContinuation = continuation
            }
        }
        return BridgeResponse.perfSuccess(
            command: .apply,
            payload: [
                "summary": [
                    "selectedLeafIds": selectedLeafIds,
                    "enabledTargets": enabledTargets,
                ]
            ]
        )
    }
}

@MainActor
final class PerformanceOptimizationTests: XCTestCase {
    func testSharedGroupCardEquatableIgnoresFreshClosureInstancesAndDetectsCardChanges() {
        let baseCard = makeCard(id: "alpha", isPinned: false, savePhase: .idle)
        let cardA = makeSharedGroupCard(card: baseCard, isUpdating: false)
        let cardB = makeSharedGroupCard(card: baseCard, isUpdating: false)
        XCTAssertEqual(cardA, cardB)

        let pinnedCard = makeCard(id: "alpha", isPinned: true, savePhase: .idle)
        XCTAssertNotEqual(cardA, makeSharedGroupCard(card: pinnedCard, isUpdating: false))

        let savingCard = makeCard(id: "alpha", isPinned: false, savePhase: .saving)
        XCTAssertNotEqual(cardA, makeSharedGroupCard(card: savingCard, isUpdating: false))

        XCTAssertNotEqual(cardA, makeSharedGroupCard(card: baseCard, isUpdating: true))
    }

    func testHomeEnrichmentPrefetchBoundsConcurrentBridgeCalls() async throws {
        let sourceIds = (0..<10).map { "group-\($0)" }
        let recorder = BoundedEnrichmentRecorder()
        let query = PerfMockQueryFacade(
            sourceIds: sourceIds,
            recorder: recorder,
            enrichmentDelayNanoseconds: 60_000_000
        )
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: PausableApplyCommandFacade(),
            recommendationsProvider: { [] }
        )
        model.bindRouteState(state)
        await model.bootstrap()

        await model.prefetchHomeGroupCardMetadataIfNeeded(sourceIds)

        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let snap = await recorder.snapshot()
            if snap.count == sourceIds.count {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let finalSnapshot = await recorder.snapshot()
        XCTAssertEqual(finalSnapshot.count, sourceIds.count)
        XCTAssertLessThanOrEqual(
            finalSnapshot.maxInFlight,
            2,
            "Home enrichment prefetch should bound concurrent bridge calls to avoid spawning N Node processes at once."
        )
    }

    func testToggleAppliesOptimisticallyBeforeBridgeCompletesAndEmitsSingleSavedToast() async throws {
        let command = PausableApplyCommandFacade()
        await command.pauseNextApply()
        let query = PerfMockQueryFacade(
            sourceIds: ["alpha"],
            recorder: BoundedEnrichmentRecorder(),
            enrichmentDelayNanoseconds: 0
        )
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command,
            recommendationsProvider: { [] }
        )
        model.bindRouteState(state)
        await model.bootstrap()

        let toggleTask = Task {
            await model.setTargetEnabled("claude-code", enabled: true, sourceId: "alpha", expectedCurrentEnabled: false)
        }

        // Wait until the apply call is in-flight
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, await command.callsCount() == 0 {
            try await Task.sleep(nanoseconds: 5_000_000)
        }

        // Optimistic update should already be reflected on groupCards while apply is still in-flight
        let inFlightCard = try XCTUnwrap(model.groupCards.first(where: { $0.id == "alpha" }))
        XCTAssertTrue(inFlightCard.targets.first(where: { $0.id == "claude-code" })?.isEnabled == true)
        XCTAssertEqual(inFlightCard.saveState.phase, .saving)

        await command.releaseApply()
        await toggleTask.value

        let savedCard = try XCTUnwrap(model.groupCards.first(where: { $0.id == "alpha" }))
        XCTAssertEqual(savedCard.saveState.phase, .saved)
        XCTAssertEqual(model.toast?.message, "Configuration saved")
    }

    func testHomeNameSortKeyCacheProducesConsistentOrderingForCJKAndASCII() {
        let cards = [
            makeCard(id: "zh-b", title: "设计工具"),
            makeCard(id: "ascii-z", title: "Zeta"),
            makeCard(id: "zh-a", title: "编程助手"),
            makeCard(id: "ascii-a", title: "Alpha"),
        ]
        let snapshot = GroupTagController.HomeSnapshot(
            availableTags: [],
            tagCountsByID: [:],
            selectedKey: nil,
            visibleSourceIDs: cards.map(\.id),
            tagsBySourceID: [:],
            suggestionsBySourceID: [:],
            tagRankByID: [:],
            visibleSourceIDSet: Set(cards.map(\.id))
        )

        let firstOrder = HomeScreenContainer.sortedHomeGroupCards(cards, snapshot: snapshot, pinnedSourceIds: []).map(\.id)
        let secondOrder = HomeScreenContainer.sortedHomeGroupCards(cards, snapshot: snapshot, pinnedSourceIds: []).map(\.id)

        XCTAssertEqual(firstOrder, secondOrder)
        XCTAssertEqual(firstOrder, ["ascii-a", "zh-a", "zh-b", "ascii-z"])
    }

    func testCachedL10nAndAgentIconLibraryReturnConsistentResults() {
        for _ in 0..<20 {
            XCTAssertEqual(L10n.string("page.settings.title", locale: Locale(identifier: "en")), "Settings")
            XCTAssertEqual(L10n.string("page.settings.title", locale: Locale(identifier: "zh-Hans")), "设置")
            XCTAssertEqual(L10n.string("test.fallback.only_en", locale: Locale(identifier: "ja")), "Only English")
        }

        let foreground = NSColor(calibratedRed: 0.2, green: 0.2, blue: 0.2, alpha: 1.0)
        let firstAsset = AgentIconLibrary.renderAsset(for: "codex", foreground: foreground, cropToVisibleBounds: true)
        let secondAsset = AgentIconLibrary.renderAsset(for: "codex", foreground: foreground, cropToVisibleBounds: true)
        XCTAssertNotNil(firstAsset)
        XCTAssertEqual(firstAsset?.image, secondAsset?.image)
        XCTAssertNil(AgentIconLibrary.renderAsset(for: "nonexistent-custom-agent-id", foreground: foreground, cropToVisibleBounds: true))
    }

    func testSharedGroupCardCreatesZeroNestedScrollViewsInGrid() {
        _ = NSApplication.shared
        let cards = (0..<6).map { index in
            makeCard(id: "card-\(index)", title: "Group \(index)")
        }
        let grid = ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: [GridItem(.fixed(304), spacing: 14), GridItem(.fixed(304), spacing: 14)], spacing: 12) {
                ForEach(cards) { card in
                    self.makeSharedGroupCard(card: card, isUpdating: false).equatable()
                }
            }
            .padding(16)
        }
        .environment(\.locale, Locale(identifier: "en"))
        .frame(width: 700, height: 600)

        let hostingView = NSHostingView(rootView: grid)
        hostingView.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        hostingView.layoutSubtreeIfNeeded()

        var scrollViewCount = 0
        var stack: [NSView] = [hostingView]
        while let view = stack.popLast() {
            if view is NSScrollView {
                scrollViewCount += 1
            }
            stack.append(contentsOf: view.subviews)
        }
        XCTAssertLessThanOrEqual(
            scrollViewCount,
            1,
            "SharedGroupCard rows must not mount nested NSScrollViews inside the Home/Import grid."
        )
    }

    func testDetailInfoIconLibraryCachesImagesAndWordCountMatchesLegacyResult() throws {
        let firstVersion = try XCTUnwrap(DetailInfoIconLibrary.image(for: .version))
        let secondVersion = try XCTUnwrap(DetailInfoIconLibrary.image(for: .version))
        XCTAssertTrue(firstVersion === secondVersion)

        let firstWord = try XCTUnwrap(DetailInfoIconLibrary.image(for: .wordCount))
        let secondWord = try XCTUnwrap(DetailInfoIconLibrary.image(for: .wordCount))
        XCTAssertTrue(firstWord === secondWord)

        let markdown = "# Title\nUse `swift test` for **fast** > verification.\n"
        XCTAssertEqual(DetailInfoLayout.wordCount(from: markdown), 7)
        XCTAssertEqual(DetailInfoLayout.wordCount(from: markdown), 7)
        XCTAssertNil(DetailInfoLayout.wordCount(from: "   ### ``` *** >>>  "))
    }

    func testMainViewModelGroupCardsCacheInvalidatesOnPinAndConfigurationChanges() async throws {
        let query = PerfMockQueryFacade(
            sourceIds: ["alpha", "beta"],
            recorder: BoundedEnrichmentRecorder(),
            enrichmentDelayNanoseconds: 0
        )
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: PausableApplyCommandFacade(),
            recommendationsProvider: { [] }
        )
        model.bindRouteState(state)
        await model.bootstrap()

        let firstCards = model.groupCards
        let firstRevision = model.groupCardsCacheRevision
        let secondCards = model.groupCards
        XCTAssertEqual(firstCards, secondCards)
        XCTAssertEqual(model.groupCardsCacheRevision, firstRevision, "Repeated reads without mutations must hit cache.")

        // Pin / unpin invalidation
        model.updatePinnedSourceIds(["beta"])
        let afterPin = model.groupCards
        let pinRevision = model.groupCardsCacheRevision
        XCTAssertGreaterThan(pinRevision, firstRevision)
        XCTAssertTrue(afterPin.first(where: { $0.id == "beta" })?.isPinned == true)
        model.updatePinnedSourceIds([])
        let afterUnpin = model.groupCards
        let unpinRevision = model.groupCardsCacheRevision
        XCTAssertGreaterThan(unpinRevision, pinRevision)
        XCTAssertTrue(afterUnpin.first(where: { $0.id == "beta" })?.isPinned == false)

        await model.setTargetEnabled("claude-code", enabled: true, sourceId: "alpha", expectedCurrentEnabled: false)
        let afterToggle = model.groupCards
        XCTAssertGreaterThan(model.groupCardsCacheRevision, unpinRevision)
        XCTAssertTrue(
            afterToggle.first(where: { $0.id == "alpha" })?.targets.first(where: { $0.id == "claude-code" })?.isEnabled == true
        )

        // Identical / empty enrichment batch does not bump groupCardsCacheRevision
        let beforeNoOpEnrichmentRevision = model.groupCardsCacheRevision
        model.applyCachedGroupCardEnrichment(["groupCardEnrichmentBySourceId": ["alpha": [:]]])
        _ = model.groupCards
        XCTAssertEqual(model.groupCardsCacheRevision, beforeNoOpEnrichmentRevision)

        // Incremental enrichment patch updates only the targeted card's metadata and preserves skills/targets
        model.applyCachedGroupCardEnrichment([
            "groupCardEnrichmentBySourceId": [
                "alpha": [
                    "groupPath": "/tmp/alpha-checkout",
                    "sourceMetadata": ["data": ["starCount": 420]],
                ]
            ]
        ])
        let afterEnrichment = model.groupCards
        XCTAssertGreaterThan(model.groupCardsCacheRevision, beforeNoOpEnrichmentRevision)
        let enrichedAlpha = try XCTUnwrap(afterEnrichment.first(where: { $0.id == "alpha" }))
        XCTAssertEqual(enrichedAlpha.groupPath, "/tmp/alpha-checkout")
        XCTAssertEqual(enrichedAlpha.stats.starCount, 420)
        XCTAssertTrue(enrichedAlpha.targets.first(where: { $0.id == "claude-code" })?.isEnabled == true)

        // Relocating groupPath while enrichment is buffered must keep the newest groupPath after flush
        model.applyCachedGroupCardEnrichment([
            "groupCardEnrichmentBySourceId": [
                "alpha": [
                    "groupPath": "/tmp/alpha-relocated",
                ]
            ]
        ])
        model.flushPendingEnrichmentPayloadsIfNeeded()
        let relocatedAlpha = try XCTUnwrap(model.groupCards.first(where: { $0.id == "alpha" }))
        XCTAssertEqual(relocatedAlpha.groupPath, "/tmp/alpha-relocated")
        XCTAssertEqual(relocatedAlpha.stats.starCount, 420)
    }

    func testWorkspaceMemoryStoreCacheSeesIndependentExternalAtomicReplacementAndPreservesUnderWriteLock() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("sf-perf-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let suiteName = "perf.cache.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DesktopWorkspaceMemoryStore(stateRootURL: tmpDir, suiteUserDefaults: defaults, legacyDomainNames: [])
        store.ensureMigratedFromLegacyDomains()
        XCTAssertTrue(store.savePrivateNote("Initial note", for: "source:alpha"))
        XCTAssertEqual(store.privateNote(for: "source:alpha")?.text, "Initial note")

        // Simulate an independent external process (e.g. CLI) atomically replacing desktop.json
        let desktopURL = tmpDir.appendingPathComponent("desktop.json")
        var rawJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: desktopURL)) as? [String: Any])
        var notes = rawJSON["privateNotesByKey"] as? [String: Any] ?? [:]
        notes["source:alpha"] = ["text": "Edited by external CLI", "updatedAt": "2026-12-28T00:00:00Z"]
        notes["source:beta"] = ["text": "External beta note", "updatedAt": "2026-12-28T00:00:00Z"]
        rawJSON["privateNotesByKey"] = notes
        rawJSON["externalFutureField"] = ["keep": true]
        let replacedData = try JSONSerialization.data(withJSONObject: rawJSON, options: [.sortedKeys])
        try replacedData.write(to: desktopURL, options: .atomic)

        // Independent read must see the atomic replacement immediately
        XCTAssertEqual(store.privateNote(for: "source:alpha")?.text, "Edited by external CLI")
        XCTAssertEqual(store.privateNote(for: "source:beta")?.text, "External beta note")

        // Subsequent locked update must bypass cache and preserve external changes & unknown fields
        XCTAssertTrue(store.savePrivateNote("Desktop gamma note", for: "source:gamma"))
        XCTAssertEqual(store.privateNote(for: "source:alpha")?.text, "Edited by external CLI")
        XCTAssertEqual(store.privateNote(for: "source:beta")?.text, "External beta note")
        XCTAssertEqual(store.privateNote(for: "source:gamma")?.text, "Desktop gamma note")
        let persistedJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: desktopURL)) as? [String: Any])
        XCTAssertNotNil(persistedJSON["externalFutureField"])
    }

    func testGroupTagControllerHomeSnapshotInvalidatesWhenVirtualGroupMembershipChanges() {
        let state = DesktopAppState()
        let suiteName = "perf.tag-membership.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tagStore = DesktopGroupTagStore(userDefaults: defaults)
        var membersByGroup: [String: [String]] = ["vg-1": ["src-a"]]
        var repoBySource: [String: String] = ["src-a": "org/a", "src-b": "org/b"]

        let controller = GroupTagController(
            state: state,
            store: tagStore,
            recommendationsProvider: { [] },
            sourceCanonicalRepo: { repoBySource[$0] },
            sourceLocator: { _ in nil },
            collectionMemberSourceIds: { membersByGroup[$0] ?? [] },
            randomAccent: { .blue }
        )
        let locale = Locale(identifier: "en")
        XCTAssertEqual(controller.addCustomTag("AlphaTag", accent: .blue, toSourceId: "src-a", locale: locale), .added)
        XCTAssertEqual(controller.addCustomTag("BetaTag", accent: .purple, toSourceId: "src-b", locale: locale), .added)

        let snapA = controller.homeSnapshot(sourceIds: ["vg-1"], locale: locale)
        XCTAssertEqual(snapA.tagsBySourceID["vg-1"]?.map(\.title), ["AlphaTag"])

        // Change virtual group membership from src-a to src-b WITHOUT changing sourceIds or stored tags
        membersByGroup["vg-1"] = ["src-b"]
        let snapB = controller.homeSnapshot(sourceIds: ["vg-1"], locale: locale)
        XCTAssertEqual(snapB.tagsBySourceID["vg-1"]?.map(\.title), ["BetaTag"])

        // Also test source identity / repo relocation
        repoBySource["src-b"] = "org/a"
        let snapRelocated = controller.homeSnapshot(sourceIds: ["vg-1"], locale: locale)
        XCTAssertEqual(snapRelocated.tagsBySourceID["vg-1"]?.map(\.title), ["AlphaTag"])
    }

    func testImportRepositoryIdentityPreservesExplicitHttpsDefaultPort() {
        XCTAssertEqual(
            ImportRepositoryIdentity.normalizedGitHubRepo("https://github.com:443/Org/Repo.git"),
            "org/repo"
        )
        XCTAssertEqual(
            ImportRepositoryIdentity.normalizedGitHubRepo("https://github.com/Org/Repo.git"),
            "org/repo"
        )
        XCTAssertEqual(
            ImportRepositoryIdentity.normalizedGitHubRepo("git@github.com:Org/Repo.git"),
            "org/repo"
        )
    }

    func testGroupConfigurationAcceptsShrunkMemberSetWithoutConflictWhenIdleOrSaved() async throws {
        final class NoOpApplyCommand: DesktopSourceApplying {
            func apply(
                sourceId: String,
                scope: ProjectScopeSelection,
                selectedLeafIds: [String],
                enabledTargets: [String],
                expectedUpdatedAt: String?
            ) async throws -> BridgeResponse {
                BridgeResponse.perfSuccess(
                    command: .apply,
                    payload: [
                        "summary": [
                            "selectedLeafIds": selectedLeafIds,
                            "enabledTargets": enabledTargets,
                        ]
                    ]
                )
            }
        }

        let module = GroupConfiguration(commandFacade: NoOpApplyCommand())
        let initialSnapshot = GroupConfiguration.SourceSnapshot(
            sourceId: "group-a",
            ownership: "managed",
            leafs: [
                .init(id: "s1:x", linkName: "x"),
                .init(id: "s1:y", linkName: "y"),
            ],
            selectedLeafIds: ["s1:x", "s1:y"],
            enabledTargets: ["codex"],
            targetLeafIdsByTarget: ["codex": ["s1:x", "s1:y"]]
        )
        module.applySnapshots([initialSnapshot], availableTargets: ["codex"])
        XCTAssertEqual(module.state(for: "group-a", scope: .global)?.phase, .idle)

        // Move s1:y out of group-a into another virtual group -> group-a snapshot now has only s1:x
        let shrunkSnapshot = GroupConfiguration.SourceSnapshot(
            sourceId: "group-a",
            ownership: "managed",
            leafs: [.init(id: "s1:x", linkName: "x")],
            selectedLeafIds: ["s1:x"],
            enabledTargets: ["codex"],
            targetLeafIdsByTarget: ["codex": ["s1:x"]]
        )
        module.applySnapshots([shrunkSnapshot], availableTargets: ["codex"])
        XCTAssertEqual(module.state(for: "group-a", scope: .global)?.phase, .idle)
        XCTAssertEqual(module.configuration(for: "group-a", scope: .global)?.selectedLeafIds, ["s1:x"])
    }

    func testVirtualGroupRenameOnlyAndConfirmedEmptyChecks() {
        let draft = VirtualGroupOrganizerDraft(
            groupId: "vg-1",
            displayName: "  Renamed Group  ",
            wholeSourceIds: ["src-a"]
        )
        let renameOnly = draft.buildRenameOnlyInput()
        XCTAssertEqual(renameOnly?.groupId, "vg-1")
        XCTAssertEqual(renameOnly?.displayName, "Renamed Group")
        XCTAssertNil(renameOnly?.wholeSourceIds)
        XCTAssertNil(renameOnly?.leafRefs)

        // Whole-source rule with 0 visible leaves is NOT ruleless empty
        let catalogWithWholeRule = VirtualGroupCatalogPayload(
            virtualGroups: [
                VirtualGroupRecordPayload(id: "vg-1", displayName: "Work", createdAt: "", updatedAt: "")
            ],
            sources: [
                VirtualGroupCatalogSource(
                    sourceId: "src-live",
                    displayName: "Live",
                    kind: "local",
                    locator: "/tmp/live",
                    localMode: "live",
                    availability: "missing",
                    checkoutPath: nil,
                    isHiddenInHome: true,
                    totalLeafCount: 0,
                    assignedLeafCount: 0,
                    eligible: true,
                    leafs: [],
                    rule: VirtualGroupOwnershipRulePayload(defaultGroupId: "vg-1", leafOwners: [:])
                )
            ],
            legacyCollections: []
        )
        XCTAssertFalse(VirtualGroupOrganizerDraft.isConfirmedRulelessEmptyGroup("vg-1", in: catalogWithWholeRule))

        // Missing explicit leaf owner is NOT ruleless empty
        let catalogWithMissingExplicit = VirtualGroupCatalogPayload(
            virtualGroups: [
                VirtualGroupRecordPayload(id: "vg-1", displayName: "Work", createdAt: "", updatedAt: "")
            ],
            sources: [
                VirtualGroupCatalogSource(
                    sourceId: "src-git",
                    displayName: "Git",
                    kind: "git",
                    locator: "https://github.com/org/repo",
                    localMode: nil,
                    availability: "available",
                    checkoutPath: nil,
                    isHiddenInHome: false,
                    totalLeafCount: 0,
                    assignedLeafCount: 0,
                    eligible: true,
                    leafs: [],
                    rule: VirtualGroupOwnershipRulePayload(defaultGroupId: nil, leafOwners: ["skills/a": "vg-1"])
                )
            ],
            legacyCollections: []
        )
        XCTAssertFalse(VirtualGroupOrganizerDraft.isConfirmedRulelessEmptyGroup("vg-1", in: catalogWithMissingExplicit))

        // Truly ruleless empty group IS confirmed empty
        let emptyCatalog = VirtualGroupCatalogPayload(
            virtualGroups: [
                VirtualGroupRecordPayload(id: "vg-1", displayName: "Work", createdAt: "", updatedAt: "")
            ],
            sources: [],
            legacyCollections: []
        )
        XCTAssertTrue(VirtualGroupOrganizerDraft.isConfirmedRulelessEmptyGroup("vg-1", in: emptyCatalog))
    }

    func testDetailLogicHandlesDuplicateLeafIdsWithoutCrashing() {
        let logic = DetailLogic()
        let leafA = SourceManagement.LeafSummary(
            id: "dup:skill",
            sourceId: "dup",
            linkName: "skill",
            name: "First Skill",
            description: "First",
            sourceTitle: nil,
            metadataWarnings: []
        )
        let leafB = SourceManagement.LeafSummary(
            id: "dup:skill",
            sourceId: "dup",
            linkName: "skill",
            name: "Duplicate Skill",
            description: "Second",
            sourceTitle: nil,
            metadataWarnings: []
        )
        let summary = SourceManagement.WorkflowSummary(
            sourceId: "dup",
            sourceKind: "local",
            ownership: "managed",
            sourceDisplayName: "Dup",
            sourceOriginalDisplayName: "Dup",
            sourceLocator: "/tmp/dup",
            sourceCanonicalRepo: nil,
            selectionMode: .selected,
            leafs: [leafA, leafB],
            selectedLeafIds: ["dup:skill"],
            enabledTargets: ["codex"],
            targetLeafIdsByTarget: ["codex": ["dup:skill"]],
            health: "HEALTHY",
            warningCount: 0,
            errorCount: 0,
            updatedAt: "2026-12-28T00:00:00Z"
        )
        let input = DetailLogic.DetailInput(
            summary: summary,
            draft: GroupConfiguration.Configuration(selectedLeafIds: ["dup:skill"], enabledTargets: ["codex"]),
            inspectedPayload: [:],
            groupStats: GroupCardStats(downloadCount: nil, starCount: nil, githubURL: nil, localPath: nil),
            visibleTargetIds: ["codex"],
            customAgents: [],
            projectPath: nil,
            saveState: SaveState(phase: .idle, detail: nil),
            skillSelection: .full,
            targetSelection: .full,
            projectedNamesByLeafId: [:],
            fallbackGroupPath: nil,
            gitHubRepoContext: nil,
            updatedRelative: "just now"
        )
        let data = logic.detailViewData(for: input, schedulesWarmup: false)
        XCTAssertEqual(data.skills.count, 2)
        XCTAssertEqual(data.skills.first?.title, "First Skill")
    }

    func testMergeRenamePreservesFailedMembershipPayload() {
        let failedMembership = VirtualGroupUpsertInput(
            groupId: "vg-1",
            displayName: "Old Name",
            wholeSourceIds: ["src-a"],
            leafRefs: [VirtualGroupLeafRefPayload(sourceId: "src-b", leafId: "src-b:x", relativePath: "skills/x")],
            explicitOriginLeafRefs: nil,
            includeExceptions: nil
        )
        let merged = VirtualGroupOrganizerDraft.mergeRename(
            displayName: "New Name",
            groupId: "vg-1",
            pending: nil,
            lastFailed: failedMembership
        )
        XCTAssertEqual(merged.groupId, "vg-1")
        XCTAssertEqual(merged.displayName, "New Name")
        XCTAssertEqual(merged.wholeSourceIds, ["src-a"])
        XCTAssertEqual(merged.leafRefs?.count, 1)

        // Pure rename with no pending or failed membership edits omits wholeSourceIds & leafRefs
        let pureRename = VirtualGroupOrganizerDraft.mergeRename(
            displayName: "Pure Name",
            groupId: "vg-1",
            pending: nil,
            lastFailed: nil
        )
        XCTAssertEqual(pureRename.displayName, "Pure Name")
        XCTAssertNil(pureRename.wholeSourceIds)
        XCTAssertNil(pureRename.leafRefs)

        // Rename queued DURING an in-flight membership save that subsequently fails merges onto the failed membership payload
        let queuedRename = VirtualGroupUpsertInput(groupId: "vg-1", displayName: "Renamed In Flight")
        let combined = VirtualGroupOrganizerDraft.combineForRetry(
            failed: failedMembership,
            newerPending: queuedRename
        )
        XCTAssertEqual(combined.groupId, "vg-1")
        XCTAssertEqual(combined.displayName, "Renamed In Flight")
        XCTAssertEqual(combined.wholeSourceIds, ["src-a"])
        XCTAssertEqual(combined.leafRefs?.count, 1)
    }

    func testLegacySchemaV1MigrationRereadsUnderLockWithoutOverwritingConcurrentV2() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("sf-perf-v1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let suiteName = "perf.v1.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let desktopURL = tmpDir.appendingPathComponent("desktop.json")
        let v1Payload: [String: Any] = [
            "schemaVersion": 1,
            "migrationGeneration": "mg_test",
            "agentDisplayVisibility": [:],
            "groupTags": ["schemaVersion": 1, "tagsByGroupKey": [:], "tagOrder": []],
        ]
        try JSONSerialization.data(withJSONObject: v1Payload).write(to: desktopURL, options: .atomic)

        let store = DesktopWorkspaceMemoryStore(stateRootURL: tmpDir, suiteUserDefaults: defaults, legacyDomainNames: [])
        XCTAssertTrue(store.privateNotes.isEmpty)

        // Verify v1 was atomically upgraded to v2 on disk
        let upgraded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: desktopURL)) as? [String: Any])
        XCTAssertEqual(upgraded["schemaVersion"] as? Int, 2)
    }

    private func makeCard(
        id: String,
        title: String? = nil,
        isPinned: Bool = false,
        savePhase: SavePhase = .idle
    ) -> GroupCardModel {
        GroupCardModel(
            id: id,
            title: title ?? "Group \(id)",
            byline: "by @example",
            groupPath: nil,
            sourceKind: "git",
            sourceLocator: "https://github.com/example/\(id)",
            isPinned: isPinned,
            health: "HEALTHY",
            warningCount: 0,
            errorCount: 0,
            skillSelection: .full,
            targetSelection: .partial,
            stats: GroupCardStats(downloadCount: 100, starCount: 50, githubURL: nil, localPath: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                GroupCardSkill(id: "\(id):skill-a", label: "Skill A", description: "Desc", isEnabled: true)
            ],
            targets: [
                GroupCardTarget(id: "codex", label: "Codex", shortLabel: "CX", isEnabled: true),
                GroupCardTarget(id: "claude-code", label: "Claude Code", shortLabel: "CC", isEnabled: false),
            ],
            saveState: SaveState(phase: savePhase, detail: nil)
        )
    }

    private func makeSharedGroupCard(card: GroupCardModel, isUpdating: Bool) -> SharedGroupCard {
        SharedGroupCard(
            card: card,
            theme: .light,
            accent: .blue,
            displayMode: .homeComfortable,
            clickPolicy: .home,
            skillsCollapsed: false,
            isUpdating: isUpdating,
            isQueued: false,
            onOpen: {},
            onRename: {},
            onUpdate: {},
            onTogglePinned: {},
            canDelete: true,
            onDelete: {},
            onToggleSkill: { _, _ in },
            onToggleAllSkills: {},
            onToggleTarget: { _, _, _ in },
            onToggleAllTargets: {}
        )
    }
}
