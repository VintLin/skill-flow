import Foundation

enum DesktopCardDensity: String, CaseIterable, Equatable {
    case comfortable
    case compact
}

struct CustomAgentDefinition: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var globalPath: String
    var projectPathTemplate: String
    var strategy: String
    var createdAt: String
    var updatedAt: String
}

struct RecentProjectScopeItem: Codable, Equatable {
    var projectId: String
    var title: String
    var lastActivityAt: String
    var projectPath: String? = nil
    var tools: [String]
    var pathStatus: String? = nil

    var isAvailable: Bool {
        guard let pathStatus else {
            return true
        }
        return pathStatus == "usable"
    }
}

struct SettingsState: Equatable {
    var autoLaunch: Bool = false
    var logLevel: String = "info"
    var experimentalExternalHelper: Bool = false
    var desktopLanguageRawValue: String = DesktopLanguage.system.rawValue
    var themeModeRawValue: String = DesktopThemeMode.light.rawValue
    var themeAccentRawValue: String = DesktopAccentColor.blue.rawValue
    var homeCardDensityRawValue: String = DesktopCardDensity.comfortable.rawValue
    var menuCardDensityRawValue: String = DesktopCardDensity.compact.rawValue
    var selectedProjectScope: ProjectScopeSelection = .global
    var recentProjectScopes: [RecentProjectScopeItem] = []
    var agentDisplayPreferences: [AgentDisplayPreference] = []
    var customAgents: [CustomAgentDefinition] = []
    var skillUpdateEnabled: Bool = false
    var skillUpdateMode: String = "check-only"
    var skillUpdateIntervalMinutes: Int = 60
    var skillRouterEnabled: Bool = false
    var skillRouterName: String = "skillflow-router"
    var skillRouterBudget: Int = 2048
    var targetStrategyOverrides: [String: String] = [:]
}
