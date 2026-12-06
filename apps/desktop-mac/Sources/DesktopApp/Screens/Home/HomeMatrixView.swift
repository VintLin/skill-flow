import SwiftUI

struct HomeMatrixView: View {
    let cards: [GroupCardModel]
    let agentIds: [String]
    let selectedSourceIds: Set<String>
    let collapsedGroupIds: Set<String>
    let selectionMode: Bool
    let theme: DesktopThemeMode
    let accent: DesktopAccentColor
    let onOpen: (String) -> Void
    let onToggleSelection: (String) -> Void
    let onToggleGroup: (String) -> Void
    let onToggleTarget: (String, String, Bool) -> Void

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                header
                ForEach(cards) { card in
                    groupRows(for: card)
                }
            }
            .padding(16)
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Group / Skill")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 260, alignment: .leading)
            ForEach(agentIds, id: \.self) { agentId in
                Text(agentId)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 92)
            }
        }
        .foregroundStyle(AppTheme.textMuted(for: theme))
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private func groupRows(for card: GroupCardModel) -> some View {
        let collapsed = collapsedGroupIds.contains(card.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    if selectionMode {
                        Button {
                            onToggleSelection(card.id)
                        } label: {
                            Image(systemName: selectedSourceIds.contains(card.id) ? "checkmark.square.fill" : "square")
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        onToggleGroup(card.id)
                    } label: {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .frame(width: 16)
                    }
                    .buttonStyle(.plain)
                    Button(card.title) { onOpen(card.id) }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                .frame(width: 260, alignment: .leading)
                ForEach(agentIds, id: \.self) { agentId in
                    targetCell(card.targets.first(where: { $0.id == agentId }), sourceId: card.id, agentId: agentId)
                }
            }
            .padding(.vertical, 8)
            .background(AppTheme.surface(for: theme))

            if !collapsed {
                ForEach(card.skills, id: \.id) { skill in
                    HStack(spacing: 0) {
                        Text(skill.label)
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.textMuted(for: theme))
                            .frame(width: 260, alignment: .leading)
                            .padding(.leading, 40)
                        ForEach(agentIds, id: \.self) { agentId in
                            Image(systemName: card.targets.first(where: { $0.id == agentId })?.isEnabled == true && skill.isEnabled ? "checkmark" : "minus")
                                .foregroundStyle(skill.isEnabled ? AppTheme.brand(for: accent, in: theme) : AppTheme.textMuted(for: theme))
                                .frame(width: 92)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private func targetCell(_ target: GroupCardTarget?, sourceId: String, agentId: String) -> some View {
        let enabled = target?.isEnabled == true
        Button {
            onToggleTarget(sourceId, agentId, !enabled)
        } label: {
            Image(systemName: enabled ? "checkmark.circle.fill" : "minus")
                .foregroundStyle(enabled ? AppTheme.brand(for: accent, in: theme) : AppTheme.textMuted(for: theme))
                .frame(width: 92, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(target?.label ?? agentId) \(enabled ? "enabled" : "disabled")")
    }
}
