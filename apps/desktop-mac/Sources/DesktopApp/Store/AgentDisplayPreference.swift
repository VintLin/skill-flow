import Foundation

struct AgentDisplayPreference: Codable, Equatable, Identifiable {
    let targetId: String
    var isVisible: Bool
    var sortOrder: Int

    var id: String { targetId }
}

enum AgentDisplayCatalog {
    private struct BuiltInSpec {
        let id: String
        let label: String
        let shortLabel: String
        let mountSubpath: String
        let projectPath: String
    }

    private static let builtInSpecs: [BuiltInSpec] = [
        .init(id: "claude-code", label: "Claude Code", shortLabel: "CC", mountSubpath: ".claude/skills", projectPath: ".claude/skills"),
        .init(id: "codex", label: "Codex", shortLabel: "CX", mountSubpath: ".codex/skills", projectPath: ".agents/skills"),
        .init(id: "zcode", label: "ZCode", shortLabel: "ZC", mountSubpath: ".zcode/skills", projectPath: ".zcode/skills"),
        .init(id: "cursor", label: "Cursor", shortLabel: "CU", mountSubpath: ".cursor/skills", projectPath: ".agents/skills"),
        .init(id: "grok-build", label: "Grok Build", shortLabel: "GB", mountSubpath: ".grok/skills", projectPath: ".grok/skills"),
        .init(id: "pi", label: "Pi", shortLabel: "PI", mountSubpath: ".pi/agent/skills", projectPath: ".pi/skills"),
        .init(id: "workbuddy", label: "WorkBuddy", shortLabel: "WB", mountSubpath: ".workbuddy/skills", projectPath: ".workbuddy/skills"),
        .init(id: "codebuddy", label: "CodeBuddy", shortLabel: "CB", mountSubpath: ".codebuddy/skills", projectPath: ".codebuddy/skills"),
        .init(id: "trae", label: "Trae", shortLabel: "TR", mountSubpath: ".trae/skills", projectPath: ".trae/skills"),
        .init(id: "trae-cn", label: "Trae CN", shortLabel: "TC", mountSubpath: ".trae-cn/skills", projectPath: ".trae/skills"),
        .init(id: "kimi-code", label: "Kimi Code", shortLabel: "KM", mountSubpath: ".kimi-code/skills", projectPath: ".kimi-code/skills"),
        .init(id: "opencode", label: "OpenCode", shortLabel: "OP", mountSubpath: ".config/opencode/skills", projectPath: ".opencode/skills"),
        .init(id: "minimax-code", label: "MiniMax Code", shortLabel: "MX", mountSubpath: ".minimax/skills", projectPath: ".mavis/skills"),
        .init(id: "hermes-agent", label: "Hermes Agent", shortLabel: "HA", mountSubpath: ".hermes/skills", projectPath: ".hermes/skills"),
        .init(id: "openclaw", label: "OpenClaw", shortLabel: "OC", mountSubpath: ".openclaw/skills", projectPath: "skills"),
        .init(id: "github-copilot", label: "GitHub Copilot", shortLabel: "GH", mountSubpath: ".copilot/skills", projectPath: ".agents/skills"),
        .init(id: "gemini-cli", label: "Gemini CLI", shortLabel: "GM", mountSubpath: ".gemini/skills", projectPath: ".agents/skills"),
        .init(id: "windsurf", label: "Windsurf", shortLabel: "WS", mountSubpath: ".codeium/windsurf/skills", projectPath: ".windsurf/skills"),
        .init(id: "amp", label: "Amp", shortLabel: "AM", mountSubpath: ".config/agents/skills", projectPath: ".agents/skills"),
        .init(id: "kiro", label: "Kiro", shortLabel: "KI", mountSubpath: ".kiro/skills", projectPath: ".kiro/skills"),
        .init(id: "roo-code", label: "Roo Code", shortLabel: "RO", mountSubpath: ".roo/skills", projectPath: ".roo/skills"),
        .init(id: "cline", label: "Cline", shortLabel: "CL", mountSubpath: ".cline/skills", projectPath: ".cline/skills"),
        .init(id: "deepseek-harness", label: "DeepSeek Harness", shortLabel: "DS", mountSubpath: ".dsh/skills", projectPath: ".dsh/skills"),
        .init(id: "antigravity", label: "Antigravity", shortLabel: "AG", mountSubpath: ".gemini/config/skills", projectPath: ".agents/skills"),
        .init(id: "junie", label: "Junie", shortLabel: "JN", mountSubpath: ".junie/skills", projectPath: ".junie/skills"),
        .init(id: "mistral-vibe", label: "Mistral Vibe", shortLabel: "MV", mountSubpath: ".vibe/skills", projectPath: ".vibe/skills"),
        .init(id: "openhands", label: "OpenHands", shortLabel: "OH", mountSubpath: ".openhands/skills", projectPath: ".openhands/skills"),
        .init(id: "qoder", label: "Qoder", shortLabel: "QD", mountSubpath: ".qoder/skills", projectPath: ".qoder/skills"),
        .init(id: "qwen-code", label: "Qwen Code", shortLabel: "QW", mountSubpath: ".qwen/skills", projectPath: ".qwen/skills"),
        .init(id: "zencoder", label: "Zencoder", shortLabel: "ZE", mountSubpath: ".zencoder/skills", projectPath: ".zencoder/skills"),
        .init(id: "kilo-code", label: "Kilo Code", shortLabel: "KC", mountSubpath: ".kilocode/skills", projectPath: ".kilocode/skills"),
        .init(id: "goose", label: "Goose", shortLabel: "GS", mountSubpath: ".config/goose/skills", projectPath: ".goose/skills"),
    ]

    static let defaultTargetOrder: [String] = builtInSpecs.map(\.id)
    private static let specsById: [String: BuiltInSpec] = Dictionary(uniqueKeysWithValues: builtInSpecs.map { ($0.id, $0) })

    static func defaultPreferences(customAgents: [CustomAgentDefinition] = []) -> [AgentDisplayPreference] {
        orderedTargetIds(customAgents: customAgents).enumerated().map { index, targetId in
            AgentDisplayPreference(targetId: targetId, isVisible: true, sortOrder: index)
        }
    }

    static func normalize(
        _ rawPreferences: [AgentDisplayPreference],
        customAgents: [CustomAgentDefinition] = []
    ) -> [AgentDisplayPreference] {
        let orderedIds = orderedTargetIds(customAgents: customAgents)
        var defaultIndexById: [String: Int] = [:]
        defaultIndexById.reserveCapacity(orderedIds.count)
        for (idx, id) in orderedIds.enumerated() {
            if defaultIndexById[id] == nil {
                defaultIndexById[id] = idx
            }
        }
        let fallbackIndex = orderedIds.count
        var rawByTargetId: [String: AgentDisplayPreference] = [:]
        rawByTargetId.reserveCapacity(rawPreferences.count)
        for pref in rawPreferences where defaultIndexById[pref.targetId] != nil {
            rawByTargetId[pref.targetId] = pref
        }
        let baseOrder = rawByTargetId.values
            .sorted {
                if $0.sortOrder != $1.sortOrder {
                    return $0.sortOrder < $1.sortOrder
                }
                return (defaultIndexById[$0.targetId] ?? fallbackIndex) < (defaultIndexById[$1.targetId] ?? fallbackIndex)
            }
            .map(\.targetId)
        let missingTargets = orderedIds.filter { rawByTargetId[$0] == nil }
        return (baseOrder + missingTargets).enumerated().map { index, targetId in
            AgentDisplayPreference(
                targetId: targetId,
                isVisible: rawByTargetId[targetId]?.isVisible ?? true,
                sortOrder: index
            )
        }
    }

    static func label(for targetId: String, customAgents: [CustomAgentDefinition] = []) -> String {
        customAgents.first(where: { $0.id == targetId })?.name ?? specsById[targetId]?.label ?? targetId
    }

    static func shortLabel(for targetId: String, customAgents: [CustomAgentDefinition] = []) -> String {
        if let customAgent = customAgents.first(where: { $0.id == targetId }) {
            return monogram(for: customAgent.name)
        }
        return specsById[targetId]?.shortLabel ?? String(label(for: targetId, customAgents: customAgents).prefix(2)).uppercased()
    }

    static func mountPath(for targetId: String, customAgents: [CustomAgentDefinition] = []) -> String {
        if let customAgent = customAgents.first(where: { $0.id == targetId }) {
            return customAgent.globalPath
        }
        guard let subpath = specsById[targetId]?.mountSubpath else { return targetId }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(subpath, isDirectory: true).path
    }

    static func projectPath(for targetId: String, customAgents: [CustomAgentDefinition] = []) -> String? {
        if let customAgent = customAgents.first(where: { $0.id == targetId }) {
            return customAgent.projectPathTemplate.nonEmpty
        }
        return specsById[targetId]?.projectPath
    }

    static func orderedTargetIds(in targetIds: some Sequence<String>, customAgents: [CustomAgentDefinition] = []) -> [String] {
        let selected = Set(targetIds)
        return orderedTargetIds(customAgents: customAgents).filter { selected.contains($0) }
    }

    static func isBuiltIn(targetId: String) -> Bool {
        specsById[targetId] != nil
    }

    private static func orderedTargetIds(customAgents: [CustomAgentDefinition]) -> [String] {
        defaultTargetOrder + customAgents.map(\.id)
    }

    private static func defaultIndex(for targetId: String, customAgents: [CustomAgentDefinition]) -> Int {
        orderedTargetIds(customAgents: customAgents).firstIndex(of: targetId) ?? orderedTargetIds(customAgents: customAgents).count
    }

    private static func monogram(for name: String) -> String {
        let tokens = name
            .split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
            .map(String.init)
            .filter { !$0.isEmpty }
        if tokens.count >= 2 {
            return String(tokens.prefix(2).compactMap { $0.first }).uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }
}
