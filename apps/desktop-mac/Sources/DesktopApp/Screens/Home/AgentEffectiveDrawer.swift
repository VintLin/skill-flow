import SwiftUI

struct AgentEffectiveDrawer: View {
    let bridgeClient: BridgeClient
    let agentIds: [String]
    let sourceIds: [String]
    let scope: ProjectScopeSelection
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let labelForAgent: (String) -> String
    let onClose: () -> Void

    @State private var selectedAgentId: String
    @State private var copyTargetId: String
    @State private var payload: [String: Any]?
    @State private var errorMessage: String?
    @State private var isBusy = false

    init(
        bridgeClient: BridgeClient,
        agentIds: [String],
        sourceIds: [String],
        scope: ProjectScopeSelection,
        theme: DesktopThemeMode,
        accent: DesktopAccentColor,
        labelForAgent: @escaping (String) -> String,
        onClose: @escaping () -> Void
    ) {
        self.bridgeClient = bridgeClient
        self.agentIds = agentIds
        self.sourceIds = sourceIds
        self.scope = scope
        self.theme = theme
        self.accent = accent
        self.labelForAgent = labelForAgent
        self.onClose = onClose
        let first = agentIds.first ?? ""
        _selectedAgentId = State(initialValue: first)
        _copyTargetId = State(initialValue: agentIds.dropFirst().first ?? first)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Agent view")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("×", action: onClose)
                    .buttonStyle(.borderless)
            }

            Picker("Agent", selection: $selectedAgentId) {
                ForEach(agentIds, id: \.self) { agentId in
                    Text(labelForAgent(agentId)).tag(agentId)
                }
            }
            .pickerStyle(.menu)
            .onChange(of: selectedAgentId) { _, _ in
                Task { await load() }
            }

            if let payload {
                summary(payload)
            } else if isBusy {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Text(errorMessage ?? "No effective configuration.")
                    .foregroundStyle(AppTheme.textMuted(for: theme))
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
            }

            HStack {
                Button("Enable for groups") {
                    Task { await setTargets([selectedAgentId]) }
                }
                Button("Disable for groups") {
                    Task { await setTargets([]) }
                }
            }
            .buttonStyle(.bordered)

            HStack {
                Picker("Copy to", selection: $copyTargetId) {
                    ForEach(agentIds.filter { $0 != selectedAgentId }, id: \.self) { agentId in
                        Text(labelForAgent(agentId)).tag(agentId)
                    }
                }
                .pickerStyle(.menu)
                Button("Copy") {
                    Task { await copyConfiguration() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 360)
        .background(AppTheme.surface(for: theme))
        .task { await load() }
    }

    @ViewBuilder
    private func summary(_ value: [String: Any]) -> some View {
        let groupIds = value["enabledGroupIds"] as? [String] ?? []
        let skills = value["skills"] as? [[String: Any]] ?? []
        VStack(alignment: .leading, spacing: 8) {
            Text("Groups \(groupIds.count) · Skills \(skills.count)")
                .font(.system(size: 12, weight: .semibold))
            if let estimated = value["estimatedTokenCount"] as? Int,
               value["incompleteTokenEstimate"] as? Bool != true {
                Text("Estimated tokens: \(estimated)")
                    .font(.system(size: 12))
            } else {
                Text("Unable to estimate tokens")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textMuted(for: theme))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(skills.prefix(40).enumerated()), id: \.offset) { _, skill in
                        Text("\(skill["groupTitle"] as? String ?? "") / \(skill["skillTitle"] as? String ?? "")")
                            .font(.system(size: 12))
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxHeight: 190)
        }
    }

    private func load() async {
        guard !selectedAgentId.isEmpty else { return }
        isBusy = true
        errorMessage = nil
        do {
            let response = try await bridgeClient.getAgentEffectiveView(
                agentId: selectedAgentId,
                scope: scope,
                sourceIds: nil
            )
            guard response.ok, let value = response.data?.value as? [String: Any] else {
                errorMessage = response.errors.first?.message ?? "Unable to load effective configuration."
                payload = nil
                isBusy = false
                return
            }
            payload = value
        } catch {
            errorMessage = error.localizedDescription
            payload = nil
        }
        isBusy = false
    }

    private func setTargets(_ targets: [String]) async {
        guard !sourceIds.isEmpty else { return }
        isBusy = true
        do {
            _ = try await bridgeClient.bulkSourceOperation(
                operation: "set-targets",
                sourceIds: sourceIds,
                targetIds: targets,
                scope: scope
            )
            await load()
        } catch {
            errorMessage = error.localizedDescription
            isBusy = false
        }
    }

    private func copyConfiguration() async {
        guard !copyTargetId.isEmpty, copyTargetId != selectedAgentId else { return }
        isBusy = true
        do {
            _ = try await bridgeClient.copyAgentConfiguration(
                fromAgentId: selectedAgentId,
                toAgentId: copyTargetId,
                scope: scope,
                sourceIds: nil,
                conflictPolicy: "only-fill-empty"
            )
            await load()
        } catch {
            errorMessage = error.localizedDescription
            isBusy = false
        }
    }
}
