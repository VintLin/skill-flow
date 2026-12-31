import XCTest
import Observation
import Foundation

@testable import SkillFlowDesktop

@MainActor
final class MainViewModelProjectScopeTests: XCTestCase {
    func testGroupCardsInvalidateWhenProjectConfigurationChanges() async {
        let query = ProjectScopeQueryStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: ProjectScopeCommandStub()
        )
        let state = DesktopAppState()
        model.bindRouteState(state)
        await model.bootstrap()

        let changed = expectation(description: "group cards invalidate")
        withObservationTracking {
            _ = model.groupCards
        } onChange: {
            changed.fulfill()
        }

        await model.setSkillEnabled("alpha-b", enabled: true, sourceId: "alpha")

        await fulfillment(of: [changed], timeout: 3)
        XCTAssertTrue(model.groupCards[0].skills.first(where: { $0.id == "alpha-b" })?.isEnabled == true)
    }

    func testProjectEditorDraftValidationPreservesClearedTitleInsteadOfBackfillingBasename() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sf-project-editor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clearedDraft = ProjectEditorDraft(
            projectId: tempDir.path,
            title: "   ",
            projectPath: "  \(tempDir.path)  "
        )
        let validatedCleared = try clearedDraft.validated().get()
        XCTAssertEqual(validatedCleared.title, "")
        XCTAssertEqual(validatedCleared.projectPath, tempDir.standardizedFileURL.path)

        let renamedDraft = ProjectEditorDraft(
            projectId: tempDir.path,
            title: "  Moonlit Woods  ",
            projectPath: tempDir.path
        )
        let validatedRenamed = try renamedDraft.validated().get()
        XCTAssertEqual(validatedRenamed.title, "Moonlit Woods")
    }

    func testRefreshingProjectScopesPublishesNewRecentProjectsImmediately() async {
        let query = ProjectScopeQueryStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: ProjectScopeCommandStub()
        )
        let state = DesktopAppState()
        model.bindRouteState(state)
        await model.bootstrap()

        let changed = expectation(description: "recent projects invalidate")
        withObservationTracking {
            _ = model.recentProjectScopes
        } onChange: {
            changed.fulfill()
        }

        query.listRecentProjects = [
            [
                "projectId": "repo-b",
                "title": "Repo B",
                "lastActivityAt": "2026-04-01T12:00:00.000Z",
                "projectPath": "/Users/test/src/repo-b",
                "tools": ["codex"]
            ]
        ]
        await model.refreshProjectScopes()

        await fulfillment(of: [changed], timeout: 3)
        XCTAssertEqual(model.recentProjectScopes.map(\.projectId), ["repo-b"])
    }

    func testRefreshingProjectScopesKeepsTheCompleteRecentProjectList() async {
        let query = ProjectScopeQueryStub()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: ProjectScopeCommandStub()
        )
        let state = DesktopAppState()
        model.bindRouteState(state)
        await model.bootstrap()

        query.listRecentProjects = (0..<12).map { index in
            [
                "projectId": "repo-\(index)",
                "title": "Repo \(index)",
                "lastActivityAt": "2026-04-\(String(format: "%02d", index + 1))T12:00:00.000Z",
                "projectPath": "/Users/test/src/repo-\(index)",
                "tools": ["codex"]
            ]
        }

        await model.refreshProjectScopes()

        XCTAssertEqual(model.recentProjectScopes.count, 12)
        XCTAssertEqual(model.recentProjectScopes.last?.projectId, "repo-11")
    }

    func testBootstrapAgentOrderIsAppliedToDesktopSettingsState() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)

        model.applyAgentDisplayOrder(["cursor", "codex", "claude-code"])

        XCTAssertEqual(
            state.settings.agentDisplayPreferences.prefix(3).map(\.targetId),
            ["cursor", "codex", "claude-code"]
        )
        XCTAssertTrue(state.settings.agentDisplayPreferences.allSatisfy(\.isVisible))
    }

    func testProjectScopedDraftsStayIsolatedFromGlobalDrafts() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()

        XCTAssertEqual(model.loadState, .ready)
        XCTAssertEqual(state.settings.selectedProjectScope, .global)
        XCTAssertEqual(state.settings.recentProjectScopes.map(\.projectId), ["repo-a"])
        XCTAssertTrue(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertFalse(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
        XCTAssertEqual(model.saveState(for: "alpha").phase, .idle)

        state.settings.selectedProjectScope = .project("repo-a")

        XCTAssertFalse(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertTrue(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
        XCTAssertEqual(model.saveState(for: "alpha").phase, .idle)

        await model.setSkillEnabled("alpha-a", enabled: true, sourceId: "alpha")

        XCTAssertEqual(command.recordedScopes, [.project("repo-a")])
        XCTAssertEqual(model.saveState(for: "alpha").phase, .saved)

        state.settings.selectedProjectScope = .global

        XCTAssertTrue(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertFalse(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
        XCTAssertEqual(model.saveState(for: "alpha").phase, .idle)

        state.settings.selectedProjectScope = .project("repo-a")

        XCTAssertTrue(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertTrue(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
        XCTAssertEqual(model.saveState(for: "alpha").phase, .saved)
    }

    func testRefreshFallsBackToGlobalWhenSelectedProjectDisappears() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.selectProjectScope(.project("repo-a"))

        query.listRecentProjects = []
        query.listSelectedScope = .global

        await model.refreshList()

        XCTAssertEqual(model.selectedProjectScope, .global)
        XCTAssertTrue(model.recentProjectScopes.isEmpty)
    }

    func testRefreshProjectScopesShowsSuccessToastWithProjectCount() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.refreshProjectScopes()

        XCTAssertFalse(model.isRefreshing)
        XCTAssertEqual(model.toast?.style, .success)
        XCTAssertEqual(model.toast?.message, "Project list refreshed: 1 found.")
    }

    func testRefreshProjectScopesShowsFailureToast() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        query.listError = NSError(
            domain: "ProjectScopeQueryStub",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "List failed"]
        )
        await model.refreshProjectScopes()

        XCTAssertFalse(model.isRefreshing)
        XCTAssertEqual(model.toast?.style, .error)
        XCTAssertEqual(model.toast?.message, "Project refresh failed: List failed")
    }

    func testBootstrapFailureLoadsPersistedListInsteadOfShowingEmptyWorkspace() async {
        let query = ProjectScopeQueryStub()
        query.bootstrapError = NSError(
            domain: "ProjectScopeQueryStub",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "Recovery is incomplete"]
        )
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: ProjectScopeCommandStub()
        )

        let bootstrapped = await model.bootstrap()

        XCTAssertFalse(bootstrapped)
        XCTAssertEqual(model.loadState, .ready)
        XCTAssertEqual(model.sourceIds, ["alpha"])
        XCTAssertEqual(model.groupCards.map(\.id), ["alpha"])
        XCTAssertEqual(query.listCallCount, 1)
    }

    func testSelectProjectScopeShowsLocalizedToast() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.selectProjectScope(.project("repo-a"))

        XCTAssertEqual(model.toast?.style, .success)
        XCTAssertEqual(model.toast?.message, "Switched to Repo A.")

        await model.selectProjectScope(.global)

        XCTAssertEqual(model.toast?.style, .success)
        XCTAssertEqual(model.toast?.message, "Switched to Global.")
    }

    func testSelectingProjectScopeStartsMissingProjectDraftEmpty() async {
        let query = ProjectScopeQueryStub()
        query.bootstrapProjectDrafts = [:]
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()

        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .partial)
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .full)
        XCTAssertTrue(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertFalse(model.isSkillEnabled("alpha-b", sourceId: "alpha"))

        await model.selectProjectScope(.project("repo-a"))

        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .empty)
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .empty)
        XCTAssertFalse(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertFalse(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
    }

    func testSelectingProjectScopeDoesNotReuseGlobalConfigurationWhenGlobalSummarySelectsAllSkills() async {
        let query = ProjectScopeQueryStub()
        query.bootstrapProjectDrafts = [:]
        query.bootstrapSummarySelectedLeafIds = []
        query.bootstrapSummarySelectionMode = "all"
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.selectProjectScope(.project("repo-a"))

        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .empty)
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .empty)
        XCTAssertFalse(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertFalse(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
    }

    func testSelectingProjectScopeAfterGlobalEditStillStartsMissingProjectDraftEmpty() async {
        let query = ProjectScopeQueryStub()
        query.bootstrapProjectDrafts = [:]
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.setSkillEnabled("alpha-b", enabled: true, sourceId: "alpha")

        XCTAssertTrue(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertTrue(model.isSkillEnabled("alpha-b", sourceId: "alpha"))

        await model.selectProjectScope(.project("repo-a"))

        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .empty)
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .empty)
        XCTAssertFalse(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertFalse(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
    }

    func testSelectingProjectScopeDoesNotReinitializeExistingProjectDraftAfterProjectSpecificSkillChanges() async {
        let query = ProjectScopeQueryStub()
        query.bootstrapProjectDrafts = [:]
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.selectProjectScope(.project("repo-a"))
        await model.setSkillEnabled("alpha-b", enabled: true, sourceId: "alpha")
        await model.selectProjectScope(.global)
        await model.selectProjectScope(.project("repo-a"))

        XCTAssertEqual(model.skillSelectionState(sourceId: "alpha"), .partial)
        XCTAssertEqual(model.targetSelectionState(sourceId: "alpha"), .empty)
        XCTAssertFalse(model.isSkillEnabled("alpha-a", sourceId: "alpha"))
        XCTAssertTrue(model.isSkillEnabled("alpha-b", sourceId: "alpha"))
    }

    func testSelectingProjectScopeShowsInitializationToastOnlyWhenProjectDraftsAreCreated() async {
        let query = ProjectScopeQueryStub()
        query.bootstrapProjectDrafts = [:]
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.selectProjectScope(.project("repo-a"))

        XCTAssertEqual(model.toast?.style, .success)
        XCTAssertEqual(model.toast?.message, "Initialized project config for Repo A.")

        model.dismissToast()
        await model.selectProjectScope(.global)
        await model.selectProjectScope(.project("repo-a"))

        XCTAssertEqual(model.toast?.message, "Switched to Repo A.")
    }

    func testBootstrapParsesRecentProjectPath() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()

        XCTAssertEqual(model.recentProjectScopes.first?.projectPath, "/Users/test/src/repo-a")
    }

    func testProjectScopeStatePreservesUnavailablePathStatus() async {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)

        model.applyProjectScopeState([
            "recentProjects": [[
                "projectId": "repo-a",
                "title": "Repo A",
                "lastActivityAt": "2026-03-31T12:00:00.000Z",
                "projectPath": "/Users/test/src/repo-a",
                "pathStatus": "missing",
                "tools": ["codex"],
            ]],
        ])

        XCTAssertEqual(state.settings.recentProjectScopes.first?.pathStatus, "missing")
        XCTAssertEqual(model.recentProjectScopes.first?.pathStatus, "missing")
        XCTAssertEqual(model.recentProjectScopes.first?.isAvailable, false)
    }

    func testPartitionProjectScopesSeparatesAvailableAndUnavailablePreservingOrder() {
        let items: [RecentProjectScopeItem] = [
            RecentProjectScopeItem(
                projectId: "repo-usable-1",
                title: "Usable 1",
                lastActivityAt: "2026-04-04T12:00:00.000Z",
                projectPath: "/Users/test/src/usable-1",
                tools: ["codex"],
                pathStatus: "usable"
            ),
            RecentProjectScopeItem(
                projectId: "repo-missing",
                title: "Missing",
                lastActivityAt: "2026-04-03T12:00:00.000Z",
                projectPath: "/Users/test/src/missing",
                tools: ["codex"],
                pathStatus: "missing"
            ),
            RecentProjectScopeItem(
                projectId: "repo-default",
                title: "Default Nil Status",
                lastActivityAt: "2026-04-02T12:00:00.000Z",
                projectPath: "/Users/test/src/default",
                tools: ["claude-code"],
                pathStatus: nil
            ),
            RecentProjectScopeItem(
                projectId: "repo-stale",
                title: "Stale",
                lastActivityAt: "2026-04-01T12:00:00.000Z",
                projectPath: "/Users/test/src/stale",
                tools: ["codex"],
                pathStatus: "stale"
            ),
            RecentProjectScopeItem(
                projectId: "repo-unknown",
                title: "Unknown",
                lastActivityAt: "2026-03-31T12:00:00.000Z",
                projectPath: nil,
                tools: ["codex"],
                pathStatus: "unknown"
            ),
        ]

        let partitions = HomeScreenContainer.partitionProjectScopes(items)

        XCTAssertEqual(partitions.available.map(\.projectId), ["repo-usable-1", "repo-default"])
        XCTAssertEqual(partitions.unavailable.map(\.projectId), ["repo-missing", "repo-stale", "repo-unknown"])
    }

    func testUnavailableProjectsSectionDefaultsCollapsedAndToggles() {
        let appState = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(appState)
        let userDefaults = UserDefaults(suiteName: "ProjectScopeToggleTests.\(UUID().uuidString)")!
        let settingsViewModel = SettingsViewModel(
            state: appState,
            store: DesktopSettingsStore(userDefaults: userDefaults),
            commandFacade: nil
        )
        let groupTagController = GroupTagController(
            state: appState,
            store: DesktopGroupTagStore(userDefaults: userDefaults),
            recommendationsProvider: { [] },
            sourceCanonicalRepo: { _ in nil },
            sourceLocator: { _ in nil },
            randomAccent: { .blue }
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

        XCTAssertFalse(container.isUnavailableProjectsExpanded())

        container.toggleUnavailableProjectsExpanded()
        XCTAssertTrue(container.isUnavailableProjectsExpanded())

        container.toggleUnavailableProjectsExpanded()
        XCTAssertFalse(container.isUnavailableProjectsExpanded())
    }

    func testProjectScopeStateKeepsLocalProjectSelectionWhenRefreshReturnsOlderGlobalScope() {
        let state = DesktopAppState()
        state.settings.selectedProjectScope = .project("repo-a")
        state.settings.recentProjectScopes = [
            RecentProjectScopeItem(
                projectId: "repo-a",
                title: "Repo A",
                lastActivityAt: "2026-03-31T12:00:00.000Z",
                projectPath: "/Users/test/src/repo-a",
                tools: ["codex"]
            )
        ]
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.bindRouteState(state)

        model.applyProjectScopeState([
            "recentProjects": [[
                "projectId": "repo-a",
                "title": "Repo A",
                "lastActivityAt": "2026-04-01T12:00:00.000Z",
                "projectPath": "/Users/test/src/repo-a",
            ]],
            "selectedProjectScope": ["kind": "global"],
        ])

        XCTAssertEqual(model.selectedProjectScope, .project("repo-a"))
        XCTAssertEqual(state.settings.selectedProjectScope, .project("repo-a"))
    }

    func testProjectScopedDetailSurfacesProjectLocalDeploymentPath() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.selectProjectScope(.project("repo-a"))
        await model.selectSource("alpha")
        let deadline = Date().addingTimeInterval(3)
        var detail = model.detailSnapshot(for: "alpha")
        while Date() < deadline, detail?.deploymentFacts.contains(where: { $0.contains(".agents/skills/review") }) != true {
            try? await Task.sleep(nanoseconds: 20_000_000)
            detail = model.detailSnapshot(for: "alpha")
        }

        XCTAssertTrue(detail?.deploymentFacts.contains(where: { $0.contains(".agents/skills/review") }) == true)
    }

    func testProjectScopedDeploymentRowsUseProjectDraft() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()

        XCTAssertEqual(model.filteredDeploymentRows.map(\.skill), ["alpha-a"])
        XCTAssertEqual(model.filteredDeploymentRows.map(\.target), ["Codex"])

        await model.selectProjectScope(.project("repo-a"))

        XCTAssertEqual(model.filteredDeploymentRows.map(\.skill), ["alpha-b"])
        XCTAssertEqual(model.filteredDeploymentRows.map(\.target), ["Codex"])
    }

    func testGlobalTargetTogglePreservesRecentProjectScopesWhenApplyOmitsProjectState() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        XCTAssertEqual(model.recentProjectScopes.map(\.projectId), ["repo-a"])

        await model.setTargetEnabled("codex", enabled: false, sourceId: "alpha")

        XCTAssertEqual(command.recordedScopes, [.global])
        XCTAssertEqual(model.recentProjectScopes.map(\.projectId), ["repo-a"])
        XCTAssertEqual(state.settings.recentProjectScopes.map(\.projectId), ["repo-a"])
    }

    func testGlobalTargetToggleClearsRecentProjectScopesWhenApplyExplicitlyReturnsEmptyProjects() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        command.applyProjectScopePayload = [
            "recentProjects": [],
            "selectedProjectScope": [
                "kind": "global"
            ]
        ]
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        XCTAssertEqual(model.recentProjectScopes.map(\.projectId), ["repo-a"])

        await model.setTargetEnabled("codex", enabled: false, sourceId: "alpha")

        XCTAssertEqual(command.recordedScopes, [.global])
        XCTAssertTrue(model.recentProjectScopes.isEmpty)
        XCTAssertTrue(state.settings.recentProjectScopes.isEmpty)
    }

    func testFailedProjectSaveAppliesReturnedProjectScopeState() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        command.applyError = .commandFailed(
            "Project scope 'repo-a' is unavailable.",
            response: BridgeResponse(
                protocolVersion: "1.0",
                requestId: UUID().uuidString,
                command: .apply,
                ok: false,
                data: AnyCodable([
                    "recentProjects": [],
                    "selectedProjectScope": [
                        "kind": "global"
                    ]
                ]),
                warnings: [],
                errors: [
                    BridgeIssue(
                        code: "PROJECT_SCOPE_PATH_UNAVAILABLE",
                        message: "Project scope 'repo-a' is unavailable."
                    )
                ]
            )
        )
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.selectProjectScope(.project("repo-a"))
        await model.setTargetEnabled("codex", enabled: false, sourceId: "alpha")

        XCTAssertEqual(model.selectedProjectScope, .global)
        XCTAssertTrue(model.recentProjectScopes.isEmpty)
        XCTAssertEqual(state.settings.selectedProjectScope, .global)
        XCTAssertTrue(state.settings.recentProjectScopes.isEmpty)
    }

    func testApplyingProjectScopeStateDoesNotRewriteAgentDisplayPreferencesFromStaleRouteState() {
        let suiteName = "\(#function)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workspaceMemory = DesktopWorkspaceMemoryStore(
            userDefaults: defaults,
            legacyDomainNames: []
        )
        let currentPreferences = [
            AgentDisplayPreference(targetId: "codex", isVisible: false, sortOrder: 0),
            AgentDisplayPreference(targetId: "claude-code", isVisible: true, sortOrder: 1),
        ]
        workspaceMemory.saveAgentDisplayPreferences(currentPreferences)

        let state = DesktopAppState()
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            settingsStore: DesktopSettingsStore(
                userDefaults: defaults,
                workspaceMemory: workspaceMemory
            )
        )
        model.bindRouteState(state)

        model.applyProjectScopeState([:])

        XCTAssertEqual(workspaceMemory.loadAgentDisplayPreferences(), currentPreferences)
    }

    func testSwitchingToGlobalScopeIsNotRevertedByStaleProjectScopeRefresh() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        command.pauseSelectProjectScope = true
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.bindRouteState(state)

        await model.bootstrap()
        await model.selectProjectScope(.project("repo-a"))
        command.releaseSelectProjectScope()
        try? await Task.sleep(for: .milliseconds(20))

        // Pause the background selectProjectScope(.global) RPC and simulate a stale refresh returning repo-a.
        command.pauseSelectProjectScope = true
        await model.selectProjectScope(.global)
        XCTAssertEqual(model.selectedProjectScope, .global)

        query.listSelectedScope = .project("repo-a")
        await model.refreshList()

        XCTAssertEqual(model.selectedProjectScope, .global)
        XCTAssertEqual(state.settings.selectedProjectScope, .global)
        command.releaseSelectProjectScope()
    }

    func testSlowInspectFromPreviousScopeDoesNotInvalidateActiveScopePreparedDetail() async {
        let query = ProjectScopeQueryStub()
        let command = ProjectScopeCommandStub()
        let state = DesktopAppState()
        state.view.currentRoute = .detail(sourceId: "alpha")
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: command
        )
        model.detailWarmupDelay = .zero
        model.bindRouteState(state)
        await model.bootstrap()

        // Start a slow inspect in .global scope.
        query.pausedInspectScopes.insert(.global)
        let globalInspectTask = Task {
            await model.selectSource("alpha")
        }
        try? await Task.sleep(for: .milliseconds(20))

        // Switch to .project("repo-a") and warm up its detail content.
        await model.selectProjectScope(.project("repo-a"))
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline, !model.hasPreparedOrScheduledDetailContent(for: "alpha") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(model.hasPreparedOrScheduledDetailContent(for: "alpha"))

        // Release the stale .global inspect after .project("repo-a") is already active and warmed.
        query.releaseInspect(scope: .global)
        await globalInspectTask.value

        XCTAssertTrue(model.hasPreparedOrScheduledDetailContent(for: "alpha"))
    }
}

@MainActor
private final class ProjectScopeQueryStub: DesktopQueryTransporting {
    var bootstrapProjectDrafts: [String: [String: [String: Any]]] = [
        "repo-a": [
            "alpha": [
                "selectedLeafIds": ["alpha-b"],
                "enabledTargets": ["codex"]
            ]
        ]
    ]
    var bootstrapSummarySelectedLeafIds: [String] = ["alpha-a"]
    var bootstrapSummaryEnabledTargets: [String] = ["codex"]
    var bootstrapSummarySelectionMode: String? = "selected"
    var listRecentProjects: [[String: Any]] = [
        [
            "projectId": "repo-a",
            "title": "Repo A",
            "lastActivityAt": "2026-03-31T12:00:00.000Z",
            "projectPath": "/Users/test/src/repo-a",
            "tools": ["codex"]
        ]
    ]
    var listSelectedScope: ProjectScopeSelection = .global
    var bootstrapError: Error?
    var listError: Error?
    var listCallCount = 0
    var pausedInspectScopes: Set<ProjectScopeSelection> = []
    private var inspectContinuationsByScope: [ProjectScopeSelection: CheckedContinuation<Void, Never>] = [:]

    func bootstrap() async throws -> BridgeResponse {
        if let bootstrapError {
            throw bootstrapError
        }
        return BridgeResponse.success(command: .bootstrap, payload: [
            "availableTargets": ["codex"],
            "summaries": [
                summaryPayload(
                    sourceId: "alpha",
                    selectedLeafIds: bootstrapSummarySelectedLeafIds,
                    enabledTargets: bootstrapSummaryEnabledTargets,
                    selectionMode: bootstrapSummarySelectionMode
                )
            ],
            "initialDrafts": [
                "alpha": [
                    "selectedLeafIds": ["alpha-a"],
                    "enabledTargets": ["codex"]
                ]
            ],
            "recentProjects": [
                [
                    "projectId": "repo-a",
                    "title": "Repo A",
                    "lastActivityAt": "2026-03-31T12:00:00.000Z",
                    "projectPath": "/Users/test/src/repo-a",
                    "tools": ["codex"]
                ]
            ],
            "selectedProjectScope": [
                "kind": "global"
            ],
            "projectDrafts": bootstrapProjectDrafts,
            "audit": [
                "issues": []
            ]
        ])
    }

    func list() async throws -> BridgeResponse {
        listCallCount += 1
        if let listError {
            throw listError
        }
        return BridgeResponse.success(command: .list, payload: [
            "summaries": [
                summaryPayload(
                    sourceId: "alpha",
                    selectedLeafIds: bootstrapSummarySelectedLeafIds,
                    enabledTargets: bootstrapSummaryEnabledTargets,
                    selectionMode: bootstrapSummarySelectionMode
                )
            ],
            "recentProjects": listRecentProjects,
            "selectedProjectScope": [
                "kind": listSelectedScope.kindValue,
                "projectId": listSelectedScope.projectIdValue as Any
            ].compactMapValues { $0 }
        ])
    }

    func inspect(sourceId: String, scope: ProjectScopeSelection) async throws -> BridgeResponse {
        if pausedInspectScopes.remove(scope) != nil {
            await withCheckedContinuation { continuation in
                inspectContinuationsByScope[scope] = continuation
            }
        }
        let selectedLeafIds = scope == .global ? ["alpha-a"] : ["alpha-b"]
        let summary = summaryPayload(
            sourceId: sourceId,
            selectedLeafIds: selectedLeafIds,
            enabledTargets: ["codex"]
        )
        return BridgeResponse.success(command: .inspect, payload: [
            "source": [
                "id": sourceId,
                "kind": "clawhub",
                "displayName": "Alpha",
                "locator": "https://example.com/\(sourceId)"
            ],
            "leafs": summary["leafs"] as Any,
            "binding": [
                "selectedLeafIds": selectedLeafIds,
                "targets": [
                    "codex": [
                        "enabled": true,
                        "leafIds": selectedLeafIds
                    ]
                ]
            ],
            "deployments": [
                [
                    "target": "codex",
                    "status": "active",
                    "leafId": scope == .global ? "alpha-a" : "alpha-b",
                    "targetPath": scope == .global
                        ? "/Users/test/.codex/skills/review"
                        : "/Users/test/src/repo-a/.agents/skills/review"
                ]
            ],
            "summary": summary
        ])
    }

    func releaseInspect(scope: ProjectScopeSelection) {
        inspectContinuationsByScope.removeValue(forKey: scope)?.resume()
    }

    func inspectEnrichment(sourceId: String) async throws -> BridgeResponse {
        BridgeResponse.success(command: .inspectEnrichment, payload: [:])
    }

    func searchImportGroups(query: String?) async throws -> BridgeResponse {
        BridgeResponse.success(command: .searchImportGroups, payload: ["groups": []])
    }

    func previewImportSource(locator: String) async throws -> BridgeResponse {
        BridgeResponse.success(command: .previewImportSource, payload: [:])
    }

    private func summaryPayload(
        sourceId: String,
        selectedLeafIds: [String],
        enabledTargets: [String],
        selectionMode: String? = "selected"
    ) -> [String: Any] {
        [
            "source": [
                "id": sourceId,
                "kind": "clawhub",
                "displayName": "Alpha",
                "locator": "https://example.com/\(sourceId)",
                "selectionMode": selectionMode as Any
            ],
            "lock": [
                "updatedAt": "2026-03-31T12:00:00.000Z"
            ],
            "leafs": [
                [
                    "id": "alpha-a",
                    "linkName": "browse",
                    "name": "browse",
                    "description": "Browse",
                    "metadataWarnings": []
                ],
                [
                    "id": "alpha-b",
                    "linkName": "review",
                    "name": "review",
                    "description": "Review",
                    "metadataWarnings": []
                ]
            ],
            "bindings": [
                "selectedLeafIds": selectedLeafIds,
                "targets": Dictionary(
                    uniqueKeysWithValues: enabledTargets.map { target in
                        (target, [
                            "enabled": true,
                            "leafIds": selectedLeafIds
                        ] as [String: Any])
                    }
                )
            ],
            "issueCounts": [
                "warning": 0,
                "error": 0
            ],
            "health": "HEALTHY"
        ]
    }
}

private extension ProjectScopeSelection {
    var kindValue: String {
        switch self {
        case .global:
            return "global"
        case .project:
            return "project"
        }
    }

    var projectIdValue: String? {
        switch self {
        case .global:
            return nil
        case .project(let projectId):
            return projectId
        }
    }
}

@MainActor
private final class ProjectScopeCommandStub: DesktopCommandTransporting {
    private(set) var recordedScopes: [ProjectScopeSelection] = []
    var applyProjectScopePayload: [String: Any] = [:]
    var applyError: BridgeClientError?
    var pauseSelectProjectScope = false
    private var selectScopeContinuation: CheckedContinuation<Void, Never>?

    func selectProjectScope(_ scope: ProjectScopeSelection) async throws -> BridgeResponse {
        if pauseSelectProjectScope {
            pauseSelectProjectScope = false
            await withCheckedContinuation { continuation in
                selectScopeContinuation = continuation
            }
        }
        return BridgeResponse.success(command: .selectProjectScope, payload: [
            "selectedProjectScope": scope.bridgePayload,
        ])
    }

    func releaseSelectProjectScope() {
        selectScopeContinuation?.resume()
        selectScopeContinuation = nil
    }

    func saveSettings(customTargets: [[String : String]], agentDisplayOrder: [String]) async throws -> BridgeResponse {
        BridgeResponse.success(command: .saveSettings, payload: [:])
    }

    func apply(sourceId: String, scope: ProjectScopeSelection, selectedLeafIds: [String], enabledTargets: [String], expectedUpdatedAt: String?) async throws -> BridgeResponse {
        recordedScopes.append(scope)
        if let applyError {
            throw applyError
        }
        return BridgeResponse.success(command: .apply, payload: [
            "summary": [
                "source": [
                    "id": sourceId,
                    "kind": "clawhub",
                    "displayName": "Alpha",
                    "locator": "https://example.com/\(sourceId)"
                ],
                "lock": [
                    "updatedAt": "2026-03-31T12:00:00.000Z"
                ],
                "leafs": [
                    [
                        "id": "alpha-a",
                        "linkName": "browse",
                        "name": "browse",
                        "description": "Browse",
                        "metadataWarnings": []
                    ],
                    [
                        "id": "alpha-b",
                        "linkName": "review",
                        "name": "review",
                        "description": "Review",
                        "metadataWarnings": []
                    ]
                ],
                "bindings": [
                    "selectedLeafIds": selectedLeafIds,
                    "targets": [
                        "codex": [
                            "enabled": true,
                            "leafIds": selectedLeafIds
                        ]
                    ]
                ],
                "issueCounts": [
                    "warning": 0,
                    "error": 0
                ],
                "health": "HEALTHY"
            ],
            "inspect": [
                "source": [
                    "id": sourceId
                ]
            ]
        ].merging(applyProjectScopePayload) { _, updated in updated })
    }

}

private extension BridgeResponse {
    static func success(command: BridgeCommand, payload: [String: Any]) -> BridgeResponse {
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
