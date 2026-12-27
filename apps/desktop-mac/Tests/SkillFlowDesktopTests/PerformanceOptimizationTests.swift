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

        await model.setTargetEnabled("claude-code", enabled: true, sourceId: "alpha", expectedCurrentEnabled: false)
        let afterToggle = model.groupCards
        XCTAssertGreaterThan(model.groupCardsCacheRevision, firstRevision)
        XCTAssertTrue(
            afterToggle.first(where: { $0.id == "alpha" })?.targets.first(where: { $0.id == "claude-code" })?.isEnabled == true
        )
    }

    func testWorkspaceMemoryStoreCacheSeesExternalDiskUpdates() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("sf-perf-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let suiteName = "perf.cache.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let storeA = DesktopWorkspaceMemoryStore(stateRootURL: tmpDir, suiteUserDefaults: defaults, legacyDomainNames: [])
        storeA.ensureMigratedFromLegacyDomains()
        XCTAssertNil(storeA.privateNote(for: "source:alpha"))

        let storeB = DesktopWorkspaceMemoryStore(stateRootURL: tmpDir, suiteUserDefaults: defaults, legacyDomainNames: [])
        XCTAssertTrue(storeB.savePrivateNote("Cached note", for: "source:alpha"))
        XCTAssertEqual(storeA.privateNote(for: "source:alpha")?.text, "Cached note")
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
