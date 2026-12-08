import Foundation
import Observation
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class MainViewModelSelectionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UserDefaults.standard.set(DesktopLanguage.en.rawValue, forKey: DesktopLanguage.storageKey)
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            MainViewModel.currentDateProvider = Date.init
        }
        UserDefaults.standard.set(DesktopLanguage.en.rawValue, forKey: DesktopLanguage.storageKey)
        super.tearDown()
    }

    func testSelectionFallbackTriStateAndGroupSourceIds() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        XCTAssertEqual(model.visibleTargets.map(\.id), ["claude-code", "cursor"])
        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .partial)
        XCTAssertEqual(model.skillSelectionState(sourceId: "beta"), .empty)
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .partial)
        XCTAssertEqual(model.selectedGroupSourceIds, ["alpha", "beta"])
        XCTAssertTrue(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertFalse(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
        XCTAssertFalse(model.isSkillEnabled("beta-a", sourceId: "beta"))
        XCTAssertFalse(model.isSkillEnabled("beta-b", sourceId: "beta"))

        await model.toggleAllSkills(sourceId: "alpha")
        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .full)
        await model.toggleAllSkills(sourceId: "alpha")
        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .empty)
        XCTAssertFalse(model.isSkillEnabled("alpha-a", sourceId: "alpha"))

        await model.setSkillEnabled("alpha-b", enabled: true, sourceId: "alpha")
        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .partial)
        XCTAssertTrue(model.isSkillEnabled("alpha-b", sourceId: "alpha"))

        await model.toggleAllTargets(sourceId: "alpha")
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .full)
        await model.toggleAllTargets(sourceId: "alpha")
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .empty)
    }

    func testBootstrapRebuildsDraftWithAllSelectionModeUsingAllSummaryLeafIds() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.selectionMode = "all"
        state.sources["alpha"]?.selectedLeafIds = []
        state.sources["alpha"]?.enabledTargets = ["claude-code"]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()

        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .full)
        XCTAssertTrue(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertTrue(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
    }

    func testBootstrapRebuildsDraftWithSelectedSelectionModeUsingExplicitSelectedLeafIds() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.selectionMode = "selected"
        state.sources["alpha"]?.selectedLeafIds = ["alpha-b"]
        state.sources["alpha"]?.enabledTargets = ["claude-code", "cursor"]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()

        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .partial)
        XCTAssertFalse(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertTrue(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
    }

    func testBootstrapSchedulesUsageRefreshAfterTheWorkspaceBecomesReady() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)
        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)

        await model.bootstrap()

        guard case .ready = model.loadState else {
            return XCTFail("Expected workspace to become ready before background usage refresh")
        }
        try await fixture.waitForLoggedRequest(command: "refresh-usage")
        let refreshRequest = fixture.loggedRequests().last { $0.command == "refresh-usage" }
        XCTAssertEqual(refreshRequest?.payload?["trigger"]?.value as? String, "bootstrap")
    }

    func testHomeStatusAndSourceFilterDefaultsAreAvailable() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.kind = "git"
        state.sources["beta"]?.kind = "local"
        state.sources["beta"]?.locator = "~/skills/beta"
        state.pinnedSourceIds = ["beta"]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        XCTAssertEqual(appState.view.selectedHomeStatusFilterId, "all")
        XCTAssertEqual(appState.view.selectedHomeSourceTypeFilterId, "all")
        XCTAssertEqual(appState.view.expandedHomeSidebarSectionIds.sorted(), [])
        XCTAssertEqual(model.groupCards.first(where: { $0.id == "alpha" })?.sourceKind, "git")
        XCTAssertEqual(model.groupCards.first(where: { $0.id == "beta" })?.sourceKind, "local")
        XCTAssertEqual(model.groupCards.first(where: { $0.id == "beta" })?.sourceLocator, "~/skills/beta")
        XCTAssertEqual(model.groupCards.first(where: { $0.id == "beta" })?.isPinned, true)
    }

    func testSourceCanonicalRepoNormalizesOnlyGitHubRepoMetadata() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.canonicalRepo = nil
        state.sources["alpha"]?.originLocator = "/Users/example/local-skills"
        state.sources["alpha"]?.locator = "/Users/example/local-skills"
        state.sources["beta"]?.canonicalRepo = nil
        state.sources["beta"]?.originLocator = "https://github.com/Anthropics/Skills.git"
        state.sources["beta"]?.locator = "/Users/example/cache/skills"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()

        XCTAssertNil(model.sourceCanonicalRepo(for: "alpha"))
        XCTAssertEqual(model.sourceCanonicalRepo(for: "beta"), "anthropics/skills")
        XCTAssertEqual(model.sourceLocator(for: "alpha"), "/Users/example/local-skills")
    }

    func testVisibleTargetsFollowSettingsOrderAndVisibility() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let state = DesktopAppState()
        state.settings.agentDisplayPreferences = [
            AgentDisplayPreference(targetId: "cursor", isVisible: true, sortOrder: 0),
            AgentDisplayPreference(targetId: "claude-code", isVisible: false, sortOrder: 1),
        ]

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()
        await model.selectSource("alpha")
        try await fixture.waitForDetailHydration(model, sourceId: "alpha")

        XCTAssertEqual(model.visibleTargets.map(\.id), ["cursor"])
        XCTAssertEqual(model.groupCards.first?.targets.map(\.id), ["cursor"])
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.targets.map(\.id), ["cursor"])
    }

    func testSingleTargetToggleWorksWhenBackendBindingsOnlyIncludeEnabledTargets() async throws {
        let fixture = try TestFixture.install()
        var fixtureState = TestFixture.State.baseline
        fixtureState.omitDisabledBindingsTargets = true
        fixtureState.availableTargets = ["codex", "antigravity", "claude-code", "grok-build"]
        fixtureState.sources["ego-browser"] = TestFixture.SourceState(
            kind: "local",
            displayName: "ego-browser",
            locator: "/Applications/ego lite.app/Resources/ego-skills/ego-browser",
            starCount: nil,
            metadataStatus: "ready",
            metadataProvider: "local",
            metadataReasonCode: nil,
            health: "ACTIVE",
            updatedAt: "2026-12-07T07:00:52.612Z",
            leafs: [
                TestFixture.LeafState(
                    id: "ego-browser:.",
                    linkName: "ego-browser",
                    name: "ego-browser",
                    description: "Browser automation skill.",
                    metadataWarnings: []
                )
            ],
            selectedLeafIds: [],
            enabledTargets: ["claude-code"],
            targetLeafIdsByTarget: ["claude-code": ["ego-browser:."]],
            applyFailures: []
        )
        fixtureState.sources["ego-browser"]?.selectionMode = "all"
        try fixture.reset(state: fixtureState)

        let appState = DesktopAppState()
        appState.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map {
            AgentDisplayPreference(
                targetId: $0.targetId,
                isVisible: ["codex", "antigravity", "grok-build"].contains($0.targetId),
                sortOrder: $0.sortOrder
            )
        }

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        // 1. Turning ON a single visible target when only hidden claude-code was initially enabled must succeed.
        await model.setTargetEnabled("codex", enabled: true, sourceId: "ego-browser", expectedCurrentEnabled: false)
        XCTAssertEqual(model.saveState(for: "ego-browser").phase, .saved)
        XCTAssertEqual(
            model.groupCards.first(where: { $0.id == "ego-browser" })?.targets.first(where: { $0.id == "codex" })?.isEnabled,
            true
        )

        // 2. Turning OFF that single target must also succeed.
        await model.setTargetEnabled("codex", enabled: false, sourceId: "ego-browser", expectedCurrentEnabled: true)
        XCTAssertEqual(model.saveState(for: "ego-browser").phase, .saved)
        XCTAssertEqual(
            model.groupCards.first(where: { $0.id == "ego-browser" })?.targets.first(where: { $0.id == "codex" })?.isEnabled,
            false
        )

        // 3. Selecting all targets and then turning OFF a single visible target must also succeed.
        await model.toggleAllTargets(sourceId: "ego-browser")
        XCTAssertEqual(model.saveState(for: "ego-browser").phase, .saved)
        await model.setTargetEnabled("antigravity", enabled: false, sourceId: "ego-browser", expectedCurrentEnabled: true)
        XCTAssertEqual(model.saveState(for: "ego-browser").phase, .saved)
        XCTAssertEqual(
            model.groupCards.first(where: { $0.id == "ego-browser" })?.targets.first(where: { $0.id == "antigravity" })?.isEnabled,
            false
        )
        XCTAssertEqual(
            model.groupCards.first(where: { $0.id == "ego-browser" })?.targets.first(where: { $0.id == "codex" })?.isEnabled,
            true
        )
    }

    func testImportPageInstalledCardPreservesHiddenTargetsAndResolvesPreviewSkillIds() async throws {
        let fixture = try TestFixture.install()
        var fixtureState = TestFixture.State.baseline
        fixtureState.omitDisabledBindingsTargets = true
        fixtureState.availableTargets = ["codex", "antigravity", "claude-code", "grok-build"]
        fixtureState.sources["devops-tools"] = TestFixture.SourceState(
            kind: "github",
            displayName: "DevOps Tools",
            locator: "https://github.com/acme/devops-tools",
            canonicalRepo: "acme/devops-tools",
            starCount: 42,
            metadataStatus: "ready",
            metadataProvider: "github",
            metadataReasonCode: nil,
            health: "ACTIVE",
            updatedAt: "2026-12-07T07:00:52.612Z",
            leafs: [
                TestFixture.LeafState(
                    id: "devops-tools:plugins/devops/skills/disk-hygiene",
                    linkName: "disk-hygiene",
                    name: "Disk Hygiene",
                    description: "Clean up disks.",
                    metadataWarnings: []
                ),
                TestFixture.LeafState(
                    id: "devops-tools:plugins/devops/skills/session-recovery",
                    linkName: "session-recovery",
                    name: "Session Recovery",
                    description: "Recover sessions.",
                    metadataWarnings: []
                ),
            ],
            selectedLeafIds: [
                "devops-tools:plugins/devops/skills/disk-hygiene",
                "devops-tools:plugins/devops/skills/session-recovery",
            ],
            enabledTargets: ["claude-code"],
            targetLeafIdsByTarget: [
                "claude-code": [
                    "devops-tools:plugins/devops/skills/disk-hygiene",
                    "devops-tools:plugins/devops/skills/session-recovery",
                ]
            ],
            applyFailures: []
        )
        try fixture.reset(state: fixtureState)

        let appState = DesktopAppState()
        appState.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map {
            AgentDisplayPreference(
                targetId: $0.targetId,
                isVisible: ["codex", "antigravity", "grok-build"].contains($0.targetId),
                sortOrder: $0.sortOrder
            )
        }

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        let container = ImportScreenContainer(
            state: appState,
            mainViewModel: model
        )

        let installedCard = ImportViewModel.Card(
            id: "acme/devops-tools",
            title: "DevOps Tools",
            locator: "https://github.com/acme/devops-tools",
            canonicalRepo: "acme/devops-tools",
            isInstalledLocally: true,
            aliases: [],
            summary: "",
            subtitle: "acme/devops-tools",
            stats: .init(skillCount: 3, downloadCount: nil, starCount: 42, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(
                    id: "skill_disk_hygiene",
                    title: "Disk Hygiene",
                    summary: "",
                    selectedByDefault: true,
                    selection: .init(
                        uiId: "skill_disk_hygiene",
                        selector: .repoPath("plugins/devops/skills/disk-hygiene")
                    )
                ),
                .init(
                    id: "skill_session_recovery",
                    title: "Session Recovery",
                    summary: "",
                    selectedByDefault: true,
                    selection: .init(
                        uiId: "skill_session_recovery",
                        selector: .repoPath("plugins/devops/skills/session-recovery")
                    )
                ),
                .init(
                    id: "skill_new_upstream_only",
                    title: "New Upstream Skill",
                    summary: "",
                    selectedByDefault: false,
                    selection: .init(
                        uiId: "skill_new_upstream_only",
                        selector: .repoPath("plugins/devops/skills/new-upstream-only")
                    )
                ),
            ],
            targets: [
                .init(id: "codex", selectedByDefault: false),
                .init(id: "antigravity", selectedByDefault: false),
                .init(id: "grok-build", selectedByDefault: false),
            ]
        )

        func waitSettled() async {
            let deadline = ContinuousClock.now + .seconds(2)
            while ContinuousClock.now < deadline {
                let phase = model.saveState(for: "devops-tools").phase
                if phase != .saving && phase != .pending {
                    return
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        // 1. Enabling a single visible target must preserve hidden claude-code and not conflict on preview skill uiIds.
        container.setTarget("codex", enabled: true, for: installedCard)
        await waitSettled()
        XCTAssertEqual(model.saveState(for: "devops-tools").phase, .saved)
        XCTAssertEqual(model.draft(for: "devops-tools")?.enabledTargets, ["claude-code", "codex"])

        // 2. Toggling all visible targets on the Import page must also preserve hidden claude-code.
        container.toggleAllTargets(for: installedCard)
        await waitSettled()
        XCTAssertEqual(model.saveState(for: "devops-tools").phase, .saved)
        XCTAssertEqual(model.draft(for: "devops-tools")?.enabledTargets, ["antigravity", "claude-code", "codex", "grok-build"])

        // 3. Toggling a single skill using its preview uiId must resolve to the installed leafId and save cleanly.
        container.setSkill("skill_session_recovery", enabled: false, for: installedCard)
        await waitSettled()
        XCTAssertEqual(model.saveState(for: "devops-tools").phase, .saved)
        XCTAssertEqual(model.draft(for: "devops-tools")?.selectedLeafIds, ["devops-tools:plugins/devops/skills/disk-hygiene"])
    }

    func testImportPageTargetIdsFollowSettingsVisibility() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let state = DesktopAppState()
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map {
            AgentDisplayPreference(targetId: $0.targetId, isVisible: $0.targetId == "cursor", sortOrder: $0.sortOrder)
        }

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()

        XCTAssertEqual(model.importPageTargetIds, ["cursor"])
    }

    func testImportPageTargetIdsExcludeUndetectedBuiltInTargets() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let state = DesktopAppState()
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences()

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()

        XCTAssertEqual(model.importPageTargetIds, ["claude-code", "cursor"])
    }

    func testVisibleTargetsFallbackWhenNoAgentsAreDetected() async throws {
        let fixture = try TestFixture.install()
        var fixtureState = TestFixture.State.baseline
        fixtureState.availableTargets = []
        fixtureState.sources["alpha"]?.enabledTargets = []
        fixtureState.sources["alpha"]?.targetLeafIdsByTarget = [:]
        try fixture.reset(state: fixtureState)

        let state = DesktopAppState()
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map {
            AgentDisplayPreference(
                targetId: $0.targetId,
                isVisible: ["codex", "zcode"].contains($0.targetId),
                sortOrder: $0.sortOrder
            )
        }

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()

        XCTAssertEqual(model.visibleTargets.map(\.id), ["codex", "zcode"])
        XCTAssertEqual(model.groupCards.first?.targets.map(\.id), ["codex", "zcode"])
    }

    func testRefreshListUpdatesDetectedTargetsFromListPayload() async throws {
        let fixture = try TestFixture.install()
        var fixtureState = TestFixture.State.baseline
        fixtureState.availableTargets = []
        fixtureState.sources["alpha"]?.enabledTargets = []
        fixtureState.sources["alpha"]?.targetLeafIdsByTarget = [:]
        try fixture.reset(state: fixtureState)

        let state = DesktopAppState()
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map {
            AgentDisplayPreference(
                targetId: $0.targetId,
                isVisible: ["codex", "zcode"].contains($0.targetId),
                sortOrder: $0.sortOrder
            )
        }

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()

        fixtureState.availableTargets = ["codex", "zcode"]
        try fixture.reset(state: fixtureState)
        await model.refreshList()

        XCTAssertEqual(model.detectedTargetIdsForSettings, ["codex", "zcode"])
        XCTAssertEqual(model.visibleTargets.map(\.id), ["codex", "zcode"])
    }

    func testRefreshListRemovesStaleDetectedTargetsFromListPayload() async throws {
        let fixture = try TestFixture.install()
        var fixtureState = TestFixture.State.baseline
        fixtureState.availableTargets = ["codex", "zcode"]
        fixtureState.sources["alpha"]?.enabledTargets = []
        fixtureState.sources["alpha"]?.targetLeafIdsByTarget = [:]
        try fixture.reset(state: fixtureState)

        let state = DesktopAppState()
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map {
            AgentDisplayPreference(
                targetId: $0.targetId,
                isVisible: ["codex", "zcode"].contains($0.targetId),
                sortOrder: $0.sortOrder
            )
        }

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()

        fixtureState.availableTargets = ["zcode"]
        try fixture.reset(state: fixtureState)
        await model.refreshList()

        XCTAssertEqual(model.detectedTargetIdsForSettings, ["zcode"])
        XCTAssertEqual(model.visibleTargets.map(\.id), ["zcode"])
    }

    func testHomeVisibleTargetsIncludeAllDetectedBeyondTen() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.availableTargets = AgentDisplayCatalog.defaultTargetOrder
        try fixture.reset(state: state)

        let model = MainViewModel(bridgeClient: BridgeClient())
        let appState = DesktopAppState()
        model.bindRouteState(appState)
        await model.bootstrap()

        XCTAssertTrue(model.visibleTargets.map(\.id).contains("trae"))
        XCTAssertTrue(model.visibleTargets.map(\.id).contains("trae-cn"))
        XCTAssertTrue(model.visibleTargets.map(\.id).contains("zcode"))
        XCTAssertTrue(model.visibleTargets.map(\.id).contains("hermes-agent"))
        XCTAssertTrue(model.visibleTargets.map(\.id).contains("antigravity"))
    }

    func testCustomAgentsRemainVisibleInGroupCardsWithoutDetection() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let state = DesktopAppState()
        state.settings.customAgents = [
            CustomAgentDefinition(
                id: "my-agent",
                name: "My Agent",
                globalPath: "/Users/test/.my-agent/skills",
                projectPathTemplate: ".my-agent/skills",
                strategy: "copy",
                createdAt: "2026-04-08T00:00:00.000Z",
                updatedAt: "2026-04-08T01:00:00.000Z"
            )
        ]
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.normalize(
            [
                AgentDisplayPreference(targetId: "my-agent", isVisible: true, sortOrder: 0),
                AgentDisplayPreference(targetId: "claude-code", isVisible: true, sortOrder: 1),
            ],
            customAgents: state.settings.customAgents
        )

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()

        XCTAssertEqual(model.visibleTargets.prefix(2).map(\.id), ["my-agent", "claude-code"])
        XCTAssertEqual(model.groupCards.first?.targets.prefix(2).map(\.id), ["my-agent", "claude-code"])
    }

    func testAgentFilterOptionsCountEnabledTargetsAcrossGroupCards() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["beta"]?.enabledTargets = ["cursor"]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()

        XCTAssertEqual(
            model.homeAgentFilterOptions,
            [
                HomeAgentFilterOption(id: "claude-code", label: "Claude Code", enabledGroupCount: 1),
                HomeAgentFilterOption(id: "cursor", label: "Cursor", enabledGroupCount: 1),
            ]
        )
    }

    @MainActor
    func testHomeStatusAndSourceTypeFilterOptionsCountGroupCards() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["beta"]?.kind = "local"
        state.sources["beta"]?.locator = "~/skills/beta"
        state.pinnedSourceIds = ["beta"]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()

        XCTAssertEqual(
            model.homeStatusFilterOptions,
            [
                HomeSidebarFilterOption(id: "all", count: 2),
                HomeSidebarFilterOption(id: "pinned", count: 1),
            ]
        )
        XCTAssertEqual(
            model.homeSourceTypeFilterOptions,
            [
                HomeSidebarFilterOption(id: "all", count: 2),
                HomeSidebarFilterOption(id: "local", count: 1),
                HomeSidebarFilterOption(id: "remote", count: 1),
                HomeSidebarFilterOption(id: "collection", count: 0),
            ]
        )
    }

    func testRemoteHomeSourceWithLocalCheckoutPathDoesNotCountAsLocal() {
        let card = GroupCardModel(
            id: "remote",
            title: "RemoteHub",
            byline: nil,
            groupPath: "/Users/example/.skill-flow/cache/remote",
            sourceKind: "clawhub",
            sourceLocator: "https://github.com/acme/remote-hub",
            isPinned: false,
            health: "HEALTHY",
            warningCount: 0,
            errorCount: 0,
            skillSelection: .empty,
            targetSelection: .empty,
            stats: GroupCardStats(
                downloadCount: nil,
                starCount: nil,
                githubURL: "https://github.com/acme/remote-hub",
                localPath: "/Users/example/.skill-flow/cache/remote"
            ),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: [],
            saveState: SaveState(phase: .idle, detail: nil)
        )

        XCTAssertFalse(MainViewModel.isLocalHomeSource(card))
        XCTAssertTrue(MainViewModel.isRemoteHomeSource(card))
    }

    func testSelectedAgentFilterNarrowsHomeGroupCards() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["beta"]?.enabledTargets = ["cursor"]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        XCTAssertEqual(model.filteredHomeGroupCards(locale: Locale(identifier: "en")).map(\.id), ["alpha", "beta"])

        model.setSelectedHomeAgentFilter("cursor")

        XCTAssertEqual(appState.view.selectedHomeAgentFilterId, "cursor")
        XCTAssertEqual(model.selectedHomeAgentFilterId, "cursor")
        XCTAssertEqual(model.filteredHomeGroupCards(locale: Locale(identifier: "en")).map(\.id), ["beta"])
    }

    @MainActor
    func testSelectedStatusAndSourceTypeFiltersIntersectWithAgentFilter() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.kind = "collection"
        state.sources["alpha"]?.locator = "collection:alpha"
        state.sources["alpha"]?.enabledTargets = ["claude-code"]
        state.sources["beta"]?.kind = "local"
        state.sources["beta"]?.locator = "~/skills/beta"
        state.sources["beta"]?.enabledTargets = ["cursor"]
        state.pinnedSourceIds = ["beta"]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        XCTAssertEqual(model.filteredHomeGroupCards(locale: Locale(identifier: "zh-Hans")).map(\.id), ["beta", "alpha"])

        model.setSelectedHomeStatusFilter("pinned")
        XCTAssertEqual(model.filteredHomeGroupCards(locale: Locale(identifier: "zh-Hans")).map(\.id), ["beta"])

        model.setSelectedHomeSourceTypeFilter("remote")
        XCTAssertEqual(model.filteredHomeGroupCards(locale: Locale(identifier: "zh-Hans")).map(\.id), [])

        model.setSelectedHomeSourceTypeFilter("local")
        model.setSelectedHomeAgentFilter("cursor")
        XCTAssertEqual(model.filteredHomeGroupCards(locale: Locale(identifier: "zh-Hans")).map(\.id), ["beta"])

        model.setSelectedHomeStatusFilter("all")
        model.setSelectedHomeSourceTypeFilter("collection")
        XCTAssertEqual(model.filteredHomeGroupCards(locale: Locale(identifier: "zh-Hans")).map(\.id), [])

        model.setSelectedHomeAgentFilter("claude-code")
        XCTAssertEqual(model.filteredHomeGroupCards(locale: Locale(identifier: "zh-Hans")).map(\.id), ["alpha"])
    }

    func testAgentFilterReconcileClearsStaleSelectedId() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        model.setSelectedHomeAgentFilter("missing-agent")
        XCTAssertEqual(appState.view.selectedHomeAgentFilterId, "missing-agent")

        model.reconcileHomeAgentFilter()

        XCTAssertNil(appState.view.selectedHomeAgentFilterId)
        XCTAssertNil(model.selectedHomeAgentFilterId)
    }

    func testHomeContainerProjectionAppliesTagAndAgentFilterWithoutClearingStaleSelection() async throws {
        let fixture = try TestFixture.install()
        var fixtureState = TestFixture.State.baseline
        fixtureState.sources["beta"]?.enabledTargets = ["cursor"]
        try fixture.reset(state: fixtureState)

        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let userDefaults = UserDefaults(suiteName: "MainViewModelSelectionTests-\(UUID().uuidString)")!
        let groupTagController = GroupTagController(
            state: appState,
            store: DesktopGroupTagStore(userDefaults: userDefaults),
            recommendationsProvider: { [] },
            sourceCanonicalRepo: { _ in nil },
            sourceLocator: { _ in nil },
            randomAccent: { .blue }
        )
        let settingsViewModel = SettingsViewModel(
            state: appState,
            store: DesktopSettingsStore(userDefaults: userDefaults),
            commandFacade: nil
        )
        let importContainer = ImportScreenContainer(
            state: appState,
            mainViewModel: model,
            recommendationsProvider: { [] }
        )
        let detailContainer = DetailScreenContainer(
            state: appState,
            groupTagController: groupTagController,
            detailSnapshot: { [weak model] sourceId in
                model?.detailSnapshot(for: sourceId)
            }
        )
        let container = HomeScreenContainer(
            state: appState,
            mainViewModel: model,
            groupTagController: groupTagController,
            settingsViewModel: settingsViewModel,
            importContainer: importContainer,
            detailContainer: detailContainer
        )
        await model.bootstrap()

        appState.groupTags.tagCollection.tagsByGroupKey = [
            "source:alpha": [GroupTagPreference(title: "shared", accentRawValue: DesktopAccentColor.blue.rawValue)],
            "source:beta": [GroupTagPreference(title: "shared", accentRawValue: DesktopAccentColor.green.rawValue)]
        ]
        appState.groupTags.selectedHomeFilterKey = "custom:shared"
        model.setSelectedHomeAgentFilter("cursor")

        let snapshot = container.homeTagSnapshot(locale: Locale(identifier: "en"))

        XCTAssertEqual(
            container.visibleGroupCards(from: model.groupCards, snapshot: snapshot).map(\.id),
            ["beta"]
        )

        model.setSelectedHomeAgentFilter("missing-agent")

        XCTAssertEqual(
            container.visibleGroupCards(from: model.groupCards, snapshot: snapshot).map(\.id),
            ["alpha", "beta"]
        )
        XCTAssertEqual(appState.view.selectedHomeAgentFilterId, "missing-agent")
    }

    @MainActor
    func testHomeSidebarSectionExpansionTogglesThroughContainer() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let userDefaults = UserDefaults(suiteName: "HomeSidebarSectionExpansion-\(UUID().uuidString)")!
        let groupTagController = GroupTagController(
            state: appState,
            store: DesktopGroupTagStore(userDefaults: userDefaults),
            recommendationsProvider: { [] },
            sourceCanonicalRepo: { _ in nil },
            sourceLocator: { _ in nil },
            randomAccent: { .blue }
        )
        let settingsViewModel = SettingsViewModel(
            state: appState,
            store: DesktopSettingsStore(userDefaults: userDefaults),
            commandFacade: nil
        )
        let importContainer = ImportScreenContainer(
            state: appState,
            mainViewModel: model,
            recommendationsProvider: { [] }
        )
        let detailContainer = DetailScreenContainer(
            state: appState,
            groupTagController: groupTagController,
            detailSnapshot: { [weak model] sourceId in model?.detailSnapshot(for: sourceId) }
        )
        let container = HomeScreenContainer(
            state: appState,
            mainViewModel: model,
            groupTagController: groupTagController,
            settingsViewModel: settingsViewModel,
            importContainer: importContainer,
            detailContainer: detailContainer
        )

        XCTAssertFalse(container.isHomeSidebarSectionExpanded("status"))
        XCTAssertFalse(container.isHomeSidebarSectionExpanded("sourceType"))
        XCTAssertFalse(container.isHomeSidebarSectionExpanded("tags"))

        container.toggleHomeSidebarSection("tags")
        XCTAssertTrue(container.isHomeSidebarSectionExpanded("tags"))

        container.toggleHomeSidebarSection("status")
        XCTAssertTrue(container.isHomeSidebarSectionExpanded("status"))
    }

    func testSaveFailureRetainsLatestDesiredEdit() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .failureBaseline)

        let model = try await fixture.makeModel()

        await model.setTargetEnabled("cursor", enabled: true)
        XCTAssertEqual(model.saveState(for: "alpha").phase, .failed)
        XCTAssertEqual(model.saveState(for: "alpha").detail, "Primary cause: missing leaf mapping")
        XCTAssertTrue(model.isTargetEnabled("cursor"))
        XCTAssertEqual(model.toast?.style, .error)
    }

    func testRefreshListReconcilesExistingDraftsWithServerSummary() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        XCTAssertTrue(model.isTargetEnabled("claude-code"))

        var state = TestFixture.State.baseline
        state.sources["alpha"]?.enabledTargets = []
        state.sources["alpha"]?.selectedLeafIds = []
        try fixture.reset(state: state)

        await model.refreshList()

        XCTAssertFalse(model.isTargetEnabled("claude-code"))
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .empty)
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.enabledTargetCount, 0)
    }

    func testUpdateSourceRefreshesActiveDetailWithAddedSkillLocalContentMetricAndFileTree() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.updateResponseIncludesWorkspace = true
        let addedSkill = TestFixture.LeafState(
            id: "alpha-c",
            linkName: "audit",
            name: "audit",
            description: "Short summary.",
            metadataWarnings: []
        )
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.updatedAt = "2026-03-27T00:00:00Z"
        updatedAlpha.leafs.append(addedSkill)
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [addedSkill.id],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let addedSkillDocument = """
        # Audit Kit

        This full local document includes unmistakable body content.

        ## Workflow

        Inspect prepare publish verify.

        ## Notes

        Alpha beta gamma delta epsilon.
        """
        try fixture.writeSkillDocument(
            sourceId: "alpha",
            leafId: addedSkill.id,
            content: addedSkillDocument
        )

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")
        try await fixture.waitForDetailHydration(model, sourceId: "alpha")

        XCTAssertFalse(model.detailSnapshot(for: "alpha")?.skills.contains(where: { $0.id == addedSkill.id }) == true)

        await model.updateSource("alpha")
        try await fixture.waitForDetailHydration(model, sourceId: "alpha", timeoutNanoseconds: 3_000_000_000)

        let detail = try XCTUnwrap(model.detailSnapshot(for: "alpha"))
        let skill = try XCTUnwrap(detail.skills.first(where: { $0.id == addedSkill.id }))
        XCTAssertEqual(skill.documentContent, addedSkillDocument)
        XCTAssertEqual(DetailInfoLayout.wordCount(from: skill.documentContent), 21)
        XCTAssertNotEqual(
            DetailInfoLayout.wordCount(from: skill.documentContent),
            DetailInfoLayout.wordCount(from: addedSkill.description)
        )
        XCTAssertTrue(
            detail.fileTree.first?.children.contains(where: {
                $0.title == addedSkill.id && $0.isSkillRoot && $0.skillId == addedSkill.id
            }) == true
        )
        let requests = fixture.loggedRequests()
        let updateIndex = try XCTUnwrap(requests.lastIndex(where: { $0.command == "update" }))
        let postUpdateInspectIndex = try XCTUnwrap(requests.lastIndex(where: { $0.command == "inspect" }))
        XCTAssertLessThan(updateIndex, postUpdateInspectIndex)
    }

    func testCommittedUpdateWithFailedDetailRefreshKeepsContentAndRetriesOnDetailReentry() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        let addedSkill = TestFixture.LeafState(
            id: "alpha-c",
            linkName: "audit",
            name: "audit",
            description: "Fresh audit skill.",
            metadataWarnings: []
        )
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.updatedAt = "2026-03-27T00:00:00Z"
        updatedAlpha.leafs.append(addedSkill)
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [addedSkill.id],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")
        try await fixture.waitForDetailHydration(model, sourceId: "alpha")
        let lastUsableSkillIds = try XCTUnwrap(model.detailSnapshot(for: "alpha")?.skills.map(\.id))

        var failingState = try fixture.readState()
        failingState.inspectFailuresRemainingBySourceId = ["alpha": 1]
        try fixture.writeState(failingState)

        await model.updateSource("alpha")

        XCTAssertEqual(model.toast?.style, .neutral)
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.skills.map(\.id), lastUsableSkillIds)
        XCTAssertFalse(model.hasFreshDetailProjection(for: "alpha"))

        let detailContainer = DetailScreenContainer(
            state: appState,
            detailSnapshot: { [weak model] sourceId in model?.detailSnapshot(for: sourceId) },
            shouldInspectDetail: { [weak model] sourceId in model?.shouldInspectDetail(for: sourceId) ?? false },
            selectSource: { [weak model] sourceId in await model?.selectSource(sourceId) }
        )
        appState.view.currentRoute = .home
        appState.view.currentRoute = .detail(sourceId: "alpha")
        await detailContainer.enterDetail(sourceId: "alpha")
        try await fixture.waitForDetailHydration(model, sourceId: "alpha", timeoutNanoseconds: 3_000_000_000)

        XCTAssertTrue(model.hasFreshDetailProjection(for: "alpha"))
        XCTAssertTrue(model.detailSnapshot(for: "alpha")?.skills.contains(where: { $0.id == addedSkill.id }) == true)
    }

    func testBulkUpdateRefreshesOnlyCommittedActiveDetail() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.leafs.append(
            TestFixture.LeafState(
                id: "alpha-c",
                linkName: "audit",
                name: "audit",
                description: "Fresh audit skill.",
                metadataWarnings: []
            )
        )
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: ["alpha-c"],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")

        await model.updateAllGroupsFromHome()

        XCTAssertTrue(model.detailSnapshot(for: "alpha")?.skills.contains(where: { $0.id == "alpha-c" }) == true)
        XCTAssertEqual(
            fixture.loggedRequests().filter {
                $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "alpha"
            }.count,
            2
        )
        XCTAssertFalse(
            fixture.loggedRequests().contains {
                $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "beta"
            }
        )
    }

    func testBulkPartialMutationAndDetailRefreshFailureRemainVisibleTogether() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.updatedAt = "2026-03-27T00:00:00Z"
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        state.updateFailuresBySourceId = ["beta": "Beta checkout is locked"]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")

        var failingState = try fixture.readState()
        failingState.inspectFailuresRemainingBySourceId = ["alpha": 1]
        try fixture.writeState(failingState)

        await model.updateAllGroupsFromHome()

        XCTAssertEqual(model.toast?.style, .neutral)
        XCTAssertTrue(model.toast?.message.contains("1 groups updated, 1 failed") == true)
        XCTAssertTrue(model.toast?.message.contains("Beta checkout is locked") == true)
        XCTAssertTrue(model.toast?.message.contains("details may be stale") == true)
        XCTAssertFalse(
            fixture.loggedRequests().contains {
                $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "beta"
            }
        )
    }

    func testBulkUpdateUsesCompletionTimeRouteEligibility() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.updateDelayMilliseconds = 250
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.leafs.append(
            TestFixture.LeafState(
                id: "alpha-c",
                linkName: "audit",
                name: "audit",
                description: "Fresh audit skill.",
                metadataWarnings: []
            )
        )
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: ["alpha-c"],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        let update = Task { @MainActor in await model.updateAllGroupsFromHome() }
        try await fixture.waitForLoggedRequest(command: "update")
        appState.view.currentRoute = .detail(sourceId: "alpha")
        await model.selectSource("alpha")
        XCTAssertFalse(model.detailSnapshot(for: "alpha")?.skills.contains(where: { $0.id == "alpha-c" }) == true)

        await update.value

        XCTAssertEqual(appState.view.currentRoute, .detail(sourceId: "alpha"))
        XCTAssertTrue(model.detailSnapshot(for: "alpha")?.skills.contains(where: { $0.id == "alpha-c" }) == true)
    }

    func testLeavingDetailBeforeUpdateCompletionDoesNotRestoreOrInspectIt() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.updateDelayMilliseconds = 250
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: state.sources["alpha"]
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")

        let update = Task { @MainActor in await model.updateSource("alpha") }
        try await fixture.waitForLoggedRequest(command: "update")
        appState.view.currentRoute = .home
        await update.value

        XCTAssertEqual(appState.view.currentRoute, .home)
        XCTAssertEqual(
            fixture.loggedRequests().filter {
                $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "alpha"
            }.count,
            1
        )
    }

    func testSwitchingGroupsBeforeUpdateCompletionDoesNotRefreshPreviousDetail() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.updateDelayMilliseconds = 250
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: false,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: nil
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")

        let update = Task { @MainActor in await model.updateSource("alpha") }
        try await fixture.waitForLoggedRequest(command: "update")
        appState.view.currentRoute = .detail(sourceId: "beta")
        await model.selectSource("beta")
        await update.value

        XCTAssertEqual(appState.view.currentRoute, .detail(sourceId: "beta"))
        XCTAssertEqual(
            fixture.loggedRequests().filter {
                $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "alpha"
            }.count,
            1
        )
    }

    func testBulkUpdateWithoutExplicitCommittedIdsDoesNotRefreshActiveDetail() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.omitsUpdateItems = true
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")

        await model.updateAllGroupsFromHome()

        XCTAssertEqual(
            fixture.loggedRequests().filter {
                $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "alpha"
            }.count,
            1
        )
    }

    func testLeavingDuringPostUpdateInspectKeepsOrdinaryOutcomeAndRetriesOnReentry() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: false,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: nil
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")

        var delayedState = try fixture.readState()
        delayedState.inspectDelayMilliseconds = 250
        try fixture.writeState(delayedState)
        let update = Task { @MainActor in await model.updateSource("alpha") }
        try await fixture.waitForLoggedRequest(command: "inspect", sourceId: "alpha", minimumCount: 2)
        appState.view.currentRoute = .home
        await update.value

        XCTAssertEqual(model.toast?.style, .success)
        XCTAssertFalse(model.hasFreshDetailProjection(for: "alpha"))

        delayedState = try fixture.readState()
        delayedState.inspectDelayMilliseconds = nil
        try fixture.writeState(delayedState)
        let detailContainer = DetailScreenContainer(
            state: appState,
            detailSnapshot: { [weak model] sourceId in model?.detailSnapshot(for: sourceId) },
            shouldInspectDetail: { [weak model] sourceId in model?.shouldInspectDetail(for: sourceId) ?? false },
            selectSource: { [weak model] sourceId in await model?.selectSource(sourceId) }
        )
        appState.view.currentRoute = .detail(sourceId: "alpha")
        await detailContainer.enterDetail(sourceId: "alpha")

        XCTAssertTrue(model.hasFreshDetailProjection(for: "alpha"))
        XCTAssertEqual(
            fixture.loggedRequests().filter {
                $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "alpha"
            }.count,
            3
        )
    }

    func testSwitchingProjectScopeBeforeUpdateCompletionPreservesNewScope() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.updateDelayMilliseconds = 250
        state.updateResponseIncludesWorkspace = true
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: state.sources["alpha"]
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        appState.settings.recentProjectScopes = [
            RecentProjectScopeItem(
                projectId: "repo-a",
                title: "Repo A",
                lastActivityAt: "2026-03-30T00:00:00Z",
                projectPath: "/Users/test/src/repo-a",
                tools: []
            )
        ]
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")

        let update = Task { @MainActor in await model.updateSource("alpha") }
        try await fixture.waitForLoggedRequest(command: "update")
        await model.selectProjectScope(.project("repo-a"))
        await update.value

        XCTAssertEqual(model.selectedProjectScope, .project("repo-a"))
        XCTAssertEqual(appState.view.currentRoute, .detail(sourceId: "alpha"))
        XCTAssertEqual(
            fixture.loggedRequests().filter {
                $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "alpha"
            }.count,
            2
        )
    }

    func testNoOpActiveDetailUpdateDoesNotForceAnotherEnrichmentRequest() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.inspectEnrichmentDelayMilliseconds = 400
        state.sources["alpha"]?.inspectEnrichmentTotalInstalls = 987_654
        state.sources["alpha"]?.inspectEnrichmentGroupPath = "/stale/pre-update/path"
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: false,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: nil
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")
        try await fixture.waitForLoggedRequest(command: "inspect-enrichment", sourceId: "alpha")

        await model.updateSource("alpha")
        try await fixture.waitForLoggedRequest(
            command: "inspect-enrichment",
            sourceId: "alpha",
            model: model,
            expectedDetailTitle: "AlphaHub",
            expectedDownloadCount: 987_654
        )

        let detail = try XCTUnwrap(model.detailSnapshot(for: "alpha"))
        XCTAssertTrue(model.hasFreshDetailProjection(for: "alpha"))
        XCTAssertEqual(detail.groupStats.downloadCount, 987_654)
        XCTAssertNotEqual(detail.groupPath, "/stale/pre-update/path")
        XCTAssertTrue(model.hasPreparedOrScheduledDetailContent(for: "alpha"))
        XCTAssertEqual(
            fixture.loggedRequests().filter {
                $0.command == "inspect-enrichment" && $0.payload?["sourceId"]?.value as? String == "alpha"
            }.count,
            1
        )
    }

    func testRefreshListCachedEnrichmentDoesNotClobberLiveInspectEnrichment() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.inspectEnrichmentTotalInstalls = 987_654
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")
        try await fixture.waitForLoggedRequest(
            command: "inspect-enrichment",
            sourceId: "alpha",
            model: model,
            expectedDetailTitle: "AlphaHub",
            expectedDownloadCount: 987_654
        )

        // Subsequent list refresh carries stale cached groupCardEnrichment (5045); it must not overwrite live enrichment (987654).
        await model.refreshList()
        let detail = try XCTUnwrap(model.detailSnapshot(for: "alpha"))
        XCTAssertEqual(detail.groupStats.downloadCount, 987_654)
    }

    func testNoOpUpdateAwayFromDetailDoesNotInspectOrPrepareDetail() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: false,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: nil
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .home
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        await model.updateSource("alpha")

        XCTAssertFalse(fixture.loggedRequests().contains { $0.command == "inspect" })
        XCTAssertFalse(model.hasPreparedOrScheduledDetailContent(for: "alpha"))
        XCTAssertEqual(appState.view.currentRoute, .home)
    }

    func testPostUpdateRejectsMissingMalformedAndMismatchedInspectPayloads() async throws {
        for payloadMode in ["missing", "malformed", "mismatched", "incomplete"] {
            let fixture = try TestFixture.install()
            var state = TestFixture.State.baseline
            state.pendingUpdatesBySourceId = [
                "alpha": TestFixture.State.PendingUpdateState(
                    result: TestFixture.State.UpdateResultState(
                        changed: false,
                        addedLeafIds: [],
                        removedLeafIds: [],
                        invalidatedLeafIds: []
                    ),
                    nextSource: nil
                )
            ]
            try fixture.reset(state: state)

            let appState = DesktopAppState()
            appState.view.currentRoute = .detail(sourceId: "alpha")
            let model = MainViewModel(bridgeClient: BridgeClient())
            model.bindRouteState(appState)
            await model.bootstrap()
            await model.selectSource("alpha")
            let lastUsableSkillIds = model.detailSnapshot(for: "alpha")?.skills.map(\.id)

            var invalidState = try fixture.readState()
            invalidState.inspectPayloadModeBySourceId = ["alpha": payloadMode]
            try fixture.writeState(invalidState)

            await model.updateSource("alpha")

            XCTAssertEqual(model.toast?.style, .neutral, payloadMode)
            XCTAssertFalse(model.hasFreshDetailProjection(for: "alpha"), payloadMode)
            XCTAssertEqual(model.detailSnapshot(for: "alpha")?.skills.map(\.id), lastUsableSkillIds, payloadMode)
        }
    }

    func testDeleteSourceClearsProjectionPreparedContentAndInFlightInspectGeneration() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")
        try await fixture.waitForDetailHydration(model, sourceId: "alpha")
        XCTAssertTrue(model.hasPreparedOrScheduledDetailContent(for: "alpha"))

        var delayedState = try fixture.readState()
        delayedState.inspectDelayMilliseconds = 300
        try fixture.writeState(delayedState)
        let staleInspect = Task { @MainActor in await model.selectSource("alpha") }
        try await fixture.waitForLoggedRequest(command: "inspect", sourceId: "alpha", minimumCount: 2)

        let originalAlpha = delayedState.sources["alpha"]
        await model.deleteSource(sourceId: "alpha")

        delayedState = try fixture.readState()
        delayedState.sources["alpha"] = originalAlpha
        delayedState.inspectDelayMilliseconds = nil
        try fixture.writeState(delayedState)
        await model.refreshList()
        await staleInspect.value

        XCTAssertFalse(model.hasPreparedOrScheduledDetailContent(for: "alpha"))
        XCTAssertTrue(model.shouldInspectDetail(for: "alpha"))
    }

    func testPostUpdateInspectSupersedesPreCommitInspectThatFinishesLater() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")

        var pendingState = try fixture.readState()
        pendingState.inspectDelayMilliseconds = 400
        let addedSkill = TestFixture.LeafState(
            id: "alpha-c",
            linkName: "audit",
            name: "audit",
            description: "Fresh audit skill.",
            metadataWarnings: []
        )
        var updatedAlpha = try XCTUnwrap(pendingState.sources["alpha"])
        updatedAlpha.leafs.append(addedSkill)
        pendingState.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [addedSkill.id],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.writeState(pendingState)
        try fixture.writeSkillDocument(
            sourceId: "alpha",
            leafId: addedSkill.id,
            content: "# Fresh Audit\n\nPost-update content remains authoritative."
        )

        let staleInspect = Task { @MainActor in
            await model.selectSource("alpha")
        }
        try await fixture.waitForLoggedRequest(command: "inspect", sourceId: "alpha", minimumCount: 2)

        pendingState.inspectDelayMilliseconds = nil
        try fixture.writeState(pendingState)
        await model.updateSource("alpha")
        await staleInspect.value

        XCTAssertTrue(model.detailSnapshot(for: "alpha")?.skills.contains(where: { $0.id == addedSkill.id }) == true)
        XCTAssertEqual(
            fixture.loggedRequests().filter {
                $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "alpha"
            }.count,
            3
        )
    }

    func testSupersededInspectFailureIsInvisibleAfterNewerPostUpdateInspectSucceeds() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")

        var state = try fixture.readState()
        state.inspectDelayMilliseconds = 300
        state.inspectFailuresRemainingBySourceId = ["alpha": 1]
        try fixture.writeState(state)
        let staleInspect = Task { @MainActor in await model.selectSource("alpha") }
        try await fixture.waitForLoggedRequest(command: "inspect", sourceId: "alpha", minimumCount: 2)

        state = try fixture.readState()
        state.inspectDelayMilliseconds = nil
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: false,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: nil
            )
        ]
        try fixture.writeState(state)
        await model.updateSource("alpha")
        await staleInspect.value

        XCTAssertTrue(model.hasFreshDetailProjection(for: "alpha"))
        XCTAssertEqual(model.toast?.style, .success)
        XCTAssertEqual(model.toast?.message, "Updated 1 group.")
    }

    func testUpdateAllGroupsFromHomeMarksOnlySourcesWithActualUpdateChanges() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.updatedAt = "2026-03-27T00:00:00Z"
        updatedAlpha.leafs.append(
            TestFixture.LeafState(
                id: "alpha-c",
                linkName: "audit",
                name: "audit",
                description: "Audit things.",
                metadataWarnings: []
            )
        )
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: false,
                    addedLeafIds: ["alpha-c"],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            ),
            "beta": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: false,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: nil
            ),
        ]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.recentlyUpdatedIndicatorDuration = .milliseconds(80)

        await model.updateAllGroupsFromHome()

        XCTAssertEqual(model.recentlyUpdatedSourceIds, ["alpha"])
    }

    func testUpdateSourceDoesNotMarkRecentlyUpdatedWhenPayloadIsUnchanged() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: false,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: nil
            )
        ]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.recentlyUpdatedIndicatorDuration = .milliseconds(80)

        await model.updateSource("alpha")

        XCTAssertFalse(model.recentlyUpdatedSourceIds.contains("alpha"))
    }

    func testUpdateCurrentGroupAutoClearsRecentlyUpdatedAfterTimeout() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.updatedAt = "2026-03-28T00:00:00Z"
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: false,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: ["alpha-b"]
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.recentlyUpdatedIndicatorDuration = .milliseconds(60)

        await model.updateCurrentGroup()
        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))

        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while model.recentlyUpdatedSourceIds.contains("alpha"), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertFalse(model.recentlyUpdatedSourceIds.contains("alpha"))
    }

    func testUpdateSourceProjectsRecentlyUpdatedIndicatorOntoGroupCards() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.updatedAt = "2026-03-31T00:00:00Z"
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.recentlyUpdatedIndicatorDuration = .seconds(5)

        await model.updateSource("alpha")

        let alphaCard = try XCTUnwrap(model.groupCards.first(where: { $0.id == "alpha" }))
        let betaCard = try XCTUnwrap(model.groupCards.first(where: { $0.id == "beta" }))

        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))
        XCTAssertTrue(alphaCard.showsRecentlyUpdatedIndicator)
        XCTAssertFalse(betaCard.showsRecentlyUpdatedIndicator)
    }

    func testUpdatingSameSourceBeforeTimeoutResetsRecentlyUpdatedClearTask() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        var firstUpdatedAlpha = try XCTUnwrap(state.sources["alpha"])
        firstUpdatedAlpha.updatedAt = "2026-03-27T00:00:00Z"
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: firstUpdatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.recentlyUpdatedIndicatorDuration = .milliseconds(250)

        await model.updateSource("alpha")
        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))

        try await Task.sleep(for: .milliseconds(80))

        var secondState = try fixture.readState()
        var secondUpdatedAlpha = try XCTUnwrap(secondState.sources["alpha"])
        secondUpdatedAlpha.updatedAt = "2026-03-29T00:00:00Z"
        secondState.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: secondUpdatedAlpha
            )
        ]
        try fixture.reset(state: secondState)

        await model.updateSource("alpha")
        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))

        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))

        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while model.recentlyUpdatedSourceIds.contains("alpha"), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(model.recentlyUpdatedSourceIds.contains("alpha"))
    }

    func testSwitchingProjectScopeClearsRecentlyUpdatedMarkersBeforeSameSourceIdCanLeakAcrossScopes() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.updatedAt = "2026-03-30T00:00:00Z"
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.settings.recentProjectScopes = [
            RecentProjectScopeItem(
                projectId: "repo-a",
                title: "Repo A",
                lastActivityAt: "2026-03-30T00:00:00Z",
                projectPath: "/Users/test/src/repo-a",
                tools: []
            )
        ]
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        model.recentlyUpdatedIndicatorDuration = .seconds(5)

        await model.updateSource("alpha")
        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))

        await model.selectProjectScope(.project("repo-a"))

        XCTAssertFalse(model.recentlyUpdatedSourceIds.contains("alpha"))
    }

    func testRefreshListPrunesRecentlyUpdatedMarkersForRemovedSources() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.updatedAt = "2026-03-30T00:00:00Z"
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.recentlyUpdatedIndicatorDuration = .seconds(5)

        await model.updateSource("alpha")
        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))

        var nextState = try fixture.readState()
        nextState.sources.removeValue(forKey: "alpha")
        try fixture.reset(state: nextState)

        await model.refreshList()

        XCTAssertFalse(model.recentlyUpdatedSourceIds.contains("alpha"))
    }

    func testRefreshListCancelsPrunedRecentlyUpdatedClearTasksBeforeSameSourceIdReturns() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        var firstUpdatedAlpha = try XCTUnwrap(state.sources["alpha"])
        firstUpdatedAlpha.updatedAt = "2026-03-30T00:00:00Z"
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: firstUpdatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        model.recentlyUpdatedIndicatorDuration = .milliseconds(250)

        await model.updateSource("alpha")
        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))

        var removedState = try fixture.readState()
        removedState.sources.removeValue(forKey: "alpha")
        removedState.pendingUpdatesBySourceId = [:]
        try fixture.reset(state: removedState)

        await model.refreshList()
        XCTAssertFalse(model.recentlyUpdatedSourceIds.contains("alpha"))

        try await Task.sleep(for: .milliseconds(130))

        var readdedState = removedState
        var secondUpdatedAlpha = firstUpdatedAlpha
        secondUpdatedAlpha.updatedAt = "2026-03-31T00:00:00Z"
        readdedState.sources["alpha"] = secondUpdatedAlpha
        readdedState.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: secondUpdatedAlpha
            )
        ]
        try fixture.reset(state: readdedState)

        await model.refreshList()
        await model.updateSource("alpha")
        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))

        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(model.recentlyUpdatedSourceIds.contains("alpha"))

        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while model.recentlyUpdatedSourceIds.contains("alpha"), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(model.recentlyUpdatedSourceIds.contains("alpha"))
    }

    func testSetTargetEnabledIgnoresStaleRenderedState() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        await model.setTargetEnabled(
            "cursor",
            enabled: true,
            sourceId: "alpha",
            expectedCurrentEnabled: false
        )
        XCTAssertTrue(model.isTargetEnabled("cursor"))

        await model.setTargetEnabled(
            "cursor",
            enabled: false,
            sourceId: "alpha",
            expectedCurrentEnabled: false
        )
        XCTAssertTrue(model.isTargetEnabled("cursor"))
    }

    func testTargetStaysEnabledAfterClearingSkillsAndRefreshing() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        await model.setTargetEnabled(
            "claude-code",
            enabled: false,
            sourceId: "alpha",
            expectedCurrentEnabled: true
        )
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .empty)

        await model.setSkillEnabled("alpha-a", enabled: false, sourceId: "alpha")
        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .empty)

        await model.setTargetEnabled(
            "cursor",
            enabled: true,
            sourceId: "alpha",
            expectedCurrentEnabled: false
        )
        XCTAssertTrue(model.isTargetEnabled("cursor"))
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .partial)

        await model.refreshList()

        XCTAssertTrue(model.isTargetEnabled("cursor"))
        XCTAssertFalse(model.isTargetEnabled("claude-code"))
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .partial)
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.enabledTargetLabels, ["Cursor"])
    }

    func testTargetToggleDoesNotAddArtificialLoadingDelay() async throws {
        struct InstantApplyCommandFacade: DesktopCommandTransporting {
            func apply(
                sourceId: String,
                scope: ProjectScopeSelection,
                selectedLeafIds: [String],
                enabledTargets: [String],
                expectedUpdatedAt: String?
            ) async throws -> BridgeResponse {
                BridgeResponse(
                    protocolVersion: "1.0",
                    requestId: UUID().uuidString,
                    command: .apply,
                    ok: true,
                    data: AnyCodable([
                        "draft": [
                            "selectedLeafIds": selectedLeafIds,
                            "enabledTargets": enabledTargets,
                        ],
                        "summary": [
                            "selectedLeafIds": selectedLeafIds,
                            "enabledTargets": enabledTargets,
                        ],
                    ]),
                    warnings: [],
                    errors: []
                )
            }
        }

        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: InstantApplyCommandFacade()
        )
        await model.bootstrap()
        let startedAt = ContinuousClock.now

        await model.setTargetEnabled(
            "cursor",
            enabled: true,
            sourceId: "alpha",
            expectedCurrentEnabled: false
        )

        let elapsed = startedAt.duration(to: ContinuousClock.now)
        XCTAssertLessThan(elapsed, .milliseconds(150))
        XCTAssertEqual(model.saveState(for: "alpha").phase, .saved)
        XCTAssertTrue(model.isTargetEnabled("cursor"))
    }

    func testTargetToggleUsesApplyFreshStateWithoutDeferredListRefresh() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        let listCountBefore = fixture.loggedRequests().filter { $0.command == "list" }.count

        await model.setTargetEnabled(
            "cursor",
            enabled: true,
            sourceId: "alpha",
            expectedCurrentEnabled: false
        )
        try await Task.sleep(nanoseconds: 400_000_000)

        let requests = fixture.loggedRequests()
        let listCountAfter = requests.filter { $0.command == "list" }.count

        XCTAssertEqual(listCountAfter, listCountBefore)
        XCTAssertTrue(model.isTargetEnabled("cursor"))
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.enabledTargetLabels.sorted(), ["Claude Code", "Cursor"])
    }

    func testClawhubGroupSelectionIncludesAllClawhubSources() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        XCTAssertEqual(model.selectedGroupSourceIds, ["alpha", "beta"])
        XCTAssertEqual(model.selectedGroupId, "alpha")
        XCTAssertEqual(model.skillSelectionState(sourceId: "beta"), .empty)
    }

    func testAlternateGroupCardQueryDoesNotMutatePrimarySearchState() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        model.searchQuery = "beta"

        let cards = model.groupCards(matching: "alpha")

        XCTAssertEqual(cards.map(\.id), ["alpha"])
        XCTAssertEqual(model.searchQuery, "beta")
        XCTAssertEqual(model.groupCards.map(\.id), ["beta"])
    }

    func testRenameSourceUpdatesCardsAndDetailTitleAfterBridgeSuccess() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.sourceSnapshotTitle = "Old Snapshot Title"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "AlphaHub")

        await model.renameSource(sourceId: "alpha", displayName: "Writing Tools")

        XCTAssertEqual(model.groupCards.first(where: { $0.id == "alpha" })?.title, "Writing Tools")
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "Writing Tools")
        let request = fixture.loggedRequests().last(where: { $0.command == "rename-source" })
        XCTAssertEqual(request?.payload?["sourceId"]?.value as? String, "alpha")
        XCTAssertEqual(request?.payload?["displayName"]?.value as? String, "Writing Tools")
    }

    func testGroupCardsExposeOriginalDisplayNameAndCustomDisplayName() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.displayName = "Writing Tools"
        state.sources["alpha"]?.originalDisplayName = "AlphaHub"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        let card = try XCTUnwrap(model.groupCards.first(where: { $0.id == "alpha" }))

        XCTAssertEqual(card.title, "Writing Tools")
        XCTAssertEqual(card.originalDisplayName, "AlphaHub")
        XCTAssertTrue(card.hasCustomDisplayName)
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.originalDisplayName, "AlphaHub")
        XCTAssertTrue(model.detailSnapshot(for: "alpha")?.hasCustomDisplayName == true)
    }

    func testRenameSourceResetUpdatesCardsAndCachedDetailOriginalDisplayName() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.displayName = "Writing Tools"
        state.sources["alpha"]?.originalDisplayName = "AlphaHub"
        state.sources["alpha"]?.sourceSnapshotTitle = "Writing Tools"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "Writing Tools")

        await model.renameSource(sourceId: "alpha", displayName: "AlphaHub")

        let card = try XCTUnwrap(model.groupCards.first(where: { $0.id == "alpha" }))
        XCTAssertEqual(card.title, "AlphaHub")
        XCTAssertEqual(card.originalDisplayName, "AlphaHub")
        XCTAssertFalse(card.hasCustomDisplayName)
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "AlphaHub")
        XCTAssertEqual(model.detailViewData(for: "alpha")?.originalDisplayName, "AlphaHub")
        XCTAssertFalse(model.detailViewData(for: "alpha")?.hasCustomDisplayName == true)
    }

    func testBlankRenameSourceRequestResetsToOriginalDisplayName() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.displayName = "Writing Tools"
        state.sources["alpha"]?.originalDisplayName = "AlphaHub"
        state.sources["alpha"]?.sourceSnapshotTitle = "Writing Tools"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()

        await model.renameSource(sourceId: "alpha", displayName: "   ")

        let request = fixture.loggedRequests().last(where: { $0.command == "rename-source" })
        XCTAssertEqual(request?.payload?["sourceId"]?.value as? String, "alpha")
        XCTAssertEqual(request?.payload?["displayName"]?.value as? String, "")
        let card = try XCTUnwrap(model.groupCards.first(where: { $0.id == "alpha" }))
        XCTAssertEqual(card.title, "AlphaHub")
        XCTAssertEqual(card.originalDisplayName, "AlphaHub")
        XCTAssertFalse(card.hasCustomDisplayName)
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "AlphaHub")
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.originalDisplayName, "AlphaHub")
        XCTAssertFalse(model.detailSnapshot(for: "alpha")?.hasCustomDisplayName == true)
    }

    func testRenameSourceUpdatesDetailEnrichmentSnapshotTitleAfterBridgeSuccess() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.inspectEnrichmentDelayMilliseconds = 400
        state.sources["alpha"]?.enrichmentSourceSnapshotTitle = "Old Enrichment Title"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        try await fixture.waitForLoggedRequest(
            command: "inspect-enrichment",
            sourceId: "alpha",
            model: model,
            expectedDetailTitle: "AlphaHub",
            expectedDownloadCount: 5045
        )
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "AlphaHub")

        await model.renameSource(sourceId: "alpha", displayName: "Writing Tools")

        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "Writing Tools")
    }

    func testHomeEnrichmentPrefetchIsReusedWhenOpeningDetail() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()

        await model.prefetchHomeGroupCardMetadataIfNeeded(["alpha"])
        try await fixture.waitForLoggedRequest(command: "inspect-enrichment", sourceId: "alpha")
        await model.selectSource("alpha")
        try await Task.sleep(nanoseconds: 150_000_000)

        let enrichmentRequests = fixture.loggedRequests().filter {
            $0.command == "inspect-enrichment"
                && $0.payload?["sourceId"]?.value as? String == "alpha"
        }
        XCTAssertEqual(enrichmentRequests.count, 1)
    }

    func testHomeEnrichmentPrefetchDoesNotWarmDetailContent() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()

        await model.prefetchHomeGroupCardMetadataIfNeeded(["alpha"])
        try await fixture.waitForLoggedRequest(command: "inspect-enrichment", sourceId: "alpha")
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertFalse(model.hasPreparedOrScheduledDetailContent(for: "alpha"))
    }

    func testDetailRenderWaitsForInFlightEnrichmentBeforeWarmup() async throws {
        let fixture = try TestFixture.install()
        var fixtureState = TestFixture.State.baseline
        fixtureState.inspectEnrichmentDelayMilliseconds = 400
        try fixture.reset(state: fixtureState)
        let state = DesktopAppState()
        state.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        model.detailWarmupDelay = .zero
        await model.bootstrap()

        await model.selectSource("alpha")
        _ = model.detailSnapshot(for: "alpha")
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(model.hasPreparedOrScheduledDetailContent(for: "alpha"))
        try await fixture.waitForDetailHydration(model, sourceId: "alpha")
        XCTAssertTrue(model.hasPreparedOrScheduledDetailContent(for: "alpha"))
    }

    func testRenameSourceKeepsDetailTitleWhenInFlightEnrichmentReturnsOldSnapshot() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.inspectEnrichmentDelayMilliseconds = 400
        state.sources["alpha"]?.inspectEnrichmentTotalInstalls = 987_654
        state.sources["alpha"]?.enrichmentSourceSnapshotTitle = "Old Enrichment Title"
        try fixture.reset(state: state)

        let model = MainViewModel(bridgeClient: BridgeClient())
        await model.bootstrap()
        await model.selectSource("alpha")
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "AlphaHub")

        await model.renameSource(sourceId: "alpha", displayName: "Writing Tools")
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "Writing Tools")

        try await fixture.waitForLoggedRequest(
            command: "inspect-enrichment",
            sourceId: "alpha",
            model: model,
            expectedDetailTitle: "Writing Tools",
            expectedDownloadCount: 987_654
        )

        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "Writing Tools")
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.sourceFacts.first, "2026-03-25T12:00:00Z")
    }

    func testRenameSourceRefreshClearsOverrideAfterServerConfirmsDisplayName() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        await model.renameSource(sourceId: "alpha", displayName: "Writing Tools")
        XCTAssertEqual(model.groupCards.first(where: { $0.id == "alpha" })?.title, "Writing Tools")

        await model.refreshList()
        XCTAssertEqual(model.groupCards.first(where: { $0.id == "alpha" })?.title, "Writing Tools")

        var nextState = try fixture.readState()
        nextState.sources["alpha"]?.displayName = "Backend Fresh Name"
        try fixture.reset(state: nextState)

        await model.refreshList()

        XCTAssertEqual(model.groupCards.first(where: { $0.id == "alpha" })?.title, "Backend Fresh Name")
    }

    func testRenameSourceKeepsDisplayNameWhenStaleListResponseReturnsOldSummary() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.listDelayMilliseconds = 400
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        let refreshTask = Task { @MainActor in
            await model.refreshList()
        }
        try await fixture.waitForLoggedRequest(command: "list", minimumCount: 1)

        await model.renameSource(sourceId: "alpha", displayName: "Writing Tools")
        XCTAssertEqual(model.groupCards.first(where: { $0.id == "alpha" })?.title, "Writing Tools")

        await refreshTask.value

        XCTAssertEqual(model.groupCards.first(where: { $0.id == "alpha" })?.title, "Writing Tools")
        XCTAssertFalse(model.groupCards.contains(where: { $0.id == "alpha" && $0.title == "AlphaHub" }))
    }

    func testRenameSourceKeepsDetailTitleWhenStaleInspectResponseReturnsOldPayload() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.inspectDelayMilliseconds = 400
        state.sources["alpha"]?.sourceSnapshotTitle = "Old Snapshot Title"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "AlphaHub")

        let inspectTask = Task { @MainActor in
            await model.selectSource("alpha")
        }
        try await fixture.waitForLoggedRequest(command: "inspect", sourceId: "alpha", minimumCount: 2)

        await model.renameSource(sourceId: "alpha", displayName: "Writing Tools")
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "Writing Tools")

        await inspectTask.value

        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "Writing Tools")
    }

    func testRenameSourceKeepsGroupCardMetadataWhenSparseEnrichmentReturnsAfterRename() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.inspectEnrichmentDelayMilliseconds = 200
        state.sources["alpha"]?.omitsInspectEnrichmentMetadata = true
        try fixture.reset(state: state)

        let model = MainViewModel(bridgeClient: BridgeClient())
        await model.bootstrap()

        let initialCard = try XCTUnwrap(model.groupCards.first(where: { $0.id == "alpha" }))
        XCTAssertEqual(initialCard.byline, "by @steipete")
        XCTAssertEqual(initialCard.stats.downloadCount, 5045)
        XCTAssertEqual(initialCard.stats.starCount, 1200)
        XCTAssertTrue(initialCard.groupPath?.hasSuffix("/docs/alpha") == true)
        XCTAssertTrue(initialCard.stats.localPath?.hasSuffix("/docs/alpha") == true)

        await model.selectSource("alpha")
        try await fixture.waitForLoggedRequest(command: "inspect-enrichment", sourceId: "alpha")

        await model.renameSource(sourceId: "alpha", displayName: "Writing Tools")
        try await Task.sleep(nanoseconds: 300_000_000)

        let renamedCard = try XCTUnwrap(model.groupCards.first(where: { $0.id == "alpha" }))
        XCTAssertEqual(renamedCard.title, "Writing Tools")
        XCTAssertEqual(renamedCard.byline, "by @steipete")
        XCTAssertEqual(renamedCard.stats.downloadCount, 5045)
        XCTAssertEqual(renamedCard.stats.starCount, 1200)
        XCTAssertTrue(renamedCard.groupPath?.hasSuffix("/docs/alpha") == true)
        XCTAssertTrue(renamedCard.stats.localPath?.hasSuffix("/docs/alpha") == true)
    }

    func testRenameSourceFailureKeepsCardsDetailSelectionAndShowsError() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.sourceSnapshotTitle = "Old Snapshot Title"
        state.sources["alpha"]?.renameFailures = ["Skills group id 'alpha' is not registered."]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()

        await model.renameSource(sourceId: "alpha", displayName: "Writing Tools")

        XCTAssertEqual(model.groupCards.first(where: { $0.id == "alpha" })?.title, "AlphaHub")
        XCTAssertFalse(model.groupCards.contains(where: { $0.title == "Writing Tools" }))
        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.title, "AlphaHub")
        XCTAssertEqual(model.selectedGroupId, "alpha")
        XCTAssertEqual(model.selectedSourceId, "alpha")
        XCTAssertEqual(model.toast?.style, .error)
        XCTAssertFalse(model.toast?.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    func testGroupCardsHydrateCachedMetadataDuringBootstrap() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = MainViewModel(bridgeClient: BridgeClient())
        await model.bootstrap()

        let alpha = model.groupCards.first(where: { $0.id == "alpha" })

        XCTAssertEqual(alpha?.skills.count, 2)
        XCTAssertEqual(alpha?.stats.downloadCount, 5045)
        XCTAssertEqual(alpha?.stats.starCount, 1200)
        XCTAssertTrue(alpha?.groupPath?.hasSuffix("/docs/alpha") == true)
        XCTAssertTrue(alpha?.stats.localPath?.hasSuffix("/docs/alpha") == true)
    }

    func testGroupCardsPreferLocalLeafCountOverCachedSnapshotSkillCount() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.leafs = [
            TestFixture.LeafState(
                id: "alpha-a",
                linkName: "browse",
                name: "browse",
                description: "Browse things.",
                metadataWarnings: []
            )
        ]
        state.sources["alpha"]?.enrichmentSourceSnapshotTitle = "AlphaHub"
        state.sources["alpha"]?.sourceSnapshotSkillCount = 24
        try fixture.reset(state: state)

        let model = MainViewModel(bridgeClient: BridgeClient())
        await model.bootstrap()

        let alpha = model.groupCards.first(where: { $0.id == "alpha" })

        XCTAssertEqual(alpha?.skills.count, 1)
        XCTAssertEqual(alpha?.stats.downloadCount, 5045)
        XCTAssertEqual(alpha?.stats.starCount, 1200)
    }

    func testDetailSnapshotUsesInspectPayload() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        let deadline = Date().addingTimeInterval(3)
        var detail = model.detailSnapshot(for: "alpha")
        while Date() < deadline {
            if let snapshot = model.detailSnapshot(for: "alpha"),
               snapshot.groupStats.starCount == 1200,
               snapshot.groupStats.downloadCount == 5045,
               snapshot.skills.first?.starCount == 1200 {
                detail = snapshot
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
            detail = model.detailSnapshot(for: "alpha")
        }

        XCTAssertEqual(detail?.title, "AlphaHub")
        XCTAssertEqual(detail?.subtitle, "clawhub")
        XCTAssertEqual(detail?.totalSkillCount, 2)
        XCTAssertEqual(detail?.groupStats.downloadCount, 5045)
        XCTAssertEqual(detail?.groupStats.starCount, 1200)
        XCTAssertNil(detail?.groupStats.githubURL)
        XCTAssertEqual(detail?.enabledTargetLabels, ["Claude Code"])
        XCTAssertEqual(detail?.enabledSkillCount, 1)
        XCTAssertEqual(detail?.enabledTargetCount, 1)
        XCTAssertEqual(detail?.saveState.phase, .idle)
        XCTAssertEqual(detail?.targetSelection, .partial)
        XCTAssertEqual(detail?.targets.map(\.id), ["claude-code", "cursor"])
        XCTAssertEqual(detail?.targets.first?.isEnabled, true)
        XCTAssertEqual(detail?.targets.last?.isEnabled, false)
        XCTAssertEqual(detail?.sourceFacts.first, "2026-03-25T12:00:00Z")
        XCTAssertTrue(detail?.deploymentFacts.first?.contains("Claude Code") == true)
        XCTAssertEqual(detail?.groupDocuments.map(\.title), ["File Tree", "README.md", "README.zh.md", "CHANGELOG.md"])
        XCTAssertEqual(detail?.groupDocuments.first(where: { $0.title == "README.md" })?.externalURL, "https://github.com/acme/alpha-hub/blob/HEAD/README.md")
        XCTAssertEqual(detail?.fileTree.first?.title, "alpha")
        XCTAssertTrue(detail?.fileTree.first?.isDirectory == true)
        XCTAssertEqual(detail?.fileTree.first?.children.map(\.title), ["alpha-a", "alpha-b", "README.md", "README.zh.md", "CHANGELOG.md"])
        XCTAssertTrue(detail?.fileTree.first?.children.contains(where: { $0.title == "alpha-a" && $0.isSkillRoot && $0.skillId == "alpha-a" }) == true)
        XCTAssertTrue(detail?.fileTree.first?.children.first(where: { $0.skillId == "alpha-a" })?.children.contains(where: { $0.title == "SKILL.md" && $0.skillId == "alpha-a" }) == true)
        XCTAssertTrue(detail?.skills.first?.detailLines.contains(where: { $0.contains("SKILL.md") }) == true)
        XCTAssertTrue(detail?.skills.first?.documents.first?.metadata.isEmpty == true)
        XCTAssertEqual(detail?.skills.first?.documents.first?.content, "")
        XCTAssertTrue(detail?.skills.first?.documents.first?.renderCacheKey.isEmpty == false)
        XCTAssertEqual(detail?.skills.first?.starCount, 1200)
    }

    func testDetailSnapshotBuildsGroupDocumentsWithoutReadingMarkdownBodies() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        let snapshot = try XCTUnwrap(model.detailSnapshot(for: "alpha"))

        XCTAssertFalse(snapshot.groupDocuments.isEmpty)
        XCTAssertTrue(snapshot.groupDocuments.allSatisfy { !$0.renderCacheKey.isEmpty })
    }

    func testDetailSnapshotBuildsSkillDocumentsWithoutReadingMarkdownBodies() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        let snapshot = try XCTUnwrap(model.detailSnapshot(for: "alpha"))
        let skillDocuments = try XCTUnwrap(snapshot.skills.first?.documents)

        XCTAssertFalse(skillDocuments.isEmpty)
        XCTAssertTrue(skillDocuments.allSatisfy { $0.metadata.isEmpty })
        XCTAssertTrue(skillDocuments.allSatisfy { $0.content.isEmpty })
        XCTAssertTrue(skillDocuments.allSatisfy { !$0.renderCacheKey.isEmpty })
    }

    func testDetailSnapshotChangesRenderCacheKeyWhenMarkdownContentChangesWithoutMetadataDelta() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let fixedDate = Date(timeIntervalSince1970: 1_710_000_000)
        try fixture.writeGroupDocument(sourceId: "alpha", name: "README.md", content: "alpha")
        try fixture.setModificationDate(fixedDate, forGroupDocumentIn: "alpha", name: "README.md")

        let initialModel = try await fixture.makeModel()
        let initialSnapshot = try XCTUnwrap(initialModel.detailSnapshot(for: "alpha"))
        let initialKey = try XCTUnwrap(initialSnapshot.groupDocuments.first(where: { $0.title == "README.md" })?.renderCacheKey)

        try fixture.writeGroupDocument(sourceId: "alpha", name: "README.md", content: "bravo")
        try fixture.setModificationDate(fixedDate, forGroupDocumentIn: "alpha", name: "README.md")

        let updatedModel = try await fixture.makeModel()
        let updatedSnapshot = try XCTUnwrap(updatedModel.detailSnapshot(for: "alpha"))
        let updatedKey = try XCTUnwrap(updatedSnapshot.groupDocuments.first(where: { $0.title == "README.md" })?.renderCacheKey)

        XCTAssertNotEqual(initialKey, updatedKey)
    }

    func testDetailFileTreeKeepsSkillRootFilesButPrunesNonSkillNestedDirectories() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)
        try fixture.writeSkillSidecarDocument(sourceId: "alpha", leafId: "alpha-a", name: "README.md", content: "# Local Skill Readme")
        try fixture.writeReferenceDocument(sourceId: "alpha", leafId: "alpha-a", name: "deep.md", content: "# Hidden nested")
        try fixture.writeAgentDocument(sourceId: "alpha", leafId: "alpha-a", name: "openai.yaml", content: "policy: {}")

        let model = try await fixture.makeModel()
        let detail = model.detailSnapshot(for: "alpha")

        let alphaSkillRoot = detail?.fileTree.first?.children.first(where: { $0.skillId == "alpha-a" })
        XCTAssertEqual(alphaSkillRoot?.children.map(\.title), ["agents", "references", "README.md", "SKILL.md"])
        XCTAssertEqual(alphaSkillRoot?.children.first(where: { $0.title == "agents" })?.children.map(\.title), ["openai.yaml"])
        XCTAssertEqual(alphaSkillRoot?.children.first(where: { $0.title == "references" })?.children.map(\.title), ["deep.md"])
    }

    func testDetailSnapshotBuildsLocalContentBeforeInspectPayloadArrives() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = MainViewModel(bridgeClient: BridgeClient())
        await model.bootstrap()

        XCTAssertFalse(model.hasFreshDetailProjection(for: "alpha"))

        let detail = model.detailSnapshot(for: "alpha")

        XCTAssertEqual(detail?.title, "AlphaHub")
        XCTAssertEqual(detail?.skills.map(\.id), ["alpha-a", "alpha-b"])
        XCTAssertEqual(detail?.enabledTargetLabels, ["Claude Code"])
        XCTAssertEqual(detail?.totalSkillCount, 2)
        XCTAssertEqual(detail?.groupStats.starCount, 1200)
        XCTAssertNil(detail?.groupStats.githubURL)
        XCTAssertEqual(detail?.targets.map(\.id), ["claude-code", "cursor"])
    }

    func testDetailSnapshotAppliesEnrichmentAfterLocalInspectShell() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = MainViewModel(bridgeClient: BridgeClient())
        await model.bootstrap()
        await model.selectSource("alpha")

        let initialDetail = model.detailSnapshot(for: "alpha")
        XCTAssertTrue(model.hasFreshDetailProjection(for: "alpha"))
        XCTAssertEqual(initialDetail?.title, "AlphaHub")
        XCTAssertEqual(initialDetail?.groupStats.starCount, 1200)
        XCTAssertNil(initialDetail?.groupStats.githubURL)

        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if let detail = model.detailSnapshot(for: "alpha"),
               detail.groupStats.starCount == 1200,
               detail.groupStats.downloadCount == 5045
            {
                let inspectRequests = fixture.loggedRequests().filter {
                    $0.command == "inspect" && $0.payload?["sourceId"]?.value as? String == "alpha"
                }
                XCTAssertEqual(inspectRequests.count, 1)
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTFail("Timed out waiting for detail enrichment")
    }

    func testDetailSnapshotShowsUnsupportedMetadataState() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.metadataStatus = "unsupported"
        state.sources["alpha"]?.metadataReasonCode = "provider_data_unavailable"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        let detail = model.detailSnapshot(for: "alpha")

        XCTAssertNil(detail?.groupStats.starCount)
        XCTAssertEqual(detail?.totalSkillCount, 2)
    }

    func testDetailSnapshotShowsFailedMetadataState() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.metadataStatus = "failed"
        state.sources["alpha"]?.metadataReasonCode = "provider_rate_limited"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        let detail = model.detailSnapshot(for: "alpha")

        XCTAssertNil(detail?.groupStats.starCount)
        XCTAssertEqual(detail?.totalSkillCount, 2)
    }

    func testDetailSnapshotShowsDisabledMetadataState() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.metadataStatus = "disabled"
        state.sources["alpha"]?.metadataReasonCode = nil
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        let detail = model.detailSnapshot(for: "alpha")

        XCTAssertNil(detail?.groupStats.starCount)
        XCTAssertEqual(detail?.totalSkillCount, 2)
    }

    func testDetailDocumentResolutionFallsBackWhenSkillDocumentIsMissing() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)
        try fixture.removeSkillDocument(sourceId: "alpha", leafId: "alpha-a")

        let model = try await fixture.makeModel()
        let detail = try XCTUnwrap(model.detailSnapshot(for: "alpha"))
        let documentId = try XCTUnwrap(detail.skills.first?.documents.first?.id)
        let document = await model.groupDocument(for: "alpha", documentId: documentId)

        XCTAssertEqual(document?.content, "SKILL.md unavailable.")
    }

    func testDetailDocumentResolutionLoadsSkillMarkdownBody() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        let detail = try XCTUnwrap(model.detailSnapshot(for: "alpha"))
        let documentId = try XCTUnwrap(detail.skills.first?.documents.first?.id)
        let document = await model.groupDocument(for: "alpha", documentId: documentId)

        XCTAssertTrue(document?.content.contains("## Usage") == true)
        XCTAssertFalse(document?.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    func testDetailDocumentResolutionReturnsTerminalErrorContentForNonMissingReadFailure() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)
        try fixture.replaceSkillDocumentWithDirectory(sourceId: "alpha", leafId: "alpha-a")

        let model = try await fixture.makeModel()
        let detail = try XCTUnwrap(model.detailSnapshot(for: "alpha"))
        let documentId = try XCTUnwrap(detail.skills.first?.documents.first?.id)
        let document = await model.groupDocument(for: "alpha", documentId: documentId)

        XCTAssertEqual(document?.content, "Failed to load document.")
        XCTAssertEqual(document?.isLoaded, true)
    }

    func testDetailSnapshotLocalizesDerivedDetailCopyForJapanese() async throws {
        UserDefaults.standard.set(DesktopLanguage.ja.rawValue, forKey: DesktopLanguage.storageKey)

        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.locator = ""
        state.sources["alpha"]?.metadataStatus = "unsupported"
        state.sources["alpha"]?.metadataReasonCode = "provider_data_unavailable"
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        let detail = model.detailSnapshot(for: "alpha")

        XCTAssertEqual(detail?.groupDocuments.first?.title, "ファイルツリー")
    }

    func testDetailSnapshotLocalizesUpdatedRelativeWithSelectedLanguage() async throws {
        let formatter = ISO8601DateFormatter()
        MainViewModel.currentDateProvider = {
            formatter.date(from: "2026-03-27T00:00:00Z")!
        }

        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()

        XCTAssertEqual(model.detailSnapshot(for: "alpha")?.updatedRelative, "Updated 1 day ago")

        UserDefaults.standard.set(DesktopLanguage.ja.rawValue, forKey: DesktopLanguage.storageKey)

        let localizedRelative = model.detailSnapshot(for: "alpha")?.updatedRelative
        XCTAssertTrue(localizedRelative?.contains("更新") == true)
        XCTAssertFalse(localizedRelative?.contains("Updated") == true)
    }

    func testDetailSkillTitleDoesNotDependOnSkillMarkdownMetadata() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)
        try fixture.writeSkillDocument(
            sourceId: "alpha",
            leafId: "alpha-a",
            content: """
            ---
            name: Browser Metadata Name
            description: Browse things.
            ---

            # browse
            """
        )

        let model = try await fixture.makeModel()

        let detail = model.detailSnapshot(for: "alpha")

        XCTAssertEqual(detail?.skills.first?.title, "alpha-a")
    }

    func testFileTreeUsesProjectedNameWhenSkillWouldBeDeduped() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["beta"]?.leafs = [
            TestFixture.LeafState(
                id: "beta-a",
                linkName: "browse",
                name: "browse",
                description: "Browse elsewhere.",
                metadataWarnings: []
            )
        ]
        state.sources["beta"]?.enabledTargets = ["claude-code"]
        state.sources["beta"]?.targetLeafIdsByTarget = ["claude-code": ["beta-a"]]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        await model.selectSource("beta")
        try await fixture.waitForDetailHydration(model, sourceId: "beta")

        let detail = model.detailSnapshot(for: "beta")

        XCTAssertTrue(detail?.fileTree.containsSkillRoot(skillId: "beta-a") == true)
    }

    func testDetailWarmupDoesNotBlockMainActor() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        let heavyLeaf = TestFixture.LeafState(
            id: "alpha-heavy",
            linkName: "skill-heavy",
            name: "skill-heavy",
            description: "Heavy skill.",
            metadataWarnings: []
        )
        state.sources["alpha"]?.leafs = [heavyLeaf]
        state.sources["alpha"]?.selectedLeafIds = [heavyLeaf.id]
        state.sources["alpha"]?.enabledTargets = ["claude-code"]
        state.sources["alpha"]?.targetLeafIdsByTarget = ["claude-code": [heavyLeaf.id]]
        try fixture.reset(state: state)

        try fixture.writeSkillDocument(
            sourceId: "alpha",
            leafId: heavyLeaf.id,
            content: heavySkillDocument(name: heavyLeaf.name)
        )
        for index in 0..<1800 {
            try fixture.writeReferenceDocument(
                sourceId: "alpha",
                leafId: heavyLeaf.id,
                name: "ref-\(index).md",
                content: heavyReferenceDocument(index: index)
            )
        }

        let model = MainViewModel(bridgeClient: BridgeClient())
        await model.bootstrap()
        await model.selectSource("alpha")

        let mainActorFlag = ThreadSafeFlag()
        let pingTask = Task.detached {
            try await Task.sleep(nanoseconds: 60_000_000)
            await MainActor.run {
                mainActorFlag.setTrue()
            }
        }

        let deadline = Date().addingTimeInterval(3)
        while !mainActorFlag.value && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(
            mainActorFlag.value,
            "Detail warmup should not block unrelated MainActor work."
        )

        try await pingTask.value
        try await fixture.waitForDetailHydration(model, sourceId: "alpha", timeoutNanoseconds: 3_000_000_000)
    }

    func testDetailWarmupIgnoresStalePreparedContentAfterNewerInspectPayloadArrives() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.sources["alpha"]?.locator = "https://github.com/acme/alpha-old"
        try fixture.reset(state: state)

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.detailWarmupDelay = .milliseconds(200)
        await model.bootstrap()
        await model.selectSource("alpha")

        var nextState = state
        nextState.sources["alpha"]?.locator = "https://github.com/acme/alpha-new"
        try fixture.reset(state: nextState)
        await model.selectSource("alpha")

        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if let document = model.detailSnapshot(for: "alpha")?
                .groupDocuments
                .first(where: { $0.title == "README.md" }),
               document.externalURL?.contains("/acme/alpha-new/") == true {
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let document = model.detailSnapshot(for: "alpha")?
            .groupDocuments
            .first(where: { $0.title == "README.md" })
        XCTAssertTrue(document?.externalURL?.contains("/acme/alpha-new/") == true)
    }

    func testDetailSnapshotEventuallyHydratesSkillDocumentsAfterSelectSource() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.detailWarmupDelay = .milliseconds(200)
        await model.bootstrap()
        await model.selectSource("alpha")

        let initialDetail = model.detailSnapshot(for: "alpha")
        XCTAssertTrue(initialDetail?.skills.contains(where: { $0.documents.isEmpty }) == true)

        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if let detail = model.detailSnapshot(for: "alpha"),
               detail.skills.allSatisfy({ !$0.documents.isEmpty }) {
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertTrue(model.detailSnapshot(for: "alpha")?.skills.allSatisfy({ !$0.documents.isEmpty }) == true)
    }

    func testDetailWarmupCompletionInvalidatesObservedSnapshot() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)
        let state = DesktopAppState()
        state.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        model.detailWarmupDelay = .milliseconds(300)
        await model.bootstrap()
        await model.selectSource("alpha")
        try await Task.sleep(nanoseconds: 100_000_000)

        let invalidated = ThreadSafeFlag()
        withObservationTracking {
            _ = model.detailSnapshot(for: "alpha")
        } onChange: {
            invalidated.setTrue()
        }

        let deadline = Date().addingTimeInterval(3)
        while !invalidated.value && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertTrue(invalidated.value)
    }

    func testHydratedSkillDocumentTabsRemainUnloadedUntilOpened() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        let detail = try XCTUnwrap(model.detailSnapshot(for: "alpha"))
        let document = try XCTUnwrap(detail.skills.first?.documents.first)

        XCTAssertFalse(document.isLoaded)
        XCTAssertTrue(document.content.isEmpty)
    }

    func testHydratedSkillDocumentContentFeedsSubtitleMetrics() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let model = try await fixture.makeModel()
        let detail = try XCTUnwrap(model.detailSnapshot(for: "alpha"))
        let skill = try XCTUnwrap(detail.skills.first)

        XCTAssertFalse(skill.documentContent.isEmpty)
        XCTAssertNotNil(DetailInfoLayout.wordCount(from: skill.documentContent))
    }

    func testSaveImportConfigurationSubmitsAtomicEditAndPreservesHiddenTargetsAndUpstreamSkills() async throws {
        let fixture = try TestFixture.install()
        var fixtureState = TestFixture.State.baseline
        fixtureState.omitDisabledBindingsTargets = true
        fixtureState.availableTargets = ["codex", "antigravity", "claude-code", "grok-build"]
        fixtureState.sources["devops-tools"] = TestFixture.SourceState(
            kind: "github",
            displayName: "DevOps Tools",
            locator: "https://github.com/acme/devops-tools",
            canonicalRepo: "acme/devops-tools",
            starCount: 42,
            metadataStatus: "ready",
            metadataProvider: "github",
            metadataReasonCode: nil,
            health: "ACTIVE",
            updatedAt: "2026-12-07T07:00:52.612Z",
            leafs: [
                TestFixture.LeafState(
                    id: "devops-tools:plugins/devops/skills/disk-hygiene",
                    linkName: "disk-hygiene",
                    name: "Disk Hygiene",
                    description: "Clean up disks.",
                    metadataWarnings: []
                ),
                TestFixture.LeafState(
                    id: "devops-tools:plugins/devops/skills/session-recovery",
                    linkName: "session-recovery",
                    name: "Session Recovery",
                    description: "Recover sessions.",
                    metadataWarnings: []
                ),
            ],
            selectedLeafIds: ["devops-tools:plugins/devops/skills/disk-hygiene"],
            enabledTargets: ["claude-code"],
            targetLeafIdsByTarget: [
                "claude-code": ["devops-tools:plugins/devops/skills/disk-hygiene"]
            ],
            applyFailures: []
        )
        try fixture.reset(state: fixtureState)

        let appState = DesktopAppState()
        appState.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map {
            AgentDisplayPreference(
                targetId: $0.targetId,
                isVisible: ["codex", "antigravity", "grok-build"].contains($0.targetId),
                sortOrder: $0.sortOrder
            )
        }

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        let container = ImportScreenContainer(state: appState, mainViewModel: model)
        let installedCard = ImportViewModel.Card(
            id: "acme/devops-tools",
            title: "DevOps Tools",
            locator: "https://github.com/acme/devops-tools",
            canonicalRepo: "acme/devops-tools",
            isInstalledLocally: true,
            aliases: [],
            summary: "",
            subtitle: "acme/devops-tools",
            stats: .init(skillCount: 3, downloadCount: nil, starCount: 42, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(
                    id: "skill_disk_hygiene",
                    title: "Disk Hygiene",
                    summary: "",
                    selectedByDefault: true,
                    selection: .init(uiId: "skill_disk_hygiene", selector: .repoPath("plugins/devops/skills/disk-hygiene"))
                ),
                .init(
                    id: "skill_session_recovery",
                    title: "Session Recovery",
                    summary: "",
                    selectedByDefault: true,
                    selection: .init(uiId: "skill_session_recovery", selector: .repoPath("plugins/devops/skills/session-recovery"))
                ),
                .init(
                    id: "skill_new_upstream_only",
                    title: "New Upstream Skill",
                    summary: "",
                    selectedByDefault: false,
                    selection: .init(uiId: "skill_new_upstream_only", selector: .repoPath("plugins/devops/skills/new-upstream-only"))
                ),
            ],
            targets: [
                .init(id: "codex", selectedByDefault: false),
                .init(id: "antigravity", selectedByDefault: false),
                .init(id: "grok-build", selectedByDefault: false),
            ]
        )

        func waitSettled() async {
            let deadline = ContinuousClock.now + .seconds(2)
            while ContinuousClock.now < deadline {
                let phase = model.saveState(for: "devops-tools").phase
                if phase != .saving && phase != .pending {
                    return
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        // Toggle all targets should issue a single atomic apply and preserve hidden claude-code.
        container.toggleAllTargets(for: installedCard)
        await waitSettled()
        XCTAssertEqual(model.saveState(for: "devops-tools").phase, .saved)
        XCTAssertEqual(fixture.loggedRequests().filter { $0.command == "apply" }.count, 1)
        XCTAssertEqual(model.draft(for: "devops-tools")?.enabledTargets, ["antigravity", "claude-code", "codex", "grok-build"])

        // Toggle all skills on an installed card that also lists an upstream-only skill should
        // issue a single atomic apply for all installed leaves and not conflict on the upstream-only skill.
        container.toggleAllSkills(for: installedCard)
        await waitSettled()
        XCTAssertEqual(model.saveState(for: "devops-tools").phase, .saved)
        XCTAssertEqual(fixture.loggedRequests().filter { $0.command == "apply" }.count, 2)
        XCTAssertEqual(
            model.draft(for: "devops-tools")?.selectedLeafIds,
            [
                "devops-tools:plugins/devops/skills/disk-hygiene",
                "devops-tools:plugins/devops/skills/session-recovery",
            ]
        )
    }

    func testImportPageTargetIdsFallbackWhenNoAgentsAreDetected() async throws {
        let fixture = try TestFixture.install()
        var fixtureState = TestFixture.State.baseline
        fixtureState.availableTargets = []
        fixtureState.sources["alpha"]?.enabledTargets = []
        fixtureState.sources["alpha"]?.targetLeafIdsByTarget = [:]
        try fixture.reset(state: fixtureState)

        let state = DesktopAppState()
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map {
            AgentDisplayPreference(
                targetId: $0.targetId,
                isVisible: ["codex", "zcode"].contains($0.targetId),
                sortOrder: $0.sortOrder
            )
        }

        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()

        XCTAssertEqual(model.importPageTargetIds, model.visibleTargets.map(\.id))
        XCTAssertEqual(model.importPageTargetIds, ["codex", "zcode"])
    }

    func testUpdateFromHomeInvalidatesCachedDetailProjectionAndPreparedContent() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        let addedSkill = TestFixture.LeafState(
            id: "alpha-c",
            linkName: "audit",
            name: "audit",
            description: "Fresh audit skill.",
            metadataWarnings: []
        )
        var updatedAlpha = try XCTUnwrap(state.sources["alpha"])
        updatedAlpha.updatedAt = "2026-03-27T00:00:00Z"
        updatedAlpha.leafs.append(addedSkill)
        state.pendingUpdatesBySourceId = [
            "alpha": TestFixture.State.PendingUpdateState(
                result: TestFixture.State.UpdateResultState(
                    changed: true,
                    addedLeafIds: [addedSkill.id],
                    removedLeafIds: [],
                    invalidatedLeafIds: []
                ),
                nextSource: updatedAlpha
            )
        ]
        try fixture.reset(state: state)

        let appState = DesktopAppState()
        appState.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()
        await model.selectSource("alpha")
        try await fixture.waitForDetailHydration(model, sourceId: "alpha")
        XCTAssertTrue(model.hasFreshDetailProjection(for: "alpha"))
        XCTAssertTrue(model.hasPreparedOrScheduledDetailContent(for: "alpha"))

        // Navigate back to Home and update alpha from there.
        appState.view.currentRoute = .home
        await model.updateSource("alpha")

        XCTAssertFalse(model.hasFreshDetailProjection(for: "alpha"))
        XCTAssertFalse(model.hasPreparedOrScheduledDetailContent(for: "alpha"))

        // Re-entering Detail should inspect again and show the newly added skill.
        let detailContainer = DetailScreenContainer(
            state: appState,
            detailSnapshot: { [weak model] sourceId in model?.detailSnapshot(for: sourceId) },
            shouldInspectDetail: { [weak model] sourceId in model?.shouldInspectDetail(for: sourceId) ?? false },
            selectSource: { [weak model] sourceId in await model?.selectSource(sourceId) }
        )
        appState.view.currentRoute = .detail(sourceId: "alpha")
        await detailContainer.enterDetail(sourceId: "alpha")
        try await fixture.waitForDetailHydration(model, sourceId: "alpha", timeoutNanoseconds: 3_000_000_000)

        XCTAssertTrue(model.hasFreshDetailProjection(for: "alpha"))
        XCTAssertTrue(model.detailSnapshot(for: "alpha")?.skills.contains(where: { $0.id == addedSkill.id }) == true)
    }

    func testCopyAgentConfigurationUpdatesPreviouslySavedGroupCards() async throws {
        let fixture = try TestFixture.install()
        try fixture.reset(state: .baseline)

        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        await model.bootstrap()

        // Edit alpha first so it enters .saved phase.
        await model.setSkillEnabled("alpha-b", enabled: true, sourceId: "alpha")
        XCTAssertEqual(model.saveState(for: "alpha").phase, .saved)
        XCTAssertEqual(model.draft(for: "alpha")?.enabledTargets, ["claude-code"])

        // Copy configuration from claude-code -> cursor; previously .saved alpha must reflect cursor.
        let ok = await model.copyAgentConfiguration(
            fromAgentId: "claude-code",
            toAgentIds: ["cursor"],
            conflictPolicy: "replace-target-agent"
        )
        XCTAssertTrue(ok)
        XCTAssertEqual(model.draft(for: "alpha")?.enabledTargets, ["claude-code", "cursor"])
        XCTAssertEqual(
            model.groupCards.first(where: { $0.id == "alpha" })?.targets.first(where: { $0.id == "cursor" })?.isEnabled,
            true
        )
    }

    func testOutOfOrderAgentEffectiveSummaryDoesNotClobberNewerResult() async throws {
        let fixture = try TestFixture.install()
        var state = TestFixture.State.baseline
        state.agentEffectivePayloads = [
            TestFixture.State.AgentEffectivePayload(
                delayMs: 150,
                enabledGroupIds: ["alpha"],
                skills: [["sourceId": "alpha", "leafId": "alpha-a", "groupTitle": "Alpha", "skillTitle": "Stale Skill"]]
            ),
            TestFixture.State.AgentEffectivePayload(
                delayMs: 0,
                enabledGroupIds: ["alpha", "beta"],
                skills: [
                    ["sourceId": "alpha", "leafId": "alpha-a", "groupTitle": "Alpha", "skillTitle": "Fresh Skill 1"],
                    ["sourceId": "beta", "leafId": "beta-a", "groupTitle": "Beta", "skillTitle": "Fresh Skill 2"],
                ]
            ),
        ]
        try fixture.reset(state: state)

        let model = try await fixture.makeModel()
        async let staleLoad: Void = model.loadAgentEffectiveSummary(agentId: "claude-code")
        try? await Task.sleep(for: .milliseconds(25))
        async let freshLoad: Void = model.loadAgentEffectiveSummary(agentId: "claude-code")
        _ = await (staleLoad, freshLoad)

        let summary = try XCTUnwrap(model.agentEffectiveSummary(for: "claude-code"))
        XCTAssertEqual(summary.groupCount, 2)
        XCTAssertEqual(summary.skills.map(\.skillTitle), ["Fresh Skill 1", "Fresh Skill 2"])
    }

    func testGetParentSelectionStateIgnoresStaleLeafIds() {
        XCTAssertEqual(
            getParentSelectionState(TreeSelectionState(allLeafIds: ["a"], selectedLeafIds: ["stale"])),
            .empty
        )
        XCTAssertEqual(
            getParentSelectionState(TreeSelectionState(allLeafIds: ["a"], selectedLeafIds: ["a", "stale"])),
            .full
        )
        XCTAssertEqual(
            toggleParent(TreeSelectionState(allLeafIds: ["a"], selectedLeafIds: ["stale"])).selectedLeafIds,
            ["a"]
        )
    }

    private func heavySkillDocument(name: String) -> String {
        let repeatedSection = String(repeating: """
        ## Notes

        This is intentionally heavy markdown content for \(name).
        It exists to exercise background detail warmup work without changing behavior.

        - step one
        - step two
        - step three

        ```swift
        let value = "\(name)"
        print(value)
        ```

        """, count: 260)

        return """
        ---
        name: \(name)
        description: Heavy \(name).
        ---

        # \(name)

        \(repeatedSection)

        Final verification line.
        """
    }

    private func heavyReferenceDocument(index: Int) -> String {
        let body = String(repeating: """
        # Reference \(index)

        This reference document is intentionally large to stress detail warmup scheduling.

        ```json
        { "index": \(index), "status": "heavy" }
        ```

        """, count: 32)

        return """
        ---
        name: reference-\(index)
        description: Heavy reference \(index)
        ---

        \(body)
        """
    }
}

private extension Array where Element == FileTreeItem {
    func containsSkillRoot(skillId: String) -> Bool {
        for item in self {
            if item.skillId == skillId, item.isSkillRoot {
                return true
            }
            if item.children.containsSkillRoot(skillId: skillId) {
                return true
            }
        }
        return false
    }
}

private final class ThreadSafeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue = false

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storedValue
    }

    func setTrue() {
        lock.lock()
        storedValue = true
        lock.unlock()
    }
}

@MainActor
private struct TestFixture {
    struct LeafState: Codable, Equatable {
        var id: String
        var linkName: String
        var name: String
        var description: String
        var metadataWarnings: [String]
    }

    struct SourceState: Codable, Equatable {
        var kind: String
        var displayName: String
        var originalDisplayName: String? = nil
        var locator: String
        var canonicalRepo: String? = nil
        var originLocator: String? = nil
        var selectionMode: String? = nil
        var starCount: Int?
        var metadataStatus: String?
        var metadataProvider: String?
        var metadataReasonCode: String?
        var health: String
        var updatedAt: String
        var leafs: [LeafState]
        var selectedLeafIds: [String]
        var enabledTargets: [String]
        var targetLeafIdsByTarget: [String: [String]]
        var applyFailures: [String]
        var renameFailures: [String] = []
        var sourceSnapshotTitle: String? = nil
        var enrichmentSourceSnapshotTitle: String? = nil
        var sourceSnapshotSkillCount: Int? = nil
        var inspectEnrichmentTotalInstalls: Int? = nil
        var inspectEnrichmentGroupPath: String? = nil
        var omitsInspectEnrichmentMetadata: Bool? = nil
    }

    struct State: Codable, Equatable {
        struct UpdateResultState: Codable, Equatable {
            var changed: Bool
            var addedLeafIds: [String]
            var removedLeafIds: [String]
            var invalidatedLeafIds: [String]
        }

        struct PendingUpdateState: Codable, Equatable {
            var result: UpdateResultState
            var nextSource: SourceState?
        }

        struct AgentEffectivePayload: Codable, Equatable {
            var delayMs: Int?
            var enabledGroupIds: [String]
            var skills: [[String: String]]
        }

        var availableTargets: [String]
        var sources: [String: SourceState]
        var pinnedSourceIds: [String]
        var listDelayMilliseconds: Int? = nil
        var inspectDelayMilliseconds: Int? = nil
        var inspectEnrichmentDelayMilliseconds: Int? = nil
        var updateDelayMilliseconds: Int? = nil
        var updateResponseIncludesWorkspace = false
        var omitsUpdateItems = false
        var updateFailuresBySourceId: [String: String] = [:]
        var inspectFailuresRemainingBySourceId: [String: Int] = [:]
        var inspectPayloadModeBySourceId: [String: String] = [:]
        var pendingUpdatesBySourceId: [String: PendingUpdateState] = [:]
        var omitDisabledBindingsTargets = true
        var agentEffectivePayloads: [AgentEffectivePayload] = []

        static let baseline = State(
            availableTargets: ["cursor", "claude-code"],
            sources: [
                "alpha": SourceState(
                    kind: "clawhub",
                    displayName: "AlphaHub",
                    locator: "https://github.com/acme/alpha-hub",
                    starCount: 1200,
                    metadataStatus: "ready",
                    metadataProvider: "clawhub",
                    metadataReasonCode: nil,
                    health: "HEALTHY",
                    updatedAt: "2026-03-26T00:00:00Z",
                    leafs: [
                        LeafState(id: "alpha-a", linkName: "browse", name: "browse", description: "Browse things.", metadataWarnings: []),
                        LeafState(id: "alpha-b", linkName: "review", name: "review", description: "Review things.", metadataWarnings: [])
                    ],
                    selectedLeafIds: [],
                    enabledTargets: ["claude-code"],
                    targetLeafIdsByTarget: [
                        "claude-code": ["alpha-a"],
                        "cursor": ["alpha-b"]
                    ],
                    applyFailures: []
                ),
                "beta": SourceState(
                    kind: "clawhub",
                    displayName: "BetaHub",
                    locator: "https://github.com/acme/beta-hub",
                    starCount: 88,
                    metadataStatus: "ready",
                    metadataProvider: "clawhub",
                    metadataReasonCode: nil,
                    health: "HEALTHY",
                    updatedAt: "2026-03-26T00:00:00Z",
                    leafs: [
                        LeafState(id: "beta-a", linkName: "draft", name: "draft", description: "Draft things.", metadataWarnings: []),
                        LeafState(id: "beta-b", linkName: "ship", name: "ship", description: "Ship things.", metadataWarnings: [])
                    ],
                    selectedLeafIds: [],
                    enabledTargets: [],
                    targetLeafIdsByTarget: [:],
                    applyFailures: []
                )
            ],
            pinnedSourceIds: []
        )

        static let failureBaseline = State(
            availableTargets: ["cursor", "claude-code"],
            sources: [
                "alpha": SourceState(
                    kind: "clawhub",
                    displayName: "AlphaHub",
                    locator: "https://github.com/acme/alpha-hub",
                    starCount: 1200,
                    metadataStatus: "ready",
                    metadataProvider: "clawhub",
                    metadataReasonCode: nil,
                    health: "HEALTHY",
                    updatedAt: "2026-03-26T00:00:00Z",
                    leafs: [
                        LeafState(id: "alpha-a", linkName: "browse", name: "browse", description: "Browse things.", metadataWarnings: []),
                        LeafState(id: "alpha-b", linkName: "review", name: "review", description: "Review things.", metadataWarnings: [])
                    ],
                    selectedLeafIds: ["alpha-a"],
                    enabledTargets: ["claude-code"],
                    targetLeafIdsByTarget: [
                        "claude-code": ["alpha-a"],
                        "cursor": ["alpha-b"]
                    ],
                    applyFailures: [
                        "Primary cause: missing leaf mapping",
                        "Secondary cause: stale target state"
                    ]
                ),
                "beta": SourceState(
                    kind: "clawhub",
                    displayName: "BetaHub",
                    locator: "https://github.com/acme/beta-hub",
                    starCount: 88,
                    metadataStatus: "ready",
                    metadataProvider: "clawhub",
                    metadataReasonCode: nil,
                    health: "HEALTHY",
                    updatedAt: "2026-03-26T00:00:00Z",
                    leafs: [
                        LeafState(id: "beta-a", linkName: "draft", name: "draft", description: "Draft things.", metadataWarnings: []),
                        LeafState(id: "beta-b", linkName: "ship", name: "ship", description: "Ship things.", metadataWarnings: [])
                    ],
                    selectedLeafIds: [],
                    enabledTargets: [],
                    targetLeafIdsByTarget: [:],
                    applyFailures: []
                )
            ],
            pinnedSourceIds: []
        )
    }

    struct LoggedRequest: Codable {
        let command: String
        let payload: [String: AnyJSON]?
    }

    struct AnyJSON: Codable {
        let value: Any

        init(_ value: Any) {
            self.value = value
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let boolValue = try? container.decode(Bool.self) {
                value = boolValue
            } else if let intValue = try? container.decode(Int.self) {
                value = intValue
            } else if let doubleValue = try? container.decode(Double.self) {
                value = doubleValue
            } else if let stringValue = try? container.decode(String.self) {
                value = stringValue
            } else if let arrayValue = try? container.decode([AnyJSON].self) {
                value = arrayValue.map(\.value)
            } else if let dictionaryValue = try? container.decode([String: AnyJSON].self) {
                value = dictionaryValue.mapValues(\.value)
            } else if container.decodeNil() {
                value = NSNull()
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch value {
            case let boolValue as Bool:
                try container.encode(boolValue)
            case let intValue as Int:
                try container.encode(intValue)
            case let doubleValue as Double:
                try container.encode(doubleValue)
            case let stringValue as String:
                try container.encode(stringValue)
            case let arrayValue as [Any]:
                try container.encode(arrayValue.map(AnyJSON.init))
            case let dictionaryValue as [String: Any]:
                try container.encode(dictionaryValue.mapValues(AnyJSON.init))
            case is NSNull:
                try container.encodeNil()
            default:
                try container.encodeNil()
            }
        }
    }

    private let stateURL: URL
    private let logURL: URL
    private let rootURL: URL

    static func install() throws -> TestFixture {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillflow-desktop-selection-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)

        let helperURL = rootURL.appendingPathComponent("bridge-helper.js")
        let stateURL = rootURL.appendingPathComponent("state.json")
        let logURL = rootURL.appendingPathComponent("requests.log")
        let helperScript = Self.helperScriptTemplate
            .replacingOccurrences(of: "__STATE_PATH__", with: jsStringLiteral(stateURL.path))
            .replacingOccurrences(of: "__LOG_PATH__", with: jsStringLiteral(logURL.path))
            .replacingOccurrences(of: "__ROOT_PATH__", with: jsStringLiteral(rootURL.path))

        try helperScript.write(to: helperURL, atomically: true, encoding: .utf8)
        try Data("".utf8).write(to: logURL)

        setenv("SKILL_FLOW_DESKTOP_HELPER_OVERRIDE", helperURL.path, 1)

        return TestFixture(stateURL: stateURL, logURL: logURL, rootURL: rootURL)
    }

    func reset(state: State) throws {
        try writeState(state)
        try Data("".utf8).write(to: logURL)
        try writeSkillDocuments(state: state)
    }

    func writeState(_ state: State) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: stateURL)
    }

    func readState() throws -> State {
        let data = try Data(contentsOf: stateURL)
        return try JSONDecoder().decode(State.self, from: data)
    }

    func makeModel() async throws -> MainViewModel {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)
        await model.bootstrap()
        switch model.loadState {
        case .ready:
            break
        default:
            XCTFail("Expected model to be ready after bootstrap")
        }
        XCTAssertEqual(model.selectedGroupId, "alpha")
        await model.selectSource("alpha")
        try await waitForDetailHydration(model, sourceId: "alpha")
        return model
    }

    func waitForDetailHydration(
        _ model: MainViewModel,
        sourceId: String,
        timeoutNanoseconds: UInt64 = 3_000_000_000
    ) async throws {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutNanoseconds) / 1_000_000_000)
        while Date() < deadline {
            if let detail = model.detailSnapshot(for: sourceId),
               !detail.groupDocuments.isEmpty,
               !detail.fileTree.isEmpty,
               detail.skills.allSatisfy({ !$0.documents.isEmpty }) {
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Timed out waiting for detail hydration for \(sourceId)")
    }

    func waitForLoggedRequest(
        command: String,
        sourceId: String? = nil,
        minimumCount: Int = 1,
        model: MainViewModel? = nil,
        expectedDetailTitle: String? = nil,
        expectedDownloadCount: Int? = nil,
        timeoutNanoseconds: UInt64 = 3_000_000_000
    ) async throws {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutNanoseconds) / 1_000_000_000)
        while Date() < deadline {
            let matchingRequests = loggedRequests().filter { request in
                guard request.command == command else {
                    return false
                }
                if let sourceId {
                    return request.payload?["sourceId"]?.value as? String == sourceId
                }
                return true
            }
            let hasExpectedRequestCount = matchingRequests.count >= minimumCount
            let hasExpectedDetailTitle = expectedDetailTitle.map { expectedTitle in
                guard let sourceId, let model else {
                    return false
                }
                return model.detailSnapshot(for: sourceId)?.title == expectedTitle
            } ?? true
            let hasExpectedDownloadCount = expectedDownloadCount.map { expectedDownloadCount in
                guard let sourceId, let model else {
                    return false
                }
                return model.detailSnapshot(for: sourceId)?.groupStats.downloadCount == expectedDownloadCount
            } ?? true
            if hasExpectedRequestCount, hasExpectedDetailTitle, hasExpectedDownloadCount {
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Timed out waiting for \(command) request")
    }

    func loggedRequests() -> [LoggedRequest] {
        guard let raw = try? String(contentsOf: logURL, encoding: .utf8), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }

        return raw
            .split(whereSeparator: \.isNewline)
            .compactMap { line in
                guard let data = String(line).data(using: .utf8) else { return nil }
                return try? JSONDecoder().decode(LoggedRequest.self, from: data)
            }
    }

    func removeSkillDocument(sourceId: String, leafId: String) throws {
        let url = rootURL
            .appendingPathComponent("docs", isDirectory: true)
            .appendingPathComponent(sourceId, isDirectory: true)
            .appendingPathComponent(leafId, isDirectory: true)
            .appendingPathComponent("SKILL.md")
        try FileManager.default.removeItem(at: url)
    }

    func writeSkillDocument(sourceId: String, leafId: String, content: String) throws {
        let directoryURL = rootURL
            .appendingPathComponent("docs", isDirectory: true)
            .appendingPathComponent(sourceId, isDirectory: true)
            .appendingPathComponent(leafId, isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let url = directoryURL.appendingPathComponent("SKILL.md")
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    func replaceSkillDocumentWithDirectory(sourceId: String, leafId: String) throws {
        let url = rootURL
            .appendingPathComponent("docs", isDirectory: true)
            .appendingPathComponent(sourceId, isDirectory: true)
            .appendingPathComponent(leafId, isDirectory: true)
            .appendingPathComponent("SKILL.md", isDirectory: false)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func writeReferenceDocument(sourceId: String, leafId: String, name: String, content: String) throws {
        let referencesURL = rootURL
            .appendingPathComponent("docs", isDirectory: true)
            .appendingPathComponent(sourceId, isDirectory: true)
            .appendingPathComponent(leafId, isDirectory: true)
            .appendingPathComponent("references", isDirectory: true)
        try FileManager.default.createDirectory(at: referencesURL, withIntermediateDirectories: true)
        try content.write(
            to: referencesURL.appendingPathComponent(name),
            atomically: true,
            encoding: .utf8
        )
    }

    func writeAgentDocument(sourceId: String, leafId: String, name: String, content: String) throws {
        let agentsURL = rootURL
            .appendingPathComponent("docs", isDirectory: true)
            .appendingPathComponent(sourceId, isDirectory: true)
            .appendingPathComponent(leafId, isDirectory: true)
            .appendingPathComponent("agents", isDirectory: true)
        try FileManager.default.createDirectory(at: agentsURL, withIntermediateDirectories: true)
        try content.write(
            to: agentsURL.appendingPathComponent(name),
            atomically: true,
            encoding: .utf8
        )
    }

    func writeSkillSidecarDocument(sourceId: String, leafId: String, name: String, content: String) throws {
        let folderURL = rootURL
            .appendingPathComponent("docs", isDirectory: true)
            .appendingPathComponent(sourceId, isDirectory: true)
            .appendingPathComponent(leafId, isDirectory: true)
        try content.write(
            to: folderURL.appendingPathComponent(name),
            atomically: true,
            encoding: .utf8
        )
    }

    func writeGroupDocument(sourceId: String, name: String, content: String) throws {
        let folderURL = rootURL
            .appendingPathComponent("docs", isDirectory: true)
            .appendingPathComponent(sourceId, isDirectory: true)
        try content.write(
            to: folderURL.appendingPathComponent(name),
            atomically: true,
            encoding: .utf8
        )
    }

    func setModificationDate(_ date: Date, forGroupDocumentIn sourceId: String, name: String) throws {
        let url = rootURL
            .appendingPathComponent("docs", isDirectory: true)
            .appendingPathComponent(sourceId, isDirectory: true)
            .appendingPathComponent(name)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    private func writeSkillDocuments(state: State) throws {
        let docsRoot = rootURL.appendingPathComponent("docs", isDirectory: true)
        try? FileManager.default.removeItem(at: docsRoot)
        try FileManager.default.createDirectory(at: docsRoot, withIntermediateDirectories: true)

        for (sourceId, source) in state.sources {
            let sourceRoot = docsRoot.appendingPathComponent(sourceId, isDirectory: true)
            try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
            try """
            # \(source.displayName)

            Root README for \(sourceId).
            """.write(to: sourceRoot.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
            try """
            # \(source.displayName) README.zh

            Chinese README for \(sourceId).
            """.write(to: sourceRoot.appendingPathComponent("README.zh.md"), atomically: true, encoding: .utf8)
            try """
            # Changelog

            Changes for \(sourceId).
            """.write(to: sourceRoot.appendingPathComponent("CHANGELOG.md"), atomically: true, encoding: .utf8)

            for leaf in source.leafs {
                let leafDir = sourceRoot.appendingPathComponent(leaf.id, isDirectory: true)
                try FileManager.default.createDirectory(at: leafDir, withIntermediateDirectories: true)
                let content = """
                ---
                name: \(leaf.name)
                description: \(leaf.description)
                ---

                # \(leaf.name)

                \(leaf.description)

                ## Usage

                Run this skill when you need the \(leaf.name) workflow.

                ## Notes

                Final verification line.
                """
                try content.write(to: leafDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            }
        }
    }

    private static func jsStringLiteral(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
    }

    private static let helperScriptTemplate = """
    const fs = require('fs');
    const path = require('path');

    const statePath = '__STATE_PATH__';
    const logPath = '__LOG_PATH__';
    const rootPath = '__ROOT_PATH__';

    function readState() {
      try {
        return JSON.parse(fs.readFileSync(statePath, 'utf8'));
      } catch (error) {
        return {
          availableTargets: [],
          sources: {}
        };
      }
    }

    function writeState(state) {
      fs.writeFileSync(statePath, JSON.stringify(state, null, 2));
    }

    function logRequest(request) {
      fs.appendFileSync(logPath, JSON.stringify({
        command: request.command,
        payload: request.payload ?? null
      }) + '\\n');
    }

    function buildSummaries(state) {
      const targetIds = state.availableTargets || [];
      return Object.entries(state.sources || {}).map(([sourceId, source]) => {
        const enabledTargets = source.enabledTargets || [];
        const bindingsTargets = {};
        for (const targetId of targetIds) {
          const isEnabled = enabledTargets.includes(targetId);
          if (state.omitDisabledBindingsTargets && !isEnabled) {
            continue;
          }
          bindingsTargets[targetId] = {
            enabled: isEnabled,
            leafIds: (source.targetLeafIdsByTarget && source.targetLeafIdsByTarget[targetId]) || []
          };
        }

        return {
          source: {
            id: sourceId,
            kind: source.kind,
            displayName: source.displayName,
            originalDisplayName: source.originalDisplayName || source.displayName,
            locator: source.locator,
            ...(source.canonicalRepo ? { canonicalRepo: source.canonicalRepo } : {}),
            ...(source.originLocator ? { originLocator: source.originLocator } : {}),
            ...(source.selectionMode ? { selectionMode: source.selectionMode } : {})
          },
          lock: {
            updatedAt: source.updatedAt || '-'
          },
          leafs: (source.leafs || []).map((leaf) => ({
            id: leaf.id,
            linkName: leaf.linkName,
            name: leaf.name,
            description: leaf.description,
            metadataWarnings: leaf.metadataWarnings || []
          })),
          bindings: {
            selectedLeafIds: source.selectedLeafIds || [],
            targets: bindingsTargets
          },
          health: source.health || 'HEALTHY',
          issueCounts: {
            warning: 0,
            error: 0
          }
        };
      });
    }

    function buildSourceSnapshot(source, title) {
      return {
        canonicalRepo: source.locator.replace(/^https:\\/\\/github.com\\//, ''),
        title,
        sourceUrl: source.locator,
        repoUrl: source.locator,
        repoLabel: source.locator.replace(/^https:\\/\\/github.com\\//, ''),
        provider: source.metadataProvider || 'clawhub',
        skillCount: source.sourceSnapshotSkillCount ?? ((source.leafs || []).length),
        owner: {
          slug: 'acme',
          sourceUrl: 'https://github.com/acme'
        },
        repoStars: source.starCount ?? null,
        skills: []
      };
    }

    function buildGroupCardEnrichment(state) {
      return Object.fromEntries(Object.entries(state.sources || {}).map(([sourceId, source]) => {
        const status = source.metadataStatus || 'ready';
        const provider = source.metadataProvider || 'clawhub';
        const groupPath = path.join(rootPath, 'docs', sourceId);
        const sourceMetadata = status === 'ready'
          ? {
              status: 'ready',
              provider,
              data: {
                provider,
                starCount: source.starCount ?? null,
                totalInstalls: 5045,
                weeklyInstalls: 4921,
                downloadCount: 211898,
                ownerHandle: '@steipete',
                ownerDisplayName: 'Peter Steinberger'
              }
            }
          : {
              status,
              provider,
              ...(source.metadataReasonCode ? { reasonCode: source.metadataReasonCode } : {}),
              ...(status === 'failed' ? { retryable: true } : {})
            };

        return [sourceId, {
          sourceMetadata,
          groupPath,
          ...(source.enrichmentSourceSnapshotTitle ? {
            sourceSnapshot: buildSourceSnapshot(source, source.enrichmentSourceSnapshotTitle)
          } : {})
        }];
      }));
    }

    function buildInspectPayload(state, sourceId) {
      const source = (state.sources || {})[sourceId] || {};
      const targetIds = state.availableTargets || [];
      const bindingsTargets = {};
      for (const targetId of targetIds) {
        bindingsTargets[targetId] = {
          enabled: (source.enabledTargets || []).includes(targetId),
          leafIds: (source.targetLeafIdsByTarget && source.targetLeafIdsByTarget[targetId]) || []
        };
      }

      return {
        summary: buildSummaries(state).find((item) => item.source.id === sourceId) || null,
        source: {
          id: sourceId,
          kind: source.kind,
          displayName: source.displayName,
          originalDisplayName: source.originalDisplayName || source.displayName,
          locator: source.locator,
          ...(source.canonicalRepo ? { canonicalRepo: source.canonicalRepo } : {}),
          ...(source.originLocator ? { originLocator: source.originLocator } : {}),
          addedAt: '2026-03-25T12:00:00Z',
          selectionMode: source.selectionMode || 'selected'
        },
        binding: {
          selectedLeafIds: source.selectedLeafIds || [],
          targets: bindingsTargets
        },
        leafs: (source.leafs || []).map((leaf) => ({
          id: leaf.id,
          sourceId,
          title: leaf.name,
          name: leaf.name,
          linkName: leaf.linkName,
          description: leaf.description,
          relativePath: `${leaf.id}`,
          absolutePath: path.join(rootPath, 'docs', sourceId, leaf.id),
          skillFilePath: path.join(rootPath, 'docs', sourceId, leaf.id, 'SKILL.md'),
          metadataWarnings: leaf.metadataWarnings || []
        })),
        deployments: (source.enabledTargets || []).map((target) => ({
          sourceId,
          leafId: ((source.targetLeafIdsByTarget && source.targetLeafIdsByTarget[target]) || [])[0] || null,
          target,
          status: 'active'
        })),
        ...(source.sourceSnapshotTitle ? {
          sourceSnapshot: buildSourceSnapshot(source, source.sourceSnapshotTitle)
        } : {})
      };
    }

    function responseFor(request, ok, data, warnings, errors) {
      return {
        protocolVersion: '1.0',
        requestId: request.requestId || null,
        command: request.command,
        ok,
        data: data === undefined ? null : data,
        warnings: warnings || [],
        errors: errors || []
      };
    }

    function main() {
      const request = JSON.parse(fs.readFileSync(0, 'utf8'));
      const state = readState();
      logRequest(request);

      if (request.command === 'bootstrap') {
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          availableTargets: state.availableTargets || [],
          pinnedSourceIds: state.pinnedSourceIds || [],
          summaries: buildSummaries(state),
          groupCardEnrichmentBySourceId: buildGroupCardEnrichment(state),
          audit: {
            issues: []
          },
          initialDrafts: Object.fromEntries(Object.entries(state.sources || {}).map(([sourceId, source]) => {
            const enabledTargets = source.enabledTargets || [];
            const targetLeafIdsByTarget = source.targetLeafIdsByTarget || {};
            const allLeafIds = (source.leafs || []).map((leaf) => leaf.id);
            const selectedLeafIds = source.selectionMode === 'all'
              ? allLeafIds
              : ((source.selectedLeafIds && source.selectedLeafIds.length > 0)
                  ? source.selectedLeafIds
                  : enabledTargets.flatMap((target) => targetLeafIdsByTarget[target] || []));
            return [sourceId, {
              selectedLeafIds,
              enabledTargets
            }];
          }))
        }, [], [])));
        return;
      }

      if (request.command === 'list') {
        const response = JSON.stringify(responseFor(request, true, {
          availableTargets: state.availableTargets || [],
          pinnedSourceIds: state.pinnedSourceIds || [],
          summaries: buildSummaries(state),
          groupCardEnrichmentBySourceId: buildGroupCardEnrichment(state)
        }, [], []));
        if (state.listDelayMilliseconds > 0) {
          setTimeout(() => process.stdout.write(response), state.listDelayMilliseconds);
        } else {
          process.stdout.write(response);
        }
        return;
      }

      if (request.command === 'uninstall') {
        const sourceIds = Array.isArray(request.payload?.sourceIds) ? request.payload.sourceIds : [];
        for (const sourceId of sourceIds) {
          delete state.sources[sourceId];
        }
        writeState(state);
        process.stdout.write(JSON.stringify(responseFor(request, true, { removedSourceIds: sourceIds }, [], [])));
        return;
      }

      if (request.command === 'inspect') {
        const sourceId = request.payload && request.payload.sourceId;
        const failuresRemaining = state.inspectFailuresRemainingBySourceId?.[sourceId] || 0;
        if (failuresRemaining > 0) {
          state.inspectFailuresRemainingBySourceId[sourceId] = failuresRemaining - 1;
          writeState(state);
          const response = JSON.stringify(responseFor(request, false, null, [], [{
            code: 'inspect_failed',
            message: 'Detail inspect failed.'
          }]));
          if (state.inspectDelayMilliseconds > 0) {
            setTimeout(() => process.stdout.write(response), state.inspectDelayMilliseconds);
          } else {
            process.stdout.write(response);
          }
          return;
        }
        const payloadMode = state.inspectPayloadModeBySourceId?.[sourceId];
        let inspectPayload = buildInspectPayload(state, sourceId);
        if (payloadMode === 'missing') {
          inspectPayload = null;
        } else if (payloadMode === 'malformed') {
          inspectPayload = ['not-a-detail-payload'];
        } else if (payloadMode === 'mismatched') {
          inspectPayload.source.id = `${sourceId}-other`;
        } else if (payloadMode === 'incomplete') {
          delete inspectPayload.binding;
        }
        const response = JSON.stringify(responseFor(request, true, inspectPayload, [], []));
        if (state.inspectDelayMilliseconds > 0) {
          setTimeout(() => process.stdout.write(response), state.inspectDelayMilliseconds);
        } else {
          process.stdout.write(response);
        }
        return;
      }

      if (request.command === 'inspect-enrichment') {
        const sourceId = request.payload && request.payload.sourceId;
        const source = (state.sources || {})[sourceId] || {};
        if (source.omitsInspectEnrichmentMetadata) {
          const response = JSON.stringify(responseFor(request, true, {}, [], []));
          if (state.inspectEnrichmentDelayMilliseconds > 0) {
            setTimeout(() => process.stdout.write(response), state.inspectEnrichmentDelayMilliseconds);
          } else {
            process.stdout.write(response);
          }
          return;
        }
        const sourceMetadata = (() => {
          const status = source.metadataStatus || 'ready';
          const provider = source.metadataProvider || 'clawhub';
          if (status === 'ready') {
            return {
              status: 'ready',
              provider,
              data: {
                provider,
                starCount: source.starCount ?? null,
                totalInstalls: source.inspectEnrichmentTotalInstalls ?? 5045,
                weeklyInstalls: 4921,
                downloadCount: 211898,
                ownerHandle: '@steipete',
                ownerDisplayName: 'Peter Steinberger'
              }
            };
          }

          const metadata = {
            status,
            provider
          };
          if (source.metadataReasonCode) {
            metadata.reasonCode = source.metadataReasonCode;
          }
          if (status === 'failed') {
            metadata.retryable = true;
          }
          return metadata;
        })();
        const response = JSON.stringify(responseFor(request, true, {
          sourceMetadata,
          ...(source.inspectEnrichmentGroupPath ? { groupPath: source.inspectEnrichmentGroupPath } : {}),
          ...(source.enrichmentSourceSnapshotTitle ? {
            sourceSnapshot: buildSourceSnapshot(source, source.enrichmentSourceSnapshotTitle)
          } : {})
        }, [], []));
        if (state.inspectEnrichmentDelayMilliseconds > 0) {
          setTimeout(() => process.stdout.write(response), state.inspectEnrichmentDelayMilliseconds);
        } else {
          process.stdout.write(response);
        }
        return;
      }

      if (request.command === 'apply') {
        const sourceId = request.payload && request.payload.sourceId;
        const draft = request.payload && request.payload.draft ? request.payload.draft : {};
        const failures = ((state.sources || {})[sourceId] || {}).applyFailures || [];
        if (failures.length > 0) {
          process.stdout.write(JSON.stringify(responseFor(request, false, null, [], failures.map((message) => ({
            code: 'apply_failed',
            message
          })))));
          return;
        }

        if (!state.sources || !state.sources[sourceId]) {
          process.stdout.write(JSON.stringify(responseFor(request, false, null, [], [{
            code: 'missing_source',
            message: 'Unknown source.'
          }])));
          return;
        }

        state.sources[sourceId].selectedLeafIds = draft.selectedLeafIds || [];
        state.sources[sourceId].enabledTargets = draft.enabledTargets || [];
        state.sources[sourceId].targetLeafIdsByTarget = Object.fromEntries(
          (state.availableTargets || []).map((targetId) => [
            targetId,
            (draft.enabledTargets || []).includes(targetId)
              ? (draft.selectedLeafIds || [])
              : []
          ])
        );
        writeState(state);
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          actions: [],
          draft: {
            selectedLeafIds: state.sources[sourceId].selectedLeafIds,
            enabledTargets: state.sources[sourceId].enabledTargets
          },
          summary: buildSummaries(state).find((item) => item.source.id === sourceId) || null,
          inspect: buildInspectPayload(state, sourceId)
        }, [], [])));
        return;
      }

      if (request.command === 'rename-source') {
        const sourceId = request.payload?.sourceId;
        const displayName = String(request.payload?.displayName || '').trim();
        const renameFailures = ((state.sources || {})[sourceId] || {}).renameFailures || [];
        if (renameFailures.length > 0) {
          process.stdout.write(JSON.stringify(responseFor(request, false, null, [], renameFailures.map((message) => ({
            code: 'SOURCE_NOT_FOUND',
            message
          })))));
          return;
        }
        if (!state.sources[sourceId]) {
          process.stdout.write(JSON.stringify(responseFor(request, false, null, [], [{
            code: 'SOURCE_NOT_FOUND',
            message: `Skills group id '${sourceId}' is not registered.`
          }])));
          return;
        }
        const originalDisplayName = state.sources[sourceId].originalDisplayName || state.sources[sourceId].displayName;
        const resolvedDisplayName = displayName.length === 0 ? originalDisplayName : displayName;
        state.sources[sourceId].displayName = resolvedDisplayName;
        writeState(state);
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          sourceId,
          displayName: resolvedDisplayName,
          originalDisplayName,
          isResetToOriginal: resolvedDisplayName.trim() === String(originalDisplayName).trim()
        }, [], [])));
        return;
      }

      if (request.command === 'update') {
        if (state.updateDelayMilliseconds > 0) {
          Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, state.updateDelayMilliseconds);
        }
        const requestedSourceIds = Array.isArray(request.payload?.sourceIds) && request.payload.sourceIds.length > 0
          ? request.payload.sourceIds
          : Object.keys(state.sources || {});
        const failed = requestedSourceIds.flatMap((sourceId) => {
          const message = state.updateFailuresBySourceId?.[sourceId];
          return message ? [{ sourceId, code: 'SOURCE_UPDATE_FAILED', message }] : [];
        });
        const updated = requestedSourceIds.filter((sourceId) => !state.updateFailuresBySourceId?.[sourceId]).map((sourceId) => {
          const pendingUpdate = state.pendingUpdatesBySourceId?.[sourceId];
          if (pendingUpdate?.nextSource) {
            state.sources[sourceId] = pendingUpdate.nextSource;
          }
          if (state.pendingUpdatesBySourceId) {
            delete state.pendingUpdatesBySourceId[sourceId];
          }
          if (!pendingUpdate) {
            return {
              sourceId,
              changed: false,
              addedLeafIds: [],
              removedLeafIds: [],
              invalidatedLeafIds: []
            };
          }
          return {
            sourceId,
            changed: Boolean(pendingUpdate.result?.changed),
            addedLeafIds: pendingUpdate.result?.addedLeafIds || [],
            removedLeafIds: pendingUpdate.result?.removedLeafIds || [],
            invalidatedLeafIds: pendingUpdate.result?.invalidatedLeafIds || []
          };
        });
        writeState(state);
        const response = JSON.stringify(responseFor(request, true, {
          ...(state.omitsUpdateItems ? {} : { updated, failed }),
          ...(state.updateResponseIncludesWorkspace ? {
            workspace: {
              summaries: buildSummaries(state),
              pinnedSourceIds: state.pinnedSourceIds || [],
              availableTargets: state.availableTargets || [],
              groupCardEnrichmentBySourceId: buildGroupCardEnrichment(state)
            }
          } : {})
        }, [], []));
        process.stdout.write(response);
        return;
      }

      if (request.command === 'copy-agent-configuration') {
        const fromAgentId = request.payload?.fromAgentId;
        const toAgentId = request.payload?.toAgentId;
        const policy = request.payload?.conflictPolicy || 'replace-target-agent';
        for (const source of Object.values(state.sources || {})) {
          const enabled = new Set(source.enabledTargets || []);
          const hasFrom = enabled.has(fromAgentId);
          const hasTo = enabled.has(toAgentId);
          if (policy === 'only-fill-empty' && hasTo) {
            continue;
          }
          if (hasFrom) {
            enabled.add(toAgentId);
          } else if (policy === 'replace-target-agent') {
            enabled.delete(toAgentId);
          }
          source.enabledTargets = Array.from(enabled);
        }
        writeState(state);
        process.stdout.write(JSON.stringify(responseFor(request, true, { copied: true }, [], [])));
        return;
      }

      if (request.command === 'agent-effective-view') {
        const nextPayload = Array.isArray(state.agentEffectivePayloads) && state.agentEffectivePayloads.length > 0
          ? state.agentEffectivePayloads.shift()
          : { delayMs: 0, enabledGroupIds: [], skills: [] };
        writeState(state);
        const delayMs = nextPayload.delayMs || 0;
        const response = JSON.stringify(responseFor(request, true, {
          enabledGroupIds: nextPayload.enabledGroupIds || [],
          skills: nextPayload.skills || [],
          estimatedTokenCount: 100,
          incompleteTokenEstimate: false
        }, [], []));
        if (delayMs > 0) {
          setTimeout(() => process.stdout.write(response), delayMs);
        } else {
          process.stdout.write(response);
        }
        return;
      }

      if (request.command === 'doctor') {
        process.stdout.write(JSON.stringify(responseFor(request, true, {
          issues: []
        }, [], [])));
        return;
      }

      process.stdout.write(JSON.stringify(responseFor(request, true, null, [], [])));
    }

    main();
    """
}
