import XCTest

@testable import SkillFlowDesktop

final class SettingsViewModelTests: XCTestCase {
    private let suiteName = "SettingsViewModelTests"

    override func setUp() {
        super.setUp()
        UserDefaults(suiteName: suiteName)!.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        UserDefaults(suiteName: suiteName)!.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    @MainActor
    func testLoadsStoredValuesAndNormalizesSelections() {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(true, forKey: SettingsViewModel.autoLaunchKey)
        defaults.set("warn", forKey: SettingsViewModel.logLevelKey)
        defaults.set(true, forKey: SettingsViewModel.externalHelperKey)
        defaults.set(DesktopLanguage.ja.rawValue, forKey: DesktopLanguage.storageKey)
        defaults.set(DesktopThemeMode.dark.rawValue, forKey: SettingsViewModel.themeModeKey)
        defaults.set(DesktopAccentColor.green.rawValue, forKey: SettingsViewModel.themeAccentKey)
        defaults.set(DesktopCardDensity.compact.rawValue, forKey: SettingsViewModel.homeCardDensityKey)
        defaults.set(DesktopCardDensity.comfortable.rawValue, forKey: SettingsViewModel.menuCardDensityKey)
        defaults.set(
            try! JSONEncoder().encode([
                AgentDisplayPreference(targetId: "codex", isVisible: false, sortOrder: 0),
                AgentDisplayPreference(targetId: "unknown", isVisible: true, sortOrder: 1),
            ]),
            forKey: SettingsViewModel.agentDisplayPreferencesKey
        )

        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        XCTAssertTrue(viewModel.autoLaunch)
        XCTAssertEqual(viewModel.logLevel, "warn")
        XCTAssertTrue(viewModel.experimentalExternalHelper)
        XCTAssertEqual(viewModel.desktopLanguageRawValue, DesktopLanguage.ja.rawValue)
        XCTAssertEqual(viewModel.themeModeRawValue, DesktopThemeMode.dark.rawValue)
        XCTAssertEqual(viewModel.themeAccentRawValue, DesktopAccentColor.green.rawValue)
        XCTAssertEqual(viewModel.homeCardDensityRawValue, DesktopCardDensity.compact.rawValue)
        XCTAssertEqual(viewModel.menuCardDensityRawValue, DesktopCardDensity.comfortable.rawValue)
        XCTAssertEqual(viewModel.currentLanguage, DesktopLanguage.ja)
        XCTAssertEqual(viewModel.currentAccent, DesktopAccentColor.green)
        XCTAssertEqual(viewModel.currentHomeCardDensity, .compact)
        XCTAssertEqual(viewModel.currentMenuCardDensity, .comfortable)
        XCTAssertEqual(viewModel.detectedAgentRows(detectedTargetIds: ["codex", "claude-code", "zcode"]).map(\.targetId), ["codex", "claude-code", "zcode"])
        XCTAssertEqual(viewModel.detectedAgentRows(detectedTargetIds: ["codex"]).first?.mountPath, AgentDisplayCatalog.mountPath(for: "codex"))
        XCTAssertEqual(state.settings.agentDisplayPreferences.first?.targetId, "codex")
        XCTAssertEqual(state.settings.agentDisplayPreferences.first?.isVisible, false)
        XCTAssertEqual(state.settings.logLevel, "warn")
    }

    @MainActor
    func testDetectedAgentRowsIncludeCustomAgentsButHideUndetectedBuiltIns() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = DesktopSettingsStore(userDefaults: defaults)
        let state = DesktopAppState()
        var settings = SettingsState()
        settings.customAgents = [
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
        settings.agentDisplayPreferences = AgentDisplayCatalog.normalize(
            [
                AgentDisplayPreference(targetId: "claude-code", isVisible: true, sortOrder: 0),
                AgentDisplayPreference(targetId: "cursor", isVisible: true, sortOrder: 1),
                AgentDisplayPreference(targetId: "my-agent", isVisible: true, sortOrder: 2),
            ],
            customAgents: settings.customAgents
        )
        store.save(settings)
        let viewModel = SettingsViewModel(state: state, store: store)

        let rows = viewModel.detectedAgentRows(detectedTargetIds: ["cursor"])

        XCTAssertEqual(rows.map(\.targetId), ["cursor", "my-agent"])
    }

    @MainActor
    func testDetectedAgentRowsFallbackToConfiguredAgentsWhenDetectionIsEmpty() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        XCTAssertEqual(
            viewModel.detectedAgentRows(detectedTargetIds: []).prefix(3).map(\.targetId),
            ["claude-code", "codex", "zcode"]
        )
    }

    @MainActor
    func testMoveAgentsCanReorderWhenDetectionIsEmpty() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        viewModel.moveAgents(from: IndexSet(integer: 1), to: 0, detectedTargetIds: [])

        XCTAssertEqual(state.settings.agentDisplayPreferences.prefix(3).map(\.targetId), ["codex", "claude-code", "zcode"])
    }

    @MainActor
    func testWritesPersistImmediately() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        viewModel.autoLaunch = true
        viewModel.logLevel = "error"
        viewModel.experimentalExternalHelper = true
        viewModel.desktopLanguageRawValue = DesktopLanguage.zhHans.rawValue
        viewModel.themeModeRawValue = DesktopThemeMode.dark.rawValue
        viewModel.themeAccentRawValue = DesktopAccentColor.orange.rawValue
        viewModel.homeCardDensityRawValue = DesktopCardDensity.compact.rawValue
        viewModel.menuCardDensityRawValue = DesktopCardDensity.comfortable.rawValue
        viewModel.setAgentVisibility(targetId: "codex", isVisible: false)

        XCTAssertEqual(defaults.bool(forKey: SettingsViewModel.autoLaunchKey), true)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.logLevelKey), "error")
        XCTAssertEqual(defaults.bool(forKey: SettingsViewModel.externalHelperKey), true)
        XCTAssertEqual(defaults.string(forKey: DesktopLanguage.storageKey), DesktopLanguage.zhHans.rawValue)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.themeModeKey), DesktopThemeMode.dark.rawValue)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.themeAccentKey), DesktopAccentColor.orange.rawValue)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.homeCardDensityKey), DesktopCardDensity.compact.rawValue)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.menuCardDensityKey), DesktopCardDensity.comfortable.rawValue)
        let storedAgentPreferences = try! JSONDecoder().decode(
            [AgentDisplayPreference].self,
            from: try XCTUnwrap(defaults.data(forKey: SettingsViewModel.agentDisplayPreferencesKey))
        )
        XCTAssertEqual(storedAgentPreferences.first?.targetId, "claude-code")
        XCTAssertEqual(storedAgentPreferences.first(where: { $0.targetId == "codex" })?.isVisible, false)
        XCTAssertEqual(state.settings.logLevel, "error")
        XCTAssertEqual(state.settings.themeAccentRawValue, DesktopAccentColor.orange.rawValue)
    }

    @MainActor
    func testFallsBackToDefaultsWhenUnsetOrInvalid() {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set("invalid-accent", forKey: SettingsViewModel.themeAccentKey)
        defaults.set("invalid-language", forKey: DesktopLanguage.storageKey)

        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults)
        )

        XCTAssertFalse(viewModel.autoLaunch)
        XCTAssertEqual(viewModel.logLevel, "info")
        XCTAssertFalse(viewModel.experimentalExternalHelper)
        XCTAssertEqual(viewModel.themeModeRawValue, DesktopThemeMode.light.rawValue)
        XCTAssertEqual(viewModel.homeCardDensityRawValue, DesktopCardDensity.comfortable.rawValue)
        XCTAssertEqual(viewModel.menuCardDensityRawValue, DesktopCardDensity.compact.rawValue)
        XCTAssertEqual(viewModel.currentAccent, DesktopAccentColor.blue)
        XCTAssertEqual(viewModel.currentLanguage, DesktopLanguage.system)
        XCTAssertEqual(viewModel.detectedAgentRows(detectedTargetIds: ["claude-code", "codex"]).map(\.targetId), ["claude-code", "codex"])
    }

    @MainActor
    func testMoveAgentsUpdatesDetectedOrderAndKeepsUndetectedPreferencesStable() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        viewModel.moveAgents(from: IndexSet(integer: 1), to: 0, detectedTargetIds: ["claude-code", "codex", "cursor"])

        XCTAssertEqual(state.settings.agentDisplayPreferences.prefix(3).map(\.targetId), ["codex", "claude-code", "zcode"])
        XCTAssertEqual(state.settings.agentDisplayPreferences.prefix(3).map(\.sortOrder), [0, 1, 2])
    }

    @MainActor
    func testMoveAgentsSyncsSharedSettingsOrder() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let saveExpectation = expectation(description: "save settings after move")
        let commandFacade = RecordingSettingsCommandFacade(saveExpectation: saveExpectation)
        let viewModel = SettingsViewModel(
            state: state,
            store: DesktopSettingsStore(userDefaults: defaults),
            commandFacade: commandFacade
        )

        viewModel.moveAgents(from: IndexSet(integer: 1), to: 0, detectedTargetIds: ["claude-code", "codex", "cursor"])

        await fulfillment(of: [saveExpectation], timeout: 1.0)
        XCTAssertEqual(commandFacade.saveSettingsCalls.last?.agentDisplayOrder.prefix(3).map { $0 }, ["codex", "claude-code", "zcode"])
    }

    @MainActor
    func testMoveAgentsAllowsCustomAgentsToReorderWithinUnifiedDetectedList() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = DesktopSettingsStore(userDefaults: defaults)
        let state = DesktopAppState()
        var settings = SettingsState()
        settings.customAgents = [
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
        settings.agentDisplayPreferences = AgentDisplayCatalog.normalize(
            [
                AgentDisplayPreference(targetId: "claude-code", isVisible: true, sortOrder: 0),
                AgentDisplayPreference(targetId: "my-agent", isVisible: true, sortOrder: 1),
                AgentDisplayPreference(targetId: "cursor", isVisible: true, sortOrder: 2),
            ],
            customAgents: settings.customAgents
        )
        store.save(settings)

        let viewModel = SettingsViewModel(state: state, store: store)

        viewModel.moveAgents(from: IndexSet(integer: 1), to: 0, detectedTargetIds: ["claude-code", "cursor"])

        XCTAssertEqual(
            state.settings.agentDisplayPreferences.prefix(3).map(\.targetId),
            ["my-agent", "claude-code", "cursor"]
        )
        XCTAssertEqual(
            state.settings.agentDisplayPreferences.prefix(3).map(\.sortOrder),
            [0, 1, 2]
        )
    }

    @MainActor
    func testAddCustomAgentPersistsAndJoinsUnifiedDisplayOrder() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        let result = viewModel.upsertCustomAgent(
            SettingsViewModel.CustomAgentDraft(
                name: "My Agent",
                globalPath: "/Users/test/.my-agent/skills",
                projectPathTemplate: ".my-agent/skills",
                strategy: "copy"
            )
        )

        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(state.settings.customAgents.map(\.id), ["my-agent"])
        XCTAssertTrue(state.settings.agentDisplayPreferences.contains(where: { $0.targetId == "my-agent" }))
        XCTAssertEqual(viewModel.detectedAgentRows(detectedTargetIds: ["my-agent"]).first?.title, "My Agent")
        XCTAssertEqual(viewModel.detectedAgentRows(detectedTargetIds: ["my-agent"]).first?.mountPath, "/Users/test/.my-agent/skills")
    }

    @MainActor
    func testEditCustomAgentUpdatesPersistedValues() {
        let defaults = UserDefaults(suiteName: suiteName)!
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
            AgentDisplayCatalog.defaultPreferences() + [AgentDisplayPreference(targetId: "my-agent", isVisible: true, sortOrder: 99)],
            customAgents: state.settings.customAgents
        )
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        let result = viewModel.upsertCustomAgent(
            SettingsViewModel.CustomAgentDraft(
                name: "Team Agent",
                globalPath: "/Users/test/.team-agent/skills",
                projectPathTemplate: ".team-agent/skills",
                strategy: "symlink"
            ),
            editingId: "my-agent"
        )

        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(state.settings.customAgents.first?.name, "Team Agent")
        XCTAssertEqual(state.settings.customAgents.first?.globalPath, "/Users/test/.team-agent/skills")
        XCTAssertEqual(viewModel.detectedAgentRows(detectedTargetIds: ["my-agent"]).first?.shortLabel, "TA")
    }

    @MainActor
    func testDeleteCustomAgentRemovesItFromSettingsAndDisplayPreferences() {
        let defaults = UserDefaults(suiteName: suiteName)!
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
            AgentDisplayCatalog.defaultPreferences() + [AgentDisplayPreference(targetId: "my-agent", isVisible: true, sortOrder: 99)],
            customAgents: state.settings.customAgents
        )
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        viewModel.deleteCustomAgent(id: "my-agent")

        XCTAssertTrue(state.settings.customAgents.isEmpty)
        XCTAssertFalse(state.settings.agentDisplayPreferences.contains(where: { $0.targetId == "my-agent" }))
    }

    @MainActor
    func testRejectsAbsoluteProjectPathAndGeneratesUniqueCustomAgentID() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        let absolutePathErrors = viewModel.upsertCustomAgent(
            SettingsViewModel.CustomAgentDraft(
                name: "My Agent",
                globalPath: "/Users/test/.my-agent/skills",
                projectPathTemplate: "/Users/test/project/skills",
                strategy: "copy"
            )
        )
        let generatedIDResult = viewModel.upsertCustomAgent(
            SettingsViewModel.CustomAgentDraft(
                name: "Codex",
                globalPath: "/Users/test/.codex-alt/skills",
                projectPathTemplate: ".codex-alt/skills",
                strategy: "copy"
            )
        )

        XCTAssertEqual(
            absolutePathErrors["projectPathTemplate"],
            "settings.custom_agents.validation.project_path_relative"
        )
        XCTAssertTrue(generatedIDResult.isEmpty)
        XCTAssertEqual(state.settings.customAgents.map(\.id), ["codex-2"])
    }

    @MainActor
    func testResetAgentDisplayPreferencesRestoresDefaultOrderAndVisibility() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        viewModel.setAgentVisibility(targetId: "codex", isVisible: false)
        viewModel.moveAgents(from: IndexSet(integer: 1), to: 0, detectedTargetIds: ["claude-code", "codex", "cursor"])

        viewModel.resetAgentDisplayPreferences()

        let rows = viewModel.detectedAgentRows(detectedTargetIds: ["claude-code", "codex", "cursor"])
        XCTAssertEqual(rows.map(\.targetId), ["claude-code", "codex", "cursor"])
        XCTAssertTrue(rows.allSatisfy(\.isVisible))
    }

    @MainActor
    func testResetAgentDisplayPreferencesSyncsSharedSettingsOrder() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let saveExpectation = expectation(description: "save settings after reset")
        let commandFacade = RecordingSettingsCommandFacade(saveExpectation: saveExpectation)
        let viewModel = SettingsViewModel(
            state: state,
            store: DesktopSettingsStore(userDefaults: defaults),
            commandFacade: commandFacade
        )

        viewModel.moveAgents(from: IndexSet(integer: 1), to: 0, detectedTargetIds: ["claude-code", "codex", "cursor"])
        await fulfillment(of: [saveExpectation], timeout: 1.0)

        let resetExpectation = expectation(description: "save settings after reset order")
        commandFacade.saveExpectation = resetExpectation
        viewModel.resetAgentDisplayPreferences()

        await fulfillment(of: [resetExpectation], timeout: 1.0)
        XCTAssertEqual(commandFacade.saveSettingsCalls.last?.agentDisplayOrder.prefix(3).map { $0 }, ["claude-code", "codex", "zcode"])
    }

    func testAgentDisplayCatalogReturnsMountPaths() {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path

        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "codex"), "\(homePath)/.codex/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "amp"), "\(homePath)/.config/agents/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "hermes-agent"), "\(homePath)/.hermes/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "minimax-code"), "\(homePath)/.minimax/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "minimax-code"), ".mavis/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "kimi-code"), "\(homePath)/.kimi-code/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "kimi-code"), ".kimi-code/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "workbuddy"), "\(homePath)/.workbuddy/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "workbuddy"), ".workbuddy/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "codebuddy"), "\(homePath)/.codebuddy/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "codebuddy"), ".codebuddy/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "cline"), "\(homePath)/.cline/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "cline"), ".cline/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "opencode"), "\(homePath)/.config/opencode/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "opencode"), ".opencode/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "zcode"), "\(homePath)/.zcode/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "zcode"), ".zcode/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "trae"), "\(homePath)/.trae/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "trae-cn"), "\(homePath)/.trae-cn/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "trae-cn"), ".trae/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "deepseek-harness"), "\(homePath)/.dsh/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "deepseek-harness"), ".dsh/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "antigravity"), "\(homePath)/.gemini/config/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "antigravity"), ".agents/skills")
        XCTAssertEqual(AgentDisplayCatalog.label(for: "antigravity"), "Antigravity")
        XCTAssertEqual(AgentDisplayCatalog.shortLabel(for: "antigravity"), "AG")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "junie"), "\(homePath)/.junie/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "junie"), ".junie/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "mistral-vibe"), "\(homePath)/.vibe/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "mistral-vibe"), ".vibe/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "openhands"), "\(homePath)/.openhands/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "openhands"), ".openhands/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "qoder"), "\(homePath)/.qoder/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "qoder"), ".qoder/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "qwen-code"), "\(homePath)/.qwen/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "qwen-code"), ".qwen/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "zencoder"), "\(homePath)/.zencoder/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "zencoder"), ".zencoder/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "kilo-code"), "\(homePath)/.kilocode/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "kilo-code"), ".kilocode/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "goose"), "\(homePath)/.config/goose/skills")
        XCTAssertEqual(AgentDisplayCatalog.projectPath(for: "goose"), ".goose/skills")
        XCTAssertEqual(AgentDisplayCatalog.mountPath(for: "unknown"), "unknown")
    }

    @MainActor
    func testDetectedAgentRowsIncludeAntigravitySeparatelyFromGeminiCLI() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        let rows = viewModel.detectedAgentRows(detectedTargetIds: ["gemini-cli", "antigravity"])
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path

        XCTAssertEqual(rows.map(\.targetId), ["gemini-cli", "antigravity"])
        XCTAssertEqual(rows.first?.mountPath, "\(homePath)/.gemini/skills")
        XCTAssertEqual(rows.last?.mountPath, "\(homePath)/.gemini/config/skills")
        XCTAssertEqual(rows.last?.projectPath, ".agents/skills")
    }

    @MainActor
    func testResetConfigurationRestoresDefaultSettingsValues() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = DesktopAppState()
        let viewModel = SettingsViewModel(state: state, store: DesktopSettingsStore(userDefaults: defaults))

        viewModel.autoLaunch = true
        viewModel.logLevel = "error"
        viewModel.experimentalExternalHelper = true
        viewModel.desktopLanguageRawValue = DesktopLanguage.ja.rawValue
        viewModel.themeModeRawValue = DesktopThemeMode.dark.rawValue
        viewModel.themeAccentRawValue = DesktopAccentColor.orange.rawValue
        viewModel.homeCardDensityRawValue = DesktopCardDensity.compact.rawValue
        viewModel.menuCardDensityRawValue = DesktopCardDensity.comfortable.rawValue

        viewModel.resetConfiguration()

        XCTAssertEqual(state.settings, SettingsState())
        XCTAssertEqual(defaults.bool(forKey: SettingsViewModel.autoLaunchKey), false)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.logLevelKey), "info")
        XCTAssertEqual(defaults.bool(forKey: SettingsViewModel.externalHelperKey), false)
        XCTAssertEqual(defaults.string(forKey: DesktopLanguage.storageKey), DesktopLanguage.system.rawValue)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.themeModeKey), DesktopThemeMode.light.rawValue)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.themeAccentKey), DesktopAccentColor.blue.rawValue)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.homeCardDensityKey), DesktopCardDensity.comfortable.rawValue)
        XCTAssertEqual(defaults.string(forKey: SettingsViewModel.menuCardDensityKey), DesktopCardDensity.compact.rawValue)
    }

    @MainActor
    func testClearMetadataCacheRemovesCatalogMetadataFilesOnly() throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let stateRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let catalogRoot = stateRoot.appendingPathComponent("catalog", isDirectory: true)
        try FileManager.default.createDirectory(at: catalogRoot, withIntermediateDirectories: true)
        let importDataPath = catalogRoot.appendingPathComponent("import-data.json")
        let sourceMetadataPath = catalogRoot.appendingPathComponent("source-metadata.json")
        let preferencesPath = stateRoot.appendingPathComponent("preferences.json")
        try "{}".write(to: importDataPath, atomically: true, encoding: .utf8)
        try "{}".write(to: sourceMetadataPath, atomically: true, encoding: .utf8)
        try "{}".write(to: preferencesPath, atomically: true, encoding: .utf8)

        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            cacheMaintenance: DesktopCacheMaintenance(stateRootProvider: { stateRoot.path })
        )

        viewModel.clearMetadataCache()

        XCTAssertFalse(FileManager.default.fileExists(atPath: importDataPath.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceMetadataPath.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: preferencesPath.path))
    }

    @MainActor
    func testCheckForUpdatesMarksUpdateAvailableWhenLatestVersionIsNewer() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let releaseURL = URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!
        let installerURL = URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.dmg")!
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(.init(version: "1.3.1", releaseURL: releaseURL, installerURL: installerURL))),
            currentVersionProvider: { "1.1.0" }
        )

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.currentVersion, "1.1.0")
        XCTAssertEqual(viewModel.latestVersion, "1.3.1")
        XCTAssertEqual(viewModel.updateStatus, .updateAvailable)
        XCTAssertEqual(viewModel.releaseURL, releaseURL)
    }

    @MainActor
    func testCheckForUpdatesDoesNotPrepareNewerInAppRelease() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        var prepareCallCount = 0
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(release)),
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { _, _ in
                prepareCallCount += 1
                return DesktopPreparedUpdate(
                    version: release.version,
                    archiveURL: release.archiveURL!,
                    stagedAppURL: URL(fileURLWithPath: "/tmp/Skill Flow.app")
                )
            }
        )

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.updateStatus, .available)
        XCTAssertEqual(prepareCallCount, 0)
    }

    @MainActor
    func testReleaseHistoryFailureKeepsDiscoveredReleaseAvailable() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let releaseURL = URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: releaseURL,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(
                result: .success(release),
                historyResult: .failure(FakeUpdateError.requestFailed)
            ),
            currentVersionProvider: { "1.1.0" }
        )

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.updateStatus, .available)
        XCTAssertEqual(viewModel.latestVersion, release.version)
        XCTAssertEqual(viewModel.releaseURL, releaseURL)
        XCTAssertTrue(viewModel.releaseNotesUnavailable)
    }

    @MainActor
    func testReleaseHistoryFailurePreservesLatestReleaseNotesWhenLatestHasBody() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let releaseURL = URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: releaseURL,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!,
            notes: "# v1.3.1\n\n- Fixed update verification"
        )
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(
                result: .success(release),
                historyResult: .failure(FakeUpdateError.requestFailed)
            ),
            currentVersionProvider: { "1.1.0" }
        )

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.updateStatus, .available)
        XCTAssertFalse(viewModel.releaseNotesUnavailable)
        XCTAssertEqual(viewModel.releaseNotes.map(\.notes), [release.notes])
    }

    @MainActor
    func testDownloadUpdatePreparesDiscoveredReleaseOnlyAfterExplicitAction() async throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let prepared = DesktopPreparedUpdate(
            version: release.version,
            archiveURL: root.appendingPathComponent("update.zip"),
            stagedAppURL: root.appendingPathComponent("Skill Flow.app")
        )
        defer { try? FileManager.default.removeItem(at: root) }

        var preparedRelease: DesktopReleaseInfo?
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(release)),
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { release, _ in
                preparedRelease = release
                return prepared
            }
        )

        await viewModel.checkForUpdates()
        XCTAssertEqual(viewModel.updateStatus, .available)

        await viewModel.downloadUpdate()

        XCTAssertEqual(preparedRelease, release)
        XCTAssertEqual(viewModel.updateStatus, .readyToInstall)
        XCTAssertEqual(viewModel.preparedUpdate, prepared)
    }

    @MainActor
    func testDownloadFailurePreservesDiscoveredReleaseAndMarksDownloadFailure() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let releaseURL = URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: releaseURL,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(release)),
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { _, _ in throw FakeUpdateError.requestFailed }
        )

        await viewModel.checkForUpdates()
        await viewModel.downloadUpdate()

        XCTAssertEqual(viewModel.updateStatus, .failed)
        XCTAssertEqual(viewModel.updateFailureKind, .download)
        XCTAssertEqual(viewModel.latestVersion, release.version)
        XCTAssertEqual(viewModel.releaseURL, releaseURL)
    }

    @MainActor
    func testDownloadFailureCanRetryTheKnownRelease() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        let prepared = DesktopPreparedUpdate(
            version: release.version,
            archiveURL: URL(fileURLWithPath: "/tmp/Skill Flow-update.zip"),
            stagedAppURL: URL(fileURLWithPath: "/tmp/Skill Flow.app")
        )
        var attemptCount = 0
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(release)),
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { _, _ in
                attemptCount += 1
                if attemptCount == 1 {
                    throw FakeUpdateError.requestFailed
                }
                return prepared
            }
        )

        await viewModel.checkForUpdates()
        await viewModel.downloadUpdate()
        XCTAssertEqual(viewModel.updateStatus, .failed)

        await viewModel.downloadUpdate()

        XCTAssertEqual(attemptCount, 2)
        XCTAssertEqual(viewModel.updateStatus, .readyToInstall)
    }

    @MainActor
    func testCheckForUpdatesMarksUpToDateWhenCurrentVersionMatchesLatest() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let releaseURL = URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.1.0")!
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(.init(version: "1.1.0", releaseURL: releaseURL))),
            currentVersionProvider: { "1.1.0" }
        )

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.updateStatus, .upToDate)
        XCTAssertEqual(viewModel.latestVersion, "1.1.0")
        XCTAssertEqual(viewModel.releaseURL, releaseURL)
    }

    @MainActor
    func testCheckForUpdatesMarksNewerLocalBuildWhenCurrentVersionExceedsLatestRelease() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let releaseURL = URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.5")!
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(.init(version: "1.3.5", releaseURL: releaseURL))),
            currentVersionProvider: { "1.3.6" }
        )

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.currentVersion, "1.3.6")
        XCTAssertEqual(viewModel.latestVersion, "1.3.5")
        XCTAssertEqual(viewModel.updateStatus, .runningNewerBuild)
        XCTAssertEqual(viewModel.releaseURL, releaseURL)
    }

    @MainActor
    func testCheckForUpdatesComparesPatchVersionsNumerically() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let releaseURL = URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.4.0")!
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(.init(version: "1.4.0", releaseURL: releaseURL))),
            currentVersionProvider: { "1.3.6" }
        )

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.updateStatus, .updateAvailable)
        XCTAssertEqual(viewModel.latestVersion, "1.4.0")
    }

    @MainActor
    func testCheckForUpdatesStoresFailureState() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .failure(FakeUpdateError.requestFailed)),
            currentVersionProvider: { "1.1.0" }
        )

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.updateStatus, .failed)
        XCTAssertNil(viewModel.releaseURL)
        XCTAssertEqual(viewModel.updateFailureKind, .check)
    }

    @MainActor
    func testOpenReleasePageUsesInjectedOpener() {
        let defaults = UserDefaults(suiteName: suiteName)!
        let releaseURL = URL(string: "https://github.com/VintLin/skill-flow/releases/latest")!
        var openedURL: URL?
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(.init(version: "1.3.1", releaseURL: releaseURL))),
            currentVersionProvider: { "1.1.0" },
            releaseURLOpener: { openedURL = $0 }
        )

        viewModel.releaseURL = releaseURL
        viewModel.openReleasePage()

        XCTAssertEqual(openedURL, releaseURL)
    }

    @MainActor
    func testDownloadUpdateUsesInstallerURLWhenReleaseHasNoInAppArchive() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            installerURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.dmg")!
        )
        let installerURL = URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.dmg")!
        var installedURL: URL?
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(release)),
            currentVersionProvider: { "1.1.0" },
            externalInstaller: { url in installedURL = url }
        )

        await viewModel.checkForUpdates()
        await viewModel.downloadUpdate()

        XCTAssertEqual(installedURL, installerURL)
        XCTAssertEqual(viewModel.updateStatus, .installerOpened)
    }

    @MainActor
    func testInstallUpdateUsesPreparedUpdateWithoutStartingAnotherDownload() async throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let prepared = DesktopPreparedUpdate(
            version: release.version,
            archiveURL: root.appendingPathComponent("update.zip"),
            stagedAppURL: root.appendingPathComponent("Skill Flow.app")
        )
        defer { try? FileManager.default.removeItem(at: root) }

        var installerCallCount = 0
        var preparedUpdate: DesktopPreparedUpdate?
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(release)),
            currentVersionProvider: { "1.1.0" },
            externalInstaller: { _ in
                installerCallCount += 1
            },
            updatePreparer: { _, _ in prepared },
            preparedUpdateInstaller: { update in
                preparedUpdate = update
            }
        )

        await viewModel.checkForUpdates()
        await viewModel.downloadUpdate()
        await viewModel.installUpdate()

        XCTAssertEqual(preparedUpdate, prepared)
        XCTAssertEqual(installerCallCount, 0)
        XCTAssertEqual(viewModel.updateStatus, .restarting)
    }

    @MainActor
    func testInstallUpdateDoesNotStartDownloadBeforePreparation() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        var installerCallCount = 0
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            currentVersionProvider: { "1.1.0" },
            externalInstaller: { _ in installerCallCount += 1 }
        )

        await viewModel.installUpdate()

        XCTAssertEqual(installerCallCount, 0)
    }

    @MainActor
    func testInstallUpdateStoresFailureStateWhenInstallerThrows() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let prepared = DesktopPreparedUpdate(
            version: release.version,
            archiveURL: root.appendingPathComponent("update.zip"),
            stagedAppURL: root.appendingPathComponent("Skill Flow.app")
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(release)),
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { _, _ in prepared },
            preparedUpdateInstaller: { _ in throw DesktopUpdateInstallError.openFailed }
        )

        await viewModel.checkForUpdates()
        await viewModel.downloadUpdate()
        await viewModel.installUpdate()

        XCTAssertEqual(viewModel.updateStatus, .failed)
        XCTAssertEqual(viewModel.updateFailureKind, .install)
    }

    @MainActor
    func testInstallUpdateWaitsWhileProtectedOperationIsActive() async throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let archiveURL = URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!
        let checksumURL = URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let stagedAppURL = root.appendingPathComponent("Skill Flow.app", isDirectory: true)
        try FileManager.default.createDirectory(at: stagedAppURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var installerCalled = false
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(.init(
                version: "1.3.1",
                releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
                archiveURL: archiveURL,
                checksumURL: checksumURL
            ))),
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { release, _ in
                DesktopPreparedUpdate(version: release.version, archiveURL: root.appendingPathComponent("update.zip"), stagedAppURL: stagedAppURL)
            },
            preparedUpdateInstaller: { _ in installerCalled = true },
            canInstallUpdate: { false }
        )

        await viewModel.checkForUpdates()
        await viewModel.downloadUpdate()
        await viewModel.installUpdate()

        XCTAssertEqual(viewModel.updateStatus, .readyToInstall)
        XCTAssertTrue(viewModel.isInstallBlocked)
        XCTAssertFalse(installerCalled)
    }

    @MainActor
    func testInstallUpdateFallsBackToReleasePageWhenInstallerURLIsMissing() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let releaseURL = URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!
        var openedURL: URL?
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            currentVersionProvider: { "1.1.0" },
            releaseURLOpener: { openedURL = $0 },
            externalInstaller: { _ in XCTFail("Installer should not run without an installer URL.") }
        )

        viewModel.releaseURL = releaseURL
        await viewModel.installUpdate()

        XCTAssertEqual(openedURL, releaseURL)
    }

    @MainActor
    func testCheckForUpdatesIfNeededOnlyRunsOnce() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let checker = CountingUpdateChecker(
            result: .success(.init(version: "1.3.1", releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!))
        )
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: checker,
            currentVersionProvider: { "1.1.0" }
        )

        await viewModel.checkForUpdatesIfNeeded()
        await viewModel.checkForUpdatesIfNeeded()

        XCTAssertEqual(checker.callCount, 1)
    }

    @MainActor
    func testCheckForUpdatesIfNeededRespectsPersistedCooldownAcrossViewModels() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(Date().timeIntervalSince1970, forKey: SettingsViewModel.updateLastCheckedAtKey)
        let checker = CountingUpdateChecker(
            result: .success(.init(version: "1.3.1", releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!))
        )
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: checker,
            currentVersionProvider: { "1.1.0" }
        )

        await viewModel.checkForUpdatesIfNeeded()

        XCTAssertEqual(checker.callCount, 0)
    }

    @MainActor
    func testCheckForUpdatesDoesNotClobberInFlightDownload() async throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let prepared = DesktopPreparedUpdate(
            version: release.version,
            archiveURL: root.appendingPathComponent("update.zip"),
            stagedAppURL: root.appendingPathComponent("Skill Flow.app")
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let checker = CountingUpdateChecker(result: .success(release))
        let downloadStarted = expectation(description: "download started")
        var continueDownload: CheckedContinuation<Void, Never>?

        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: checker,
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { _, progress in
                progress(DesktopUpdateProgress(fraction: 0.4, receivedBytes: 400, totalBytes: 1_000, speedBytesPerSecond: 200))
                downloadStarted.fulfill()
                await withCheckedContinuation { continuation in
                    continueDownload = continuation
                }
                return prepared
            }
        )

        await viewModel.checkForUpdates()
        XCTAssertEqual(checker.callCount, 1)

        let downloadTask = Task {
            await viewModel.downloadUpdate()
        }
        await fulfillment(of: [downloadStarted], timeout: 1.0)
        await Task.yield()
        XCTAssertEqual(viewModel.updateStatus, .downloading)

        await viewModel.checkForUpdates()
        XCTAssertEqual(checker.callCount, 1)
        XCTAssertEqual(viewModel.updateStatus, .downloading)

        continueDownload?.resume()
        await downloadTask.value
        XCTAssertEqual(viewModel.updateStatus, .readyToInstall)
        XCTAssertEqual(viewModel.updateProgress, 1.0, accuracy: 0.001)
    }

    @MainActor
    func testCheckForUpdatesPreservesReadyToInstallWhenLatestMatchesPreparedVersion() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!,
            notes: "Release 1.3.1"
        )
        let prepared = DesktopPreparedUpdate(
            version: release.version,
            archiveURL: URL(fileURLWithPath: "/tmp/Skill Flow-1.3.1.zip"),
            stagedAppURL: URL(fileURLWithPath: "/tmp/Skill Flow.app")
        )
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(release)),
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { _, _ in prepared }
        )

        await viewModel.checkForUpdates()
        await viewModel.downloadUpdate()
        XCTAssertEqual(viewModel.updateStatus, .readyToInstall)

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.updateStatus, .readyToInstall)
        XCTAssertEqual(viewModel.preparedUpdate, prepared)
        XCTAssertEqual(viewModel.updateProgress, 1.0, accuracy: 0.001)
    }

    @MainActor
    func testCheckForUpdatesFailurePreservesExistingReadyToInstallUpdate() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        let prepared = DesktopPreparedUpdate(
            version: release.version,
            archiveURL: URL(fileURLWithPath: "/tmp/Skill Flow-1.3.1.zip"),
            stagedAppURL: URL(fileURLWithPath: "/tmp/Skill Flow.app")
        )
        let checker = SequenceUpdateChecker(results: [.success(release), .failure(FakeUpdateError.requestFailed)])
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: checker,
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { _, _ in prepared }
        )

        await viewModel.checkForUpdates()
        await viewModel.downloadUpdate()
        XCTAssertEqual(viewModel.updateStatus, .readyToInstall)

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.updateStatus, .readyToInstall)
        XCTAssertEqual(viewModel.preparedUpdate, prepared)
        XCTAssertEqual(viewModel.latestVersion, "1.3.1")
        XCTAssertNil(viewModel.updateFailureKind)
    }

    @MainActor
    func testCheckForUpdatesSkipsReleaseHistoryWhenAlreadyUpToDate() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            notes: "Current notes"
        )
        let checker = CountingUpdateChecker(result: .success(release))
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: checker,
            currentVersionProvider: { "1.3.1" }
        )

        await viewModel.checkForUpdates()

        XCTAssertEqual(viewModel.updateStatus, .upToDate)
        XCTAssertEqual(checker.callCount, 1)
        XCTAssertEqual(checker.historyCallCount, 0)
    }

    @MainActor
    func testRestorePendingUpdateDiscardsStaleVersionNotNewerThanCurrent() throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let archiveURL = root.appendingPathComponent("update.zip")
        let stagedAppURL = root.appendingPathComponent("Skill Flow.app", isDirectory: true)
        try FileManager.default.createDirectory(at: stagedAppURL, withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: archiveURL)
        defer { try? FileManager.default.removeItem(at: root) }

        let payload = try JSONEncoder().encode([
            "version": "1.3.1",
            "archiveURL": archiveURL.absoluteString,
            "stagedAppURL": stagedAppURL.absoluteString,
        ])
        defaults.set(payload, forKey: SettingsViewModel.pendingUpdateKey)

        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            currentVersionProvider: { "1.3.1" }
        )

        XCTAssertEqual(viewModel.updateStatus, .idle)
        XCTAssertNil(viewModel.preparedUpdate)
        XCTAssertNil(defaults.data(forKey: SettingsViewModel.pendingUpdateKey))
    }

    @MainActor
    func testInstallFailureCapturesErrorMessageAndCanRetryInstall() async {
        let defaults = UserDefaults(suiteName: suiteName)!
        let release = DesktopReleaseInfo(
            version: "1.3.1",
            releaseURL: URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.3.1")!,
            archiveURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/Skill-Flow-universal.zip")!,
            checksumURL: URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.3.1/sha256.txt")!
        )
        let prepared = DesktopPreparedUpdate(
            version: release.version,
            archiveURL: URL(fileURLWithPath: "/tmp/Skill Flow-1.3.1.zip"),
            stagedAppURL: URL(fileURLWithPath: "/tmp/Skill Flow.app")
        )
        var installAttempts = 0
        let viewModel = SettingsViewModel(
            state: DesktopAppState(),
            store: DesktopSettingsStore(userDefaults: defaults),
            updateChecker: FakeUpdateChecker(result: .success(release)),
            currentVersionProvider: { "1.1.0" },
            updatePreparer: { _, _ in prepared },
            preparedUpdateInstaller: { _ in
                installAttempts += 1
                if installAttempts == 1 {
                    throw DesktopUpdateLifecycleError.currentAppNotWritable
                }
            }
        )

        await viewModel.checkForUpdates()
        await viewModel.downloadUpdate()
        await viewModel.installUpdate()

        XCTAssertEqual(viewModel.updateStatus, .failed)
        XCTAssertEqual(viewModel.updateFailureKind, .install)
        XCTAssertEqual(viewModel.updateFailureMessage, DesktopUpdateLifecycleError.currentAppNotWritable.errorDescription)

        await viewModel.installUpdate()

        XCTAssertEqual(installAttempts, 2)
        XCTAssertEqual(viewModel.updateStatus, .restarting)
        XCTAssertNil(viewModel.updateFailureMessage)
    }
}

private final class SequenceUpdateChecker: DesktopUpdateChecking, @unchecked Sendable {
    private var results: [Result<DesktopReleaseInfo, Error>]

    init(results: [Result<DesktopReleaseInfo, Error>]) {
        self.results = results
    }

    func fetchLatestRelease() async throws -> DesktopReleaseInfo {
        let next = results.removeFirst()
        return try next.get()
    }

    func fetchReleaseHistory() async throws -> [DesktopReleaseInfo] {
        []
    }
}

private struct FakeUpdateChecker: DesktopUpdateChecking {
    let result: Result<DesktopReleaseInfo, Error>
    let historyResult: Result<[DesktopReleaseInfo], Error>?

    init(
        result: Result<DesktopReleaseInfo, Error>,
        historyResult: Result<[DesktopReleaseInfo], Error>? = nil
    ) {
        self.result = result
        self.historyResult = historyResult
    }

    func fetchLatestRelease() async throws -> DesktopReleaseInfo {
        try result.get()
    }

    func fetchReleaseHistory() async throws -> [DesktopReleaseInfo] {
        if let historyResult {
            return try historyResult.get()
        }
        return [try result.get()]
    }
}

private enum FakeUpdateError: Error {
    case requestFailed
}

private final class CountingUpdateChecker: DesktopUpdateChecking, @unchecked Sendable {
    let result: Result<DesktopReleaseInfo, Error>
    private(set) var callCount = 0
    private(set) var historyCallCount = 0

    init(result: Result<DesktopReleaseInfo, Error>) {
        self.result = result
    }

    func fetchLatestRelease() async throws -> DesktopReleaseInfo {
        callCount += 1
        return try result.get()
    }

    func fetchReleaseHistory() async throws -> [DesktopReleaseInfo] {
        historyCallCount += 1
        return [try result.get()]
    }
}

private final class RecordingSettingsCommandFacade: DesktopSettingsCommanding, @unchecked Sendable {
    struct SaveSettingsCall: Equatable {
        let customTargets: [[String: String]]
        let agentDisplayOrder: [String]
    }

    var saveExpectation: XCTestExpectation?
    private(set) var saveSettingsCalls: [SaveSettingsCall] = []

    init(saveExpectation: XCTestExpectation? = nil) {
        self.saveExpectation = saveExpectation
    }

    func saveSettings(customTargets: [[String : String]], agentDisplayOrder: [String]) async throws -> BridgeResponse {
        saveSettingsCalls.append(SaveSettingsCall(customTargets: customTargets, agentDisplayOrder: agentDisplayOrder))
        saveExpectation?.fulfill()
        return .success(command: .saveSettings, payload: [:])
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
