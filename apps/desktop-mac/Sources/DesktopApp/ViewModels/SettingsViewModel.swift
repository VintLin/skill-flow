import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class SettingsViewModel {
    struct AgentDisplayRow: Identifiable, Equatable {
        let targetId: String
        let title: String
        let shortLabel: String
        let mountPath: String
        let projectPath: String?
        let isVisible: Bool
        let isBuiltIn: Bool
        let strategy: String
        let strategyOrigin: String
        let isStrategyMutable: Bool
        let copyWhy: String?

        var id: String { targetId }
    }

    struct CustomAgentDraft: Equatable {
        var name: String = ""
        var globalPath: String = ""
        var projectPathTemplate: String = ""
        var strategy: String = "symlink"
    }

    nonisolated static let autoLaunchKey = "desktop.autoLaunch"
    nonisolated static let logLevelKey = "desktop.logLevel"
    nonisolated static let externalHelperKey = "desktop.experimentalExternalHelper"
    nonisolated static let themeModeKey = "desktop.themeMode"
    nonisolated static let themeAccentKey = "desktop.themeAccent"
    nonisolated static let homeCardDensityKey = "desktop.homeCardDensity"
    nonisolated static let menuCardDensityKey = "desktop.menuCardDensity"
    nonisolated static let selectedProjectScopeKey = "desktop.selectedProjectScope"
    nonisolated static let recentProjectScopesKey = "desktop.recentProjectScopes"
    nonisolated static let agentDisplayPreferencesKey = DesktopWorkspaceMemoryStore.agentDisplayPreferencesKey
    nonisolated static let customAgentsKey = "desktop.customAgents"
    nonisolated static let skillUpdateEnabledKey = "desktop.skillUpdate.enabled"
    nonisolated static let skillUpdateModeKey = "desktop.skillUpdate.mode"
    nonisolated static let skillUpdateIntervalKey = "desktop.skillUpdate.intervalMinutes"
    nonisolated static let skillRouterEnabledKey = "desktop.skillRouter.enabled"
    nonisolated static let skillRouterNameKey = "desktop.skillRouter.name"
    nonisolated static let skillRouterBudgetKey = "desktop.skillRouter.budget"
    nonisolated static let targetStrategyOverridesKey = "desktop.targetStrategyOverrides"
    private let state: DesktopAppState
    private let store: DesktopSettingsStore
    private let commandFacade: (any DesktopSettingsCommanding)?
    private let cacheMaintenance: DesktopCacheMaintenance
    private let loginItemController: any DesktopLoginItemControlling
    let updater: DesktopAppUpdater

    var updateSnapshot: AppUpdateSnapshot { updater.snapshot }
    var currentVersion: String { updater.snapshot.currentVersion }

    var skillUpdateEnabled: Bool {
        get { state.settings.skillUpdateEnabled }
        set { state.settings.skillUpdateEnabled = newValue; store.save(state.settings); syncSharedSettings() }
    }

    var skillUpdateMode: String {
        get { state.settings.skillUpdateMode }
        set { state.settings.skillUpdateMode = newValue; store.save(state.settings); syncSharedSettings() }
    }

    var skillUpdateIntervalMinutes: Int {
        get { state.settings.skillUpdateIntervalMinutes }
        set { state.settings.skillUpdateIntervalMinutes = newValue; store.save(state.settings); syncSharedSettings() }
    }

    var skillRouterEnabled: Bool {
        get { state.settings.skillRouterEnabled }
        set { state.settings.skillRouterEnabled = newValue; store.save(state.settings); syncSharedSettings() }
    }

    var skillRouterName: String {
        get { state.settings.skillRouterName }
        set { state.settings.skillRouterName = newValue; store.save(state.settings); syncSharedSettings() }
    }

    var skillRouterBudget: Int {
        get { state.settings.skillRouterBudget }
        set { state.settings.skillRouterBudget = newValue; store.save(state.settings); syncSharedSettings() }
    }

    var autoLaunch: Bool {
        get { state.settings.autoLaunch }
        set {
            if loginItemController.isSupported {
                _ = loginItemController.setEnabled(newValue)
                state.settings.autoLaunch = loginItemController.isEnabled
            } else {
                state.settings.autoLaunch = newValue
            }
            store.save(state.settings)
        }
    }

    var logLevel: String {
        get { state.settings.logLevel }
        set {
            state.settings.logLevel = newValue
            store.save(state.settings)
        }
    }

    var experimentalExternalHelper: Bool {
        get { state.settings.experimentalExternalHelper }
        set {
            state.settings.experimentalExternalHelper = newValue
            store.save(state.settings)
        }
    }

    var desktopLanguageRawValue: String {
        get { state.settings.desktopLanguageRawValue }
        set {
            state.settings.desktopLanguageRawValue = newValue
            store.save(state.settings)
        }
    }

    var themeModeRawValue: String {
        get { state.settings.themeModeRawValue }
        set {
            state.settings.themeModeRawValue = newValue
            store.save(state.settings)
        }
    }

    var themeAccentRawValue: String {
        get { state.settings.themeAccentRawValue }
        set {
            state.settings.themeAccentRawValue = newValue
            store.save(state.settings)
        }
    }

    var homeCardDensityRawValue: String {
        get { state.settings.homeCardDensityRawValue }
        set {
            state.settings.homeCardDensityRawValue = newValue
            store.save(state.settings)
        }
    }

    var menuCardDensityRawValue: String {
        get { state.settings.menuCardDensityRawValue }
        set {
            state.settings.menuCardDensityRawValue = newValue
            store.save(state.settings)
        }
    }

    init(
        state: DesktopAppState,
        store: DesktopSettingsStore = DesktopSettingsStore(),
        commandFacade: (any DesktopSettingsCommanding)? = nil,
        cacheMaintenance: DesktopCacheMaintenance = DesktopCacheMaintenance(),
        loginItemController: any DesktopLoginItemControlling = SystemLoginItemController(),
        updater: DesktopAppUpdater? = nil
    ) {
        self.state = state
        self.store = store
        self.commandFacade = commandFacade
        self.cacheMaintenance = cacheMaintenance
        self.loginItemController = loginItemController
        self.state.settings = store.load()
        if loginItemController.isSupported {
            self.state.settings.autoLaunch = loginItemController.isEnabled
        }
        self.updater = updater ?? Self.makeDefaultUpdater(store: store)
    }

    private static func makeDefaultUpdater(store: DesktopSettingsStore) -> DesktopAppUpdater {
        let bundleURL = Bundle.main.bundleURL
        return DesktopAppUpdater(
            currentVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
            releaseFeed: GitHubReleaseFeedAdapter(),
            archiveDownloader: ResumableURLSessionDownloadAdapter(),
            bundlePlatform: MacOSBundlePlatformAdapter(currentBundleURL: bundleURL),
            store: UserDefaultsUpdateStoreAdapter(defaults: store.userDefaults),
            currentBundleURL: bundleURL
        )
    }

    var currentAccent: DesktopAccentColor {
        DesktopAccentColor(rawValue: themeAccentRawValue) ?? .blue
    }

    var currentThemeMode: DesktopThemeMode {
        DesktopThemeMode(rawValue: themeModeRawValue) ?? .light
    }

    var currentLanguage: DesktopLanguage {
        DesktopLanguage(storageValue: desktopLanguageRawValue)
    }

    var currentHomeCardDensity: DesktopCardDensity {
        DesktopCardDensity(rawValue: homeCardDensityRawValue) ?? .comfortable
    }

    var currentMenuCardDensity: DesktopCardDensity {
        DesktopCardDensity(rawValue: menuCardDensityRawValue) ?? .compact
    }

    var selectedLocale: Locale {
        currentLanguage.locale
    }

    func detectedAgentRows(detectedTargetIds: [String]) -> [AgentDisplayRow] {
        let detectedSet = Set(detectedTargetIds)
        if detectedSet.isEmpty {
            return allAgentRows()
        }
        return allAgentRows()
            .filter { $0.isBuiltIn ? detectedSet.contains($0.targetId) : true }
    }

    func allAgentRows() -> [AgentDisplayRow] {
        normalizedAgentDisplayPreferences().map { preference in
                AgentDisplayRow(
                    targetId: preference.targetId,
                    title: AgentDisplayCatalog.label(for: preference.targetId, customAgents: state.settings.customAgents),
                    shortLabel: AgentDisplayCatalog.shortLabel(for: preference.targetId, customAgents: state.settings.customAgents),
                    mountPath: AgentDisplayCatalog.mountPath(for: preference.targetId, customAgents: state.settings.customAgents),
                    projectPath: AgentDisplayCatalog.projectPath(for: preference.targetId, customAgents: state.settings.customAgents),
                    isVisible: preference.isVisible,
                    isBuiltIn: AgentDisplayCatalog.isBuiltIn(targetId: preference.targetId),
                    strategy: strategy(for: preference.targetId),
                    strategyOrigin: strategyOrigin(for: preference.targetId),
                    isStrategyMutable: isStrategyMutable(for: preference.targetId),
                    copyWhy: copyWhy(for: preference.targetId)
                )
            }
    }

    func strategy(for targetId: String) -> String {
        if let custom = state.settings.customAgents.first(where: { $0.id == targetId }) { return custom.strategy }
        if targetId == "openclaw" { return "copy" }
        return state.settings.targetStrategyOverrides[targetId] ?? "symlink"
    }

    func strategyOrigin(for targetId: String) -> String {
        state.settings.customAgents.contains(where: { $0.id == targetId })
            ? "custom"
            : (state.settings.targetStrategyOverrides[targetId] == nil ? "builtin-default" : "user-override")
    }

    func isStrategyMutable(for targetId: String) -> Bool {
        targetId != "openclaw" && !state.settings.customAgents.contains(where: { $0.id == targetId })
    }

    func copyWhy(for targetId: String) -> String? {
        targetId == "openclaw" ? "OpenClaw requires copied skill directories for runtime discovery." : nil
    }

    func setStrategy(targetId: String, strategy: String) {
        guard isStrategyMutable(for: targetId), strategy == "symlink" || strategy == "copy" else { return }
        state.settings.targetStrategyOverrides[targetId] = strategy
        store.save(state.settings)
        syncSharedSettings()
    }

    var globalDeploymentStrategy: String {
        get {
            let mutableBuiltInIds = AgentDisplayCatalog.defaultTargetOrder.filter { isStrategyMutable(for: $0) }
            guard !mutableBuiltInIds.isEmpty else { return "symlink" }
            return mutableBuiltInIds.allSatisfy { strategy(for: $0) == "copy" } ? "copy" : "symlink"
        }
        set {
            setGlobalDeploymentStrategy(newValue)
        }
    }

    func setGlobalDeploymentStrategy(_ strategy: String) {
        guard strategy == "symlink" || strategy == "copy" else { return }
        let mutableBuiltInIds = AgentDisplayCatalog.defaultTargetOrder.filter { isStrategyMutable(for: $0) }
        for targetId in mutableBuiltInIds {
            if strategy == "symlink" {
                state.settings.targetStrategyOverrides.removeValue(forKey: targetId)
            } else {
                state.settings.targetStrategyOverrides[targetId] = "copy"
            }
        }
        store.save(state.settings)
        syncSharedSettings()
    }

    func customAgentDraft(editingId: String? = nil) -> CustomAgentDraft {
        guard let editingId, let customAgent = state.settings.customAgents.first(where: { $0.id == editingId }) else {
            return CustomAgentDraft()
        }
        return CustomAgentDraft(
            name: customAgent.name,
            globalPath: customAgent.globalPath,
            projectPathTemplate: customAgent.projectPathTemplate,
            strategy: customAgent.strategy
        )
    }

    func setAgentVisibility(targetId: String, isVisible: Bool) {
        var preferences = normalizedAgentDisplayPreferences()
        guard let index = preferences.firstIndex(where: { $0.targetId == targetId }) else {
            return
        }
        preferences[index].isVisible = isVisible
        persistAgentDisplayPreferences(preferences)
        syncSharedSettings()
    }

    func moveAgents(from offsets: IndexSet, to destination: Int, detectedTargetIds: [String]) {
        let detectedSet = Set(detectedTargetIds)
        let customTargetIds = Set(state.settings.customAgents.map(\.id))
        var preferences = normalizedAgentDisplayPreferences()
        var reorderedDetected = preferences.filter { preference in
            detectedSet.isEmpty || detectedSet.contains(preference.targetId) || customTargetIds.contains(preference.targetId)
        }

        guard !reorderedDetected.isEmpty else {
            return
        }

        reorderedDetected.move(fromOffsets: offsets, toOffset: destination)
        var reorderedIterator = reorderedDetected.makeIterator()

        preferences = preferences.map { preference in
            guard (detectedSet.isEmpty || detectedSet.contains(preference.targetId) || customTargetIds.contains(preference.targetId)),
                  let reordered = reorderedIterator.next() else {
                return preference
            }
            return AgentDisplayPreference(
                targetId: reordered.targetId,
                isVisible: reordered.isVisible,
                sortOrder: preference.sortOrder
            )
        }

        persistAgentDisplayPreferences(preferences)
        syncSharedSettings()
    }

    func moveVisibleAgent(
        sourceId: String,
        targetId: String,
        placement: HomeTagMovePlacement,
        visibleTargetIds: [String]
    ) {
        guard sourceId != targetId,
              let sourceIndex = visibleTargetIds.firstIndex(of: sourceId),
              let targetIndex = visibleTargetIds.firstIndex(of: targetId),
              targetId != "all"
        else {
            return
        }

        var reorderedVisibleIds = visibleTargetIds
        let movedId = reorderedVisibleIds.remove(at: sourceIndex)
        let adjustedTargetIndex = reorderedVisibleIds.firstIndex(of: targetId) ?? targetIndex
        let insertionIndex = placement == .before ? adjustedTargetIndex : adjustedTargetIndex + 1
        reorderedVisibleIds.insert(movedId, at: min(insertionIndex, reorderedVisibleIds.count))

        let visibleSet = Set(visibleTargetIds)
        var nextVisibleIndex = 0
        var preferences = normalizedAgentDisplayPreferences()
        preferences = preferences.map { preference in
            guard visibleSet.contains(preference.targetId),
                  nextVisibleIndex < reorderedVisibleIds.count
            else {
                return preference
            }
            defer { nextVisibleIndex += 1 }
            return AgentDisplayPreference(
                targetId: reorderedVisibleIds[nextVisibleIndex],
                isVisible: preference.isVisible,
                sortOrder: preference.sortOrder
            )
        }
        preferences = preferences.enumerated().map { index, preference in
            AgentDisplayPreference(
                targetId: preference.targetId,
                isVisible: preference.isVisible,
                sortOrder: index
            )
        }

        persistAgentDisplayPreferences(preferences)
        syncSharedSettings()
    }

    func resetAgentDisplayPreferences() {
        persistAgentDisplayPreferences(AgentDisplayCatalog.defaultPreferences(customAgents: state.settings.customAgents))
        syncSharedSettings()
    }

    var customAgents: [CustomAgentDefinition] {
        state.settings.customAgents.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func upsertCustomAgent(
        _ draft: CustomAgentDraft,
        editingId: String? = nil
    ) -> [String: String] {
        let errors = validateCustomAgent(draft, editingId: editingId)
        guard errors.isEmpty else {
            return errors
        }

        let now = ISO8601DateFormatter().string(from: Date())
        let normalizedProjectPath = normalizeProjectPath(draft.projectPathTemplate) ?? draft.projectPathTemplate
        let trimmedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGlobalPath = draft.globalPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedId = editingId ?? makeCustomAgentID(from: trimmedName)

        var customAgents = state.settings.customAgents
        if let index = customAgents.firstIndex(where: { $0.id == editingId }) {
            let createdAt = customAgents[index].createdAt
            customAgents[index] = CustomAgentDefinition(
                id: resolvedId,
                name: trimmedName,
                globalPath: trimmedGlobalPath,
                projectPathTemplate: normalizedProjectPath,
                strategy: draft.strategy,
                createdAt: createdAt,
                updatedAt: now
            )
        } else {
            customAgents.append(
                CustomAgentDefinition(
                    id: resolvedId,
                    name: trimmedName,
                    globalPath: trimmedGlobalPath,
                    projectPathTemplate: normalizedProjectPath,
                    strategy: draft.strategy,
                    createdAt: now,
                    updatedAt: now
                )
            )
        }

        state.settings.customAgents = customAgents
        var preferences = normalizedAgentDisplayPreferences()
        if !preferences.contains(where: { $0.targetId == resolvedId }) {
            preferences.append(AgentDisplayPreference(targetId: resolvedId, isVisible: true, sortOrder: preferences.count))
        }
        persistAgentDisplayPreferences(preferences)
        syncSharedSettings()
        return [:]
    }

    func deleteCustomAgent(id: String) {
        state.settings.customAgents.removeAll { $0.id == id }
        persistAgentDisplayPreferences(
            normalizedAgentDisplayPreferences().filter { $0.targetId != id }
        )
        syncSharedSettings()
    }

    func resetConfiguration() {
        if loginItemController.isSupported {
            _ = loginItemController.setEnabled(false)
        }
        state.settings = SettingsState()
        store.save(state.settings)
        syncSharedSettings()
    }

    func clearMetadataCache() {
        cacheMaintenance.clearMetadataCache()
    }

    func checkForUpdates() async {
        await updater.check(trigger: .manual)
    }

    func checkForUpdatesIfNeeded() async {
        await updater.check(trigger: .startup)
    }

    func openReleasePage() {
        updater.openReleasePage()
    }

    func downloadUpdate() async {
        await updater.download()
    }

    func installUpdate() async {
        await updater.install(mode: .now)
    }

    var isInstallBlocked: Bool {
        guard case let .readyToInstall(_, _, gate) = updater.snapshot.phase else { return false }
        return gate == .blockedByOperation
    }

    private func normalizedAgentDisplayPreferences() -> [AgentDisplayPreference] {
        AgentDisplayCatalog.normalize(state.settings.agentDisplayPreferences, customAgents: state.settings.customAgents)
    }

    private func persistAgentDisplayPreferences(_ preferences: [AgentDisplayPreference]) {
        state.settings.agentDisplayPreferences = AgentDisplayCatalog.normalize(preferences, customAgents: state.settings.customAgents)
        store.save(state.settings)
    }

    private func syncSharedSettings() {
        guard let commandFacade else {
            return
        }

        let customTargets = state.settings.customAgents.map { agent in
            [
                "id": agent.id,
                "name": agent.name,
                "globalPath": agent.globalPath,
                "projectPathTemplate": agent.projectPathTemplate,
                "strategy": agent.strategy,
                "createdAt": agent.createdAt,
                "updatedAt": agent.updatedAt,
            ]
        }
        let order = normalizedAgentDisplayPreferences().map(\.targetId)
        let strategyOverrides = Dictionary(uniqueKeysWithValues: state.settings.targetStrategyOverrides.map { target, strategy in
            (target, [
                "strategy": AnyCodable(strategy),
                "updatedAt": AnyCodable(ISO8601DateFormatter().string(from: Date())),
                "reason": AnyCodable("user"),
            ])
        })

        Task {
            _ = try? await commandFacade.saveSettings(
                customTargets: customTargets,
                agentDisplayOrder: order,
                skillRouter: [
                    "enabled": AnyCodable(state.settings.skillRouterEnabled),
                    "name": AnyCodable(state.settings.skillRouterName),
                    "defaultTokenBudget": AnyCodable(state.settings.skillRouterBudget),
                ],
                targetStrategyOverrides: strategyOverrides
            )
            _ = try? await commandFacade.saveSkillUpdateAutomation(
                enabled: state.settings.skillUpdateEnabled,
                mode: state.settings.skillUpdateMode,
                intervalMinutes: state.settings.skillUpdateIntervalMinutes,
                updateRemovedSkills: false,
                updateChangedHere: false
            )
        }
    }

    private func validateCustomAgent(_ draft: CustomAgentDraft, editingId: String?) -> [String: String] {
        var errors: [String: String] = [:]
        let trimmedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGlobalPath = draft.globalPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedProjectPath = normalizeProjectPath(draft.projectPathTemplate)

        if trimmedName.isEmpty {
            errors["name"] = "settings.custom_agents.validation.name_required"
        }

        if trimmedGlobalPath.isEmpty {
            errors["globalPath"] = "settings.custom_agents.validation.global_path_required"
        } else if !trimmedGlobalPath.hasPrefix("/") {
            errors["globalPath"] = "settings.custom_agents.validation.global_path_absolute"
        }

        if normalizedProjectPath == nil {
            errors["projectPathTemplate"] = "settings.custom_agents.validation.project_path_relative"
        }

        if state.settings.customAgents.contains(where: {
            $0.name.compare(trimmedName, options: .caseInsensitive) == .orderedSame && $0.id != editingId
        }) {
            errors["name"] = "settings.custom_agents.validation.name_duplicate"
        }

        return errors
    }

    private func normalizeProjectPath(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else {
            return nil
        }
        let normalized = trimmed.replacingOccurrences(of: "\\", with: "/")
            .replacingOccurrences(of: #"^\./+"#, with: "", options: .regularExpression)
        guard !normalized.isEmpty, !normalized.hasPrefix("../"), normalized != ".", normalized != ".." else {
            return nil
        }
        return normalized
    }

    private func makeCustomAgentID(from name: String) -> String {
        let builtInIds = Set(AgentDisplayCatalog.defaultTargetOrder)
        let slug = name
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let base = slug.isEmpty ? "custom-agent" : slug
        var candidate = base
        var suffix = 2

        while builtInIds.contains(candidate) || state.settings.customAgents.contains(where: { $0.id == candidate }) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }

        return candidate
    }
}
