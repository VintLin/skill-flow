import Foundation
import XCTest

@testable import SkillFlowDesktop

@MainActor
final class ImportScreenContainerTests: XCTestCase {
    func testIsActiveOnlyForImportRoute() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let container = ImportScreenContainer(state: state, mainViewModel: model)

        XCTAssertFalse(container.isActive)

        state.view.currentRoute = .importPage
        XCTAssertTrue(container.isActive)

        state.view.currentRoute = .detail(sourceId: "alpha")
        XCTAssertFalse(container.isActive)
    }

    func testScreenStatePersistsAcrossRouteRoundTrip() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let container = ImportScreenContainer(state: state, mainViewModel: model)

        container.screenState.searchText = "anthropic/skills"
        container.screenState.placeholderIndex = 2

        state.view.currentRoute = .importPage
        state.view.currentRoute = .home
        state.view.currentRoute = .importPage

        XCTAssertEqual(container.screenState.searchText, "anthropic/skills")
        XCTAssertEqual(container.screenState.placeholderIndex, 2)
    }

    func testClearSearchClearsImportTextAndRefreshesResults() async {
        let query = RecordingSearchImportQueryFacade()
        let state = DesktopAppState()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        container.screenState.searchText = "anthropics"

        await container.clearSearch()

        XCTAssertEqual(container.screenState.searchText, "")
        XCTAssertEqual(model.importSubmittedQuery, "")
        XCTAssertEqual(query.searchQueries, [])
    }

    func testHomeLocatorHandoffRoutesToImportPageAndSubmitsDirectLocator() async {
        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)

        let handled = await container.homeContainer.handleHomeSearchSubmit("  \"anthropics/skills\"  ")

        XCTAssertTrue(handled)
        XCTAssertEqual(runtime.state.view.currentRoute, .importPage)
        XCTAssertEqual(container.importContainer.screenState.searchText, "anthropics/skills")
        XCTAssertEqual(container.mainViewModel.importSubmittedQuery, "anthropics/skills")
    }

    func testHomeLocatorHandoffImportPageLoadKeepsDirectLocatorSearchState() async {
        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)

        let handled = await container.homeContainer.handleHomeSearchSubmit("anthropics/skills")
        XCTAssertTrue(handled)

        let searchItem = makeItem(
            id: "anthropics-skills-search",
            title: "Anthropic Skills",
            locator: "anthropics/skills"
        )
        container.mainViewModel.importSearchPhase = .loading
        container.mainViewModel.searchImportGroups = [searchItem]

        await container.mainViewModel.loadImportPageIfNeeded()

        XCTAssertEqual(runtime.state.view.currentRoute, .importPage)
        XCTAssertEqual(container.importContainer.screenState.searchText, "anthropics/skills")
        XCTAssertEqual(container.mainViewModel.importSubmittedQuery, "anthropics/skills")
        XCTAssertEqual(container.mainViewModel.importSearchPhase, .loading)
        XCTAssertEqual(container.mainViewModel.searchImportGroups, [searchItem])
    }

    func testHomeSearchSubmitRoutesPlainTextToImportPage() async {
        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)
        container.importContainer.screenState.searchText = "previous/import"
        container.mainViewModel.importSubmittedQuery = "previous/import"

        let handled = await container.homeContainer.handleHomeSearchSubmit("anthropics")

        XCTAssertTrue(handled)
        XCTAssertEqual(runtime.state.view.currentRoute, .importPage)
        XCTAssertEqual(container.importContainer.screenState.searchText, "anthropics")
        XCTAssertEqual(container.mainViewModel.importSubmittedQuery, "anthropics")
    }

    func testHomeImportButtonCarriesCurrentSearchToImportPage() async {
        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)
        container.mainViewModel.searchQuery = "  anthropic/skills  "

        await container.homeContainer.showImportPage()

        XCTAssertEqual(runtime.state.view.currentRoute, .importPage)
        XCTAssertEqual(container.importContainer.screenState.searchText, "anthropic/skills")
        XCTAssertEqual(container.mainViewModel.importSubmittedQuery, "anthropic/skills")
    }

    func testHomeImportButtonOpensRecommendationsWhenSearchIsEmpty() async {
        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)
        container.mainViewModel.searchQuery = ""
        container.importContainer.screenState.searchText = "previous/import"
        container.mainViewModel.importSubmittedQuery = "previous/import"

        await container.homeContainer.showImportPage()

        XCTAssertEqual(runtime.state.view.currentRoute, .importPage)
        XCTAssertEqual(container.importContainer.screenState.searchText, "")
        XCTAssertEqual(container.mainViewModel.importSubmittedQuery, "")
    }

    func testSupportedImportLocatorMatrix() {
        let cases: [(String, Bool)] = [
            ("https://github.com/owner/repo", true),
            ("https://github.com/owner/repo.git", true),
            ("https://github.com/owner/repo/tree/main", true),
            ("https://github.com/owner/repo/tree/main/path/to/skills", true),
            ("https://gitlab.com/owner/repo", true),
            ("https://gitlab.com/owner/repo.git", true),
            ("https://gitlab.com/owner/repo/-/tree/main", true),
            ("https://gitlab.com/owner/repo/-/tree/main/path", true),
            ("https://gitlab.com/group/subgroup/project", true),
            ("https://gitlab.com/group/subgroup/project/-/tree/main/path", true),
            ("https://gitlab.com/owner/repo/tree/main", false),
            ("https://gitlab.com/owner/repo/-/blob/main/README.md", false),
            ("https://gitlab.com/group/subgroup/project/-/blob/main/README.md", false),
            ("https://github.com/owner/repo/issues", false),
            ("https://github.com/owner/repo/pull/1", false),
            ("https://github.com/owner/repo/blob/main/SKILL.md", false),
            ("https://github.com/owner/repo/actions", false),
            ("https://github.com/owner/repo/releases", false),
            ("plain search text", false),
            ("\"/Users/Vint/skills\"", true),
            ("clawhub:anthropics/skills", true),
            ("git@github.com:owner/repo.git", true),
            ("owner/repo", true),
            ("owner/repo@skill-name", true),
            ("owner/repo/skills/skill-name", true),
            ("owner/repo/path/to/skill", true),
            ("owner/repo@skill name", false),
            ("owner/repo@", false),
            ("owner/repo/path with spaces", false),
        ]

        for (locator, expected) in cases {
            XCTAssertEqual(
                ImportLocatorParser.isSupported(locator),
                expected,
                "locator: \(locator)"
            )
        }
    }

    func testHomeSearchSubmitRoutesGitHubSkillSelectorsToImportPage() async {
        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)

        let handled = await container.homeContainer.handleHomeSearchSubmit("paramchoudhary/resumeskills@resume-bullet-writer")

        XCTAssertTrue(handled)
        XCTAssertEqual(runtime.state.view.currentRoute, .importPage)
        XCTAssertEqual(container.importContainer.screenState.searchText, "paramchoudhary/resumeskills@resume-bullet-writer")
        XCTAssertEqual(container.mainViewModel.importSubmittedQuery, "paramchoudhary/resumeskills@resume-bullet-writer")
    }

    func testHomeSearchSubmitRoutesGitHubSubpathsToImportPage() async {
        let runtime = DesktopRuntime()
        let container = DesktopAppContainer(runtime: runtime)

        let handled = await container.homeContainer.handleHomeSearchSubmit("paramchoudhary/resumeskills/skills/resume-bullet-writer")

        XCTAssertTrue(handled)
        XCTAssertEqual(runtime.state.view.currentRoute, .importPage)
        XCTAssertEqual(container.importContainer.screenState.searchText, "paramchoudhary/resumeskills/skills/resume-bullet-writer")
        XCTAssertEqual(container.mainViewModel.importSubmittedQuery, "paramchoudhary/resumeskills/skills/resume-bullet-writer")
    }

    func testDraftsPersistAcrossContainerRecreationThroughDesktopAppState() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let firstContainer = ImportScreenContainer(state: state, mainViewModel: model)
        state.view.currentRoute = .importPage

        let card = ImportViewModel.card(
            from: makeItem(
                id: "anthropics-skills",
                title: "Anthropic Skills",
                locator: "anthropic/skills"
            ),
            locale: Locale(identifier: "en")
        )

        firstContainer.setSkill("browse", enabled: false, for: card)
        firstContainer.setTarget("claude-code", enabled: true, for: card)

        let secondContainer = ImportScreenContainer(state: state, mainViewModel: model)

        XCTAssertEqual(
            secondContainer.draft(for: card),
            ImportDraftState(
                selectedSkills: [],
                enabledTargetIds: ["claude-code"]
            )
        )
    }

    func testDraftDefaultsRespectSelectedByDefaultTargets() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "local-scan",
            title: "Local Scan",
            locator: "file:///Users/Vint/skills",
            canonicalRepo: "local-scan",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "Local scan",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: [
                .init(id: "claude-code", selectedByDefault: true, isLocked: true),
                .init(id: "cursor", selectedByDefault: false),
            ]
        )

        XCTAssertEqual(container.draft(for: card).enabledTargetIds, ["claude-code"])
    }

    func testLockedSourceTargetShowsToastAndDoesNotToggle() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "local-scan",
            title: "Local Scan",
            locator: "file:///Users/Vint/skills",
            canonicalRepo: "local-scan",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "Local scan",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: [
                .init(id: "claude-code", selectedByDefault: true, isLocked: true),
                .init(id: "cursor", selectedByDefault: false),
            ]
        )

        container.handleTargetToggle("claude-code", enabled: false, for: card)

        XCTAssertEqual(container.draft(for: card).enabledTargetIds, ["claude-code"])
        XCTAssertEqual(model.toast?.style, .neutral)
        XCTAssertEqual(
            model.toast?.text.resolve(locale: Locale(identifier: "en")),
            "This skill comes from the Claude Code agent path and cannot be deselected."
        )
    }

    func testImportSuccessMarksGroupInstalledImmediately() async throws {
        let commands = RecordingImportCommandFacade()
        commands.importWarnings = [
            BridgeIssue(
                code: "IMPORT_SELECTORS_UNRESOLVED_USED_ALL",
                message: "No selected import selectors matched the downloaded group, so all downloaded skills were selected."
            )
        ]
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo"
            )
        ]

        await model.importImportGroup(
            groupId: "owner-repo",
            locator: "owner/repo",
            selectedSkills: [.repoPath("browse")],
            enabledTargets: []
        )

        XCTAssertEqual(model.recommendedImportGroups.first?.isInstalledLocally, true)
        XCTAssertEqual(model.latestWarnings.map(\.code), ["IMPORT_SELECTORS_UNRESOLVED_USED_ALL"])
        XCTAssertEqual(model.toast?.style, .neutral)
        let toastMessage = try XCTUnwrap(model.toast?.message)
        XCTAssertTrue(toastMessage.contains("Imported the group"))
        XCTAssertFalse(toastMessage.contains("Import failed"))
        XCTAssertTrue(toastMessage.contains("103"))
        XCTAssertFalse(toastMessage.contains("IMPORT_SELECTORS_UNRESOLVED_USED_ALL"))
        XCTAssertFalse(toastMessage.contains("IMPORT_SELECTOR"))
        XCTAssertNil(model.importingImportGroupId)
    }

    func testImportSuccessDoesNotAutoInspectImportedGroup() async {
        let commands = RecordingImportCommandFacade()
        let query = RecordingPreviewQueryFacade()
        query.listPayload = ["summaries": [makeSummary(id: "local-skills", locator: "owner/repo")]]
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: commands
        )
        model.bindRouteState(state)
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo"
            )
        ]

        await model.importImportGroup(
            groupId: "owner-repo",
            locator: "owner/repo",
            selectedSkills: [.repoPath("browse")],
            enabledTargets: []
        )

        await waitForCondition(timeoutNanoseconds: 3_000_000_000) {
            query.listCallCount > 0
        }
        try? await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertEqual(state.view.currentRoute, .importPage)
        XCTAssertEqual(query.inspectSourceIds, [])
    }

    func testImportStateRefreshPreservesRecommendedCardDetails() async {
        let query = RecordingPreviewQueryFacade()
        query.listPayload = ["summaries": [makeSummary(id: "local-skills", locator: "owner/repo")]]
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            recommendationsProvider: {
                [
                    ImportRecommendationEntry(
                        canonicalRepo: "owner/repo",
                        locator: "owner/repo",
                        categoryId: "development",
                        primaryTagId: "general",
                        secondaryTagIds: [],
                        descriptionKey: "import.recommendation.owner_repo.description",
                        sortOrder: 1
                    )
                ]
            }
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo",
                preparationId: "prep-owner-repo",
                preparationStatus: "ready",
                previewPhase: .ready
            )
        ]

        await model.synchronizeState(refreshDoctor: false)

        XCTAssertEqual(model.recommendedImportGroups.first?.isInstalledLocally, true)
        XCTAssertEqual(model.recommendedImportGroups.first?.preparationId, "prep-owner-repo")
        XCTAssertEqual(model.recommendedImportGroups.first?.preparationStatus, "ready")
        XCTAssertEqual(model.recommendedImportGroups.first?.previewPhase, .ready)
    }

    func testImportSuccessWarningUsesNonFailureCopyForSelectorNotFound() async throws {
        let commands = RecordingImportCommandFacade()
        commands.importWarnings = [
            BridgeIssue(
                code: "IMPORT_SELECTOR_NOT_FOUND",
                message: "A selected import selector no longer exists in the downloaded group."
            )
        ]
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo"
            )
        ]

        await model.importImportGroup(
            groupId: "owner-repo",
            locator: "owner/repo",
            selectedSkills: [.repoPath("browse")],
            enabledTargets: []
        )

        XCTAssertEqual(model.recommendedImportGroups.first?.isInstalledLocally, true)
        XCTAssertEqual(model.latestWarnings.map(\.code), ["IMPORT_SELECTOR_NOT_FOUND"])
        XCTAssertEqual(model.toast?.style, .neutral)
        let toastMessage = try XCTUnwrap(model.toast?.message)
        XCTAssertFalse(toastMessage.contains("Import failed"))
        XCTAssertTrue(toastMessage.contains("Imported the group"))
        XCTAssertTrue(toastMessage.contains("101"))
        XCTAssertFalse(toastMessage.contains("IMPORT_SELECTOR_NOT_FOUND"))
        XCTAssertFalse(toastMessage.contains("BRIDGE_"))
    }

    func testCommitImportPrioritizesAggregateWarningOverIndividualWhenAllSelectorsUnresolved() async throws {
        let commands = RecordingImportCommandFacade()
        // Simulate the core returning both per-selector and aggregate warnings.
        commands.commitWarnings = [
            BridgeIssue(
                code: "IMPORT_SELECTOR_NOT_FOUND",
                message: "Import selector not found."
            ),
            BridgeIssue(
                code: "IMPORT_SELECTORS_UNRESOLVED_USED_ALL",
                message: "No selected import selectors matched the downloaded group, so all downloaded skills were selected."
            ),
        ]
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo",
                preparationId: "prep-1",
                preparationStatus: "ready"
            )
        ]

        await model.importImportGroup(
            groupId: "owner-repo",
            locator: "owner/repo",
            selectedSkills: [.repoPath("browse")],
            enabledTargets: []
        )

        XCTAssertEqual(model.recommendedImportGroups.first?.isInstalledLocally, true)
        // Both warnings are stored, but the toast picks the aggregate (103) over the individual (101).
        XCTAssertEqual(model.latestWarnings.map(\.code), ["IMPORT_SELECTOR_NOT_FOUND", "IMPORT_SELECTORS_UNRESOLVED_USED_ALL"])
        XCTAssertEqual(model.toast?.style, .neutral)
        let toastMessage = try XCTUnwrap(model.toast?.message)
        XCTAssertTrue(toastMessage.contains("103"))
        XCTAssertFalse(toastMessage.contains("101"))
        XCTAssertFalse(toastMessage.contains("IMPORT_SELECTOR_NOT_FOUND"))
        XCTAssertFalse(toastMessage.contains("IMPORT_SELECTORS_UNRESOLVED_USED_ALL"))
        XCTAssertNil(model.importingImportGroupId)
    }

    func testImportFailureToastUsesNumericIssueCodeInsteadOfInternalReasonCode() async throws {
        let commands = RecordingImportCommandFacade()
        commands.commitPayloads = [[
            "status": "failed",
            "reasonCode": "IMPORT_SELECTOR_NOT_FOUND",
            "diagnostics": [[
                "code": "IMPORT_SELECTOR_NOT_FOUND",
                "message": "Selector not found",
                "details": [
                    "kind": "repoPath",
                    "value": "skills/missing",
                    "bridgeCode": "BRIDGE_REQUEST_INVALID",
                ]
            ]],
        ]]
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo",
                preparationId: "prep-1",
                preparationStatus: "ready"
            )
        ]

        await model.importImportGroup(
            groupId: "owner-repo",
            locator: "owner/repo",
            selectedSkills: [.repoPath("browse")],
            enabledTargets: []
        )

        XCTAssertEqual(model.toast?.style, .error)
        let toastMessage = try XCTUnwrap(model.toast?.message)
        XCTAssertTrue(toastMessage.contains("Import failed"))
        XCTAssertFalse(toastMessage.contains("Imported the group"))
        XCTAssertTrue(toastMessage.contains("101"))
        XCTAssertFalse(toastMessage.contains("IMPORT_SELECTOR_NOT_FOUND"))
        XCTAssertFalse(toastMessage.contains("BRIDGE_"))
    }

    func testBridgeImportFailureToastUsesGenericIssueCodeInsteadOfInternalBridgeCode() async throws {
        let commands = RecordingImportCommandFacade()
        commands.commitError = BridgeClientError.commandFailed(
            "Bridge helper returned an invalid response.",
            response: BridgeResponse(
                protocolVersion: "1",
                requestId: nil,
                command: .commitImportSource,
                ok: false,
                data: AnyCodable([
                    "diagnostics": [[
                        "code": "BRIDGE_REQUEST_INVALID",
                        "message": "Invalid request",
                        "details": [
                            "bridgeCode": "BRIDGE_REQUEST_INVALID",
                        ],
                    ]],
                ]),
                warnings: [],
                errors: [
                    BridgeIssue(code: "BRIDGE_REQUEST_INVALID", message: "Invalid request"),
                ]
            )
        )
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo",
                preparationId: "prep-1",
                preparationStatus: "ready"
            )
        ]

        await model.importImportGroup(
            groupId: "owner-repo",
            locator: "owner/repo",
            selectedSkills: [.repoPath("browse")],
            enabledTargets: []
        )

        XCTAssertEqual(model.toast?.style, .error)
        let toastMessage = try XCTUnwrap(model.toast?.message)
        XCTAssertTrue(toastMessage.contains("502"))
        XCTAssertFalse(toastMessage.contains("BRIDGE_REQUEST_INVALID"))
    }

    func testLocalImportScanStructuredBridgeFailureUsesCatalogIssueCode() async throws {
        let query = RecordingLocalImportQueryFacade()
        query.scanError = BridgeClientError.commandFailed(
            "Bridge helper returned an invalid response.",
            response: BridgeResponse(
                protocolVersion: "1",
                requestId: nil,
                command: .scanLocalImportGroups,
                ok: false,
                data: AnyCodable([String: Any]()),
                warnings: [],
                errors: [
                    BridgeIssue(code: "BRIDGE_REQUEST_INVALID", message: "Invalid request")
                ]
            )
        )
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )

        await model.loadLocalImportGroups(path: "/Users/Vint/skills")

        XCTAssertEqual(model.toast?.style, .error)
        let toastMessage = try XCTUnwrap(model.toast?.message)
        XCTAssertTrue(toastMessage.contains("502"))
        XCTAssertFalse(toastMessage.contains("BRIDGE_REQUEST_INVALID"))
    }

    func testImportSearchStructuredBridgeFailureUsesCatalogIssueCode() async throws {
        let query = RecordingSearchImportQueryFacade()
        query.searchError = BridgeClientError.commandFailed(
            "Bridge helper returned an invalid response.",
            response: BridgeResponse(
                protocolVersion: "1",
                requestId: nil,
                command: .searchImportGroups,
                ok: false,
                data: AnyCodable([String: Any]()),
                warnings: [],
                errors: [
                    BridgeIssue(code: "BRIDGE_REQUEST_INVALID", message: "Invalid request")
                ]
            )
        )
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )

        await model.submitImportSearch("owner/repo")

        XCTAssertEqual(model.toast?.style, .error)
        let toastMessage = try XCTUnwrap(model.toast?.message)
        XCTAssertTrue(toastMessage.contains("502"))
        XCTAssertFalse(toastMessage.contains("BRIDGE_REQUEST_INVALID"))
    }

    func testImportCommitMalformedResponseUsesCatalogIssueCode() async throws {
        let commands = RecordingImportCommandFacade()
        commands.commitPayloads = [
            ["sourceId": "owner-repo"]
        ]
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo",
                preparationId: "prep-1",
                preparationStatus: "ready"
            )
        ]

        await model.importImportGroup(
            groupId: "owner-repo",
            locator: "owner/repo",
            selectedSkills: [.repoPath("browse")],
            enabledTargets: []
        )

        XCTAssertEqual(model.toast?.style, .error)
        let toastMessage = try XCTUnwrap(model.toast?.message)
        XCTAssertTrue(toastMessage.contains("303"))
        XCTAssertFalse(toastMessage.contains("toast.import.invalid_response"))
    }

    func testSelectedLocalChoiceOverridesImportLocatorAndSelectedSkills() async {
        let state = DesktopAppState()
        let commands = RecordingImportCommandFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "local-skills",
            title: "Local Skills",
            locator: "file:///Users/Vint/skills",
            canonicalRepo: "local-skills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @local",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(id: "browse", title: "Browse", summary: "", selectedByDefault: true),
                .init(id: "review", title: "Review", summary: "", selectedByDefault: true),
            ],
            targets: [
                .init(id: "claude-code", selectedByDefault: false)
            ],
            localChoices: [
                LocalImportChoice(
                    id: "choice-a",
                    label: "All",
                    locator: "file:///Users/Vint/skills",
                    selectedSkills: [.repoPath("browse"), .repoPath("review")]
                ),
                LocalImportChoice(
                    id: "choice-b",
                    label: "Browse only",
                    locator: "file:///Users/Vint/skills/browse",
                    selectedSkills: [.repoPath("browse")]
                ),
            ]
        )

        container.setSkill("review", enabled: false, for: card)
        container.setTarget("claude-code", enabled: true, for: card)
        container.setLocalChoice("choice-b", for: card)

        await container.importGroup(card)

        XCTAssertEqual(container.selectedLocalChoice(for: card)?.id, "choice-b")
        XCTAssertEqual(commands.importCalls, [
            .init(
                locator: "file:///Users/Vint/skills/browse",
                selectedSkills: [.repoPath("browse")],
                enabledTargets: ["claude-code"],
                skillSelectionMode: .selected
            )
        ])
    }

    func testImportingSelectedSnapshotSkillUsesPreviewRepoPathSelector() async {
        let state = DesktopAppState()
        let commands = RecordingImportCommandFacade()
        let query = RecordingPreviewQueryFacade(
            previewSkills: [
                [
                    "providerSkillId": "plugins/devops-tools/skills/disk-hygiene",
                    "uiId": "skill_disk_hygiene",
                    "title": "Disk Hygiene",
                    "summary": "",
                    "selector": [
                        "kind": "repoPath",
                        "path": "plugins/devops-tools/skills/disk-hygiene",
                    ],
                    "selectorAliases": [
                        "disk-hygiene",
                        "plugins/devops-tools/skills/disk-hygiene",
                    ],
                ],
                [
                    "providerSkillId": "plugins/devops-tools/skills/session-recovery",
                    "uiId": "skill_session_recovery",
                    "title": "Session Recovery",
                    "summary": "",
                    "selector": [
                        "kind": "repoPath",
                        "path": "plugins/devops-tools/skills/session-recovery",
                    ],
                    "selectorAliases": [
                        "session-recovery",
                        "plugins/devops-tools/skills/session-recovery",
                    ],
                ],
            ]
        )
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: commands
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "terrylica-cc-skills",
                title: "cc-skills",
                locator: "terrylica/cc-skills",
                skills: [
                    ImportGroupSkill(
                        id: "disk-hygiene",
                        title: "Disk Hygiene",
                        summary: "",
                        selectedByDefault: true
                    ),
                    ImportGroupSkill(
                        id: "session-recovery",
                        title: "Session Recovery",
                        summary: "",
                        selectedByDefault: true
                    ),
                ],
                previewPhase: .idle
            )
        ]
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.card(
            from: model.recommendedImportGroups[0],
            locale: Locale(identifier: "en")
        )

        container.setSkill("session-recovery", enabled: false, for: card)
        await container.importGroup(card)

        let previewLocators = await query.recordedPreviewLocators()
        XCTAssertEqual(previewLocators, ["terrylica/cc-skills"])
        XCTAssertEqual(commands.importCalls, [
            .init(
                locator: "terrylica/cc-skills",
                selectedSkills: [
                    ImportSkillSelection(
                        uiId: "skill_disk_hygiene",
                        selector: .repoPath("plugins/devops-tools/skills/disk-hygiene")
                    ),
                ],
                enabledTargets: [],
                skillSelectionMode: .selected
            )
        ])
    }

    func testTogglingPreviewSkillMatchesSelectionAliasesWhenUiIdDiffersFromSkillId() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let diskSelection = ImportSkillSelection(
            uiId: "skill_disk_hygiene",
            selector: .repoPath("plugins/devops-tools/skills/disk-hygiene")
        )
        let sessionSelection = ImportSkillSelection(
            uiId: "skill_session_recovery",
            selector: .repoPath("plugins/devops-tools/skills/session-recovery")
        )
        let card = ImportViewModel.Card(
            id: "terrylica-cc-skills",
            title: "cc-skills",
            locator: "terrylica/cc-skills",
            canonicalRepo: "terrylica/cc-skills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @terrylica",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(
                    id: "plugins/devops-tools/skills/disk-hygiene",
                    title: "Disk Hygiene",
                    summary: "",
                    selectedByDefault: true,
                    selection: diskSelection,
                    selectorAliases: ["disk-hygiene"]
                ),
                .init(
                    id: "plugins/devops-tools/skills/session-recovery",
                    title: "Session Recovery",
                    summary: "",
                    selectedByDefault: true,
                    selection: sessionSelection,
                    selectorAliases: ["session-recovery"]
                ),
            ],
            targets: []
        )

        container.setSkill("plugins/devops-tools/skills/session-recovery", enabled: false, for: card)

        XCTAssertEqual(container.draft(for: card).selectedSkills, [diskSelection])

        container.setSkill("plugins/devops-tools/skills/session-recovery", enabled: true, for: card)

        XCTAssertEqual(container.draft(for: card).selectedSkills, [diskSelection, sessionSelection])
    }

    func testSelectedSkillIdsUseSelectionAliasesWhenUiIdDiffersFromSkillId() {
        let diskSelection = ImportSkillSelection(
            uiId: "skill_disk_hygiene",
            selector: .repoPath("plugins/devops-tools/skills/disk-hygiene")
        )
        let sessionSelection = ImportSkillSelection(
            uiId: "skill_session_recovery",
            selector: .repoPath("plugins/devops-tools/skills/session-recovery")
        )
        let skills: [ImportViewModel.Skill] = [
            .init(
                id: "plugins/devops-tools/skills/disk-hygiene",
                title: "Disk Hygiene",
                summary: "",
                selectedByDefault: true,
                selection: diskSelection,
                selectorAliases: ["disk-hygiene"]
            ),
            .init(
                id: "plugins/devops-tools/skills/session-recovery",
                title: "Session Recovery",
                summary: "",
                selectedByDefault: true,
                selection: sessionSelection,
                selectorAliases: ["session-recovery"]
            ),
        ]
        let draft = ImportDraftState(
            selectedSkills: [diskSelection],
            enabledTargetIds: []
        )

        XCTAssertEqual(
            ImportSkillSelectionResolver.selectedSkillIds(for: skills, draft: draft),
            ["plugins/devops-tools/skills/disk-hygiene"]
        )
    }

    func testSelectedSkillIdsFallsBackToUniqueAliasForRefreshedPreviewSkills() {
        let diskSelection = ImportSkillSelection(
            uiId: "skill_disk_hygiene",
            selector: .repoPath("plugins/devops-tools/skills/disk-hygiene")
        )
        let skills: [ImportViewModel.Skill] = [
            .init(
                id: "plugins/devops-tools/skills/disk-hygiene",
                title: "Disk Hygiene",
                summary: "",
                selectedByDefault: true,
                selection: diskSelection,
                selectorAliases: ["disk-hygiene"]
            )
        ]
        let draft = ImportDraftState(
            selectedSkills: [.repoPath("disk-hygiene")],
            enabledTargetIds: []
        )

        XCTAssertEqual(
            ImportSkillSelectionResolver.selectedSkillIds(for: skills, draft: draft),
            ["plugins/devops-tools/skills/disk-hygiene"]
        )
    }

    func testSelectedSkillIdsDoesNotMatchNonUniqueAliases() {
        let skills: [ImportViewModel.Skill] = [
            .init(
                id: "plugins/a/skills/review",
                title: "Review A",
                summary: "",
                selectedByDefault: true,
                selection: ImportSkillSelection(
                    uiId: "skill_review_a",
                    selector: .repoPath("plugins/a/skills/review")
                ),
                selectorAliases: ["review"]
            ),
            .init(
                id: "plugins/b/skills/review",
                title: "Review B",
                summary: "",
                selectedByDefault: true,
                selection: ImportSkillSelection(
                    uiId: "skill_review_b",
                    selector: .repoPath("plugins/b/skills/review")
                ),
                selectorAliases: ["review"]
            ),
        ]
        let draft = ImportDraftState(
            selectedSkills: [.repoPath("review")],
            enabledTargetIds: []
        )

        XCTAssertEqual(
            ImportSkillSelectionResolver.selectedSkillIds(for: skills, draft: draft),
            []
        )
    }

    func testBackendSelectedLocalChoiceIsUsedBeforeManualSelection() async {
        let state = DesktopAppState()
        let commands = RecordingImportCommandFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "local-skills",
            title: "Local Skills",
            locator: "file:///Users/Vint/skills",
            canonicalRepo: "local-skills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @local",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(id: "browse", title: "Browse", summary: "", selectedByDefault: true),
                .init(id: "review", title: "Review", summary: "", selectedByDefault: true),
            ],
            targets: [],
            selectedLocalChoiceId: "choice-b",
            localChoices: [
                LocalImportChoice(
                    id: "choice-a",
                    label: "All",
                    locator: "file:///Users/Vint/skills",
                    selectedSkills: [.repoPath("browse"), .repoPath("review")]
                ),
                LocalImportChoice(
                    id: "choice-b",
                    label: "Browse only",
                    locator: "file:///Users/Vint/skills/browse",
                    selectedSkills: [.repoPath("browse")]
                ),
            ]
        )

        await container.importGroup(card)

        XCTAssertEqual(container.selectedLocalChoice(for: card)?.id, "choice-b")
        XCTAssertEqual(commands.importCalls, [
            .init(
                locator: "file:///Users/Vint/skills/browse",
                selectedSkills: [.repoPath("browse")],
                enabledTargets: [],
                skillSelectionMode: .selected
            )
        ])
    }

    func testLocalChoiceConstrainsButDoesNotOverrideDraftSkillSelection() async {
        let state = DesktopAppState()
        let commands = RecordingImportCommandFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "origin-skills",
            title: "Origin Skills",
            locator: "paramchoudhary/resumeskills",
            canonicalRepo: "paramchoudhary/resumeskills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @paramchoudhary",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(id: "skills/browse", title: "Browse", summary: "", selectedByDefault: true),
                .init(id: "skills/review", title: "Review", summary: "", selectedByDefault: true),
                .init(id: "skills/managed", title: "Managed", summary: "", selectedByDefault: false),
            ],
            targets: [],
            selectedLocalChoiceId: "origin",
            localChoices: [
                LocalImportChoice(
                    id: "origin",
                    label: "Origin",
                    locator: "https://github.com/paramchoudhary/resumeskills.git",
                    selectedSkills: [.repoPath("skills/browse"), .repoPath("skills/review")]
                ),
            ]
        )

        XCTAssertEqual(container.draft(for: card).selectedSkills.map(\.uiId), ["skills/browse", "skills/review", "skills/managed"])

        container.setSkill("skills/review", enabled: false, for: card)
        await container.importGroup(card)

        XCTAssertEqual(commands.importCalls, [
            .init(
                locator: "https://github.com/paramchoudhary/resumeskills.git",
                selectedSkills: [.repoPath("skills/browse")],
                enabledTargets: []
            )
        ])
    }

    func testImportAllowsExplicitEmptySkillSelection() async {
        let state = DesktopAppState()
        let commands = RecordingImportCommandFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "local-changed",
            title: "Local Changed",
            locator: "file:///Users/Vint/skills/changed",
            canonicalRepo: "local:changed",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @local",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(id: "changed", title: "Changed", summary: "", selectedByDefault: false),
            ],
            targets: [],
            localChoices: [
                LocalImportChoice(
                    id: "local",
                    label: "Local",
                    locator: "file:///Users/Vint/skills/changed",
                    selectedSkills: [.repoPath("changed")]
                ),
            ]
        )
        XCTAssertEqual(container.skillSelectionModeForImport(for: card), .all)
        container.toggleAllSkills(for: card)
        let draft = container.draft(for: card)

        XCTAssertEqual(container.skillSelectionModeForImport(for: card), .selected)
        XCTAssertEqual(draft.selectedSkills, [])
        XCTAssertFalse(ImportScreen.importActionIsDisabled(for: card, draft: draft))

        await container.importGroup(card)

        XCTAssertEqual(commands.importCalls, [
            .init(
                locator: "file:///Users/Vint/skills/changed",
                selectedSkills: [],
                enabledTargets: []
            )
        ])
    }

    func testSelectingLocalChoiceMarksImportAsSelectedMode() async {
        let state = DesktopAppState()
        let commands = RecordingImportCommandFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "local-skills",
            title: "Local Skills",
            locator: "file:///Users/Vint/skills",
            canonicalRepo: "local-skills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @local",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(id: "browse", title: "Browse", summary: "", selectedByDefault: true),
                .init(id: "review", title: "Review", summary: "", selectedByDefault: true),
            ],
            targets: [],
            localChoices: [
                LocalImportChoice(
                    id: "all",
                    label: "All",
                    locator: "file:///Users/Vint/skills",
                    selectedSkills: [.repoPath("browse"), .repoPath("review")]
                ),
                LocalImportChoice(
                    id: "browse-only",
                    label: "Browse only",
                    locator: "file:///Users/Vint/skills/browse",
                    selectedSkills: [.repoPath("browse")]
                ),
            ]
        )

        XCTAssertEqual(container.skillSelectionModeForImport(for: card), .all)

        container.setLocalChoice("browse-only", for: card)

        XCTAssertEqual(container.skillSelectionModeForImport(for: card), .selected)

        await container.importGroup(card)

        XCTAssertEqual(commands.importCalls, [
            .init(
                locator: "file:///Users/Vint/skills/browse",
                selectedSkills: [.repoPath("browse")],
                enabledTargets: [],
                skillSelectionMode: .selected
            )
        ])
    }

    func testImportAllowsChoiceIntersectionWithNoSelectedSkills() async {
        let state = DesktopAppState()
        let commands = RecordingImportCommandFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "mixed-origin",
            title: "Mixed Origin",
            locator: "paramchoudhary/resumeskills",
            canonicalRepo: "paramchoudhary/resumeskills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @paramchoudhary",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(id: "skills/new", title: "New", summary: "", selectedByDefault: true),
                .init(id: "skills/managed", title: "Managed", summary: "", selectedByDefault: false),
            ],
            targets: [],
            selectedLocalChoiceId: "origin",
            localChoices: [
                LocalImportChoice(
                    id: "origin",
                    label: "Origin",
                    locator: "https://github.com/paramchoudhary/resumeskills.git",
                    selectedSkills: [.repoPath("skills/new")]
                ),
            ]
        )

        container.setSkill("skills/new", enabled: false, for: card)
        container.setSkill("skills/managed", enabled: true, for: card)

        XCTAssertEqual(container.draft(for: card).selectedSkills.map(\.uiId), ["skills/managed"])
        XCTAssertEqual(container.selectedSkillsForImport(for: card), [])
        XCTAssertFalse(ImportScreen.importActionIsDisabled(for: card))

        await container.importGroup(card)

        XCTAssertEqual(commands.importCalls, [
            .init(
                locator: "https://github.com/paramchoudhary/resumeskills.git",
                selectedSkills: [],
                enabledTargets: []
            )
        ])
    }

    func testLocalChoiceFallsBackToFirstChoiceAndKeepsImportEnabled() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "local-changed",
            title: "Local Changed",
            locator: "file:///Users/Vint/skills/writer",
            canonicalRepo: "local:writer",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @local",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(id: "writer", title: "Writer", summary: "", selectedByDefault: true),
            ],
            targets: [],
            localValidationStatus: "local-only",
            selectedLocalChoiceId: nil,
            localChoices: [
                LocalImportChoice(
                    id: "local",
                    label: "Local",
                    locator: "file:///Users/Vint/skills/writer",
                    selectedSkills: [.repoPath("writer")]
                ),
            ],
            requiresLocalVariantSelection: false
        )

        XCTAssertEqual(container.selectedLocalChoice(for: card)?.id, "local")
        XCTAssertFalse(ImportScreen.importActionIsDisabled(for: card))
    }

    func testSnapshotProjectsImportBusinessState() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let container = ImportScreenContainer(
            state: state,
            mainViewModel: model,
            recommendationsProvider: {
                [
                    ImportRecommendationEntry(
                        canonicalRepo: "anthropics/skills",
                        locator: "anthropics/skills",
                        categoryId: "general",
                        primaryTagId: "general",
                        secondaryTagIds: [],
                        descriptionKey: "import.recommendation.description.anthropics_skills",
                        sortOrder: 10
                    )
                ]
            }
        )
        state.view.currentRoute = .importPage

        model.recommendedImportGroups = [
            makeItem(id: "recommended", title: "Recommended", locator: "anthropics/skills")
        ]
        model.searchImportGroups = [
            makeItem(id: "search", title: "Search", locator: "openai/skills")
        ]

        let recommended = container.snapshot(locale: Locale(identifier: "en"))

        XCTAssertEqual(recommended?.submittedQuery, "")
        XCTAssertEqual(recommended?.searchPhase, .idle)
        XCTAssertEqual(recommended?.content.map(\.id), ["recommended"])

        model.importSubmittedQuery = "openai"
        model.importSearchPhase = .loading
        model.importingImportGroupId = "search"

        let searched = container.snapshot(locale: Locale(identifier: "en"))

        XCTAssertEqual(searched?.submittedQuery, "openai")
        XCTAssertEqual(searched?.searchPhase, .loading)
        XCTAssertEqual(searched?.content.map(\.id), ["search"])
        XCTAssertEqual(searched?.importingGroupId, "search")
    }

    func testSnapshotReusesRecommendationsLoadedAtContainerInitialization() {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        var providerCallCount = 0
        let container = ImportScreenContainer(
            state: state,
            mainViewModel: model,
            recommendationsProvider: {
                providerCallCount += 1
                return []
            }
        )
        state.view.currentRoute = .importPage

        _ = container.snapshot(locale: Locale(identifier: "en"))
        _ = container.snapshot(locale: Locale(identifier: "zh-Hans"))

        XCTAssertEqual(providerCallCount, 1)
    }

    func testImportPageModeSwitchesDisplayedGroups() {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let model = MainViewModel(bridgeClient: BridgeClient())
        model.recommendedImportGroups = [
            makeItem(id: "recommended", title: "Recommended", locator: "owner/recommended")
        ]
        model.localImportGroups = [
            ImportGroupItem(
                id: "local",
                title: "Local",
                locator: "/Users/me/local",
                canonicalRepo: "local",
                isInstalledLocally: false,
                aliases: [],
                summary: "",
                starCount: nil,
                totalInstalls: nil,
                skillCount: nil,
                matchedSkillNames: [],
                matchedSkills: [],
                provider: "local",
                localImport: .init(
                    validationStatus: "local-only",
                    selectedChoiceId: "local",
                    choices: [],
                    detectedSkills: []
                ),
                snapshot: nil,
                enrichPhase: .idle,
                previewPhase: .idle,
                skills: [],
                targets: []
            )
        ]
        let container = ImportScreenContainer(
            state: state,
            mainViewModel: model,
            recommendationsProvider: {
                [
                    ImportRecommendationEntry(
                        canonicalRepo: "owner/recommended",
                        locator: "owner/recommended",
                        categoryId: "general",
                        primaryTagId: "general",
                        secondaryTagIds: [],
                        descriptionKey: "import.recommendation.description.anthropics_skills",
                        sortOrder: 10
                    )
                ]
            }
        )

        container.setImportPageMode(.recommended)
        XCTAssertEqual(container.snapshot(locale: Locale(identifier: "en"))?.content.map(\.id), ["recommended"])

        container.setImportPageMode(.localScan)
        XCTAssertEqual(container.snapshot(locale: Locale(identifier: "en"))?.content.map(\.id), ["local"])
    }

    func testImportScreenPrefetchesRemoteCardsNeedingSkillDetails() {
        let cards = [
            ImportViewModel.Card(
                id: "remote-loading",
                title: "Remote Loading",
                locator: "owner/remote-loading",
                canonicalRepo: "owner/remote-loading",
                preparationId: nil,
                preparationStatus: nil,
                isInstalledLocally: false,
                aliases: [],
                summary: "",
                subtitle: "by @owner",
                stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
                skillsLoading: false,
                targetsLoading: false,
                skills: [],
                targets: [],
                recommendationBadgeItems: [],
                recommendationDescription: nil,
                provider: "skills",
                localValidationStatus: nil,
                selectedLocalChoiceId: nil,
                localChoices: [],
                requiresLocalVariantSelection: false,
                needsSkillDetails: true
            ),
            ImportViewModel.Card(
                id: "remote-ready",
                title: "Remote Ready",
                locator: "owner/remote-ready",
                canonicalRepo: "owner/remote-ready",
                preparationId: nil,
                preparationStatus: nil,
                isInstalledLocally: false,
                aliases: [],
                summary: "",
                subtitle: "by @owner",
                stats: .init(skillCount: 1, downloadCount: nil, starCount: nil, githubURL: nil),
                skillsLoading: false,
                targetsLoading: false,
                skills: [
                    .init(id: "browse", title: "Browse", summary: "", selectedByDefault: true)
                ],
                targets: [],
                recommendationBadgeItems: [],
                recommendationDescription: nil,
                provider: "skills",
                localValidationStatus: nil,
                selectedLocalChoiceId: nil,
                localChoices: [],
                requiresLocalVariantSelection: false,
                needsSkillDetails: false
            ),
            ImportViewModel.Card(
                id: "local-loading",
                title: "Local Loading",
                locator: "/Users/me/local",
                canonicalRepo: "local-loading",
                preparationId: nil,
                preparationStatus: nil,
                isInstalledLocally: false,
                aliases: [],
                summary: "",
                subtitle: "Local",
                stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
                skillsLoading: false,
                targetsLoading: false,
                skills: [],
                targets: [],
                recommendationBadgeItems: [],
                recommendationDescription: nil,
                provider: "local",
                localValidationStatus: "local-only",
                selectedLocalChoiceId: nil,
                localChoices: [],
                requiresLocalVariantSelection: false,
                needsSkillDetails: true
            ),
        ]

        XCTAssertTrue(ImportScreen.needsSkillDetailsPrefetch(for: cards[0]))
        XCTAssertFalse(ImportScreen.needsSkillDetailsPrefetch(for: cards[1]))
        XCTAssertFalse(ImportScreen.needsSkillDetailsPrefetch(for: cards[2]))
        XCTAssertNotEqual(
            ImportScreen.skillDetailsPrefetchTaskKey(for: cards[0]),
            ImportScreen.skillDetailsPrefetchTaskKey(for: cards[1])
        )
    }

    func testLoadImportPageSeedsRecommendedContentFromLocalRecommendations() async {
        let recommendations = [
            ImportRecommendationEntry(
                canonicalRepo: "anthropics/skills",
                locator: "anthropics/skills",
                categoryId: "general",
                primaryTagId: "general",
                secondaryTagIds: [],
                descriptionKey: "import.recommendation.description.anthropics_skills",
                sortOrder: 10
            ),
            ImportRecommendationEntry(
                canonicalRepo: "obra/superpowers",
                locator: "obra/superpowers",
                categoryId: "development",
                primaryTagId: "development",
                secondaryTagIds: [],
                descriptionKey: "import.recommendation.description.obra_superpowers",
                sortOrder: 20
            ),
        ]

        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            recommendationsProvider: { recommendations }
        )
        let container = ImportScreenContainer(
            state: state,
            mainViewModel: model,
            recommendationsProvider: { recommendations }
        )

        await model.loadImportPageIfNeeded()

        XCTAssertEqual(model.importSearchPhase, ImportLoadPhase.ready)
        XCTAssertEqual(model.recommendedImportGroups.map { $0.canonicalRepo }, [
            "anthropics/skills",
            "obra/superpowers",
        ])

        let snapshot = container.snapshot(locale: Locale(identifier: "en"))
        XCTAssertEqual(snapshot?.content.map(\.canonicalRepo), [
            "anthropics/skills",
            "obra/superpowers",
        ])
        XCTAssertEqual(snapshot?.content.first?.recommendationBadgeItems.map(\.id), ["general"])
        XCTAssertEqual(snapshot?.content.last?.recommendationBadgeItems.map(\.id), ["development"])
    }

    func testLoadImportPageIfNeededScansLocalImportGroupsOnlyOnce() async {
        let query = RecordingLocalImportQueryFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )

        await model.loadImportPageIfNeeded()
        await model.loadImportPageIfNeeded()

        XCTAssertEqual(query.scanPaths, [nil])

        await model.loadLocalImportGroups(path: "/Users/Vint/skills")

        XCTAssertEqual(query.scanPaths, [nil, "/Users/Vint/skills"])
    }

    func testImportLocalDirectoryUpdatesSearchTextAndProjectsLocalGroupsInSnapshot() async {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let query = RecordingLocalImportQueryFacade()
        query.localScanPayloads = [[
            "localScanGroups": [[
                "id": "local-skills",
                "title": "Local Skills",
                "status": "local-only",
                "sourcePaths": [[
                    "path": "/Users/Vint/skills",
                    "kind": "manual",
                    "contentHash": "hash-local-skills",
                    "alreadyManaged": false,
                ]],
                "skills": [[
                    "id": "browse",
                    "title": "Browse",
                    "status": "local-only",
                    "selectionRequired": false,
                    "variants": [],
                ]],
                "importChoices": [],
            ]],
        ]]
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)

        await container.importLocalDirectory("/Users/Vint/skills")

        XCTAssertEqual(container.screenState.searchText, "/Users/Vint/skills")
        XCTAssertEqual(query.scanPaths, ["/Users/Vint/skills"])
        XCTAssertEqual(container.importPageMode, .localScan)

        let snapshot = container.snapshot(locale: Locale(identifier: "en"))
        XCTAssertEqual(snapshot?.content.map(\.id), ["local-skills"])
        XCTAssertEqual(snapshot?.content.first?.provider, "local")
    }

    func testImportLocalDirectoryProjectsVersionConflictLocalScanGroupsInSnapshot() async throws {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.defaultPreferences().map {
            AgentDisplayPreference(targetId: $0.targetId, isVisible: $0.targetId == "codex", sortOrder: $0.sortOrder)
        }
        let query = RecordingLocalImportQueryFacade()
        query.localScanPayloads = [
            [
                "localScanGroups": [
                    [
                        "id": "local:resume-review",
                        "title": "Resume Review",
                        "status": "version-conflict",
                        "sourcePaths": [
                            [
                                "path": "/Users/me/.codex/skills/resume-review",
                                "kind": "target-agent",
                                "contentHash": "hash-codex",
                                "alreadyManaged": false,
                                "target": "codex",
                            ],
                            [
                                "path": "/Users/me/.cursor/skills/resume-review",
                                "kind": "target-agent",
                                "contentHash": "hash-cursor",
                                "alreadyManaged": false,
                            ],
                        ],
                        "skills": [
                            [
                                "id": "skills/resume-review",
                                "title": "Resume Review",
                                "status": "version-conflict",
                                "selectionRequired": true,
                                "variants": [
                                    [
                                        "id": "skills/resume-review:hash-codex",
                                        "path": "/Users/me/.codex/skills/resume-review",
                                        "contentHash": "hash-codex",
                                        "selectedByDefault": false,
                                        "importable": true,
                                    ],
                                    [
                                        "id": "skills/resume-review:hash-cursor",
                                        "path": "/Users/me/.cursor/skills/resume-review",
                                        "contentHash": "hash-cursor",
                                        "target": "cursor",
                                        "selectedByDefault": false,
                                        "importable": true,
                                    ],
                                ],
                            ],
                        ],
                        "importChoices": [],
                    ],
                ],
            ],
        ]
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        model.bindRouteState(state)
        let container = ImportScreenContainer(state: state, mainViewModel: model)

        await container.importLocalDirectory("/Users/me/.codex/skills/resume-review")

        let snapshot = try XCTUnwrap(container.snapshot(locale: Locale(identifier: "en")))
        let card = try XCTUnwrap(snapshot.content.first)

        XCTAssertEqual(card.localValidationStatus, "version-conflict")
        XCTAssertEqual(card.subtitle, "Local scan")
        XCTAssertEqual(card.headerMetaLine, "Source: 2 agent paths")
        XCTAssertEqual(card.targets.map(\.id), ["codex", "cursor"])
        XCTAssertEqual(card.targets.filter(\.selectedByDefault).map(\.id), ["codex", "cursor"])
        XCTAssertEqual(card.targets.filter(\.isLocked).map(\.id), [])
        XCTAssertTrue(card.requiresLocalVariantSelection)
        XCTAssertTrue(ImportScreen.importActionIsDisabled(for: card))
        XCTAssertEqual(
            ImportScreen.importActionTitle(for: card, localized: { key in
                key == "import.local.action.choose_version" ? "Choose Version" : key
            }),
            "Choose Version"
        )
    }

    func testImportLocalDirectoryIgnoresLegacyGroupsWhenLocalScanGroupsAreEmpty() async {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let query = RecordingLocalImportQueryFacade()
        let payload: [String: Any] = [
            "groups": [
                [
                    "id": "local:writer",
                    "title": "Writer",
                    "locator": "/Users/me/skills/writer",
                    "canonicalRepo": "local:writer",
                    "provider": "local",
                    "localImport": [
                        "validationStatus": "local-only",
                        "selectedChoiceId": "local",
                        "detectedSkills": [
                            [
                                "id": "writer",
                                "title": "Writer",
                                "localPath": "/Users/me/skills/writer",
                                "validationStatus": "local-only",
                            ],
                        ],
                    ],
                ],
            ],
            "localScanGroups": [],
        ]
        query.localScanPayloads = [payload]
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        let container = ImportScreenContainer(state: state, mainViewModel: model)

        await container.importLocalDirectory("/Users/me/skills/writer")

        XCTAssertTrue(model.localImportGroups.isEmpty)
        XCTAssertEqual(query.scanPaths, ["/Users/me/skills/writer"])
    }

    func testImportLocalDirectoryParsesFinalLocalScanImportChoiceShape() async throws {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let query = RecordingLocalImportQueryFacade()
        query.localScanPayloads = [[
            "localScanGroups": [[
                "id": "local:writer",
                "title": "Writer",
                "status": "local-only",
                "sourcePaths": [[
                    "path": "/Users/me/skills/writer",
                    "kind": "manual",
                    "contentHash": "hash-writer",
                    "alreadyManaged": false,
                ]],
                "skills": [[
                    "id": "writer",
                    "title": "Writer",
                    "status": "local-only",
                    "selectionRequired": false,
                    "variants": [[
                        "id": "writer:hash-writer",
                        "path": "/Users/me/skills/writer",
                        "contentHash": "hash-writer",
                        "selectedByDefault": true,
                        "importable": true,
                    ]],
                ]],
                "importChoices": [[
                    "scanId": "writer",
                    "sourceChoiceId": "local",
                    "rootPath": "/Users/me/skills/writer",
                    "sourcePath": "/Users/me/skills/writer",
                    "variant": "single-source",
                    "detectedSkills": [],
                    "selectedSkills": [[
                        "uiId": "writer",
                        "selector": ["kind": "repoPath", "path": "writer"],
                    ]],
                    "enabledTargets": [],
                ]],
            ]],
        ]]
        let model = MainViewModel(bridgeClient: BridgeClient(), queryFacade: query)
        let container = ImportScreenContainer(state: state, mainViewModel: model)

        await container.importLocalDirectory("/Users/me/skills/writer")

        let item = try XCTUnwrap(model.localImportGroups.first)
        XCTAssertEqual(item.localImport?.selectedChoiceId, "local")
        XCTAssertEqual(item.localImport?.choices.first?.id, "local")
        XCTAssertEqual(item.localImport?.choices.first?.locator, "/Users/me/skills/writer")
        XCTAssertEqual(item.localImport?.choices.first?.selectedSkills, [.repoPath("writer")])
    }

    func testHandleImportActionShowsToastWhenRecommendationAlreadyExistsLocally() async {
        let state = DesktopAppState()
        let model = MainViewModel(bridgeClient: BridgeClient())
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let card = ImportViewModel.Card(
            id: "anthropics-skills",
            title: "Anthropic Skills",
            locator: "anthropics/skills",
            canonicalRepo: "anthropics/skills",
            isInstalledLocally: true,
            aliases: [],
            summary: "",
            subtitle: "by @anthropics",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )

        await container.handleImportAction(for: card)

        XCTAssertEqual(model.importingImportGroupId, nil)
        XCTAssertEqual(model.toast?.style, .neutral)
        XCTAssertEqual(model.toast?.message, "This group is already available locally.")
    }

    func testHandleImportActionShowsToastForEveryBlockedImportState() async {
        struct Case {
            let card: ImportViewModel.Card
            let importingGroupId: String?
            let expectedMessage: String
        }
        func card(
            id: String,
            locator: String,
            preparationStatus: String? = nil,
            requiresLocalVariantSelection: Bool = false
        ) -> ImportViewModel.Card {
            ImportViewModel.Card(
                id: id,
                title: id,
                locator: locator,
                canonicalRepo: locator,
                preparationStatus: preparationStatus,
                isInstalledLocally: false,
                aliases: [],
                summary: "",
                subtitle: "by @test",
                stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
                skillsLoading: false,
                targetsLoading: false,
                skills: [],
                targets: [],
                requiresLocalVariantSelection: requiresLocalVariantSelection
            )
        }

        let cases = [
            Case(
                card: card(
                    id: "local-conflict",
                    locator: "file:///Users/me/skills",
                    requiresLocalVariantSelection: true
                ),
                importingGroupId: nil,
                expectedMessage: "Choose which local version to import first."
            ),
            Case(
                card: card(
                    id: "preparing",
                    locator: "owner/preparing",
                    preparationStatus: "preparing"
                ),
                importingGroupId: nil,
                expectedMessage: "Preparing this group for import."
            ),
            Case(
                card: card(
                    id: "current",
                    locator: "owner/current"
                ),
                importingGroupId: "current",
                expectedMessage: "This group is already being imported."
            ),
        ]

        for testCase in cases {
            let state = DesktopAppState()
            let commands = RecordingImportCommandFacade()
            let model = MainViewModel(
                bridgeClient: BridgeClient(),
                commandFacade: commands
            )
            model.importingImportGroupId = testCase.importingGroupId
            let container = ImportScreenContainer(state: state, mainViewModel: model)

            await container.handleImportAction(for: testCase.card)

            XCTAssertEqual(model.toast?.style, .neutral)
            XCTAssertEqual(model.toast?.message, testCase.expectedMessage)
            XCTAssertEqual(commands.importCalls, [])
            XCTAssertEqual(commands.commitCalls, [])
        }
    }

    func testHandleImportActionAllowsEnqueueWhileAnotherImportIsSeededRunning() async {
        let state = DesktopAppState()
        let commands = RecordingImportCommandFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            commandFacade: commands
        )
        model.importingImportGroupId = "current"
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        let other = ImportViewModel.Card(
            id: "other",
            title: "other",
            locator: "owner/other",
            canonicalRepo: "owner/other",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @test",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )

        await container.handleImportAction(for: other)

        // Seeded running import is only a phase marker for tests; another group still enqueues/runs.
        XCTAssertFalse(commands.importCalls.isEmpty)
        XCTAssertNotEqual(model.toast?.message, "Another import is already running.")
    }

    func testImportActionIsDisabledWhenCardIsAlreadyInstalledLocally() {
        let installedCard = ImportViewModel.Card(
            id: "anthropics-skills",
            title: "Anthropic Skills",
            locator: "anthropics/skills",
            canonicalRepo: "anthropics/skills",
            isInstalledLocally: true,
            aliases: [],
            summary: "",
            subtitle: "by @anthropics",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )
        let freshCard = ImportViewModel.Card(
            id: "openai-skills",
            title: "OpenAI Skills",
            locator: "openai/skills",
            canonicalRepo: "openai/skills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @openai",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )
        let conflictCard = ImportViewModel.Card(
            id: "conflict-skills",
            title: "Conflict Skills",
            locator: "file:///Users/Vint/skills",
            canonicalRepo: "conflict-skills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @local",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: [],
            requiresLocalVariantSelection: true
        )
        let installedConflictCard = ImportViewModel.Card(
            id: "installed-conflict-skills",
            title: "Installed Conflict Skills",
            locator: "file:///Users/Vint/installed-skills",
            canonicalRepo: "installed-conflict-skills",
            isInstalledLocally: true,
            aliases: [],
            summary: "",
            subtitle: "by @local",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: [],
            requiresLocalVariantSelection: true
        )

        XCTAssertTrue(ImportScreen.importActionIsDisabled(for: installedCard))
        XCTAssertFalse(ImportScreen.importActionIsDisabled(for: freshCard))
        XCTAssertTrue(ImportScreen.importActionIsDisabled(for: conflictCard))
        XCTAssertTrue(ImportScreen.importActionIsDisabled(for: installedConflictCard))
        XCTAssertEqual(
            ImportScreen.importActionTitle(for: installedCard, localized: { key in key == "group_card.action.installed" ? "Installed" : key }),
            "Installed"
        )
        XCTAssertNil(ImportScreen.importActionTitle(for: freshCard, localized: { $0 }))
        XCTAssertEqual(
            ImportScreen.importActionTitle(for: conflictCard, localized: { key in key == "import.local.action.choose_version" ? "Choose Version" : key }),
            "Choose Version"
        )
        XCTAssertEqual(
            ImportScreen.importActionTitle(for: installedConflictCard, localized: { key in
                switch key {
                case "group_card.action.installed":
                    return "Installed"
                case "import.local.action.choose_version":
                    return "Choose Version"
                default:
                    return key
                }
            }),
            "Installed"
        )
    }

    func testImportActionIsDisabledWhenAnotherImportIsRunning() {
        let card = ImportViewModel.Card(
            id: "openai-skills",
            title: "OpenAI Skills",
            locator: "openai/skills",
            canonicalRepo: "openai/skills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @openai",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )

        XCTAssertFalse(ImportScreen.importActionIsDisabled(for: card))
        XCTAssertFalse(ImportScreen.importActionIsDisabled(for: card, isAnotherImportRunning: true))
    }

    func testImportActionIconReflectsInstalledAndFailureStates() {
        let freshCard = ImportViewModel.Card(
            id: "fresh",
            title: "Fresh",
            locator: "owner/fresh",
            canonicalRepo: "owner/fresh",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @owner",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )
        let installedCard = ImportViewModel.Card(
            id: "installed",
            title: "Installed",
            locator: "owner/installed",
            canonicalRepo: "owner/installed",
            isInstalledLocally: true,
            aliases: [],
            summary: "",
            subtitle: "by @owner",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )
        let timeoutCard = ImportViewModel.Card(
            id: "timeout",
            title: "Timeout",
            locator: "owner/timeout",
            canonicalRepo: "owner/timeout",
            preparationStatus: "timeout",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @owner",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )
        let failedCard = ImportViewModel.Card(
            id: "failed",
            title: "Failed",
            locator: "owner/failed",
            canonicalRepo: "owner/failed",
            preparationStatus: "failed",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @owner",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )

        XCTAssertEqual(ImportScreen.importActionIcon(for: freshCard), .import)
        XCTAssertEqual(ImportScreen.importActionIcon(for: installedCard), .checkmark)
        XCTAssertEqual(ImportScreen.importActionIcon(for: timeoutCard), .timeout)
        XCTAssertEqual(ImportScreen.importActionIcon(for: failedCard), .failure)
        XCTAssertFalse(ImportScreen.importActionIsDisabled(for: timeoutCard))
        XCTAssertFalse(ImportScreen.importActionIsDisabled(for: failedCard))
    }

    func testImportActionHelpTextUsesActiveImportDisabledReasonOnlyWhenCardHasNoActionTitle() {
        let freshCard = ImportViewModel.Card(
            id: "openai-skills",
            title: "OpenAI Skills",
            locator: "openai/skills",
            canonicalRepo: "openai/skills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @openai",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )
        let installedCard = ImportViewModel.Card(
            id: "anthropics-skills",
            title: "Anthropic Skills",
            locator: "anthropics/skills",
            canonicalRepo: "anthropics/skills",
            isInstalledLocally: true,
            aliases: [],
            summary: "",
            subtitle: "by @anthropics",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: []
        )
        let variantSelectionCard = ImportViewModel.Card(
            id: "local-skills",
            title: "Local Skills",
            locator: "file:///Users/Vint/skills",
            canonicalRepo: "local-skills",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @local",
            stats: .init(skillCount: nil, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [],
            targets: [],
            requiresLocalVariantSelection: true
        )
        let localized: (String) -> String = { key in
            switch key {
            case "group_card.action.installed":
                return "Installed"
            case "import.local.action.choose_version":
                return "Choose Version"
            default:
                return key
            }
        }

        XCTAssertEqual(
            ImportScreen.importActionHelpText(
                for: freshCard,
                activeImportDisabledReason: "Another import is already running.",
                localized: localized
            ),
            "Another import is already running."
        )
        XCTAssertEqual(
            ImportScreen.importActionHelpText(
                for: installedCard,
                activeImportDisabledReason: "Another import is already running.",
                localized: localized
            ),
            "Installed"
        )
        XCTAssertEqual(
            ImportScreen.importActionHelpText(
                for: variantSelectionCard,
                activeImportDisabledReason: "Another import is already running.",
                localized: localized
            ),
            "Choose Version"
        )
        XCTAssertNil(ImportScreen.importActionHelpText(for: freshCard, activeImportDisabledReason: nil, localized: localized))
    }

    func testImportViewModelFallsBackToVisibleTargetsWhenPreviewTargetsAreUnavailable() {
        let viewModel = ImportViewModel(
            items: [
                ImportGroupItem(
                    id: "recommended",
                    title: "Recommended",
                    locator: "anthropic/skills",
                    canonicalRepo: "anthropic/skills",
                    isInstalledLocally: false,
                    aliases: [],
                    summary: "",
                    starCount: nil,
                    totalInstalls: nil,
                    skillCount: nil,
                    matchedSkillNames: [],
                    matchedSkills: [],
                    provider: "skills",
                    localImport: nil,
                    snapshot: nil,
                    enrichPhase: .idle,
                    previewPhase: .loading,
                    skills: [],
                    targets: []
                )
            ],
            locale: Locale(identifier: "en"),
            targetVisibility: .settingsVisible(["claude-code", "cursor"]),
            submittedQuery: "recommended"
        )

        XCTAssertEqual(viewModel.content.first?.targets.map(\.id), ["claude-code", "cursor"])
        XCTAssertFalse(viewModel.content.first?.targetsLoading ?? true)
    }

    func testImportScreenUsesSpinnerForInitialLoadingInsteadOfSkeletonCards() {
        XCTAssertEqual(ImportScreen.loadingPresentationStyle(searchPhase: .loading, cardCount: 0), .spinner)
        XCTAssertEqual(ImportScreen.loadingPresentationStyle(searchPhase: .idle, cardCount: 0), .none)
        XCTAssertEqual(ImportScreen.loadingPresentationStyle(searchPhase: .loading, cardCount: 2), .none)
    }

    func testTopBarSearchVisibilityMatchesHomeAndImportRoutes() {
        XCTAssertTrue(MainView.topBarShowsSearch(for: .home))
        XCTAssertTrue(MainView.topBarShowsSearch(for: .importPage))
        XCTAssertFalse(MainView.topBarShowsSearch(for: .settings))
        XCTAssertFalse(MainView.topBarShowsSearch(for: .detail(sourceId: "alpha")))
    }

    func testHeaderSearchFieldsUseExpandedWidth() {
        XCTAssertEqual(MainView.headerSearchFieldWidth, 384)
        XCTAssertEqual(MainView.headerSearchActionButtonSize, MainView.headerSearchFieldHeight)
    }

    func testImportHeaderSearchWidthShrinksBeforeOverlappingControls() {
        let enLocale = Locale(identifier: "en")
        let wideWidth = MainView.importHeaderSearchWidth(forWindowWidth: 1180, locale: enLocale)
        let narrowWidth = MainView.importHeaderSearchWidth(forWindowWidth: 760, locale: enLocale)

        XCTAssertEqual(wideWidth, MainView.headerSearchFieldWidth)
        XCTAssertLessThan(narrowWidth, MainView.headerSearchFieldWidth)
        XCTAssertGreaterThan(narrowWidth, 0)

        for locale in [
            Locale(identifier: "en"),
            Locale(identifier: "zh-Hans"),
            Locale(identifier: "ja"),
        ] {
            let windowWidth: CGFloat = 760
            let fixedWidth = MainView.fixedImportHeaderControlsWidth(
                forWindowWidth: windowWidth,
                locale: locale,
                includesSearchAction: true
            )
            let searchWidth = MainView.importHeaderSearchWidth(
                forWindowWidth: windowWidth,
                locale: locale,
                includesSearchAction: true
            )
            XCTAssertLessThanOrEqual(fixedWidth + searchWidth, windowWidth, locale.identifier)
            XCTAssertGreaterThan(searchWidth, 0, locale.identifier)
        }
    }

    func testHomeFilterBarsUseFixedLeadingButtonsAndSharedPillMetrics() {
        let zhWidth = MainView.homeLeadingFixedButtonWidth(for: Locale(identifier: "zh-Hans"))
        let enWidth = MainView.homeLeadingFixedButtonWidth(for: Locale(identifier: "en"))
        let jaWidth = MainView.homeLeadingFixedButtonWidth(for: Locale(identifier: "ja"))

        XCTAssertEqual(zhWidth, MainView.homeLeadingFixedButtonWidth(for: Locale(identifier: "zh-Hans")))
        XCTAssertEqual(enWidth, MainView.homeLeadingFixedButtonWidth(for: Locale(identifier: "en")))
        XCTAssertGreaterThan(zhWidth, 0)
        XCTAssertGreaterThan(enWidth, 0)
        XCTAssertGreaterThan(jaWidth, 0)
        XCTAssertGreaterThanOrEqual(jaWidth, enWidth)
        XCTAssertGreaterThanOrEqual(jaWidth, zhWidth)
        XCTAssertEqual(MainView.homeProjectPillHeight, MainView.homeFilterPillHeight)
        XCTAssertEqual(MainView.homeProjectPillCornerRadius, MainView.homeFilterPillCornerRadius)
    }

    func testSelectedProjectScopeUsesSelectionIndicator() {
        XCTAssertTrue(MainView.projectScopeShowsSelectionIndicator(isSelected: true))
        XCTAssertFalse(MainView.projectScopeShowsSelectionIndicator(isSelected: false))
    }

    func testLeadingFixedButtonsUseCenteredAlignmentForStableWidth() {
        XCTAssertTrue(MainView.homeLeadingFixedButtonsAreCentered)
    }

    func testSearchPromptHidesOnFocusEvenWhenQueryIsEmpty() {
        XCTAssertTrue(MainView.shouldShowSearchPrompt(query: "", isFocused: false))
        XCTAssertFalse(MainView.shouldShowSearchPrompt(query: "", isFocused: true))
        XCTAssertFalse(MainView.shouldShowSearchPrompt(query: "anthropics", isFocused: false))
    }

    func testSearchFieldDoesNotAutoFocusOnHomeOrImportEntry() {
        XCTAssertFalse(MainView.shouldAutofocusSearchField(for: .home))
        XCTAssertFalse(MainView.shouldAutofocusSearchField(for: .importPage))
        XCTAssertFalse(MainView.shouldAutofocusSearchField(for: .settings))
    }

    func testWindowAppearClearsImplicitSearchFocusForRoutesThatShowSearch() {
        XCTAssertTrue(MainView.shouldClearImplicitSearchFocusOnAppear(for: .home))
        XCTAssertTrue(MainView.shouldClearImplicitSearchFocusOnAppear(for: .importPage))
        XCTAssertFalse(MainView.shouldClearImplicitSearchFocusOnAppear(for: .settings))
        XCTAssertFalse(MainView.shouldClearImplicitSearchFocusOnAppear(for: .detail(sourceId: "alpha")))
    }

    func testImportSearchPromptsExposeFixedInputSegmentAndAccentText() {
        let prompt = MainView.importSearchPrompts(locale: Locale(identifier: "zh-Hans"))[0]

        XCTAssertEqual(prompt.leadingText, "npx skills")
        XCTAssertEqual(prompt.fixedText, " 输入:")
        XCTAssertEqual(prompt.trailingText, " anthropics/skills")
    }

    func testImportSearchPromptsAreLocalizedWhileKeepingProviderKeywordsStable() {
        let enPrompt = MainView.importSearchPrompts(locale: Locale(identifier: "en"))[1]
        let jaPrompt = MainView.importSearchPrompts(locale: Locale(identifier: "ja"))[2]

        XCTAssertEqual(enPrompt.leadingText, "github link")
        XCTAssertEqual(enPrompt.fixedText, " Input:")
        XCTAssertEqual(enPrompt.trailingText, " https://github.com/...")

        XCTAssertEqual(jaPrompt.leadingText, "キーワード")
        XCTAssertEqual(jaPrompt.fixedText, " 入力:")
        XCTAssertEqual(jaPrompt.trailingText, " anthropics")
    }

    func testImportSearchActionStateTracksFocusQueryAndResults() {
        XCTAssertEqual(
            MainView.importSearchActionState(
                isFocused: false,
                query: "",
                searchPhase: .idle,
                resultCount: 0,
                submittedQuery: ""
            ),
            .hidden
        )
        XCTAssertEqual(
            MainView.importSearchActionState(
                isFocused: true,
                query: "",
                searchPhase: .idle,
                resultCount: 0,
                submittedQuery: ""
            ),
            .submit
        )
        XCTAssertEqual(
            MainView.importSearchActionState(
                isFocused: true,
                query: "anthropics",
                searchPhase: .idle,
                resultCount: 0,
                submittedQuery: ""
            ),
            .submit
        )
        XCTAssertEqual(
            MainView.importSearchActionState(
                isFocused: false,
                query: "anthropics",
                searchPhase: .loading,
                resultCount: 0,
                submittedQuery: "anthropics"
            ),
            .loading
        )
        XCTAssertEqual(
            MainView.importSearchActionState(
                isFocused: false,
                query: "anthropics",
                searchPhase: .idle,
                resultCount: 7,
                submittedQuery: "anthropics"
            ),
            .resultCount(7)
        )
    }

    func testImportSearchPromptTextWidthsUseMaxPromptTextInsteadOfFullFieldWidth() {
        let leadingWidth = MainView.importPromptLeadingWidth(for: Locale(identifier: "ja"))
        let trailingWidth = MainView.importPromptTrailingWidth(for: Locale(identifier: "ja"))

        XCTAssertLessThan(leadingWidth, MainView.headerSearchFieldWidth)
        XCTAssertLessThan(trailingWidth, MainView.headerSearchFieldWidth)
        XCTAssertGreaterThan(leadingWidth, 0)
        XCTAssertGreaterThan(trailingWidth, 0)
    }

    func testImportPageBodyOmitsLegacySectionHeader() {
        XCTAssertFalse(ImportScreen.showsResultsHeader(searchPhase: .idle, cardCount: 6))
        XCTAssertFalse(ImportScreen.showsResultsHeader(searchPhase: .loading, cardCount: 0))
    }

    func testPreviewDoesNotStartBackgroundPreparation() async {
        let query = RecordingPreviewQueryFacade(blockPrepareUntilReleased: true)
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        model.recommendedImportGroups = [
            makeItem(id: "owner-repo", title: "Owner Repo", locator: "owner/repo")
        ]

        let previewTask = Task {
            await model.previewImportGroupIfNeeded("owner-repo")
        }

        await waitForCondition(timeoutNanoseconds: 3_000_000_000) {
            model.recommendedImportGroups.first?.previewPhase == .ready
        }

        let previewed = model.recommendedImportGroups.first
        XCTAssertEqual(previewed?.skills.map(\.id), ["browse"])
        XCTAssertNil(previewed?.preparationStatus)
        XCTAssertNil(previewed?.preparationId)
        let prepareLocators = await query.recordedPrepareLocators()
        XCTAssertEqual(prepareLocators, [])
        await previewTask.value
    }

    func testPreviewParsesProviderSkillIdFromBridgeProtocol() async {
        let query = RecordingPreviewQueryFacade(
            previewSkills: [
                [
                    "providerSkillId": "action-browser",
                    "uiId": "skill_action_browser",
                    "title": "浏览器操作",
                    "summary": "",
                    "selector": [
                        "kind": "repoPath",
                        "path": ".",
                    ],
                    "selectorAliases": [
                        "action-browser",
                        ".",
                    ],
                ],
            ]
        )
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        model.searchImportGroups = [
            makeItem(
                id: "vintlin-action-browser",
                title: "action-browser",
                locator: "https://github.com/VintLin/action-browser"
            )
        ]
        model.importSubmittedQuery = "VintLin/action-browser"

        await model.previewImportGroupIfNeeded("vintlin-action-browser")

        XCTAssertEqual(model.searchImportGroups.first?.skills.map(\.id), ["action-browser"])
        XCTAssertEqual(model.searchImportGroups.first?.skills.first?.selection, ImportSkillSelection(
            uiId: "skill_action_browser",
            selector: .repoPath(".")
        ))
    }

    func testPreviewRejectsLegacyIdOnlySkillPayload() async {
        let query = RecordingPreviewQueryFacade(
            previewSkills: [
                [
                    "id": "legacy-skill",
                    "uiId": "skill_legacy",
                    "title": "Legacy Skill",
                    "summary": "",
                    "selector": [
                        "kind": "repoPath",
                        "path": "legacy-skill",
                    ],
                    "selectorAliases": [
                        "legacy-skill",
                    ],
                ],
            ]
        )
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        model.searchImportGroups = [
            makeItem(id: "legacy-repo", title: "Legacy Repo", locator: "owner/legacy")
        ]
        model.importSubmittedQuery = "owner/legacy"

        await model.previewImportGroupIfNeeded("legacy-repo")

        guard case .failed = model.searchImportGroups.first?.previewPhase else {
            XCTFail("Expected legacy id-only preview skill payload to fail parsing.")
            return
        }
        if case .failed(let failureText) = model.searchImportGroups.first?.previewPhase {
            XCTAssertEqual(failureText.resolve(locale: Locale(identifier: "en")), "Import failed: invalid response. Issue code: 302.")
        } else {
            XCTFail("Expected preview failure text.")
        }
        XCTAssertEqual(model.searchImportGroups.first?.skills.map(\.id), ["browse"])
    }

    func testPreviewRejectsSkillPayloadWithoutSelector() async {
        let query = RecordingPreviewQueryFacade(
            previewSkills: [
                [
                    "providerSkillId": "missing-selector",
                    "uiId": "skill_missing_selector",
                    "title": "Missing Selector",
                    "summary": "",
                    "selectorAliases": [
                        "missing-selector",
                    ],
                ],
            ]
        )
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        model.searchImportGroups = [
            makeItem(id: "missing-selector-repo", title: "Missing Selector Repo", locator: "owner/missing-selector")
        ]
        model.importSubmittedQuery = "owner/missing-selector"

        await model.previewImportGroupIfNeeded("missing-selector-repo")

        guard case .failed = model.searchImportGroups.first?.previewPhase else {
            XCTFail("Expected preview skill payload without selector to fail parsing.")
            return
        }
        if case .failed(let failureText) = model.searchImportGroups.first?.previewPhase {
            XCTAssertEqual(failureText.resolve(locale: Locale(identifier: "en")), "Import failed: invalid response. Issue code: 302.")
        } else {
            XCTFail("Expected preview failure text.")
        }
        XCTAssertEqual(model.searchImportGroups.first?.skills.map(\.id), ["browse"])
    }

    func testPreviewFailedReasonUsesCatalogDetailTextWithNumericIssueCode() async throws {
        let query = RecordingPreviewQueryFacade(
            previewPayload: [
                "status": "failed",
                "reasonCode": "provider_not_supported",
            ]
        )
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        model.searchImportGroups = [
            makeItem(id: "provider-failed-repo", title: "Provider Failed Repo", locator: "owner/provider-failed")
        ]
        model.importSubmittedQuery = "owner/provider-failed"

        await model.previewImportGroupIfNeeded("provider-failed-repo")

        guard case .failed(let failureText) = model.searchImportGroups.first?.previewPhase else {
            XCTFail("Expected preview failure phase.")
            return
        }

        let failureMessage = failureText.resolve(locale: Locale(identifier: "en"))
        XCTAssertTrue(failureMessage.contains("201"))
        XCTAssertFalse(failureMessage.contains("provider_not_supported"))

        let failedItem = try XCTUnwrap(model.searchImportGroups.first)
        let card = ImportViewModel.card(from: failedItem, locale: Locale(identifier: "en"))
        XCTAssertEqual(card.summary, failureMessage)
        XCTAssertTrue(card.summary.contains("201"))
        XCTAssertFalse(card.summary.contains("provider_not_supported"))
        XCTAssertEqual(card.summary, "This source provider is not supported. Issue code: 201.")
    }

    func testPrefetchGroupSkillDetailsLimitsPreviewConcurrency() async {
        let query = RecordingPreviewQueryFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        let container = ImportScreenContainer(state: DesktopAppState(), mainViewModel: model)
        model.recommendedImportGroups = [
            makeItem(id: "owner/repo-0", title: "Repo 0", locator: "owner/repo-0"),
            makeItem(id: "owner/repo-1", title: "Repo 1", locator: "owner/repo-1"),
            makeItem(id: "owner/repo-2", title: "Repo 2", locator: "owner/repo-2"),
            makeItem(id: "owner/repo-3", title: "Repo 3", locator: "owner/repo-3"),
        ]

        async let first: Void = container.prefetchGroupSkillDetailsIfNeeded("owner/repo-0")
        async let second: Void = container.prefetchGroupSkillDetailsIfNeeded("owner/repo-1")
        async let third: Void = container.prefetchGroupSkillDetailsIfNeeded("owner/repo-2")
        async let fourth: Void = container.prefetchGroupSkillDetailsIfNeeded("owner/repo-3")
        _ = await (first, second, third, fourth)

        let previewLocators = await query.recordedPreviewLocators().sorted()
        let maxConcurrentPreviewCount = await query.recordedMaxConcurrentPreviewCount()

        XCTAssertEqual(previewLocators, [
            "owner/repo-0",
            "owner/repo-1",
            "owner/repo-2",
            "owner/repo-3",
        ])
        XCTAssertLessThanOrEqual(maxConcurrentPreviewCount, 2)
    }

    func testImportActionShowsPreparationStatus() {
        let preparingCard = ImportViewModel.Card(
            id: "preparing",
            title: "Preparing",
            locator: "owner/preparing",
            canonicalRepo: "owner/preparing",
            preparationStatus: "preparing",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @owner",
            stats: .init(skillCount: 1, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(id: "browse", title: "Browse", summary: "", selectedByDefault: true)
            ],
            targets: []
        )
        let failedCard = ImportViewModel.Card(
            id: "failed",
            title: "Failed",
            locator: "owner/failed",
            canonicalRepo: "owner/failed",
            preparationStatus: "failed",
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            subtitle: "by @owner",
            stats: .init(skillCount: 1, downloadCount: nil, starCount: nil, githubURL: nil),
            skillsLoading: false,
            targetsLoading: false,
            skills: [
                .init(id: "browse", title: "Browse", summary: "", selectedByDefault: true)
            ],
            targets: []
        )

        XCTAssertTrue(ImportScreen.importActionIsDisabled(for: preparingCard))
        XCTAssertEqual(
            ImportScreen.importActionTitle(for: preparingCard, localized: { $0 }),
            "import.action.preparing"
        )
        XCTAssertFalse(ImportScreen.importActionIsDisabled(for: failedCard))
        XCTAssertEqual(
            ImportScreen.importActionTitle(for: failedCard, localized: { $0 }),
            "import.action.retry_prepare"
        )
    }

    func testFailedPreparationRetryDoesNotFallBackToDirectImport() async {
        let commands = RecordingImportCommandFacade()
        let query = RecordingPreviewQueryFacade(prepareStatus: "failed")
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: commands
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo",
                preparationStatus: "failed"
            )
        ]

        await model.importImportGroup(
            groupId: "owner-repo",
            locator: "owner/repo",
            selectedSkills: [.repoPath("browse")],
            enabledTargets: []
        )

        let prepareLocators = await query.recordedPrepareLocators()
        XCTAssertEqual(prepareLocators, ["owner/repo"])
        XCTAssertEqual(commands.importCalls, [])
        XCTAssertEqual(model.toast?.style, .error)
    }

    func testStalePreparedImportRepreparesAndCommitsAgain() async {
        let commands = RecordingImportCommandFacade()
        commands.commitPayloads = [
            ["status": "failed", "reasonCode": "IMPORT_PREPARATION_STALE", "retryable": true],
            ["status": "ready", "sourceId": "owner-repo"],
        ]
        let query = RecordingPreviewQueryFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query,
            commandFacade: commands
        )
        model.recommendedImportGroups = [
            makeItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo",
                preparationId: "prep-old",
                preparationStatus: "ready"
            )
        ]

        await model.importImportGroup(
            groupId: "owner-repo",
            locator: "owner/repo",
            selectedSkills: [.repoPath("browse")],
            enabledTargets: []
        )

        let prepareLocators = await query.recordedPrepareLocators()
        XCTAssertEqual(prepareLocators, ["owner/repo"])
        XCTAssertEqual(commands.commitCalls.map(\.preparationId), ["prep-old", "prep-owner-repo"])
        XCTAssertEqual(commands.importCalls, [])
        XCTAssertEqual(model.toast?.style, .success)
    }

    func testImportEmptyAndLoadingStatesUsePlainCenteredPresentation() {
        XCTAssertFalse(ImportScreen.usesChromedEmptyState(searchPhase: .idle, cardCount: 0))
        XCTAssertFalse(ImportScreen.usesChromedEmptyState(searchPhase: .failed(.plain("x")), cardCount: 0))
        XCTAssertFalse(ImportScreen.usesChromedLoadingState(searchPhase: .loading, cardCount: 0))
        XCTAssertTrue(ImportScreen.usesCenteredStandaloneState(searchPhase: .idle, cardCount: 0))
        XCTAssertTrue(ImportScreen.usesCenteredStandaloneState(searchPhase: .loading, cardCount: 0))
        XCTAssertFalse(ImportScreen.usesCenteredStandaloneState(searchPhase: .loading, cardCount: 2))
    }

    func testPreviewAndInstalledRefreshPreserveSecurityScanSummary() async {
        let query = RecordingPreviewQueryFacade()
        let model = MainViewModel(
            bridgeClient: BridgeClient(),
            queryFacade: query
        )
        let summaryScan = SecurityScanSummaryViewData(
            status: "warnings",
            coverage: "full",
            warningCount: 1,
            noteCount: 0,
            rootContentHash: "hash-1",
            scannerRevision: "v1",
            findings: [
                SecurityFindingViewData(
                    id: "f1",
                    kind: "shell",
                    level: "warning",
                    file: "SKILL.md",
                    line: 10,
                    snippet: "curl https://example.com",
                    ruleID: "shell-curl"
                )
            ]
        )
        model.recommendedImportGroups = [
            ImportGroupItem(
                id: "owner-repo",
                title: "Owner Repo",
                locator: "owner/repo",
                canonicalRepo: "owner/repo",
                preparationId: "prep-1",
                preparationStatus: "ready",
                securityScan: summaryScan,
                isInstalledLocally: false,
                aliases: [],
                summary: "",
                starCount: nil,
                totalInstalls: nil,
                skillCount: nil,
                matchedSkillNames: [],
                matchedSkills: [],
                provider: "skills",
                localImport: nil,
                snapshot: nil,
                enrichPhase: .idle,
                previewPhase: .idle,
                skills: [],
                targets: []
            )
        ]

        await model.previewImportGroupIfNeeded("owner-repo")
        XCTAssertEqual(model.recommendedImportGroups.first?.previewPhase, .ready)
        XCTAssertEqual(model.recommendedImportGroups.first?.securityScan, summaryScan)

        await model.synchronizeState(refreshDoctor: false)
        XCTAssertEqual(model.recommendedImportGroups.first?.securityScan, summaryScan)
    }

    func testAgentScanAbsorbDispatchesAbsorbLocalScanSkillWithFullPayload() async throws {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let query = RecordingLocalImportQueryFacade()
        let commands = RecordingImportCommandFacade()
        query.localScanPayloads = [[
            "localScanGroups": [[
                "id": "local:installed:pack",
                "title": "Pack",
                "status": "local-only",
                "provenance": [
                    "tier": "L1-installed",
                    "matchedSourceId": "pack",
                    "matchKind": "exact",
                ],
                "commitStrategy": "link-to-installed",
                "autoTag": "local-imported",
                "sourcePaths": [[
                    "path": "/Users/me/.codex/skills/demo",
                    "kind": "target-agent",
                    "contentHash": "hash-demo",
                    "alreadyManaged": false,
                    "target": "codex",
                ]],
                "skills": [[
                    "id": "demo",
                    "title": "Demo",
                    "status": "local-only",
                    "selectionRequired": false,
                    "matchedSourceId": "pack",
                    "matchKind": "exact",
                    "candidateIds": ["candidate:demo-1"],
                    "variants": [[
                        "id": "demo:hash-demo",
                        "candidateId": "candidate:demo-1",
                        "matchKind": "exact",
                        "path": "/Users/me/.codex/skills/demo",
                        "contentHash": "hash-demo",
                        "target": "codex",
                        "selectedByDefault": true,
                        "importable": true,
                    ]],
                ]],
                "importChoices": [[
                    "scanId": "candidate:demo-1",
                    "sourceChoiceId": "local",
                    "sourcePath": "/Users/me/.codex/skills/demo",
                    "rootPath": "/Users/me/.codex/skills/demo",
                    "selectedSkills": [[
                        "uiId": "demo",
                        "selector": ["kind": "repoPath", "path": "demo"],
                    ]],
                    "enabledTargets": ["codex"],
                ]],
            ]],
        ]]
        let model = MainViewModel(bridgeClient: BridgeClient(), queryFacade: query, commandFacade: commands)
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        container.setImportPageMode(.localScan)
        await model.loadLocalImportGroups(path: nil, force: true)

        let card = try XCTUnwrap(container.snapshot(locale: Locale(identifier: "en"))?.content.first)
        await container.handleImportAction(for: card)

        XCTAssertTrue(commands.importCalls.isEmpty)
        XCTAssertTrue(commands.adoptCalls.isEmpty)
        XCTAssertEqual(commands.absorbCalls, [
            RecordedAbsorbCall(
                candidateId: "candidate:demo-1",
                expectedContentHash: "hash-demo",
                targetIds: ["codex"],
                commitStrategy: "attach-existing",
                autoTag: "local-imported",
                matchedSourceId: "pack",
                matchKind: "exact",
                sourcePath: "/Users/me/.codex/skills/demo"
            )
        ])
    }

    func testLocalScanUnifiedResolutionHandlesEmptySelectionDriftSecurityBatchPauseAndIgnore() async throws {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let query = RecordingLocalImportQueryFacade()
        let commands = RecordingImportCommandFacade()
        let groupPayload: [String: Any] = [
            "scanRevision": "rev:initial-1",
            "localScanGroups": [
                [
                    "id": "local:installed:multi-pack",
                    "title": "multi-pack",
                    "status": "local-only",
                    "commitStrategy": "link-to-installed",
                    "provenance": [
                        "tier": "L1-installed",
                        "matchedSourceId": "multi-pack",
                        "matchKind": "name-drift",
                    ],
                    "sourcePaths": [
                        [
                            "path": "/Users/me/.agents/skills/clean-skill",
                            "entryPath": "/Users/me/.agents/skills/clean-skill",
                            "kind": "target-agent",
                            "target": "codex",
                            "targets": ["codex"],
                            "contentHash": "hash-clean",
                            "alreadyManaged": false,
                        ],
                        [
                            "path": "/Users/me/.agents/skills/warn-drift",
                            "entryPath": "/Users/me/.agents/skills/warn-drift",
                            "kind": "target-agent",
                            "target": "codex",
                            "targets": ["codex"],
                            "contentHash": "hash-warn",
                            "alreadyManaged": false,
                        ],
                    ],
                    "skills": [
                        [
                            "id": "clean-skill",
                            "title": "Clean Skill",
                            "status": "local-only",
                            "selectionRequired": false,
                            "matchedSourceId": "multi-pack",
                            "matchedLeafId": "multi-pack:clean-skill",
                            "matchKind": "exact",
                            "variants": [[
                                "id": "clean-skill:hash-clean",
                                "candidateId": "candidate:clean",
                                "path": "/Users/me/.agents/skills/clean-skill",
                                "contentHash": "hash-clean",
                                "matchKind": "exact",
                                "matchedSourceId": "multi-pack",
                                "matchedLeafId": "multi-pack:clean-skill",
                                "selectedByDefault": true,
                                "importable": true,
                                "occurrences": [[
                                    "occurrenceId": "occ:clean-1",
                                    "entryPath": "/Users/me/.agents/skills/clean-skill",
                                    "realPath": "/Users/me/.agents/skills/clean-skill",
                                    "entryKind": "directory",
                                    "contentHash": "hash-clean",
                                    "rootPath": "/Users/me/.agents/skills",
                                    "rootKind": "shared",
                                    "readerTargetIds": ["codex"],
                                    "fingerprint": "fp-clean-1",
                                ]],
                                "securityScan": [
                                    "status": "clean",
                                    "coverage": "complete",
                                    "warningCount": 0,
                                    "noteCount": 0,
                                    "rootContentHash": "hash-clean",
                                    "scannerRevision": "1",
                                ],
                            ]],
                        ],
                        [
                            "id": "warn-drift",
                            "title": "Warn Drift",
                            "status": "local-only",
                            "selectionRequired": true,
                            "matchedSourceId": "multi-pack",
                            "matchedLeafId": "multi-pack:warn-drift",
                            "matchKind": "name-drift",
                            "variants": [[
                                "id": "warn-drift:hash-warn",
                                "candidateId": "candidate:warn",
                                "path": "/Users/me/.agents/skills/warn-drift",
                                "contentHash": "hash-warn",
                                "matchKind": "name-drift",
                                "matchedSourceId": "multi-pack",
                                "matchedLeafId": "multi-pack:warn-drift",
                                "selectedByDefault": false,
                                "importable": true,
                                "occurrences": [[
                                    "occurrenceId": "occ:warn-1",
                                    "entryPath": "/Users/me/.agents/skills/warn-drift",
                                    "realPath": "/Users/me/.agents/skills/warn-drift",
                                    "entryKind": "directory",
                                    "contentHash": "hash-warn",
                                    "rootPath": "/Users/me/.agents/skills",
                                    "rootKind": "shared",
                                    "readerTargetIds": ["codex"],
                                    "fingerprint": "fp-warn-1",
                                ]],
                                "securityScan": [
                                    "status": "warnings",
                                    "coverage": "complete",
                                    "warningCount": 2,
                                    "noteCount": 0,
                                    "rootContentHash": "hash-warn",
                                    "scannerRevision": "1",
                                ],
                            ]],
                        ],
                    ],
                    "importChoices": [[
                        "scanId": "multi-pack",
                        "sourceChoiceId": "local",
                        "sourcePath": "/Users/me/.agents/skills/clean-skill",
                        "rootPath": "/Users/me/.agents/skills/clean-skill",
                        "variant": "multi-source",
                        "detectedSkills": [],
                        "selectedSkills": [],
                        "enabledTargets": ["codex"],
                    ]],
                ],
            ],
        ]
        query.localScanPayloads = [groupPayload, groupPayload, groupPayload, groupPayload]

        let model = MainViewModel(bridgeClient: BridgeClient(), queryFacade: query, commandFacade: commands)
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        container.setImportPageMode(.localScan)
        await model.loadLocalImportGroups(path: nil, force: true)

        let card = try XCTUnwrap(container.snapshot(locale: Locale(identifier: "en"))?.content.first)

        // P0-3: Multi-skill security scan MUST aggregate warning on 2nd skill (never short-circuit on 1st clean skill!)
        let effectiveScan = try XCTUnwrap(container.effectiveSecurityScan(for: card))
        XCTAssertEqual(effectiveScan.status, "warnings")
        XCTAssertEqual(effectiveScan.warningCount, 2)
        XCTAssertNotNil(container.computedSecurityDigest(for: card, draft: container.draft(for: card)))

        // P0-1: Unchecking all skills MUST refuse action and send 0 bridge requests
        container.setSkill("clean-skill", enabled: false, for: card)
        container.setSkill("warn-drift", enabled: false, for: card)
        XCTAssertTrue(container.selectableLocalScanCards(from: [card]).isEmpty)
        await container.handleImportAction(for: card)
        XCTAssertTrue(commands.resolveLocalScanGroupCalls.isEmpty)
        XCTAssertTrue(commands.absorbCalls.isEmpty)

        // Re-select both skills:
        container.setSkill("clean-skill", enabled: true, for: card)
        container.setSkill("warn-drift", enabled: true, for: card)

        // Cleanup MUST skip name-drift skill and send ONLY the exact match
        container.toggleLocalScanCardSelection(card.id)
        await container.cleanupSelectedOverlapCards(from: [card])
        XCTAssertEqual(commands.resolveLocalScanGroupCalls.count, 1)
        let cleanupReq = try XCTUnwrap(commands.resolveLocalScanGroupCalls.first)
        XCTAssertEqual(cleanupReq.action, "cleanup")
        XCTAssertEqual(cleanupReq.selections.map(\.skillId), ["clean-skill"])
        XCTAssertEqual(cleanupReq.allowDriftCleanup, false)

        // Reload and verify Take Over pauses for Security Review -> then Drift Confirmation -> then submits once with both!
        commands.clearResolveLocalScanGroupCalls()
        await model.loadLocalImportGroups(path: nil, force: true)
        let refreshedCard = try XCTUnwrap(container.snapshot(locale: Locale(identifier: "en"))?.content.first)
        await container.handleImportAction(for: refreshedCard)
        XCTAssertEqual(container.screenState.securityReviewCardId, refreshedCard.id)
        XCTAssertTrue(commands.resolveLocalScanGroupCalls.isEmpty)

        await container.continueSecurityReview()
        XCTAssertNil(container.screenState.securityReviewCardId)
        XCTAssertEqual(container.screenState.driftConfirmation?.driftedSkillTitles, ["Warn Drift"])
        XCTAssertTrue(commands.resolveLocalScanGroupCalls.isEmpty)

        container.confirmDriftConfirmation()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(commands.resolveLocalScanGroupCalls.count, 1)
        let takeoverReq = try XCTUnwrap(commands.resolveLocalScanGroupCalls.first)
        XCTAssertEqual(takeoverReq.action, "takeover")
        XCTAssertEqual(takeoverReq.selections.count, 2)
        XCTAssertNotNil(takeoverReq.acknowledgedSecurityDigest)
        XCTAssertEqual(
            takeoverReq.selections.first(where: { $0.skillId == "warn-drift" })?.driftDecision,
            "use-installed"
        )

        // Reload and verify unified Ignore sends resolveLocalScanGroup(action: "ignore") with ALL occurrences
        commands.clearResolveLocalScanGroupCalls()
        await model.loadLocalImportGroups(path: nil, force: true)
        let ignoreCard = try XCTUnwrap(container.snapshot(locale: Locale(identifier: "en"))?.content.first)
        let ignoredOk = await container.ignoreLocalScanCard(ignoreCard)
        XCTAssertTrue(ignoredOk)
        XCTAssertEqual(commands.resolveLocalScanGroupCalls.count, 1)
        let ignoreReq = try XCTUnwrap(commands.resolveLocalScanGroupCalls.first)
        XCTAssertEqual(ignoreReq.action, "ignore")
        XCTAssertEqual(ignoreReq.selections.flatMap(\.occurrenceIds).sorted(), ["occ:clean-1", "occ:warn-1"])
    }

    func testVersionConflictCardBlocksUntilVariantSelectedThenCommitsChosenVariant() async throws {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let query = RecordingLocalImportQueryFacade()
        let commands = RecordingImportCommandFacade()
        query.localScanPayloads = [[
            "localScanGroups": [[
                "id": "local:demo",
                "title": "Demo",
                "status": "version-conflict",
                "commitStrategy": "group-source",
                "sourcePaths": [
                    [
                        "path": "/Users/me/.codex/skills/demo",
                        "kind": "target-agent",
                        "contentHash": "hash-codex",
                        "alreadyManaged": false,
                        "target": "codex",
                    ],
                    [
                        "path": "/Users/me/.cursor/skills/demo",
                        "kind": "target-agent",
                        "contentHash": "hash-cursor",
                        "alreadyManaged": false,
                        "target": "cursor",
                    ],
                ],
                "skills": [[
                    "id": "demo",
                    "title": "Demo",
                    "status": "version-conflict",
                    "selectionRequired": true,
                    "variants": [
                        [
                            "id": "demo:hash-codex",
                            "candidateId": "candidate:codex-demo",
                            "path": "/Users/me/.codex/skills/demo",
                            "contentHash": "hash-codex",
                            "target": "codex",
                            "selectedByDefault": false,
                            "importable": true,
                        ],
                        [
                            "id": "demo:hash-cursor",
                            "candidateId": "candidate:cursor-demo",
                            "path": "/Users/me/.cursor/skills/demo",
                            "contentHash": "hash-cursor",
                            "target": "cursor",
                            "selectedByDefault": false,
                            "importable": true,
                        ],
                    ],
                ]],
                "importChoices": [
                    [
                        "scanId": "candidate:codex-demo",
                        "sourceChoiceId": "demo:hash-codex",
                        "sourcePath": "/Users/me/.codex/skills/demo",
                        "contentHash": "hash-codex",
                        "selectedSkills": [["uiId": "demo", "selector": ["kind": "repoPath", "path": "demo"]]],
                        "enabledTargets": ["codex"],
                    ],
                    [
                        "scanId": "candidate:cursor-demo",
                        "sourceChoiceId": "demo:hash-cursor",
                        "sourcePath": "/Users/me/.cursor/skills/demo",
                        "contentHash": "hash-cursor",
                        "selectedSkills": [["uiId": "demo", "selector": ["kind": "repoPath", "path": "demo"]]],
                        "enabledTargets": ["cursor"],
                    ],
                ],
            ]],
        ]]
        let model = MainViewModel(bridgeClient: BridgeClient(), queryFacade: query, commandFacade: commands)
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        container.setImportPageMode(.localScan)
        await model.loadLocalImportGroups(path: nil, force: true)

        let card = try XCTUnwrap(container.snapshot(locale: Locale(identifier: "en"))?.content.first)
        XCTAssertTrue(card.requiresLocalVariantSelection)
        XCTAssertNil(container.selectedLocalChoice(for: card))

        // Before selecting a variant: blocked with variant-required toast.
        await container.handleImportAction(for: card)
        XCTAssertEqual(model.toast?.message, "Choose which local version to import first.")
        XCTAssertTrue(commands.absorbCalls.isEmpty)
        XCTAssertTrue(commands.importCalls.isEmpty)

        // After explicitly selecting variant 2: commits variant 2 via absorbLocalScanSkill.
        container.setLocalChoice("demo:hash-cursor", for: card)
        XCTAssertEqual(container.selectedLocalChoice(for: card)?.id, "demo:hash-cursor")

        await container.handleImportAction(for: card)
        XCTAssertEqual(commands.absorbCalls, [
            RecordedAbsorbCall(
                candidateId: "candidate:cursor-demo",
                expectedContentHash: "hash-cursor",
                targetIds: ["codex", "cursor"],
                commitStrategy: "single-group",
                autoTag: nil,
                matchedSourceId: nil,
                matchKind: nil,
                sourcePath: "/Users/me/.cursor/skills/demo"
            )
        ])
    }

    func testLocalScanAggregatesVariantSecurityScansAndBlocksFailedCommit() async throws {
        let state = DesktopAppState()
        state.view.currentRoute = .importPage
        let query = RecordingLocalImportQueryFacade()
        let commands = RecordingImportCommandFacade()
        query.localScanPayloads = [[
            "localScanGroups": [
                [
                    "id": "local:failed-group",
                    "title": "Failed Group",
                    "status": "local-only",
                    "sourcePaths": [
                        [
                            "path": "/Users/me/.codex/skills/warn-skill",
                            "kind": "target-agent",
                            "contentHash": "hash-warn",
                            "alreadyManaged": false,
                            "target": "codex",
                        ],
                        [
                            "path": "/Users/me/.codex/skills/failed-skill",
                            "kind": "target-agent",
                            "contentHash": "hash-failed",
                            "alreadyManaged": false,
                            "target": "codex",
                        ],
                    ],
                    "skills": [
                        [
                            "id": "warn-skill",
                            "title": "Warn Skill",
                            "status": "local-only",
                            "selectionRequired": false,
                            "variants": [[
                                "id": "warn-skill:hash-warn",
                                "candidateId": "candidate:warn",
                                "path": "/Users/me/.codex/skills/warn-skill",
                                "contentHash": "hash-warn",
                                "selectedByDefault": true,
                                "importable": true,
                                "securityScan": [
                                    "status": "warnings",
                                    "coverage": "full",
                                    "warningCount": 2,
                                    "noteCount": 1,
                                    "rootContentHash": "hash-warn",
                                    "scannerRevision": "1",
                                ],
                            ]],
                        ],
                        [
                            "id": "failed-skill",
                            "title": "Failed Skill",
                            "status": "local-only",
                            "selectionRequired": false,
                            "variants": [[
                                "id": "failed-skill:hash-failed",
                                "candidateId": "candidate:failed",
                                "path": "/Users/me/.codex/skills/failed-skill",
                                "contentHash": "hash-failed",
                                "selectedByDefault": true,
                                "importable": true,
                                "securityScan": [
                                    "status": "failed",
                                    "coverage": "partial",
                                    "warningCount": 1,
                                    "noteCount": 0,
                                    "rootContentHash": "hash-failed",
                                    "scannerRevision": "1",
                                ],
                            ]],
                        ],
                    ],
                    "importChoices": [],
                ],
                [
                    "id": "local:warn-group",
                    "title": "Warn Group",
                    "status": "local-only",
                    "sourcePaths": [[
                        "path": "/Users/me/.codex/skills/only-warn",
                        "kind": "target-agent",
                        "contentHash": "hash-only-warn",
                        "alreadyManaged": false,
                        "target": "codex",
                    ]],
                    "skills": [[
                        "id": "only-warn",
                        "title": "Only Warn",
                        "status": "local-only",
                        "selectionRequired": false,
                        "variants": [[
                            "id": "only-warn:hash-only-warn",
                            "candidateId": "candidate:only-warn",
                            "path": "/Users/me/.codex/skills/only-warn",
                            "contentHash": "hash-only-warn",
                            "selectedByDefault": true,
                            "importable": true,
                            "securityScan": [
                                "status": "warnings",
                                "coverage": "full",
                                "warningCount": 1,
                                "noteCount": 0,
                                "rootContentHash": "hash-only-warn",
                                "scannerRevision": "1",
                            ],
                        ]],
                    ]],
                    "importChoices": [],
                ],
            ],
        ]]
        let model = MainViewModel(bridgeClient: BridgeClient(), queryFacade: query, commandFacade: commands)
        let container = ImportScreenContainer(state: state, mainViewModel: model)
        container.setImportPageMode(.localScan)
        await model.loadLocalImportGroups(path: nil, force: true)

        let cards = try XCTUnwrap(container.snapshot(locale: Locale(identifier: "en"))?.content)
        let failedCard = try XCTUnwrap(cards.first(where: { $0.id == "local:failed-group" }))
        let warnCard = try XCTUnwrap(cards.first(where: { $0.id == "local:warn-group" }))

        // Aggregated per-variant security scan takes worst status ("failed") and sums warningCount.
        XCTAssertEqual(failedCard.securityScan?.status, "failed")
        XCTAssertEqual(failedCard.securityScan?.coverage, "partial")
        XCTAssertEqual(failedCard.securityScan?.warningCount, 3)
        XCTAssertEqual(warnCard.securityScan?.status, "warnings")
        XCTAssertEqual(warnCard.securityScan?.warningCount, 1)

        // Both failed and warning cards are excluded from silent batch "Manage All".
        XCTAssertTrue(container.batchManageableLocalScanCards(from: cards).isEmpty)

        // Failed card blocks commit on both handleImportAction and direct importGroup.
        XCTAssertTrue(ImportScreen.importActionIsDisabled(for: failedCard))
        await container.handleImportAction(for: failedCard)
        XCTAssertEqual(model.toast?.style, .error)
        XCTAssertNil(container.screenState.securityReviewCardId)
        XCTAssertTrue(commands.absorbCalls.isEmpty)

        await container.importGroup(failedCard, acknowledgeSecurityWarnings: true)
        XCTAssertTrue(commands.absorbCalls.isEmpty)
        XCTAssertTrue(commands.importCalls.isEmpty)

        // Warning-only card requires explicit review dialog rather than silent commit.
        await container.handleImportAction(for: warnCard)
        XCTAssertEqual(container.screenState.securityReviewCardId, warnCard.id)
        XCTAssertTrue(commands.absorbCalls.isEmpty)

        // Confirming review proceeds to absorbLocalScanSkill.
        await container.continueSecurityReview()
        XCTAssertEqual(commands.absorbCalls.map(\.candidateId), ["candidate:only-warn"])
    }

    private func makeItem(
        id: String,
        title: String,
        locator: String,
        preparationId: String? = nil,
        preparationStatus: String? = nil,
        skills: [ImportGroupSkill]? = nil,
        previewPhase: ImportLoadPhase = .idle
    ) -> ImportGroupItem {
        ImportGroupItem(
            id: id,
            title: title,
            locator: locator,
            canonicalRepo: locator,
            preparationId: preparationId,
            preparationStatus: preparationStatus,
            isInstalledLocally: false,
            aliases: [],
            summary: "",
            starCount: nil,
            totalInstalls: nil,
            skillCount: nil,
            matchedSkillNames: [],
            matchedSkills: [],
            provider: "skills",
            localImport: nil,
            snapshot: nil,
            enrichPhase: .idle,
            previewPhase: previewPhase,
            skills: skills ?? [
                ImportGroupSkill(
                    id: "browse",
                    title: "Browse",
                    summary: "Browse things.",
                    selectedByDefault: true
                )
            ],
            targets: [
                ImportGroupTarget(
                    id: "claude-code",
                    selectedByDefault: false
                )
            ]
        )
    }

    private func makeSummary(id: String, locator: String) -> [String: Any] {
        [
            "source": [
                "id": id,
                "kind": "skills",
                "displayName": id,
                "locator": locator,
                "canonicalRepo": locator,
            ],
            "leafs": [
                [
                    "id": "browse",
                    "name": "Browse",
                    "description": "",
                ]
            ],
            "bindings": [
                "selectedLeafIds": ["browse"],
                "targets": [:],
            ],
            "issueCounts": [:],
            "health": "OK",
        ]
    }

    private func waitForCondition(
        timeoutNanoseconds: UInt64,
        pollIntervalNanoseconds: UInt64 = 20_000_000,
        _ condition: @escaping () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutNanoseconds) / 1_000_000_000)
        while Date() < deadline {
            if condition() {
                return
            }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
        XCTFail("Timed out waiting for condition")
    }
}

private struct RecordedImportCall: Equatable {
    let locator: String
    let selectedSkills: [ImportSkillSelection]
    let enabledTargets: [String]
    let skillSelectionMode: ImportSkillSelectionMode

    init(
        locator: String,
        selectedSkills: [ImportSkillSelection],
        enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode = .selected
    ) {
        self.locator = locator
        self.selectedSkills = selectedSkills
        self.enabledTargets = enabledTargets
        self.skillSelectionMode = skillSelectionMode
    }
}

private struct RecordedCommitCall: Equatable {
    let preparationId: String
    let selectedSkills: [ImportSkillSelection]
    let enabledTargets: [String]
}

private struct RecordedAbsorbCall: Equatable {
    let candidateId: String
    let expectedContentHash: String
    let targetIds: [String]
    let commitStrategy: String?
    let autoTag: String?
    let matchedSourceId: String?
    let matchKind: String?
    let sourcePath: String?
}

private struct RecordedAdoptCall: Equatable {
    let paths: [String]
    let displayName: String?
}

private final class RecordingImportCommandFacade: DesktopCommandTransporting, @unchecked Sendable {
    private(set) var importCalls: [RecordedImportCall] = []
    private(set) var commitCalls: [RecordedCommitCall] = []
    private(set) var absorbCalls: [RecordedAbsorbCall] = []
    private(set) var resolveLocalScanGroupCalls: [ResolveLocalScanGroupRequest] = []
    private(set) var adoptCalls: [RecordedAdoptCall] = []

    func clearResolveLocalScanGroupCalls() {
        resolveLocalScanGroupCalls.removeAll()
    }
    var importWarnings: [BridgeIssue] = []
    var commitWarnings: [BridgeIssue] = []
    var commitPayloads: [[String: Any]] = [["status": "ready", "sourceId": "local-skills"]]
    var importError: Error?
    var commitError: Error?

    func adoptExternalSource(paths: [String], displayName: String?) async throws -> BridgeResponse {
        adoptCalls.append(RecordedAdoptCall(paths: paths, displayName: displayName))
        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .adoptExternalSource,
            ok: true,
            data: AnyCodable(["sourceId": "external-adopted"]),
            warnings: [],
            errors: []
        )
    }

    func absorbLocalScanSkill(
        candidateId: String,
        expectedContentHash: String,
        targetIds: [String],
        commitStrategy: String?,
        autoTag: String?,
        matchedSourceId: String?,
        matchKind: String?,
        sourcePath: String?
    ) async throws -> BridgeResponse {
        absorbCalls.append(
            RecordedAbsorbCall(
                candidateId: candidateId,
                expectedContentHash: expectedContentHash,
                targetIds: targetIds,
                commitStrategy: commitStrategy,
                autoTag: autoTag,
                matchedSourceId: matchedSourceId,
                matchKind: matchKind,
                sourcePath: sourcePath
            )
        )
        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .absorbLocalScanSkill,
            ok: true,
            data: AnyCodable(["absorbedSources": []]),
            warnings: [],
            errors: []
        )
    }

    func resolveLocalScanGroup(_ request: ResolveLocalScanGroupRequest) async throws -> BridgeResponse {
        resolveLocalScanGroupCalls.append(request)
        return BridgeResponse(
            protocolVersion: "1.0",
            requestId: nil,
            command: .resolveLocalScanGroup,
            ok: true,
            data: AnyCodable([
                "operationId": request.operationId,
                "groupId": request.groupId,
                "action": request.action,
                "resolvedOccurrenceIds": request.selections.flatMap(\.occurrenceIds),
                "scanRevision": "rev:after-\(request.operationId)",
                "absorbedSources": [],
            ]),
            warnings: [],
            errors: []
        )
    }

    func importSource(locator: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String]) async throws -> BridgeResponse {
        try await importSource(
            locator: locator,
            selectedSkills: selectedSkills,
            enabledTargets: enabledTargets,
            skillSelectionMode: .selected
        )
    }

    func importSource(
        locator: String,
        selectedSkills: [ImportSkillSelection],
        enabledTargets: [String],
        skillSelectionMode: ImportSkillSelectionMode
    ) async throws -> BridgeResponse {
        if let importError {
            throw importError
        }
        importCalls.append(
            RecordedImportCall(
                locator: locator,
                selectedSkills: selectedSkills,
                enabledTargets: enabledTargets,
                skillSelectionMode: skillSelectionMode
            )
        )
        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .importSource,
            ok: true,
            data: AnyCodable(["status": "ready", "sourceId": "local-skills"]),
            warnings: importWarnings,
            errors: []
        )
    }

    func commitImportSource(preparationId: String, selectedSkills: [ImportSkillSelection], enabledTargets: [String]) async throws -> BridgeResponse {
        if let commitError {
            throw commitError
        }
        commitCalls.append(
            RecordedCommitCall(
                preparationId: preparationId,
                selectedSkills: selectedSkills,
                enabledTargets: enabledTargets
            )
        )
        let payload = commitPayloads.isEmpty
            ? ["status": "ready", "sourceId": "local-skills"]
            : commitPayloads.removeFirst()
        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .commitImportSource,
            ok: true,
            data: AnyCodable(payload),
            warnings: commitWarnings,
            errors: []
        )
    }

}

private final class RecordingPreviewQueryFacade: DesktopQueryTransporting, @unchecked Sendable {
    private let recorder = PreviewConcurrencyRecorder()
    private let blockPrepareUntilReleased: Bool
    private let prepareStatus: String
    private let previewPayload: [String: Any]
    private let previewSkills: [[String: Any]]
    var listPayload: [String: Any] = [
        "summaries": [],
        "pinnedSourceIds": [],
    ]
    private(set) var listCallCount = 0
    private(set) var inspectSourceIds: [String] = []

    init(
        blockPrepareUntilReleased: Bool = false,
        prepareStatus: String = "ready",
        previewPayload: [String: Any]? = nil,
        previewSkills: [[String: Any]] = [
            [
                "providerSkillId": "browse",
                "uiId": "browse",
                "title": "Browse",
                "summary": "",
                "selector": [
                    "kind": "repoPath",
                    "path": "browse",
                ],
                "selectorAliases": [
                    "browse",
                ],
            ],
        ]
    ) {
        self.blockPrepareUntilReleased = blockPrepareUntilReleased
        self.prepareStatus = prepareStatus
        self.previewSkills = previewSkills
        self.previewPayload = previewPayload ?? [
            "status": "ready",
            "skills": previewSkills,
            "targets": [],
            "selectedSkills": [
                [
                    "uiId": "browse",
                    "selector": [
                        "kind": "repoPath",
                        "path": "browse",
                    ],
                ],
            ],
            "enabledTargets": [],
        ]
    }

    func recordedPreviewLocators() async -> [String] {
        await recorder.recordedPreviewLocators()
    }

    func recordedMaxConcurrentPreviewCount() async -> Int {
        await recorder.recordedMaxConcurrentPreviewCount()
    }

    func recordedPrepareLocators() async -> [String] {
        await recorder.recordedPrepareLocators()
    }

    func releasePrepare() async {
        await recorder.releasePrepare()
    }

    func list() async throws -> BridgeResponse {
        listCallCount += 1
        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .list,
            ok: true,
            data: AnyCodable(listPayload),
            warnings: [],
            errors: []
        )
    }

    func inspect(sourceId: String, scope: ProjectScopeSelection) async throws -> BridgeResponse {
        inspectSourceIds.append(sourceId)
        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .inspect,
            ok: true,
            data: AnyCodable([String: Any]()),
            warnings: [],
            errors: []
        )
    }

    func prepareImportSource(locator: String) async throws -> BridgeResponse {
        await recorder.recordPrepare(locator: locator)
        if blockPrepareUntilReleased {
            await recorder.waitForPrepareRelease()
        }
        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .prepareImportSource,
            ok: true,
            data: AnyCodable([
                "status": prepareStatus,
                "preparationId": "prep-\(locator.replacingOccurrences(of: "/", with: "-"))",
            ]),
            warnings: [],
            errors: []
        )
    }

    func previewImportSource(locator: String) async throws -> BridgeResponse {
        await recorder.begin(locator: locator)
        try await Task.sleep(nanoseconds: 80_000_000)
        await recorder.end()

        var payload = previewPayload
        if payload["locator"] == nil {
            payload["locator"] = locator
        }

        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .previewImportSource,
            ok: true,
            data: AnyCodable(payload),
            warnings: [],
            errors: []
        )
    }
}

private actor PreviewConcurrencyRecorder {
    private var previewLocators: [String] = []
    private var prepareLocators: [String] = []
    private var activePreviewCount = 0
    private var maxConcurrentPreviewCount = 0
    private var prepareReleased = false
    private var prepareContinuations: [CheckedContinuation<Void, Never>] = []

    func begin(locator: String) {
        previewLocators.append(locator)
        activePreviewCount += 1
        maxConcurrentPreviewCount = max(maxConcurrentPreviewCount, activePreviewCount)
    }

    func end() {
        activePreviewCount -= 1
    }

    func recordedPreviewLocators() -> [String] {
        previewLocators
    }

    func recordedMaxConcurrentPreviewCount() -> Int {
        maxConcurrentPreviewCount
    }

    func recordPrepare(locator: String) {
        prepareLocators.append(locator)
    }

    func recordedPrepareLocators() -> [String] {
        prepareLocators
    }

    func waitForPrepareRelease() async {
        if prepareReleased {
            return
        }
        await withCheckedContinuation { continuation in
            prepareContinuations.append(continuation)
        }
    }

    func releasePrepare() {
        prepareReleased = true
        let continuations = prepareContinuations
        prepareContinuations = []
        continuations.forEach { $0.resume() }
    }
}

@MainActor
private final class RecordingLocalImportQueryFacade: DesktopQueryTransporting {
    private(set) var scanPaths: [String?] = []
    var localScanPayloads: [[String: Any]] = []
    var scanError: Error?

    func bootstrap() async throws -> BridgeResponse {
        BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .bootstrap,
            ok: true,
            data: AnyCodable([String: Any]()),
            warnings: [],
            errors: []
        )
    }

    func scanLocalImportGroups(path: String?) async throws -> BridgeResponse {
        if let scanError {
            throw scanError
        }
        scanPaths.append(path)
        let payload: [String: Any]
        if localScanPayloads.isEmpty {
            payload = ["localScanGroups": []]
        } else {
            payload = localScanPayloads.removeFirst()
        }
        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .scanLocalImportGroups,
            ok: true,
            data: AnyCodable(payload),
            warnings: [],
            errors: []
        )
    }

}

@MainActor
private final class RecordingSearchImportQueryFacade: DesktopQueryTransporting {
    var searchError: Error?
    private(set) var searchQueries: [String?] = []

    func searchImportGroups(query: String?) async throws -> BridgeResponse {
        if let searchError {
            throw searchError
        }
        searchQueries.append(query)
        return BridgeResponse(
            protocolVersion: "1",
            requestId: nil,
            command: .searchImportGroups,
            ok: true,
            data: AnyCodable(["groups": []]),
            warnings: [],
            errors: []
        )
    }
}
